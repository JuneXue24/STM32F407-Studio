"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/nor.html"),"utf8");
const src=html.split("<script>")[1].split("const $=")[0];
const {models,range,number,analyze,findNext}=new Function(src+";return {models,range,number,analyze,findNext}")();
assert.equal(number(" 0xFFFFff "),16777215);
assert.equal(number("16777216"),16777216);
for(const bad of ["", "  ", "-1", "1.1", "Infinity", "1e4", "0x", "0xFFFFFFFFF", "0x0;"]){
  assert.throws(()=>number(bad));
}
for(const [size,model] of models){
  const data=new Uint8Array(size).fill(255), before=data.slice();
  const whole=range(data,0,size);
  assert.equal(model,"W25Q"+size*8/1048576);
  assert.equal(findNext(data,null,whole,0,false),-1);
  data[0]=data[255]=data[256]=0;
  before[0xfff]=0x12;
  data[0x1000]=before[0x1000]=0x33;
  data[size-1]=0x02;
  before[size-1]=0x01;
  const all=analyze(data,before,whole);
  assert.deepEqual([all.used,all.pages,all.count,all.changes,all.raised,all.aligned],
                   [5,4,size/4096,5,2,true]);
  assert.equal(all.bins.length,64);
  assert.equal(all.bins.at(-1).delta,size-1);
  assert.equal(findNext(data,before,whole,256,true),0xfff);
  assert.equal(findNext(data,before,whole,size-1,true),0);
  assert.equal(findNext(data,before,whole,256,false),0x1000);
  const edges=range(data,0xfff,2);
  const part=analyze(data,before,edges);
  assert.deepEqual([part.used,part.pages,part.count,part.changes,part.raised,part.aligned],[1,1,2,1,1,false]);
  assert.equal(findNext(data,before,edges,0xfff,true),0xfff);
  assert.equal(findNext(data,before,edges,0x1000,false),0x1000);
  assert.equal(analyze(data,null,edges).changes,null);
  assert.equal(analyze(data,data,edges).changes,0);
  for(const [start,length] of [[0,0],[-1,1],[0,size+1],[size,1],[1.5,2],[0,NaN]]){
    assert.throws(()=>range(data,start,length));
  }
  assert.throws(()=>analyze(data,new Uint8Array(1),whole));
  if(process.argv[2]){
    const bytes=fs.readFileSync(path.join(process.argv[2],model.toLowerCase()+".bin"));
    assert.equal(bytes.length,size);
    assert.equal(bytes[0],0x5a);
    const output=analyze(bytes,null,whole);
    assert.equal(output.used,1);
    assert.equal(output.pages,1);
  }
}
assert.throws(()=>range(new Uint8Array(256),0,1));
console.log("PASS W25Q · four capacities, erased cells, unaligned slices, bit transitions and wraparound");
