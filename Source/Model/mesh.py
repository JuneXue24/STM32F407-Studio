"""A small, indexed glTF mesh builder. Author coordinates follow the front PCB photo."""
from collections import defaultdict
from io import BytesIO
import json
import math
import struct
import numpy as np

W, H = 90, 116
THICK = 1.65
HOLES = [(3.8,4.1,1.55),(85.4,3.2,1.55),(4.5,112.7,1.55),(85.6,112.4,1.55),
         (23.2,79.5,1.45),(65.1,78.8,1.45),(20.3,94.5,1.4),(68.5,93.3,1.4)]

def circular(x, y, r, n=28):
    return [(x+r*math.cos(math.tau*i/n), y+r*math.sin(math.tau*i/n)) for i in range(n)]

def rounded(x, y, w, h, r, steps=3):
    r = min(r, w*.49, h*.49)
    if r <= .001:
        return [(x-w/2,y-h/2),(x+w/2,y-h/2),(x+w/2,y+h/2),(x-w/2,y+h/2)]
    result = []
    for cx,cy,start in [(x+w/2-r,y-h/2+r,-90),(x+w/2-r,y+h/2-r,0),
                        (x-w/2+r,y+h/2-r,90),(x-w/2+r,y-h/2+r,180)]:
        for i in range(steps+1):
            angle = math.radians(start+90*i/steps)
            result.append((cx+r*math.cos(angle),cy+r*math.sin(angle)))
    return result

def rotate_poly(poly, cx, cy, angle_deg):
    rad = math.radians(angle_deg)
    ca, sa = math.cos(rad), math.sin(rad)
    return [(cx + (px - cx) * ca - (py - cy) * sa, cy + (px - cx) * sa + (py - cy) * ca) for px, py in poly]

def linear(c):
    return c/12.92 if c <= .04045 else ((c+.055)/1.055)**2.4

class Primitive:
    def __init__(self, width=W, height=H):
        self.width, self.height = width, height
        self.vertices, self.indices, self.lookup = [], [], {}

    def polygon(self, vertices, hint, uv=None):
        points = np.asarray(vertices, dtype=float)
        normal = np.cross(points[1]-points[0], points[-1]-points[0])
        norm = np.linalg.norm(normal)
        if norm < 1e-9:
            # Scanline strips can converge at either end.
            if len(vertices) == 4:
                for i in (1,2):
                    ids = [0,i,i+1]
                    self.polygon([vertices[k] for k in ids],hint,[uv[k] for k in ids] if uv else None)
            return
        normal /= norm
        if np.dot(normal,hint)<0:
            normal = -normal
            vertices = vertices[::-1]
            if uv: uv = uv[::-1]
        nx,ny,nz = normal
        block = []
        for i,(x,y,z) in enumerate(vertices):
            # Reflection of author Y also reverses winding.
            key = tuple(round(float(v),8) for v in ((x-self.width/2)/1000,(self.height/2-y)/1000,z/1000,nx,-ny,nz,*(uv[i] if uv else (0,0))))
            idx = self.lookup.get(key)
            if idx is None:
                idx=len(self.vertices); self.vertices.append(key); self.lookup[key]=idx
            block.append(idx)
        for i in range(1,len(block)-1):
            self.indices.extend((block[0],block[i+1],block[i]))

class Model:
    def __init__(self, width=W, height=H, thick=THICK, holes=None, dimensions_note='Approximate from board photographs'):
        self.width, self.height, self.thick = width, height, thick
        self.holes = HOLES if holes is None else holes
        self.dimensions_note = dimensions_note
        self.items = defaultdict(lambda: defaultdict(lambda: Primitive(self.width, self.height)))
        self.group = 'PCB'
        self.materials, self.images, self.material_ids = [], [], {}
        self.extra = {}

    def material(self,name,color,metal=0,rough=.65,texture=None):
        rgb=[linear(int(color[i:i+2],16)/255) for i in (0,2,4)]
        pbr={'baseColorFactor':rgb+[1],'metallicFactor':metal,'roughnessFactor':rough}
        if texture is not None:
            stream=BytesIO(); texture.save(stream,'PNG',optimize=True)
            pbr['baseColorTexture']={'index':len(self.images)}
            self.images.append(stream.getvalue())
        self.material_ids[name]=len(self.materials)
        self.materials.append({'name':name,'pbrMetallicRoughness':pbr})

    def face(self,mat,points,hint,uv=None):
        self.items[self.group][mat].polygon(points,hint,uv)

    def walls(self,mat,low,high,z0,z1,inner=False):
        for i,(a,b) in enumerate(zip(low,low[1:]+low[:1])):
            c,d=high[i],high[(i+1)%len(high)]
            sign=-1 if inner else 1
            self.face(mat,[(*a,z0),(*b,z0),(*d,z1),(*c,z1)],((b[1]-a[1])*sign,(a[0]-b[0])*sign,0))

    def solid(self,poly,z0,z1,mat,cap=None):
        self.walls(mat,poly,poly,z0,z1)
        for z,sign in [(z0,-1),(z1,1)]:
            self.face(cap if cap and sign==1 else mat,[(*p,z) for p in poly],(0,0,sign))

    def box(self,x,y,w,h,z0,z1,mat,r=0,bevel=0):
        poly=rounded(x,y,w,h,r)
        if not bevel:
            return self.solid(poly,z0,z1,mat)
        bevel=min(bevel,r*.8 if r else bevel,w*.2,h*.2,(z1-z0)*.4)
        cap=rounded(x,y,w-2*bevel,h-2*bevel,max(.02,r-bevel) if r else 0)
        self.walls(mat,poly,poly,z0,z1-bevel)
        self.walls(mat,poly,cap,z1-bevel,z1)
        self.face(mat,[(*p,z1) for p in cap],(0,0,1))
        self.face(mat,[(*p,z0) for p in poly],(0,0,-1))

    def rotated_box(self,x,y,w,h,z0,z1,mat,angle_deg=0,r=0,bevel=0):
        poly=rotate_poly(rounded(x,y,w,h,r),x,y,angle_deg)
        if not bevel:
            return self.solid(poly,z0,z1,mat)
        bevel=min(bevel,r*.8 if r else bevel,w*.2,h*.2,(z1-z0)*.4)
        cap=rotate_poly(rounded(x,y,w-2*bevel,h-2*bevel,max(.02,r-bevel) if r else 0),x,y,angle_deg)
        self.walls(mat,poly,poly,z0,z1-bevel)
        self.walls(mat,poly,cap,z1-bevel,z1)
        self.face(mat,[(*p,z1) for p in cap],(0,0,1))
        self.face(mat,[(*p,z0) for p in poly],(0,0,-1))

    def disk(self,x,y,r,z0,z1,mat,n=24):
        self.solid(circular(x,y,r,n),z0,z1,mat)

    def ring(self,x,y,inner,outer,z,mat,n=28,back=False):
        p=circular(x,y,inner,n); q=circular(x,y,outer,n)
        for i in range(n):
            j=(i+1)%n
            self.face(mat,[(*p[i],z),(*p[j],z),(*q[j],z),(*q[i],z)],(0,0,-1 if back else 1))

    def board(self, corner_radius=1.85, plated_holes=4, slots=()):
        w, h, thick = self.width, self.height, self.thick
        outer=rounded(w/2,h/2,w,h,corner_radius,8)
        loops=[outer]+[circular(x,y,r) for x,y,r in self.holes]+list(slots)
        for idx,p in enumerate(loops):
            self.walls('Laminate' if not idx else 'Bore',p,p,-thick,0,inner=idx>0)
        spans=sorted({round(y,7) for loop in loops for x,y in loop})
        edges=[(a,b) for loop in loops for a,b in zip(loop,loop[1:]+loop[:1]) if abs(b[1]-a[1])>1e-6]
        def x_at(pair,y):
            a,b=pair
            return a[0]+(b[0]-a[0])*(y-a[1])/(b[1]-a[1])
        for lo,hi in zip(spans,spans[1:]):
            if hi-lo<1e-6: continue
            mid=(lo+hi)/2
            crossing=sorted([e for e in edges if min(e[0][1],e[1][1])<mid<max(e[0][1],e[1][1])],key=lambda e:x_at(e,mid))
            for left,right in zip(crossing[::2],crossing[1::2]):
                strip=[(x_at(left,lo),lo),(x_at(right,lo),lo),(x_at(right,hi),hi),(x_at(left,hi),hi)]
                for z,s,mat in [(0,1,'Front print'),(-thick,-1,'Rear print')]:
                    self.face(mat,[(*p,z) for p in strip],(0,0,s),[(x/w if s==1 else 1-x/w,y/h) for x,y in strip])
        for x,y,r in self.holes[:plated_holes]:
            for z,back in [(.015,False),(-thick-.015,True)]:
                self.ring(x,y,r,r+.92,z,'Tin',back=back)

    def glb(self):
        binary=bytearray(); views=[]; access=[]; meshes=[]; nodes=[]
        def block(data,target=None):
            while len(binary)%4: binary.append(0)
            idx=len(views)
            view={'buffer':0,'byteOffset':len(binary),'byteLength':len(data)}
            if target: view['target']=target
            views.append(view); binary.extend(data); return idx
        def array(a,dtype,typ,code,target,extents=False):
            a=np.asarray(a,dtype=dtype)
            acc={'bufferView':block(a.tobytes(),target),'componentType':code,'count':len(a),'type':typ}
            if extents: acc.update(min=a.min(axis=0).tolist(),max=a.max(axis=0).tolist())
            access.append(acc); return len(access)-1
        for name,parts in self.items.items():
            prim=[]
            for mat,geom in parts.items():
                v=np.asarray(geom.vertices)
                if not len(v): continue
                attrs={'POSITION':array(v[:,:3],'<f4','VEC3',5126,34962,True),
                       'NORMAL':array(v[:,3:6],'<f4','VEC3',5126,34962)}
                if 'baseColorTexture' in self.materials[self.material_ids[mat]]['pbrMetallicRoughness']:
                    attrs['TEXCOORD_0']=array(v[:,6:8],'<f4','VEC2',5126,34962)
                wide=len(v)>65535
                index=array(geom.indices,'<u4' if wide else '<u2','SCALAR',5125 if wide else 5123,34963)
                prim.append({'attributes':attrs,'indices':index,'material':self.material_ids[mat]})
            nodes.append({'mesh':len(meshes),'name':name,**({'extras':self.extra[name]} if name in self.extra else {})})
            meshes.append({'name':name,'primitives':prim})
        imgs=[{'bufferView':block(data),'mimeType':'image/png'} for data in self.images]
        gltf={'asset':{'version':'2.0','generator':'XYD Virtual Lab model builder','extras':{'dimensions':self.dimensions_note}},
              'scene':0,'scenes':[{'nodes':list(range(len(nodes)))}],'nodes':nodes,'meshes':meshes,'materials':self.materials,
              'textures':[{'source':i,'sampler':0} for i in range(len(imgs))],'samplers':[{'magFilter':9729,'minFilter':9987,'wrapS':33071,'wrapT':33071}],
              'images':imgs,'buffers':[{'byteLength':len(binary)}],'bufferViews':views,'accessors':access}
        header=json.dumps(gltf,ensure_ascii=False,separators=(',',':')).encode()
        header+=b' '*(-len(header)%4); binary.extend(b'\0'*(-len(binary)%4))
        return struct.pack('<4sII',b'glTF',2,28+len(header)+len(binary))+struct.pack('<I4s',len(header),b'JSON')+header+struct.pack('<I4s',len(binary),b'BIN\0')+binary
