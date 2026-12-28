"""Meldet Texte der Oberfläche, die in Resources/Localizable.xcstrings fehlen oder nicht übersetzt sind.
build.sh ruft das auf; der Ordner enthält die Listen des Swift-Compilers (-emit-localized-strings)."""
import glob, json, os, re, sys

catalog = json.load(open("Resources/Localizable.xcstrings"))["strings"]
used = {}
for path in glob.glob(sys.argv[1] + "/*.stringsdata"):
    data = json.load(open(path))
    if not os.path.exists(data["source"]):
        continue  # Liste einer gelöschten Datei
    for entry in data["tables"].get("Localizable", []):
        line = entry.get("location", {}).get("startingLine", "?")
        used[entry["key"]] = f'{os.path.relpath(data["source"])}:{line}'

missing = []
for key, place in sorted(used.items()):
    if not re.search(r"[^\W\d_]", re.sub(r"%(lld|@)", "", key)):
        continue  # nur Zeichen und Platzhalter
    languages = catalog.get(key, {}).get("localizations", {})
    lacking = [name for name in ("de", "en", "pl") if name not in languages]
    if lacking:
        missing.append(f"  {place}: {key!r} ({', '.join(lacking)})")
if missing:
    print("Übersetzung fehlt in Resources/Localizable.xcstrings:", *missing, sep="\n", file=sys.stderr)
    sys.exit(1)
print(f"Übersetzungen vollständig ({len(used)} Texte)")
