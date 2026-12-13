'use strict';
let awardId='',awardDraft;
function awardGroups(){
 return db.awards??(db.awards=[{id:'overall',name:'总榜',limit:3,entries:{}}])
}
function chosenGroup(){return awardGroups().find(g=>g.id===awardId)||awardGroups()[0]}
function prizeSnapshot(b){
 return {id:b.id,title:b.title,author:b.author||'',art:b.art||4,photo:b.photo||b.autoPhoto}
}
function awardMedal(n){
 if(n>3)return '<span class="medal">'+n+'</span>';
 const leaf='<path d="M28 44Q2 36 12 9" fill="none" stroke="currentColor" stroke-width="1.2"/>'+
  [[12,10,24],[10,16,-28],[9,23,-43],[11,30,-54],[15,36,-71],[21,41,-82],[12,17,52],[11,23,38],[13,29,28],[17,35,9],[22,39,-10]].map(([x,y,r])=>'<path transform="translate('+x+' '+y+') rotate('+r+')" d="M0 1Q-4-3 0-9Q4-3 0 1"/>').join('');
 return '<span class="medal medal'+n+'"><svg aria-hidden="true" viewBox="0 0 64 50">'+leaf+'<g transform="translate(64) scale(-1 1)">'+leaf+'</g></svg>'+n+'</span>'
}
function awardArt(item,w){
 const live=db.books.find(b=>b.id===item.id);
 return cover(live||item,w)
}
function awardCard(g,n){
 const item=g.entries[n];
 const content=item?awardArt(item,n===1?72:53)+'<div class="grow"><h3>'+esc(item.title)+'</h3><small>'+esc(item.author||'作者未知')+'</small></div>'+ic('edit'):
  '<div class="grow sub">选择获奖书籍</div>'+ic('plus');
 const top=btn('awardSlot:'+n,awardMedal(n)+content,'awardHead');
 const citation=item?'<div class="awardWords"><div class="flex space"><small>颁奖词</small>'+(g.limit>1?btn('movePrize:'+n,'调整名次','smallMove'):'')+'</div>'+btn('awardSlot:'+n,esc(item.citation||'写下获奖理由…'),'awardQuote')+'</div>':'';
 return '<div class="prizeCard glass '+(n<4?'rank'+n:'ordinary')+'" >'+top+citation+'</div>'
}
function awards(){
 const groups=awardGroups(),g=chosenGroup();
 document.body.classList.add('awards');
 app.innerHTML=topbar('奖项',ico('awardGroup','plus','新增奖项','glass'))+
 (g?'<div class="awardTabs">'+groups.map((v,i)=>btn('awardTab:'+i,esc(v.name),'pill glass'+(g===v?' chosen':''))).join('')+'</div>'+
 '<div class="flex space"><small>'+Object.keys(g.entries).length+' / '+g.limit+' 席</small>'+btn('awardGroup:edit','管理分组','smallMove')+'</div>'+
 Array.from({length:g.limit},(_,i)=>awardCard(g,i+1)).join(''):
 empty('创建一份榜单，写下你想颁给每本书的奖。')+btn('awardGroup','新增奖项','primary wide'));
 app.querySelector('.awardTabs .chosen')?.scrollIntoView({block:'nearest',inline:'center'})
}
actions.awardTab=i=>{awardId=awardGroups()[+i].id;awards()};
function saveAwards(){persist();closeSheet();awards();awardDraft=null}
actions.awardGroup=edit=>{
 const g=edit?chosenGroup():null;
 popup('awardGroup',g?'编辑分组':'新增奖项','<div class="awardForm"><label>奖项名称<input id="awardName" maxlength="50" placeholder="如仙侠榜、年度总奖" value="'+esc(g?.name||'')+'"></label>'+
 '<label class="flex space">名额<select id="awardLimit">'+Array.from({length:10},(_,i)=>'<option value="'+(i+1)+'" '+(i+1===(g?.limit||3)?'selected':'')+'>'+(i+1)+' 席</option>').join('')+'</select></label>'+
 btn('saveGroup:'+(g?'edit':''),'保存','primary wide')+(g?btn('deleteGroup','删除分组','danger wide'):'')+'</div>')
};
actions.saveGroup=edit=>{
 const g=edit?chosenGroup():{id:uid(),entries:{}};
 const name=$('awardName').value.trim(),limit=+$('awardLimit').value;
 if(!name||awardGroups().some(v=>v!==g&&v.name===name))return toast(name?'名称已使用，请换一个名称':'请填写奖项名称');
 if(Object.keys(g.entries).some(n=>+n>limit))return toast('请先移走或清空超出名额的获奖书籍');
 Object.assign(g,{name,limit});if(!edit)awardGroups().push(g);
 awardId=g.id;saveAwards();scrollTo(0,0)
};
actions.deleteGroup=()=>popup('deleteGroup','删除分组和全部颁奖词？',btn('confirmGroup','确认删除','primary wide'));
actions.confirmGroup=()=>{const g=chosenGroup();db.awards=awardGroups().filter(x=>x!==g);awardId='';saveAwards()};
actions.movePrize=n=>{
 const g=chosenGroup();
 popup('movePrize','调整名次','<p class="sub">已占用的名次会交换，颁奖词随书移动。</p>'+
 Array.from({length:g.limit},(_,i)=>i+1===+n?'':row('swapPrize:'+n+':'+(i+1),'第 '+(i+1)+' 名　'+(g.entries[i+1]?.title||'空缺'))).join(''))
};
actions.swapPrize=(a,b)=>{
 const slots=chosenGroup().entries,old=slots[a];
 if(slots[b])slots[a]=slots[b];else delete slots[a];
 slots[b]=old;saveAwards()
};
actions.awardSlot=n=>{
 const g=chosenGroup(),item=g.entries[n];
 awardDraft={g,n,item,scope:0,results:[],};
 popup('awardSlot',esc(g.name)+' · 第 '+n+' 名','<div class="awardForm"><div id="awardSelected"></div>'+
 '<label id="awardText">颁奖词与获奖理由<textarea rows="4" id="awardCitation" placeholder="为什么把这个奖颁给它？">'+esc(item?.citation||'')+'</textarea></label>'+
 btn('savePrize','保存','primary wide')+'<div class="optionTabs">'+['书架','读过'].map((t,i)=>btn('prizeScope:'+i,t,'pill glass')).join('')+'</div>'+
 '<div class="flex"><input type="search" class="grow" id="prizeQuery" placeholder="筛选书名或作者">'+'</div>'+
 '<div id="prizeList"></div>'+(item?btn('clearPrize','清空此名次','danger wide'):'')+'</div>');
 $('prizeQuery').oninput=()=>{showLocalPrizes()};
 showSelected();actions.prizeScope(0)
};
function showSelected(){
 const {item,n}=awardDraft;
 $('awardSelected').innerHTML=item?'<div class="awardHead">'+awardArt(item,55)+'<div class="grow"><h3>'+esc(item.title)+'</h3><small>'+esc(item.author)+'</small></div>'+awardMedal(+n)+'</div>':'';
 $('awardText').hidden=sheet.querySelector('[data-a="savePrize"]').hidden=!item
}
actions.prizeScope=i=>{
 const d=awardDraft;d.scope=+i;d.results=[];
 sheet.querySelectorAll('.optionTabs button').forEach((el,n)=>el.classList.toggle('chosen',n===+i));
 $('prizeQuery').value='';showLocalPrizes()
};
function showLocalPrizes(){
 const q=norm($('prizeQuery').value),items=new Map();
 if(awardDraft.scope===1){
  for(const day of Object.values(db.days).reverse())for(const [id,b] of Object.entries(day))
   if(!items.has(id))items.set(id,prizeSnapshot(bookBy(id)||{id,...b}))
 }
 for(const b of db.books)if(!awardDraft.scope||b.progress||b.offset)items.set(b.id,prizeSnapshot(b));
 awardDraft.results=[...items.values()].filter(b=>norm(b.title+b.author).includes(q));
 $('prizeList').innerHTML=awardDraft.results.map((b,i)=>bookRow(b,'pickPrize:'+i,'')).join('')||'<p class="sub">这里还没有匹配的书籍</p>'
}
actions.pickPrize=i=>{
 const d=awardDraft,b=d.results[+i];
 if(!b)return;
 if(!d.item||d.item.id!==b.id)$('awardCitation').value=d.g.entries[d.n]?.id===b.id?d.g.entries[d.n].citation:'';
 d.item=b;showSelected();sheet.scrollTop=0
};
actions.savePrize=async()=>{
 const d=awardDraft,b=d.item;
 if(!b)return;
 if(Object.entries(d.g.entries).some(([n,item])=>n!==d.n&&(item.id===b.id||norm(item.title)===norm(b.title)&&norm(item.author)===norm(b.author))))return toast('本组已有这本书，请在榜单上调整名次');
 const saved={...b,citation:$('awardCitation').value.trim()};
 d.g.entries[d.n]=saved;saveAwards();
};
actions.clearPrize=()=>popup('clearPrize','清空此名次和颁奖词？',btn('confirmClear','清空','primary wide'));
actions.confirmClear=()=>{delete awardDraft.g.entries[awardDraft.n];saveAwards()};

function bookHonors(b){
 const matches=[];
 for(const g of db.awards||[]){
  for(const [rank,item] of Object.entries(g.entries)){
   if(item.id===b.id||(norm(item.title)===norm(b.title)&&norm(item.author)===norm(b.author))){
    matches.push({...item,rank:+rank,name:g.name});break
   }
  }
 }
 return matches.sort((a,b)=>a.rank-b.rank)
}
function awardBadge(b){
 const first=bookHonors(b)[0];
 return first?'<span class="prizeBadge medal'+first.rank+'" aria-label="'+esc(first.name+' 第'+first.rank+'名')+'">'+ic('trophy')+'</span>':''
}
function awardTeaser(b){
 const all=bookHonors(b),first=all[0];
 if(!first)return '';
 const text=first.citation?.trim();
 const quote=text?'<span class="honorQuote">“<span class="cut">'+esc(text)+'</span>”</span>':'';
 const rank='<span class="honorRank"><span class="medal'+first.rank+'">'+ic('trophy')+'</span><b class="cut">'+esc(first.name)+'</b><span>第'+first.rank+'名</span>'+(all.length>1?'<span>+'+(all.length-1)+'</span>':'')+'</span>';
 return btn('info:'+b.id,rank+quote,'honorTeaser')
}
function awardDetails(b){
 return bookHonors(b).map(item=>'<div class="honorDetail"><div class="flex"><span class="medal'+item.rank+'">'+ic('trophy')+'</span><b class="grow">'+esc(item.name)+'</b>第 '+item.rank+' 名</div>'+(item.citation?'<p>'+esc(item.citation)+'</p>':'')+'</div>').join('')
}
function heatLevel(ms){return !ms?0:ms<600000?1:ms<1800000?2:ms<3600000?3:4}
function heatmap(sum){
 const today=new Date();today.setHours(12,0,0,0);
 const offset=(today.getDay()+6)%7;
 let cols='',count=0,detail='';
 for(let w=-52;w<=0;w++){
  let cells='',month='';
  for(let n=0;n<7;n++){
   const delta=w*7-offset+n,date=new Date(today);date.setDate(today.getDate()+delta);
   if(n===0&&date.getDate()<=7)month=(date.getMonth()+1)+'月';
   if(delta< -364||delta>0){cells+='<i></i>';continue}
   const key=dateID(date),ms=sum(db.days[key]),label=(date.getMonth()+1)+'月'+date.getDate()+'日 · '+duration(ms);
   if(ms>0)count++;if(key===dayFilter)detail=label;
   cells+=btn('heatDay:'+w+':'+key,'<i class="level'+heatLevel(ms)+'"></i>',key===dayFilter?'chosen':'',label)
  }
  cols+='<div><small>'+month+'</small>'+cells+'</div>'
 }
 return '<section class="block glass heat"><div class="flex space"><h3>阅读热力图</h3><small>近一年 · '+count+' 天</small></div><div class="heatBody"><div class="weekLabel">一<br><br>三<br><br>五<br><br>日</div><div id="heatGrid">'+cols+'</div></div>'+
 '<div class="heatLegend"><span class="grow">'+(detail||'左右滑动查看')+'</span>少'+[0,1,2,3,4].map(i=>'<i class="level'+i+'"></i>').join('')+'多</div></section>'
}
actions.heatDay=(w,id)=>{week=+w;actions.day(id)};
