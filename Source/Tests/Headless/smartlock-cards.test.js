"use strict";
// Node 18+. A minimal no-card SPI sequence plus optional actual default lesson export.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const html = fs.readFileSync(path.resolve(__dirname, "../../../docs/smartlock/cards.html"), "utf8");
const source = html.split("<script>")[1].split("let slots=")[0];
const {plan,decode} = new Function(source+"\nreturn {plan,decode};")();
const transaction = (t,reg) => [[t,"cs_low",0],[t,"address",Math.abs(reg)],
  [t,reg>0?"read":"write",Math.abs(reg)],[t,"cs_high",0]];
const format = rows => ["time_us,event,register_or_slot",...rows.map(line=>line.join(","))].join("\n");
const boot = [-17,-42,-20].flatMap(reg=>transaction(0,reg));
const scan = [[1000,"place",0],...[-1,-4,-10,-9,10,-13,-1,4,-13,4].flatMap(reg=>transaction(1000,reg))];
const csv = format([...boot,...scan]);
assert.equal(decode(csv).scans[1].stages[0].visits.length,10);
assert.equal(decode("\ufeff"+csv.replaceAll("\n","\r\n")).slots,"-");
assert.equal(decode(format([[0,"cs_low",0],[0,"cs_high",0],...boot,...scan])).pulse,true);
assert.deepEqual(plan("-AA-BCCA-").map(scan=>scan.stages.length),[1,1,6,1,1,6,6,1,6,1]);
for(const bad of ["",csv.slice(0,-5),csv+"\n1000,place,0",csv.replace("place,0","place,1"),
    csv.replace("place,0","place,4"),csv.replace("0,address,17","0,address,19"),
    csv.replace("write,17","read,17"),csv.replace("1000,place","500,place"),
    csv.replace("1000,cs_low","999,cs_low"),csv.replace("register_or_slot","value"),
    csv.replace("0,write,17","0,write,17,99"),csv.replace("1000,cs_low","1000,cs_high"),
    format([...boot,...scan,...Array(32).fill([1000,"place",0])]),"a".repeat(2097153)]) {
  assert.throws(()=>decode(bad));
}
if(process.argv[2]){
  const result=decode(fs.readFileSync(process.argv[2],"utf8"));
  assert.equal(result.slots,"-AA-BCCA-");
  const visits=result.scans.flatMap(scan=>scan.stages.flatMap(stage=>stage.visits));
  assert.equal(visits.filter(v=>v.reg>0).length,183);
  assert.equal(visits.filter(v=>v.reg<0).length,274);
  assert.ok(visits.every((v,i)=>v.order===i+1 && v.end>=v.begin));
}
console.log("PASS card lesson · scan transitions, ordered SPI3 visits and malformed inputs");
