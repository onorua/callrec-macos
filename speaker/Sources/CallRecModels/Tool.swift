import AVFAudio
import CryptoKit
import Darwin
import Foundation
import SpeakerKit

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private func digest(_ file: URL) throws -> String {
    let input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    var hash = SHA256()
    while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty { hash.update(data: data) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

private struct Asset { let path, hash: String; let url: URL }

// Signed app resource: base URLs alternate with SHA-256/path rows.
private func assets(in manifest: URL) throws -> [Asset] {
    var base: URL?, entries = [Asset]()
    for row in try String(contentsOf: manifest, encoding: .utf8).split(separator: "\n") {
        if row.hasPrefix("https://") { base = URL(string: String(row)); continue }
        let fields = row.split(separator: " ")
        guard fields.count == 2, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit), let base else {
            throw Problem("Invalid model manifest")
        }
        let path = String(fields[1])
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { throw Problem("Invalid model path") }
        entries.append(Asset(path: path, hash: String(fields[0]), url: base.appendingPathComponent(path)))
    }
    guard !entries.isEmpty else { throw Problem("Empty model manifest") }
    return entries
}

// Stage beside the destination so publication is a same-volume directory rename.
private func install(manifest: URL, destination: URL, source: URL?) async throws {
    let fm = FileManager.default
    let entries = try assets(in: manifest)
    if source == nil && entries.allSatisfy({ (try? digest(destination.appendingPathComponent($0.path))) == $0.hash }) {
        return // Already provisioned; do not redownload on repeated menu clicks.
    }
    let parent = destination.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    let stage = parent.appendingPathComponent(".install-" + UUID().uuidString)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: stage) }
    for asset in entries {
        let path = asset.path, target = stage.appendingPathComponent(path)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let source {
            try fm.copyItem(at: source.appendingPathComponent(path).resolvingSymlinksInPath(), to: target)
        } else {
            let (tmp, response) = try await URLSession.shared.download(from: asset.url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw Problem("Could not download \(path)")
            }
            try fm.moveItem(at: tmp, to: target)
        }
        guard try digest(target) == asset.hash else { throw Problem("SHA-256 mismatch: \(path)") }
    }
    if fm.fileExists(atPath: destination.path) {
        // On success the old set is now at stage and removed by defer.
        guard renamex_np(stage.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    } else {
        try fm.moveItem(at: stage, to: destination)
    }
}

private struct Turn: Encodable { let start, end: Float; let speaker: Int }

private func diarize(wav: URL, models: URL) async throws -> [Turn] {
    let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
    let format = file.processingFormat
    guard format.sampleRate == 16000, format.channelCount == 2,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else {
        throw Problem("Expected a 16 kHz stereo CallRec WAV")
    }
    var right = [Float]()
    while file.framePosition < file.length {
        try file.read(into: buffer, frameCount: buffer.frameCapacity)
        guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { throw Problem("Truncated WAV") }
        right.append(contentsOf: UnsafeBufferPointer(start: channels[1], count: Int(buffer.frameLength)))
    }
    guard right.contains(where: { $0 != 0 }) else { return [] }
    let config = PyannoteConfig(modelFolder: models.path, download: false, verbose: false)
    let kit = try await SpeakerKit(config)
    let result = try await kit.diarize(audioArray: right, options: PyannoteDiarizationOptions(useExclusiveReconciliation: true))
    return result.segments.compactMap { segment in
        segment.speaker.speakerId.map { Turn(start: segment.startTime, end: segment.endTime, speaker: $0) }
    }.sorted { $0.start < $1.start }
}

@main struct Tool {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        func url(_ i: Int) -> URL { URL(fileURLWithPath: args[i]) }
        do {
            if args.first == "install", (3...4).contains(args.count) {
                try await install(manifest: url(1), destination: url(2), source: args.count == 4 ? url(3) : nil)
            } else if args.first == "diarize", args.count == 3 {
                let turns = try await diarize(wav: url(1), models: url(2))
                FileHandle.standardOutput.write(try JSONEncoder().encode(turns))
            } else { throw Problem("Invalid model helper arguments") }
        } catch {
            FileHandle.standardOutput.write(Data(error.localizedDescription.utf8))
            exit(1)
        }
    }
}
