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
vtt = "WEBVTT\n"
for s in scenes:
    parts = re.split(r"(?<=[.])\s+", s["text"])
    at, per = s["vo"], (s["voEnd"] - s["vo"]) / sum(map(len, parts))
    for p in parts:
        vtt += f"\n{stamp(at)} --> {stamp(at + per * len(p) - .03)}\n{p}\n"
        at += per * len(p)
open("out/scanless.de.vtt", "w").write(vtt)
# Vorschaubild: der Moment, in dem die KI-Vorschläge erscheinen.
ki = next(s for s in scenes if s["k"] == "ki")
open("out/poster.txt", "w").write("%05d" % round((ki["start"] + .1 + (3.5 - .4) / 8.2 * (ki["end"] - ki["start"] - .6)) * FPS))
print(f"{t:.1f} s")
