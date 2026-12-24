'use strict';
const papers=[['明亮','#ffffff','#262829'],['书纸','#f6f0e3','#352f28'],['雾灰','#e6eaec','#253137'],['浅青','#e0ede6','#24392d'],['夜间','#191b1f','#bfc2c7']];
const fonts=[['系统字体','system-ui']];
const pages=$('pages'),paper=$('paper'),running=$('running'),folio=$('folio');
let list=[],index=0,page=0,count=1,stride=0,nodes=[],bookText='',loading=false,ready=false,turnID=0,flowID=0,idleAt=0,lastTick=0;
let controlState='';
function meter(){
 const keys=!!(current&&active&&ready&&menu.hidden&&!dialog&&pref.volume),hide=!!(current&&pref.hideStatus);
 const expand=!current||!!pref.extendCutout;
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
function life(flag){if(!flag){stopAuto();finishTurn();reportScroll(stream,true);flushRead()}active=flag;if(flag){idleAt=Date.now();controlState=''}meter()}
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
 reader.classList.toggle('verticalBook',!!pref.upright&&!current.fixed);
 running.innerHTML=pref.pinned?navbar():stream||page>0?'':'<span class="chapterHead cut">《'+esc(current.title)+'》 · '+esc(list[index].title)+'</span>';
 const mark=pageMark();
 folio.innerHTML=`<span>${String(now.getHours()).padStart(2,'0')}:${String(now.getMinutes()).padStart(2,'0')}　${charge>=0&&charge<=100?charge+'%':''}</span><span>${mark?'◆　':''}${current.fixed?index+1:page+1} / ${current.fixed?list.length:count} 页</span>`
}
let appliedTheme='';
function appearance(){
 let [,bg,color]=papers[pref.theme],dark=pref.theme===4;
 if(dark&&pref.oled)bg='#000000';
 reader.style.setProperty('--foot',pref.bottom+'px');
 reader.style.setProperty('--indent',pref.indent+'em');
 document.body.classList.toggle('night',dark);
 reader.classList.toggle("pinned",!!pref.pinned);reader.style.backgroundColor=bg;reader.style.color=dark?color:'rgb('+Array(3).fill(pref.gray).join(',')+')';reader.style.setProperty('--edge',pref.edge+'px');
 const alpha=1-pref.opacity/100,mix=bg+Math.round(alpha*255).toString(16).padStart(2,'0');
 reader.style.backgroundImage=pref.wall&&pref.picture?'linear-gradient('+mix+','+mix+'),url(data/'+pref.picture+')':'none';
 if(dark&&pref.oled)reader.style.backgroundImage='none';
 if(appliedTheme!==bg){ReaderHost.theme(bg,dark);appliedTheme=bg}
 meter()
}
function showMenu(flag){
 if(flag){stopAuto();reportScroll(stream,true)}
 finishTurn();
 menu.hidden=!flag;running.hidden=folio.hidden=flag;meter();if(!flag){menu.innerHTML='';return}
 menu.innerHTML=`${navbar()}
 <div class="controls"><div class="glass"><div class="sub cut">${esc(list[index]?.title||'正在载入')}</div><div class="flex">${btn('jump:'+(index-1),current.fixed?'上一页':'上一章')}<input id="seek" aria-label="章节页码" type="range" min="0" max="${current.fixed?list.length-1:Math.max(count-1,1)}" value="${current.fixed?index:page}" ${count===1&&!current.fixed?'disabled':''}>${btn('jump:'+(index+1),current.fixed?'下一页':'下一章')}</div></div>
 <div class="glass tools">${btn('toc',ic('list')+'目录')}${current.fixed&&current.pdf===false?'':btn('listen',ic('listen')+(speaking?'朗读中':'朗读'))}${btn('settings',ic('font')+'设置')}${btn('night',ic(pref.theme===4?'sun':'moon')+(pref.theme===4?'日间':'夜间'))}</div></div>`;
 if(current.fixed)$('seek').onchange=e=>loadChapter(+e.target.value);
 $('seek').oninput=e=>{if(ready&&!current.fixed)showPage(+e.target.value,false)}
}
function exitBook(){
 stopAuto();
 stopSpeech();
 finishTurn();
 if(!current)return;reportScroll(stream,true);meter();flushRead();stopStream();neighbors.clear();ready=false;loading=false;turnID++;flowID++;
 current=null;appliedTheme='';nodes=[];bookText='';
 document.body.classList.remove('reading');
 closeSheet();showMenu(false);reader.hidden=true;pages.innerHTML='';paper.style.transform='';document.body.classList.remove('night');
 document.body.style.overflow='';appTheme();hero=0;folded=true;navigate(0)
}
actions.exit=exitBook;
actions.read=id=>{if(Date.now()<suppress)return;if(selectingBooks&&tab===0&&!folded)return togglePicked(id);let b=bookBy(id);if(b)openBook(b);else toast('该书已移出书架')};
async function openBook(b){
 if(!b.temporary)try{
  const pos=JSON.parse(localStorage.getItem('position:'+linkFile(b,'pos')));
  if(pos?.length===2&&pos.every(x=>Number.isSafeInteger(x)&&x>=0))[b.chapter,b.offset]=pos
 }catch{}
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
 pages.style.visibility='';
 reader.classList.remove('verticalBook');
 pages.style.transform='none';pages.style.transition='none';pages.style.columnWidth='auto';pages.style.font='15px system-ui';pages.style.letterSpacing='normal';
 running.innerHTML='';folio.innerHTML='';pages.innerHTML=`<div class="empty" style="margin-top:24vh">${esc(t)}<div class="wrap" style="justify-content:center;margin-top:20px">${btn('exit','返回书架','secondary')}${wait?'':btn('retryBook','重试','primary')+(list.length?btn('toc','目录','secondary'):'')}</div></div>`
}
actions.retryBook=()=>openBook(current);
// The scroll container owns the gesture, including momentum. Keep only a small
// window of chapters mounted, with stable screen coordinates when prepending.
let stream=null,latestTOC=null,savePending=0;
const neighbors=new Map(),offsets=new Map();
function deferSave(){
 if(current&&!current.temporary&&ready&&Number.isInteger(current.offset)){
  try{const k='position:'+linkFile(current,'pos'),v=JSON.stringify([current.chapter,current.offset]);if(localStorage.getItem(k)!==v)localStorage.setItem(k,v)}catch{}
 }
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
 if(pref.simplify)txt=simplified(txt);
 const data=txt.split(/\r\n|\n|\r/).map(t=>t.trim()).filter(Boolean);
 if(!data.length)throw Error('正文为空');
 el.innerHTML='<h2>'+esc(pref.simplify?simplified(list[n].title):list[n].title)+'</h2>'+data.map(t=>{
  const pic=/^\uE000(\d{1,5})\uE001$/.exec(t);
  if(pic&&current.kind==='local')return '<p class="plate">\uFFFC<img loading="lazy" alt="插图" src="page/'+esc(current.id)+'/'+pic[1]+'"></p>';
  return t.startsWith('\uE002')?'<p class="centered">'+esc(t.slice(1)||' ')+'</p>':'<p>'+esc(t)+'</p>'
 }).join('');
 let start=0;
 const rows=Array.from(el.querySelectorAll('p'),p=>{let r={node:p.firstChild,start,len:p.textContent.length};start+=r.len;return r});
 return {n,el,nodes:rows,text:rows.map(r=>r.node.textContent).join('')}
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
 const target=offset<0?paper.scrollHeight:offset?charY(offset):0;
 paper.scrollTop=target;
 if(offset>0)state.resume={n:s.n,offset,target,top:paper.scrollTop};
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
 if(state.resume){
  const r=state.resume;
  if(Math.abs(top-r.top)>1)state.resume=null;
  else if(paper.scrollHeight-h>=r.target&&Math.abs(r.top-r.target)>1){paper.scrollTop=r.target;r.top=paper.scrollTop;return reportScroll(state,true)}
 }
 const y=Math.max(0,top-s.el.offsetTop),changed=s.n!==index;
 if(changed)activate(s);
 const p=clamp(Math.floor(y/h),0,count-1);
 idleAt=Date.now();
 if(precise||changed||page!==p||current.chapter!==index||!state.started){
  state.started=true;page=p;
  const offset=state.resume?.n===index?state.resume.offset:readScrollAnchor(y);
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
  if(dir>0){state.items.push(s);pages.append(s.el);activate(state.items.find(i=>i.n===index));if(state.resume)reportScroll(state,true)}
  else{state.items.unshift(s);pages.prepend(s.el);paper.scrollTop+=s.el.offsetHeight;if(state.resume){state.resume.top+=s.el.offsetHeight;state.resume.target+=s.el.offsetHeight}}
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
async function loadChapter(n,offset=0,keepPanel=false,coverDirection=0){
 if(n!==index)stopSpeech();
 if(!current||!list[n])return toast(n<0?'已是第一章':'已到最后一章');
 meter();ready=false;loading=true;
 if(!keepPanel){showMenu(false);closeSheet()}
 const v=++turnID;flowID++;stopStream();offsets.clear();
 try{
 const txt=await sectionAt(n);
 if(v!==turnID)return;
 const oldPage=coverDirection&&pref.turnStyle==='cover'&&!pref.upright&&!matchMedia('(prefers-reduced-motion: reduce)').matches?curlCopy(page):null;
 const section=makeSection(n,txt);
 index=n;nodes=section.nodes;bookText=section.text;
 pages.style.transition='none';pages.style.transform='none';
 if(current.fixed){
  pages.style.visibility='';pages.classList.remove('upright');count=1;page=0;stride=0;pages.style.columnWidth='auto';
  if(pref.turnStyle==='vertical')startStream(section,offset);
  else{pages.replaceChildren(txt);ready=true;loading=false;showPage(0,false,0)}
 }else{
  pages.style.visibility='hidden';pages.replaceChildren(...section.el.childNodes);
  await flow(offset);if(v!==turnID)return
 }
 if(oldPage&&ready&&!stream)coverSheet(0,coverDirection,oldPage);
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
 reader.classList.toggle('verticalBook',pref.upright);
 pages.classList.toggle('upright',pref.upright);
 let w=pref.upright?paper.clientHeight:paper.clientWidth;stride=w+48;
 pages.style.setProperty('--opening',Math.max(42,Math.round(paper.clientHeight*.18))+'px');
 pages.style.setProperty('--paragraph-gap',pref.paragraphGap+'px');
 pages.style.setProperty('--rule-gap',Math.min(58,Math.round(paper.clientHeight*.075))+'px');
 // Preserve the requested leading independently of viewport and system bar changes.
 pages.style.setProperty('--body-ink',clamp(pref.weight||0,0,5)*.0056+'em');
 const size=Number(pref.size)||19,spacing=Number(pref.spacing??9);
 const height=size+Math.max(6,Math.round(size*.30))+spacing;
 Object.assign(pages.style,{fontSize:size+'px',lineHeight:height+'px',fontFamily:font+', sans-serif',letterSpacing:pref.track+'px',columnWidth:w+'px',transform:'none',transition:'none'});
 pages.style.visibility='';
 if(pref.turnStyle==='vertical'){
  const el=document.createElement('section');el.dataset.chapter=index;
  el.append(...pages.childNodes);startStream({el,n:index,nodes,text:bookText},offset);
  return
 }
 count=Math.max(1,Math.round(((pref.upright?pages.scrollHeight:pages.scrollWidth)+48)/stride));loading=false;ready=true;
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
 if(pref.upright)return clamp(Math.floor((range.getBoundingClientRect().top-pages.getBoundingClientRect().top+1)/stride),0,count-1);
 return clamp(Math.floor((range.getBoundingClientRect().left-pages.getBoundingClientRect().left+1)/stride),0,count-1)
}
function firstOffset(p){
 if(!p)return 0;if(offsets.has(p))return offsets.get(p);let lo=0,hi=bookText.length;
 while(lo<hi){let m=(lo+hi)>>1;if(pageAt(m)<p)lo=m+1;else hi=m}
 offsets.set(p,lo);return lo
}
// A movable crease separates the exposed page from the flipped sheet. Mirror
// the moving part across that line and shade both sides of its curved edge.
let coverLayer=null;
function pageFrame(){
 const r=paper.getBoundingClientRect(),b=reader.getBoundingClientRect();
 return 'position:absolute;overflow:hidden;left:'+(r.left-b.left)+'px;top:'+(r.top-b.top)+'px;width:'+r.width+'px;height:'+r.height+'px'
}
function coverSheet(from,to,oldPage=null){
 const layer=coverLayer=document.createElement('div'),frame=document.createElement('div');
 layer.className='paperLeaf';layer.style.background=getComputedStyle(reader).background;
 frame.style.cssText=pageFrame();frame.append(oldPage||curlCopy(from));layer.append(frame);reader.append(layer);
 const motion=layer.animate([{transform:'translateX(0)'},{transform:'translateX('+(to>from?-100:100)+'%)'}],{duration:310,easing:'cubic-bezier(.2,.65,.25,1)'});
 motion.onfinish=motion.oncancel=()=>{layer.remove();if(coverLayer===layer)coverLayer=null}
}
let activeTurn=null;
function finishTurn(){
 coverLayer?.remove();coverLayer=null;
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
 const box=reader.getBoundingClientRect(),w=box.width,h=box.height;
 const layer=document.createElement('div');layer.className='paperLeaf';layer.setAttribute('aria-hidden','true');
 layer.innerHTML='<div class="foldFace"></div><div class="foldBack"></div><div class="foldLight"></div>';
 const [face,back,light]=layer.children;
 for(const side of [face,back])side.style.background=getComputedStyle(reader).background;
 const frame=document.createElement('div');frame.style.cssText=pageFrame();face.append(frame);
 const state=activeTurn={layer,face,back,light,w,h,d,from,interactive,y:clamp(y-box.top,0,h),p:0,dy:0};
 const other=from+d;
 if(interactive&&(other<0||other>=count)){
  if(!list[index+d]){finishTurn();return null}
  state.cross=true;
  sectionAt(index+d).then(txt=>{
   if(activeTurn!==state)return;
   const target=pages.cloneNode(false);target.removeAttribute('id');
   const section=makeSection(index+d,current.fixed?txt.cloneNode():txt);
   target.append(...section.el.childNodes);target.style.transition='none';target.style.transform='none';
   frame.append(target);
   if(d<0&&stride>0)target.style.transform='translateX('+(-Math.max(0,Math.round((target.scrollWidth+48)/stride)-1)*stride)+'px)'
  }).catch(()=>{})
 }else frame.append(curlCopy(interactive?other:from));

 reader.append(layer);paintFold(state,0,0);return state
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
 const leaf=!pref.upright&&animate&&from!==page&&pref.turnStyle==='curl';
 if(leaf)animate=false;
 if(animate&&from!==page&&pref.turnStyle==='cover'){
  animate=false;coverSheet(from,page)
 }
 if(anchor===undefined&&from===page&&current.chapter===index)anchor=current.offset;
 if(anchor==null)anchor=firstOffset(page);
 pages.style.transition=animate?'transform 270ms cubic-bezier(.22,.68,.22,1)':'none';
 pages.style.transform=pref.upright?'translate3d(0,'+(-page*stride)+'px,0)':'translate3d('+(-page*stride)+'px,0,0)';
 if(leaf)animateSheet(from,page);
 Object.assign(current,{chapter:index,offset:anchor,lastChapter:list[index].title,progress:(index+(page+1)/count)/list.length});
 deferSave();idleAt=Date.now();if(!lastTick)meter();footer()
}
function turn(d){
 if(!ready||!current)return;
 if(stream){scrollByScreen(d);return}
 if(!pref.upright&&pref.turnStyle==='curl'&&!matchMedia('(prefers-reduced-motion: reduce)').matches&&list[index+d]&&(page+d<0||page+d>=count)){
  settleFold(startFold(d,page,true,paper.getBoundingClientRect().bottom-30),true);return
 }
 if(page+d>=0&&page+d<count)showPage(page+d);
 else if(list[index+d])loadChapter(index+d,d<0?-1:0,false,d);
 else{showPage(page);toast(d>0?'已读至目录末尾':'已是第一页')}
}
actions.jump=(n,off)=>loadChapter(+n,+off||0);
let touch=null,skipTap=0;
reader.addEventListener('touchstart',e=>{
 if(autoPage){stopAuto();toast('已暂停自动翻页')}if(touch?.fold)finishTurn();touch=null;if(stream&&menu.hidden&&paper.scrollTop>0)return;
 if(!ready||e.target.closest('button,input')||e.touches.length!==1)return;
 let t=e.touches[0];touch={x:t.clientX,y:t.clientY,at:performance.now()}
},{passive:true});
reader.addEventListener('touchmove',e=>{
 if(!touch||!menu.hidden||!ready||stream)return;
 let dx=e.touches[0].clientX-touch.x,dy=e.touches[0].clientY-touch.y;
 if(!pref.upright&&pref.turnStyle==='curl'&&!matchMedia('(prefers-reduced-motion: reduce)').matches){
  if(!touch.fold&&Math.abs(dx)>15&&Math.abs(dx)>Math.abs(dy)*.65)
   touch.fold=startFold(dx<0?1:-1,page,true,touch.y);
  const a=touch.fold;
  if(a&&a===activeTurn)paintFold(a,clamp(-a.d*dx/(a.w*1.5),0,.94),dy);
  return
 }
 if(!pref.upright&&(!pref.turnStyle||pref.turnStyle==='smooth')&&!matchMedia('(prefers-reduced-motion: reduce)').matches&&Math.abs(dx)>Math.abs(dy)){pages.style.transition='none';pages.style.transform='translate3d('+(-page*stride+dx)+'px,0,0)'}
},{passive:true});
reader.addEventListener('touchend',e=>{
 if(!touch)return;let a=touch;touch=null;
 let t=e.changedTouches[0],dx=t.clientX-a.x,dy=t.clientY-a.y;
 if(menu.hidden&&!dialog&&dy>Math.abs(dx)*1.65&&dy>=12){
  if(!stream){finishTurn();showPage(page,false)}
  if(e.cancelable)e.preventDefault();skipTap=Date.now()+320;
  if(dy>=52){if(pageMark())toast('本页已有书签');else actions.bookmark(true)}
  return
 }
 if(stream)return;
 if(a.fold){
  if(e.cancelable)e.preventDefault();skipTap=Date.now()+80;
  const distance=-dx*a.fold.d;
  settleFold(a.fold,distance>=16);return
 }
 if(Math.max(Math.abs(dx),Math.abs(dy))<12){if(menu.hidden)showPage(page,false);return}
 if(e.cancelable)e.preventDefault();skipTap=Date.now()+80;
 if(!menu.hidden){if(dy< -45)settings();else if(dy>45)showMenu(false);return}
 if(Math.abs(dx)>=12)turn(dx<0?1:-1);else if(Math.abs(dy)>=18)turn(dy<0?1:-1);else showPage(page)
},{passive:false});
reader.addEventListener('touchcancel',()=>{touch=null;if(ready&&!stream)showPage(page)});
reader.addEventListener('click',e=>{
 if(!ready||Date.now()<skipTap||e.target.closest('button,input,.controls'))return;
 if(!menu.hidden){if(e.target===menu)showMenu(false);return}
 const f=e.clientX/innerWidth,g=e.clientY/innerHeight;if(f>.30&&f<.70&&g>.32&&g<.68)showMenu(true);else turn(pref.bothNext||f>=.40?1:-1)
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
actions.bookmark=(pull=false)=>{
 if(!ready)return;
 let m=pageMark();if(m){marks().splice(marks().indexOf(m),1);toast('已移除书签')}
 else{marks().unshift({chapter:index,title:list[index].title,offset:current.offset,page:page+1,quote:bookText.slice(current.offset,current.offset+85)});toast('已添加书签')}
 persist();footer();if(!pull&&(!menu.hidden||!pref.pinned))showMenu(true)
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
const turnOptions=[['instant','无动画'],['smooth','平滑'],['curl','仿真'],['cover','覆盖'],['vertical','上下滚动']];
function turnSample(k){
 const lines='<path opacity=".55" d="M0 0h13M0 5h13M0 10h7" transform="translate(5 8)"/>';
 const page='<rect width="23" height="31" rx="4" fill="currentColor" fill-opacity=".04"/>'+lines;
 const sample={
  instant:'<g transform="translate(9 4)">'+page+'</g>',
  cover:'<g opacity=".4" transform="translate(15 4)">'+page+'</g><g transform="translate(3 4)">'+page+'</g>',
  smooth:'<g opacity=".55" transform="translate(14 4)">'+page+'</g><path d="M24 25H3l5-5M3 25l5 5"/>',
  curl:'<g transform="translate(8 5)"><path d="M0 0H25V16Q22 27 11 30H0ZM11 30Q10 15 25 16"/>'+lines+'</g>',
  vertical:'<g transform="translate(3 4)" opacity=".65">'+page+'</g><path d="M30 11l4-4 4 4M34 7v26m-4-4 4 4 4-4"/>'
 };
 return '<svg aria-hidden="true" viewBox="0 0 40 40" stroke="currentColor" stroke-linejoin="round" stroke-linecap="round" fill="none">'+sample[k]+'</svg>'
}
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
let autoPage=0;
function stopAuto(){clearInterval(autoPage);autoPage=0}
actions.autoRead=()=>{
 if(autoPage){stopAuto();return settings()}
 closeSheet();showMenu(false);toast('自动翻页中 · 轻点中央暂停');
 autoPage=setInterval(()=>{
  if(!current||!active||dialog||!menu.hidden){stopAuto();return}
  if(!ready)return;
  const end=stream?paper.scrollTop+paper.clientHeight>=paper.scrollHeight-1:page+1>=count;
  if(end&&index+1>=list.length){stopAuto();toast('全书完');return}
  turn(1)
 },Math.max(5,pref.autoSeconds)*1000)
};
actions.preset=i=>{
 const [size,spacing,paragraphGap,edge]=[[17,6,6,18],[20,10,13,23],[29,12,18,20]][+i];
 Object.assign(pref,{size,spacing,paragraphGap,edge,indent:2,track:.5,bottom:36});persist();appearance();flow(current.offset);settings()
};
function settings(){
 finishTurn();
 const scrollLeft=sheet.querySelector('.papers')?.scrollLeft||0;
 const oldTop=dialog==='settings'&&sheet.dataset.panel===String(optionTab)?sheet.scrollTop:0;
 sheet.dataset.panel=String(optionTab);
 let tabs='<div class="optionTabs">'+[['排版','font'],['翻页','book'],['显示','sun']].map(([t,i],k)=>btn('panel:'+k,ic(i)+t,'pill glass '+(k===optionTab?'chosen':''))).join('')+'</div>';
 let html;
 if(optionTab===0){
  html='<div class="flex space">'+['紧凑','舒展','大字'].map((t,i)=>btn('preset:'+i,t,'pill glass')).join('')+btn('fontImport','＋ 导入字体','pill glass')+'</div>'+btn('fonts','正文字体<span class="cut" style="font-family:'+fonts[pref.font][1]+'">'+esc(fonts[pref.font][0])+'</span>'+ic('next'),'fontChoice glass')+
  [['size','字号',12,56,1],['weight','字重',0,5,1],['spacing','行距',0,22,1],['paragraphGap','段距',0,36,1],['track','字距',0,4,.5],['edge','边距',12,40,2],['indent','缩进',0,4,.5],['bottom','页底',24,98,2]].map(optionsRange).join('')
 }else if(optionTab===1){
  html='<div class="optionTabs turns">'+turnOptions.map(([k,t])=>btn('effect:'+k,turnSample(k)+'<span>'+t+'</span>'+ic('check'),'turnChoice '+((pref.turnStyle||'smooth')===k?'chosen':''))).join('')+'</div>'+
  '<p class="sub">'+(pref.turnStyle==='vertical'?'滚到顶部后下拉添加书签。':'左右滑动翻页，下拉添加书签。')+'轻点中间打开菜单。</p>'+
  optionsRange(['autoSeconds','秒/页',5,120,5])+btn('autoRead',autoPage?'暂停自动翻页':'开始自动翻页','pill glass wide')+optionRow('bothNext','轻点左右两侧均翻到下一页')+optionRow('volume','音量键翻页')+'<p class="sub">音量减翻到下一页，音量加返回上一页。</p>'
 }else{
  html=(current.fixed?'':optionRow('upright','竖排 · 从右向左')+optionRow('simplify','繁体转简体')+(pref.theme===4?'':optionsRange(['gray','灰度',0,128,1])))+optionRow('oled','夜间使用 OLED 纯黑')+optionRow('hideStatus','隐藏系统状态栏')+optionRow('extendCutout','扩展到刘海')+optionRow('pinned','常驻书名操作栏')+
  '<h3>阅读背景</h3>'+paperStrip()+
  '<div class="flex pickPaper">'+btn('wall',ic('image')+'相册','glass pill')+btn('wallFile','文件','glass pill')+btn('wallJSON','导入 JSON','glass pill')+(pref.picture?btn('wallToggle',pref.wall?'关闭图片':'启用图片','tint'):'')+'</div><div role="status" class="sub" id="wallError" hidden></div>'+
  (pref.picture&&pref.wall?optionsRange(['opacity','浓度',0,100,1]):'')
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
  pref[item.dataset.switch]=item.checked;
  if(item.id==='upright'&&item.checked)pref.turnStyle='smooth';
  persist();meter();
  if(item.id==='upright'||item.id==='simplify'){stopSpeech();loadChapter(index,current.offset,true)}

  if(item.id==='oled')appearance();
  if(item.id==='hideStatus'||item.id==='extendCutout')scheduleReflow();
  if(item.id==='pinNav'){reader.classList.toggle('pinned',pref.pinned);flow(current.offset)}
 };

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
 if(key==='bottom'||key==='indent')appearance();
 if(key==='edge')reader.style.setProperty('--edge',pref.edge+'px');
 if(key==='opacity'||key==='gray'){persist();appearance();return}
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
 const was=pref.upright;if(k==='vertical'||k==='curl'||k==='cover')pref.upright=false;pref.turnStyle=k;persist();settings();if(change||was!==pref.upright)flow(current.offset)
};
actions.nudge=(k,d)=>{
 const slider=sheet.querySelector('[data-opt="'+k+'"]');if(+d>0)slider.stepUp();else slider.stepDown();slider.oninput()
};
actions.settings=()=>{optionTab=0;settings()};
actions.fonts=()=>popup('fonts','正文字体',btn('fontImport',ic('plus')+'导入本地字体 · TTF / OTF','chip wide')+fonts.map(([n,f],i)=>btn('font:'+i,`<small>${esc(n)}</small><div style="font-family:${f}">行到水穷处，坐看云起时。</div>`,'fontoption wide '+(pref.font===i?'selected':''))).join(''));
actions.font=async i=>{pref.font=+i;persist();closeSheet();showMenu(false);await flow(current.offset)};
function choosePaper(i){
 if((pref.theme===4)!==(i===4))pref.mode=i===4?'night':'day';delete pref.readerNight;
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


// A locally bundled adapter may implement speech, voiceList and chooseVoice.
const voiceProvider=()=>window.readerVoiceProvider||ReaderHost;
let speechTimer=0,sleepMinutes=0,voiceText='',voiceSession=0;
function setSleep(n){
 clearTimeout(speechTimer);sleepMinutes=n;
 if(n)speechTimer=setTimeout(()=>{stopSpeech();if(dialog==='listen')speechPanel();toast('定时已结束')},n*60000)
}
actions.sleep=n=>{setSleep(+n);speechPanel()};
function refreshVoices(){if(dialog==='listen')speechPanel()}
function voiceControls(){
 let choices=[];
 try{choices=JSON.parse(voiceProvider().voiceList?.()||'[]')}catch{}
 return '<label class="line">音色<select id="voiceSelect"><option value="">自动选择系统音色</option>'+choices.map(v=>'<option '+(v===pref.voice?'selected':'')+' value="'+esc(v)+'">'+esc(v)+'</option>').join('')+'</select></label><div class="flex space">'+[0,5,15,30,60].map(n=>btn('sleep:'+n,n?n+' 分':'不定时',n===sleepMinutes?'primary':'pill glass')).join('')+'</div>'
}
document.addEventListener('change',e=>{
 if(e.target.id==='voiceSelect'){pref.voice=e.target.value;persist();voiceProvider().chooseVoice?.(pref.voice)}
});
let speechID=0,speaking=false,speechOffset=0,speechBook='',speechChapter=-1;
function stopSpeech(){
 voiceSession++;setSleep(0);
 if(speaking)voiceProvider().speech('',1,++speechID);
 speaking=false;speechBook=''
}
function speakNext(){
 if(!speaking||current?.id!==speechBook||speechChapter!==index){stopSpeech();return}
 if(speechOffset>=voiceText.length){stopSpeech();if(dialog==='listen')speechPanel();return}
 let next=voiceText.slice(speechOffset,speechOffset+160).match(/^[\s\S]*?[。！？.!?]|^[\s\S]+/)[0];
 if(/[\uD800-\uDBFF]$/.test(next))next=next.slice(0,-1);
 voiceProvider().speech(next,pref.speed||1,++speechID);
 speechOffset+=next.length
}
function speechEnded(id,ok){
 if(id!==speechID||!speaking)return;
 if(!ok){stopSpeech();toast('请在系统中安装对应的离线语音');if(dialog==='listen')speechPanel();return}
 speakNext()
}
actions.listen=()=>{if(!speaking&&voiceProvider().speech)return actions.speak();else speechPanel()};
function speechPanel(){popup('listen','朗读', '<div class="voice">'+ic('listen')+'<h3>'+esc(list[index].title)+'</h3><small>'+(current.fixed?'朗读当前页':'从本页开始 · 读至本章末尾')+'</small>'+voiceControls()+'<div class="flex">'+[.8,1,1.25,1.5].map(x=>btn('speed:'+x,x+'×',(pref.speed||1)===x?'primary':'pill glass')).join('')+'</div>'+btn('speak',speaking?'停止朗读':'开始朗读','primary wide')+'</div>')}
actions.speed=x=>{pref.speed=+x;persist();if(speaking){speaking=false;voiceProvider().speech('',1,++speechID);return actions.speak()}else speechPanel()};
actions.speak=async()=>{
 if(speaking)stopSpeech();
 else{
  if(!voiceProvider().speech)return toast('当前设备未提供离线语音');
  const session=++voiceSession,b=current,n=index;
  voiceProvider().chooseVoice?.(pref.voice||'');
  const text=b.fixed?await host('pdfText',{key:b.id,index:n}):bookText;
  if(session!==voiceSession||current!==b||index!==n)return;
  if(!text?.trim())return toast('本页没有文字层，不能朗读');
  voiceText=text;speechBook=b.id;speechChapter=n;speechOffset=b.fixed?0:b.offset||0;speaking=true;speakNext()
 }
 speechPanel()
};
// Character substitutions keep bookmark offsets stable.
const pairs="㑳㑇㘚㘎㠏㟆㥮㤘㩜㨫㩳㧐䃮鿎䊷䌶䋙䌺䋻䌾䝼䞍䥑鿏䬗扬䯀䯅䰾鲃䱽䲝䲁鳚䲘鳤䴉鹮䶧咬丟丢並并乾干亂乱亙亘亞亚佇伫佈布佔占併并來来侖仑侶侣侷局俁俣係系俔伣俠侠俬私俱具倀伥倆俩倈俫倉仓個个們们倖幸倣仿倫伦偉伟側侧偵侦偽伪傑杰傖伧傘伞備备傢家傭佣傯偬傳传傴伛債债傷伤傾倾僂偻僅仅僇戮僉佥僑侨僕仆僞伪僥侥僨偾僱雇價价儀仪儂侬億亿儈侩儉俭儐傧儔俦儕侪儘尽償偿優优儲储儷俪儸㑩儺傩儻傥儼俨兇凶兌兑兒儿兗兖內内兩两冊册冪幂凈净凍冻凜凛凱凯別别刪删剄刭則则剋克剎刹剗刬剛刚剝剥剮剐剴剀創创剷铲劃划劇剧劉刘劊刽劌刿劍剑劏㓥劑剂劚㔉勁劲動动勗勖務务勛勋勝胜勞劳勢势勩勚勱劢勳勋勵励勸劝勻匀匭匦匯汇匱匮區区協协卹恤卻却厙厍厠厕厭厌厲厉厴厣參参叄叁叢丛吒咤吢吣吳吴吶呐呂吕咷啕咼呙員员唄呗唚吣唸念問问啓启啞哑啟启啢唡喎㖞喚唤喨亮喪丧喫吃喬乔單单喲哟嗆呛嗇啬嗊唝嗎吗嗚呜嗩唢嗶哔嘆叹嘍喽嘔呕嘖啧嘗尝嘜唛嘩哗嘮唠嘯啸嘰叽嘵哓嘸呒嘽啴噓嘘噚㖊噝咝噠哒噥哝噦哕噯嗳噲哙噴喷噸吨噹当嚀咛嚇吓嚌哜嚐尝嚕噜嚙啮嚥咽嚦呖嚨咙嚮向嚲亸嚳喾嚴严嚶嘤囀啭囁嗫囂嚣囅冁囈呓囉啰囍禧囑嘱囓啮囪囱圇囵國国圍围園园圓圆圖图團团垵埯埡垭埰采執执堅坚堊垩堖垴堝埚堯尧報报場场塊块塋茔塏垲塒埘塗涂塚冢塢坞塤埙塵尘塹堑墊垫墜坠墮堕墳坟墶垯墻墙墾垦壇坛壋垱壎埙壓压壘垒壙圹壚垆壜坛壞坏壟垄壠垅壢坜壩坝壪塆壯壮壺壶壼壸壽寿夠够夢梦夥伙夾夹奐奂奧奥奩奁奪夺奬奖奮奋奼姹妝妆姊姐姍姗姦奸姪侄娛娱婁娄婦妇婭娅媧娲媯妫媼媪媽妈嫋袅嫗妪嫵妩嫻娴嫿婳嬀妫嬃媭嬈娆嬋婵嬌娇嬙嫱嬝袅嬡嫒嬤嬷嬪嫔嬰婴嬸婶孃娘孌娈孫孙學学孿孪宮宫寢寝實实寧宁審审寫写寬宽寵宠寶宝尅克將将專专尋寻對对導导尷尴屆届屍尸屓屃屜屉屢屡層层屨屦屬属岡冈峴岘島岛峽峡崍崃崑昆崗岗崙仑崢峥崬岽嵐岚嶁嵝嶄崭嶇岖嶔嵚嶗崂嶠峤嶢峣嶧峄嶨峃嶮崄嶴岙嶸嵘嶺岭嶼屿巋岿巒峦巔巅巖岩巰巯帥帅師师帳帐帶带幀帧幃帏幗帼幘帻幟帜幣币幫帮幬帱幹干幾几庫库廁厕廂厢廄厩廈厦廎庼廚厨廝厮廟庙廠厂廡庑廢废廣广廩廪廬庐廳厅廻回弒弑弔吊弳弪張张強强彆别彈弹彌弥彎弯彙汇彞彝彠彟彥彦彿佛後后徑径從从徠徕復复徬彷徵征徹彻恆恒恥耻悅悦悞悮悳德悵怅悶闷悽凄惡恶惱恼惲恽惻恻愛爱愜惬愨悫愴怆愷恺愾忾慄栗慇殷態态慍愠慘惨慚惭慟恸慣惯慤悫慪怄慫怂慮虑慳悭慶庆慼戚慾欲憂忧憊惫憐怜憑凭憒愦憖慭憚惮憤愤憫悯憮怃憲宪憶忆懃勤懇恳應应懌怿懍懔懞蒙懟怼懣懑懨恹懮忧懲惩懶懒懷怀懸悬懺忏懼惧懾慑戀恋戇戆戔戋戧戗戩戬戰战戱戯戲戏戶户拋抛挩捝挾挟捨舍捫扪捲卷掃扫掄抡掗挜掙挣掛挂採采揀拣揚扬換换揮挥搆构損损搖摇搗捣搥捶搧扇搨拓搵揾搶抢搾榨摀捂摑掴摜掼摟搂摯挚摳抠摶抟摺折摻掺撈捞撏挦撐撑撓挠撚捻撝㧑撟挢撢掸撣掸撥拨撫抚撲扑撳揿撻挞撾挝撿捡擁拥擄掳擇择擊击擋挡擓㧟擔担據据擠挤擣捣擬拟擯摈擰拧擱搁擲掷擴扩擷撷擺摆擻擞擼撸擾扰攄摅攆撵攏拢攔拦攖撄攙搀攛撺攜携攝摄攢攒攣挛攤摊攪搅攬揽敗败敘叙敵敌數数斂敛斃毙斆敩斕斓斬斩斷断於于昇升時时晉晋晝昼暈晕暉晖暘旸暢畅暫暂暱昵曄晔曆历曇昙曉晓曏向曖暧曠旷曨昽曬晒書书會会朧胧東东枒丫柵栅桿杆梔栀梘枧條条梟枭梲棁棄弃棖枨棗枣棟栋棡㭎棧栈棲栖棶梾椏桠楊杨楓枫楨桢業业極极榖谷榪杩榮荣榲榅榿桤構构槍枪槓杠槖橐槤梿槧椠槨椁槳桨樁桩樂乐樅枞樑梁樓楼標标樞枢樣样樸朴樹树樺桦橈桡橋桥機机橢椭橫横檁檩檉柽檔档檜桧檝楫檟槚檢检檣樯檮梼檯台檳槟檸柠檻槛櫃柜櫓橹櫚榈櫛栉櫝椟櫞橼櫟栎櫥橱櫧槠櫨栌櫪枥櫫橥櫬榇櫱蘖櫳栊櫸榉櫺棂櫻樱欄栏權权欏椤欒栾欖榄欞棂欵款欽钦歎叹歐欧歛敛歟欤歡欢歲岁歷历歸归歿殁殘残殞殒殤殇殨㱮殫殚殮殓殯殡殰㱩殲歼殺杀殼壳毀毁毆殴毬球毿毵氂牦氈毡氌氇氣气氫氢氬氩氳氲氹凼氾泛汎泛汙污決决沍冱沒没沖冲況况洩泄洶汹浹浃涇泾涼凉淒凄淚泪淥渌淨净淪沦淵渊淶涞淺浅渙涣減减渢沨渦涡測测渾浑湊凑湞浈湧涌湯汤溈沩準准溝沟溫温溮浉溳涢溼湿滄沧滅灭滌涤滎荥滬沪滯滞滲渗滷卤滸浒滻浐滾滚滿满漁渔漊溇漚沤漢汉漣涟漬渍漲涨漵溆漸渐漿浆潁颍潑泼潔洁潙沩潛潜潤润潯浔潰溃潷滗潿涠澀涩澆浇澇涝澐沄澗涧澠渑澤泽澦滪澩泶澮浍澱淀濁浊濃浓濕湿濘泞濚溁濜浕濟济濤涛濫滥濬浚濰潍濱滨濺溅濼泺濾滤瀂澛瀅滢瀆渎瀇㲿瀉泻瀋沈瀏浏瀕濒瀘泸瀝沥瀟潇瀠潆瀦潴瀧泷瀨濑瀰弥瀲潋瀾澜灃沣灄滠灑洒灕漓灘滩灝灏灠漤灣湾灤滦灧滟災灾為为烏乌烴烃無无煉炼煒炜煙烟煢茕煥焕煩烦煬炀煱㶽熅煴熒荧熗炝熱热熲颎熾炽燁烨燄焰燈灯燉炖燐磷燒烧燙烫燜焖營营燦灿燬毁燭烛燴烩燶㶶燻熏燼烬燾焘燿耀爍烁爐炉爛烂爭争爲为爺爷爾尔牀床牆墙牋笺牘牍牽牵犖荦犢犊犧牺狀状狹狭狽狈猙狰猶犹猻狲獁犸獃呆獄狱獅狮獎奖獨独獪狯獫猃獮狝獰狞獱㺍獲获獵猎獷犷獸兽獺獭獻献獼猕玀猡現现琺珐琿珲瑋玮瑒玚瑣琐瑤瑶瑩莹瑪玛瑯琅瑲玱璉琏璡琎璣玑璦瑷璫珰環环璵玙璽玺瓊琼瓏珑瓔璎瓚瓒甌瓯甕瓮產产産产畝亩畢毕畫画異异當当疇畴疊叠痀佝痙痉痠酸痾疴瘂痖瘋疯瘍疡瘓痪瘞瘗瘡疮瘧疟瘮瘆瘲疭瘺瘘瘻瘘療疗癆痨癇痫癉瘅癒愈癘疠癟瘪癡痴癢痒癤疖癥症癧疬癩癞癬癣癭瘿癮瘾癰痈癱瘫癲癫發发皁皂皚皑皰疱皸皲皺皱盃杯盜盗盞盏盡尽監监盤盘盧卢盪荡眞真眥眦眾众睏困睜睁睞睐睪睾瞇眯瞘眍瞜䁖瞞瞒瞭了瞶瞆瞼睑矓眬矚瞩矯矫砲炮硏研硜硁硤硖硨砗硯砚碩硕碭砀碸砜確确碼码磑硙磚砖磣碜磧碛磯矶磽硗磾䃅礄硚礆硷礎础礙碍礡礴礦矿礪砺礫砾礬矾礮炮礱砻祕秘祿禄禍祸禎祯禕祎禡祃禦御禪禅禮礼禰祢禱祷禿秃秈籼稅税稈秆稏䅉稜棱稟禀種种稱称穀谷穇䅟穌稣積积穎颖穠秾穡穑穢秽穩稳穫获穭稆窩窝窪洼窮穷窯窑窵窎窶窭窺窥竄窜竅窍竇窦竈灶竊窃竪竖競竞筆笔筍笋筧笕筴䇲箇个箋笺箎篪箏筝箝钳節节範范築筑篋箧篔筼篤笃篩筛篳筚簀箦簆筘簍篓簞箪簡简簣篑簫箫簷檐簹筜簽签簾帘籃篮籌筹籐藤籙箓籛篯籜箨籟籁籠笼籤签籩笾籪簖籬篱籮箩籲吁粧妆粵粤糝糁糞粪糧粮糰团糲粝糴籴糶粜糹纟糾纠紀纪紂纣約约紅红紆纡紇纥紈纨紉纫紋纹納纳紐纽紓纾純纯紕纰紖纼紗纱紘纮紙纸級级紛纷紜纭紝纴紡纺紬䌷紮扎細细紱绂紲绁紳绅紵纻紹绍紺绀紼绋紿绐絀绌終终絃弦組组絅䌹絆绊絎绗結结絕绝絛绦絝绔絞绞絡络絢绚給给絨绒絰绖統统絲丝絳绛絶绝絹绢綁绑綃绡綆绠綈绨綉绣綌绤綏绥綐䌼綑捆經经綜综綞缍綠绿綢绸綣绻綫线綬绶維维綯绹綰绾綱纲網网綳绷綴缀綵彩綸纶綹绺綺绮綻绽綽绰綾绫綿绵緄绲緇缁緊紧緋绯緑绿緒绪緓绬緔绱緗缃緘缄緙缂線线緝缉緞缎締缔緡缗緣缘緦缌編编緩缓緬缅緯纬緱缑緲缈練练緶缏緹缇緻致縈萦縉缙縊缢縋缒縐绉縑缣縕缊縗缞縛缚縝缜縞缟縟缛縣县縧绦縫缝縭缡縮缩縱纵縲缧縳䌸縴纤縵缦縶絷縷缕縹缥總总績绩繃绷繅缫繆缪繒缯織织繕缮繚缭繞绕繡绣繢缋繩绳繪绘繫系繭茧繮缰繯缳繰缲繳缴繸䍁繹绎繼继繽缤繾缱繿䍀纈缬纊纩續续纍累纏缠纓缨纔才纖纤纘缵纜缆缽钵罃䓨罈坛罌罂罎坛罣挂罰罚罵骂罷罢羅罗羆罴羈羁羋芈羣群羥羟羨羡義义羶膻習习翫玩翬翚翹翘翺翱翽翙耬耧耮耢聖圣聞闻聯联聰聪聲声聳耸聵聩聶聂職职聹聍聽听聾聋肅肃脅胁脈脉脛胫脣唇脫脱脹胀腎肾腖胨腡脶腦脑腫肿腳脚腸肠膃腽膕腘膚肤膞䏝膠胶膩腻膽胆膾脍膿脓臉脸臍脐臏膑臘腊臚胪臟脏臠脔臢臜臥卧臨临臺台與与興兴舉举舊旧舖铺艙舱艤舣艦舰艫舻艱艰艷艳芻刍苎苧苧苎茲兹荊荆荳豆莊庄莖茎莢荚莧苋菓果華华菸烟萇苌萊莱萬万萵莴葉叶葒荭著着葤荮葦苇葯药葷荤蒐搜蒓莼蒔莳蒞莅蒼苍蓀荪蓆席蓋盖蓮莲蓯苁蓽荜蔔卜蔞蒌蔣蒋蔥葱蔦茑蔭荫蔴麻蕁荨蕆蒇蕎荞蕒荬蕓芸蕕莸蕘荛蕢蒉蕩荡蕪芜蕭萧蕷蓣薀蕰薈荟薊蓟薌芗薑姜薔蔷薘荙薟莶薦荐薩萨薳䓕薴苧薺荠藉借藍蓝藎荩藝艺藥药藪薮藭䓖藴蕴藶苈藷薯藹蔼藺蔺蘀萚蘄蕲蘆芦蘇苏蘊蕴蘋苹蘚藓蘞蔹蘢茏蘭兰蘺蓠蘿萝虆蔂處处虛虚虜虏號号虧亏虯虬蛺蛱蛻蜕蜆蚬蝕蚀蝟猬蝦虾蝨虱蝸蜗螄蛳螞蚂螢萤螮䗖螻蝼螿螀蟄蛰蟈蝈蟎螨蟣虮蟬蝉蟯蛲蟲虫蟶蛏蟻蚁蠅蝇蠆虿蠍蝎蠐蛴蠑蝾蠔蚝蠟蜡蠣蛎蠧蠹蠨蟏蠱蛊蠶蚕蠻蛮衆众衊蔑術术衚胡衛卫衝冲袞衮袴绔裊袅裏里補补裝装裡里製制複复褌裈褘袆褲裤褳裢褸褛褻亵襇裥襏袯襖袄襝裣襠裆襤褴襪袜襬䙓襯衬襲袭襴襕覈核見见覎觃規规覓觅視视覘觇覡觋覥觍覦觎親亲覬觊覯觏覲觐覷觑覺觉覽览覿觌觀观觴觞觶觯觸触訁讠訂订訃讣計计訊讯訌讧討讨訐讦訒讱訓训訕讪訖讫託托記记訛讹訝讶訟讼訢䜣訣诀訥讷訩讻訪访設设許许訴诉訶诃診诊註注証证詁诂詆诋詎讵詐诈詒诒詔诏評评詖诐詗诇詘诎詛诅詞词詠咏詡诩詢询詣诣試试詩诗詫诧詬诟詭诡詮诠詰诘話话該该詳详詵诜詼诙詿诖誄诔誅诛誆诓誇夸誌志認认誑诳誒诶誕诞誘诱誚诮語语誠诚誡诫誣诬誤误誥诰誦诵誨诲說说説说誰谁課课誶谇誹诽誼谊誾訚調调諂谄諄谆談谈諉诿請请諍诤諏诹諑诼諒谅論论諗谂諛谀諜谍諝谞諞谝諡谥諢诨諤谔諦谛諧谐諫谏諭谕諮谘諱讳諳谙諶谌諷讽諸诸諺谚諼谖諾诺謀谋謁谒謂谓謄誊謅诌謊谎謎谜謐谧謔谑謖谡謗谤謙谦謚谥講讲謝谢謠谣謡谣謨谟謫谪謬谬謭谫謳讴謹谨謾谩譁哗譅䜧證证譎谲譏讥譖谮識识譙谯譚谭譜谱譟噪譫谵譯译議议譴谴護护譸诪譽誉譾谫讀读變变讋詟讌䜩讎雠讒谗讓让讕谰讖谶讚赞讜谠讞谳豈岂豎竖豐丰豔艳豬猪豶豮貍狸貓猫貙䝙貝贝貞贞貟贠負负財财貢贡貧贫貨货販贩貪贪貫贯責责貯贮貰贳貲赀貳贰貴贵貶贬買买貸贷貺贶費费貼贴貽贻貿贸賀贺賁贲賂赂賃赁賄贿賅赅資资賈贾賊贼賑赈賒赊賓宾賕赇賙赒賚赉賜赐賞赏賠赔賡赓賢贤賣卖賤贱賦赋賧赕質质賫赍賬账賭赌賰䞐賴赖賵赗賸剩賺赚賻赙購购賽赛賾赜贄贽贅赘贇赟贈赠贊赞贋赝贍赡贏赢贐赆贓赃贔赑贖赎贗赝贛赣贜赃赬赪趕赶趙赵趨趋趲趱跡迹跤交跼局踐践踡蜷踰逾踴踊蹌跄蹕跸蹟迹蹣蹒蹤踪蹧糟蹺跷躂跶躉趸躊踌躋跻躍跃躑踯躒跞躓踬躕蹰躚跹躡蹑躥蹿躦躜躪躏軀躯車车軋轧軌轨軍军軑轪軒轩軔轫軛轭軟软軤轷軫轸軲轱軸轴軹轵軺轺軻轲軼轶軾轼較较輅辂輇辁輈辀載载輊轾輒辄輓挽輔辅輕轻輛辆輜辎輝辉輞辋輟辍輥辊輦辇輩辈輪轮輬辌輯辑輳辏輸输輻辐輾辗輿舆轀辒轂毂轄辖轅辕轆辘轉转轍辙轎轿轔辚轝舆轟轰轡辔轢轹轤轳辦办辭辞辮辫辯辩農农迴回逕迳這这連连週周進进遊游運运過过達达違违遙遥遜逊遞递遠远適适遯遁遲迟遷迁選选遺遗遼辽邁迈還还邇迩邊边邏逻邐逦郟郏郵邮鄆郓鄉乡鄒邹鄔邬鄖郧鄧邓鄭郑鄰邻鄲郸鄴邺鄶郐鄺邝酇酂酈郦醃腌醖酝醜丑醞酝醫医醬酱醱酦醼宴釀酿釁衅釃酾釅酽釋释釐厘釒钅釓钆釔钇釕钌釗钊釘钉釙钋針针釣钓釤钐釦扣釧钏釩钒釵钗釷钍釹钕釺钎鈀钯鈁钫鈃钘鈄钭鈈钚鈉钠鈍钝鈎钩鈐钤鈑钣鈒钑鈔钞鈕钮鈞钧鈣钙鈥钬鈦钛鈧钪鈮铌鈰铈鈳钶鈴铃鈷钴鈸钹鈹铍鈺钰鈽钸鈾铀鈿钿鉀钾鉅钜鉈铊鉉铉鉋铇鉍铋鉑铂鉕钷鉗钳鉚铆鉛铅鉞钺鉢钵鉤钩鉦钲鉨鿭鉬钼鉭钽鉶铏鉸铰鉺铒鉻铬鉿铪銀银銃铳銅铜銍铚銑铣銓铨銖铢銘铭銚铫銛铦銜衔銠铑銣铷銥铱銦铟銨铵銩铥銪铕銫铯銬铐銱铞銲焊銳锐銷销銹锈銻锑銼锉鋁铝鋃锒鋅锌鋇钡鋌铤鋏铗鋒锋鋙铻鋝锊鋟锓鋣铘鋤锄鋥锃鋦锔鋨锇鋩铓鋪铺鋭锐鋮铖鋯锆鋰锂鋱铽鋶锍鋸锯鋼钢錁锞錄录錆锖錇锫錈锩錏铔錐锥錒锕錕锟錘锤錙锱錚铮錛锛錟锬錠锭錡锜錢钱錦锦錨锚錩锠錫锡錮锢錯错録录錳锰錶表錸铼鍀锝鍁锨鍃锪鍆钔鍇锴鍈锳鍊炼鍋锅鍍镀鍔锷鍘铡鍚钖鍛锻鍠锽鍤锸鍥锲鍩锘鍬锹鍰锾鍵键鍶锶鍺锗鍾钟鎂镁鎄锿鎇镅鎊镑鎔镕鎖锁鎗枪鎘镉鎚锤鎛镈鎡镃鎢钨鎣蓥鎦镏鎧铠鎩铩鎪锼鎬镐鎮镇鎰镒鎲镋鎳镍鎵镓鎶鿔鎸镌鎿镎鏃镞鏇镟鏈链鏌镆鏍镙鏐镠鏑镝鏗铿鏘锵鏜镗鏝镘鏞镛鏟铲鏡镜鏢镖鏤镂鏨錾鏰镚鏵铧鏷镤鏹镪鏺䥽鏽锈鐃铙鐋铴鐐镣鐒铹鐓镦鐔镡鐘钟鐙镫鐝镢鐠镨鐦锎鐧锏鐨镄鐫镌鐮镰鐯䦃鐲镯鐳镭鐵铁鐶镮鐸铎鐺铛鐿镱鑄铸鑈鿭鑊镬鑌镔鑑鉴鑒鉴鑔镲鑕锧鑞镴鑠铄鑣镳鑥镥鑭镧鑰钥鑱镵鑲镶鑷镊鑹镩鑼锣鑽钻鑾銮鑿凿钁䦆長长門门閂闩閃闪閆闫閈闬閉闭開开閌闶閎闳閏闰閑闲閒闲間间閔闵閘闸閡阂関关閣阁閥阀閧哄閨闺閩闽閫阃閬阆閭闾閱阅閲阅閶阊閹阉閻阎閼阏閽阍閾阈閿阌闃阒闆板闇暗闈闱闊阔闋阕闌阑闍阇闐阗闒阘闓闿闔阖闕阙闖闯闘斗關关闞阚闠阓闡阐闢辟闤阛闥闼阨厄阪坂陘陉陝陕陞升陣阵陰阴陳陈陸陆陽阳隄堤隉陧隊队階阶隕陨際际隨随險险隱隐隴陇隸隶隻只雋隽雖虽雙双雛雏雜杂雞鸡離离難难雲云電电霑沾霢霡霧雾霽霁靂雳靄霭靆叇靈灵靉叆靚靓靜静靦腼靨靥靷纼鞀鼗鞏巩鞝绱鞽鞒韁缰韃鞑韉鞯韋韦韌韧韍韨韓韩韙韪韜韬韞韫韮韭韻韵響响頁页頂顶頃顷項项順顺頇顸須须頊顼頌颂頎颀頏颃預预頑顽頒颁頓顿頗颇領领頜颌頡颉頤颐頦颏頭头頮颒頰颊頲颋頴颕頷颔頸颈頹颓頻频頽颓顆颗題题額额顎颚顏颜顒颙顓颛顔颜願愿顙颡顛颠類类顢颟顥颢顧顾顫颤顬颥顯显顰颦顱颅顳颞顴颧風风颭飐颮飑颯飒颱台颳刮颶飓颸飔颺飏颻飖颼飕飀飗飄飘飆飙飈飚飛飞飠饣飢饥飣饤飥饦飩饨飪饪飫饫飭饬飯饭飲饮飴饴飼饲飽饱飾饰飿饳餃饺餄饸餅饼餉饷養养餌饵餎饹餏饻餑饽餒馁餓饿餕馂餖饾餘余餚肴餛馄餜馃餞饯餡馅館馆餬糊餱糇餳饧餵喂餶馉餷馇餺馎餼饩餽馈餾馏餿馊饁馌饃馍饅馒饈馐饉馑饊馓饋馈饌馔饑饥饒饶饗飨饜餍饞馋饢馕馬马馭驭馮冯馱驮馳驰馴驯馹驲駁驳駐驻駑驽駒驹駔驵駕驾駘骀駙驸駛驶駝驼駟驷駡骂駢骈駭骇駰骃駱骆駸骎駿骏騁骋騂骍騅骓騌骔騍骒騎骑騏骐騖骛騙骗騤骙騧䯄騫骞騭骘騮骝騰腾騶驺騷骚騸骟騾骡驀蓦驁骜驂骖驃骠驄骢驅驱驊骅驌骕驍骁驏骣驕骄驗验驚惊驛驿驟骤驢驴驤骧驥骥驦骦驪骊驫骉骯肮髏髅髒脏體体髕髌髖髋髮发鬀剃鬆松鬍胡鬚须鬢鬓鬥斗鬧闹鬨哄鬩阋鬭斗鬮阄鬱郁鬹鬶魎魉魘魇魚鱼魛鱽魢鱾魨鲀魯鲁魴鲂魷鱿魺鲄鮁鲅鮃鲆鮊鲌鮋鲉鮍鲏鮎鲇鮐鲐鮑鲍鮒鲋鮓鲊鮚鲒鮜鲘鮝鲞鮞鲕鮣䲟鮦鲖鮪鲔鮫鲛鮭鲑鮮鲜鮳鲓鮶鲪鮺鲝鯀鲧鯁鲠鯇鲩鯉鲤鯊鲨鯒鲬鯔鲻鯕鲯鯖鲭鯛鲷鯝鲴鯡鲱鯢鲵鯤鲲鯧鲳鯨鲸鯪鲮鯫鲰鯰鲶鯴鲺鯷鳀鯽鲫鯿鳊鰁鳈鰂鲗鰃鳂鰆䲠鰈鲽鰉鳇鰍鳅鰏鲾鰐鳄鰒鳆鰓鳃鰜鳒鰟鳑鰠鳋鰣鲥鰥鳏鰧䲢鰨鳎鰩鳐鰭鳍鰮鳁鰱鲢鰲鳌鰳鳓鰵鳘鰷鲦鰹鲣鰺鲹鰻鳗鰼鳛鰾鳔鱂鳉鱅鳙鱈鳕鱉鳖鱒鳟鱔鳝鱖鳜鱗鳞鱘鲟鱝鲼鱟鲎鱠鲙鱣鳣鱤鳡鱧鳢鱨鲿鱭鲚鱯鳠鱷鳄鱸鲈鱺鲡鳥鸟鳧凫鳩鸠鳬凫鳲鸤鳳凤鳴鸣鳶鸢鳾䴓鴆鸩鴇鸨鴉鸦鴒鸰鴕鸵鴛鸳鴝鸲鴞鸮鴟鸱鴣鸪鴦鸯鴨鸭鴯鸸鴰鸹鴴鸻鴷䴕鴻鸿鴿鸽鵁䴔鵂鸺鵃鸼鵐鹀鵑鹃鵒鹆鵓鹁鵜鹈鵝鹅鵠鹄鵡鹉鵪鹌鵬鹏鵮鹐鵯鹎鵲鹊鵷鹓鵾鹍鶄䴖鶇鸫鶉鹑鶊鹒鶓鹋鶖鹙鶘鹕鶚鹗鶡鹖鶥鹛鶩鹜鶪䴗鶬鸧鶯莺鶲鹟鶴鹤鶹鹠鶺鹡鶻鹘鶼鹣鷀鹚鷁鹢鷂鹞鷄鸡鷈䴘鷊鹝鷓鹧鷖鹥鷗鸥鷙鸷鷚鹨鷥鸶鷦鹪鷫鹔鷯鹩鷲鹫鷳鹇鷸鹬鷹鹰鷺鹭鷽鸴鷿䴙鸂㶉鸇鹯鸌鹱鸏鹲鸕鸬鸘鹴鸚鹦鸛鹳鸝鹂鸞鸾鹵卤鹹咸鹺鹾鹼碱鹽盐麗丽麤粗麥麦麩麸麯曲麴麹麵面麼么麽么黃黄黌黉點点黨党黲黪黴霉黶黡黷黩黽黾黿鼋鼇鳌鼈鳖鼉鼍鼕冬鼴鼹齊齐齋斋齎赍齏齑齒齿齔龀齕龁齗龂齙龅齜龇齟龃齠龆齡龄齣出齦龈齧啮齩咬齪龊齬龉齲龋齶腭齷龌龍龙龎厐龐庞龑䶮龔龚龕龛龜龟",hanMap=new Map();
for(let i=0;i<pairs.length;i+=2)hanMap.set(pairs[i],pairs[i+1]);
function simplified(s){return s.replace(/[\u3400-\u9fff]/g,c=>hanMap.get(c)||c)}
