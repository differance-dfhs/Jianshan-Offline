'use strict';
let folded=true,hero=0,week=0,dayFilter='',localBooks=[],suppress=0,press;
const tabs=[['书架','shelf',0],['统计','stats',2],['奖项','trophy',4]];
const norm=t=>String(t||'').normalize('NFKC').toLowerCase().replace(/[（(【\[](?:完结|精校版|连载中|完整版|完本)[)）】\]]$/,'').replace(/[\s《》「」【】\[\]，。·！：、,.!?:\-_\(\)]+/g,'');
function navigate(n){
 n=+n;
 if(n===0&&tab!==0)folded=true;
 app.classList.remove('collapsed');document.body.classList.remove('onShelf','awards');tab=n;
 if(!current&&(n!==0||!db.books.length))ReaderHost.theme(isDark()?'#121214':'#ffffff',isDark());
 dock.hidden=n===1;
 dock.style.setProperty('--tab-x',Math.max(0,tabs.findIndex(t=>t[2]===tab))*100+'%');
 dock.innerHTML=dock.hidden?'':tabs.map(([t,i,k])=>btn('nav:'+k,ic(i)+t,k===tab?'on':'')).join('');
 [shelf,find,statistics,null,awards][tab]();scrollTo(0,0)
}
// A single moving lens allows the text and icons to remain sharp during swipes.
function moveLens(e){
 if(!dock.hasPointerCapture(e.pointerId))return;
 const x=e.clientX-dock.getBoundingClientRect().left;
 const offset=clamp(x/dock.clientWidth*3-.5,0,2);
 dock.style.setProperty('--tab-x',offset*100+'%')
}
dock.onpointerdown=e=>{if(e.isPrimary){dock.dataset.start=e.clientX;dock.classList.add('tracking')}};
dock.onpointermove=e=>{
 if(!e.isPrimary||!dock.classList.contains('tracking'))return;
 if(Math.abs(e.clientX-Number(dock.dataset.start))>10&&!dock.hasPointerCapture(e.pointerId))dock.setPointerCapture(e.pointerId);
 moveLens(e)
};
function settleLens(e){
 dock.classList.remove('tracking');
 const position=clamp(Math.floor((e.clientX-dock.getBoundingClientRect().left)/dock.clientWidth*3),0,2);
 if(e.type==='pointerup'&&dock.hasPointerCapture(e.pointerId)&&position!==tabs.findIndex(t=>t[2]===tab))navigate(tabs[position][2]);
 else dock.style.setProperty('--tab-x',Math.max(0,tabs.findIndex(t=>t[2]===tab))*100+'%')
}
dock.onpointerup=dock.onpointercancel=settleLens;
actions.nav=n=>{closeSheet();navigate(n)};
if(!window.PointerEvent)swipe(dock,d=>navigate(tabs[clamp(tabs.findIndex(t=>t[2]===tab)+(d>0?1:-1),0,tabs.length-1)][2]));
const schemeQuery=matchMedia('(prefers-color-scheme: dark)');
function isDark(){
 return pref.mode==='night'||(pref.mode!=='day'&&(ReaderHost.systemDark?.()??schemeQuery.matches))
}
// Paint a continuous color across the WebView and any exposed window behind the cutout.
function shelfTint(aura){
 const style=document.body.style;
 if(aura)style.setProperty('--aura',aura);
 const color=style.getPropertyValue('--aura')||'#509e9c',dark=isDark();
 const rgb=color[0]==='#'?color.slice(1).match(/../g).map(s=>parseInt(s,16)):color.match(/[0-9]+/g).map(Number);
 const base=dark?[18,18,20]:[255,255,255],weight=dark ? .36 : .31;
 const sky='#'+base.map((v,i)=>Math.round(v+(rgb[i]-v)*weight).toString(16).padStart(2,'0')).join('');
 style.setProperty('--sky',sky);
 if(ReaderHost.shelfTheme)ReaderHost.shelfTheme(sky,dark);
 else ReaderHost.theme(sky,dark)
}
function appTheme(){
 const dark=isDark();
 if(pref.theme!==4)pref.dayPaper=pref.theme;

 pref.theme=dark?4:(pref.dayPaper||0);
 if(current){appearance();if(!menu.hidden)showMenu(true);return}
 document.body.classList.toggle('night',dark);
 if(document.body.classList.contains('onShelf'))shelfTint();
 else ReaderHost.theme(dark?'#121214':'#ffffff',dark)
}
function systemChanged(){if(!pref.mode||pref.mode==='system')appTheme()}
schemeQuery.addEventListener?.('change',systemChanged);
const modes={system:'跟随系统',day:'日间',night:'夜间'};
actions.more=()=>popup('more','书架设置',row('showSpines',pref.spines?'首页切换为封面':'首页切换为书脊','book')+row('notebook','全部批注','book')+row('archived','已移出 · 恢复书籍','folder')+row('skin','外观','moon','<small>'+modes[pref.mode||'system']+'</small>'+ic('next'))+row('layout',db.list?'切换为网格':'切换为列表',db.list?'grid':'list'));
actions.skin=()=>popup('skin','外观',Object.entries(modes).map(([key,title])=>row('mode:'+key,title,key==='night'?'moon':key==='day'?'sun':'clock',(pref.mode||'system')===key?ic('check'):'<span></span>')).join(''));
actions.mode=mode=>{pref.mode=mode;delete pref.readerNight;appTheme();persist();closeSheet()};
const progress=b=>b.progress?'已读 '+Math.floor(b.progress*100)+'%':'未读';
let shelfPage=0;
actions.shelfPage=d=>{shelfPage+=Number(d);shelf();scrollTo(0,0)};
function shelf(){
 app.classList.remove('collapsed');app.ontouchstart=app.ontouchmove=app.ontouchend=app.ontouchcancel=null;
 const a=railBooks();hero=clamp(hero,0,Math.max(0,a.length-1));
 app.innerHTML=topbar('书架',ico('nav:1','search','搜索书架')+'<div class="island glass">'+ico('add','plus','添加书籍')+ico('more','more','书架设置')+'</div>')+(a.length?'':emptyShelf());
 if(!a.length)return;
 shelfPage=clamp(shelfPage,0,Math.ceil(a.length/60)-1);
 const visible=a.slice(shelfPage*60,shelfPage*60+60);
 const control=btn('fold',ic('shelf')+'全部藏书 <small>'+a.length+'</small>'+ic('next'),'foldButton');
 app.innerHTML+=(folded?'<div id="recent"></div><div class="bottomFold">'+control+'</div>':'<div class="foldTop">'+control+'</div>'+
 (db.list?visible.map(b=>bookRow(b,'read:'+b.id,progress(b),ico('info:'+b.id,'more','管理书籍'))).join(''):'<div class="grid">'+visible.map(b=>btn('read:'+b.id,cover(b)+awardBadge(b)+'<b class="cut">'+esc(b.title)+'</b><small class="cut">'+esc(b.progress?progress(b):b.author)+'</small>','tile',b.title)).join('')+'</div>'));
 if(!folded){
  const bar=document.createElement('div');bar.className='flex space shelfOps';
  bar.innerHTML=selectingBooks?btn('selectEnd','取消','pill glass')+'已选 '+picked.size+' 本'+btn('hidePicked','移出','pill glass')+btn('deletePicked','删除','pill glass'):'<small>长按可换封面、移出或删除</small>'+btn('selectBook','选择','pill glass');
  app.querySelector('.foldTop').after(bar);
  for(const el of app.querySelectorAll('[data-a^="read:"]')){
   el.classList.toggle('chosenBook',selectingBooks&&picked.has(el.dataset.a.slice(5)))
  }
 }
 if(!folded&&a.length>60)app.innerHTML+='<div class="flex space">'+(shelfPage?btn('shelfPage:-1','上一组','pill glass'):'')+'<small>'+(shelfPage+1)+' / '+Math.ceil(a.length/60)+'</small>'+(visible.at(-1)!==a.at(-1)?btn('shelfPage:1','下一组','pill glass'):'')+'</div>';
 document.body.classList.add('onShelf');shelfTint();
 app.classList.toggle('collapsed',folded);
 if(folded){heroView();wireRail()}
 else {
  let start;
  app.ontouchstart=e=>{start=tab===0&&scrollY<=1&&e.touches.length===1?e.touches[0]:null};
  app.ontouchmove=e=>{
   if(!start)return;
   const dy=e.touches[0].clientY-start.clientY,dx=Math.abs(e.touches[0].clientX-start.clientX);
   if(dy< -8 || scrollY>1){start=null;return}
   if(dy>5&&dy>dx*1.12&&e.cancelable)e.preventDefault();
   if(dy>48&&dy>dx*1.12){start=null;clearTimeout(press);actions.fold()}
  };
  app.ontouchend=app.ontouchcancel=()=>{start=null}
 }
}
actions.fold=()=>{folded=!folded;if(folded){selectingBooks=false;picked.clear()}shelf();scrollTo(0,0)};
const railBooks=()=>db.books.filter(b=>!b.archived);
const colors=new Map();
function pigment(data){
 const bins=Array.from({length:24},()=>[0,0,0,0]);
 for(let i=0;i<data.length;i+=4){
  const a=data[i+3]/255,r=Math.round(data[i]*a),g=Math.round(data[i+1]*a),b=Math.round(data[i+2]*a),hi=Math.max(r,g,b),c=hi-Math.min(r,g,b);
  if(data[i+3]<=185||hi<=36||c<=15)continue;
  const hue=hi===r?(g-b)/c:hi===g?2+(b-r)/c:4+(r-g)/c;
  const bin=bins[Math.round(hue*4+24)%24];bin[0]+=r*c;bin[1]+=g*c;bin[2]+=b*c;bin[3]+=c
 }
 const best=bins.map((bin,i)=>bin.map((v,j)=>v+.45*(bins[(i+23)%24][j]+bins[(i+1)%24][j]))).sort((a,b)=>b[3]-a[3])[0];
 if(best[3]<240)return null;
 const rgb=best.slice(0,3).map(v=>v/best[3]),lo=Math.min(...rgb),range=Math.max(35,Math.max(...rgb)-lo);
 return 'rgb('+rgb.map(v=>Math.floor(90+130*(v-lo)/range)).join(',')+')'
}
const pigmentJobs=new Map();
function prepareColor(b){
 const key=b.photo||b.autoPhoto;
 const fallback=['#6787be','#267597','#ce9146','#c36151','#7a9abc','#d98e49','#509e9c','#e45b41','#ea7ca2','#537ad4'][Math.min(9,Math.max(0,b.art??1))];
 if(!key)return Promise.resolve(fallback);
 if(colors.has(key))return Promise.resolve(colors.get(key));
 if(!pigmentJobs.has(key)){
  const img=new Image();img.decoding='async';img.src=localImg(key);
  const job=img.decode().then(()=>{
   const canvas=document.createElement('canvas');canvas.width=canvas.height=36;
   const ctx=canvas.getContext('2d');ctx.drawImage(img,0,0,36,36);
   const color=pigment(ctx.getImageData(0,0,36,36).data)||fallback;
   if(colors.size>=128)colors.delete(colors.keys().next().value);
   colors.set(key,color);return color
  }).catch(()=>fallback).finally(()=>pigmentJobs.delete(key));
  pigmentJobs.set(key,job)
 }
 return pigmentJobs.get(key)
}
actions.showSpines=()=>{pref.spines=!pref.spines;persist();folded=true;closeSheet();shelf();scrollTo(0,0)};
function spineLabel(item,i){
 const art=item.art||1,url=item.photo||item.autoPhoto;
 const linen=['#f3ede0','#224555','#eee6d2','#af6257','#e9e5d9','#dbc199','#b6d1c8','#b84b35','#e7acb5','#344568'][art]||'#d9d2c8';
 const ink=[1,3,7,9].includes(art)?'#fff3da':'#2a3134';
 const stamp='<svg viewBox="0 0 30 22" fill="currentColor" aria-hidden="true"><circle cx="8" cy="5" r="2.2"/><path d="M1 20Q7 17 11 10L14 13Q18 8 20 2Q23 13 29 19Q22 17 19 10Q13 21 1 20"/></svg>';
 return '<span class="cloth" style="background-color:'+linen+';color:'+ink+'"><small>'+String(i+1).padStart(2,'0')+'</small><b>'+esc(item.title)+'</b><span class="spinePrint" style="background-image:url(art/print'+(art<7?art:4)+'.png)">'+(url?'<img loading="lazy" decoding="async" alt="" src="'+esc(localImg(url))+'">':'')+'</span>'+stamp+'</span>'
}
function placeSpines(rail,items,animate){
 const limit=Math.min(items.length,13),left=Math.floor((limit-1)/2),low=Math.min(Math.max(0,hero-left),items.length-limit);
 for(const el of [...rail.children])if(+el.dataset.idx<low||+el.dataset.idx>=low+limit)el.remove();
 for(let i=low;i<low+limit;i++){
  const b=items[i],d=i-hero;
  let el=rail.querySelector('[data-idx="'+i+'"]');
  if(!el){
   rail.insertAdjacentHTML('beforeend',btn('',''+spineLabel(b,i),'binding',b.title));
   el=rail.lastElementChild;el.dataset.idx=i;
   el.style.setProperty('--cut',Math.abs(b.title.length*17+(+b.art||0)*7)%22+'px')
  }
  el.dataset.slot=d;el.dataset.a=d?'rail:'+d:'read:'+b.id;
  el.setAttribute('aria-pressed',!d)
 }
 positionBooks(rail,0,animate)
}
function positionBooks(rail,fraction,animate){
 for(const tile of rail.children){
  const x=+tile.dataset.slot+fraction,f=Math.min(1,Math.abs(x));
  const reduced=matchMedia('(prefers-reduced-motion: reduce)').matches;
  tile.style.transition=animate&&!reduced?'transform 410ms cubic-bezier(.18,.82,.24,1),opacity 260ms':'none';
  tile.style.zIndex=String(100-Math.round(Math.abs(x)*30));
  if(pref.spines){
   const total=rail.children.length,selected=-Math.min(...Array.from(rail.children,b=>+b.dataset.slot));
   const half=(total-1)/2,limit=Math.max(0,(53*total+30-rail.clientWidth)/106);
   const pos=x+selected-half-clamp(selected-half,-limit,limit);
   tile.style.transform='translate3d(calc(-50% + '+(pos*53)+'px),calc(-50% - '+(1-f)*19+'px),0)';
   tile.style.opacity=String(1-.10*f)
  }else{
   tile.style.opacity=String(Math.max(0,1-f));tile.style.pointerEvents=tile.dataset.slot==='0'?'auto':'none';
   tile.style.transform='translate3d(calc(-50% + '+x+' * (var(--width) + 26px)),-50%,0)'
  }
 }
}
function heroView(direction=0){
 const a=railBooks();hero=clamp(hero,0,a.length-1);
 const b=a[hero],slot=d=>a[(hero+d+a.length)%a.length];
 const root=$('recent');
 if(!direction)root.innerHTML='<div class="rail"></div><div class="caption"></div>';
 const rail=root.firstElementChild;
 rail.classList.toggle('bound',!!pref.spines);
 if(pref.spines){
  placeSpines(rail,a,!!direction);
  prepareColor(b).then(c=>{if(!current&&root.isConnected&&tab===0&&railBooks()[hero]===b)shelfTint(c)})
 }else{
 // Preserve four of five composited covers, recycling only the one beyond the edge.
 for(const tile of [...rail.children]){
  const d=+tile.dataset.slot-direction;
  if(Math.abs(d)>2)tile.remove();
  else{tile.dataset.slot=d;tile.dataset.a=d?'rail:'+d:'read:'+b.id}
 }
 for(const d of a.length>1?[0,1,-1,2,-2]:[0]){
  const item=slot(d);
  if(!rail.querySelector('[data-slot="'+d+'"]')){
   rail.insertAdjacentHTML('beforeend',btn(d?'rail:'+d:'read:'+b.id,cover(item),'volume',item.title));
   rail.lastElementChild.dataset.slot=d;
   rail.lastElementChild.style.setProperty('--leaves',Math.min(10,2+Math.sqrt(item.paperPages||0)*.23)+'px')
  }
  const key=item.photo||item.autoPhoto;
  prepareColor(item).then(color=>{
   if(!d&&!current&&root.isConnected&&tab===0&&railBooks()[hero]===item&&(item.photo||item.autoPhoto)===key)
    shelfTint(color)
  })
 }
 positionBooks(rail,0,!!direction);
 }
 const teaser=awardTeaser(b);
 const percent=clamp((Number(b.progress)||0)*100,0,100);
 root.classList.toggle('withAwards',db.awards?.some(g=>Object.keys(g.entries).length)??false);
 root.lastElementChild.innerHTML=`<div class="heroTitle"><h2 class="cut">${esc(b.title)}</h2>
 <svg class="readRing" viewBox="0 0 20 20" role="img" aria-label="已读 ${Math.floor(percent)}%"><circle cx="10" cy="10" r="8" opacity=".16"/><circle cx="10" cy="10" r="8" pathLength="100" stroke-dasharray="${percent} 100" transform="rotate(-90 10 10)"/></svg></div>${teaser}
 <div class="flex">${btn('read:'+b.id,ic('book')+(b.progress?'继续阅读':'开始阅读'),'glass pill')}${ico('info:'+b.id,'more','书籍管理','glass')}</div>
 <div class="dots">${a.length>9?(hero+1)+' / '+a.length:a.map((_,i)=>'<i class="'+(hero===i?'active':'')+'"></i>').join('')}</div>`
}
actions.rail=d=>{const n=railBooks().length;if(n<2)return;const step=pref.spines?+d:Math.sign(+d);hero=pref.spines?clamp(hero+step,0,n-1):(hero+step+n)%n;heroView(step)};
function wireRail(){
 const el=app,rail=el.querySelector('.rail');let start,step=1,frame=0,fraction=0;
 el.ontouchstart=e=>{
  start=tab===0&&folded&&e.touches.length===1?e.touches[0]:null;
  if(start)step=pref.spines?53:rail.firstElementChild.offsetWidth+26
 };
 el.ontouchmove=e=>{
  if(!start)return;const p=e.touches[0],dx=p.clientX-start.clientX;
  const dy=p.clientY-start.clientY;
  if(dy< -38&&-dy>Math.abs(dx)*1.12){if(e.cancelable)e.preventDefault();start=null;cancelAnimationFrame(frame);actions.fold();return}
  if(e.target.closest('.rail')&&Math.abs(dx)>Math.abs(dy)&&rail.children.length>1){
   fraction=pref.spines?clamp(dx/step,Math.max(-5,hero+1-railBooks().length),Math.min(5,hero)):clamp(dx/step,-1,1);
   if(!frame)frame=requestAnimationFrame(()=>{frame=0;positionBooks(rail,fraction,false)})
  }
 };
 function finish(e){
  if(!start)return;
  const p=e.changedTouches[0],dx=p.clientX-start.clientX,dy=p.clientY-start.clientY;
  start=null;cancelAnimationFrame(frame);frame=0;
  if(e.type==='touchend'&&dy< -38&&-dy>Math.abs(dx)*1.12){if(e.cancelable)e.preventDefault();actions.fold();return}
  if(e.type==='touchend'&&e.target.closest('.rail')&&Math.abs(dx)>Math.min(45,step*.21)&&Math.abs(dx)>Math.abs(dy)){
    if(e.cancelable)e.preventDefault();
    actions.rail((dx<0?1:-1)*(pref.spines?clamp(Math.round(Math.abs(dx)/step),1,5):1));
  }else positionBooks(rail,0,true)
 }
 el.ontouchend=el.ontouchcancel=finish
}
let selectingBooks=false,picked=new Set(),holdStart;
app.addEventListener('pointerdown',e=>{
 const el=e.target.closest('[data-a^="read:"]');if(!el||tab!==0||folded)return;
 holdStart=[e.clientX,e.clientY];clearTimeout(press);
 press=setTimeout(()=>{suppress=Date.now()+550;actions.bookOptions(el.dataset.a.slice(5))},475)
});
app.addEventListener('pointermove',e=>{if(holdStart&&Math.hypot(e.clientX-holdStart[0],e.clientY-holdStart[1])>10)clearTimeout(press)});
for(let ev of ['pointerup','pointercancel'])app.addEventListener(ev,()=>clearTimeout(press));
actions.bookOptions=id=>popup('manageBook',esc(bookBy(id).title),row('selectBook:'+id,'选择','check')+row('coverOptions:'+id,'换封面','image')+row('remove:'+id,'移出书架','folder')+row('deletePicked:'+id,'删除应用内副本','bin'));
actions.selectBook=id=>{picked=new Set(id?[id]:[]);selectingBooks=true;closeSheet();shelf()};
actions.selectEnd=()=>{selectingBooks=false;picked.clear();closeSheet();navigate(0)};
function togglePicked(id){if(picked.has(id))picked.delete(id);else picked.add(id);shelf()}
actions.archived=()=>popup('archive','已移出','<p class="sub">保留进度和书签，可随时恢复。</p>'+db.books.filter(b=>b.archived).map(b=>row('restoreBook:'+b.id,b.title,'book','恢复')).join(''));
actions.restoreBook=id=>{delete bookBy(id).archived;persist();actions.selectEnd()};
actions.hidePicked=()=>{if(!picked.size)return;for(const id of picked)bookBy(id).archived=true;persist();actions.selectEnd();toast('已移出，可在书架设置恢复')};
actions.deletePicked=id=>{
 if(id)picked=new Set([id]);if(!picked.size)return;
 popup('deleteCopy','删除 '+picked.size+' 本应用内副本？','<p>同时清除进度、书签和批注，无法撤销。保留外部原文件与阅读统计。</p>'+btn('dismiss','取消','secondary')+btn('confirmDelete','确认删除','primary'))
};
actions.confirmDelete=async()=>{
 if(dialog!=='deleteCopy')return;
 const before=db.books,marksBefore=db.marks;
 const removed=db.books.filter(b=>picked.has(b.id)&&!b.archived);db.marks={...db.marks};
 db.books=db.books.filter(b=>!picked.has(b.id)||b.archived);for(const b of removed)delete db.marks[b.id];
 try{persist()}catch(e){db.books=before;db.marks=marksBefore;throw e}actions.selectEnd();
 for(const b of removed){
  localStorage.removeItem('position:'+linkFile(b,'pos'));
  if(b.kind==='local')await host('discard',{key:b.id})
 }
};
app.oncontextmenu=e=>e.preventDefault();
actions.layout=()=>{closeSheet();folded=false;db.list=!db.list;persist();shelf()};

function find(){
 app.innerHTML=topbar('搜索书架',ico('nav:0','close','关闭'))+'<div class="flex"><input type="search" id="query" placeholder="书名或作者">'+btn('go','搜索','pill glass')+'</div><div id="results"></div>';
 const select=document.createElement('select');select.id='dir';select.className='glass pill';select.setAttribute('aria-label','按目录浏览');
 select.add(new Option('所有目录',''));
 for(const folder of [...new Set(db.books.map(b=>b.folder||'未分类'))].sort())select.add(new Option(folder,folder));
 $('results').before(select);select.onchange=actions.go;
 $('query').oninput=actions.go;$('query').focus();actions.go()
}
actions.go=()=>{searchPage=0;renderMatches()};
let searchPage=0;
actions.matches=d=>{searchPage+=+d;renderMatches();scrollTo(0,0)};
function renderMatches(){
 const q=norm($('query').value);
 localBooks=railBooks().filter(b=>(!$("dir").value||$("dir").value===(b.folder||"未分类"))&&norm(b.title+b.author).includes(q));
 $('results').innerHTML=localBooks.slice(searchPage*60,searchPage*60+60).map(b=>bookRow(b,'read:'+b.id,progress(b))).join('')||empty('没有匹配的本地书籍');
 $('results').innerHTML+=(searchPage?btn('matches:-1','上一组','pill glass'):'')+(localBooks.length>(searchPage+1)*60?btn('matches:1','下一组','pill glass'):'')
};
actions.add=()=>popup('add','添加书籍',row('localBook','导入本地书籍','file')+row('folder','导入文件夹','folder'));
function emptyShelf(){
 const cards=['EPUB','PDF','TXT','DOC'].map((t,i)=>
  `<div class="paperCard" style="--idx:${i};--x:${(i-1.5)*59}%;--tilt:${(i-1.5)*13}deg;--y:${i===0||i===3?12:0}px">${ic('file')}<b>${t}</b><i></i></div>`
 ).join('');
 return `<section class="firstBooks">
  <div class="paperFan" aria-hidden="true">${cards}</div>
  <h2>从第一本书开始</h2><p>选一本书，或一次导入整个文件夹</p>
  ${btn('localBook',ic('plus')+'导入本地书籍','glass pickBook')}
  ${btn('folder',ic('folder')+'导入文件夹','glass pickFolder')}
 </section>`
}
let importing=false;
async function pickBooks(batch){
 if(importing)return;
 importing=true;closeSheet();
 const fan=document.querySelector('.paperFan'),status=document.createElement('div');
 status.className='importStatus';status.setAttribute('role','status');
 status.innerHTML='<div class="glass"><i></i><b></b></div>';
 status.querySelector('b').textContent=batch?'正在扫描文件夹':'正在导入书籍';
 fan?.classList.add('gather');
 try{
  if(fan&&!matchMedia('(prefers-reduced-motion: reduce)').matches)await new Promise(resolve=>setTimeout(resolve,190));
  document.body.appendChild(status);
  const f=JSON.parse(await host('pick',{kind:batch?'folder':'book'}));
  if(!batch){
   const book=await addLocal(f);
   hero=0;navigate(0);await openBook(book);return
  }
  let added,success=0,duplicates=0,errors=f.errors;
  const known=db.books.map(b=>b.fileHash).filter(Boolean);
  for(let i=0;i<f.count;i++){
   status.querySelector('b').textContent='正在导入 '+(i+1)+' / '+f.count;
   try{
    const next=host('folderNext',{known:i===0?known:undefined,added});
    added=undefined;
    const file=JSON.parse(await next);
    if(file.duplicate){duplicates++;continue}
    added=(await addLocal(file)).fileHash;success++
   }catch(e){errors++}
  }
  if(success){hero=0;navigate(0)}
  toast(!f.count&&!errors?'没有找到支持的书籍':`导入 ${success} 本 · 重复 ${duplicates} 本 · 失败 ${errors} 项`)
 }finally{importing=false;status.remove();fan?.classList.remove('gather')}
}
actions.localBook=()=>pickBooks(false);
actions.folder=()=>pickBooks(true);
async function addLocal(f){
 try{
  const result=f.chapters?f:parseBook(f);
  let autoPhoto=f.autoPhoto;
  if(f.images?.length||result.embedded||f.wordSize){
   autoPhoto=await host('finishImport',{key:f.id,covers:result.covers,embedded:result.embedded,imageOnly:result.imageOnly,inlineImages:result.inlineImages});
   if(result.imageOnly){
    f.fixed=true;result.chapters=f.images.map((_,i)=>({title:'第 '+(i+1)+' 页'}))
   }
  }
  const b={title:result.title||f.name.replace(/\.[^.]+$/,''),author:result.author||'本地书籍',id:f.id||uid(),art:2,kind:'local',autoPhoto,pdf:f.fixed?!!f.pdf:undefined,fixed:!!f.fixed};
  await save(linkFile(b,'toc.json'),JSON.stringify(result.chapters));
  pageEstimate(b,result.chapters);b.folder=f.folder;b.fileHash=f.fileHash;
  db.books.unshift(b);
  try{persist()}catch(e){db.books.shift();throw e}
  return b
 }catch(e){if(f.id)await host('discard',{key:f.id});throw e}
};
function bookPage(key,b,content,actionsHTML){
 const heading=esc(b.title),by=esc(b.author);
 const body='<div class="bookScroll"><div class="landscape"><div id="preview">'+cover(b)+'</div></div>'+
 '<h2>'+heading+'</h2><p id="byline">'+by+'</p><div class="bookContent">'+content+'</div></div>';
 dialog=key;meter();$('toast').hidden=true;
 sheet.className='bookPage';sheet.innerHTML=body+'<div class="bookActions">'+actionsHTML+'</div>'+ico('dismiss','close','关闭详情','glass closePage');
 overlay.hidden=false;document.body.style.overflow='hidden';sheet.scrollTop=0
}
const bookButton=(id,label,icon,primary=false)=>btn(id,ic(icon)+label,primary?'primary':'glass pill');
function savedPage(b,reading){
 let body='<div class="flex space meta"><span>'+ic('book')+progress(b)+'</span><span>'+ic('mark')+(db.marks[b.id]?.length||0)+' 个书签</span></div>';
 body+=awardDetails(b);
 if(!reading)body+=row('bookOptions:'+b.id,'选择、移出或删除','more');
 const left=bookButton('coverOptions:'+b.id,b.photo||b.autoPhoto?'更换封面':'添加封面','image');
 const right=reading?bookButton('dismiss','返回阅读','book',true):bookButton('read:'+b.id,b.progress?'继续阅读':'开始阅读','book',true);
 bookPage(reading?'bookDetails':'info',b,body,left+right);
 sheet.dataset.id=b.id
}
actions.coverOptions=id=>popup('cover','更换封面',
 row('photo:'+id,'从相册选取','image')+
 row('photo:'+id+':file','从文件中选取','file')+(bookBy(id).photo?row('restore:'+id,'恢复原封面'):''));
function info(id){const b=bookBy(id);if(b)savedPage(b,false)}
actions.info=info;
function applyCover(b,key){
 if(key)b.photo=key;else delete b.photo;
 persist();closeSheet();
 if(!current)navigate(0);
 savedPage(b,!!current);toast(key?'封面已更新':'已恢复原封面')
}
actions.photo=async(id,format='album')=>{
 const b=bookBy(id),button=sheet.querySelector('[data-a^="photo:"]');
 const key=await host('pick',{kind:'book'+uid()+'.jpg',format});
 if(key&&button?.isConnected&&dialog==='cover'&&b===bookBy(id))applyCover(b,key)
};
actions.restore=id=>applyCover(bookBy(id),null);
actions.remove=id=>{picked=new Set([id]);actions.hidePicked()};
const dateID=d=>[d.getFullYear(),d.getMonth()+1,d.getDate()].join('-');
function duration(ms){let min=Math.floor(ms/60000);return min>59?Math.floor(min/60)+' 小时 '+min%60+' 分钟':min?min+' 分钟':Math.floor(ms/1000)+' 秒'}
function statistics(){
 restorePaperSizes();
 const lastScroll=$('heatGrid')?.scrollLeft;
 let t=new Date();t.setHours(12,0,0,0);t.setDate(t.getDate()-(t.getDay()+6)%7+week*7);
 const all=Object.values(db.days),sum=d=>Object.values(d||{}).reduce((a,v)=>a+v.ms,0);
 let days=Array.from({length:7},(_,i)=>{let x=new Date(t);x.setDate(x.getDate()+i);let id=dateID(x);return {id,date:x.getDate(),label:x.getMonth()+1+'月'+x.getDate()+'日',ms:sum(db.days[id])}});
 let max=Math.max(...days.map(d=>d.ms),1),books={},time=0;
 for(let d of days.filter(d=>!dayFilter||d.id===dayFilter)){time+=d.ms;for(let [id,item] of Object.entries(db.days[d.id]||{})){if(!books[id])books[id]={...item,ms:0};books[id].ms+=item.ms}}
 let period=dayFilter?days.find(x=>x.id===dayFilter)?.label||dayFilter:week===0?'本周':days[0].label+' 至 '+days[6].label;
 app.innerHTML=topbar('阅读统计',btn('notebook','批注 · '+db.books.reduce((n,b)=>n+inkFor(b).length,0),'pill glass')+(week||dayFilter?btn('week:0','本周','chip'):''))+stackInfo()+`<div class="block" id="chart"><div class="flex space">${ico('week:-1','back','上一周')}<b>${period}</b>${week<0?ico('week:1','next','下一周'):'<span style="width:44px"></span>'}</div><div class="numbers">${duration(time)}</div><small>读过 ${Object.keys(books).length} 本书</small><div class="chart">${days.map((d,i)=>btn('day:'+d.id,`<span>${d.ms>=60000?Math.floor(d.ms/60000)+'分':d.ms?Math.floor(d.ms/1000)+'秒':''}</span><i style="height:${104*d.ms/max}px"></i>${'一二三四五六日'[i]}`,' '+(d.id===(dayFilter||dateID(new Date()))?'on':''))).join('')}</div></div><div class="block flex space"><div><small>累计阅读</small><h2>${duration(all.reduce((a,d)=>a+sum(d),0))}</h2></div><div><small>阅读天数</small><h2>${all.length} 天</h2></div></div>`+heatmap(sum)+section('读过的书')+
 (Object.entries(books).sort((a,b)=>b[1].ms-a[1].ms).map(([k,v])=>bookRow(bookBy(k)||v,'read:'+k,duration(v.ms))).join('')||empty('翻开一本书，开始记录阅读时光'));
 const grid=$('heatGrid');grid.scrollLeft=lastScroll??grid.scrollWidth;
 swipe($('chart'),d=>actions.week(d))
}
actions.week=d=>{week=+d?Math.min(0,week+Number(d)):0;dayFilter='';statistics()};
actions.day=d=>{dayFilter=dayFilter===d?'':d;statistics()};
function readingDetail(){if(current)savedPage(current,true)}
actions.bookDetails=readingDetail;

let paperScan;
async function restorePaperSizes(){
 if(paperScan)return paperScan;
 const todo=db.books.filter(b=>!(b.paperPages>0)&&(readFraction(b)>0||b.chapter>0));
 if(!todo.length)return;
 paperScan=(async()=>{
  let changed=false;
  for(const b of todo){
   const key=linkFile(b,'toc.json');
   try{
    const toc=JSON.parse(await readLocal(key));
    if(!toc?.length)continue;
    if(!db.books.includes(b)||linkFile(b,'toc.json')!==key)continue;
    pageEstimate(b,toc);
    changed=true
   }catch{}
  }
  if(changed){
   persist();
   const card=app.querySelector('.stackCard');
   if(card)card.outerHTML=stackInfo();
   if(dialog==='stack')actions.stack()
  }
 })().finally(()=>{paperScan=null});
 return paperScan
}
function pageEstimate(b,chapters,sample=0){
 if(!chapters.length)return;
 b.peakRead=clamp(Math.max(b.progress||0,b.peakRead||0,(b.chapter||0)/chapters.length),0,1);
 if(b.fixed){b.paperPages=chapters.length;return}
 const chars=chapters.reduce((s,c)=>s+(c.text?.length||Math.round((Number(c.length)||0)/3)),0);
 if(chars)b.paperPages=Math.ceil(chars/600)
}
const readFraction=b=>clamp(Math.max(b.progress||0,b.peakRead||0),0,1);
function stackInfo(){
 const books=db.books.filter(b=>readFraction(b)>0&&b.paperPages>0);
 const pages=books.reduce((sum,b)=>sum+b.paperPages*clamp(readFraction(b),0,1),0);
 const mm=pages*.05;
 const stack=books.slice(0,10).reverse().map((b,i)=>{
  const h=Math.max(4,Math.min(20,4+Math.log1p(b.paperPages*readFraction(b))*1.9));
  return '<i style="height:'+h+'px;width:'+(83+i%3*7)+'%;background:'+['#385b68','#ae7953','#898676','#303f59','#849a96'][i%5]+'"></i>'
 }).join('');
 return btn('stack','<div><small>累计阅读高度</small><h2>'+(mm>0&&mm<.1?'＜0.1 mm':mm<10?mm.toFixed(1)+' mm':(mm/10).toFixed(1)+' cm')+'</h2><small>约 '+(pages>0&&pages<1?'不足 1':Math.round(pages).toLocaleString())+' 页 · '+books.length+' 本</small></div><div class="spines">'+stack+'</div>','stackCard glass wide')
}
actions.stack=()=>{
 const books=db.books.filter(b=>readFraction(b)>0&&b.paperPages>0).sort((a,b)=>readFraction(b)*b.paperPages-readFraction(a)*a.paperPages);
 popup('stack','阅读高度','<p class="sub">按最远进度估算，每面约 600 字，每张双面纸厚 0.1 毫米。分段文本按字节估算，图文固定页按页数计。跳章会影响估算，不含封面。可读取本地目录的旧书自动补算。</p>'+books.map(b=>bookRow(b,'read:'+b.id,duration(Object.values(db.days).reduce((n,d)=>n+(d[b.id]?.ms||0),0))+' · '+inkFor(b).length+' 条批注 · 已读约 '+(b.paperPages*readFraction(b)*.05).toFixed(1)+' mm · 全书约 '+(b.paperPages*.05).toFixed(1)+' mm')).join(''))
}

appTheme(); installFonts(); navigate(0)
