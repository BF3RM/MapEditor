#!/usr/bin/env python3
"""Offline: tools/level.py ship installs the editor's build of a project on a server.

    python3 tools/e2e/server/level_ship_test.py
"""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
LEVEL = os.path.join(HERE, "..", "..", "level.py")
FAILED = 0


def check(name, ok, detail=""):
    global FAILED
    print("%s %s%s" % ("PASS" if ok else "FAIL", name, "" if ok else ": " + str(detail)))
    FAILED += not ok


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def mod(folder, name, content):
    write(os.path.join(folder, "mod.json"), json.dumps({"Name": name}))
    write(os.path.join(folder, content), content)


with tempfile.TemporaryDirectory() as work:
    builds = os.path.join(work, "editor", "Admin", "Authoring", "builds")
    server = os.path.join(work, "server")
    mods = os.path.join(server, "Admin", "Mods")
    modlist = os.path.join(server, "Admin", "ModList.txt")
    os.makedirs(mods)
    # "My Map" and "my-map" want the same folder, so the editor adds a number to the second one.
    mod(os.path.join(builds, "mapeditor_my_map"), "MapEditor My Map", "first")
    mod(os.path.join(builds, "mapeditor_my_map_2"), "MapEditor my-map", "second")

    def ship(project, to=server):
        return subprocess.run([sys.executable, LEVEL, "ship", project, to, "--builds", builds],
                              capture_output=True, text=True)

    write(modlist, "# mods\nother")
    r = ship("my-map")
    installed = os.path.join(mods, "mapeditor_my_map_2")
    check("installs the build of the named project", r.returncode == 0 and os.path.isfile(os.path.join(installed, "second")), r.stderr)
    check("adds it to ModList.txt on its own line", read(modlist) == "# mods\nother\nmapeditor_my_map_2\n", repr(read(modlist)))

    os.remove(os.path.join(builds, "mapeditor_my_map_2", "second"))
    write(os.path.join(builds, "mapeditor_my_map_2", "third"), "")
    r = ship("my-map")
    check("the next build replaces the installed one", r.returncode == 0 and sorted(os.listdir(installed)) == ["mod.json", "third"], r.stderr)
    check("ModList.txt lists it once", read(modlist).count("mapeditor_my_map_2") == 1 and os.listdir(mods) == ["mapeditor_my_map_2"])

    r = ship("Nothing")
    check("a project without a build is an error that names the builds", r.returncode != 0 and "MapEditor My Map" in r.stderr, r.stderr)

    mod(os.path.join(mods, "mapeditor_my_map"), "Somebody else", "keep")
    r = ship("My Map")
    check("another mod with the same folder name stays", r.returncode != 0 and
          os.path.isfile(os.path.join(mods, "mapeditor_my_map", "keep")) and "mapeditor_my_map\n" not in read(modlist), r.stderr)

    r = ship("My Map", work)
    check("a folder that is no server is an error", r.returncode != 0 and "Admin/Mods" in r.stderr, r.stderr)

sys.exit(1 if FAILED else 0)
