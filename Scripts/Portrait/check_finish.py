"""Check the crown and ends pass against the previous six native portrait packages."""
import json
import sys
from pathlib import Path


def separate_guides(package):
    scene = json.loads((package / 'scene.json').read_bytes())
    names = {obj['id']: obj['name'] for obj in scene['objects']}
    grooms = scene.pop('grooms')
    guides = {names[g['hostID']]: g['data'] for g in grooms}
    assert len(guides) == len(grooms), f'Duplicate groom name in {package}'
    return scene, guides


def verify(source, output):
    for subject, changed in (
        ('Lee', {'Scalp', 'Hairline', 'Part', 'Layered part'}),
        ('Mira', {'Scalp', 'Swept fringe'}),
    ):
        reference = None
        for angle in ('front', 'threeQuarter', 'profile'):
            filename = f'{subject}-{angle}-Rim.macpoly'
            before, after = source / filename, output / filename
            old, original = separate_guides(before)
            new, revised = separate_guides(after)
            assert old == new, f'Unexpected scene change in {filename}'
            assert original.keys() == revised.keys()
            assert {k for k in original if original[k] != revised[k]} == changed, filename
            for folder in ('images', 'materials', 'meshes'):
                inputs = {p.name for p in (before / folder).iterdir()}
                assert inputs == {p.name for p in (after / folder).iterdir()}
                for name in inputs:
                    assert (before / folder / name).read_bytes() == (after / folder / name).read_bytes(), name
            assert (before / 'render.json').read_bytes() == (after / 'render.json').read_bytes()
            if reference is not None:
                assert revised == reference, f'Guide mismatch in {filename}'
            reference = revised
            print(filename, 'matched')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
