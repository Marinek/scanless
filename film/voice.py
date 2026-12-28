"""Spricht lines.json ein (VoxCPM2, Stimme aus stimme.flac). Ohne Argumente alle Sätze, sonst nur die genannten.

Jede Aufnahme fällt etwas anders aus. Gefällt eine nicht: "voice.py outro=5" probieren und die Nummer in TAKE eintragen.
"""
import json, sys
from math import gcd
import mlx.core as mx
import numpy as np
import soundfile as sf
from mlx_audio.tts.utils import load
from scipy.signal import resample_poly

# Nur fürs Sprechen, die Untertitel behalten die richtige Schreibweise. "Mac", "Scanless" und "QR-Code" spricht das Modell
# von sich aus englisch. "Tags" klänge ohne Nachhilfe wie "Taks", mit einem "ä" wie "Text"; "Paperless" wie "Peeperless".
SPRICH = {"Tags": "Täägs", "Paperless": "Peyperless"}
TAKE = {"intro": 5, "trennen": 6, "schere": 6, "ki": 2, "stempel": 3, "senden": 1, "archiv": 6, "outro": 2}
# Was in stimme.flac gesprochen wird. Das Modell setzt diese Aufnahme fort und übernimmt Stimme, Tempo und Rhythmus.
# Deshalb ist sie erzählt: Eine Aufzählung oder eine gedehnte Aufnahme als Vorlage klingt im Film Wort für Wort gelesen.
VORLAGE = ("Früher hat sich bei mir auf dem Schreibtisch alles gestapelt, und irgendwann wusste ich gar nicht mehr, "
           "wo ich anfangen soll. Heute lege ich das Papier einfach ein, und den Rest erledigt mein Mac fast von allein. ")
RATE = 44100

model = load("modelle/voxcpm2")
wanted = dict(a.partition("=")[::2] for a in sys.argv[1:])
for key, text in json.load(open("lines.json")):
    if wanted and key not in wanted:
        continue
    for wort, laut in SPRICH.items():
        text = text.replace(wort, laut)
    mx.random.seed(int(wanted.get(key) or TAKE.get(key, 1)))
    take = next(model.generate(text, ref_audio="stimme.flac", prompt_audio="stimme.flac", prompt_text=VORLAGE, max_tokens=200))
    x = np.array(take.audio.astype(mx.float32))
    # Stille am Rand weg, alle Szenen gleich laut.
    hoerbar = np.flatnonzero(np.abs(x) > .02 * np.abs(x).max())
    x = x[max(0, hoerbar[0] - take.sample_rate // 20):hoerbar[-1] + take.sample_rate // 8]
    x *= .1 / np.sqrt((x[np.abs(x) > .01] ** 2).mean())
    g = gcd(RATE, take.sample_rate)
    x = resample_poly(x, RATE // g, take.sample_rate // g)
    sf.write(f"out/vo-{key}.wav", x * min(1, .98 / np.abs(x).max()), RATE, subtype="PCM_16")
    print(f"{key}: {len(x) / RATE:.1f} s")
