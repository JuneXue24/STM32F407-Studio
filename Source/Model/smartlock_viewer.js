// A selection is never forwarded to the active MCU.
let selected = null;
let observedLights = {red:null,green:null};
window.smartLockSample = (red,green)=>{
  observedLights = {red,green};
  redraw();
};
const components = new Map();
function inspect(hit) {
  selected = hit?.name ?? null;
  if (!hit) {
    tag.textContent = '';
    redraw();
    return;
  }
  const meta = hit.meta;
  const pins = Object.entries(meta.pinMapping).map(([k,v]) => k+' '+v).join(' · ');
  tag.textContent = [selected, meta.title, meta.partNumber==='unknown'?'型号待核':meta.partNumber, pins,
    meta.dimensionsMM.join(' × ')+' mm（估）'].filter(Boolean).join('  /  ');
  window.dispatchEvent(new CustomEvent('smartlock-select',{detail:{
    id:meta.componentID, type:meta.interactionType, endpoint:meta.simulationBinding.endpoint
  }}));
  redraw();
}

function locate(query) {
  const key = query.trim().toUpperCase();
  const all = [...components.values()];
  const p = components.get(key) || all.find(p=>p.meta.partNumber.toUpperCase()===key) || all.find(p =>
    p.meta.interactionType==='pin' && p.meta.title.endsWith(' · '+key)) ||
    all.find(p=>[p.meta.partNumber,p.meta.title,...Object.values(p.meta.pinMapping)]
      .some(s=>s.toUpperCase().includes(key)));
  if (!key) {inspect(null);return}
  if (!p) {inspect(null);tag.textContent='未找到对应的位号、引脚或型号';return}
  const back = p.name==='P1';
  preset(back?'back':'front');
  const [x,y] = p.meta.positionMM;
  const [w,h] = size();
  zoom = p.meta.interactionType==='pin'?7:p.name==='PCB'?1:2.25;
  const scale = cssScale(w,h);
  pan = [(72.5-x)*scale*(back?-1:1),(47.5-y)*scale];
  displayControls();
  inspect(p);
}

function installInspector() {
  for (const p of parts) components.set(p.name,p);
  const input = document.querySelector('#lookup');
  const options = document.querySelector('#references');
  for (const p of components.values()) {
    const option = document.createElement('option');
    option.value = p.name;
    option.label = p.meta.title;
    options.append(option);
  }
  document.querySelector('#search').onsubmit = event=>{
    event.preventDefault();
    locate(input.value);
    canvas.focus({preventScroll:true});
  };
}
let lcdFrame = null;
function installLCD(){
  const glass=parts.find(p=>p.name==='LCD' && p.mat==='Glass');
  if(!glass)return;
  // Estimated 23.4 mm active square on the front of the glass, coordinates in metres.
  const x=-.0057,y=.0337,z=.00312,r=.0117;
  parts.push({...glass,lcd:true,texture:textures.length,
    pos:new Float32Array([x-r,y+r,z,x-r,y-r,z,x+r,y-r,z,x+r,y+r,z]),
    norm:new Float32Array([0,0,1,0,0,1,0,0,1,0,0,1]),
    uv:new Float32Array([0,0,0,1,1,1,1,0]),idx:new Uint16Array([0,1,2,0,2,3])});
}
window.smartLockLCD = encoded=>{
  lcdFrame=null;
  if(encoded && encoded.length===230400){
    const bytes=atob(encoded);
    const data=new Uint8Array(240*240*4);
    for(let i=0,j=0;i<bytes.length;i+=3,j+=4){
      data[j]=bytes.charCodeAt(i);data[j+1]=bytes.charCodeAt(i+1);data[j+2]=bytes.charCodeAt(i+2);data[j+3]=255;
    }
    lcdFrame={data,w:240,h:240};
  }
  redraw();
};

// Optional local exercise. Only a completed pointer tap can add input.
// Search, inspection, cancelled gestures and the active MCU have no input route.
const keyLesson = (() => {
  // __SMARTLOCK_KEYPAD_MODEL__
  const find = id=>document.querySelector('#'+id);
  let apply = makeHost(), enabled = false, started = null;
  function display(result, note) {
    find('key-digits').textContent = '● '.repeat(result.length)+'○ '.repeat(4-result.length);
    find('key-message').textContent = result.message;
    find('key-sample').textContent = note;
  }
  function reset() {
    apply = makeHost();
    started = null;
    const normal = find('key-mode').value==='normal';
    display(apply(normal?[0,0]:null),normal?'仅限示例码 2580 · * 退格 · # 确认':'NACK · 输入清空');
  }
  function enable(value) {
    enabled = value;
    find('key-mode').value='normal';
    find('key-panel').hidden = !value;
    find('key-toggle').setAttribute('aria-pressed',String(value));
    reset();
    if(value) preset('front');
  }
  function install() {
    find('key-toggle').disabled = false;
    find('key-toggle').onclick = ()=>enable(!enabled);
    find('key-reset').onclick = reset;
    find('key-mode').onchange = ()=>{
      apply = makeHost();
      started = null;
      const normal = find('key-mode').value==='normal';
      display(apply(normal?[0,0]:null), normal?'已松开 · 输入清空':'NACK · 输入清空');
    };
  }
  function begin(time) {
    started = enabled ? time : null;
  }
  function finish(hit,time) {
    const duration = time-started;
    if(!enabled || started===null || hit?.meta.interactionType!=='touch') return;
    started=null;
    const key = Object.keys(mapping).find(k=>'TK'+mapping[k]===hit.name);
    if(!key) return;
    const mode=find('key-mode').value;
    const read=keys=>readStatus(keys,mode!=='absent',mode==='reset');
    const data=read([key]);
    apply(data);
    if(duration>=500) apply(data);
    const result=apply(read([]));
    const label=duration>=500?'长按 · 重读':'点按';
    const note=data ? hit.name+' · '+label+' · '+hex(data[0]+256*data[1],4)+' → 0x0000':'NACK · 输入清空';
    display(result,note);
  }
  return {install,begin,finish};
})();
