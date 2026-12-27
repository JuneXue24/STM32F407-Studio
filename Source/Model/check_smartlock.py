"""Validate exported geometry and render the bundled viewer without a browser."""
import argparse,json,struct,tempfile,subprocess
from pathlib import Path
from io import BytesIO
from PIL import Image
import numpy as np

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--no-write',action='store_true',help='verify all renders without replacing documentation PNGs')
args=parser.parse_args()
root=Path(__file__).resolve().parents[2]/'docs/smartlock'
raw=(root/'SmartLock.glb').read_bytes()
magic,version,length,n=struct.unpack_from('<4sIII',raw)
assert (magic,version,length)==(b'glTF',2,len(raw))
g=json.loads(raw[20:20+n])
def data(i):
    v=g['bufferViews'][i]
    start=28+n+v['byteOffset']
    return raw[start:start+v['byteLength']]
def values(i):
    a=g['accessors'][i]
    return np.frombuffer(data(a['bufferView']),{5126:'<f4',5123:'<u2',5125:'<u4'}[a['componentType']])
meta=json.loads((root/'SmartLock.json').read_text())['components']
assert [x['extras'] for x in g['nodes']]==meta
assert len({x['componentID'] for x in meta})==len(meta)
triangles=0
for mesh in g['meshes']:
    for p in mesh['primitives']:
        pts=values(p['attributes']['POSITION']).reshape(-1,3)
        idx=values(p['indices'])
        assert np.isfinite(pts).all() and idx.max()<len(pts) and len(idx)%3==0
        triangles+=len(idx)//3
print(len(meta),'nodes',triangles,'triangles')
with tempfile.TemporaryDirectory() as folder:
    d=Path(folder)
    sizes=[]
    for i,image in enumerate(g['images']):
        im=Image.open(BytesIO(data(image['bufferView']))).convert('RGBA')
        sizes.append(im.size)
        (d/f'{i}.rgba').write_bytes(im.tobytes())
    (d/'images.json').write_text(json.dumps(sizes))
    frame=Image.open(root/'LCD-probe.png')
    assert frame.size==(240,240)
    (d/'probe.rgb').write_bytes(frame.convert('RGB').tobytes())
    subprocess.run(['node',Path(__file__).with_suffix('.mjs'),d],check=True)
    for name in ['three','front','back','side','iso','LCD-front']:
        img=Image.frombytes('RGBA',(1580,1080),(d/f'{name}.rgba').read_bytes())
        assert img.getbbox() and not any(a==0 for a in img.getbbox()[:2])
        bg=Image.new('RGB',img.size,'#edf1f5')
        bg.paste(img,mask=img.getchannel('A'))
        if not args.no_write:
            bg.save(root/f'{name}.png')

# Broad-phase geometry regression. Exempt the assembled cable contacts, the
# chip's own leads and the empty corners of the round speaker's bounding box.
from itertools import combinations
for a,b in combinations(meta[1:],2):
    left,right=a['referenceDesignator'],b['referenceDesignator']
    if left=='U1' and right.startswith('U1.'):
        continue
    low,high=np.asarray(a['boundsMeters'])*1000
    lo,hi=np.asarray(b['boundsMeters'])*1000
    overlap=np.minimum(high,hi)-np.maximum(low,lo)
    if min(overlap)<.05:
        continue
    if (left,right)==('U5','BZ1'):
        center=(lo+hi)[:2]/2
        assert np.linalg.norm(center-np.clip(center,low[:2],high[:2]))>11.4
        continue
    assert (left,right) in [('LCD','P1'),('MG200','J5'),('J5','Q5')],(left,right,overlap)
print('Bounding-box checks passed with documented assembly exclusions.')
