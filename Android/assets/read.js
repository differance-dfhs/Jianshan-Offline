'use strict';
const papers=[['明亮','#ffffff','#262829'],['书纸','#f6f0e3','#352f28'],['雾灰','#e6eaec','#253137'],['浅青','#e0ede6','#24392d'],['夜间','#191b1f','#bfc2c7']];
const fonts=[['系统字体','sans-serif']];
const pages=$('pages'),paper=$('paper'),running=$('running'),folio=$('folio');
let list=[],index=0,page=0,count=1,stride=0,nodes=[],bookText='',loading=false,ready=false,turnID=0,flowID=0,idleAt=0,lastTick=0;
let controlState='';
function meter(){
 const keys=!!(current&&active&&ready&&menu.hidden&&!dialog&&pref.volume),hide=!!(current&&pref.hideStatus);
 const expand=!!(hide&&pref.extendCutout);
 const state=String(keys)+hide+expand;
 if(state!==controlState){controlState=state;ReaderHost.controls?.(keys,hide,expand)}
 let now=Date.now();
 if(lastTick&&current){
 let start=lastTick,end=Math.min(now,idleAt+180000);
 while(start<end){
 let d=new Date(start),id=dateID(d);d.setHours(24,0,0,0);
 let until=Math.min(end,+d),day=db.days[id]??={};
 let rec=day[current.id]??={title:current.title,author:current.author,art:current.art,photo:current.photo||current.autoPhoto,ms:0};
 rec.ms+=until-start;start=until
 }
 deferSave()
 }
 lastTick=ready&&current&&active&&menu.hidden&&!dialog&&now-idleAt<180000?now:0
}
function life(flag){if(!flag){finishTurn();reportScroll(stream,true);flushRead()}active=flag;if(flag){idleAt=Date.now();controlState=''}meter()}
document.addEventListener('visibilitychange',()=>life(!document.hidden));
setInterval(()=>{if(current&&ready){meter();footer()}},10000);
function navbar(){
 return `<div class="flex navbar">${ico('exit','back','退出阅读','glass')}${btn('bookDetails','<span class="cut">'+esc(current.title)+'</span>'+ic('next'),'pill glass bookTitle','书籍详情')}${ico('bookmark','mark',pageMark()?'移除书签':'添加书签','glass '+(pageMark()?'flag':''))}</div>`
}
let lastBattery=0,cachedCharge=-1;
function footer(){
 if(!current||!ready)return;
 const now=new Date();
 if(+now-lastBattery>15000){cachedCharge=ReaderHost.battery();lastBattery=+now}
 const charge=cachedCharge;
 running.innerHTML=pref.pinned?navbar():stream||page>0?'':'<span class="chapterHead cut">《'+esc(current.title)+'》 · '+esc(list[index].title)+'</span>';
 const mark=pageMark();
 folio.innerHTML=`<span>${String(now.getHours()).padStart(2,'0')}:${String(now.getMinutes()).padStart(2,'0')}　${charge>=0&&charge<=100?charge+'%':''}</span><span>${mark?'◆　':''}${current.fixed?index+1:page+1} / ${current.fixed?list.length:count} 页</span>`
}
let appliedTheme='';
function appearance(){
 let [,bg,color]=papers[pref.theme],dark=pref.theme===4;
 document.body.classList.toggle('night',dark);
 reader.classList.toggle("pinned",!!pref.pinned);reader.style.backgroundColor=bg;reader.style.color=color;reader.style.setProperty('--edge',pref.edge+'px');
 const alpha=1-pref.opacity/100*(dark?.6:1),mix=bg+Math.round(alpha*255).toString(16).padStart(2,'0');
 reader.style.backgroundImage=pref.wall&&pref.picture?'linear-gradient('+mix+','+mix+'),url(data/'+pref.picture+')':'none';
 if(appliedTheme!==bg){ReaderHost.theme(bg,dark);appliedTheme=bg}
 meter()
}
function showMenu(flag){
 if(flag)reportScroll(stream,true);
 finishTurn();
 menu.hidden=!flag;running.hidden=folio.hidden=flag;meter();if(!flag){menu.innerHTML='';return}
 menu.innerHTML=`${navbar()}
 <div class="controls"><div class="glass"><div class="sub cut">${esc(list[index]?.title||'正在载入')}</div><div class="flex">${btn('jump:'+(index-1),current.fixed?'上一页':'上一章')}<input id="seek" aria-label="章节页码" type="range" min="0" max="${current.fixed?list.length-1:Math.max(count-1,1)}" value="${current.fixed?index:page}" ${count===1&&!current.fixed?'disabled':''}>${btn('jump:'+(index+1),current.fixed?'下一页':'下一章')}</div></div>
 <div class="glass tools">${btn('toc',ic('list')+'目录')}${btn('settings',ic('font')+'设置')}${btn('night',ic(pref.theme===4?'sun':'moon')+(pref.theme===4?'日间':'夜间'))}</div></div>`;
 if(current.fixed)$('seek').onchange=e=>loadChapter(+e.target.value);
 $('seek').oninput=e=>{if(ready&&!current.fixed)showPage(+e.target.value,false)}
}
function exitBook(){
 finishTurn();
 if(!current)return;reportScroll(stream,true);meter();flushRead();stopStream();neighbors.clear();ready=false;loading=false;turnID++;flowID++;
 current=null;appliedTheme='';nodes=[];bookText='';
 document.body.classList.remove('reading');
 closeSheet();showMenu(false);reader.hidden=true;pages.innerHTML='';paper.style.transform='';document.body.classList.remove('night');
 document.body.style.overflow='';appTheme();hero=0;folded=true;navigate(0)
}
actions.exit=exitBook;
actions.read=id=>{if(Date.now()<suppress)return;let b=bookBy(id);if(b)openBook(b);else toast('该书已移出书架')};
async function openBook(b){
 closeSheet();current=b;ready=false;list=[];loading=true;idleAt=Date.now();showMenu(false);
 {db.books=[b,...db.books.filter(x=>x.id!==b.id)];persist()}
 document.body.classList.remove('onShelf');
 document.body.classList.add('reading');
 reader.hidden=false;document.body.style.overflow='hidden';appearance();
 let v=++turnID;message('正在打开书籍…',true);
 try{
 const key=linkFile(b,'toc.json');
 const a=latestTOC?.key===key?latestTOC.items:JSON.parse(await file('data/'+key));
 if(v!==turnID)return;
 list=a;latestTOC={key,items:a};
 if(!a.length)throw Error('未能读取目录');await loadChapter(clamp(b.chapter||0,0,a.length-1),b.offset||0)
 }catch(e){if(v===turnID){loading=false;message(e.message)}}
}
function message(t,wait=false){
 pages.style.transform='none';pages.style.transition='none';pages.style.columnWidth='auto';pages.style.font='15px system-ui';pages.style.letterSpacing='normal';
 running.innerHTML='';folio.innerHTML='';pages.innerHTML=`<div class="empty" style="margin-top:24vh">${esc(t)}<div class="wrap" style="justify-content:center;margin-top:20px">${btn('exit','返回书架','secondary')}${wait?'':btn('retryBook','重试','primary')+(list.length?btn('toc','目录','secondary'):'')}</div></div>`
}
actions.retryBook=()=>openBook(current);
// The scroll container owns the gesture, including momentum. Keep only a small
// window of chapters mounted, with stable screen coordinates when prepending.
let stream=null,latestTOC=null,savePending=0;
const neighbors=new Map(),offsets=new Map();
function deferSave(){
 if(!savePending)savePending=setTimeout(flushRead,650)
}
function flushRead(){clearTimeout(savePending);savePending=0;persist()}
function sectionAt(n){
 if(!neighbors.has(n)){
  const b=current,item=list[n];
  const value=b.fixed?(async()=>{
   const img=new Image();img.className='fixedPage';img.alt=item.title;
   img.src='page/'+b.id+'/'+n;await img.decode();return img
  })():item.start==null?Promise.resolve(item.text):host('section',{key:b.id,start:item.start,length:item.length});
  neighbors.set(n,value);
  value.catch(()=>{if(neighbors.get(n)===value)neighbors.delete(n)})
 }
 return neighbors.get(n)
}
function prime(n){
 for(const k of neighbors.keys())if(Math.abs(k-n)>1)neighbors.delete(k);
 for(const k of [n+1,n-1])if(list[k])sectionAt(k)
}
function makeSection(n,txt){
 const el=document.createElement('section');el.dataset.chapter=n;
 if(current.fixed){el.className='pictureSection';el.append(txt);return {n,el,nodes:[],text:list[n].title}}
 const data=txt.split(/\r\n|\n|\r/).map(t=>t.trim()).filter(Boolean);
 if(!data.length)throw Error('正文为空');
 el.innerHTML='<h2>'+esc(list[n].title)+'</h2>'+data.map(t=>'<p>'+esc(t)+'</p>').join('');
 let start=0;
 const rows=Array.from(el.querySelectorAll('p'),p=>{let r={node:p.firstChild,start,len:p.textContent.length};start+=r.len;return r});
 return {n,el,nodes:rows,text:data.join('')}
}
function stopStream(){
 if(stream){clearTimeout(stream.timer);cancelAnimationFrame(stream.frame)}
 stream=null;paper.onscroll=null;reader.classList.remove('continuous');paper.scrollTop=0
}
function activate(s){
 index=s.n;nodes=s.nodes;bookText=s.text;
 count=current.fixed?1:Math.max(1,Math.ceil(s.el.offsetHeight/paper.clientHeight))
}
function startStream(s,offset){
 const state=stream={items:[s],pending:new Set(),failed:new Set()};
 for(const k of neighbors.keys())if(Math.abs(k-s.n)>1)neighbors.delete(k);
 pages.style.setProperty('--screen-height',paper.clientHeight+'px');
 reader.classList.add('continuous');
 pages.style.columnWidth='auto';pages.style.transform='none';pages.style.transition='none';
 pages.replaceChildren(s.el);activate(s);
 paper.scrollTop=offset<0?paper.scrollHeight:offset?charY(offset):0;
 ready=true;loading=false;
 reportScroll(state,false);
 paper.onscroll=()=>{
  if(state!==stream)return;
  if(!state.frame)state.frame=requestAnimationFrame(()=>{state.frame=0;reportScroll(state,false)});
  clearTimeout(state.timer);state.timer=setTimeout(()=>reportScroll(state,true),140)
 };
 extend(state,1);extend(state,-1)
}
function charY(off){
 if(!nodes.length||!off)return 0;
 const r=textRange(off);
 return Math.max(0,r.getBoundingClientRect().top-stream.items.find(s=>s.n===index).el.getBoundingClientRect().top-3)
}
function readScrollAnchor(y){
 if(current.fixed||!nodes.length||y<=1)return 0;
 let lo=0,hi=bookText.length;
 const edge=paper.getBoundingClientRect().top+1;
 while(lo<hi){const m=(lo+hi)>>1;if(textRange(m).getBoundingClientRect().bottom<=edge)lo=m+1;else hi=m}
 return Math.min(lo,bookText.length-1)
}
function reportScroll(state,precise){
 if(!state||stream!==state||!current||!ready||!paper.clientHeight)return;
 const top=paper.scrollTop,h=paper.clientHeight;
 const s=state.items.reduce((v,i)=>i.el.offsetTop<=top+2?i:v,state.items[0]);
 const y=Math.max(0,top-s.el.offsetTop),changed=s.n!==index;
 if(changed)activate(s);
 const p=clamp(Math.floor(y/h),0,count-1);
 idleAt=Date.now();
 if(precise||changed||page!==p||current.chapter!==index||!state.started){
  state.started=true;page=p;
  const offset=readScrollAnchor(y);
  Object.assign(current,{chapter:index,offset,lastChapter:list[index].title,progress:(index+Math.min(1,(y+h)/s.el.offsetHeight))/list.length});
  deferSave();footer()
 }
 if(top+h*2>paper.scrollHeight)extend(state,1);
 if(top<h)extend(state,-1);
 if(precise||state.items.length>6)trimStream(state)
}
function trimStream(state){
 let delta=0;
 while(state.items.length>3){
  const a=state.items[0],b=state.items[state.items.length-1];
  let old;
  if(a.n<index-1){delta+=a.el.offsetHeight;old=state.items.shift()}
  else if(b.n>index+1&&b.el.offsetTop>paper.scrollTop+paper.clientHeight){old=state.items.pop()}
  else break;
  old.el.remove();neighbors.delete(old.n)
 }
 if(delta)paper.scrollTop-=delta
}
async function extend(state,dir){
 const n=(dir>0?state.items[state.items.length-1]:state.items[0]).n+dir;
 if(!list[n]||state.pending.has(n)||state.failed.has(n))return;
 state.pending.add(n);
 try{
  const txt=await sectionAt(n);
  if(stream!==state)return;
  const s=makeSection(n,txt);
  if(dir>0){state.items.push(s);pages.append(s.el);activate(state.items.find(i=>i.n===index))}
  else{state.items.unshift(s);pages.prepend(s.el);paper.scrollTop+=s.el.offsetHeight}
  if(dir>0&&paper.scrollTop+paper.clientHeight*2>paper.scrollHeight)extend(state,1);
  if(dir<0&&paper.scrollTop<paper.clientHeight)extend(state,-1);
 }catch(e){
  if(stream!==state)return;
  state.failed.add(n);
  const retry=document.createElement('div');retry.className='streamRetry';
  retry.innerHTML=btn('jump:'+n,'载入失败，点按重试','secondary');
  if(dir>0)pages.append(retry);else{pages.prepend(retry);paper.scrollTop+=retry.offsetHeight}
 }finally{state.pending.delete(n)}
}
function scrollByScreen(d){
 const amount=paper.clientHeight-Math.max(20,pref.size+pref.spacing);
 paper.scrollBy({top:amount*d,behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'auto':'smooth'})
}
async function loadChapter(n,offset=0,keepPanel=false){
 if(!current||!list[n])return toast(n<0?'已是第一章':'已到最后一章');
 meter();ready=false;loading=true;
 if(!keepPanel){showMenu(false);closeSheet()}
 const v=++turnID;flowID++;stopStream();offsets.clear();
 try{
 const txt=await sectionAt(n);
 if(v!==turnID)return;
 const section=makeSection(n,txt);
 index=n;nodes=section.nodes;bookText=section.text;
 pages.style.transition='none';pages.style.transform='none';
 if(current.fixed){
  count=1;page=0;stride=0;pages.style.columnWidth='auto';
  if(pref.turnStyle==='vertical')startStream(section,offset);
  else{pages.replaceChildren(txt);ready=true;loading=false;showPage(0,false,0)}
 }else{
  pages.replaceChildren(...section.el.childNodes);
  await flow(offset);if(v!==turnID)return
 }
 if(!stream)prime(index);
 if(!db.hinted){db.hinted=true;persist();toast(pref.turnStyle==='vertical'?'上下滚动，轻点中央打开菜单':'左右滑动翻页，轻点中央打开菜单')}
 }catch(e){if(v===turnID){loading=false;message(e.message)}}
}
async function flow(offset){
 if(!current)return;
 if(current.fixed){
  if(stream)pages.style.setProperty('--screen-height',paper.clientHeight+'px');
  if(!!stream!==(pref.turnStyle==='vertical'))await loadChapter(index,0,true);
  return
 }
 if(!nodes.length)return;
 finishTurn();
 const stamp=++flowID,font=(fonts[pref.font]||fonts[0])[1];
 if(pref.font)try{await document.fonts.load(pref.size+'px '+font,'见山')}catch{}
 if(stamp!==flowID||!current)return;
 const section=stream?.items.find(s=>s.n===index);
 stopStream();offsets.clear();
 if(section)pages.replaceChildren(...section.el.childNodes);
 let w=paper.clientWidth;stride=w+48;
 pages.style.setProperty('--opening',Math.max(42,Math.round(paper.clientHeight*.18))+'px');
 pages.style.setProperty('--paragraph-gap',pref.paragraphGap+'px');
 pages.style.setProperty('--rule-gap',Math.min(58,Math.round(paper.clientHeight*.075))+'px');
 // Preserve the requested leading independently of viewport and system bar changes.
 pages.style.setProperty('--body-ink',clamp(pref.weight||0,0,5)*.0056+'em');
 const size=Number(pref.size)||19,spacing=Number(pref.spacing??9);
 const height=size+Math.max(6,Math.round(size*.30))+spacing;
 Object.assign(pages.style,{fontSize:size+'px',lineHeight:height+'px',fontFamily:font+', serif',letterSpacing:pref.track+'px',columnWidth:w+'px',transform:'none',transition:'none'});
 if(pref.turnStyle==='vertical'){
  const el=document.createElement('section');el.dataset.chapter=index;
  el.append(...pages.childNodes);startStream({el,n:index,nodes,text:bookText},offset);
  return
 }
 count=Math.max(1,Math.round((pages.scrollWidth+48)/stride));loading=false;ready=true;
 // Preserve the same character across successive inset, font and size changes.
 const anchor=offset<0?null:clamp(offset||0,0,Math.max(0,bookText.length-1));
 showPage(anchor===null?count-1:anchor===0?0:pageAt(anchor),false,anchor);
 if(!menu.hidden&&!dialog)showMenu(true)
}
function textRange(off){
 let lo=0,hi=nodes.length;while(lo+1<hi){let m=(lo+hi)>>1;if(nodes[m].start<=off)lo=m;else hi=m}
 let n=nodes[lo],k=clamp(off-n.start,0,n.len-1),range=document.createRange();range.setStart(n.node,k);range.setEnd(n.node,k+1);
 return range
}
function pageAt(off){
 if(current?.fixed||!nodes.length||!stride)return 0;
 if(stream)return clamp(Math.floor(charY(off)/paper.clientHeight),0,count-1);
 const range=textRange(off);
 return clamp(Math.floor((range.getBoundingClientRect().left-pages.getBoundingClientRect().left+1)/stride),0,count-1)
}
function firstOffset(p){
 if(!p)return 0;if(offsets.has(p))return offsets.get(p);let lo=0,hi=bookText.length;
 while(lo<hi){let m=(lo+hi)>>1;if(pageAt(m)<p)lo=m+1;else hi=m}
 offsets.set(p,lo);return lo
}
// A movable crease separates the exposed page from the flipped sheet. Mirror
// the moving part across that line and shade both sides of its curved edge.
let activeTurn=null;
function finishTurn(){
 const a=activeTurn;if(!a)return;
 activeTurn=null;cancelAnimationFrame(a.raf);a.layer.remove()
}
function curlCopy(p){
 const copy=pages.cloneNode(true);
 copy.removeAttribute('id');copy.style.transition='none';
 copy.style.transform='translate3d('+(-p*stride)+'px,0,0)';
 return copy
}
function startFold(d,from,interactive,y){
 finishTurn();
 const box=paper.getBoundingClientRect(),w=box.width,h=box.height;
 const layer=document.createElement('div');layer.className='paperLeaf';layer.setAttribute('aria-hidden','true');
 layer.innerHTML='<div class="foldFace"></div><div class="foldBack"><div class="foldPrint"></div></div><div class="foldLight"></div>';
 const [face,back,light]=layer.children,ink=back.firstChild;
 face.style.backgroundColor=back.style.backgroundColor=papers[pref.theme][1];
 const state=activeTurn={layer,face,back,ink,light,w,h,d,from,interactive,y:clamp(y-box.top,0,h),p:0,dy:0};
 const other=from+d;
 if(interactive&&(other<0||other>=count)){
  if(!list[index+d]){finishTurn();return null}
  state.cross=true;
  sectionAt(index+d).then(txt=>{
   if(activeTurn!==state)return;
   const target=pages.cloneNode(false);target.removeAttribute('id');
   const section=makeSection(index+d,current.fixed?txt.cloneNode():txt);
   target.append(...section.el.childNodes);target.style.transition='none';target.style.transform='none';
   face.append(target);
   if(d<0&&stride>0)target.style.transform='translateX('+(-Math.max(0,Math.round((target.scrollWidth+48)/stride)-1)*stride)+'px)'
  }).catch(()=>{})
 }else face.append(curlCopy(interactive?other:from));
 ink.append(curlCopy(from));
 paper.append(layer);paintFold(state,0,0);return state
}
function paintFold(a,p,dy){
 a.p=p;a.dy=dy;
 const {w,h,d,y}=a,tilt=clamp((dy+(h*.5-y)*.24)/(w*.8),-.62,.62)*Math.min(1,6*p,5*(1-p));
 const nx=d/Math.hypot(1,tilt),ny=-tilt*Math.abs(nx);
 const c=nx*w*(d>0?1-p:p)+ny*y;
 const corners=[[0,0],[w,0],[w,h],[0,h]],outside=[],inside=[];
 for(let i=0;i<4;i++){
  const [x,y1]=corners[i],[x2,y2]=corners[(i+1)%4];
  const f=nx*x+ny*y1-c,g=nx*x2+ny*y2-c;
  (f>0?outside:inside).push([x,y1]);
  if((f>0)!==(g>0)){
   const t=f/(f-g),point=[x+t*(x2-x),y1+t*(y2-y1)];
   inside.push(point);outside.push(point)
  }
 }
 const clip=points=>points.length<3?'inset(100%)':'polygon('+points.map(([x,y])=>x+'px '+y+'px').join(',')+')';
 a.face.style.clipPath=clip(a.interactive?outside:inside);
 a.back.style.clipPath=clip(outside.map(([x,y])=>{
  const f=2*(x*nx+y*ny-c);return [x-nx*f,y-ny*f]
 }));
 a.ink.style.transform='matrix('+[1-2*nx*nx,-2*nx*ny,-2*nx*ny,1-2*ny*ny,2*c*nx,2*c*ny].join(',')+')';
 const center=c-Math.min(0,nx*w)-Math.min(0,ny*h),angle=Math.atan2(nx,-ny);
 a.light.style.opacity=Math.min(1,p*14,(1-p)*9);
 a.light.style.background='linear-gradient('+angle+'rad,transparent '+(center-52)+'px,#0001 '+(center-31)+'px,#fff6 '+(center-13)+'px,#080f224a '+center+'px,#080f221f '+(center+10)+'px,transparent '+(center+38)+'px)'
}
function settleFold(a,commit){
 if(!a||activeTurn!==a)return;
 const t=performance.now(),start=a.p,dy=a.dy,duration=commit?Math.round(490-230*start):245;
 const tick=now=>{
  if(activeTurn!==a)return;
  const u=clamp((now-t)/duration,0,1);
  const ease=a.interactive?1-(1-u)**2:u*u*(3-2*u);
  paintFold(a,start+((commit?1:0)-start)*ease,dy*(1-u));
  if(u<1){a.raf=requestAnimationFrame(tick);return}
  finishTurn();
  if(a.interactive&&commit){
   if(a.cross)loadChapter(index+a.d,a.d>0?0:-1);
   else showPage(a.from+a.d,false)
  }
 };
 a.raf=requestAnimationFrame(tick)
}
function animateSheet(from,to){
 if(dialog||!menu.hidden)return;
 settleFold(startFold(to>from?1:-1,from,false,paper.getBoundingClientRect().bottom-30),true)
}
function volumeTurn(d){if(current&&active&&ready&&menu.hidden&&!dialog&&pref.volume)turn(d)}
function showPage(p,animate=true,anchor=undefined){
 if(!ready||!current)return;
 if(stream){
  const s=stream.items.find(i=>i.n===index);
  paper.scrollTop=s.el.offsetTop+clamp(p,0,count-1)*paper.clientHeight;
  reportScroll(stream,true);return
 }
 if(current.fixed)anchor=0;
 const from=page;page=clamp(p,0,count-1);
 animate=animate&&pref.turnStyle!=='instant'&&!matchMedia('(prefers-reduced-motion: reduce)').matches;
 finishTurn();
 const leaf=animate&&from!==page&&pref.turnStyle==='curl';
 if(leaf)animate=false;
 if(anchor===undefined&&from===page&&current.chapter===index)anchor=current.offset;
 if(anchor==null)anchor=firstOffset(page);
 pages.style.transition=animate?'transform 185ms cubic-bezier(.2,.76,.26,1)':'none';
 pages.style.transform='translate3d('+(-page*stride)+'px,0,0)';
 if(leaf)animateSheet(from,page);
 Object.assign(current,{chapter:index,offset:anchor,lastChapter:list[index].title,progress:(index+(page+1)/count)/list.length});
 deferSave();idleAt=Date.now();if(!lastTick)meter();footer()
}
function turn(d){
 if(!ready||!current)return;
 if(stream){scrollByScreen(d);return}
 if(pref.turnStyle==='curl'&&!matchMedia('(prefers-reduced-motion: reduce)').matches&&list[index+d]&&(page+d<0||page+d>=count)){
  settleFold(startFold(d,page,true,paper.getBoundingClientRect().bottom-30),true);return
 }
 if(page+d>=0&&page+d<count)showPage(page+d);
 else if(list[index+d])loadChapter(index+d,d<0?-1:0);
 else{showPage(page);toast(d>0?'已读至目录末尾':'已是第一页')}
}
actions.jump=(n,off)=>loadChapter(+n,+off||0);
let touch=null,skipTap=0;
reader.addEventListener('touchstart',e=>{
 if(touch?.fold)finishTurn();touch=null;if(stream&&menu.hidden)return;
 if(!ready||e.target.closest('button,input')||e.touches.length!==1)return;
 let t=e.touches[0];touch={x:t.clientX,y:t.clientY,at:performance.now()}
},{passive:true});
reader.addEventListener('touchmove',e=>{
 if(!touch||!menu.hidden||!ready||stream)return;
 let dx=e.touches[0].clientX-touch.x,dy=e.touches[0].clientY-touch.y;
 if(pref.turnStyle==='curl'&&!matchMedia('(prefers-reduced-motion: reduce)').matches){
  if(!touch.fold&&Math.abs(dx)>9&&Math.abs(dx)>Math.abs(dy)*.65)
   touch.fold=startFold(dx<0?1:-1,page,true,touch.y);
  const a=touch.fold;
  if(a&&a===activeTurn)paintFold(a,clamp(-a.d*dx/(a.w*1.5),0,.94),dy);
  return
 }
 if((!pref.turnStyle||pref.turnStyle==='smooth')&&!matchMedia('(prefers-reduced-motion: reduce)').matches&&Math.abs(dx)>Math.abs(dy)){pages.style.transition='none';pages.style.transform='translate3d('+(-page*stride+dx)+'px,0,0)'}
},{passive:true});
reader.addEventListener('touchend',e=>{
 if(!touch)return;let a=touch;touch=null;
 let t=e.changedTouches[0],dx=t.clientX-a.x,dy=t.clientY-a.y;
 if(a.fold){
  if(e.cancelable)e.preventDefault();skipTap=Date.now()+300;
  const distance=-dx*a.fold.d,speed=distance/Math.max(1,performance.now()-a.at);
  settleFold(a.fold,distance>a.fold.w*.31||(distance>42&&speed>.52));return
 }
 if(Math.max(Math.abs(dx),Math.abs(dy))<12){if(menu.hidden)showPage(page,false);return}
 if(e.cancelable)e.preventDefault();skipTap=Date.now()+300;
 if(!menu.hidden){if(dy< -45)settings();else if(dy>45)showMenu(false);return}
 if(Math.abs(dx)>Math.abs(dy)&&Math.abs(dx)>44)turn(dx<0?1:-1);
 else{showPage(page);if(dy< -52)showMenu(true);else if(a.y<innerHeight*.32&&dy>88)exitBook()}
},{passive:false});
reader.addEventListener('touchcancel',()=>{touch=null;if(ready&&!stream)showPage(page)});
reader.addEventListener('click',e=>{
 if(!ready||Date.now()<skipTap||e.target.closest('button,input,.controls'))return;
 if(!menu.hidden){if(e.target===menu)showMenu(false);return}
 const f=e.clientX/innerWidth;if(f>.28&&f<.72)showMenu(true);else turn(pref.bothNext||f>.5?1:-1)
});
let resize;
// Insets arrive in device pixels. Only the paper background extends under the camera.
function readerInsets(left,top,right,bottom){
 const scale=window.devicePixelRatio||1;
 const values=[top,right,bottom,left].map(n=>Math.ceil(n/scale)+'px').join(' ');
 if(document.documentElement.style.getPropertyValue('--safeReader')===values)return;
 document.documentElement.style.setProperty('--safeReader',values);
 document.documentElement.style.setProperty('--gestureBottom',Math.ceil(bottom/scale)+'px');
 document.documentElement.style.setProperty('--statusTop',Math.ceil(top/scale)+'px');
 document.documentElement.style.setProperty('--edgeSafe',Math.ceil(Math.max(left,right)/scale)+'px');
 scheduleReflow()
}
function scheduleReflow(){
 clearTimeout(resize);
 resize=setTimeout(()=>{if(current&&ready)flow(current.offset)},110)
}
window.addEventListener('resize',scheduleReflow);

function marks(){return (db.marks[current.id]??=[])}
function markChapter(m){return list[m.chapter]?.title===m.title?m.chapter:list.findIndex(c=>c.title===m.title)}
function pageMark(){return current&&ready?marks().find(m=>markChapter(m)===index&&pageAt(m.offset)===page):null}
actions.bookmark=()=>{
 if(!ready)return;
 let m=pageMark();if(m){marks().splice(marks().indexOf(m),1);toast('已移除书签')}
 else{marks().unshift({chapter:index,title:list[index].title,offset:current.offset,page:page+1,quote:bookText.slice(current.offset,current.offset+85)});toast('已添加书签')}
 persist();footer();if(!menu.hidden||!pref.pinned)showMenu(true)
};
function toc(mode='0'){
 let saved=mode==='1',flagged=new Set(marks().map(markChapter)),bar=`<div class="seg">${btn('toc:0','目录  '+list.length,saved?'':'on')}${btn('toc:1','书签  '+marks().length,saved?'on':'')}</div>`;
 const header=`<div class="flex">${cover(current,40)}<div class="grow"><h3 class="cut">${esc(current.title)}</h3><small>${esc(current.author)}</small></div></div>`;
 let html=saved?marks().map((m,i)=>{
 let n=markChapter(m);return `<div class="line">${btn('jump:'+n+':'+m.offset,`<h3 class="cut">${esc(m.title)}</h3><div class="sub clamp" style="font-family:serif;margin:8px 0">${esc(m.quote)}</div><small>${n<0?'当前版本未找到此章':'标记时 · 第 '+m.page+' 页'}</small>`,'grow')}${ico('delmark:'+i,'mark','移除书签','flag')}</div>`
 }).join('')||empty('轻点阅读菜单右上角的书签，留住这一页'):
 list.map((c,i)=>btn('jump:'+i,`<span class="idx">${String(i+1).padStart(2,'0')}</span><span class="grow">${esc(c.title)}</span>${flagged.has(i)?'<span class="flag">'+ic('mark')+'</span>':''}`,'line toc '+(index===i?'selected':''))).join('');
 if(!saved&&list.length>1)bar+=`<div class="scrub glass"><div class="flex space"><b id="scrubTitle" class="cut"></b><small id="scrubN"></small></div><input type="range" id="scrubber" min="0" max="${list.length-1}" value="${index}" step="1" aria-label="快速定位章节"></div>`;
 popup('toc',header,html,bar);
 sheet.classList.add('tocSheet');
 const grip=document.createElement('div');grip.className='tocGrip';grip.setAttribute('aria-hidden','true');
 sheet.querySelector('.sticky').prepend(grip);
 let startY=null;
 grip.onpointerdown=e=>{startY=e.clientY;grip.setPointerCapture(e.pointerId)};
 grip.onpointermove=e=>{if(startY!=null)sheet.style.transform='translateY('+Math.max(0,e.clientY-startY)+'px)'};
 grip.onlostpointercapture=grip.onpointercancel=()=>{startY=null;sheet.style.transform=''};
 grip.onpointerup=e=>{
  const dismiss=startY!=null&&e.clientY-startY>56;
  startY=null;sheet.style.transform='';
  if(dismiss)closeSheet()
 };
 if($('scrubber')){
  const slide=$('scrubber');
  const reveal=()=>{
   let k=Number(slide.value),item=sheet.querySelector('[data-a="jump:'+k+'"]');
   $('scrubTitle').textContent=list[k].title;$('scrubN').textContent=(k+1)+' / '+list.length;
   sheet.querySelector('.scrubFocus')?.classList.remove('scrubFocus');
   if(item){item.classList.add('scrubFocus');sheet.scrollTop=Math.max(0,item.offsetTop-(sheet.clientHeight+sheet.querySelector('.sticky').offsetHeight)/2)}
  };
  slide.oninput=reveal;reveal()
 }

}
actions.toc=toc;
actions.delmark=i=>{marks().splice(+i,1);persist();footer();showMenu(true);toc('1')};
let optionTab=0;
const turnOptions=[['instant','无动画'],['smooth','平滑'],['curl','仿真'],['vertical','上下滚动']];
function optionRow(key,title){
 return '<label class="line">'+title+'<input type="checkbox" id="'+(key==='pinned'?'pinNav':key)+'" data-switch="'+key+'" '+(pref[key]?'checked':'')+'></label>'
}
function optionsRange([k,t,min,max,step]){
 return '<div class="adjust"><div>'+t+'<output>'+pref[k]+'</output></div>'+ico('nudge:'+k+':-1','minus','减小'+t,'glass')+
 '<input aria-label="'+t+'" data-opt="'+k+'" type="range" min="'+min+'" max="'+max+'" step="'+step+'" value="'+pref[k]+'">'+ico('nudge:'+k+':1','plus','增大'+t,'glass')+'</div>'
}
function paperStrip(){
 return '<div class="papers" role="group" aria-label="阅读背景">'+papers.map(([name,bg,ink],i)=>{
  const selected=!pref.wall&&i===pref.theme;
  return '<button type="button" data-a="theme:'+i+'" aria-label="'+esc(name)+'" aria-pressed="'+selected+'" style="background-color:'+bg+';color:'+ink+'">'+(selected?ic('check'):'')+'</button>'
 }).join('')+'</div>'
}
function settings(){
 finishTurn();
 const scrollLeft=sheet.querySelector('.papers')?.scrollLeft||0;
 const oldTop=dialog==='settings'&&sheet.dataset.panel===String(optionTab)?sheet.scrollTop:0;
 sheet.dataset.panel=String(optionTab);
 let tabs='<div class="optionTabs">'+[['排版','font'],['翻页','book'],['显示','sun']].map(([t,i],k)=>btn('panel:'+k,ic(i)+t,'pill glass '+(k===optionTab?'chosen':''))).join('')+'</div>';
 let html;
 if(optionTab===0){
  html=btn('fonts','正文字体<span class="cut" style="font-family:'+fonts[pref.font][1]+'">'+esc(fonts[pref.font][0])+'</span>'+ic('next'),'fontChoice glass')+
  [['size','字号',14,32,1],['weight','字重',0,5,1],['spacing','行距',0,22,1],['paragraphGap','段距',0,36,1],['track','字距',0,4,.5],['edge','边距',12,40,2]].map(optionsRange).join('')
 }else if(optionTab===1){
  html='<div class="optionTabs turns">'+turnOptions.map(([k,t])=>btn('effect:'+k,ic(k)+'<span>'+t+'</span>','turnChoice '+((pref.turnStyle||'smooth')===k?'chosen':''))).join('')+'</div>'+
  '<p class="sub">'+(pref.turnStyle==='vertical'?'上下连续滚动，松手后自然减速。':'左滑下一页，右滑上一页。')+'轻点中间打开菜单。</p>'+
  optionRow('bothNext','轻点左右两侧均翻到下一页')+optionRow('volume','音量键翻页')+'<p class="sub">音量减翻到下一页，音量加返回上一页。</p>'
 }else{
  html=optionRow('hideStatus','隐藏系统状态栏')+optionRow('extendCutout','扩展到刘海')+optionRow('pinned','常驻书名操作栏')+
  '<h3>阅读背景</h3>'+paperStrip()+
  '<div class="flex pickPaper">'+btn('wall',ic('image')+'相册','glass pill')+btn('wallFile','文件','glass pill')+btn('wallJSON','导入 JSON','glass pill')+(pref.picture?btn('wallToggle',pref.wall?'关闭图片':'启用图片','tint'):'')+'</div><div role="status" class="sub" id="wallError" hidden></div>'+
  (pref.picture&&pref.wall?optionsRange(['opacity','浓度',5,70,1]):'')
 }
 popup('settings','阅读设置',html,tabs);
 sheet.classList.add('readerPrefs');
 const strip=sheet.querySelector('.papers');
 if(strip){
  strip.scrollLeft=scrollLeft;
  const selected=strip.querySelector('[aria-pressed=true]');
  if(selected){
   const box=strip.getBoundingClientRect(),item=selected.getBoundingClientRect();
   strip.scrollLeft+=Math.min(0,item.left-box.left)+Math.max(0,item.right-box.right)
  }
 }
 sheet.querySelector('.sticky .flex').innerHTML='<h2>阅读设置</h2>'+btn('askReset','恢复默认','glass pill')+ico('dismiss','check','完成','glass');
 for(const item of sheet.querySelectorAll('[data-switch]'))item.onchange=()=>{
  pref[item.dataset.switch]=item.checked;persist();meter();
  if(item.id==='hideStatus')$('extendCutout').disabled=!item.checked;
  if(item.id==='hideStatus'||item.id==='extendCutout')scheduleReflow();
  if(item.id==='pinNav'){reader.classList.toggle('pinned',pref.pinned);flow(current.offset)}
 };
 if($('extendCutout'))$('extendCutout').disabled=!pref.hideStatus;
 sheet.scrollTop=oldTop;
 const anchor=current.offset;
 for(let slider of sheet.querySelectorAll('[data-opt]'))slider.oninput=()=>{
  pref[slider.dataset.opt]=+slider.value;slider.parentElement.querySelector('output').textContent=slider.value;
  queueAdjustment(anchor,slider.dataset.opt)
 }
}
// Reflow at most once per frame. Never resize the native window for typography.
let adjustmentFrame=0;
function queueAdjustment(anchor,key){
 if(key==='weight'){
  pages.style.setProperty('--body-ink',clamp(pref.weight,0,5)*.0056+'em');persist();return
 }
 if(key==='edge')reader.style.setProperty('--edge',pref.edge+'px');
 if(key==='opacity'){persist();appearance();return}
 if(adjustmentFrame)return;
 const target=current,version=turnID;
 adjustmentFrame=requestAnimationFrame(()=>{
  adjustmentFrame=0;persist();
  if(current===target&&turnID===version&&ready)flow(anchor)
 })
}
actions.askReset=()=>popup('confirm','恢复默认阅读设置？',btn('default','恢复默认','primary wide'));
actions.panel=k=>{optionTab=+k;settings()};
actions.effect=k=>{
 const change=(pref.turnStyle==='vertical')!==(k==='vertical');
 pref.turnStyle=k;persist();settings();if(change)flow(current.offset)
};
actions.nudge=(k,d)=>{
 const slider=sheet.querySelector('[data-opt="'+k+'"]');if(+d>0)slider.stepUp();else slider.stepDown();slider.oninput()
};
actions.settings=()=>{optionTab=0;settings()};
actions.fonts=()=>popup('fonts','正文字体',btn('fontImport',ic('plus')+'导入本地字体 · TTF / OTF','chip wide')+fonts.map(([n,f],i)=>btn('font:'+i,`<small>${esc(n)}</small><div style="font-family:${f}">行到水穷处，坐看云起时。</div>`,'fontoption wide '+(pref.font===i?'selected':''))).join(''));
actions.font=async i=>{pref.font=+i;persist();closeSheet();showMenu(false);await flow(current.offset)};
function choosePaper(i){
 if((pref.theme===4)!==(i===4))pref.readerNight=i===4;
 if(pref.theme!==4)pref.dayPaper=pref.theme;
 pref.theme=i;
 if(i!==4)pref.dayPaper=i;
 persist();appearance();showMenu(true)
}
actions.theme=i=>{pref.wall=false;choosePaper(+i);settings()};
actions.night=()=>choosePaper(pref.theme===4?(pref.dayPaper||0):4);
async function checkPicture(key){
 if(!/^paper[a-z0-9_-]+\.jpg$/i.test(key))throw Error('背景图片文件名无效');
 await new Promise((resolve,reject)=>{
  const img=new Image();
  img.onload=()=>resolve();
  img.onerror=()=>reject(Error('无法显示这张图片，请换一张 JPG 或 PNG'));
  img.src=localImg(key)
 })
}
async function pickWallpaper(format){
 const json=format==='json';
 const target=current,button=sheet.querySelector(json?'[data-a="wallJSON"]':format==='file'?'[data-a="wallFile"]':'[data-a="wall"]');
 if(!target||!button||dialog!=='settings'||button.disabled)return;
 const status=$('wallError');
 button.disabled=true;status.hidden=true;
 let key='';
 try{
  key=await host('pick',{kind:'paper'+uid()+'.jpg',format});
  await checkPicture(key);
  if(current!==target||!button.isConnected||dialog!=='settings')return;
  pref.picture=key;pref.wall=true;key='';
  persist();appearance();settings()
 }catch(e){
  if(e.message!=='cancel'&&current===target&&button.isConnected&&dialog==='settings'){
   status.textContent=e.message;status.hidden=false
  }
 }finally{
  button.disabled=false;
  if(key)host('erase',{key}).catch(()=>{})
 }
}
actions.wall=()=>pickWallpaper('album');
actions.wallFile=()=>pickWallpaper('file');
actions.wallJSON=()=>pickWallpaper('json');
actions.wallToggle=async()=>{if(!pref.wall)await checkPicture(pref.picture);pref.wall=!pref.wall;persist();appearance();settings()};
actions.default=()=>{Object.assign(pref,defaults);pref.dayPaper=0;delete pref.readerNight;appTheme();persist();flow(current.offset);settings()};
function addFace(item){
 if(!/^font[0-9a-f-]+\.(otf|ttf)$/.test(item.key))throw Error('无效的字体文件');
 const family='Custom'+fonts.length;
 const face=new FontFace(family,'url(data/'+item.key+')');
 document.fonts.add(face);fonts.push([item.name,family]);
 return face
}
function installFonts(){for(const item of (db.fontFiles||[]))addFace(item);if(!fonts[pref.font])pref.font=0}
actions.fontImport=async()=>{
 const item=JSON.parse(await host('pick',{kind:'font'}));
 const files=db.fontFiles??=[];
 const found=files.findIndex(i=>i.key===item.key);
 if(found>=0)return actions.font(fonts.length-files.length+found);
 item.name=(item.name||'自选字体').replace(/\.(ttf|otf)$/i,'');
 let face=addFace(item);
 try{await face.load()}catch{fonts.pop();document.fonts.delete(face);await host('erase',{key:item.key});throw Error('此字体与系统不兼容')}
 files.push(item);persist();await actions.font(fonts.length-1)
};

