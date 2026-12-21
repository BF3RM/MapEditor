"""Prepare the installed content packs from the editor host's copy of BF3."""
import os
from pathlib import Path
import sys

import build_refs

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import level


def main():
    root = Path(build_refs.ROOT)
    packs = sorted(p.parent.name for p in (root / "ext/Shared/ContentPacks").glob("*/Refs.lua"))
    if not packs:
        return
    game = build_refs.default_game()
    if not game:
        sys.exit("MapEditor content packs need a local Battlefield 3 install. Set BF3_GAME.")
    rime = os.environ.get("RIME_REPL")
    if not rime:
        cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
        generator = Path(os.environ.get("LEVELLOADERGEN") or cache / "mapeditor/LevelLoaderGen")
        rime = generator / "rime"
        if not any((d / "RimeREPL.dll").is_file() for d in (rime, rime / "src/bin/Release")):
            generator = Path(level.generator())
            rime = generator / "rime"
            level.run([sys.executable, str(generator / "rime.py"), "build", str(rime)])
    for pack in packs:
        build_refs.build(pack, str(rime), game)


if __name__ == "__main__":
    main()
