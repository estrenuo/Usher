"""Checks that every English text in the code has a Dutch one.
Usage: python3 tools/check-strings.py      exit 0 when nothing is missing or left over
Silence one line with a reason: // strings: ok <why>"""
import json
import pathlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
calls = (r'String\(localized:|(?:Text|Button|Toggle|Label|LabeledContent|Section|TextField|Picker|Link|ContentUnavailableView|'
         r'CommandMenu|ProgressView|RemoveButton|alert|confirmationDialog|navigationTitle|help|sidebarRow|task)\(|prompt:|label:|tag:')
start = re.compile(r'(?:' + calls + r')\s*"')
# Text(a ? "x" : "y") and Button(a ? "x" : "y", ...)
choice = re.compile(r'(?:Text|Button|Section)\([^"\n]*(?:\n\s*)?\?\s*"')
names = re.compile(r'Theme\(id: "[^"]*", name: "')


def literal(source, i):
    """The string literal whose first character is at i, and where it ends."""
    begin = i
    while source[i] != '"':
        if source.startswith("\\(", i):
            i = closing(source, i + 2)
        elif source[i] == "\\":
            i += 2
        else:
            i += 1
    return source[begin:i], i + 1


def closing(source, i):
    """The place after the bracket that closes an interpolation."""
    depth = 1
    while depth:
        if source[i] == '"':
            i = literal(source, i + 1)[1]
            continue
        depth += {"(": 1, ")": -1}.get(source[i], 0)
        i += 1
    return i


def pattern(text):
    """Turns "\\(x) files" into an expression that matches any placeholder."""
    out, plain, i = "", "", 0
    while i < len(text):
        if text.startswith("\\(", i):
            i = closing(text, i + 2)
            out += r"%(?:\d\$)?(?:@|lld)"
            continue
        if text[i] == "\\":
            i += 1
        out += re.escape(text[i])
        plain += text[i]
        i += 1
    return out, plain


def dutch_table():
    path = root / "Localization/nl.lproj/Localizable.strings"
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(path)]))


dutch, used, missing = dutch_table(), set(), []
for file in sorted((root / "Sources/Usher").rglob("*.swift")):
    if file.name.startswith(("SelfTest", "Snapshot", "SeedData", "Grid")):
        continue
    lines = file.read_text().split("\n")
    source = "\n".join("" if "strings: ok" in line or line.strip().startswith("//") else line for line in lines)
    found = [literal(source, m.end())[0] for m in start.finditer(source)] + [literal(source, m.end())[0] for m in names.finditer(source)]
    for m in choice.finditer(source):
        first, end = literal(source, m.end())
        found.append(first)
        other = re.match(r'\s*:\s*"', source[end:])
        if other:
            found.append(literal(source, end + other.end())[0])
    for text in found:
        expression, plain = pattern(text)
        if not re.search(r"[A-Za-z]{2}", plain):
            continue
        hits = [k for k in dutch if re.fullmatch(expression, k)]
        used.update(hits)
        if not hits:
            missing.append(f"{file.relative_to(root)}: {text}")

left = sorted(set(dutch) - used)
for line in dict.fromkeys(missing):
    print("MISSING", line)
for k in left:
    print("UNUSED ", k)
print("FAIL check-strings" if missing or left else f"PASS check-strings ({len(used)} texts)")
sys.exit(bool(missing or left))
