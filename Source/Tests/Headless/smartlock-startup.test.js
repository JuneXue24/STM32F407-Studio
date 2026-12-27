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
      children: [], style: {}, textContent: "", scrollIntoView() {},
      setAttribute(name, value) { this[name] = value; },
      append(...children) { this.children.push(...children); },
      replaceChildren() { this.children = []; }
    };
  }
  const ids = new Map([...html.matchAll(/ id="([^"]+)"/g)].map(m => [m[1], element()]));
  const get = id => ids.get(id);
  const script = html.split("<script>")[1].split("</script>")[0];
  const run = new Function("document", script +
    "\nreturn {header, preamble, parseTable, example, duration, delta, muxHeader, muxExample, parseTrace, traceExample};");
  const {header, preamble, parseTable, example, duration, delta, muxHeader, muxExample, parseTrace, traceExample} =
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
  const muxFields = strings(producer.match(/^MUX_COLUMNS = \(([^)]+)\)/m)[1]);
  const columns = pinTable("2/2", "2/1").split("\n")[0].split("\t");
  columns.splice(15, 0, ...muxFields);
  equal(columns.join("\t"), muxHeader, "mux header");
  const loadRef = text => get("referenceFile").onchange({target: {files: [{text, size: 500}]}});
  const entry = (r, c) => at("intervals", r, c);
  const note = (r, c) => entry(r, c).children[0].textContent;
  const series = (switched, mode) => {
    const fields = muxExample(switched).split("\n")[1].split("\t");
    fields[0] = mode;
    if (mode === "manual") fields[1] = "0→1";
    else if (mode !== "off") fields[3] = "0/0";
    return fields.join("\t");
  };
  get("muxDemo").onclick();
  assert(!get("timing").hidden && get("referenceLoad").hidden, "demo is separate from imports");
  equal(note(0, 1), "+4 次", "same-time changes included");
  equal(note(0, 2), "−2 ms", "PB4 difference");
  equal(note(0, 3), "−500 µs", "TIM3 difference");
  equal(note(0, 4), "−1 ms", "PB3 difference");
  equal(note(0, 5), "−750 µs", "TIM2 difference");
  const multiple = [muxHeader, series(true, "off"), series(false, "normal"), series(true, "manual")].join("\n");
  await load(async () => multiple);
  assert(!get("referenceLoad").hidden && get("clearReference").hidden, "file controls");
  equal(note(0, 2), "−2 ms", "same table reference");
  assert(note(2, 0).includes("窗口不同") && !entry(2, 2).children.length, "no mixed windows");
  assert(!get("timingPicker").hidden, "inline picker for multiple cases");
  equal(get("timingBase").value, base.value, "picker follows default");
  get("timingBase").onchange({target: {value: "off"}});
  equal(base.value, "off", "inline picker updates global reference");
  equal(note(1, 3), "+500 µs", "change same-table reference");
  const reversed = [muxHeader, series(true, "normal"), series(false, "off")].join("\n");
  await loadRef(async () => reversed);
  assert(get("timingPicker").hidden, "hide local selector during external comparison");
  equal(note(0, 2), "−2 ms", "paired by name");
  equal(note(1, 2), "+2 ms", "paired by name, swapped order");
  equal(entry(0, 3).children[1].textContent, "参照 250 ms", "external reference value");
  assert(note(2, 0).includes("无同名") && !entry(2, 1).children.length, "missing case");
  assert(get("timingStatus").textContent.includes("2 / 3"), "matched cases");
  base.value = "manual";
  base.onchange();
  equal(note(1, 2), "+2 ms", "external comparison independent of base");
  for (const invalid of [data, pinTable("2/2", "2/1"), muxHeader + "\n" + series(true, "silent")]) {
    await loadRef(async () => invalid);
    assert(get("timingError").textContent.includes("未替换"), "reject incompatible reference");
    equal(note(1, 2), "+2 ms", "keep reference on error");
  }
  get("clearReference").onclick();
  assert(get("clearReference").hidden && !get("timingError").textContent, "clear reference");
  assert(!entry(0, 2).children.length, "restore different-window guard");
  equal(get("timingBase").value, "manual", "global selection retained after clearing comparison");
  await load(async () => muxExample(true));
  await loadRef(async () => muxExample(true).replace("249500000", "249499999"));
  equal(note(0, 3), "+1 ns", "positive nanosecond difference");
  equal(note(0, 4), "0 ns", "equal times");
  const stale = loadRef(() => new Promise(resolve => { finish = resolve; }));
  await load(async () => muxExample(true));
  finish(muxExample(false));
  await stale;
  assert(get("clearReference").hidden && !entry(0, 2).children.length, "ignore stale reference");
  await loadRef(async () => muxExample(false));
  await load(async () => pinTable("2/2", "2/1"));
  assert(get("timing").hidden && !get("intervals").children.length, "clear timing for old tables");
  for (const [i, value] of [[15, "-1"], [15, "0"], [16, "1000000001"], [16, "249499999"],
                           [17, "250000001"], [17, "0"], [18, "1e6"], [19, ""]]) {
    const fields = series(true, "off").split("\t");
    fields[i] = value;
    rejects(muxHeader + "\n" + fields.join("\t"));
  }
  rejects(muxExample(true).replace("PB4 匹配 ns", "PB3 匹配 ns"));
  rejects(muxExample(true) + "\n" + normal.join("\t"));
  const zero = series(true, "off").split("\t");
  zero.splice(13, 7, "2/0", "2/0", 0, 0, 0, 0, 0);
  equal(parseTable(muxHeader + "\n" + zero.join("\t"))[0].timing[0], 0, "AF0 with running timers");

  // Mux CSV remains independent from the current comparison and its baseline.
  const demoCSV = traceExample();
  const parsedTrace = parseTrace("\uFEFF" + demoCSV.replace(/\n/g, "\r\n") + "\r\n");
  equal(parsedTrace.events.length, 5, "all writes retained");
  equal(parsedTrace.spans.length, 4, "no zero-width or phantom intervals");
  equal(parsedTrace.spans[2].pins[1].mode, 1, "PB3 GPIO output");
  equal(parsedTrace.spans[3].pins[0].hit, 1, "last write wins");
  equal(parsedTrace.totals[1][1], 749250000, "whole window high time");
  const [csvHeader, first, second, third, fourth, fifth, last] = demoCSV.split("\n");
  const noChange = csvHeader + "\nsummary,,1000000000,2,0,0,2,0,0,0,0,0,0,0,0,0,0";
  const burst = [csvHeader, ...Array.from({length:32}, (_, i) =>
    (i % 2 ? fifth : fourth).replace(/^change,\d+/, "change," + (i + 6))),
    last.replace(",5,5,0,0,", ",37,32,5,1,")].join("\n");
  const partial = parseTrace(burst);
  equal(partial.unknown, 3000000, "no reset assumption before retained writes");
  equal(partial.spans[0].pins, null, "unknown prefix");
  equal(partial.events[0].seq, 6, "keep original sequence");
  equal(partial.spans.length, 2, "one known span after burst");
  const manual = [csvHeader, first.replace(",1,0,", ",1,1000100000,"),
    "change,2,1000100000,2,2,1,1,1,0,,,,,,,,",
    "summary,,1050000000,2,2,1,1,1,0,2,2,0,0,49900000,12400000,0,0"].join("\n");
  equal(parseTrace(manual).totals[0][0], 49900000, "manual timing");
  const ns = [csvHeader, first.replace(",1,0,", ",1,999999999,"),
    "summary,,1000000000,2,2,1,2,1,1,1,1,0,0,1,1,1,0"].join("\n");
  equal(parseTrace(ns).spans[1].start, 999999999, "nanosecond resolution");
  const changeField = (line, index, value) => {
    const f = line.split(",");
    f[index] = value;
    return demoCSV.replace(line, f.join(","));
  };
  for (const bad of ["", data, csvHeader, demoCSV + "\n" + last, demoCSV + ",", "x".repeat(65537),
    demoCSV.replace(second, ""), demoCSV.replace(first, "change,1,0,2,0,0,2,0,0,,,,,,,,"),
    demoCSV.replace(second, first.replace(",1,0,", ",2,1000000,")),
    burst.replace("998000000","996999999"), burst.replace(",37,32,5,1,", ",37,32,5,0,"),
    burst.replace(",37,32,5,1,", ",37,32,4,1,"), burst.replace("change,6,", "change,1,"),
    ...[[first,0,"summary"],[first,1,"2"],[first,2,"-1"],[first,3,"4"],[first,4,"16"],
      [first,5,"0"],[second,2,"1e6"],[third,2,"999999"],[fifth,2,"1000000001"],
      [first,9,"0"],[last,1,"1"],[last,2,"0"],[last,9,"9007199254740992"],[last,10,"4"],
      [last,13,"998000001"],[last,14,"998000001"],[last,15,"999000001"],[last,16,""],
      [last,6,"<img>"]].map(args => changeField(...args)),
      demoCSV.replace(last, last.replace(",2,2,1,", ",2,5,0,"))]) {
    let rejected = false;
    try { parseTrace(bad); } catch { rejected = true; }
    assert(rejected, "invalid CSV accepted: " + bad.slice(-100));
  }
  const importCSV = (text, size = 500) => get("traceFile").onchange({target:{files:[{text,size}]}});
  const before = get("status").textContent;
  get("openTrace").onclick();
  assert(!get("traceView").hidden && get("reportView").hidden, "open isolated CSV view");
  const writes = () => get("events").children;
  const choose = i => writes()[i].children[0].children[0].onclick();
  equal(writes()[3].children[4].textContent, "0 ns", "same timestamp shown");
  choose(3);
  assert(get("inspect").textContent.includes("#4") && get("inspect").textContent.includes("AF5"), "locate first write");
  choose(4);
  assert(get("inspect").textContent.includes("#5") && get("inspect").textContent.includes("AF2"), "locate second write");
  get("fitAll").onclick();
  equal(get("range").textContent, "当前跨度 1000 ms", "full window");
  get("zoomIn").onclick();
  equal(get("range").textContent, "当前跨度 500 ms", "zoom");
  get("later").onclick();
  equal(get("ruler").children[0].textContent, "250 ms", "pan right");
  get("earlier").onclick();
  assert(get("earlier").disabled, "left boundary");
  await importCSV(async () => burst);
  equal(get("track4").children[0].className, "unknown", "hatch unknown interval");
  get("track4").children[0].onmouseenter();
  assert(get("inspect").textContent.includes("未知"), "gap information");
  equal(get("totals").children[0].children[1].textContent, "998 ms", "keep truncated totals");
  equal(writes().length, 32, "burst rows");
  await importCSV(async () => noChange);
  assert(get("fitEvents").disabled && !writes().length, "clear timeline selection");
  equal(get("track3").children[0].className, "miss", "reset status");
  for (const read of [async () => data, async () => {throw new Error("private");}]) {
    await importCSV(read);
    assert(get("traceError").textContent.startsWith("未替换") && !writes().length, "invalid import preserves CSV");
  }
  await importCSV(async () => demoCSV, 65537);
  assert(get("traceError").textContent.includes("64 KiB"), "reject oversized CSV");
  const delayed = importCSV(() => new Promise(resolve => { finish = resolve; }));
  await importCSV(async () => manual);
  finish(demoCSV);
  await delayed;
  equal(writes().length, 2, "stale file ignored");
  get("traceDemo").onclick();
  equal(writes().length, 5, "restore CSV demo");
  get("back").onclick();
  equal(get("status").textContent, before, "preserve TSV");
  assert(get("traceView").hidden && !get("reportView").hidden, "return to TSV");

  if (process.env.SMARTLOCK_PROBE_DIR) {
    for (const [name, count] of Object.entries({continuous:0, stopped:0, matched:1, gpio:2, mismatch:1, switching:5})) {
      const csv = fs.readFileSync(path.join(process.env.SMARTLOCK_PROBE_DIR, name + ".csv"), "utf8");
      const trace = parseTrace(csv);
      equal(trace.total, count, name + " exported changes");
      if (name === "switching") equal(JSON.stringify(trace), JSON.stringify(parsedTrace), "export matches CSV demo");
    }
  }

  if (process.env.SMARTLOCK_TRACE_DIR) {
    const exports = {continuous:noChange, "early stop":noChange, "waiting for PC4":noChange,
      "history overflow":burst, manual, switching:demoCSV, matched:null, GPIO:null, mismatch:null};
    for (const [name, sample] of Object.entries(exports)) {
      const csv = fs.readFileSync(path.join(process.env.SMARTLOCK_TRACE_DIR, name + ".csv"), "utf8");
      await importCSV(async () => csv);
      equal(get("traceError").textContent, "", name + " imported");
      const current = parseTrace(csv);
      equal(writes().length, current.events.length, name + " all event rows");
      if (sample) equal(JSON.stringify(current), JSON.stringify(parseTrace(sample)), name + " expected timeline");
    }
  }

  // Optional end-to-end input from the two --case off synthetic probe exports.
  if (process.argv.length > 2) {
    const [current, reference] = process.argv.slice(2).map(file => fs.readFileSync(file, "utf8"));
    for (const [text, switched] of [[current, true], [reference, false]]) {
      equal(JSON.stringify(parseTable(text)), JSON.stringify(parseTable(muxExample(switched))), "actual probe");
    }
    await load(async () => current);
    await loadRef(async () => reference);
    equal(note(0, 3), "−500 µs", "observed TIM3 delta");
    equal(note(0, 5), "−750 µs", "observed TIM2 delta");
  }
  return checks;
}

test(html, producer).then(n => console.log("SmartLock startup checks passed:", n))
  .catch(error => { console.error(error); process.exitCode = 1; });
