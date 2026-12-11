"""Exercise both local transcription modes with explicitly provisioned models."""
import array
import pathlib
import re
import subprocess
import sys
import tempfile
import wave

binary, fixture = sys.argv[1:]
with tempfile.TemporaryDirectory() as directory:
    audio = pathlib.Path(directory, "remote-only.wav")
    with wave.open(fixture, "rb") as source, wave.open(str(audio), "wb") as out:
        assert source.getparams()[:3] == (1, 2, 16000)
        samples = array.array("h", source.readframes(source.getnframes()))
        stereo = array.array("h", [0]) * (2 * len(samples))
        stereo[1::2] = samples
        out.setparams((2, 2, 16000, 0, "NONE", "not compressed"))
        # First chunk: nonzero low-level noise should produce no words.
        out.writeframes(b"\x01\x00\x00\x00\xff\xff\x00\x00" * (120 * 8000))
        out.writeframes(stereo.tobytes())
    subprocess.run([binary, "transcribe", str(audio)], check=True)
    text = audio.with_suffix(".txt").read_text().lower()
    assert "country" in text, text
    for line in text.splitlines():
        match = re.fullmatch(r"\[(\d+\.\d)–(\d+\.\d)\] remote: .+", line)
        assert match, line
        start, end = map(float, match.groups())
        assert 120 <= start <= end <= 120 + len(samples) / 16000 + 0.05, line
    # Remote speaks first, even though the mic is decoded first. Use the
    # same voice on both sides: attribution must come from the channel.
    turns = pathlib.Path(directory, "turns.wav")
    with wave.open(str(turns), "wb") as out:
        out.setparams((2, 2, 16000, 0, "NONE", "not compressed"))
        out.writeframes(stereo.tobytes())
        out.writeframes(bytes(4 * 16000 * 3))
        stereo[0::2] = samples
        stereo[1::2] = array.array("h", [0]) * len(samples)
        out.writeframes(stereo.tobytes())
    subprocess.run([binary, "transcribe", str(turns)], check=True)
    lines = turns.with_suffix(".txt").read_text().splitlines()
    starts = []
    for line in lines:
        match = re.fullmatch(r"\[(\d+\.\d)–(\d+\.\d)\] (Me|Remote): .+", line)
        assert match, line
        starts.append(float(match[1]))
    assert starts == sorted(starts), lines
    assert "Remote: " in lines[0] and "Me: " in lines[-1], lines
    for label in ("Me", "Remote"):
        assert any(f"] {label}: " in line and "country" in line.lower() for line in lines), lines

    # A genuine mic reply survives separate-channel decoding; the same phrase
    # on the remote track several seconds earlier is not simultaneous echo.
    subprocess.run([binary, "transcribe", "--community-1", str(turns)], check=True)
    attributed = turns.with_suffix(".txt").read_text()
    assert re.search(r"Remote 1: .*country", attributed, re.I), attributed
    assert re.search(r"Me: .*country", attributed, re.I), attributed

    # Speaker leakage: the same words also reach the mic 18 ms later.
    # They must appear once, as one Remote turn, not as duplicate mic text.
    bleed = pathlib.Path(directory, "speaker-echo.wav")
    delay = 288
    stereo[1::2] = samples
    stereo[0::2] = array.array("h", [0]) * delay + array.array("h", (s // 4 for s in samples[:-delay]))
    with wave.open(str(bleed), "wb") as out:
        out.setparams((2, 2, 16000, 0, "NONE", "not compressed"))
        out.writeframes(stereo.tobytes())
    subprocess.run([binary, "transcribe", str(bleed)], check=True)
    labeled = bleed.with_suffix(".txt").read_text().splitlines()
    assert len(labeled) == 1 and "] Remote: " in labeled[0] and "country" in labeled[0].lower(), labeled

    # The same echo fixture, now through the real Core ML remote-only diarizer
    # and separate-channel Whisper. A second copy of the remote text is a failure.
    subprocess.run([binary, "transcribe", "--community-1", str(bleed)], check=True)
    identified = bleed.with_suffix(".txt").read_text()
    assert "Remote 1:" in identified and "Me:" not in identified, identified
    assert "country" in identified.lower(), identified

    audio.write_bytes(b"not a WAV")
    assert subprocess.run([binary, "transcribe", str(audio)]).returncode != 0
    assert audio.with_suffix(".txt").read_text().lower() == text
