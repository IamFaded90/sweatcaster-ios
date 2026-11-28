"""Check shipped animation pages against their source rigs and direct Synfig samples."""
import hashlib
import json
from pathlib import Path
from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
OUT = ROOT/'App/Assets/Village/motion'
NAMES = {'adam','atlas','milo','noah','theo','eva','luna','iris','nova','saga','lumi'}
MODES = {'idle','listening','thinking','speaking','greeting'}

def same(a,b):
    return all(channel.getbbox() is None for channel in ImageChops.difference(a.convert('RGBA'),b.convert('RGBA')).split())

def verify():
    assert {p.stem for p in OUT.glob('*.json')} == NAMES
    hashes=set(); total=0
    for name in sorted(NAMES):
        m=json.loads((OUT/f'{name}.json').read_text())
        rig=json.loads((HERE/'rigs'/f'{name}.json').read_text())
        source=HERE/rig['source']; digest=hashlib.sha256(source.read_bytes()).hexdigest()
        assert m['sourceSHA256']==digest and digest not in hashes, name
        hashes.add(digest)
        assert Image.open(source).size == (1024,1536)
        assert m['frameWidth']==m['frameHeight']==512 and set(m['clips'])==MODES
        assert Image.open(OUT/f'{name}-poster.png').size==(512,512)
        for mode,c in m['clips'].items():
            assert c['frames']==32 and c['fps']==16 and c['columns']==c['framesPerPage']==8
            assert c['loop']==(mode!='greeting') and len(c['pages'])==4
            frames=[]
            for page,file in enumerate(c['pages']):
                assert file==(f'{name}-{mode}.png' if page==0 else f'{name}-{mode}-{page}.png')
                path=OUT/file; total+=path.stat().st_size
                with Image.open(path) as sheet:
                    assert sheet.size==(4096,512),file
                    sheet=sheet.convert('RGBA')
                    for col in range(8):
                        f=sheet.crop((col*512,0,(col+1)*512,512)); box=f.getchannel('A').getbbox()
                        assert box and 0<box[0]<box[2]<512 and 0<box[1]<box[3]<512,(file,col,box)
                        frames.append(f)
            assert len({hashlib.sha256(f.tobytes()).hexdigest() for f in frames})>3,(name,mode,'static export')
            if mode=='idle':
                assert same(frames[0],Image.open(OUT/f'{name}-poster.png')),(name,'poster')
            if mode=='greeting':
                direct=ROOT/'build/synfig-quality/preview'/f'{name}-wave.png'
                assert same(frames[16],Image.open(direct)),(name,'page time restarted')
        print(f'{name}: 5 clips, 160 frames, source and page timing verified')
    print(f'{len(NAMES)} distinct originals; {len(NAMES)*160} frames; {total/1024/1024:.2f} MiB of animation PNGs; 8 MiB decoded per page')

if __name__=='__main__': verify()
