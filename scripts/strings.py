#!/usr/bin/env python3
"""Check that everything the app says is translated in every app/*.strings. Run by build.sh.

Korean is the language of the source, so the Korean text is the key. The compiler lists the texts it would look up;
a Korean literal it does not list would stay Korean in every language (wrap it in String(localized:)).
"""
import json, re, subprocess, sys, tempfile
from collections import Counter
from pathlib import Path

here = Path(__file__).parent.parent / "app"
with tempfile.TemporaryDirectory() as tmp:
    subprocess.run(["swiftc", "-emit-module", "-module-name", "PRReview", "-parse-as-library", "-target", "arm64-apple-macosx26.0", "-emit-localized-strings",
                    "-emit-localized-strings-path", tmp, *map(str, here.glob("*.swift")), "-o", f"{tmp}/m.swiftmodule"], check=True)
    found = [(row["key"], Path(d["source"]).name, row["location"]["startingLine"]) for d in map(json.loads, (p.read_text() for p in Path(tmp).glob("*.stringsdata")))
             for row in d["tables"].get("Localizable", [])]

korean = re.compile("[가-힣]")
literal = re.compile(r'"(?:[^"\\]|\\.)*"')
listed = Counter((name, line) for key, name, line in found if korean.search(key))
loose = []
for path in here.glob("*.swift"):
    lines = path.read_text().split("\n")
    for n, line in enumerate(lines, 1):
        code = re.sub(r"(^|\s)//.*", "", line)
        said = [t for t in literal.findall(re.sub(r'verbatim: "[^"]*"', "", code)) if korean.search(t)]
        if len(said) > listed[path.name, n]:
            loose.append(f"{path.name}:{n}: not translatable: {line.strip()[:140]}")
keys = {k: f"{name}:{line}" for k, name, line in found if korean.search(k)}
used = {k for k, _, _ in found}
marks = lambda s: sorted(re.sub(r"\d+\$", "", m) for m in re.findall(r"%(?:\d+\$)?(?:lld|@)", s))
problems = loose
for path in sorted(here.glob("*.strings")):
    table = json.loads(subprocess.run(["plutil", "-convert", "json", "-o", "-", path], capture_output=True, check=True).stdout)
    problems += [f"{where}: not in {path.name}: {k}" for k, where in sorted(keys.items(), key=lambda x: x[1]) if k not in table]
    problems += [f"{path.name}: not used any more: {k}" for k in table if k not in used] + [f"{path.name}: other placeholders: {k}" for k, v in table.items() if marks(k) != marks(v)]
print("\n".join(problems))
sys.exit(bool(problems))
