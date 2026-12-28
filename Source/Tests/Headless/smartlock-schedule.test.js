"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/schedule.html"),"utf8");
const src=html.split("<script>")[1].split("let groups,")[0];
const {decode,header,decodeSync,syncHeader,decodeStack,stackHeader,decodeEntries,entryHeader}=new Function(src+";return {decode,header,decodeSync,syncHeader,decodeStack,stackHeader,decodeEntries,entryHeader};")();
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
const stack=`sequence,depth,capacity_words,local_words,psp_free_words,min_free_words
1,0,384,24,376,374
2,1,384,24,350,342
3,2,384,24,324,324
4,3,384,24,298,298
5,2,384,24,324,296
6,1,384,24,350,296
7,0,384,24,376,296`;
assert.equal(stack.split("\n")[0],stackHeader);
const samples=decodeStack(stack);
assert.deepEqual(samples,decodeStack("\ufeff"+stack.replaceAll("\n","\r\n")+"\r\n"));
assert.equal(samples.at(-1).free,samples[0].free);
assert.equal(samples.at(-1).min,296);
for(const bad of [sync,stack.slice(0,-5),stack+"\n"+stack,stack.replace("384,24","256,24"),
  stack.replace("4,3,","4,2,"),stack.replace("5,2,","6,2,"),stack.replace("298,298","318,298"),
  stack.replace("376,296","375,296"),stack.replace("350,296","350,297"),
  stack.replace("350,342","350,351"),stack.replace("376,374","376,0")]){
  assert.throws(()=>decodeStack(bad));
}
if(process.argv[4]){
  const measured=decodeStack(fs.readFileSync(process.argv[4],"utf8"));
  assert.ok(measured.at(-1).min<measured[0].min);
}
console.log("PASS task switch, synchronization and stack records");

const entryA=["manual","0→1","1/1","未接入","0.100","0.200","无符号","1.500","未命中","1050.000"].join("\t");
const entryB=["stuck","1","1/32（仅前 32 条）","1/0（与末态不同）","0.100","0.200","0.200","1.500","未命中","未命中"].join("\t");
const report=[entryHeader,entryA,entryB].join("\n");
const entries=decodeEntries(report);
assert.deepEqual(decodeEntries("\ufeff"+report.replaceAll("\n","\r\n")+"\r\n"),entries);
assert.equal(entries.get("manual").hits[2],"无符号");
assert.equal(entries.get("stuck").hits[5],"未命中");
assert.equal(entries.get("manual").limit,1050);
assert.equal(entries.get("stuck").limit,1000);
for(const bad of ["",entryHeader,report+"\n"+entryB,report.replace("stuck","__proto__"),
  report.replace("1/1","2/1"),report.replace("1/0","1/2"),report.replace("0→1","1"),
  report.replace("0.100","NaN"),report.replace("1050.000","1050.001"),report.replace("1/32","1/31"),
  report.replace("未接入","0/0"),report.replace("无符号","<svg>"),report.replaceAll("未命中","1000.001"),
  report.replace("（仅前 32 条）",""),report.replace("0.200","-1.000"),report+"\nextra",
  [entryHeader,entryA.split("\t").slice(0,4).concat(Array(6).fill("无符号")).join("\t")].join("\n")]){
  assert.throws(()=>decodeEntries(bad));
}
if(process.argv[5]){
  const rows=decodeEntries(fs.readFileSync(process.argv[5],"utf8"));
  assert.deepEqual([...rows.keys()],["off","manual","normal","inverted","stuck","silent"]);
  for(const [mode,row] of rows){
    assert.equal(row.commands,"1/1");
    assert.equal(row.hits.slice(-2).every(x=>x==="未命中"),!["normal","inverted"].includes(mode));
  }
}
console.log("PASS scheduler entries · missing symbols, observation windows, model counts and truncation");
