// Run with node Source/Tests/Headless/smartlock-startup.test.js (Node 18+).
// Exercise the exact inline script with a minimal DOM. No browser layout assertions.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const html = fs.readFileSync(path.resolve(__dirname, "../../../docs/smartlock/startup.html"), "utf8");
const producer = fs.readFileSync(path.resolve(__dirname, "../../Scripts/compare-smartlock-startup.py"), "utf8");

async function test(html, producer) {
  let checks = 0;
  function assert(ok, label) {
    if (!ok) throw new Error(label);
    checks++;
  }
  function equal(actual, expected, label) {
    assert(actual === expected, label + " got " + actual + " expected " + expected);
  }
  function element() {
    return {
      children: [], style: {}, textContent: "",
      append(...children) { this.children.push(...children); },
      replaceChildren() { this.children = []; }
    };
  }
  const ids = new Map([...html.matchAll(/ id="([^"]+)"/g)].map(m => [m[1], element()]));
  const get = id => ids.get(id);
  const script = html.split("<script>")[1].split("</script>")[0];
  const run = new Function("document", script +
    "\nreturn {header, preamble, parseTable, example, duration, delta};");
  const {header, preamble, parseTable, example, duration, delta} =
    run({getElementById: get, createElement: element});
  const strings = s => [...s.matchAll(/"([^"]+)"/g)].map(m => m[1]);
  const names = strings(producer.match(/^NAMES = (.+)$/m)[1]);
  const sourceHeader = producer.match(/^HEADER = \(([^)]+)\)/m)[1];
  equal(strings(sourceHeader.replace("*NAMES", JSON.stringify(names))).join("\t"), header, "header");
  for (const line of preamble) assert(producer.includes('print("' + line + '")'), "producer preamble");
  const data = example();
  const normal = data.split("\n")[3].split("\t");
  const table = row => header + "\n" + row.join("\t");
  const complete = "\uFEFF" + [...preamble, data].join("\n").replace(/\n/g, "\r\n") + "\r\n";
  equal(parseTable(complete).length, 6, "full output");
  equal(parseTable(table(normal))[0].mode, "normal", "single case");
  equal(delta("1001.000", "720.000"), "+281.000 ms", "manual delta");
  equal(delta("0.999", "1.000"), "-0.001 ms", "signed microsecond");
  for (const value of ["未命中", "无符号", "未启用"]) {
    equal(delta(value, "0.000"), "", "missing arrival");
    equal(delta("0.000", value), "", "missing baseline");
  }
  const stripped = normal.slice();
  stripped.fill("未启用", 4, 8);
  stripped[2] = "2/32（仅前 32 条）";
  stripped[3] = "1/0（与末态不同）";
  equal(parseTable(table(stripped))[0].tasks[0], "未启用", "stripped ELF");
  equal(duration(500), "500 ns", "ns");
  equal(duration(250000), "250 µs", "us");
  equal(duration(750000000), "750 ms", "ms");

  function rejects(text) {
    let failed = false;
    try { parseTable(text); } catch { failed = true; }
    assert(failed, "bad report accepted");
  }
  for (const value of ["", header, data + "\nraw log", "x".repeat(65537),
    table(normal) + "\n" + normal.join("\t"), table(normal.slice(0, 13)),
    data.replace("TIM3 边沿", "旧表头"), data.replace("0→1", "1")]) rejects(value);
  for (const [i, value] of [
    [0, "__proto__"], [1, "1→0"], [2, "2/1"], [2, "1/32"], [2, "1/33"],
    [3, "0/1"], [3, "未接入"], [4, "1000.001"], [5, "NaN"], [6, "未启用"],
    [7, "<img>"], [8, "1/2/0"], [9, "-1/0/0"], [10, "1/2"], [11, "1e2"],
    [12, "abc"], [13, "0"], [14, "-1"], [15, "0"], [16, "1000000001"], [17, "250001"]
  ]) {
    const bad = normal.slice();
    bad[i] = value;
    rejects(table(bad));
  }
  rejects(data + "\t");
  rejects(data.replace("未命中", "无符号"));
  rejects(data.replace(normal.join("\t"), stripped.join("\t")));
  const atEnd = normal.slice();
  atEnd[6] = "1000.000";
  equal(parseTable(table(atEnd))[0].tasks[2], "1000.000", "inclusive sampling limit");
  const union = normal.slice();
  union[14] = union[16] = "600000000";
  rejects(table(union));

  const base = get("base");
  equal(base.value, "normal", "default");
  for (const id of ["tasks", "voice", "timers"]) equal(get(id).children.length, 6, id);
  const at = (id, row, col) => get(id).children[row].children[col];
  equal(at("tasks", 1, 3).children[0].textContent, "+281.000 ms", "delta in table");
  equal(at("timers", 0, 2).children[0].textContent, "曾翻转，末态未使能", "early stop");
  base.value = "manual";
  base.onchange();
  equal(at("tasks", 2, 3).children[0].textContent, "-281.000 ms", "switch baseline");
  equal(at("tasks", 0, 3).children.length, 0, "no false delta");

  const load = (text, size = 100) => get("file").onchange({target: {files: [{text, size}]}});
  const pinTable = (pb4, pb3) => {
    const columns = header.split("\t"), row = normal.slice();
    columns.splice(13, 0, "PB4 MODER/AFRL", "PB3 MODER/AFRL");
    row.splice(13, 0, pb4, pb3);
    return columns.join("\t") + "\n" + row.join("\t");
  };
  assert(get("mux").hidden, "no inferred GPIO state in old tables");
  await load(async () => pinTable("2/5", "2/1"));
  assert(!get("mux").hidden, "mux section visible");
  equal(at("pins", 0, 1).textContent, "复用不匹配", "wrong PB4");
  equal(at("pins", 0, 2).textContent, "复用匹配", "right PB3");
  equal(at("timers", 0, 1).textContent, "250 µs", "unchanged activity column");
  await load(async () => pinTable("1/2", "0/1"));
  equal(at("pins", 0, 1).textContent, "未启用复用", "output mode");
  equal(at("pins", 0, 2).textContent, "未启用复用", "input mode");
  for (const bad of ["2/16", "4/1", "2/-1", "<b>", "2/01"]) rejects(pinTable(bad, "2/1"));
  rejects(pinTable("2/2", "2/1") + "\n" + normal.join("\t"));
  await load(async () => table(stripped));
  assert(get("mux").hidden && get("pins").children.length === 0, "clear old pin rows");
  equal(base.value, "normal", "new default");
  equal(get("voice").children.length, 1, "replaced");
  await load(async () => "malformed");
  equal(get("voice").children.length, 1, "preserve last table");
  assert(get("error").textContent.includes("未替换"), "visible error");
  await load(async () => { throw new Error("private"); });
  assert(!get("error").textContent.includes("private"), "redact read failure");
  let read = false;
  await load(async () => { read = true; }, 65537);
  assert(!read, "oversize file read");
  let finish;
  const pending = load(() => new Promise(resolve => { finish = resolve; }));
  get("demo").onclick();
  finish(table(normal));
  await pending;
  equal(get("tasks").children.length, 6, "ignore stale import");
  equal(get("error").textContent, "", "clear old error");
  return checks;
}

test(html, producer).then(n => console.log("SmartLock startup checks passed:", n))
  .catch(error => { console.error(error); process.exitCode = 1; });
