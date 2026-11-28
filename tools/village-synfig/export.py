"""Author and render original FadedAI cutout rigs using the official Synfig CLI.

No Synfig runtime ships in the app. The editable SIF projects retain named joints;
the app consumes bounded PNG frame sheets. Each character needs its own mask rig.
"""
from pathlib import Path
import argparse
import hashlib
import json
import os
import struct
import subprocess
import uuid
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
SIZE, FPS, COUNT, PAGE = 512, 16, 32, 8


def value(kind, data):
    item = ET.Element(kind)
    if kind == 'vector':
        ET.SubElement(item, 'x').text = str(data[0])
        ET.SubElement(item, 'y').text = str(data[1])
    elif kind == 'string':
        item.text = str(data)
    elif kind == 'color':
        for key, number in zip(('r', 'g', 'b', 'a'), data):
            ET.SubElement(item, key).text = str(number)
    else:
        item.set('value', str(data))
    return item


def param(layer, name, kind, data):
    item = ET.SubElement(layer, 'param', name=name)
    item.append(value(kind, data))
    return item


def canvas(width=SIZE, height=SIZE):
    return ET.Element('canvas', version='1.0', width=str(width), height=str(height),
        **{'view-box': f'0 {height} {width} 0', 'antialias': '1', 'fps': str(FPS),
           'begin-time': '0f', 'end-time': f'{COUNT-1}f', 'bgcolor': '0 0 0 0'})


def image(parent, filename, tl, br):
    layer = ET.SubElement(parent, 'layer', type='import', active='true', version='0.1')
    for name, kind, data in [('amount', 'real', 1), ('blend_method', 'integer', 0),
            ('tl', 'vector', tl), ('br', 'vector', br), ('c', 'integer', 1),
            ('gamma_adjust', 'real', 1), ('filename', 'string', filename),
            ('time_offset', 'time', '0s')]:
        param(layer, name, kind, data)


def group(parent, name):
    layer = ET.SubElement(parent, 'layer', type='PasteCanvas', active='true', version='0.1', desc=name)
    param(layer, 'amount', 'real', 1)
    param(layer, 'blend_method', 'integer', 0)
    return ET.SubElement(ET.SubElement(layer, 'param', name='canvas'), 'canvas')


def rotate(parent, name, pivot, keyframes, coordinate):
    layer = ET.SubElement(parent, 'layer', type='rotate', active='true', version='0.1', desc=name)
    param(layer, 'origin', 'vector', coordinate(pivot))
    animated = ET.SubElement(ET.SubElement(layer, 'param', name='amount'), 'animated', type='angle')
    for frame, angle in keyframes:
        waypoint = ET.SubElement(animated, 'waypoint', time=f'{frame}f', before='clamped', after='clamped')
        waypoint.append(value('angle', angle))


def write(project, path):
    ET.indent(project)
    ET.ElementTree(project).write(path, encoding='utf-8', xml_declaration=True)


def png_size(path):
    data = path.read_bytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError(f'Not a PNG: {path}')
    return struct.unpack('>II', data[16:24])


def render(executable, source, target, *options):
    target.parent.mkdir(parents=True, exist_ok=True)
    # Synfig's sprite target merges into an existing PNG instead of resizing it.
    # Render a fresh file, then replace atomically so a failed render keeps the old export.
    fresh = target.with_name(f'.render-{uuid.uuid4().hex}.png')
    rendered = False
    try:
        result = subprocess.run([str(executable), str(source), '-o', str(fresh),
            '--threads', '2', '-q', *options], capture_output=True, text=True, timeout=180)
        if result.returncode == 0 and fresh.is_file():
            os.replace(fresh, target)
            rendered = True
    finally:
        fresh.unlink(missing_ok=True)
    logs = ROOT / 'build/synfig-quality/logs'
    logs.mkdir(parents=True, exist_ok=True)
    (logs / (target.stem + '.log')).write_text(result.stdout + result.stderr, encoding='utf-8')
    if result.returncode or not rendered:
        raise RuntimeError(f'Synfig render failed: {target.name}\n{result.stderr[-1600:]}')


def export(executable, name, preview=False):
    rig = json.loads((HERE / 'rigs' / f'{name}.json').read_text(encoding='utf-8'))
    source = (HERE / rig['source']).resolve()
    w, h = png_size(source)
    if min(w, h) < 800:
        raise ValueError('Animation master must be at least 800 pixels on its shortest side. '
                         'Do not enlarge a low-resolution walking sprite to create a master.')
    project_dir = HERE / 'projects' / name
    project_dir.mkdir(parents=True, exist_ok=True)
    output_dir = ROOT / ('build/synfig-quality/preview' if preview else 'App/Assets/Village/motion')
    output_dir.mkdir(parents=True, exist_ok=True)
    scale = SIZE * 0.8125 / rig['visibleHeight']
    left = (SIZE - w * scale) / 2
    top = SIZE * 0.890625 - rig['footY'] * scale
    filename = os.path.relpath(source, project_dir).replace('\\', '/')

    def coord(p):
        return left + p[0] * scale, SIZE - top - p[1] * scale

    def masked_part(parent, key):
        child = group(parent, key)
        image(child, filename, coord((0, 0)), coord((w, h)))
        mask = ET.SubElement(child, 'layer', type='polygon', active='true', version='0.1', desc=key+' mask')
        param(mask, 'amount', 'real', 1)
        param(mask, 'blend_method', 'integer', 23)  # Synfig BLEND_ALPHA.
        param(mask, 'color', 'color', (1, 1, 1, 1))
        param(mask, 'antialias', 'bool', 'true')
        vertices = ET.SubElement(ET.SubElement(mask, 'param', name='vector_list'), 'dynamic_list', type='vector')
        for point in rig['parts'][key]:
            ET.SubElement(vertices, 'entry').append(value('vector', coord(point)))
        return child

    # Flatten each isolated mask once through Synfig. Applying several alpha masks
    # during transformed group rendering can cut holes in overlapping coat panels.
    for key in rig['parts']:
        isolated = canvas()
        masked_part(isolated, key)
        path = project_dir / f'part-{key}.sif'
        write(isolated, path)
        render(executable, path, project_dir / f'part-{key}.png', '--time', '0f')

    def part(parent, key):
        child = group(parent, key)
        image(child, f'part-{key}.png', (0, SIZE), (SIZE, 0))
        return child

    clips = {}
    for mode, motion in rig['motions'].items():
        project = canvas()
        ET.SubElement(project, 'name').text = f'{name} · {mode} · FadedAI'
        ET.SubElement(project, 'desc').text = 'Original FadedAI artwork. Independent shoulder, elbow and neck pivots.'
        for f in (0, 8, 16, 24, 32):
            ET.SubElement(project, 'keyframe', time=f'{f}f', active='true')
        part(project, 'legs')
        upper = group(project, 'upper body')
        for side in ('left', 'right'):
            arm = group(upper, side + ' shoulder')
            lower = part(arm, side + '_forearm')
            rotate(lower, side+' elbow', rig['joints'][side+'_elbow'], motion.get(side+'_elbow', [[0,0],[32,0]]), coord)
            part(arm, side+'_upper')
            rotate(arm, side+' shoulder', rig['joints'][side+'_shoulder'], motion.get(side+'_shoulder', [[0,0],[32,0]]), coord)
        part(upper, 'torso')
        head = part(upper, 'head')
        rotate(head, 'neck', rig['joints']['neck'], motion.get('neck', [[0,0],[32,0]]), coord)
        rotate(upper, 'waist', rig['joints']['waist'], motion.get('waist', [[0,0],[32,0]]), coord)
        project_path = project_dir / f'{mode}.sif'
        write(project, project_path)
        sheet_path = output_dir / f'{name}-{mode}.png'
        if preview:
            for second in (0, 0.5, 1.0, 1.5):
                render(executable, project_path, output_dir / f'{name}-{mode}-{second}.png', '--time', f'{int(second * FPS)}f')
            print(f'Previewed {name}/{mode}: {SIZE}x{SIZE}', flush=True)
            continue
        pages = []
        for start in range(0, COUNT, PAGE):
            page_path = sheet_path if start == 0 else output_dir / f'{name}-{mode}-{start//PAGE}.png'
            # png-spritesheet calculates its canvas using the SIF time span; CLI
            # time overrides alone still allocate the full original 32-frame strip.
            project.set('begin-time', f'{start}f')
            project.set('end-time', f'{min(COUNT-1,start+PAGE-1)}f')
            page_project = project_dir / f'{mode}-page-{start//PAGE}.sif'
            write(project, page_project)
            render(executable, page_project, page_path, '-t', 'png-spritesheet')
            sw, sh = png_size(page_path)
            if sw != SIZE * PAGE or sh != SIZE:
                raise ValueError(f'Unexpected spritesheet page dimensions: {sw}x{sh}')
            pages.append(page_path.name)
        clips[mode] = {'file': sheet_path.name, 'frames': COUNT, 'fps': FPS,
                       'columns': PAGE, 'loop': mode != 'greeting',
                       'framesPerPage': PAGE, 'pages': pages}
        if mode == 'idle':
            render(executable, project_path, output_dir / f'{name}-poster.png', '--time', '0f')
        if mode == 'greeting':
            render(executable, project_path, ROOT / 'build/synfig-quality/preview' / f'{name}-wave.png', '--time', '16f')
        print(f'Rendered {name}/{mode}: {len(pages)} pages, {COUNT} frames', flush=True)
    manifest = {'version': 1, 'character': name, 'frameWidth': SIZE, 'frameHeight': SIZE,
                'directions': [0], 'clips': clips, 'sourceSHA256': hashlib.sha256(source.read_bytes()).hexdigest()}
    if not preview:
        (output_dir / f'{name}.json').write_text(json.dumps(manifest, indent=2)+'\n', encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--synfig', required=True, type=Path)
    parser.add_argument('--character', default='adam')
    parser.add_argument('--preview', action='store_true', help='Render four inspection frames per clip, without changing app assets')
    args = parser.parse_args()
    names = sorted(p.stem for p in (HERE / 'rigs').glob('*.json')) if args.character == 'all' else [args.character]
    for name in names:
        export(args.synfig.resolve(), name, preview=args.preview)
