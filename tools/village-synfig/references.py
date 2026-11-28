"""Extract existing character reference frames via Synfig, without repainting them."""
import argparse
import json
import os
from pathlib import Path
from export import ROOT, HERE, canvas, image, png_size, write, render

def extract(executable):
    directory = ROOT / 'build/synfig-quality/references'
    directory.mkdir(parents=True, exist_ok=True)
    atlas = ROOT / 'App/Assets/Village/final'
    metadata = json.loads((atlas / 'characters.json').read_text(encoding='utf-8'))
    for name, meta in metadata.items():
        source = atlas / f'walk-{name}.png'
        if not source.is_file():
            continue
        frame = meta['rows'][0][0]
        w, h = png_size(source)
        crop = canvas(frame['width'], frame['height'])
        image(crop, os.path.relpath(source, directory).replace('\\','/'),
              (-frame['x'], frame['height'] + frame['y']),
              (w-frame['x'], frame['height']+frame['y']-h))
        path = directory / f'{name}.sif'
        write(crop, path)
        render(executable, path, directory / f'{name}.png', '--time', '0f')
        print(name, frame['width'], frame['height'])

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--synfig', required=True, type=Path)
    extract(parser.parse_args().synfig.resolve())
