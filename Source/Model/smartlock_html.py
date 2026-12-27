"""Rebuild just the SmartLock viewer, keeping the committed GLB byte-for-byte."""
import argparse
import base64
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def write_viewer(raw, check=False):
    template=Path(__file__).with_name('viewer.html').read_text()

    def replace(before,after):
        nonlocal template
        if before not in template:
            raise ValueError(f'Cannot find viewer hook {before!r}')
        template=template.replace(before,after)


    replace('STM32F407','XYD SmartLock V2.3')
    replace('XYD / V3.2.1','F401 · PCB V2.51')
    replace('信盈达开发板 · 三维查看器','信盈达智能锁 · 仅模型检查 · 尺寸估算')
    replace('w/119,h/135',"w/158,h/(pose==='three'?131:108)")
    replace('背面</button>','背面</button><button data-pose="side">侧面</button><button data-pose="iso">等轴</button>')
    replace("rotation=name==='front'", """rotation=name==='side'?axis(1,0,0,-Math.PI/2):
    name==='iso'?multiply(axis(1,0,0,-Math.atan(Math.sqrt(2))),axis(0,0,1,Math.PI/4)):
    name==='front'""")
    replace('w/158','w/(pose==="iso"?182:158)')
    replace('function tint(p){',"""function tint(p){
  if(p.mat==='Lens' && p.name==='LED4' && observedLights.red===true)return [1,.09,.08];
  if(p.mat==='Lens' && p.name==='LED3' && observedLights.green===true)return [.09,1,.32];
  if(selected===p.name)return [.99,.65,.18];""")
    replace('p.texture>=0);','p.texture>=0&&selected!==p.name);')
    replace('t=tex[p.texture]','t=selected===p.name?null:tex[p.texture]')
    replace("pose=name;tag.textContent", "pose=name;selected=null;tag.textContent")
    replace('</style>',"""#selection{max-width:92%;white-space:normal;overflow-wrap:anywhere;border-color:#dd9425;background:#ffffffee}
@media(max-width:640px){header,.toolbar .set:last-child{display:none}.toolbar{flex-wrap:wrap;gap:2px}button{min-width:22px;padding:0 5px}}
</style>""")
    a=template.index('  const names=',template.index('function pick'))
    b=template.index('const pointers=',a)
    inspector=Path(__file__).with_name('smartlock_viewer.js').read_text()
    keypad=(ROOT/'Sources/LabCore/Resources/SmartLock-Keypad.html').read_text()
    model=keypad.split('<script id="model">',1)[1].split('</script>',1)[0]
    inspector=inspector.replace("// __SMARTLOCK_KEYPAD_MODEL__",model.strip())
    template=template[:a]+"  inspect(hit);\n}\n"+inspector+"\n"+template[b:]
    replace('  textures=await decodeModel();','  textures=await decodeModel();installInspector();')
    replace('<div class="hint">',"""<form id="search">
<input type="search" aria-label="定位位号、型号或 MCU 引脚" id="lookup" list="references" placeholder="位号 / PC6 / 型号">
<datalist id="references"></datalist><button>定位</button></form><div class="hint">""")
    replace('</style>', """#search{position:absolute;right:10px;top:9px;display:flex;align-items:center;
background:#ffffffef;border:1px solid #becbce;border-radius:9px;padding:0 3px}
#lookup{font:12px system-ui;border:none;background:transparent;width:142px;padding:6px}
#search button{color:#146455;font-weight:600}
@media(max-width:720px){.hint{display:none}}
</style>""")
    replace('installInspector();','installInspector();installLCD();keyLesson.install();')
    replace('function pick(x,y){','function pick(x,y,time){')
    replace('  inspect(hit);', '  inspect(hit); if(time!==undefined) keyLesson.finish(hit,time);')
    replace('if(pointers.size===1){down=pt;', 'if(pointers.size===1){keyLesson.begin(e.timeStamp);down=pt;')
    replace("mode==='rotate')pick(...local(e));", "mode==='rotate')pick(...local(e),e.timeStamp);")
    replace('<nav class="toolbar"', """<section id="key-panel" hidden aria-label="离线触摸键练习">
<div><strong>离线练习 · 不发送至固件</strong>　<span id="key-digits"></span>
<span id="key-message" role="status"></span><div id="key-sample"></div></div>
<select id="key-mode" aria-label="键盘应答"><option value="normal">正常</option><option value="reset">复位中</option><option value="absent">断开</option></select>
<button id="key-reset">清空输入</button></section>
<nav class="toolbar" """)
    replace('<div class="set"><button id="home"', """<button id="key-toggle" aria-pressed="false" disabled>键盘练习</button>
<div class="set"><button id="home" """)
    replace('</style>', """#key-panel:not([hidden]){display:flex;align-items:center;justify-content:center;gap:8px;flex-wrap:wrap;padding:7px 10px;background:#e2f2ed;border-top:1px solid var(--line);font-size:12px;line-height:1.6}
#key-panel select,#key-panel button{background:#fff;border:1px solid #abc9c2;border-radius:6px;color:#244954;font-size:12px;height:28px}
#key-sample{color:#36635d}#key-toggle{border:1px solid #8bb5a9}
@media(max-width:840px){.toolbar{flex-wrap:wrap;gap:4px}.toolbar button{padding:0 6px}}
@media(max-width:520px){#key-panel:not([hidden]){gap:4px;padding:4px 6px}#key-panel>div{width:100%;text-align:center}}
</style>""")
    replace('  gl.enable(gl.DEPTH_TEST);',"""  const lcdMap=gl.createTexture();
  maps.push(lcdMap);
  let uploaded=null;
  gl.enable(gl.DEPTH_TEST);""")
    replace('for(const p of parts){gl.bindVertexArray(p.vao);',"""if(lcdFrame && uploaded!==lcdFrame){
      gl.bindTexture(gl.TEXTURE_2D,lcdMap);
      gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,240,240,0,gl.RGBA,gl.UNSIGNED_BYTE,lcdFrame.data);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.NEAREST);
      uploaded=lcdFrame;
    }
    for(const p of parts){if(p.lcd&&!lcdFrame)continue;gl.bindVertexArray(p.vao);""")
    replace('for(const p of parts){const t=selected===p.name?null:tex[p.texture]',
            'for(const p of parts){if(p.lcd&&!lcdFrame)continue;const t=selected===p.name?null:p.lcd?lcdFrame:tex[p.texture]')
    replace('__BOARD_DATA__',base64.b64encode(raw).decode())
    target=ROOT/'Sources/LabCore/Resources/BoardViewerSmartLock.html'
    if check:
        if target.read_bytes() != template.encode('utf-8'):
            raise SystemExit('BoardViewerSmartLock.html is stale. Run python3 Model/smartlock_html.py from Source.')
    else:
        target.write_text(template,encoding='utf-8')


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true',help='fail on stale resources without changing files')
    write_viewer((ROOT.parent / "docs/smartlock/SmartLock.glb").read_bytes(),parser.parse_args().check)
