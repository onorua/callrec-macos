"""Model-free startup and transactional offline installation. No network or weights."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile

app = Path(sys.argv[1]).resolve()
helper = app.parents[1] / 'Helpers/CallRecModels'
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    models = root / 'models'
    env = {**os.environ, 'CALLREC_MODEL_DIR': str(models)}
    wav, txt = root / 'call.wav', root / 'call.txt'
    wav.write_bytes(b'recording')
    txt.write_text('existing transcript')
    def run(*args):
        return subprocess.run(args, env=env, capture_output=True)
    result = run(app, 'transcribe', wav)
    assert result.returncode and b'Install transcription models' in result.stderr
    assert wav.read_bytes() == b'recording' and txt.read_text() == 'existing transcript'
    assert not models.exists()

    source = root / 'import'
    source.mkdir()
    (source / 'ggml-large-v3-turbo-q8_0.bin').write_bytes(b'wrong')
    result = run(app, 'install-models', 'whisper', source)
    assert result.returncode and b'SHA-256 mismatch' in result.stderr
    assert not list(models.iterdir())

    # Exercise complete publication/replacement with a small signed-manifest equivalent.
    manifest = root / 'fixture.manifest'
    dest = models / 'test-v1'
    manifest.write_text('https://example.invalid/\n' + ''.join(
        f'{hashlib.sha256(name.encode()).hexdigest()} {name}\n' for name in ('one', 'two')))
    for name in ('one', 'two'):
        (source / name).write_text(name)
    for _ in range(2):
        r = run(helper, 'install', manifest, dest, source)
        assert r.returncode == 0, r.stdout
    # An already valid installation succeeds without contacting example.invalid.
    assert run(helper, 'install', manifest, dest).returncode == 0
    (source / 'two').write_text('corrupt')
    assert run(helper, 'install', manifest, dest, source).returncode
    assert (dest / 'two').read_text() == 'two' and list(models.iterdir()) == [dest]

    # Explicit Community-1 must not silently fall back or replace previous text.
    asr = models / 'whisper-v1'
    asr.mkdir()
    (asr / 'ggml-large-v3-turbo-q8_0.bin').write_bytes(b'fixture')
    result = run(app, 'transcribe', wav)
    assert result.returncode and b'Install transcription models' in result.stderr
    assert txt.read_text() == 'existing transcript'
    partial = root / 'call.partial.wav'
    partial.write_bytes(wav.read_bytes())
    result = run(app, 'transcribe', partial)
    assert result.returncode and b'unfinished recording' in result.stderr
    assert not partial.with_suffix('.txt').exists()
    vad = asr / 'ggml-silero-v5.1.2.bin'
    vad.touch()
    result = run(app, 'transcribe', wav)
    assert result.returncode and b'Install transcription models' in result.stderr
    vad.write_bytes(b'fixture')
    # All required Whisper files are now present. A partial Community-1
    # installation still needs repair, not a failed diarizer invocation.
    (models / 'community-1-v1').mkdir()
    result = run(app, 'transcribe', '--community-1', wav)
    assert result.returncode and b'Install Community-1' in result.stderr and txt.read_text() == 'existing transcript'
