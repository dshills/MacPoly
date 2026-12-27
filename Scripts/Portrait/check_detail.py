"""Compare six native portrait packages with the original rim-lit series."""
import json
import sys
from pathlib import Path


def verify(source, output):
    for name in ('Lee', 'Mira'):
        reference = None
        for view in ('front', 'threeQuarter', 'profile'):
            filename = f'{name}-{view}-Rim.macpoly'
            old, new = source / filename, output / filename
            original, result = (json.loads((d / 'scene.json').read_bytes()) for d in (old, new))
            for key in original.keys() - {'objects', 'collections', 'resources', 'grooms'}:
                assert original[key] == result[key], (filename, key)
            assert all(o in result['objects'] for o in original['objects'])
            assert all(g in result['grooms'] for g in original['grooms'])
            assert (old / 'render.json').read_bytes() == (new / 'render.json').read_bytes()
            for folder in ('images', 'meshes', 'materials'):
                for p in (old / folder).iterdir():
                    q = new / folder / p.name
                    if folder == 'materials':
                        material = json.loads(p.read_bytes())
                        if material['name'] == 'Undercoat':
                            material['roughnessFactor'] = 0.94
                            assert json.loads(q.read_bytes()) == material
                            continue
                    assert p.read_bytes() == q.read_bytes(), (filename, p)
            names = {o['id']: o['name'] for o in result['objects']}
            guides = {names[g['hostID']]: g['data'] for g in result['grooms']}
            added = set(guides) - {names[g['hostID']] for g in original['grooms']}
            expected = {'Soft hairline', 'Layered part', 'Swept fringe'}
            if name == 'Lee':
                expected.add('Taper')
            assert added == expected, (filename, added)
            if reference is not None:
                assert guides == reference, f'Guide mismatch in {filename}'
            reference = guides
            print(filename, len(guides), 'layers OK')


if __name__ == '__main__':
    verify(Path(sys.argv[1]), Path(sys.argv[2]))
