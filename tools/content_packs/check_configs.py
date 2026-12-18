#!/usr/bin/env python3
"""Check content pack configs (ext/Shared/ContentPacks/<Pack>/**.lua) for a compartment named twice in one
table, e.g. [ResourceCompartment.ResourceCompartment_Game] and [3]: they are the same key, and Lua keeps
only the later list, silently dropping the other's bundles. Exit 1 on any.

    tools/content_packs/check_configs.py [ext/Shared/ContentPacks]
"""
import os
import re
import sys

COMPARTMENTS = {"ResourceCompartment.ResourceCompartment_Static": 0, "ResourceCompartment.ResourceCompartment_Frontend": 1,
                "ResourceCompartment.ResourceCompartment_LoadingScreen": 2, "ResourceCompartment.ResourceCompartment_Game": 3}


def tables(src):
    """(name, body) of each `name = { ... }` table, braces balanced."""
    for m in re.finditer(r"(\w+)\s*=\s*\{", src):
        depth, i = 1, m.end()
        while i < len(src) and depth:
            depth += {"{": 1, "}": -1}.get(src[i], 0)
            i += 1
        yield m.group(1), src[m.end():i - 1]


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "..", "ext", "Shared", "ContentPacks")
    bad = 0
    for dirpath, _, files in os.walk(root):
        for f in files:
            if not f.endswith(".lua"):
                continue
            path = os.path.join(dirpath, f)
            src = re.sub(r"--[^\n]*", "", open(path, encoding="utf-8").read())
            for name, body in tables(src):
                seen = {}
                # keys at this table's own level only
                depth = 0
                for m in re.finditer(r"[{}]|\[\s*([\w.]+)\s*\]\s*=", body):
                    if m.group(0) == "{":
                        depth += 1
                    elif m.group(0) == "}":
                        depth -= 1
                    elif depth == 0:
                        key = m.group(1)
                        num = int(key) if key.isdigit() else COMPARTMENTS.get(key)
                        if num is None:
                            continue
                        if num in seen:
                            print("%s: %s names compartment %d twice (%s and %s)" % (os.path.relpath(path), name, num, seen[num], key))
                            bad += 1
                        seen[num] = key
    print("content pack configs: %d duplicate compartment key(s)" % bad)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
