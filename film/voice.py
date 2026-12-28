"""Spricht lines.json ein (Supertonic 3, Stimme F3). Ohne Argumente alle Sätze, sonst nur die genannten."""
import json, sys, wave
import numpy as np
from supertonic import TTS

tts = TTS(model_dir="out/model")
style = tts.get_voice_style("F3")
for key, text in json.load(open("lines.json")):
    if sys.argv[1:] and key not in sys.argv[1:]:
        continue
    sound, _ = tts.synthesize(text, voice_style=style, lang="de", total_steps=20, speed=1.05)
    with wave.open(f"out/vo-{key}.wav", "wb") as f:
        f.setnchannels(1); f.setsampwidth(2); f.setframerate(tts.sample_rate)
        f.writeframes((np.clip(np.squeeze(sound), -1, 1) * 32767).astype("<i2").tobytes())
