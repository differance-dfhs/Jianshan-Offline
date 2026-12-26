const {chromium}=require("playwright"),fs=require("fs"),assert=require("assert"),path=require("path");
const out=fs.mkdtempSync(path.join(require('os').tmpdir(),'jianshan-qa-')),pack=out+"/assets";
require('child_process').execFileSync('unzip',['-q','build/Jianshan.apk','assets/*','-d',out]);
console.log('Testing packaged assets in',out);
(async()=>{
 let b=await chromium.launch({headless:true}),p=await b.newPage({viewport:{width:393,height:818},isMobile:true,hasTouch:true,deviceScaleFactor:1});
 p.setDefaultTimeout(20000);
 const errors=[],files={};
 p.on("pageerror",e=>{console.error(e);errors.push(e.message)});
 p.on("console",m=>{if(m.type()==="warning")console.warn(m.text().slice(0,160))});
 try{
 await p.route("**/*",async route=>{
 let u=new URL(route.request().url()),key=u.pathname.slice(1);
 if(u.hostname!=="appassets.androidplatform.net"){errors.push("Attempted external request");return route.abort()}
 if(key.startsWith("page/"))return route.fulfill({path:pack+"/art/print2.png"});
 if(key.startsWith('data/'))return route.fulfill({status:files[key.slice(5)]?200:404,body:files[key.slice(5)]||""});
 let file=pack+'/'+key;
 if(!fs.existsSync(file))return route.fulfill({status:404});
 return route.fulfill({path:file})
 });
 await p.exposeFunction('port',async(op,raw)=>{
 let o=JSON.parse(raw);
 if(op==='write'){files[o.key]=o.value;return ''}
 if(op==='folderNext'){
  if(o.known)return JSON.stringify(o.known.includes('h1')?{duplicate:true}:{name:'同名.txt',fileHash:'h1',text:'山有木兮。'});
  if(o.added)return JSON.stringify({duplicate:true});
  throw Error('invalid book')
 }
 if(op==='pick'){if(o.kind==='folder')return JSON.stringify({count:3,errors:0});if(o.kind==='book')return JSON.stringify({name:'长卷.txt',text:'第一章 晨\n'+'南山有云。\n'.repeat(110)+'第二章 暮\n'+'青山苍苍。\n'.repeat(60)});
 if(o.kind.endsWith('.jpg')){files[o.kind]=fs.readFileSync(pack+'/art/print2.png');return o.kind}}
 if(op==='get'||op==='search'||op==='cover'){errors.push('Unexpected network request');throw Error('Offline test')}
 return ''
 });
 await p.addInitScript(()=>window.ReaderHost={battery:()=>82,theme:()=>{},call:(id,op,raw)=>window.port(op,raw).then(t=>window.receive(id,t,null,false)).catch(e=>window.receive(id,'',e.message,false))});
 const url="https://appassets.androidplatform.net/index.html";
 await p.goto(url);const wait=ms=>p.waitForTimeout(ms);
 const tap=async a=>{await p.locator('[data-a="'+a+'"]:visible').first().tap();await wait(130)};
 async function snap(n){await p.evaluate(()=>document.fonts.ready);await wait(250);await p.screenshot({path:out+'/'+n+'.png'})}
 await p.waitForSelector('[data-a="add"]');
 assert(await p.evaluate(()=>!db.books.length&&!Object.keys(db.days).length&&!Object.keys(db.marks).length));
 assert(await p.locator(".island button").evaluateAll(items=>items.length===2&&items[0].offsetTop===items[1].offsetTop));
 await wait(600);await snap("shelf");
 await tap("nav:2");await snap("empty-stats");await tap("nav:0");
 await tap("nav:1");assert.equal(await p.locator("#results").innerText(),"没有匹配的本地书籍");await tap("nav:0");
 await tap("localBook");await p.waitForSelector('#pages p');await p.waitForFunction(()=>ready);
 const imported=await p.evaluate(()=>current.id);
 await p.touchscreen.tap(180,330);await tap("exit");await p.waitForSelector('.rail');
 assert.equal(await p.locator('nav button').count(),3);
 await tap("more");await tap("skin");await tap("mode:night");await p.reload();await p.waitForSelector('.rail');
 assert(await p.evaluate(()=>pref.mode==='night'&&document.body.classList.contains('night')));await snap('shelf-night');
 await tap("info:"+imported);await snap("shelf-detail-night");await tap("dismiss");
 await tap("read:"+imported);await p.waitForSelector('#pages p');await p.waitForFunction(()=>ready);assert(await p.evaluate(()=>pref.theme===4));await p.touchscreen.tap(180,330);await tap('exit');
 assert(await p.evaluate(()=>document.body.classList.contains('night')));
 await tap("more");await tap("skin");await tap("mode:day");assert(await p.evaluate(()=>!document.body.classList.contains('night')));
 await tap("more");await tap("skin");await tap("mode:system");await p.emulateMedia({colorScheme:"dark"});await wait(250);
 assert(await p.evaluate(()=>document.body.classList.contains('night')));await p.emulateMedia({colorScheme:"light"});await wait(250);
 assert(await p.evaluate(()=>!document.body.classList.contains('night')));
 // Explicit reading choices survive returning to a light shelf and restarting.
 async function openTestBook(){
  await tap("read:"+imported);await p.waitForFunction(()=>ready);await wait(300)
 }
 await openTestBook();await p.touchscreen.tap(180,330);await tap("night");await tap("exit");
 assert(await p.evaluate(()=>document.body.classList.contains("night")));
 await openTestBook();assert(await p.evaluate(()=>pref.theme===4&&document.body.classList.contains("night")));
 await p.reload();await p.waitForSelector(".rail");await openTestBook();
 assert(await p.evaluate(()=>pref.theme===4&&document.body.classList.contains("night")));
 await p.touchscreen.tap(180,330);await tap("night");await tap("exit");
 await p.emulateMedia({colorScheme:"dark"});await wait(200);await openTestBook();
 assert(await p.evaluate(()=>pref.theme===0&&!document.body.classList.contains("night")));
 await p.touchscreen.tap(180,330);await tap("exit");await tap("more");await tap("skin");await tap("mode:system");
 await openTestBook();assert(await p.evaluate(()=>pref.theme===4));
 await p.touchscreen.tap(180,330);await tap("exit");await p.emulateMedia({colorScheme:"light"});await wait(300);
 console.log("reader day and night persistence passed");
 const large=await p.evaluate(()=>{
  const saved=db.books;
  db.books=Array.from({length:120},(_,i)=>({...saved[0],folder:i%2?'甲':'乙',id:String(i)}));
  folded=false;shelf();const n=document.querySelectorAll('.tile').length;
  find();$('dir').value='甲';actions.go();const matches=localBooks.length;
  db.books=saved;folded=true;shelf();return [n,matches]
 });
 assert.deepEqual(large,[60,60]);console.log('PASS 120 books, folder filter');
 await tap("fold");assert.equal(await p.locator(".tile").count(),1);await snap("expanded");await tap("fold");assert.equal(await p.locator(".rail").count(),1);
 await tap("read:"+imported);await p.waitForSelector('#pages p');await p.waitForFunction(()=>ready);await wait(480);
 await p.evaluate(()=>{$('toast').hidden=true});await snap("reader");
 let c=await p.evaluate(()=>count);console.log('page count',c);assert(c>1);
 // Skip the chapter opening and its naturally short final page.
 const lines=await p.evaluate(()=>{
 const box=pages.getBoundingClientRect(), rows=Array.from({length:count},()=>new Set());
 const range=document.createRange();
 for(const {node} of nodes){
  range.selectNodeContents(node);
  for(const r of range.getClientRects()){
   if(r.width>0)rows[Math.floor((r.left-box.left+1)/stride)].add(Math.round(r.top-box.top))
  }
 }
 return rows.slice(1,-1).map(ys=>[ys.size,Math.min(...ys),Math.max(...ys)])
});
 assert(lines.length>1&&lines[0][0]>0);
 for(const line of lines)assert.deepStrictEqual(line,lines[0],"Uneven body page baselines");
 const phone=await p.context().newCDPSession(p);
 async function gesture(type,x){await phone.send("Input.dispatchTouchEvent",{type,touchPoints:type==="touchEnd"?[]:[{x,y:335}]});await wait(30)}
 await gesture("touchStart",335);await gesture("touchMove",224);await gesture("touchMove",84);await gesture("touchEnd");await wait(400);assert.equal(await p.evaluate(()=>page),1);
 const vertical=await p.evaluate(async()=>{
  const anchor=current.offset;
  pref.upright=true;pref.gray=0;appearance();await flow(anchor);
  showPage(0,false);
  const head=running.getBoundingClientRect();
  if(head.left<innerWidth*.8||head.height<innerHeight*.6)throw Error('Expected a vertical running title at right edge');
  const result=[count,pageAt(bookText.length-1),getComputedStyle(pages).writingMode,simplified('讀書見山'),getComputedStyle(reader).color];
  showPage(1,false);result.push(firstOffset(1),textRange(current.offset).getBoundingClientRect().top);
  pref.gray=38;pref.upright=false;appearance();await flow(anchor);return result
 });
 console.log('Vertical',vertical);
 assert(vertical[0]>1&&vertical[0]===vertical[1]+1&&vertical[2]==='vertical-rl'&&vertical[3]==='读书见山'&&vertical[4]==='rgb(0, 0, 0)'&&vertical[5]>0&&vertical[6]>=0&&vertical[6]<818);
 for(const [width,height] of [[810,1080],[1080,810],[335,712],[393,818]]){
   await p.setViewportSize({width,height});await wait(360);
   assert(await p.evaluate(()=>ready&&paper.clientWidth<=760&&pageAt(current.offset)===page))
 }
 await p.evaluate(()=>{window.spoken=[];ReaderHost.speech=(value,rate,id)=>spoken.push([value,rate,id])});
 await p.touchscreen.tap(182,338);await tap('listen');await tap('audioOptions');await tap('speed:1.25');
 assert(await p.evaluate(()=>spoken[0][0].length>0&&spoken.at(-1)[1]===1.25));
 await p.evaluate(()=>speechEnded(spoken.at(-1)[2],true));await tap('speak');await tap('dismiss');
 assert(await p.evaluate(()=>!speaking&&spoken.length===5&&spoken.at(-1)[0]===''));
 await p.touchscreen.tap(190,145);await wait(390);
 assert(await p.evaluate(()=>menu.hidden&&page===2));
 await gesture('touchStart',90);await gesture('touchMove',110);await gesture('touchEnd');await wait(380);
 assert(await p.evaluate(()=>menu.hidden&&page===1));
 for(let repeat=0;repeat<2;repeat++){
  for(const [type,y] of [['touchStart',235],['touchMove',350],['touchEnd',350]]){
   await phone.send("Input.dispatchTouchEvent",{type,touchPoints:type==='touchEnd'?[]:[{x:184,y}]});await wait(50)
  }
 }
 assert(await p.evaluate(()=>menu.hidden&&marks().length===1&&page===1));
 await wait(375);await p.touchscreen.tap(182,338);await snap('menu');await tap("toc");await snap('toc');await tap("toc:1");await snap("marks");await tap('dismiss');
 assert(await p.evaluate(()=>menu.hidden));await p.touchscreen.tap(182,338); await tap("night");assert.equal(await p.evaluate(()=>pref.theme),4);await tap("night");
 await tap("settings");await snap("type");
 async function sweep(selector,from,to){
  const r=await p.locator(selector).boundingBox();
  for(let i=0;i<=10;i++){
   const x=r.x+r.width*(from+(to-from)*i/10);
   await phone.send('Input.dispatchTouchEvent',{type:i?'touchMove':'touchStart',touchPoints:[{x,y:r.y+r.height/2}]});
   await wait(23);
  }
  await phone.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
  await wait(290);
 }
 await sweep('[data-opt="size"]',.16,.42);
 assert(await p.evaluate(()=>optionTab===0&&pref.size>23),'size drag');
 await p.locator('[data-opt="size"]').fill("19");
 await sweep('.fontRow',.78,.25);assert.equal(await p.evaluate(()=>optionTab),2);
 await tap('panel:0');await tap('chooseTurn');
 assert.equal(await p.evaluate(()=>optionTab),1);
 await sweep('.turnStrip',.83,.17);
 assert(await p.evaluate(()=>optionTab===1&&pref.turnStyle==='cover'),'choose cover by sliding');
 await sweep('.turnStrip',.17,.83);
 assert(await p.evaluate(()=>pref.turnStyle==='smooth'),'swipe back to smooth');
 await sweep('.prefsNav',.5,.72);
 assert.equal(await p.evaluate(()=>optionTab),2);
 const grayInput=p.locator('.paperControl [data-opt="gray"]');
 const oldGray=await p.evaluate(()=>pref.gray);
 await grayInput.fill('41');
 await tap('nudge:gray:1');
 assert.equal(await p.locator('[data-field="gray"] output').innerText(),'42');
 await tap('nudge:gray:-1');
 assert(await p.evaluate(()=>pref.gray===41&&getComputedStyle(reader).color==='rgb(41, 41, 41)'));
 for(const value of [0,128]){
  await grayInput.fill(String(value));await tap('nudge:gray:'+(value===0?-1:1));
  assert(await p.evaluate(v=>{
   const thumb=sheet.querySelector('[data-field="gray"] output');
   return +thumb.textContent===v&&thumb.scrollWidth<=thumb.clientWidth+1&&pref.gray===v&&getComputedStyle(reader).color==='rgb('+[v,v,v].join(', ')+')';
  },value));
 }
 await grayInput.fill(String(oldGray));
 await sweep('[data-opt="gray"]',.3,.8);
 assert(await p.evaluate(()=>optionTab===2&&pref.gray>90));
 await grayInput.fill(String(oldGray));
 await sweep('.prefsNav',.7,.27);
 assert.equal(await p.evaluate(()=>optionTab),0);
 assert.deepStrictEqual(await p.locator('.prefsNav.strip button').evaluateAll(els=>els.map(el=>el.dataset.a)),
  ['toc','panel:0','panel:2','prefPage:fine']);
 const beforeToc=await p.evaluate(()=>current.offset);
 await p.locator('.prefsNav .tocKey').tap();
 assert(await p.evaluate(()=>dialog==='toc'&&!sheet.classList.contains('readerPrefs')));
 await tap('dismiss');
 assert(await p.evaluate(offset=>menu.hidden&&current.offset===offset,beforeToc));
 await p.touchscreen.tap(182,338);await tap('settings');
 console.log('PASS gesture isolation, sliders, modes, tab swipes and direct contents');
 await tap("prefPage:fine");
 await tap("nudge:weight:1");assert.equal(await p.evaluate(()=>pref.weight),1);
 await p.locator('[data-opt="weight"]').fill("5");
 assert(await p.evaluate(()=>parseFloat(getComputedStyle(pages.querySelector('p')).webkitTextStrokeWidth)>0&&JSON.parse(localStorage.library).prefs.weight===5));
 await p.locator('[data-opt="weight"]').fill("0");await tap("nudge:size:1");assert.equal(await p.evaluate(()=>pref.size),20);
 await p.locator('[data-opt="size"]').fill("27");assert.equal(await p.evaluate(()=>pref.size),27);await p.locator('[data-opt="size"]').fill("19");await wait(250);
 const oldLeading=await p.evaluate(()=>getComputedStyle(pages).lineHeight);
 await tap('nudge:paragraphGap:1');await wait(120);
 assert.equal(await p.evaluate(()=>getComputedStyle(pages.querySelector('p')).marginBottom),'10px');
 await p.locator('[data-opt="paragraphGap"]').fill('28');await wait(180);
 assert(await p.evaluate(line=>getComputedStyle(pages.querySelector('p')).marginBottom==='28px'&&getComputedStyle(pages).lineHeight===line&&JSON.parse(localStorage.library).prefs.paragraphGap===28,oldLeading));
 await p.locator('[data-opt="paragraphGap"]').fill('0');await wait(200);
 await tap("prefPage");await tap('panel:0');await tap('chooseTurn');await snap("turn"); const rightEdge=async()=>p.locator('.readerPrefs [data-switch]').evaluateAll(items=>items.map(el=>[el.getBoundingClientRect().right,el.getBoundingClientRect().width]));
 await sweep("#bothNext",.1,.9);
 assert(await p.evaluate(()=>pref.bothNext&&optionTab===1));
 await sweep("#bothNext",.9,.1);
 assert(await p.evaluate(()=>!pref.bothNext&&optionTab===1));
 await p.evaluate(()=>readerInsets(9,24,11,26));await wait(250);
 assert(await p.evaluate(()=>{
   const paper=sheet.getBoundingClientRect(),nav=sheet.querySelector('.prefsNav').getBoundingClientRect();
   return paper.left===0&&paper.right===innerWidth&&paper.bottom===innerHeight&&nav.bottom<=innerHeight-26&&nav.left>=9&&nav.right<=innerWidth-11;
 }));
 await p.evaluate(()=>readerInsets(0,0,0,0));await wait(250);
 const xy=await rightEdge();assert.equal(xy.length,2);assert.deepEqual(xy[0],xy[1]);await sweep(".turnStrip",.85,.18);await tap("effect:vertical");await p.locator("#bothNext").check();await p.locator("#volume").check();
 await tap("panel:2");await snap("display");
  await tap('prefPage:pageInfo');
 await tap('pageInfo:0:1');await tap('pageInfo:3:2');
 assert(await p.evaluate(()=>pref.pageInfo==='122222'&&readerHead.textContent.includes(list[index].title)&&folio.textContent.includes(' / ')&&folio.textContent.includes('%')));
 await tap('pageInfo:1:0');
 assert(await p.evaluate(()=>folio.textContent.includes('共 ')&&!folio.textContent.includes(' / ')));
 await tap('pageInfo:1:2');await tap('pageInfo:0:3');await tap('pageInfo:3:0');
 assert(await p.evaluate(()=>pref.pageInfo==='322022'&&!reader.classList.contains('withHead')));
 await tap('prefPage');
 await tap("prefPage:screen");const displayEdges=await rightEdge();
 assert.equal(displayEdges.length,5);assert(displayEdges.every(e=>e[0]===xy[0][0]&&e[1]===xy[0][1]));
 assert(await p.evaluate(()=>getComputedStyle(app).display==='none'&&getComputedStyle(dock).display==='none'&&getComputedStyle(menu).display==='none'&&getComputedStyle(sheet).backdropFilter==='none'&&!document.querySelector('#wallError:not([hidden])')));
 assert(await p.locator('#extendCutout').isEnabled());
 const position=await p.evaluate(()=>current.offset);
 await p.evaluate(()=>{window.barEvents=[];ReaderHost.controls=(keys,hide,expand)=>barEvents.push([hide,expand])});
 await p.locator('#hideStatus').check();
 assert.deepStrictEqual(await p.evaluate(()=>barEvents.at(-1)),[true,true]);
 assert(await p.locator('#extendCutout').isEnabled());
 assert(await p.locator('#extendCutout').isChecked());
 await p.evaluate(()=>readerInsets(0,34,0,26));await wait(230);
 assert(await p.evaluate(()=>folio.getBoundingClientRect().bottom<=innerHeight-26&&reader.getBoundingClientRect().bottom===innerHeight&&sheet.getBoundingClientRect().bottom===innerHeight&&sheet.querySelector(".prefReset").getBoundingClientRect().bottom<=innerHeight-26));
 assert(await p.evaluate(()=>reader.getBoundingClientRect().top===0&&paper.getBoundingClientRect().top>=34));
 await p.locator('#extendCutout').uncheck();await p.evaluate(()=>readerInsets(0,0,0,0));
 await p.locator('#extendCutout').check();await wait(220);
 assert.equal(await p.evaluate(()=>current.offset),position);await tap('dismiss');
 assert(await p.evaluate(()=>menu.hidden));await wait(210);
 await p.waitForFunction(()=>stream&&stream.items.length>1);
 const startY=await p.evaluate(()=>paper.scrollTop);
 await p.touchscreen.tap(44,350);await wait(620);
 assert(await p.evaluate(y=>paper.scrollTop>y+300,startY));
 await p.evaluate(()=>volumeTurn(-1));await wait(620);
 assert(await p.evaluate(y=>Math.abs(paper.scrollTop-y)<3,startY));
 for(let i=0;i<=6;i++){
  await phone.send("Input.dispatchTouchEvent",{type:i===0?"touchStart":"touchMove",touchPoints:[{x:181,y:420-i*25}]});
  await wait(65)
 }
 await phone.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});await wait(430);
 const distance=await p.evaluate(y=>paper.scrollTop-y,startY);
 console.log('Native scroll distance for a slow 150px swipe:',distance);
 assert(distance>55&&distance<300);
 await p.waitForSelector('section[data-chapter="1"]');
 const mark=await p.evaluate(()=>current.offset);assert(mark>0);
 await p.evaluate(()=>{paper.scrollTop=paper.scrollHeight});await wait(250);
 assert(await p.evaluate(()=>index===1&&current.chapter===1));
 await p.evaluate(()=>{paper.scrollTop=0});await wait(200);assert(await p.evaluate(()=>index===0));
 await p.evaluate(async mark=>{await loadChapter(0,mark);life(false);life(true)},mark);
 assert(await p.evaluate(()=>JSON.parse(localStorage.library).books[0].offset===current.offset));
 await p.evaluate(async mark=>{pref.turnStyle='curl';await flow(mark)},mark);
 const oldPage=await p.evaluate(()=>page);
 await p.evaluate(()=>{turn(1);turn(-1)});await wait(570);
 const baseline=await p.locator('#paper').screenshot();
 const finger=async(type,x,y)=>{
  await phone.send("Input.dispatchTouchEvent",{type,touchPoints:type==='touchEnd'?[]:[{x,y}]});
  await wait(40)
 };
 await finger('touchStart',340,560);await finger('touchMove',225,530);
 const firstCrease=await p.evaluate(()=>activeTurn?.back.style.clipPath);
 await finger('touchMove',180,405);
 assert(firstCrease&&firstCrease!==await p.evaluate(()=>activeTurn?.back.style.clipPath));
 await snap('curl-drag');
 await finger('touchMove',325,560);await finger('touchEnd');await wait(340);
 assert(await p.evaluate(old=>page===old&&!activeTurn,oldPage));
 assert(baseline.equals(await p.locator('#paper').screenshot()));
 await finger('touchStart',328,440);await finger('touchMove',148,360);await finger('touchEnd');await wait(580);
 assert(await p.evaluate(old=>page===old+1&&!activeTurn,oldPage));
 await finger('touchStart',45,400);await finger('touchMove',276,470);await finger('touchEnd');await wait(580);
 assert(await p.evaluate(old=>page===old&&!activeTurn,oldPage));
 console.log('PASS two-axis curl, cancel, forward and reverse');
 const restored=await p.evaluate(async()=>{
  const original=current.offset;
  for(let i=0;i<12;i++){
   turn(i%2?-1:1);
   if(document.querySelectorAll('#pages').length!==1)return false;
   await new Promise(r=>setTimeout(r,20))
  }
  return current.offset===original
 });
 assert(restored);await wait(590);assert.equal(await p.locator('.paperLeaf').count(),0);
 assert(baseline.equals(await p.locator('#paper').screenshot()));
 const writes=await p.evaluate(async()=>{
  pref.turnStyle='instant';
  await new Promise(resolve=>setTimeout(resolve,700));
  const original=Storage.prototype.setItem;
  let calls=0;
  Storage.prototype.setItem=function(...args){if(args[0]==="library")calls++;return original.apply(this,args)};
  try{
   for(let i=0;i<30;i++)turn(i%2?-1:1);
   const synchronous=calls;
   await new Promise(resolve=>setTimeout(resolve,730));
   return [synchronous,calls]
  }finally{Storage.prototype.setItem=original}
 });
 assert.deepStrictEqual(writes,[0,1]);
 assert.equal(await p.evaluate(()=>page),oldPage);
 await p.touchscreen.tap(181,330);await tap("settings");await tap('panel:0');await tap('chooseTurn');await sweep(".turnStrip",.18,.85);await tap("effect:smooth");await p.locator("#bothNext").uncheck();await p.locator("#volume").uncheck();
 await tap("panel:2");await tap("prefPage:screen");await p.locator('#hideStatus').uncheck();
 assert.deepStrictEqual(await p.evaluate(()=>barEvents.at(-1)),[false,true]);
 await tap("prefPage");const swatches=p.locator('.papers button');
 assert.deepStrictEqual(await swatches.evaluateAll(items=>items.map(b=>b.getAttribute('aria-label'))),['明亮','书纸','雾灰','浅青','夜间']);
 for(const i of [1,2,3,4,0]){
  await tap('theme:'+i);
  assert.equal(await swatches.nth(i).getAttribute('aria-pressed'),'true');
  assert(await p.evaluate(()=>reader.style.backgroundImage==='none'));
 }
 await tap("prefPage:image");await tap("wall");await wait(300);
 assert(await p.evaluate(()=>pref.wall&&reader.style.backgroundImage.includes('paper')));await snap('wall');
 await tap("prefPage:image");await tap("wallToggle");await tap("panel:0");await tap("fonts");await snap("fonts");await tap("font:0");await wait(480);
 assert(await p.evaluate(()=>pref.font===0&&fonts.length===1&&fonts[0][1]==="system-ui"));
 await p.touchscreen.tap(185,335);await tap("toc");await p.locator('#sheet [data-a="jump:1"]').tap();await wait(450);assert.equal(await p.evaluate(()=>index),1);
 await p.touchscreen.tap(190,330);await tap("toc");await tap("toc:1");await p.locator('[data-a^="jump:0:"]').tap();await wait(450);assert.equal(await p.evaluate(()=>index),0);
 await p.touchscreen.tap(190,330);await tap("exit");
 await tap("nav:2");await snap("stats");await tap("nav:0");
 await tap("nav:1");await p.locator("#query").fill("长卷");await tap("go");await wait(500);
 assert(await p.evaluate(id=>localBooks.length===1&&localBooks[0].id===id,imported));
 await p.reload();await p.waitForSelector('.rail');
 assert(await p.evaluate(id=>db.books.length===1&&db.marks[id].length===1&&Object.keys(db.days).length>0,imported));
 await p.reload();await p.waitForSelector('.rail');
 const sample={id:imported};
 await tap("info:"+sample.id);
 await p.evaluate(()=>{const prev=host;host=async(op,o)=>{if(op==='pick')window.selectedFormat=o.format;return prev(op,o)}});
 await tap("coverOptions:"+sample.id);await tap("photo:"+sample.id);await p.waitForSelector('#preview img');
 assert.equal(await p.evaluate(()=>window.selectedFormat),'album');
 await tap('dismiss');await p.reload();await p.waitForSelector('.rail');
 console.log('Album cover passed');
 await tap('nav:4');await tap('awardGroup');await p.fill('#awardName','仙侠榜');await p.selectOption('#awardLimit','10');await tap('saveGroup:');
 assert.equal(await p.locator('.prizeCard').count(),10);
 await tap('awardSlot:1');await tap('pickPrize:0');await p.fill('#awardCitation','山川辽阔，文字有光。');await tap('savePrize');
 await p.evaluate(()=>{db.days[dateID(new Date())].past={title:'远山',author:'作者',art:2,ms:100};persist()});
 await tap("awardSlot:2");await tap("prizeScope:1");await p.fill("#prizeQuery","远山");await tap("pickPrize:0");
 await p.fill('#awardCitation','另一段颁奖词');await tap("savePrize");
 await tap("movePrize:2");await tap("swapPrize:2:3");await snap('prizes');
 await p.reload();await p.waitForSelector('.rail');await tap('nav:4');await tap('awardTab:1');
 assert(await p.evaluate(()=>chosenGroup().entries[3]?.citation==='另一段颁奖词'&&chosenGroup().entries[1]?.citation==='山川辽阔，文字有光。'&&chosenGroup().limit===10));
 await tap('awardSlot:2');await tap('prizeScope:1');assert(await p.locator('#prizeList .rowbook').count()>0);await tap('dismiss');
 await tap('nav:0');assert.equal(await p.locator('.honorTeaser').count(),1);
 await p.evaluate(()=>readerInsets(0,40,0,26));assert(await p.evaluate(()=>dock.getBoundingClientRect().bottom<=innerHeight-26));
 await wait(350);
 assert(await p.evaluate(()=>{
  const c=document.querySelector('.caption'),rank=c.querySelector('.honorRank'),quote=c.querySelector('.honorQuote');
  return c.querySelector('.readRing')&&!c.querySelector('.sub')&&/^“.*山川辽阔.*”$/.test(quote.textContent)
    &&quote.getBoundingClientRect().top>rank.getBoundingClientRect().bottom
    &&document.querySelector('.top').getBoundingClientRect().top>=40
    &&document.querySelector('.bottomFold').getBoundingClientRect().bottom<=document.querySelector('nav').getBoundingClientRect().top
 }));
 await snap('awarded-book');await p.evaluate(()=>readerInsets(0,0,0,0));await p.locator('.honorTeaser').tap();assert((await p.locator('.honorDetail').innerText()).includes('山川辽阔'));await tap('dismiss');
 await tap('nav:2');assert.equal(await p.locator('#heatGrid button').count(),365);
 await p.locator('#heatGrid button').last().tap();assert(await p.evaluate(()=>dayFilter===dateID(new Date())));await snap('heat-day');
 await tap('nav:4');await tap('awardGroup:edit');await tap('deleteGroup');await tap('confirmGroup');
 assert.equal(await p.locator('.prizeCard').count(),3);await tap('nav:0');
 console.log('Awards: shelf, history, citation, move, persistence, delete passed');
 await p.evaluate(()=>{
  db.history=['old'];db.books.push({kind:'net',id:'legacy',title:'old',entry:{title:'hidden'}});
  persist()
 });
 await p.reload();await p.waitForSelector('.rail');
 assert(await p.evaluate(id=>db.books.length===1&&db.books[0].id===id&&!db.history&&db.marks[id].length===1,imported));
 await p.evaluate(async()=>{
  const b={id:'sample',title:'图册',kind:'local',fixed:true};
  await save(linkFile(b,'toc.json'),JSON.stringify([{title:'第 1 页'},{title:'第 2 页'}]));
  await openBook(b)
 });
 await p.waitForSelector('.fixedPage');await p.evaluate(()=>turn(1));
 await p.waitForFunction(()=>ready&&index===1);
 assert(await p.evaluate(()=>current.progress===1&&current.chapter===1));
 await p.evaluate(()=>exitBook());await p.reload();await p.waitForSelector('.rail');
 await p.evaluate(()=>openBook(db.books[0]));await p.waitForFunction(()=>ready&&index===1);
 await p.evaluate(async()=>{pref.turnStyle='vertical';await flow(0)});
 await p.waitForFunction(()=>stream?.items.length===2);
 assert(await p.evaluate(()=>paper.scrollTop>0&&index===1));
 await p.evaluate(()=>{paper.scrollTop=0});await wait(310);
 assert(await p.evaluate(()=>current.chapter===0));
 await p.evaluate(()=>{paper.scrollTop=paper.scrollHeight});await wait(310);
 assert(await p.evaluate(()=>current.chapter===1));
 await p.evaluate(async()=>{pref.turnStyle='smooth';await flow(0);exitBook()});
 console.log('PASS fixed page scroll in both directions');
 const initialCount=await p.evaluate(()=>db.books.length);
 await tap('add');await tap('folder');
 await p.waitForFunction(()=>!importing);
 assert.equal(await p.evaluate(()=>db.books.length),initialCount+1);
 assert((await p.locator('#toast').innerText()).includes('导入 1 本 · 重复 1 本 · 失败 1 项'));
 await tap('add');await tap('folder');await p.waitForFunction(()=>!importing);
 assert.equal(await p.evaluate(()=>db.books.length),initialCount+1);console.log('PASS batch import, duplicate, broken file');
 await p.setViewportSize({width:320,height:620});await wait(360);
 const results=[];
 for (const method of ['smooth','vertical']){
 const data=await p.evaluate(async method=>{
  const str='甲乙丙丁戊。夏日行舟。ABCDEFGHIJKLMNOPQRSTUVWXYZ'+'中'.repeat(42);
  const b=await addLocal({name:method+'边界.txt',chapters:[{title:'测试',text:(str+'\n').repeat(6)}]});
  if(current)exitBook();Object.assign(pref,{...defaults,turnStyle:method,indent:4,edge:40,spacing:10,track:4,size:56,weight:5});await openBook(b);appearance();await flow(0);
  const w=paper.clientWidth, box=pages.getBoundingClientRect(), errs=[];
  for(const obj of nodes){
    if(obj.node.parentElement.tagName!=='P')continue;
    const r=document.createRange();
    for(let i=0;i<obj.node.length;i++){
      r.setStart(obj.node,i);r.setEnd(obj.node,i+1);let g=r.getBoundingClientRect();
      const x=g.left-box.left-(stream?0:Math.round((g.left-box.left+g.width/2-w/2)/stride)*stride);
      if(g.width>0&&(x<-.7||x+g.width>w+.7))errs.push([obj.node.textContent[i],x,g.width]);
    }
  }
  return [w,nodes.length,errs.length,errs.slice(0,3)]
 },method);
 console.log(method,data);results.push(data)
 }
 assert(results.every(([w,n,bad])=>w===240&&n>0&&!bad),'paragraph edges at maximum indent');
 await p.evaluate(()=>{exitBook();navigate(0)});
 await tap('more');
 assert(await p.evaluate(()=>getComputedStyle(document.querySelector('.rail')).isolation==='isolate'
   &&getComputedStyle(sheet).backgroundColor!=='rgba(0, 0, 0, 0)'));
 await tap('dismiss');
 assert.equal(errors.length,0);console.log("PASS local migration and fixed page restore");
 }finally{await b.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
