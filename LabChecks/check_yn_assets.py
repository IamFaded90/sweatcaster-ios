"""Validate the shipped local mascot collection without building, writing or networking.

Run python LabChecks/check_yn_assets.py with Pillow installed. This only inspects the
encoded files. Their pixels and poses come from the user's unmodified source art.
"""
from pathlib import Path
from hashlib import sha256
from PIL import Image
import json
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
folder = root / 'EngineLab' / 'Mascot'
poses = ['idle', 'waking', 'working', 'making_something', 'milestone_level_up']
jb = ['flip', 'taking_notes', 'playing_music']
extras = ['idle-hero-pondering', 'musemoji-confused', 'activity-sleeping', 'activity-call',
          'event-birthday', 'event-new-year', 'event-valentines-day']
count = stills = total = 0


def check_alpha(im, name):
    assert im.mode == 'RGBA', name
    low, high = im.getextrema()[-1]
    assert low == 0 and high >= 245, (name, low, high)


for variant, pixels in [('youngYN', 480), ('standard', 320)]:
    pack = folder / variant
    events = poses + (jb if variant == 'standard' else ['waiting'])
    posters = ['full'] + events + (extras if variant == 'standard' else [])
    expected = set()
    for pose in posters:
        path = pack / f'{pose}.webp'
        expected.add(path)
        with Image.open(path) as poster:
            assert poster.size == (800, 800), path
            check_alpha(poster, path)
        stills += 1
    for pose in events:
        digests = set()
        tile = 384 if pose == 'waiting' else pixels
        for index in range(8 if pose in ('flip', 'waiting') else 10):
            path = pack / f'{pose}-{index}.webp'
            expected.add(path)
            with Image.open(path) as sheet:
                assert sheet.size == (tile * 3, tile * 2), path
                for cell in range(6):
                    x, y = (cell % 3) * tile, (cell // 3) * tile
                    subframe = sheet.crop((x, y, x + tile, y + tile))
                    check_alpha(subframe, (path, cell))
                    digests.add(sha256(subframe.tobytes()).digest())
                    count += 1
        assert len(digests) > 10, (variant, pose)
    assert set(pack.iterdir()) == expected, pack
    total += sum(path.stat().st_size for path in expected)
assert total < 25_000_000, total
print(f'PASS {stills} posters, {count} transparent frames across 14 clips, {total} bytes')

dances = folder / 'dances'
expected = {dances / (key + '.mp4') for key in ['babydoll', 'cupid', 'mi_chico', 'million_dollar_baby', 'training']}
assert set(dances.iterdir()) == expected
assert sum(f.stat().st_size for f in expected) < 2_000_000
if shutil.which('ffprobe'):
    for path in sorted(expected):
        data = json.loads(subprocess.check_output([
            'ffprobe', '-v', 'error', '-show_streams', '-of', 'json', str(path)]))
        assert len(data['streams']) == 1, path
        track = data['streams'][0]
        assert (track['codec_name'], track['width'], track['height']) == ('h264', 360, 640)
        assert 7.9 <= float(track['duration']) <= 10.1
    print('PASS 5 local Muse clips, 360x640, H.264, no audio stream')
else:
    print('SKIP stream inspection · ffprobe unavailable')

assert not (folder / 'ynPortrait').exists()
looks = list((folder / 'looks').glob('*/full.webp'))
assert len(looks) == len({sha256(p.read_bytes()).digest() for p in looks}) == 10
for p in looks:
    with Image.open(p) as im:
        im.load()
        assert im.size == (512,512)
print("PASS single YN and 10 unique resting looks")
