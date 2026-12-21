"""Compare ordered, matching PNG exports from an isolated UI run. No image uploads."""
from pathlib import Path
import argparse
from PIL import Image, ImageChops

def compare(reference, actual, tolerance=0):
    names = lambda root: {p.name for p in root.glob('*.png')}
    files = names(reference) | names(actual)
    if not files:
        return 'Ingen PNG-filer'
    import re
    for name in sorted(files, key=lambda x: [int(s) if s.isdigit() else s for s in re.split('(\\d+)', x)]):
        if not all((root/name).is_file() for root in (reference, actual)):
            return f'{name}: manglende billede'
        with Image.open(reference/name) as a, Image.open(actual/name) as b:
            if a.size != b.size:
                return f'{name}: {a.size} mod {b.size}'
            channels = ImageChops.difference(a.convert('RGBA'), b.convert('RGBA')).split()
            mask = channels[0]
            for c in channels[1:]:
                mask = ImageChops.lighter(mask, c)
            bounds = mask.point(lambda v: 255 if v > tolerance else 0).getbbox()
            if bounds:
                return f'{name}: første afvigende billede, område {bounds}'
    return None

if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('reference', type=Path)
    p.add_argument('actual', type=Path)
    p.add_argument('--tolerance', type=int, default=0)
    args = p.parse_args()
    if not 0 <= args.tolerance < 255 or args.reference.resolve() == args.actual.resolve():
        p.error('Brug to forskellige mapper og tolerance 0–254')
    result = compare(args.reference, args.actual, args.tolerance)
    if result:
        raise SystemExit(result)
    print('Alle billedepar matcher inden for tolerancen')
