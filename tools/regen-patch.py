#!/usr/bin/env python3
"""regen-patch.py - apply a sunstone kernel patch by exact old-side matching, then
rewrite it as a canonical `git diff`.

WHY THIS EXISTS
---------------
GNU patch 2.8 (and git 2.55) in this environment refuse a hunk whose LAST body line
is a '+'/'-' change, unless at least three lines of trailing context follow it. That
shape is what `git diff` emits routinely, so hand-written and generated patches alike
hit it. Measured on a 6-byte file, patch 2.7.6 in the sunstone-kbuild container and
patch 2.8 on the host both fail:

    @@ -1,2 +1,2 @@
     a
    -b
    +B                      <- fails; with one trailing context line it applies

Consequence for this project: `bash linux/build-sunstone.sh` aborted on 0001 and 0008,
so the tree could not be rebuilt at all, and 0001/0002/.../0007 had been applied by
hand to the source months earlier. Patches 0001 (hunks 5 and 12) and 0008 (its only
hunk) are the affected ones.

Rather than hand-edit hunk headers - which is how the count errors in 0004/0008/0009/
0014/0015/0016/0025/0026/0027 got in - this applies the change deterministically and
emits a fresh diff, which always carries three lines of context on both sides.

MATCHING
--------
A hunk's old side (context + removals) is located verbatim in the target, searching
forward from the previous hunk's position. If it is not found, one leading and/or one
trailing context line is dropped (what `patch -F1` would do) and the variant that
matched is reported, so a fuzzy match never passes silently.

    usage: regen-patch.py <tree> <patch> [<patch> ...]      # rewrite in place
           regen-patch.py --check <tree> <patch> ...        # dry run, no writes
"""
from __future__ import annotations

import difflib
import pathlib
import re
import shutil
import sys

HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$")


def parse(patch: pathlib.Path):
    """-> [(relpath, [hunk, ...]), ...] preserving order."""
    files, cur, hunk = [], None, None
    for raw in patch.read_text().splitlines():
        if raw.startswith(("diff --git ", "index ", "--- ", "+++ ")):
            if raw.startswith("--- ") and cur is not None and hunk is None:
                pass
            if raw.startswith("+++ "):
                path = raw[4:].split("\t")[0].strip()
                for pre in ("a/", "b/", "i/", "w/", "1/", "2/"):
                    if path.startswith(pre):
                        path = path[len(pre):]
                        break
                cur = (path, [])
                files.append(cur)
                hunk = None
            continue
        m = HUNK.match(raw)
        if m:
            if cur is None:
                raise SystemExit(f"{patch.name}: hunk before any +++ header")
            hunk = dict(o0=int(m.group(1)), ctx=m.group(5), body=[])
            cur[1].append(hunk)
            continue
        if hunk is not None:
            if raw == "" or raw[:1] in (" ", "+", "-"):
                hunk["body"].append(raw)
            else:
                hunk = None
    return files


def sides(hunk):
    old = [l[1:] for l in hunk["body"] if l[:1] in (" ", "-")]
    new = [l[1:] for l in hunk["body"] if l[:1] in (" ", "+")]
    return old, new


def find(lines, old, start):
    """verbatim search for `old` at or after `start`; None if absent."""
    n = len(old)
    for i in range(start, len(lines) - n + 1):
        if lines[i:i + n] == old:
            return i
    return None


def apply_file(lines, hunks, label, notes):
    """apply every hunk in order. Returns the new line list."""
    cursor = 0
    for k, h in enumerate(hunks, 1):
        old, new = sides(h)
        if not old:
            notes.append(f"{label} hunk{k}: empty old side, skipped")
            continue
        at = find(lines, old, cursor)
        how = "exact"
        if at is None and new and find(lines, new, max(0, cursor - 1)) is not None:
            notes.append(f"{label} hunk{k}: already applied, skipped")
            continue
        if at is None:                      # what patch -F1 would have accepted
            for drop in (("first",), ("last",), ("first", "last")):
                trimmed = old[1:] if "first" in drop else old
                trimmed = trimmed[:-1] if "last" in drop else trimmed
                at = find(lines, trimmed, max(0, cursor - 1))
                if at is not None:
                    old, new, how = trimmed, new[1:] if "first" in drop else new, \
                                   "fuzz1-" + "+".join(drop)
                    if "last" in drop:
                        new = new[:-1]
                    break
        if at is None:
            raise SystemExit(f"{label} hunk{k}: old side not found (line ~{h['o0']})")
        if how != "exact":
            notes.append(f"{label} hunk{k}: matched with {how}")
        lines[at:at + len(old)] = new
        cursor = at + len(new)
    return lines


def emit(path, before, after):
    body = list(difflib.unified_diff(
        before, after, n=3, lineterm="",
        fromfile=f"a/{path}", tofile=f"b/{path}"))
    out = [f"diff --git a/{path} b/{path}"]
    if body:
        out += ["--- " + body[0][4:], "+++ " + body[1][4:]] + body[2:]
    return "\n".join(out) + "\n"


def main(argv):
    check = argv[1] == "--check"
    tree = pathlib.Path(argv[2] if check else argv[1])
    patches = [pathlib.Path(p) for p in argv[3:] if check] if check else \
              [pathlib.Path(p) for p in argv[2:]]
    if not patches:
        raise SystemExit(__doc__)
    notes, rewritten, failed = [], 0, 0
    for p in patches:
        try:
            sections = parse(p)
        except SystemExit as e:
            print(f"PARSE-FAIL {p.name}: {e}")
            failed += 1
            continue
        writes, chunks, ok = {}, [], True
        for rel, hunks in sections:
            tgt = tree / rel
            if not tgt.exists():
                print(f"MISSING   {p.name}: {rel}")
                ok = False
                continue
            before = tgt.read_text().splitlines()
            try:
                after = apply_file(list(before), hunks, f"{p.name}:{rel}", notes)
            except SystemExit as e:
                print(f"NO-MATCH  {e}")
                ok = False
                continue
            if before != after:
                writes[rel] = "\n".join(after) + "\n"
                chunks.append(emit(rel, before, after))
        if not ok:
            failed += 1
            continue
        if chunks:
            rewritten += 1
            if not check:
                for rel, text in writes.items():
                    (tree / rel).write_text(text)
                p.write_text("".join(chunks))
    for n in notes:
        print("NOTE      " + n)
    print(f"{'checked' if check else 'rewritten'}: {rewritten} patch(es), {failed} failed")
    return 1 if failed else 0



if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
