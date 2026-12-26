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
