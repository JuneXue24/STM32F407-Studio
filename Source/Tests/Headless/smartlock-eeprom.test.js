"use strict";
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const html=fs.readFileSync(path.resolve(__dirname,"../../../docs/smartlock/eeprom.html"),"utf8");
const src=html.split("<script>")[1].split("let base,")[0];
const predict=new Function(src+";return predict")();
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
