"""Blender background probe for editor assignment and split behavior. Never saves startup state."""
import json
import sys
from pathlib import Path

import bpy

screen = bpy.context.screen
view = next(a for a in screen.areas if a.type == 'VIEW_3D')
original = len(screen.areas)
result = dict(version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
              exposesEmpty='EMPTY' in view.bl_rna.properties['type'].enum_items)
view.type = 'EMPTY'
result['afterEmpty'] = view.type
view.type = 'VIEW_3D'
with bpy.context.temp_override(area=view):
    split = bpy.ops.screen.area_split(direction='VERTICAL', factor=.6)
result['split'] = sorted(split)
result['added'] = len(screen.areas)-original
views = [a for a in screen.areas if a.type == 'VIEW_3D']
if len(views) >= 2:
    views[-1].type = 'OUTLINER'
    result['substitution'] = [views[0].type, views[-1].type]
path = Path(sys.argv[sys.argv.index('--')+1])
path.write_text(json.dumps(result, sort_keys=True, indent=2)+'\n')
print(result)
