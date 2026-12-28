"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/eeprom.html"),"utf8");
const src=html.split("<script>")[1].split("let base,")[0];
const {predict,mirrorState,mirrorExample,simulatePage}=new Function(src+";return {predict,mirrorState,mirrorExample,simulatePage}")();
// Each triple gives [boot, store, clear]. All values represent EEPROMRecord.c, not EEPROMBoot.c.
const cases=[
  [0xffff,0xffff,[[0x10,1],[0x15,0],[0x13,0]]],
  [0xa55a,0xffff,[[0x16,0],[0x11,1],[0x13,1]]],
  [0xa55a,0x42bd,[[0x12,0],[0x12,0],[0x13,2]]],
  [0xa55a,0x43bd,[[0x15,0],[0x15,0],[0x13,2]]],
  [0xffff,0x42bd,[[0x15,0],[0x15,0],[0x13,1]]],
  [0xa5ff,0xffff,[[0x15,0],[0x15,0],[0x13,1]]],
  [0x0000,0x42bd,[[0x15,0],[0x15,0],[0x13,2]]],
  [0x0000,0x0000,[[0x15,0],[0x15,0],[0x13,2]]]
];
for(const [header,record,expected] of cases){
  for(const wp of [false,true]){
    const result=predict(header,record,wp);
    assert.equal(result.invalid,expected[0][0]===0x15);
    const wanted=expected.map(pair=>wp&&pair[1]?[0x14,0]:pair);
    assert.deepEqual([result.boot,result.store,result.clear],wanted);
  }
}
console.log("PASS EEPROM · 48 predicted outcomes for blank, initialized, stored and damaged records");

const variants=[
  [255,255,255,255,255,255,255,255],
  [0xd1,0x25,0x80,7,0x12,0x34,0x56,0x78],
  [0xd1,0x25,0x80,8,0x20,0x26,0x12,0x28],
  [0xd1,0x25,0x80,8,0x20,0x26,0x12,0x27]
];
const inspect=[
  [0x30,0x34,0x34,0x37],
  [0x33,0x32,0x38,0x33],
  [0x33,0x38,0x32,0x33],
  [0x37,0x34,0x34,0x37]
];
for(const [size,first,second] of [[256,64,72],[512,320,336]]){
  assert.equal(mirrorState(mirrorExample(size,false),false).repair,0x35);
  assert.equal(mirrorState(mirrorExample(size,true),false).repair,0x38);
  for(const [i,left] of variants.entries())for(const [j,right] of variants.entries()){
    const image=new Uint8Array(size).fill(0x55);
    image.set(left,first);
    image.set(right,second);
    const snapshot=image.slice();
    for(const wp of [false,true]){
      const m=mirrorState(image,wp), code=inspect[i][j];
      assert.equal(m.code,code);
      assert.equal(m.repair,code===0x33?(wp?0x39:0x35):code===0x34?(wp?0x39:0x36):code);
      assert.deepEqual(image,snapshot);
    }
  }
}
assert.throws(()=>mirrorState(new Uint8Array(128),false));
console.log("PASS mirror · 64 read-only combinations of capacity, primary, backup and protection");

let combinations=0;
for(const size of [256,512]){
  const image=Uint8Array.from({length:size},(_,i)=>255-i%128);
  const original=image.slice(),page=size===256?8:16;
  for(let start=0;start<size;start++){
    const edge=start&~(page-1);
    const wanted=image.slice();
    for(let i=0;i<18;i++)wanted[edge|((start+i)&(page-1))]=i;
    for(const time of [-1,2000,4999,5000,5001])for(const mode of ["powered","reset","wp"]){
      const run=simulatePage(image,start,"long",time,mode);
      const state=time===-1?"buffered":mode==="wp"?"protected":time<5000?"pending":"committed";
      assert.equal(run.state,state);
      assert.equal(run.wraps,Math.floor(((start-edge)+17)/page));
      assert.equal(run.slots.length,page);
      assert.equal(run.slots.reduce((n,item)=>n+item.writes,0),18);
      assert.deepEqual(run.result,state==="committed"?wanted:original);
      assert.equal(run.changed,state==="committed"?page:0);
      combinations++;
    }
  }
  assert.deepEqual(image,original);
  assert.throws(()=>simulatePage(image,size,"flag",5000,"powered"));
  const result=simulatePage(image,15,"pair",5000,"reset");
  assert.equal(result.result[15],0x12);
  assert.equal(result.result[16-page],0x34);
  assert.equal(simulatePage(result.result,15,"pair",5000,"reset").changed,0);
}
console.log("PASS page wrap · "+combinations+" combinations of addresses, STOP boundaries and protection");
