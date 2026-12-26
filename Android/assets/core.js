'use strict';
const $=q=>document.getElementById(q),app=$('app'),dock=$('dock'),overlay=$('overlay'),sheet=$('sheet'),reader=$('reader'),menu=$('menu');
const paths={
 contents:'M6.5 2.5h11q3 0 3 3v13q0 3-3 3h-11q-3 0-3-3v-13q0-3 3-3ZM13 2.5v7l2.25-1.6 2.25 1.6v-7M7 8h2.6M7 12.5h9.6M7 16.7h6.7',
 trophy:'M6 3h12v5a6 6 0 0 1-12 0zM6 5H3v2a5 5 0 0 0 5 5M18 5h3v2a5 5 0 0 1-5 5M12 14v5M8 21h8',
 edit:'M4 20l4-1L21 6l-3-3L5 16zM15 6l3 3',
 listen:'M3 14v-2a9 9 0 0 1 18 0v2M3 13h4v8H5q-2 0-2-2zM21 13h-4v8h2q2 0 2-2z',
 instant:'M6 2h12q2 0 2 2v16q0 2-2 2H6q-2 0-2-2V4q0-2 2-2M9 18h6',
 smooth:'M7 11V6q0-2 2-2h10q2 0 2 2v14q0 2-2 2H9q-2 0-2-2v-1M2 14h13m-3-3 3 3-3 3M3 17V4q0-2 2-2h11',
 curl:'M12 22H6q-2 0-2-2V4q0-2 2-2h12q2 0 2 2v10q-2 5-8 8q2-9 8-8',
 vertical:'M6 6l6-4 6 4M5 10h14M5 14h14M6 18l6 4 6-4',
 shelf:'M4 3h4v18H4zM10 3h3v18h-3zM15 4l3-1 4 17-3 1z',
 search:'M17 17l4 4M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0',
 stats:'M4 20V10h3v10zM11 20V4h3v16zM18 20v-7h3v7z',
 minus:'M5 12h14',plus:'M12 5v14M5 12h14',close:'M6 6l12 12M6 18L18 6',back:'M15 5l-7 7 7 7',next:'M9 5l7 7-7 7',
 list:'M4 5h1m4 0h11M4 12h1m4 0h11M4 19h1m4 0h11',
 grid:'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h6v6h-6z',
 book:'M12 6Q7 3 2 5v14q5-2 10 1 5-3 10-1V5q-5-2-10 1v14',
 mark:'M6 4q0-1 1-1h10q1 0 1 1v17l-6-4-6 4z',moon:'M20 15A9 9 0 0 1 9 3a9 9 0 1 0 11 12z',
 sun:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1 1m14 14 1 1M4 20l1-1M19 5l1-1',
 font:'M2 19L8 5l6 14M4 14h8m3 0q6-4 6 1v4m0-3q-7 0-5 3 2 1 5-1',
 check:'M4 12l5 5L20 6',download:'M12 3v12M7 10l5 5 5-5M4 16v5h16v-5',
 clock:'M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 6v6l4 2',image:'M3 4h18v16H3zM4 16l6-6 5 5 2-2 4 4M16 8h.2',
 folder:'M2 6a2 2 0 0 1 2-2h5l3 3h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2zM2 10h20',
 file:'M6 2h8l5 5v15H6zM14 2v6h5M9 12h7m-7 4h5',link:'M9 15l6-6M8 10l-3 3a4 4 0 0 0 6 6l3-3m2-2 3-3a4 4 0 0 0-6-6l-3 3',
 swap:'M3 8h17l-4-4M21 16H4l4 4',bin:'M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7'
};
const ic=n=>`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${n==='more'?3.5:1.75}" stroke-linecap="round" stroke-linejoin="round">${n==='more'?'<circle cx="5" cy="12" r="1.5" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.5" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.5" fill="currentColor" stroke="none"/>':'<path d="'+paths[n]+'"/>'}</svg>`;
const esc=t=>String(t??'').replace(/[&<>"']/g,x=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x]));
const btn=(a,label,cls='',title='')=>`<button type="button" data-a="${esc(a)}" class="${cls}" ${title?'aria-label="'+esc(title)+'"':''}>${label}</button>`;
const ico=(a,n,t,cls='')=>btn(a,ic(n),'icon '+cls,t);
const row=(a,t,n='',extra='')=>btn(a,`<span class="flex">${n?ic(n):''}${esc(t)}</span>${extra||ic('next')}`,'line');
const empty=t=>`<div class="empty">${ic('book')}${esc(t)}</div>`;
const topbar=(t,x='')=>`<div class="top"><h1>${t}</h1><div class="flex">${x}</div></div>`;
const section=(t,x='')=>`<div class="section"><h2>${t}</h2>${x}</div>`;
const uid=()=>Date.now().toString(36)+Math.random().toString(36).slice(2,8);
const clamp=(n,a,b)=>Math.min(b,Math.max(a,n)),sleep=ms=>new Promise(r=>setTimeout(r,ms));
let serial=Math.floor(Math.random()*0x40000000),waiting=new Map(),toastTimer,tab=0,dialog='',current=null,active=true;
const actions={};
function host(op,o={}){return new Promise((resolve,reject)=>{let id=++serial;waiting.set(id,{resolve,reject});ReaderHost.call(id,op,JSON.stringify(o))})}
async function receive(id,text,error,large){
 const cb=waiting.get(id);if(!cb)return;waiting.delete(id);
 try{if(error)throw Error(error);if(large)text=await file('reply/'+id);cb.resolve(text)}catch(e){cb.reject(e)}
}
async function file(path){let r=await fetch(path,{cache:'no-store'});if(!r.ok)throw Error('未找到本地文件');return r.text()}
const save=(key,value)=>host('write',{key,value}), readLocal=key=>file('data/'+key).catch(()=>null);
function toast(t){if(!t||t==='cancel')return;clearTimeout(toastTimer);$('toast').textContent=t;$('toast').hidden=false;toastTimer=setTimeout(()=>$('toast').hidden=true,2500)}
function handle(e){toast(e.message||String(e));console.warn(e.message)}
function clearPen(){
 overlay.classList.remove('marking');sheet.classList.remove('penFloat');overlay.querySelector('#penRange')?.remove()
}
function popup(key,title,html,extra=''){
 reader.classList.toggle('sheetOpen',!!current);
 clearPen();sheet.querySelector('.prefsNav')?.cleanup?.();sheet.onscroll=null;sheet.classList.remove('bookPage','readerPrefs','tocSheet','hasRail');$('toast').hidden=true;dialog=key;sheet.classList.toggle('shelfActions',key==='more');meter();sheet.innerHTML=`<div class="sticky"><div class="flex space"><h2>${title}</h2>${ico('dismiss','close','关闭','secondary')}</div>${extra}</div>${html}`;
 sheet.scrollTop=0;overlay.hidden=false;document.body.style.overflow='hidden'
}
function closeSheet(){clearPen();sheet.querySelector('.prefsNav')?.cleanup?.();reader.classList.remove('sheetOpen');dialog='';overlay.hidden=true;sheet.innerHTML='';if(!current)document.body.style.overflow='';else if(!menu.hidden&&ready)showMenu(false);meter()}
function backPress(){if(importing)return true;if(dialog==='settings'&&prefDetail){actions.prefPage();return true}if(dialog){closeSheet();return true}if(current){if(!menu.hidden)showMenu(false);else exitBook();return true}if(tab!==0){navigate(0);return true}return false}
actions.dismiss=closeSheet;
overlay.addEventListener('click',e=>{if(e.target===overlay)closeSheet()});
document.addEventListener('click',async e=>{
 let el=e.target.closest('button[data-a]');if(!el)return;let [name,...args]=el.dataset.a.split(':');
 try{if(actions[name])await actions[name](...args)}catch(ex){
  if((name==='wall'||name==='wallToggle'||name==='photo')&&!el.isConnected)return;
  handle(ex)
 }
});
const defaults={pageInfo:'322022',indent:2,bottom:34,autoSeconds:30,oled:false,gray:39,simplify:false,upright:false,font:0,weight:0,size:19,spacing:8,paragraphGap:9,track:.5,edge:22,theme:0,opacity:24,wall:false,pinned:false,hideStatus:false,extendCutout:true,volume:false,bothNext:false,turnStyle:"smooth"};
const snapshot=ReaderHost.largeLibrary?.();
let largeLibrary=!!snapshot;
const db=JSON.parse(snapshot||localStorage.getItem('library')||'null')||{books:[],marks:{},days:{},prefs:{...defaults},list:false};
db.books=db.books.filter(b=>b.kind==='local');
delete db.history;
for(const group of db.awards||[])for(const item of Object.values(group.entries)){
 delete item.url;
 if(String(item.id).includes('://'))item.id=uid()
}
if(!db.systemFontOnly){
 db.prefs.font=Math.max(0,(db.prefs.font||0)-1);
 db.systemFontOnly=true
}
const pref=db.prefs;
function persist(){
 const value=JSON.stringify(db);
 if(!largeLibrary){
  try{localStorage.setItem('library',value);return}
  catch(error){if(!ReaderHost.saveLargeLibrary)throw error}
 }
 if(!ReaderHost.saveLargeLibrary(value))throw Error('书架保存失败，请检查剩余存储空间');
 largeLibrary=true;
 localStorage.removeItem('library')
}
for(const [key,value] of Object.entries(defaults))if(pref[key]===undefined)pref[key]=value;
if(pref.weight===undefined)pref.weight=0;
if(pref.paragraphGap===undefined)pref.paragraphGap=defaults.paragraphGap;
if(pref.extendCutout===undefined)pref.extendCutout=true;
const bookBy=id=>db.books.find(b=>b.id===id)||(current?.id===id?current:null);
const linkFile=(b,suffix)=>'b'+b.id+'_'+(b.ed||0)+'_'+suffix;
const localImg=k=>'data/'+k;
function cover(b,w=0){
 const art=b.art||1;
 const url=b.photo||b.autoPhoto;
 return `<div class="cover art${art}" style="${w?'width:'+w+'px;':''}${art<7?'background-image:url(art/print'+art+'.png)':''}">
 <em class="${[1,3,6].includes(art)&&b.title.length<7?'vert':''}">${esc(b.title)}</em>${url?'<img loading="lazy" decoding="async" alt="" src="'+esc(localImg(url))+'">':''}</div>`
}
function bookRow(b,a,hint='',more=''){
 return `<div class="flex">${btn(a,cover(b)+(tab===0&&db.list&&!dialog?awardBadge(b):'')+`<div class="grow"><h3 class="cut">${esc(b.title)}</h3><div class="sub cut">${esc(b.author||'未知作者')}</div><small>${esc(hint)}</small></div>`,'rowbook grow')}${more}</div>`
}
function swipe(el,fn){let p;el.addEventListener('touchstart',e=>{let t=e.touches[0];p=[t.clientX,t.clientY]},{passive:true});el.addEventListener('touchend',e=>{if(!p)return;let t=e.changedTouches[0],dx=t.clientX-p[0],dy=t.clientY-p[1];p=null;if(Math.abs(dx)>45&&Math.abs(dx)>Math.abs(dy)*1.4){if(e.cancelable)e.preventDefault();fn(dx<0?1:-1)}},{passive:false})}
// Keep the typeset cover when an imported image is missing or cannot be decoded.
document.addEventListener('error',e=>{if(e.target.matches?.('.cover img'))e.target.remove()},true);

