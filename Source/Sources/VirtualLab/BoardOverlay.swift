import Foundation

// Project board headers using the active board descriptor's dimensions and
// header coordinates (F407 90×116 mm or F103 22.86×53.34 mm) and the same
// orthographic camera as the offline viewer. Never intercepts board gestures.
enum BoardOverlay {
    static let script = #"""
    (() => {
      const css = document.createElement('style');
      css.textContent = [
        '.embedded .toolbar,.embedded .hint{display:none}',
        '.embedded.dark main{background:radial-gradient(#344553 0.7px,transparent 1px) 0 0/18px 18px,#101923}',
        '.embedded.dark #selection{background:#182735;color:#e4f1fa}',
        '.embedded.dark body{background:#101923}',
        '#pin-layer{position:absolute;inset:0;pointer-events:none;width:100%;height:100%}'
      ].join('');
      document.head.appendChild(css);
      const overlay = document.createElement('canvas');
      overlay.id = 'pin-layer';
      canvas.parentElement.appendChild(overlay);
      const g = overlay.getContext('2d');
      let boardCfg = null;
      let headers = [], active = new Set(), show = false, highlight = false, searchPin = '';
      const card = document.createElement('div');
      card.style.cssText = 'position:fixed;pointer-events:none;z-index:100;white-space:pre-line;overflow-wrap:anywhere;max-width:min(280px,80vw);border-radius:13px;padding:10px 13px;box-shadow:0 3px 18px #0003;font:12px/1.6 -apple-system,sans-serif;display:none';
      document.body.appendChild(card);
      let targets=[], boxes=[], focus=null, timer, serial=0;
      function clearPin(){
        clearTimeout(timer); focus=null; serial++; card.style.display='none';
      }
      function present(lines){
        const {px,py,name,connector}=focus, b=canvas.getBoundingClientRect();
        card.textContent=name+'  ·  '+connector+'\n'+lines;
        card.style.display='block';
        const width=card.offsetWidth, height=card.offsetHeight;
        card.style.left=clamp(b.left+px+(px<b.width/2?18:-width-18),4,innerWidth-width-4)+'px';
        card.style.top=clamp(b.top+py-height/2,4,innerHeight-height-4)+'px';
      }
      function query(){host.postMessage({inspect:focus.name, serial})}
      window.studioReading=(id,lines)=>{
        if(!focus || id!==serial)return;
        present(lines); timer=setTimeout(query,300);
      };
      function hover(x,y){
        let best=null, distance=8;
        for(const t of targets){
          const r=Math.hypot(x-t.px,y-t.py);
          if(r<distance){best=t;distance=r}
        }
        if(!best)best=boxes.find(b=>Math.abs(x-b.x)<=16 && Math.abs(y-b.y)<=6)?.target;
        if(!best){clearPin();return}
        if(best===focus)return;
        clearPin(); focus=best;
        timer=setTimeout(()=>{present('正在读取…');query()},180);
      }
      canvas.addEventListener('pointermove',e=>{if(!e.buttons)hover(...local(e))});
      for(const type of ['pointerdown','pointerleave','pointercancel','wheel'])canvas.addEventListener(type,clearPin);
      window.addEventListener('blur',clearPin);
      document.addEventListener('visibilitychange',clearPin);
      // Endpoints use the same projected coordinates as the GPIO inspector.
      // Reserve a strip outside the interactive board for the module sockets.
      let leads=[], darkMode=false, picked=-1;
      const strip=52;
      function drawLeads(dots,w,h){
        if(!leads.length)return '';
        const colors={R:'#ff5361',G:'#28ce88',B:'#419cff',AO:'#14c7ad',DO:'#ffac38',
                      TX:'#23c9ea',RX:'#ffac38',PWM:'#ad81ff',SCL:'#ffac38',SDA:'#22c1ca'};
        const width=Math.min(104,w/leads.length), left=(w-width*leads.length)/2;
        const paths=leads.map(([signal,pin],i)=>{
          const target=dots.find(t=>t.name===pin);
          const visible=target && target.px>=0 && target.px<=w && target.py>=0 && target.py<=h;
          return {signal,pin,i,target,visible,x:left+(i+.5)*width,
                  color:colors[signal]||['#12bdd1','#ffad31','#ac84ff','#f26782'][i%4]};
        });
        g.save();
        g.fillStyle=darkMode?'#192936':'#e5edf2';
        g.fillRect(0,h,w,strip);
        g.lineCap='round';
        for(const p of paths){
          if(!p.visible)continue;
          const {px,py}=p.target;
          const bend=Math.min(60,Math.max(14,(h-py)*.38));
          g.globalAlpha=picked<0||picked===p.i?1:.16;
          g.beginPath();g.moveTo(px,py);
          const lift=cssScale(w,h)*(matrix3[8]<0?-12:12);
          g.bezierCurveTo(px+matrix3[6]*lift+(px<w/2?-1:1)*bend,
                          py-matrix3[7]*lift-bend,p.x,h-bend,p.x,h+5);
          for(const [weight,ink] of [[5,'#0c1b2bcc'],[3,p.color],[.8,'#ffffff77']]){
            g.lineWidth=weight;g.strokeStyle=ink;g.stroke();
          }
          g.fillStyle='#142332';g.strokeStyle=p.color;g.lineWidth=2;
          g.beginPath();g.arc(px,py,4,0,Math.PI*2);g.fill();g.stroke();
        }
        g.globalAlpha=1;g.textAlign='center';
        for(const {i,x,color,signal,pin,target,visible} of paths){
          if(i===picked){g.fillStyle=darkMode?'#324756':'#cbdce8';g.fillRect(x-width/2,h+9,width,43)}
          g.fillStyle='#142332';g.fillRect(x-6,h,12,10);
          g.fillStyle=color;g.fillRect(x-4,h+2,8,5);
          g.fillStyle=darkMode?'#f3f9ff':'#102938';g.font='bold 12px Menlo,monospace';
          g.fillText(signal,x,h+26,width-4);
          g.font='11px Menlo,monospace';
          g.fillText(!target?pin+' · 未引出':visible?pin:pin+' · 画外',x,h+42,width-4);
        }
        g.restore();
        return paths.filter(p=>p.visible).map(p=>p.signal+'='+p.pin).join(',');
      }
      function pickLead(index){
        if(index===picked)return;
        picked=index;labels();
        if(index>=0){
          const t=targets.find(t=>t.name===leads[index][1]);
          if(t)hover(t.px,t.py);
        }
      }
      function socket(e){
        if(!leads.length)return -1;
        const [x,y]=local(e),[w,h]=size(),width=Math.min(104,w/leads.length);
        const i=Math.floor((x-w/2)/width+leads.length/2);
        return y>=h && y<h+strip && i>=0 && i<leads.length?i:-1;
      }
      canvas.parentElement.addEventListener('click',e=>{
        const i=socket(e);
        if(i>=0)host.postMessage({registerPin:leads[i][1]});
      });
      canvas.parentElement.addEventListener('pointermove',e=>{
        if(e.buttons)return;
        const i=socket(e);
        canvas.parentElement.style.cursor=i>=0?'pointer':'';
        pickLead(i);
      },true);
      canvas.parentElement.addEventListener('pointerleave',()=>pickLead(-1));
      function projectHeaderPins(w,h,s,m){
        const dots = [];
        if (boardCfg && Array.isArray(boardCfg.headers) && boardCfg.headers.length) {
          const halfW = boardCfg.width / 2, halfH = boardCfg.height / 2;
          for (const hdr of boardCfg.headers) {
            const cols = Math.max(1, hdr.columns || 1);
            const pitch = hdr.pitch || 2.54;
            const list = hdr.pins || [];
            list.forEach((name, i) => {
              const isGPIO = /^P[A-EH]\d+$/.test(name);
              const matched = searchPin && name.toUpperCase() === searchPin;
              if (!isGPIO && !matched) return;
              const col = i % cols, row = Math.floor(i / cols);
              const bx = hdr.originX + col * pitch;
              const by = hdr.originY + row * pitch;
              const x = bx - halfW;
              const y = halfH - by;
              const z = m[8] < 0 ? (hdr.backZ ?? -2.5) : (hdr.frontZ ?? 6.65);
              const px = w/2 + pan[0] + s*(m[0]*x + m[3]*y + m[6]*z);
              const py = h/2 + pan[1] - s*(m[1]*x + m[4]*y + m[7]*z);
              const hot = (highlight && active.has(name)) || matched;
              const side = (bx < halfW ? -1 : 1) * (m[0] < 0 ? -1 : 1);
              dots.push({connector: hdr.id + " · " + (i+1) + " 脚", px, py, name, hot, matched, side});
            });
          }
          return dots;
        }
        headers.forEach((list,k) => list.forEach((name,i) => {
          const isGPIO = /^P[A-EH]\d+$/.test(name);
          const matched = searchPin && name.toUpperCase() === searchPin;
          if (!isGPIO && !matched) return;
          const hot = (highlight && active.has(name)) || matched;
          const x = (k ? 80.1 : 6.05) + (i%2)*2.54 - 45;
          const y = 58 - (k ? 20.6 : 22.6) - Math.floor(i/2)*2.54;
          const z = m[8] < 0 ? -2.5 : 6.65;
          const px = w/2+pan[0]+s*(m[0]*x+m[3]*y+m[6]*z);
          const py = h/2+pan[1]-s*(m[1]*x+m[4]*y+m[7]*z);
          dots.push({connector:"P"+(k+1)+" · "+(i+1)+" 脚",px,py,name,hot,matched,side:(i%2 ? 1 : -1)*(m[0] < 0 ? -1 : 1)});
        }));
        return dots;
      }
      function labels() {
        clearPin(); targets=[]; boxes=[];
        const [w,h] = size(), d = devicePixelRatio || 1;
        if (!w || !h) return '';
        const total=h+(leads.length?strip:0);
        if (overlay.width !== Math.round(w*d) || overlay.height !== Math.round(total*d)) {
          overlay.width = Math.round(w*d); overlay.height = Math.round(total*d);
        }
        g.setTransform(d,0,0,d,0,0);
        g.clearRect(0,0,w,total);

        const s = cssScale(w,h), m = matrix3;
        const rects = [];
        const dots = projectHeaderPins(w,h,s,m);
        dots.sort((a,b)=>Number(b.matched)-Number(a.matched) || Number(b.hot)-Number(a.hot));
        for (const target of dots) {
          const {px,py,name,hot,matched,side}=target;
          if(px<0||py<0||px>w||py>h)continue;
          targets.push(target);
          if(leads.length && leads.some(pair=>pair[1]===name))continue;
          if(!hot && !show && !matched)continue;
          g.fillStyle = matched ? '#ff5361' : hot ? '#ffb04c' : '#55cce2';
          g.beginPath();g.arc(px,py,matched?4.5:hot?3:1.6,0,Math.PI*2);g.fill();
          if (matched) {
            g.strokeStyle='#ffffff';g.lineWidth=1.5;
            g.beginPath();g.arc(px,py,7,0,Math.PI*2);g.stroke();
          }
          const tx=clamp(px+side*26,18,w-18);
          if(!matched && rects.some(([a,b])=> Math.abs(a-tx)<35 && Math.abs(b-py)<13))continue;
          rects.push([tx,py]); boxes.push({x:tx,y:py,target});
          g.fillStyle=matched?'#b32634':hot?'#854203':'#103549';g.fillRect(tx-16,py-6,32,12);
          g.fillStyle='white';g.font='10px Menlo,monospace';g.textAlign='center';g.fillText(name,tx,py+3);
        }
        return drawLeads(dots,w,h);
      }
      const original = window.redraw;
      let camera;
      window.redraw = function(){
        original();
        const next = [zoom,...pan,...matrix3].join();
        if(camera !== next){camera=next;labels()}
      };
      new ResizeObserver(labels).observe(canvas);
      window.studioBoardConfig = (jsonText) => {
        try { boardCfg = jsonText ? JSON.parse(jsonText) : null; } catch { boardCfg = null; }
        labels();
      };
      window.studioFocusPin = (pinName) => {
        searchPin = (pinName || '').trim().toUpperCase();
        labels();
      };
      window.studioResetBoardState = () => {
        clearPin(); leads=[]; active=new Set(); picked=-1; searchPin=''; tag.textContent='';
        if (window.boardIndicators) window.boardIndicators([false,false,false,false], false, false, true, false, false);
        labels();
      };
      window.studioPins = (dark, names, used, visible, wired, wires=[]) => {
        leads=wires;darkMode=dark;picked=-1;
        canvas.style.height=leads.length?'calc(100% - '+strip+'px)':'100%';
        tag.style.bottom=(leads.length?strip+10:10)+'px';
        document.documentElement.classList.toggle('dark', dark);
        card.style.background=dark?'#182735':'#f9fcff';
        card.style.color=dark?'#edf7ff':'#102638';
        headers=names; active=new Set(used); show=visible; highlight=wired; return labels();
      };
      window.studioCamera = (action, saved) => {
        if(action==='restore' && saved) { window.boardRestoreCamera(JSON.parse(saved)); return; }
        if(action==='放大'||action==='缩小') { zoomBy(action==='放大'?1.25:.8);return; }
        if(action==='俯视') {preset('front');rotate(axis(1,0,0,-.78));return;}
        preset(action==='正面'?'front':action==='背面'?'back':'three');
      };
    })();
    """#
}
