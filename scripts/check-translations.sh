#!/bin/zsh
# Lists texts of the app that have no French translation, and translations whose %@ / %lld don't match.
# The compiler itself lists the texts, so none can be forgotten. Exits with 1 when something is wrong.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d)
swift build --scratch-path .build/strings -Xswiftc -emit-localized-strings \
  -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT" >/dev/null 2>&1 || true
# A build with nothing to recompile writes no list: start again from scratch.
if [ -z "$(ls "$OUT")" ]; then
  rm -rf .build/strings/*/debug/Sweep.build .build/strings/out
  swift build --scratch-path .build/strings -Xswiftc -emit-localized-strings \
    -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT" >/dev/null
fi
plutil -lint -s Resources/*.lproj/*.strings
python3 - "$OUT" <<'PY'
import glob, json, re, subprocess, sys
keys = set()
for p in glob.glob(sys.argv[1] + "/*.stringsdata"):
    d = json.load(open(p))
    if "/Sources/Sweep/" in d.get("source", ""):
        keys |= {e["key"] for t in d.get("tables", {}).values() for e in t}
if len(keys) < 200: sys.exit(f"Only {len(keys)} texts found: the list is incomplete.")
# Titles translated with tr(), which the compiler can't see.
targets = open("Sources/Sweep/Engine/Targets.swift").read()
keys |= set(re.findall(r'(?<!\w)(?:title|subtitle): "([^"]+)"', targets))
models = open("Sources/Sweep/Engine/Models.swift").read().split("englishTitle: String")[1].split("var symbol")[0]
keys |= set(re.findall(r': "([^"]+)"', models))
keys |= {"Videos", "Disk images & installers", "Archives", "Apps & bundles", "Other files"}
fr = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "Resources/fr.lproj/Localizable.strings"]))
same = {"", "25", "%lld", "Sweep", "Macintosh HD", "↑ %@", "↓ %@"}
spec = lambda s: re.findall(r"%(?:\d+\$)?(?:@|lld|%)", s)
missing = sorted(keys - fr.keys() - same)
unused = sorted(fr.keys() - keys)
broken = sorted(k for k, v in fr.items() if spec(k) != spec(v))
for name, found in [("Not translated", missing), ("No longer used", unused), ("Placeholders differ", broken)]:
    for k in found: print(f"{name}: {k}")
print(f"{len(keys)} texts, {len(missing)} missing, {len(unused)} unused, {len(broken)} broken")
sys.exit(1 if missing or broken else 0)
PY
