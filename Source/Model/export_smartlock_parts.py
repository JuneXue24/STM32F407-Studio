"""Split the verified assembly into GLBs sharing a common board origin."""
import json
from pathlib import Path
import struct
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
from copy import deepcopy

out = Path(__file__).resolve().parents[2] / 'docs/smartlock'
data = (out/'SmartLock.glb').read_bytes()
length = struct.unpack_from('<I',data,12)[0]
source = json.loads(data[20:20+length])
binary = memoryview(data)[28+length:]


def extract(nodes):
    result = {'asset': source['asset'], 'scene': 0, 'scenes':[{'nodes':list(range(len(nodes)))}],
              'nodes':[], 'meshes':[], 'accessors':[], 'materials':[], 'bufferViews':[]}
    stream = bytearray()
    remap = {}

    def include(kind, idx):
        key = kind,idx
        if key in remap:
            return remap[key]
        item = deepcopy(source[kind][idx])
        if kind == 'bufferViews':
            pos = item['byteOffset']
            stream.extend(bytes(-len(stream)%4))
            item['byteOffset'] = len(stream)
            stream.extend(binary[pos:pos+item['byteLength']])
        elif kind in ('images','accessors'):
            item['bufferView'] = include('bufferViews',item['bufferView'])
        elif kind == 'textures':
            item['source'] = include('images',item['source'])
            item['sampler'] = include('samplers',item['sampler'])
        elif kind == 'materials':
            tex = item['pbrMetallicRoughness'].get('baseColorTexture')
            if tex is not None:
                tex['index'] = include('textures',tex['index'])
        dest = result.setdefault(kind,[])
        remap[key] = len(dest)
        dest.append(item)
        return remap[key]

    for node in nodes:
        mesh = deepcopy(source['meshes'][node['mesh']])
        for part in mesh['primitives']:
            part['attributes'] = {k:include('accessors',v) for k,v in part['attributes'].items()}
            part['indices'] = include('accessors',part['indices'])
            part['material'] = include('materials',part['material'])
        result['nodes'].append(dict(node,mesh=len(result['meshes'])))
        result['meshes'].append(mesh)
    result['buffers'] = [{'byteLength':len(stream)}]
    header = json.dumps(result,ensure_ascii=False,separators=(',',':')).encode()
    header += b' '*(-len(header)%4)
    stream.extend(bytes(-len(stream)%4))
    return (struct.pack('<4sIIII',b'glTF',2,28+len(header)+len(stream),len(header),0x4e4f534a)
            +header+struct.pack('<II',len(stream),0x004e4942)+stream)


nodes=source['nodes']
with ZipFile(out/'SmartLock-parts.zip','w') as archive:
    for node in nodes:
        name=node['name']
        if name.startswith('U1.'):
            continue
        group=[node]
        if name=='U1':
            group += [n for n in nodes if n['name'].startswith('U1.')]
        archive.writestr(ZipInfo(name+'.glb'),extract(group),compress_type=ZIP_DEFLATED)
with ZipFile(out/'SmartLock-parts.zip') as archive:
    assert archive.testzip() is None
    names=[]
    for path in archive.namelist():
        buf=archive.read(path)
        assert struct.unpack_from('<4sII',buf)==(b'glTF',2,len(buf))
        size=struct.unpack_from('<I',buf,12)[0]
        obj=json.loads(buf[20:20+size])
        names.extend(n['name'] for n in obj['nodes'])
        for view in obj['bufferViews']:
            assert view['byteOffset']+view['byteLength']<=len(buf)-28-size
    assert sorted(names)==sorted(n['name'] for n in nodes)
    print(len(archive.namelist()),'assets /',len(names),'nodes')
