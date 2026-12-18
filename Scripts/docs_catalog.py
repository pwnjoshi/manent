"""Regenerate "Appendix A" of docs/ARCHITECTURE.md: every Swift file of the app and the engine with its line
count, the types it declares and the functions it declares.

    python Scripts/docs_catalog.py           # rewrite the appendix in place
    python Scripts/docs_catalog.py --check   # exit 1 when the appendix is out of date

Tests are excluded. Run it after adding, removing or splitting Swift files.
"""
import argparse
import datetime
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOC = os.path.join(ROOT, "docs", "ARCHITECTURE.md")
HEADING = "## Appendix A — Complete type and function catalog"
SOURCES = [("Manent", "Manent"), ("OfflineEngineKit/Sources/OfflineEngineKit", "OfflineEngineKit")]
TYPE_PATTERN = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|open|final|indirect|nonisolated)\s+)*"
    r"(?:struct|class|enum|actor|protocol)\s+([A-Za-z_][A-Za-z0-9_]*)", re.MULTILINE)
FUNC_PATTERN = re.compile(r"\bfunc\s+([A-Za-z_][A-Za-z0-9_]*)")


def scan():
    """Returns {display folder: [(file name, lines, types, functions, func count)]}."""
    folders = {}
    for source, label in SOURCES:
        base = os.path.join(ROOT, source)
        for directory, _, files in os.walk(base):
            for name in sorted(files):
                if not name.endswith(".swift"):
                    continue
                path = os.path.join(directory, name)
                text = open(path, encoding="utf-8").read()
                relative = os.path.relpath(directory, base).replace(os.sep, "/")
                folder = label + "/" if relative == "." else f"{label}/{relative}/"
                types = list(dict.fromkeys(TYPE_PATTERN.findall(text)))
                all_functions = FUNC_PATTERN.findall(text)
                functions = list(dict.fromkeys(all_functions))
                lines = text.count("\n") + (0 if text.endswith("\n") or not text else 1)
                folders.setdefault(folder, []).append((name, lines, types, functions, len(all_functions)))
    return folders


def render(folders, date):
    files = sum(len(entries) for entries in folders.values())
    funcs = sum(entry[4] for entries in folders.values() for entry in entries)
    out = [HEADING, "",
           f"Generated from the source by `Scripts/docs_catalog.py` on {date}: {files} Swift files, {funcs} `func` "
           "declarations (app target + OfflineEngineKit; tests excluded). Each line lists the file, its line count, "
           "the types it declares, and every function name it declares (overloads shown once). Regenerate rather "
           "than hand-edit.", ""]
    for folder in sorted(folders):
        entries = sorted(folders[folder])
        total = sum(entry[4] for entry in entries)
        out.append(f"### `{folder}` — {len(entries)} files, {total} functions")
        out.append("")
        for name, lines, types, functions, _ in entries:
            line = f"- **{name}** ({lines} lines)"
            if types:
                line += " · types: " + ", ".join(f"`{t}`" for t in types)
            out.append(line)
            if functions:
                out.append("  functions: " + ", ".join(f"`{f}`" for f in functions))
        out.append("")
    return "\n".join(out).rstrip("\n") + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="fail when the appendix is out of date")
    args = parser.parse_args()
    doc = open(DOC, encoding="utf-8").read()
    start = doc.find(HEADING)
    if start < 0:
        sys.exit(f"{DOC} has no '{HEADING}' section")
    body = render(scan(), datetime.date.today().isoformat())
    if args.check:
        current = re.sub(r"on \d{4}-\d{2}-\d{2}:", "", doc[start:])
        if current != re.sub(r"on \d{4}-\d{2}-\d{2}:", "", body):
            sys.exit("Appendix A of docs/ARCHITECTURE.md is out of date: run python Scripts/docs_catalog.py")
        return
    with open(DOC, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(doc[:start] + body)


if __name__ == "__main__":
    main()
