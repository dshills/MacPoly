"""Offline check of the gallery's saved MacPoly package and original PNG outputs."""
from pathlib import Path
from hashlib import sha256
from collections import Counter
import sys, json, struct, zlib
root=Path(sys.argv[1]) if len(sys.argv)>1 else Path('.')
doc=root/'Last Train.macpoly'
def read(p): return json.loads((doc/p).read_text())
manifest=read('manifest.json')
for item in manifest['inventory']:
    x=(doc/item['path']).read_bytes()
    assert len(x)==item['bytes'] and sha256(x).hexdigest()==item['sha256'],item['path']
scene=read('scene.json'); settings=read('render.json')
objects={o['id']:o for o in scene['objects']}
assert len(objects)==len(scene['objects'])
assert scene['activeCameraID']==settings['activeCameraID']
assert objects[settings['activeCameraID']]['name']=='Midnight'
assert (settings['width'],settings['height'])==(3200,4000)
collections={c['id']:c for c in scene['collections']}
for key,o in objects.items():
    assert key in collections[o['collectionID']]['objectIDs']
    for m in o.get('materialSlots',[]):
        assert m in scene['resources']['materialIDs']
assert len(scene['resources']['imageResources'])==47
assert len(scene['grooms'])==14
for name in ('Priya','Kenji','Amara','Evan'):
    parent=next(o for o in objects.values() if o['name']==name)
    children=[o for o in objects.values() if o.get('parentID')==parent['id']]
    assert any(o['name']==name+' • Head II' for o in children)
    assert any(o['name']=='Street - '+name+' eye light' for o in objects.values())
    assert sum('Hair' in o['name'] for o in children)>=3
images={i['id']:i['sha256'] for i in scene['resources']['imageResources']}
hits=Counter()
for f in (doc/'materials').glob('*.json'):
    mat=json.loads(f.read_text())
    for key,tex in mat.get('textures',{}).items():
        assert images[tex['imageID']]==tex['imageSHA256']
        hits[key]+=1
assert hits==Counter(normal=52,emissive=5,baseColor=60,metallicRoughness=28),hits
angles={o['name']:o for o in objects.values() if o['kind']=='camera'}
assert {k:v['camera']['focalLengthMM'] for k,v in angles.items()}=={'Between trains':83,'Midnight':25.1,'Arcade':27.2,'Umbrella':131,'Supper':78}
assert len(set(tuple(v['transform']['translation']) for k,v in angles.items() if k!="Between trains"))==1
assert len([it for it in manifest['inventory'] if it['path'].endswith('.mpvolumes')])==2
assert {o['name'] for o in objects.values() if o.get('volume')}=={'Broth','Exhaust'}
assert settings['realistic']['fStop']==6.3
maps=list((root/'Workshop').glob('*.jpg'))+[root/'Workshop'/file for file in ('Wear.png','Film.png','Lettering.png','Serge.png','SergeNormal.png','Knit.png','KnitNormal.png')]
if (root/'Workshop').is_dir():
    assert set(images.values())>={sha256(file.read_bytes()).hexdigest() for file in maps}

print('Verified' ,len(manifest['inventory']),'inventory entries and',Counter(o['kind'] for o in scene['objects']))
print('Views:',[o['name'] for o in objects.values() if o['kind']=='camera'])
def image(p):
    data=p.read_bytes()
    assert data.startswith(b'\x89PNG\r\n\x1a\n')
    i=8
    while i<len(data):
        length=struct.unpack_from('>I',data,i)[0];kind=data[i+4:i+8]
        block=data[i+4:i+8+length]
        assert zlib.crc32(block)==struct.unpack_from('>I',data,i+8+length)[0]
        if kind==b'IHDR':w,h=struct.unpack_from('>II',block,4)
        i+=12+length
    assert kind==b'IEND' and i==len(data)
    assert (w,h)=={"Priya":(1280,1600),"Midnight":(3200,4000),"Arcade":(2304,1440),"Umbrella":(1600,2000),"Supper":(1920,1200)}[p.stem]
    print(p.name,w,h,sha256(data).hexdigest()[:12])
if len(sys.argv)>1:
    for name in ['Priya','Umbrella','Supper','Midnight','Arcade']:
        image(root/(name+'.png'))
