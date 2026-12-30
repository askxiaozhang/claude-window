'use strict';
const $ = id => document.getElementById(id);
const view = $('view'), screenCanvas = $('screen'), draft = $('draft');
const ctx = screenCanvas.getContext('2d');
const source = document.createElement('canvas').getContext('2d', {willReadFrequently:true});
const clamp = (v, a, b) => Math.max(a, Math.min(v, b));
const points = new Map();
let id, tag, timer, polling, pending, hintTimer, epoch = 0;
let width = 0, height = 0, pixels, panes, editor, tiles = [];
let mode = window.pvFullWindow ? 'full' : 'chat', reading = 'chat', font = 17;
let thread, composing = false;
const drafts = new Map();
let opening = false, openedHere = false, sidebarTimer;
let W, H, contentH, zoom = 1, left = 0, topY = 0;
try { font = clamp(Number(localStorage.getItem('pv-font')) || 17, 14, 23); } catch {}

// Locate the desktop dividers from the current frame. No text recognition.
function columns() {
  let l = 0, r = width, y = 0;
  const edges = new Uint16Array(width);
  for (let j = 0; j < height; j += 4) {
    for (let x = 2, k = j*width+2; x < width-2; x++, k++) {
      if (Math.abs(pixels[k] - pixels[k+2]) > 10 &&
          Math.abs(pixels[k] - pixels[k-2]) > 9) edges[x]++;
    }
  }
  function strongest(a, b, min) {
    let found = 0;
    for (let i = Math.floor(a); i < b; i++) {
      if (edges[i] > min) { found = i; min = edges[i]; }
    }
    return found;
  }
  const divider = strongest(140, Math.min(width*.4, 500), height*.145);
  if (divider) l = divider+1;
  const card = strongest(Math.max(l+340,width*.56), width-170, height*.033);
  // A floating progress card has two matching edges at the right margin.
  const outer = strongest(width-28,width-2,height*.033);
  if (card && outer && Math.abs(edges[card]-edges[outer]) < height*.025) r = card-8;
  else if (card && edges[card] > height*.16) r = card;
  // A soft/scaled frame may lose the 1 px borders but keep the scrollbar.
  function scrollbar(a,b) {
    for(let i=Math.floor(a);i<b;i++) {
      let run=0;
      for(let j=55;j<height;j+=4) {
        const k=j*width+i;
        const dark=pixels[k-8]-pixels[k];
        run=Math.abs(dark)>40 && Math.abs(pixels[k-8]-pixels[k+8])<15 &&
          Math.abs(pixels[k]-pixels[k+1])<18 ? run+4 : 0;
        if(run>Math.max(64,height*.12)) return i+6;
      }
    }
    return 0;
  }
  if (!l) l=scrollbar(165,Math.min(width*.4,450));
  if (r===width) r=scrollbar(Math.max(l+340,width*.56),width-170) || width;
  for (let j=28; j < Math.min(height/6,74); j++) {
    let n = 0;
    for (let x=l; x<r; x+=4) {
      const k=j*width+x;
      if (Math.abs(pixels[k]-pixels[k-width])>10 && Math.abs(pixels[k]-pixels[k+width])>10) n++;
    }
    if (n > (r-l)*.16) { y=j+1; break; }
  }
  if(!y && l && r<width && height>450) y=44;
  return {l, r, y};
}

// Only paint visible static text. Preserve the original pixels for controls,
// images, incomplete lines, and the two unmodified image views.
let lines=[], drawn=0;
function prepareText(raw) {
  const output=[];
  for(const [x,y,w,h,text] of raw) {
    if(w<6 || h<9 || x<0 || x+w>width || y<0 || y+h>height) continue;
    const samples=[];
    for(let i=x;i<x+w;i+=4) {
      samples.push(pixels[y*width+i],pixels[(y+h-1)*width+i]);
    }
    samples.sort((a,b)=>a-b);
    const bg=samples[samples.length>>1];
    if(samples.filter(v=>Math.abs(v-bg)<16).length<samples.length*.65) continue;
    let fg=bg,inkCount=0;
    for(let j=y;j<y+h;j++) {
      for(let k=j*width+x;k<j*width+x+w;k++) {
        const value=pixels[k];
        if(Math.abs(value-bg)>44) inkCount++;
        if(Math.abs(value-bg)>Math.abs(fg-bg)) fg=value;
      }
    }
    if(inkCount<w*.25 || inkCount>w*h*.55) continue;
    const face=Math.round(h*.87)+'px -apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif';
    ctx.font=face;
    const measured=ctx.measureText(text).width;
    if(!measured || measured>w*1.43 || measured<w*.63) continue;
    const chars=Array.from(text);
    const widths=[0];
    for(const char of chars) widths.push(widths[widths.length-1]+ctx.measureText(char).width);
    const stops=widths.map(p=>x+p*w/widths[chars.length]);
    output.push({x,y,w,h,bg,fg,face,chars,stops});
  }
  return output;
}
function nativeText(t) {
  for(const line of lines) {
    const {x,y,w,h,bg,fg,face,chars,stops}=line;
    const mid=y+h/2;
    if(mid<t.y || mid>=t.y+t.h || x+w<=t.x || x>=t.x+t.w) continue;
    if(mode==='chat' && editor && mid>editor.top-5) continue;
    const cut=boundary=>{
      if(boundary<=x+5) return 0;
      if(boundary>=x+w-Math.min(13,h*.72)) return chars.length;
      let n=0;
      while(n<chars.length && (stops[n]+stops[n+1])/2<boundary) n++;
      return n;
    };
    const first=cut(t.x),last=cut(t.x+t.w);
    const text=chars.slice(first,last).join('');
    if(!text.trim()) continue;
    const a=Math.max(x,t.x),b=Math.min(x+w,t.x+t.w);
    const top=Math.max(y,t.y),bottom=Math.min(y+h,t.y+t.h);
    const dx=t.dx+(a-t.x)*t.s,dy=t.dy+(top-t.y)*t.s;
    const dw=(b-a)*t.s,dh=(bottom-top)*t.s;
    if(dh<8 || dw<4) continue;
    ctx.save();
    ctx.font=face;
    const metrics=ctx.measureText(text);
    const heightPx=metrics.actualBoundingBoxAscent+metrics.actualBoundingBoxDescent;
    if(heightPx && metrics.width) {
      ctx.fillStyle='rgb('+bg+','+bg+','+bg+')';
      ctx.fillRect(dx-.3,dy-.3,dw+.6,dh+.6);
      ctx.fillStyle='rgb('+fg+','+fg+','+fg+')';
      ctx.translate(dx,dy+dh/2);
      ctx.scale(dw/metrics.width,Math.min(t.s,dh/heightPx));
      ctx.fillText(text,0,(metrics.actualBoundingBoxAscent-metrics.actualBoundingBoxDescent)/2);
      drawn++;
    }
    ctx.restore();
  }
}

function frame(pic, nextId, raw, headers) {
  const changed = nextId !== id || width !== pic.width || height !== pic.height;
  if (changed) {
    width = source.canvas.width = pic.width;
    height = source.canvas.height = pic.height;
    points.clear();
    resetScroll();
    cancelOpening();
    openedHere=false;
  }
  source.drawImage(pic,0,0);
  const data = source.getImageData(0,0,width,height).data;
  pixels = new Uint8Array(width*height);
  for (let i=0; i<pixels.length; i++) pixels[i]=data[4*i+1];
  lines=prepareText(raw);
  const [l,r,y]=(headers.get('X-PV-Chat')||'').split(',').map(Number);
  const sidebar=Number(headers.get('X-PV-Sidebar'));
  const previous=panes;
  if(l>=0 && r<=width && r-l>=200 && y>0 && y<height/4){
    panes={l,r,y};
  } else {
    panes=columns();
    if(sidebar>=120 && sidebar<panes.r-200) panes.l=sidebar;
  }
  if(previous && (panes.l!==previous.l || panes.r!==previous.r)) resetScroll();
  $('panel').hidden = panes.r === width && mode !== 'panel';
  if(opening && panes.l>=120) {
    cancelOpening();
    mode='history';
    points.clear();
  }
  if(mode==='history' && !panes.l) openedHere=false;
  if ((mode==='panel' && panes.r===width) || (mode==='history' && !panes.l)) mode=reading;
  layout(changed || (mode==='history' && !previous?.l));
}

// Keep source rectangles so taps always go to their original X11 coordinates.
function tile(x,y,w,h,dx,dy,s) {
  tiles.push({x,y,w,h,dx,dy,s});
  contentH = Math.max(contentH,dy+h*s);
}
function flow() {
  const {l,r,y} = panes;
  const x0 = l+12, x1 = r-12, span = x1-x0;
  const margin = Math.round(Math.min(20,W*.044)), room = W-2*margin;
  const ratio = font/15, maxWidth = Math.floor(room/ratio);
  const sample = [];
  for(let j=y+4;j<height;j+=13) sample.push(pixels[j*width+x0]);
  const bg = sample.sort((a,b)=>a-b)[Math.floor(sample.length/2)];
  const ink = k => Math.abs(pixels[k]-bg)>53;
  const rows = new Uint8Array(height);
  for (let j=y;j<height;j++) {
    for (let x=x0;x<x1;x++) {
      if (ink(j*width+x)) { rows[j]=1; break; }
    }
  }
  // Preserve the remote editor and model controls together, including borders.
  let dock = height, bottom = 0;
  for (let j=height-20;j>Math.max(y,height-185);j--) {
    let count=0;
    for(let x=x0+35;x<x1-35;x+=3) {
      const k=j*width+x;
      if(Math.abs(pixels[k]-pixels[k-4*width])>6 && Math.abs(pixels[k]-pixels[k+4*width])>6) count++;
    }
    if(count<=(span-70)*.24) continue;
    if(!bottom) bottom=j;
    if(j < height-58) {
      dock=j-5;
      if(bottom-j>=32 && bottom-j<=145 && bottom>height-55) {
        editor={left:x0+60,right:x1-90,top:j,bottom};
      }
      break;
    }
  }
  let last=y, baseline=12, carry=0, prevX=0, prevH=0;
  for (let start=y;start<dock;) {
    if (!rows[start]) {start++;continue;}
    let end=start+1;
    while (end<dock && (rows[end] || rows[end+1] || rows[end+2])) end++;
    const h=end-start;
    const cols=new Uint8Array(span);
    for(let j=start;j<end;j++) {
      for(let i=0;i<span;i++) if(ink(j*width+x0+i)) cols[i]=1;
    }
    const a=cols.indexOf(1), b=cols.lastIndexOf(1)+1;
    const join=carry && start-last<=9 && Math.abs(prevX-a)<8 && Math.abs(prevH-h)<=2;
    const rowY=baseline+Math.min(32, Math.max(0,start-last-3)*ratio);
    let offset=join?carry:0;
    // Only wrap normal text lines at clear gaps. Keep cards and graphics intact.
    const cuts=[a];
    if (h>=9 && h<=20) {
      let from=a;
      while (b-from+(from===a?offset:0)>maxWidth) {
        const limit=from+maxWidth-(from===a?offset:0);
        let cut=limit, best=-Infinity;
        for(let i=limit;i>Math.max(from+6,limit-maxWidth*.32);i--) {
          if(cols[i]) continue;
          let gap=1;
          while(gap<8 && !cols[i-gap]) gap++;
          const score=gap*6-(limit-i);
          if(score>best){cut=i;best=score;}
        }
        if(best===-Infinity){
          if(offset && from===a){offset=0;continue;}
          cuts.length=1;offset=0;break;
        }
        cuts.push(cut);
        from=cut;
      }
    }
    cuts.push(b);
    carry=0;
    baseline=offset?tiles[tiles.length-1].dy:rowY;
    if (h>22 || (cuts.length===2 && b-a>maxWidth)) {
      const s=room/span;
      tile(x0,start-2,span,h+4,margin,baseline,s);
      baseline=contentH+4;
    } else {
      for(let i=1;i<cuts.length;i++) {
        const length=cuts[i]-cuts[i-1];
        const indent=i===1 && offset ? offset*ratio :
          cuts.length===2 ? clamp((a-30)*room/span,0,room-length*ratio) : 0;
        tile(x0+cuts[i-1],start-1,length,h+2,margin+indent,baseline,ratio);
        baseline=contentH+Math.max(4,font*.32);
        const next=Math.ceil(indent/ratio)+length+3;
        if(h>=9 && h<=20 && b>span*.81 && next<maxWidth-32) carry=next;
        else carry=0;
      }
    }
    prevX=a;
    prevH=h;
    last=end;
    start=end;
  }
  if(dock<height){
    const s=room/span;
    tile(x0,dock,span,height-dock,margin,Math.max(baseline+14,H-(height-dock)*s-4),s);
  }
  contentH+=4;
}
function layout(reset=false) {
  const atEnd=contentH*zoom+topY-H < 1;
  W=view.clientWidth; H=view.clientHeight;
  if(!width || !W || !H || !$('notice').hidden) return;
  const dpi=Math.min(devicePixelRatio||1,Math.sqrt(12000000/(W*H)));
  const cw=Math.round(W*dpi), ch=Math.round(H*dpi);
  if(screenCanvas.width!==cw || screenCanvas.height!==ch){
    screenCanvas.width=cw; screenCanvas.height=ch;
  }
  tiles=[];
  contentH=0;
  editor=null;
  const {l,r,y}=panes;
  if(mode==='chat' && r-l>200 && width>=650 && height>=320) flow();
  if(!tiles.length) {
    const [x,sy,right]=mode==='history'?[0,y,l]:mode==='panel'?[r,y,width]:
      mode==='full'?[0,0,width]:[l,y,r];
    const s=mode==='full'?Math.min(W/width,H/height):Math.min(W/(right-x),1.55);
    tile(x,sy,right-x,height-sy,(W-(right-x)*s)/2,0,s);
  }
  if(reset) {
    zoom=1;left=0;
    topY=mode==='history'||mode==='panel'?0:H-contentH;
  } else if(atEnd && zoom===1 && mode===reading) topY=H-contentH;
  $('history').setAttribute('aria-pressed',mode==='history');
  $('history').setAttribute('aria-label',mode==='history'?'返回对话':'历史对话');
  $('history').querySelector('path').setAttribute('d',mode==='history'?'M20 12H4m7-7-7 7 7 7':'M3 6h18M3 12h13M3 18h16');
  $('panel').setAttribute('aria-pressed',mode==='panel');
  $('title').textContent=({history:'历史对话',panel:'右侧面板',full:'完整窗口'})[mode] || 'Claude';
  $('back').hidden=mode===reading || mode==='history';
  render();
}
function render() {
  left=clamp(left,W-W*zoom,0);
  topY=contentH*zoom>H ? clamp(topY,H-contentH*zoom,0) : mode==='full'?(H-contentH*zoom)/2:0;
  $('bottom').hidden=mode!==reading || contentH*zoom+topY-H<45;
  ctx.setTransform(screenCanvas.width/W,0,0,screenCanvas.height/H,0,0);
  ctx.fillStyle=pixels[width*5+Math.floor(width/2)]<90?'#252525':'#fff';
  ctx.fillRect(0,0,W,H);
  ctx.translate(left,topY);
  ctx.scale(zoom,zoom);
  drawn=0;
  ctx.imageSmoothingQuality='high';
  for (const t of tiles) {
    if ((t.dy+t.h*t.s)*zoom+topY<0 || t.dy*zoom+topY>H) continue;
    ctx.drawImage(source.canvas,t.x,t.y,t.w,t.h,t.dx,t.dy,t.w*t.s,t.h*t.s);
    if(mode==='chat' || mode==='history') nativeText(t);
  }
}
function resize() {
  const viewport=window.visualViewport;
  if(viewport) {
    document.body.style.height=viewport.height+'px';
    document.body.style.top=viewport.offsetTop+'px';
  }
  layout();
}
window.visualViewport?.addEventListener('resize',resize);
window.visualViewport?.addEventListener('scroll',resize);
new ResizeObserver(()=>layout()).observe(view);
function hint(text) {
  $('hint').textContent=text;
  $('hint').hidden=false;
  clearTimeout(hintTimer);
  hintTimer=setTimeout(()=>$('hint').hidden=true,3400);
}
function connection(text, live) {
  $('state').className=live?'live':'';
  $('state').setAttribute('aria-label',text);
  $('connection').textContent=live?(lines.length?'高清文字 · 无损画面':'无损画面'):'Claude Window · '+text;
}
function blank(message, hidden = false) {
  cancelOpening();
  resetScroll();
  tag = null;
  screenCanvas.hidden = true;
  ctx.clearRect(0,0,screenCanvas.width,screenCanvas.height);
  source.clearRect(0,0,width,height);
  lines=[];
  drawn=0;
  pixels = null;
  tiles = [];
  $('bottom').hidden=$('back').hidden=true;
  composer();
  connection(hidden ? '已最小化' : '等待连接',false);
  $('msg').textContent = message;
  $('notice').hidden = false;
  $('wake').hidden = !hidden;
  points.clear();
}
async function api(path, options, ms) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), ms);
  try {
    const r = await fetch(path, {cache:'no-store', ...options, signal:controller.signal});
    const blob = await r.blob();
    return {r, blob};
  } finally { clearTimeout(timeout); }
}
function schedule(ms) {
  clearTimeout(timer);
  if (!document.hidden) timer = setTimeout(poll, ms);
}
async function poll() {
  if (polling || document.hidden) return;
  polling = true;
  const generation = epoch;
  let delay = 450;
  try {
    const headers = {'X-PV':'1','X-PV-HD':'1'};
    if (tag) headers['If-None-Match'] = tag;
    const {r, blob} = await api('frame', {headers}, 9000);
    if (generation !== epoch || r.status === 204) return;
    const nextId = Number(r.headers.get('X-PV-ID'));
    if (r.status === 401) {
      blank('请刷新页面并重新登录');
      delay = 15000;
      return;
    }
    if (r.status === 409) {
      id = nextId;
      blank(id ? '窗口已最小化' : '请在 Mac 打开 Claude Window', !!id);
      delay = 2200;
      return;
    }
    if (!r.ok || !nextId) throw Error();
    const length=Number(r.headers.get('X-PV-Text-Bytes'));
    const raw=length?JSON.parse(await blob.slice(0,length).text()):[];
    const next = URL.createObjectURL(length?blob.slice(length,blob.size,r.headers.get('X-PV-Image')):blob);
    const pic = new Image();
    pic.src = next;
    try { await pic.decode(); } catch (e) { URL.revokeObjectURL(next); throw e; }
    if (generation !== epoch) { URL.revokeObjectURL(next); return; }
    URL.revokeObjectURL(next);
    $('notice').hidden=true;
    frame(pic,nextId,raw,r.headers);
    const nextThread=r.headers.get('X-PV-Thread');
    if(nextThread!==thread){
      if(thread && draft.value) drafts.set(thread,draft.value);
      thread=nextThread;
      draft.value=drafts.get(thread) || '';
      drafts.delete(thread);
      composing=false;
      updateDraft();
    }
    id=nextId;
    tag=r.headers.get('ETag');
    if(!tag) delay=100;
    // Retry a transiently unavailable accessibility tree even if the pixels stay still.
    else if(!thread){ tag=null; delay=1500; }
    screenCanvas.hidden=false;
    connection('已连接',true);
    composer();
  } catch {
    blank('连接中断，正在重连…');
    delay = 1800;
  } finally {
    polling = false;
    schedule(generation !== epoch ? 0 : opening || pending ? 90 : delay);
  }
}
document.addEventListener('visibilitychange', () => {
  epoch++;
  blank('正在连接…');
  schedule(0);
});
async function send(action, fields = {}) {
  if (pending || (action !== 'wake' && screenCanvas.hidden)) {
    if (action !== 'scroll') hint(pending ? '上一步操作尚未完成' : '请等待窗口连接');
    return false;
  }
  pending = true;
  composer();
  try {
    const {r} = await api('input', {
      method:'POST', headers:{'X-PV':'1','Content-Type':'application/json'},
      body:JSON.stringify({action, id, size:[width,height], ...fields})
    }, 15000);
    if (r.status !== 204) throw Error();
    return true;
  } catch {
    hint(action==='reply'?'未确认发送，请先核对远端草稿和消息，避免重复发送':'请检查远端内容和焦点，再操作');
    return false;
  } finally {
    pending = false;
    composer();
    schedule(50);
    if(action!=='scroll') drainScroll();
  }
}
$('wake').onclick = () => send('wake');

function composer(){
  draft.disabled=screenCanvas.hidden || !thread;
  draft.placeholder=thread?'回复 Claude…':'请先打开对话';
  $('type').disabled=pending || composing || draft.disabled || !draft.value.trim();
}
function cancelOpening() {
  opening=false;
  clearTimeout(sidebarTimer);
  $('history').removeAttribute('aria-busy');
  $('history').disabled=false;
}
async function changeMode(next) {
  if(!panes || screenCanvas.hidden) return;
  if(opening) return;
  resetScroll();
  points.clear();
  if(next==='history' && !panes.l){
    opening=true;
    $('history').disabled=true;
    $('history').setAttribute('aria-busy','true');
    const original=id, generation=epoch;
    const ok=await send('sidebar',{open:true});
    if(!ok || generation!==epoch || id!==original || screenCanvas.hidden) {
      cancelOpening();
      return;
    }
    openedHere=true;
    if(opening) {
      tag=null;
      sidebarTimer=setTimeout(()=>{
        cancelOpening();
        hint('暂时没有收到侧栏画面，请重试');
      },4000);
    }
    return;
  }
  if(mode==='history' && next!=='history' && openedHere){
    openedHere=false;
    send('sidebar',{open:false});
  }
  if(next==='chat'||next==='column') reading=next;
  mode=next;
  layout(true);
}
function menu(open){
  if(open) draft.blur();
  $('overlay').hidden=!open;
  for(const key of ['keys','more']) $(key).setAttribute('aria-expanded',open);
  $('font').value=font;
  document.querySelectorAll('[data-mode]').forEach(b=>b.setAttribute('aria-pressed',b.dataset.mode===mode));
}
$('home').onclick=$('back').onclick=()=>changeMode(reading);
$('history').onclick=()=>changeMode(mode==='history'?reading:'history');
$('panel').onclick=()=>changeMode(mode==='panel'?reading:'panel');
$('more').onclick=$('keys').onclick=()=>menu(true);
$('close').onclick=()=>menu(false);
$('overlay').onclick=e=>{if(e.target===$('overlay')) menu(false);};
$('bottom').onclick=()=>layout(true);
document.querySelectorAll('[data-mode]').forEach(b=>b.onclick=()=>{menu(false);changeMode(b.dataset.mode);});
function setFont(delta){
  font=clamp(font+delta,14,23);
  $('font').value=font;
  try{localStorage.setItem('pv-font',font);}catch{}
  changeMode('chat');
  menu(true);
}
$('smaller').onclick=()=>setFont(-1);
$('larger').onclick=()=>setFont(1);
async function keypress(key) {
  menu(false);
  if (draft.value && key==='Return') return hint('请使用输入框旁的发送按钮');
  await send('key',{key});
}
document.querySelectorAll('[data-key]').forEach(b=>b.onclick=()=>keypress(b.dataset.key));
$('type').onclick=async()=>{
  const text=draft.value.trim(), target=thread;
  if(!target || !text || pending || composing || screenCanvas.hidden) return;
  draft.blur();
  draft.readOnly=true;
  try {
    if(await send('reply',{text,thread:target})){
      if(thread===target && draft.value.trim()===text){
        draft.value='';
        updateDraft();
        if(!screenCanvas.hidden) layout(true);
      } else if(drafts.get(target)?.trim()===text) drafts.delete(target);
    }
  } finally {
    draft.readOnly=false;
    composer();
  }
};
function updateDraft(){
  draft.value=draft.value.replace(/[\r\n]+/g,' ');
  draft.style.height='auto';
  draft.style.height=draft.scrollHeight+'px';
  composer();
}
draft.oninput=event=>{if(!event.isComposing) updateDraft();};
draft.addEventListener('compositionstart',()=>{composing=true;composer();});
draft.addEventListener('compositionend',()=>{composing=false;updateDraft();});
draft.onkeydown=e=>{if(e.key==='Enter' && !e.isComposing){e.preventDefault();draft.blur();}};
draft.onfocus=()=>{
  if(mode===reading) layout(true);
};

let start, scrolling, multi, lastY;
function point(e) {
  const b=view.getBoundingClientRect();
  return {x:e.clientX-b.left,y:e.clientY-b.top};
}
function map(p) {
  const x=(p.x-left)/zoom, y=(p.y-topY)/zoom;
  const t=tiles.find(t=>x>=t.dx && x<t.dx+t.w*t.s && y>=t.dy && y<t.dy+t.h*t.s);
  if(t) return {x:Math.floor(t.x+(x-t.dx)/t.s),y:Math.floor(t.y+(y-t.dy)/t.s)};
}
function pair(){
  const [a,b]=points.values();
  return {x:(a.x+b.x)/2,y:(a.y+b.y)/2,d:Math.max(1,Math.hypot(a.x-b.x,a.y-b.y))};
}
let remainder=0, queued=0, scrollTarget;
function resetScroll(){
  remainder=queued=0;
  scrollTarget=null;
}
async function drainScroll(){
  if(pending || !queued || !scrollTarget) return;
  const steps=clamp(queued,-4,4);
  queued-=steps;
  if(await send('scroll',{...scrollTarget,steps})) drainScroll();
  else resetScroll();
}
function move(delta,p){
  if(!delta || !panes || screenCanvas.hidden) return;
  if(delta*(queued || remainder)<0) resetScroll();
  const before=topY;
  const next=clamp(before-delta,Math.min(0,H-contentH*zoom),0);
  if(contentH*zoom>H && next!==before){
    topY=next;
    render();
  }
  // Only the part of the swipe beyond the reflowed page goes to Claude.
  remainder+=delta-(before-topY);
  const steps=Math.trunc(remainder/42);
  if(!steps) return;
  remainder-=steps*42;
  // Stay inside the conversation gutter, away from embedded scrollable cards.
  scrollTarget=mode==='chat'?{x:panes.l+18,y:Math.floor(height*.45)}:map(p);
  if(!scrollTarget) return resetScroll();
  queued=clamp(queued+steps,-8,8);
  drainScroll();
}
screenCanvas.onpointerdown=e=>{
  e.preventDefault();
  if(points.size>=2) return;
  screenCanvas.setPointerCapture(e.pointerId);
  start=point(e);
  start.target=map(start);
  points.set(e.pointerId,start);
  multi=points.size>1;
  if(multi) resetScroll();
  scrolling=false;
  lastY=start.y;
};
screenCanvas.onpointermove=e=>{
  if(!points.has(e.pointerId)) return;
  const old=points.size===2 && pair(), p=point(e);
  points.set(e.pointerId,p);
  if(old){
    const now=pair(), next=clamp(zoom*now.d/old.d,1,4);
    left=now.x-(old.x-left)*next/zoom;
    topY=now.y-(old.y-topY)*next/zoom;
    zoom=next;
    render();
  }else if(!multi){
    if(Math.hypot(p.x-start.x,p.y-start.y)>7) scrolling=true;
    if(!scrolling) return;
    move(lastY-p.y,start);
    lastY=p.y;
  }
};
screenCanvas.onpointerup=async e=>{
  if(!points.delete(e.pointerId) || scrolling || multi || !start.target) return;
  const pos=map(start);
  if(!pos || Math.abs(pos.x-start.target.x)+Math.abs(pos.y-start.target.y)>3) return;
  const fromHistory=mode==='history';
  if(!pending && editor && pos.x>editor.left && pos.x<editor.right &&
     pos.y>editor.top && pos.y<editor.bottom) {
    draft.focus({preventScroll:true});
  } else draft.blur();
  if(await send('tap',pos) && fromHistory && mode==='history') changeMode(reading);
};
screenCanvas.onpointercancel=e=>points.delete(e.pointerId);
screenCanvas.onwheel=e=>{
  e.preventDefault();
  move(e.deltaY*(e.deltaMode===1?18:e.deltaMode===2?H:1),point(e));
};
resize();
poll();
