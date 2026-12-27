// Run viewer.html's actual CPU rasterizer and picker with a memory canvas.
import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const dir=process.argv[2];
const html=fs.readFileSync(new URL('../Sources/LabCore/Resources/BoardViewerSmartLock.html',import.meta.url),'utf8');
const glb=html.split('application/octet-stream">')[1].split('</script>')[0];
assert.deepEqual(Buffer.from(glb,'base64'),fs.readFileSync(new URL('../../docs/smartlock/SmartLock.glb',import.meta.url)));
const src=html.split('<script>')[1].split('</script>')[0];
new vm.Script(src);
let pixels;
const w=1580,h=1080;
const events={};
const canvas={getBoundingClientRect:()=>({width:w,height:h,left:0,top:0}),
  focus(){},setPointerCapture(){},addEventListener:(name,handler)=>events[name]=handler,
  getContext:type=>type==='webgl2'?null:({createImageData:(width,height)=>({width,height,data:new Uint8ClampedArray(width*height*4)}),
    putImageData:p=>pixels=p.data})};
const status={};
const refs=[];
const document={documentElement:{dataset:{}},querySelector:q=>q==='#references'?{append:el=>refs.push(el.value)}:findElement(q),
  querySelectorAll:()=>[], createElement:()=>({getContext:()=>{let im;return {drawImage:i=>im=i,getImageData:()=>im}}})};
const keypad = new Map();
function keyElement(q){
  if(!keypad.has(q)) keypad.set(q,{setAttribute(k,v){this[k]=v}});
  return keypad.get(q);
}
const findElement=q=>q.startsWith('#key-')?keyElement(q):q==='canvas'?canvas:q==='#glb'?{textContent:glb,remove(){}}:q==='#selection'?status:{};
const images=JSON.parse(fs.readFileSync(dir+'/images.json')).map(([width,height],i)=>({width,height,data:fs.readFileSync(dir+'/'+i+'.rgba')}));
let index=0;
class Image {
  set src(url) {
    assert.ok(url.startsWith('blob:'));
    Object.assign(this,images[index++]);
    this.onload();
  }
}
const testRGB=Buffer.alloc(240*240*3);
for(let i=0;i<57600;i++)testRGB[3*i+(i<28800?0:2)]=255;
const sandbox={probe:fs.readFileSync(dir+'/probe.rgb').toString('base64'),testRGB:testRGB.toString("base64"),pixel:(x,y)=>pixels.slice((y*w+x)*4,(y*w+x)*4+3),events,Image,Blob,URL,ResizeObserver:class{observe(){}},window:{dispatchEvent(){}},document,CustomEvent:class{},requestAnimationFrame:()=>1,atob,TextDecoder,images,assert,
  save:name=>fs.writeFileSync(dir+'/'+name+'.rgba',pixels)};
const context=vm.createContext(sandbox);
await vm.runInContext(src,context);
assert.equal(document.documentElement.dataset.ready,'true',status.textContent);
assert.equal(refs.length,184);
vm.runInContext(`
const render=name=>{preset(name); engine.draw(1580,1080,cssScale(1580,1080),0,0);save(name)};
for(const name of ['three','side','iso','back','front'])render(name);
const checks=['U1','U9','LCD','RFID','MG200','SW1','KEY0','KEY6','USB1','USB2','S1','S2','S3','S4','BZ1','LED3','LED4',...Array.from({length:12},(_,i)=>'TK'+(i+1))];
for(const ref of checks){
  const p=parts.find(p=>p.name===ref),[x,y]=p.meta.positionMM;
  pick(790+(x-72.5)*10,540+(y-47.5)*10);
  assert.equal(selected,ref);
}
assert.ok(tag.textContent.includes('PB6'));
for(let i=1;i<=64;i++){
  const id='U1.'+String(i).padStart(2,'0');
  const [x,y]=parts.find(p=>p.name===id).meta.positionMM;
  pick(790+(x-72.5)*10,540+(y-47.5)*10);
  assert.equal(selected,id);
  if(i===61)assert.ok(tag.textContent.includes('LED_R'));
}
preset('back');pick(805,275);assert.equal(selected,'P1');
zoomBy(2);assert.equal(zoom,2);preset('front');assert.equal(zoom,1);
pick(0,0);assert.equal(selected,null);
const point=(clientX,clientY,shiftKey=false)=>({clientX,clientY,button:0,pointerId:1,shiftKey});
const field=name=>document.querySelector('#key-'+name);
function tap(ref,duration=30,cancel=false) {
  const [x,y]=components.get(ref).meta.positionMM;
  const p=point(790+(x-72.5)*10,540+(y-47.5)*10);
  events.pointerdown({...p,timeStamp:1});
  events[cancel?'pointercancel':'pointerup']({...p,timeStamp:1+duration});
}
tap('TK4');
assert.equal(field('digits').textContent,undefined);
field('toggle').onclick();
const length=()=>field('digits').textContent.split('●').length-1;
tap('TK4',500,true);
assert.equal(length(),0);
tap('TK4',500);
assert.equal(length(),1);
assert.ok(field('sample').textContent.includes('长按'));
tap('TK5',499);
assert.equal(length(),2);
assert.ok(field('sample').textContent.includes('点按'));
tap('TK1');assert.equal(length(),1);
for(const ref of ['TK5','TK7','TK6','TK10'])tap(ref);
assert.equal(field('message').textContent,'示例码正确');
assert.equal(length(),0);
for(const mode of ['reset','absent']){
  tap('TK12');assert.ok(field('sample').textContent.includes('0x0001'));
  field('mode').value=mode;
  field('mode').onchange();tap('TK4');
  assert.equal(length(),0);assert.ok(field('sample').textContent.includes('NACK'));
  field('mode').value='normal';field('mode').onchange();
}
field('toggle').onclick();
assert.equal(field('panel').hidden,true);
tap('TK4');assert.equal(length(),0);
events.pointerdown(point(500,400,true));events.pointermove(point(525,413,true));events.pointerup(point(525,413,true));
assert.equal(pan[0],25);assert.equal(pan[1],13);
events.pointerdown(point(500,400));events.pointermove(point(665,451));events.pointerup(point(665,451));
assert.equal(pose,'free');assert.ok(rotation[3]<1);
events.wheel({...point(790,540),preventDefault(){},deltaY:-40});assert.ok(zoom>1);
preset('front');events.pointerdown(point(717,652));events.pointerup(point(717,652));
assert.equal(selected,'U1');
assert.ok(tint(parts.find(p=>p.name==='U1'))[0]>.9);
locate('pc6');assert.equal(selected,'U1.37');assert.equal(zoom,7);
locate('p1');assert.equal(selected,'P1');assert.equal(pose,'back');
locate('MFRC522');assert.equal(selected,'U11');
locate('xyz404');assert.equal(selected,null);
const red=parts.find(p=>p.name==='LED4'&&p.mat==='Lens');
const green=parts.find(p=>p.name==='LED3'&&p.mat==='Lens');
window.smartLockSample(true,false);
assert.equal(tint(red)[0],1);assert.equal(tint(green),green.color);
window.smartLockSample(false,true);
assert.equal(tint(green)[1],1);assert.equal(tint(red),red.color);
window.smartLockSample(null,null);
assert.equal(tint(green),green.color);
window.smartLockLCD(testRGB);
render('front');
assert.ok(pixel(733,144)[0]>210 && pixel(733,144)[2]<30);
assert.ok(pixel(733,264)[2]>210 && pixel(733,264)[0]<30);
window.smartLockLCD(probe);
engine.draw(1580,1080,cssScale(1580,1080),0,0);
save('LCD-front');
for(const [i,mask] of [4,2,1,6,3,5].entries()){
  const [r,g,b]=pixel(733,105+i*39);
  assert.equal((r>200?4:0)+(g>200?2:0)+(b>200?1:0),mask);
}
window.smartLockLCD(null);
render('front');
assert.ok(pixel(733,144)[0]<120);
`,context);
console.log('Five poses, 30 component and 64 lead picks, pin display, zoom/reset and background passed.');
