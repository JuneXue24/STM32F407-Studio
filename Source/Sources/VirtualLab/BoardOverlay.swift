import Foundation

// Project the two 2×22 headers using the same 90×116 mm model and orthographic
// camera as the offline viewer. The overlay never intercepts a board gesture.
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
      let headers = [], active = new Set(), show = false, highlight = false;
      function labels() {
        const [w,h] = size(), d = devicePixelRatio || 1;
        if (!w || !h) return;
        if (overlay.width !== Math.round(w*d) || overlay.height !== Math.round(h*d)) {
          overlay.width = Math.round(w*d); overlay.height = Math.round(h*d);
        }
        g.setTransform(d,0,0,d,0,0);
        g.clearRect(0,0,w,h);
        if (!show && !highlight) return;
        const s = cssScale(w,h), m = matrix3;
        const rects = [];
        const dots = [];
        headers.forEach((list,k) => list.forEach((name,i) => {
          if (!/^P[A-EH]\d+$/.test(name)) return;
          const hot = highlight && active.has(name);
          if (!hot && !show) return;
          const x = (k ? 80.1 : 6.05) + (i%2)*2.54 - 45;
          const y = 58 - (k ? 20.6 : 22.6) - Math.floor(i/2)*2.54;
          const z = m[8] < 0 ? -2.5 : 6.65;
          const px = w/2+pan[0]+s*(m[0]*x+m[3]*y+m[6]*z);
          const py = h/2+pan[1]-s*(m[1]*x+m[4]*y+m[7]*z);
          dots.push({px,py,name,hot,side:(i%2 ? 1 : -1)*(m[0] < 0 ? -1 : 1)});
        }));
        dots.sort((a,b)=>Number(b.hot)-Number(a.hot));
        for (const {px,py,name,hot,side} of dots) {
          if(px<0||py<0||px>w||py>h)continue;
          g.fillStyle = hot ? '#ffb04c' : '#55cce2';
          g.beginPath();g.arc(px,py,hot?3:1.6,0,Math.PI*2);g.fill();
          const tx=clamp(px+side*26,18,w-18);
          if(rects.some(([a,b])=> Math.abs(a-tx)<35 && Math.abs(b-py)<13))continue;
          rects.push([tx,py]);
          g.fillStyle=hot?'#854203':'#103549';g.fillRect(tx-16,py-6,32,12);
          g.fillStyle='white';g.font='10px Menlo,monospace';g.textAlign='center';g.fillText(name,tx,py+3);
        }
      }
      const original = window.redraw;
      window.redraw = function(){original();labels()};
      new ResizeObserver(labels).observe(canvas);
      window.studioPins = (dark, names, used, visible, wired) => {
        document.documentElement.classList.toggle('dark', dark);
        headers=names; active=new Set(used); show=visible; highlight=wired; labels();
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
