#!/usr/bin/env python3
"""Make WebUI/public/pictures.zip, the pictures of the assets of the game that come with the editor.

    ship_pictures.py PICTURES... [--none FILE]

PICTURES are thumbnail_cache folders of clients whose Content Browser made the pictures. FILE has the keys of the assets
that draw nothing, one on each line, so that no client tries them again. Needs ImageMagick.

Each picture has the key of its request as name (AssetThumbnail.vue), so a picture is not used any more when the size or
the settings there change.
"""
import argparse
import subprocess
import tempfile
import zipfile
from pathlib import Path

OUTPUT = Path(__file__).parent.parent / 'WebUI/public/pictures.zip'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('pictures', nargs='+', type=Path)
    parser.add_argument('--none', type=Path)
    parser.add_argument('--quality', default='85')
    parser.add_argument('--output', type=Path, default=OUTPUT)
    arguments = parser.parse_args()

    pictures = dict.fromkeys(arguments.none.read_text().split(), b'') if arguments.none else {}

    with tempfile.TemporaryDirectory() as folder:
        # The client writes the key in front of the picture. A name with a colon has a meaning for ImageMagick.
        keys = {}
        for file in (file for cache in arguments.pictures for file in cache.glob('*.png')):
            key, picture = file.read_bytes().split(b'\n', 1)
            if key.startswith(b'catalog:'):
                keys[file.stem] = key.decode()
                (Path(folder) / file.name).write_bytes(picture)

        command = ['magick', 'mogrify', '-format', 'webp', '-quality', arguments.quality, '*.png']
        subprocess.run(command, cwd=folder, check=True)

        for name, key in keys.items():
            pictures[key] = (Path(folder) / f'{name}.webp').read_bytes()

    # WebP does not get smaller in a zip. One date for all files, so the same pictures give the same zip.
    with zipfile.ZipFile(arguments.output, 'w') as archive:
        for key, data in sorted(pictures.items()):
            archive.writestr(zipfile.ZipInfo(key), data)

    print(f'{len(pictures)} pictures, {arguments.output.stat().st_size / 1e6:.1f} MB')


if __name__ == '__main__':
    main()
