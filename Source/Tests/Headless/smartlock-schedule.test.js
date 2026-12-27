"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/schedule.html"),"utf8");
const src=html.split("<script>")[1].split("let groups,")[0];
const {decode,header}=new Function(src+";return {decode,header};")();
const normal="normal,1,0,Start,3\nnormal,2,2,First,2\nnormal,3,2,Second,1\nnormal,4,2,IDLE,0";
const silent="silent,1,0,Start,3\nsilent,2,3,IDLE,0";
const sample=[header,normal,silent].join("\n");
const groups=decode(sample);
assert.deepEqual(decode("\ufeff"+sample.replaceAll("\n","\r\n")),groups);
assert.equal(groups.size,2);
assert.equal(groups.get("normal")[2].tick,2);
for(const bad of ["",header,sample.repeat(2),sample.replace("tick_5000hz","time_ms"),
  sample.replace("First,2","First,1"),sample.replace("3,2,Second","3,1,Second"),
  sample.replace("3,2,Second","4,2,Second"),sample.replace("First,2","Second,1"),
  sample.replace("0,Start","741,Start"),sample.replace("First,2","<b>,2"),
  sample.replaceAll("normal","stuck"),sample+"\n"+normal, sample.slice(0,-1),"a".repeat(262145)]){
  assert.throws(()=>decode(bad));
}
if(process.argv[2]){
  const imported=decode(fs.readFileSync(process.argv[2],"utf8"));
  assert.deepEqual([...imported.keys()],["normal","inverted","silent","stuck"]);
  for(const [mode,events] of imported){
    assert.ok(events.length>32);
    assert.equal(events.filter(r=>r.task==="First").length,["normal","inverted"].includes(mode)?1:0);
    assert.equal(events.filter(r=>r.task==="Second").length,["normal","inverted"].includes(mode)?1:0);
  }
}
console.log("PASS schedule replay · modes, sequence, tick, priority, order and bounds");
