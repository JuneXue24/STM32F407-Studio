import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const resource=new URL('../Sources/LabCore/Resources/SmartLock-Keypad.html',import.meta.url);
const html=fs.readFileSync(process.argv[2]||resource,'utf8');
const controls=new Map();
const element=()=>({classList:{toggle(){}},setAttribute(){},append(){},click(){},setPointerCapture(){}});
for(const [,id] of html.matchAll(/ id="([^"]+)"/g)) controls.set(id,element());
const get=id=>controls.get(id);
get('mode').value='normal';
let csv;
const context=vm.createContext({document:{getElementById:get,createElement:element},window:{},Blob,
 URL:{createObjectURL(b){csv=b}},setTimeout(){}});
for(const [,s] of html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)) vm.runInContext(s,context);
const keys=vm.runInContext('buttons',context);
const read=()=>get('reg').textContent;
const channels=[3,4,8,2,5,9,0,7,11,1,6,10],labels='123456789*0#';
for(let mask=0;mask<4096;mask++){
 const selected=[...labels].filter((k,i)=>mask&(1<<channels[i]));
 const [lo,hi]=context.readStatus(selected);
 assert.equal(lo+256*hi,mask);
}
const click=k=>keys.get(k).onclick({detail:0});
for(const [i,k] of [...labels].entries()){
 const b=keys.get(k);
 b.onpointerdown({button:0,pointerId:4});
 assert.equal(Number(read()),1<<channels[i]);
 b.onpointercancel({pointerId:4});
 assert.equal(Number(read()),0);
}
get('clear').onclick();
get('hold').checked=true;
click('7'); click('9');get('poll').onclick();
assert.equal(read(),'0x0801');
assert.equal(get('digits').textContent.match(/●/g).length,1);
for(const m of ['wrong','reset','absent']){
 get('mode').value=m;get('mode').onchange();
 assert.equal(read(),'NACK');
 get('mode').value='normal';get('mode').onchange();
 assert.ok(!get('digits').textContent.includes('●'));
}
get('clear').onclick();
for(const k of '25*580#') click(k);
assert.equal(get('msg').textContent,'示例码正确');
for(const k of '1234#') click(k);
assert.match(get('msg').textContent,/不匹配/);
for(let i=0;i<210;i++)get('poll').onclick();
get('save').onclick();
const lines=(await csv.text()).split('\r\n');
assert.equal(lines.length,201);
assert.ok(lines.every(line=>line.split(',').length===6));
console.log('PASS 4096 masks, 12 pointer paths, repeat, faults, PIN, CSV');
