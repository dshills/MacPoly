"""Verify MacPoly's native packed textures with optional independent Blender readback."""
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


def verify_in_blender(output, plan):
    import bpy
    table = json.loads(plan.read_text())
    bpy.ops.wm.open_mainfile(filepath=str(output), use_scripts=False, load_ui=True)
    if not bpy.context.scene.objects:
        raise ValueError("Expected an editable scene")
    for name, item in table.items():
        if not item['image']:
            continue
        tree = bpy.data.materials[name].node_tree
        target = next(node for node in tree.nodes if node.type == 'OUTPUT_MATERIAL' and node.is_active_output)
        surface, = target.inputs['Surface'].links
        shader = surface.from_node
        color, = shader.inputs['Base Color'].links
        if (shader.type != 'BSDF_PRINCIPLED' or color.from_node.type != 'TEX_IMAGE' or
                color.from_socket.name != 'Color'):
            raise ValueError(f"Incorrect material links for {name}")
        image = color.from_node.image
        packed = image.packed_file
        if (not packed or hashlib.sha256(packed.data).hexdigest() != Path(item['image']).stem or
                image.colorspace_settings.name != 'sRGB' or not all(image.size)):
            raise ValueError(f"Packed image readback failed for {name}")
        for key, expected in (('Metallic', item['metallic']), ('Roughness', item['roughness']),
                              ('Alpha', item['color'][3])):
            if not math.isclose(shader.inputs[key].default_value, expected, abs_tol=1e-6):
                raise ValueError(f"Incorrect {key} on {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cli', default='macpoly')
    parser.add_argument('--blender', help='Optionally reopen the staged file with this Blender 5.3 executable')
    parser.add_argument('--accept-losses', required=True, action='store_true')
    args = parser.parse_args()
    source = args.source.resolve()
    dest = args.output.absolute()
    if os.path.lexists(dest) or dest.suffix != '.blend' or source in dest.resolve().parents:
        parser.error('Choose a new .blend file outside the source package')
    with tempfile.TemporaryDirectory(dir=dest.parent) as folder:
        root = Path(folder)
        output, check = root / 'Packed.blend', root / 'Check.macpoly'
        subprocess.run([args.cli, 'blend', 'save', source, output, '--accept-losses'], check=True)
        table = materials(source)
        images = {m['image'] for m in table.values() if m['image']}
        if not images:
            parser.error('No supported base color textures')
        if args.blender:
            plan = root / 'plan.json'
            plan.write_text(json.dumps(table))
            subprocess.run([args.blender, '-b', '--factory-startup', '--disable-autoexec', '--python-exit-code', '1',
                            '--python', Path(__file__).resolve(), '--', output, plan],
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
        verify_in_blender(*map(Path, sys.argv[sys.argv.index('--') + 1:]))
    else:
        main()
