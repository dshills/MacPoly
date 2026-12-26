"""Exercise a single shared Color network across three independent shader finishes."""
import argparse
from pathlib import Path
import statistics
import subprocess
import sys
import time


def blender_case(root):
    import bpy

    bpy.ops.wm.read_factory_settings(use_empty=True)
    group = bpy.data.node_groups.new('Stone', 'ShaderNodeTree')
    group.interface.new_socket(name='Color', in_out='OUTPUT', socket_type='NodeSocketColor')
    nodes = group.nodes
    coords, wave, ramp, out = [nodes.new(k) for k in (
        'ShaderNodeTexCoord', 'ShaderNodeTexWave', 'ShaderNodeValToRGB', 'NodeGroupOutput')]
    for i, node in enumerate((coords, wave, ramp, out)):
        node.location = (i * 300, 0)
    wave.inputs['Scale'].default_value = 6
    wave.inputs['Distortion'].default_value = 6.5
    group.links.new(coords.outputs['UV'], wave.inputs['Vector'])
    group.links.new(wave.outputs['Fac'], ramp.inputs['Fac'])
    group.links.new(ramp.outputs['Color'], out.inputs['Color'])
    for i, name in enumerate(('Matte', 'Satin', 'Lustre')):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=144, ring_count=96, radius=.94,
                                             location=(2.3 * (i-1), 0, 1.32 if i == 1 else 1.08))
        bpy.ops.object.shade_smooth()
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        tree = mat.node_tree
        node = tree.nodes.new('ShaderNodeGroup')
        node.node_tree = group
        surface = tree.nodes.get('Principled BSDF')
        node.location = (surface.location.x - 300, surface.location.y)
        surface.inputs['Metallic'].default_value = (0, .22, .87)[i]
        surface.inputs['Roughness'].default_value = (.78, .33, .13)[i]
        tree.links.new(node.outputs['Color'], surface.inputs['Base Color'])
        bpy.context.object.data.materials.append(mat)

    def edit(jade):
        a, b = ramp.color_ramp.elements
        a.color = (.005, .07, .065, 1) if jade else (.16, .022, .021, 1)
        b.color = (.14, .75, .53, 1) if jade else (1, .45, .13, 1)
        bpy.context.view_layer.update()
    edit(False)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / 'Amber.blend'))
    times = []
    for i in range(11):
        start = time.perf_counter()
        edit(i % 2 == 0)
        if i:
            times.append((time.perf_counter() - start) * 1000)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / 'Jade.blend'))
    bpy.ops.wm.open_mainfile(filepath=str(root / 'Jade.blend'), load_ui=False, use_scripts=False)
    owner = bpy.data.node_groups['Stone']
    for obj in bpy.context.scene.objects:
        shader = obj.active_material.node_tree.nodes['Principled BSDF']
        assert shader.inputs['Base Color'].links[0].from_node.node_tree == owner
    assert len(bpy.context.scene.objects) == 3
    assert abs(next(n for n in owner.nodes if n.type == 'VALTORGB').color_ramp.elements[1].color[1] - .75) < 1e-4
    print('SHARED_COLOR blender', bpy.app.version_string, 'median_ms', statistics.median(times), times,
          '3 users. Blender times a graph update, without MacPoly’s image bake.')


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--products', required=True, type=Path, help='Directory with MacPoly static libraries and CLI')
    p.add_argument('--output', required=True, type=Path, help='A fresh directory')
    p.add_argument('--blender', default='/Applications/Blender.app/Contents/MacOS/Blender')
    p.add_argument('--independent', action='store_true', help='Edit each material individually for the baseline')
    p.add_argument('--render', action='store_true')
    args = p.parse_args()
    products, root, script = args.products.resolve(), args.output.resolve(), Path(__file__).resolve()
    root.mkdir(parents=True, exist_ok=False)
    subprocess.run(['swiftc', '-I', products, '-I', products / 'include', '-I', products / 'include/PolyGeometry',
                    '-module-cache-path', root / 'modules', '-L', products, '-lPolyStorage', '-lPolyEvaluation',
                    '-lPolyCore', '-lPolyGeometry', '-lc++', *([] if args.independent else ['-D', 'LINKED']),
                    script.with_suffix('.swift'), '-o', root / 'driver'], check=True)
    subprocess.run([root / 'driver', root], check=True)
    subprocess.run([args.blender, '--background', '--factory-startup', '--disable-autoexec', '--python-exit-code',
                    '1', '--python', script, '--', root], check=True)
    if args.render:
        for name in ('Amber', 'Jade'):
            subprocess.run([products / 'macpoly', 'render', root / (name + '.macpoly'), '--frame', '0',
                            '--engine', 'pathtracer', '--spp', '48', '--bounces', '4', '--width', '1536',
                            '--height', '672', '--output', root / (name + '.png')], check=True)


if __name__ == '__main__':
    if 'bpy' in sys.modules:
        blender_case(Path(sys.argv[-1]))
    else:
        main()
