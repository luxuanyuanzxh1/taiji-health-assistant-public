"""Original periodic sine synthesis; no recordings, samples, scores or third-party packages."""
import math
import struct
import wave
from pathlib import Path

RATE, SECONDS = 22050, 12
TRACKS = {"tea": (220, 330, 440), "rest": (174, 261, 348), "sleep": (132, 198, 264)}
OUTPUT = Path(__file__).resolve().parents[1] / "ios/Runner/Audio"
OUTPUT.mkdir(parents=True, exist_ok=True)
for name, frequencies in TRACKS.items():
    samples = []
    for i in range(RATE * SECONDS):
        t = i / RATE
        # Integer Hz tones and a 12-second cosine envelope make the loop periodic.
        envelope = 0.64 + 0.25 * math.cos(2 * math.pi * t / SECONDS)
        value = 0.18 * envelope * sum(math.sin(2 * math.pi * f * t) / (j + 2) for j, f in enumerate(frequencies))
        samples.append(round(value * 32767))
    assert max(map(abs, samples)) < 10000
    with wave.open(str(OUTPUT / f"{name}.wav"), "wb") as audio:
        audio.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
        audio.writeframes(struct.pack(f"<{len(samples)}h", *samples))
    print(f"{name}: {len(samples)/RATE:.0f}s mono PCM16; peak {max(map(abs,samples))/32767:.4f}")
