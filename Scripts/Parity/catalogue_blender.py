"""Collect factory metadata in a disposable Blender process. No project is opened."""
import ast
import inspect
import json
import math
from pathlib import Path
import runpy
import sys
import textwrap
from types import SimpleNamespace

import bpy
from bl_ui.space_toolsystem_common import ToolSelectPanelHelper


entries = {}


def add(kind, name, **fields):
    key = f"{kind}:{name}"
    if not name or key in entries:
        raise ValueError(f"Invalid or duplicate reference: {key}")
    entries[key] = fields


def value(v):
    if v is None or isinstance(v, (str, int, bool)):
        return v
    if isinstance(v, float):
        return v if math.isfinite(v) else str(v)
    if isinstance(v, set):
        return sorted(v)
    if isinstance(v, bpy.types.OperatorProperties):
        return {k: value(getattr(v, k)) for k in v.keys() if hasattr(v, k)}
    if isinstance(v, bpy.types.ID):
        return v.bl_rna.identifier
    return [value(x) for x in v]


def property_info(p):
    info = dict(type=p.type, label=p.name, readOnly=p.is_readonly, hidden=p.is_hidden,
                required=p.is_required, subtype=p.subtype)
    if p.type in ('POINTER', 'COLLECTION'):
        info["target"] = p.fixed_type.identifier if p.fixed_type else None
    elif p.type == 'ENUM':
        info["default"] = value(p.default_flag if p.is_enum_flag else p.default)
        info["choices"] = [e.identifier for e in p.enum_items if e.identifier]
        info["flag"] = p.is_enum_flag
    else:
        info["default"] = value(p.default_array if getattr(p, 'is_array', False) else p.default)
    if p.type in ('FLOAT', 'INT'):
        info["range"] = [value(p.hard_min), value(p.hard_max)]
    return info


def operators():
    for group in dir(bpy.ops):
        module = getattr(bpy.ops, group)
        for name in dir(module):
            key = f"{group}.{name}"
            rna = getattr(module, name).get_rna_type()
            add("operator", key, label=rna.name)
            for prop in rna.properties:
                if prop.identifier != 'rna_type':
                    add("option", key + "." + prop.identifier, **property_info(prop))


class LayoutRecorder:
    """Record direct layout requests, never execute the operators."""
    def __init__(self):
        self.calls = []

    def __getattr__(self, method):
        def log(*args, **kwargs):
            if method.startswith(("operator", "menu", "popover")) and args and isinstance(args[0], str):
                self.calls.append([method, args[0], kwargs.get("text")])
            return self
        return log


def menu(typ):
    # Capture static literal dispatches in context-dependent branches as well.
    links = set()
    try:
        tree = ast.parse(textwrap.dedent(inspect.getsource(typ)))
    except (OSError, TypeError):
        tree = None
    if tree:
        for call in ast.walk(tree):
            if (isinstance(call, ast.Call) and isinstance(call.func, ast.Attribute)
                    and call.func.attr.startswith(('operator', 'menu', 'popover'))
                    and call.args and isinstance(call.args[0], ast.Constant)
                    and isinstance(call.args[0].value, str)):
                links.add(call.args[0].value)
    info = dict(label=typ.bl_label, literalTargets=sorted(links), staticSource=tree is not None)
    # Factory startup gives us a real cube and viewport context, but no windows
    # for dialog, paint or edit-mode menus. Do not infer visibility from source.
    if typ.__name__ in ('TOPBAR_MT_file', 'TOPBAR_MT_file_import', 'TOPBAR_MT_file_export',
                        'VIEW3D_MT_view', 'VIEW3D_MT_add', 'VIEW3D_MT_object'):
        layout = LayoutRecorder()
        area = next(a for a in bpy.context.screen.areas if a.type == 'VIEW_3D')
        with bpy.context.temp_override(area=area):
            typ.draw(SimpleNamespace(layout=layout), bpy.context)
        info["factoryLayout"] = layout.calls
    return info


def types_and_nodes():
    T = bpy.types
    trees = {k: bpy.data.node_groups.new('Catalogue', k+'NodeTree')
             for k in ('Geometry', 'Compositor', 'Texture', 'Shader')}
    for name in dir(T):
        typ = getattr(T, name)
        if not isinstance(typ, type) or not hasattr(typ, 'bl_rna'):
            continue
        rna = typ.bl_rna
        if issubclass(typ, T.Operator):
            continue  # indexed by public action ID above
        props = {p.identifier: property_info(p) for p in rna.properties
                 if p.identifier != 'rna_type' and (not rna.base or p.identifier not in rna.base.properties)}
        common = dict(properties=props, base=rna.base.identifier if rna.base else None)
        if issubclass(typ, T.Menu) and typ != T.Menu:
            add('menu', name, **common, **menu(typ))
        elif issubclass(typ, T.Panel) and typ != T.Panel:
            add('panel', name, **common, label=typ.bl_label, space=typ.bl_space_type)
        elif issubclass(typ, T.Node) and typ.is_registered_node_type():
            family = next((k for k in trees if name.startswith(k+'Node')), 'Geometry')
            tree = trees[family]
            node = tree.nodes.new(name)
            add('node', name, tree=family, label=node.bl_label, **common)
            for direction, sockets in [('in', node.inputs), ('out', node.outputs)]:
                for index, s in enumerate(sockets):
                    add('socket', f'{name}.{direction}.{s.identifier}', label=s.name, order=index,
                        type=s.bl_idname, multi=s.is_multi_input, enabled=s.enabled,
                        default=value(getattr(s, 'default_value', None)))
            tree.nodes.remove(node)
        else:
            add('rna', name, **common)
    for kind, cls in [('editor', T.Area), ('modifier', T.Modifier), ('constraint', T.Constraint)]:
        for item in cls.bl_rna.properties['type'].enum_items:
            if item.identifier:
                add(kind, item.identifier, label=item.name)


def tools_and_shortcuts():
    for panel in ToolSelectPanelHelper.__subclasses__():
        for mode, tools in panel.tools_all():
            for tool in panel._tools_flatten_with_dynamic(tools, context=None):
                if tool is not None:
                    add('tool', f"{panel.bl_space_type}.{mode or 'ALL'}.{tool.idname}",
                        label=tool.label, operator=tool.operator)

    # Most default keymaps are empty in background mode. Build the installed
    # preset including the macOS modifier conversion, with factory preferences.
    preset = Path(bpy.utils.system_resource('SCRIPTS')) / 'presets/keyconfig/Blender.py'
    runpy.run_path(str(preset), run_name='__main__')
    for km in bpy.context.window_manager.keyconfigs['Blender'].keymaps:
        bindings = {}
        for item in km.keymap_items:
            action = item.idname or item.propvalue
            binding = {k: getattr(item, k) for k in ('type', 'value', 'direction', 'alt', 'shift',
                       'ctrl', 'oskey', 'any', 'key_modifier', 'active', 'repeat')}
            if item.properties:
                binding["parameters"] = {k: value(getattr(item.properties, k))
                                         for k in item.properties.keys() if hasattr(item.properties, k)}
            bindings.setdefault(action, []).append(binding)
        add('keymap', km.name, space=km.space_type, region=km.region_type, modal=km.is_modal)
        for action, variants in bindings.items():
            add('gesture', f'{km.name}/{action}', action=action, variants=variants)


operators()
types_and_nodes()
tools_and_shortcuts()
snapshot = dict(schema=1, version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                platform=sys.platform, entries=entries)
Path(sys.argv[sys.argv.index('--') + 1]).write_text(
    json.dumps(snapshot, sort_keys=True, allow_nan=False, separators=(',', ':')) + '\n')
