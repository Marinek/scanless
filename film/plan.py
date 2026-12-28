"""Leitet aus der Länge der Sprachaufnahmen Szenenzeiten und Untertitel ab."""
import json, re, wave

FPS = 30
t, scenes = 0, []
for key, text in json.load(open("lines.json")):
    with wave.open(f"out/vo-{key}.wav") as f:
        d = f.getnframes() / f.getframerate()
    pre, post = (1.0 if key == "intro" else .75), (1.6 if key == "outro" else .45)
    scenes.append(dict(k=key, text=text, start=round(t, 3), vo=round(t + pre, 3),
                       voEnd=round(t + pre + d, 3), end=round(t + pre + d + post, 3)))
    t += pre + d + post
plan = json.dumps(dict(fps=FPS, total=round(t, 3), scenes=scenes), ensure_ascii=False, indent=1)
open("out/plan.json", "w").write(plan)
open("out/plan.js", "w").write("window.PLAN=" + plan)

stamp = lambda s: "%02d:%06.3f" % (s // 60, s % 60)
cues = []
for s in scenes:
    parts = re.split(r"(?<=[.])\s+", s["text"])
    at, per = s["vo"], (s["voEnd"] - s["vo"]) / sum(map(len, parts))
    for p in parts:
        cues.append((at, at + per * len(p) - .03, p))
        at += per * len(p)
# Englisch und Polnisch laufen zum selben deutschen Ton: Text bleibt, nur die Zeiten ziehen nach.
for lang in ("de", "en", "pl"):
    texts = [c[2] for c in cues]
    if lang != "de":
        texts = [c.split("\n", 1)[1] for c in open(f"../docs/assets/scanless.{lang}.vtt").read().strip().split("\n\n")[1:]]
        assert len(texts) == len(cues), f"scanless.{lang}.vtt: {len(texts)} Untertitel statt {len(cues)}"
    open(f"out/scanless.{lang}.vtt", "w").write(
        "WEBVTT\n" + "".join(f"\n{stamp(a)} --> {stamp(b)}\n{x}\n" for (a, b, _), x in zip(cues, texts)))
# Vorschaubild: der Moment, in dem die KI-Vorschläge erscheinen.
ki = next(s for s in scenes if s["k"] == "ki")
open("out/poster.txt", "w").write("%05d" % round((ki["start"] + .1 + (3.5 - .4) / 8.2 * (ki["end"] - ki["start"] - .6)) * FPS))
print(f"{t:.1f} s")
