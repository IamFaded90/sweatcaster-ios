"""Create bounded ROM/ZIP fixtures without downloading copyrighted game data."""
from pathlib import Path
import zipfile

def fixtures(target):
    target.mkdir(parents=True, exist_ok=True)
    rom = b'NES\x1a' + bytes(508)
    (target/'game.nes').write_bytes(rom)
    (target/'bad.nes').write_bytes(bytes(512))
    (target/'bad.z64').write_bytes(bytes(512))
    (target/'empty.gba').write_bytes(b'')
    for name, members in {
        'single.zip': {'subfolder/Nested_Game.nes': rom},
        'multi.zip': {'one.nes': rom, 'two.nes': rom},
        'traversal.zip': {'../escape.nes': rom},
        'none.zip': {'readme.txt': b'No ROM'},
        'corrupt.zip': {'game.nes': rom},
    }.items():
        with zipfile.ZipFile(target/name, 'w', compression=zipfile.ZIP_STORED) as archive:
            for path, data in members.items(): archive.writestr(path, data)
    file = target/'corrupt.zip'
    data = bytearray(file.read_bytes())
    data[30 + len('game.nes') + 20] ^= 0xFF  # Payload checksum must fail; header stays valid.
    file.write_bytes(data)

if __name__ == '__main__':
    fixtures(Path(__file__).resolve().parents[1]/'.build/arcade-fixtures')
    print('Created synthetic Arcade import fixtures')
