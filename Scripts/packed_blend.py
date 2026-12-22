"""Opt-in Blender 5.3 bridge for MacPoly's default UV base color textures."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def materials(package):
    inventory = json.loads((package / 'manifest.json').read_bytes())['inventory']
    entries = {item['path']: item['sha256'] for item in inventory}
    result = {}
    for path, digest in entries.items():
        if not re.fullmatch(r'materials/[a-f0-9-]+\.json', path):
            continue
        data = (package / path).read_bytes()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Material changed during export')
        mat = json.loads(data)
        name = mat['name']
        if name in result:
            raise ValueError('Please give each material a unique name')
        tex = mat.get('textures', {}).get('baseColor')
        image = None
        if tex:
            if (tex['texCoord'] != 0 or tex['colorSpace'] != 'srgb' or
                    tex['sampler'] != dict(wrapS='repeat', wrapT='repeat', minFilter='linear', magFilter='linear') or
                    mat['baseColorFactor'][:3] != [1, 1, 1] or tex.get('transform') or tex.get('tiles')):
                raise ValueError(f'{name} needs untinted, default sRGB sampling on UV0')
            sha = tex['imageSHA256']
            image = f"images/{sha}.{tex['imageExtension']}"
            if (not re.fullmatch(r'images/[0-9a-f]{64}\.(png|jpe?g)', image) or entries.get(image) != sha or
                    (package / image).resolve().parent != package / 'images' or
                    hashlib.sha256((package / image).read_bytes()).hexdigest() != sha):
                raise ValueError('Invalid or changed image')
        result[name] = dict(image=image, color=mat['baseColorFactor'],
                            metallic=mat['metallicFactor'], roughness=mat['roughnessFactor'])
    return result


def pack(source, plan, output):
    import bpy
    table = json.loads(plan.read_text())
    bpy.ops.wm.open_mainfile(filepath=str(source), use_scripts=False, load_ui=True)
    objects = sorted(obj.name for obj in bpy.context.scene.objects)
    if not objects:
        raise ValueError("Expected an editable scene")
    cache = {}
    for name, item in table.items():
        if not item['image']:
            continue
        mat = bpy.data.materials[name]
        if mat.node_tree is None:
            old = mat
            old.name = 'MacPoly replaced material'
            mat = bpy.data.materials.new(name)
            old.user_remap(mat)
            bpy.data.materials.remove(old)
        tree = mat.node_tree
        tree.nodes.clear()
        output_node = tree.nodes.new('ShaderNodeOutputMaterial')
        shader = tree.nodes.new('ShaderNodeBsdfPrincipled')
        shader.location = (-320, 0)
        shader.inputs['Roughness'].default_value = item['roughness']
        shader.inputs['Metallic'].default_value = item['metallic']
        shader.inputs['Alpha'].default_value = item['color'][3]
        tex = tree.nodes.new('ShaderNodeTexImage')
        tex.location = (-690, 0)
        name = Path(item['image']).name
        if name not in cache:
            image = bpy.data.images.load(str(plan.parent / name))
            image.filepath_raw = '//' + name
            image.pack(data=(plan.parent / name).read_bytes(), data_len=(plan.parent / name).stat().st_size)
            cache[name] = image
        tex.image = cache[name]
        tree.links.new(tex.outputs['Color'], shader.inputs['Base Color'])
        tree.links.new(shader.outputs['BSDF'], output_node.inputs['Surface'])
    bpy.ops.wm.save_as_mainfile(filepath=str(output), compress=False, relative_remap=False)
    bpy.ops.wm.open_mainfile(filepath=str(output), use_scripts=False, load_ui=True)
    if objects != sorted(obj.name for obj in bpy.context.scene.objects):
        raise ValueError("Reopened Blender object list differs")
    for name, item in table.items():
        if item['image']:
            nodes = bpy.data.materials[name].node_tree.nodes
            image = next(node.image for node in nodes if node.type == 'TEX_IMAGE')
            packed = image.packed_file
            if not packed or hashlib.sha256(packed.data).hexdigest() != Path(item['image']).stem:
                raise ValueError(f"Packed image readback failed for {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cli', default='macpoly')
    parser.add_argument('--blender', default='/Applications/Blender.app/Contents/MacOS/Blender')
    parser.add_argument('--accept-losses', required=True, action='store_true')
    args = parser.parse_args()
    source = args.source.resolve()
    dest = args.output.absolute()
    if os.path.lexists(dest) or dest.suffix != '.blend' or source in dest.resolve().parents:
        parser.error('Choose a new .blend file outside the source package')
    with tempfile.TemporaryDirectory(dir=dest.parent) as folder:
        root = Path(folder)
        stage, output, check = root / 'Base.blend', root / 'Packed.blend', root / 'Check.macpoly'
        subprocess.run([args.cli, 'blend', 'save', source, stage, '--accept-losses'], check=True)
        table = materials(source)
        images = {m['image'] for m in table.values() if m['image']}
        if not images:
            parser.error('No supported base color textures')
        for path in images:
            (root / Path(path).name).write_bytes((source / path).read_bytes())
        plan = root / 'plan.json'
        plan.write_text(json.dumps(table))
        subprocess.run([args.blender, '-b', '--factory-startup', '--disable-autoexec', '--python-exit-code', '1',
                        '--python', Path(__file__).resolve(), '--', stage, plan, output],
                       check=True, env=dict(os.environ, HOME=folder, BLENDER_USER_RESOURCES=folder))
        subprocess.run([args.cli, 'blend', 'convert', output, check, '--accept-losses'], check=True, stdout=subprocess.PIPE)
        returned = materials(check)
        for name, original in table.items():
            if not original['image']:
                continue
            back = returned[name]
            if (back['image'] != original['image'] or any(not math.isclose(original[k], back[k], abs_tol=1e-6)
                    for k in ('roughness', 'metallic')) or
                    not math.isclose(original['color'][3], back['color'][3], abs_tol=1e-6)):
                raise ValueError(f'Packed material failed readback for {name}')
        os.link(output, dest)
        print(f'Verified {len(images)} packed image(s) in {dest}')


if __name__ == '__main__':
    if 'bpy' in sys.modules and '--' in sys.argv:
        pack(*map(Path, sys.argv[sys.argv.index('--') + 1:]))
    else:
        main()
