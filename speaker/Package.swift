// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CallRecTools", platforms: [.macOS("15.0")],
    dependencies: [.package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1")],
    targets: [.executableTarget(name: "CallRecModels", dependencies: [
        .product(name: "SpeakerKit", package: "argmax-oss-swift")
    ])]
)
