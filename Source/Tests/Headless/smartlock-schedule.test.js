"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/schedule.html"),"utf8");
const src=html.split("<script>")[1].split("let groups,")[0];
const {decode,header,decodeSync,syncHeader}=new Function(src+";return {decode,header,decodeSync,syncHeader};")();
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
const sync=`sequence,tick_5000hz,task,priority,peer,event,value
1,0,Consume,3,ready,wait_queue,0
2,0,Produce,1,blocked,mutex_owned,0
3,0,Consume,3,ready,received,42
4,0,Produce,3,blocked,priority_inherited,0
5,2,Consume,3,ready,mutex_acquired,0
6,2,Produce,1,blocked,priority_restored,0
7,2,Consume,3,ready,event_received,4
8,2,Produce,1,blocked,event_cleared,0
9,2,Consume,3,ready,semaphore_taken,0
10,2,Produce,1,blocked,queue_empty,0
11,7,Consume,3,suspended,receive_timeout,5`;
const rows=decodeSync(sync);
assert.equal(syncHeader,sync.split("\n")[0]);
assert.deepEqual(decodeSync("\ufeff"+sync.replaceAll("\n","\r\n")+"\r\n"),rows);
assert.equal(rows.length,11);
assert.deepEqual(rows.flatMap(r=>r.issues),[]);
for(const bad of ["",sample,sync.slice(0,-2),sync+"\n1,0,Consume,3,ready,wait_queue,0",
  sync.replace("1,0,","2,0,"),sync.replace("6,2,","6,1,"),sync.replace("11,7,","11,5001,"),
  sync.replace("3,ready","5,ready"),sync.replace("Consume","Produce"),sync.replace("ready","<svg>"),
  sync.replace("42","256"),sync.replace("received,42","event_received,42")]){
  assert.throws(()=>decodeSync(bad));
}
const drift=decodeSync(sync.replace("3,blocked,priority_inherited,0","1,ready,priority_inherited,1")
  .replace("5,2,","5,1,").replace("11,7,","11,6,"));
assert.deepEqual(drift.map(r=>r.issues.length),[0,0,0,3,1,0,0,0,0,0,1]);
if(process.argv[3]){
  const imported=decodeSync(fs.readFileSync(process.argv[3],"utf8"));
  assert.deepEqual(imported.flatMap(r=>r.issues),[]);
}
console.log("PASS switch order, synchronization, peer, value, priority and timing diagnostics");
