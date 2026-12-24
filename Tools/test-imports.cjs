// Synthetic fixtures exercise the shared parser without shipping example books.
const fs=require('node:fs'),assert=require('node:assert/strict'),vm=require('node:vm');
const {parseBook}=vm.runInNewContext(fs.readFileSync(__dirname+'/../Android/assets/books.js','utf8')+'\n;({parseBook})');
const checked=new Set();
function check(ext,text,files,binary){
 const b=parseBook({name:'test.'+ext,text,files,binary});
 assert(b.chapters.length>0&&b.chapters[0].text.includes('正文'),ext);
 checked.add(ext);
 return b
}
for(const ext of 'txt text md markdown mdown mkd rst org asciidoc adoc tex log csv tsv'.split(' '))check(ext,'第一章 试读\n本地正文');
for(const ext of 'htm html xhtml xht shtml xml fodt fods fodp'.split(' ')){
 const b=check(ext,'<body><script>throw "bad"</script><h1>试读</h1><p>正文</p></body>');
 assert(!b.chapters[0].text.includes('bad'))
}
const fb='<FictionBook><body><section><title>试读</title><p>正文</p></section></body></FictionBook>';
check('fb2',fb);check('fbz','',{'1.fb2':fb});check('zip','',{'1.txt':'正文'});
for(const ext of ['docx','docm','dotx'])check(ext,'',{'word/document.xml':'<w:p><w:r><w:t>正文</w:t></w:r></w:p>'});
for(const ext of ['pptx','pptm','ppsx'])check(ext,'',{'ppt/slides/slide1.xml':'<a:p><a:t>正文</a:t></a:p>'});
for(const ext of ['xlsx','xlsm'])check(ext,'',{'xl/sharedStrings.xml':'<si><t>正文</t></si>','xl/worksheets/sheet1.xml':'<row><c t="s"><v>0</v></c></row>'});
for(const ext of ['odt','ods','odp','ott'])check(ext,'',{'content.xml':'<office:body><text:p>正文</text:p></office:body>'});
for(const ext of ['vtt','srt','ass','ssa','lrc'])check(ext,'[00:00.00]正文');
check('opml','<outline text="正文"/>');
check('rtf','{\\rtf1\\ansi \\u27491?\\u25991?}');
const epub=check('epub','',{
 'META-INF/container.xml':'<rootfile full-path="OPS/content.opf"/>',
 'OPS/content.opf':'<dc:title>测试</dc:title><dc:creator>作者</dc:creator><manifest><item id="a" href="a.xhtml"/><item id="b" href="b%20b.xhtml"/></manifest><spine><itemref idref="b"/><itemref idref="a"/></spine>',
 'OPS/a.xhtml':'<body>最后</body>','OPS/b b.xhtml':'<body><h1>第一章</h1><p>正文</p></body>'
});
assert.equal(epub.title,'测试');assert.equal(epub.author,'作者');assert.equal(epub.chapters[1].text,'最后');
const body=Buffer.from('<html><body><p>正文</p></body></html>');
const buf=Buffer.alloc(380);
buf.write('BOOKMOBI',60);buf.writeUInt16BE(2,76);buf.writeUInt32BE(100,78);buf.writeUInt32BE(380,86);
buf.writeUInt16BE(2,100);buf.writeUInt32BE(body.length,104);buf.writeUInt16BE(1,108);
buf.write('MOBI',116);buf.writeUInt32BE(228,120);buf.writeUInt32BE(65001,128);
const file=Buffer.concat([buf,Buffer.from([...body].flatMap(c=>c>127?[1,c]:[c]))]);
for(const ext of ['mobi','azw','azw3','prc','pdb'])check(ext,'',{},file.toString('base64'));
const two=Buffer.from('<html><body><h1>一</h1><p>测试一</p><mbp:pagebreak/><h1>二</h1><p>测试二</p></body></html>');
const header=Buffer.from(buf);
header.writeUInt16BE(1,100);header.writeUInt32BE(two.length,104);
const result=parseBook({name:'chapters.mobi',binary:Buffer.concat([header,two]).toString('base64')});
assert.deepEqual(Array.from(result.chapters,c=>[c.title,c.text]),[['一','测试一'],['二','测试二']]);
file.writeUInt16BE(1,112);assert.throws(()=>parseBook({name:'locked.mobi',binary:file.toString('base64')}));
for(const name of ['broken.epub','bad.txt','rules.json','old.doc'])assert.throws(()=>parseBook({name}));
console.log('PASS',checked.size,'extensions, chapter order, metadata and invalid input');

const pictures=['OPS/img/logo.png','OPS/img/sun rise.png','OPS/img/text.jpg'];
for(const ext of ['epub','epubd','equb','zip']){
 const files={
  'META-INF/container.xml':'<rootfile full-path="OPS/content.opf"/>',
  'OPS/content.opf':'<package><manifest><item id="a" href="body/ch.xhtml"/><item id="c" properties="cover-image" href="img/sun%20rise.png"/></manifest><spine><itemref idref="a"/></spine></package>',
  'OPS/body/ch.xhtml':'<body><img src="../img/text.jpg"/><p>山间小径</p></body>'
 };
 const parse=()=>parseBook({name:'test.'+ext,files,images:pictures});
 assert.equal(parse().covers[0],pictures[1]);
 assert.equal(parse().inlineImages,true);
 assert.equal(parse().chapters[0].text,'\uE0002\uE001\n山间小径');
 files['OPS/content.opf']=files['OPS/content.opf'].replace('properties="cover-image"','').replace('<package>','<package><meta name="cover" content="c"/>');
 assert.equal(parse().covers[0],pictures[1]);
 files['OPS/content.opf']=files['OPS/content.opf'].replace('name="cover"','name="other"');
 assert.equal(parse().covers[0],pictures[2]);
 files['OPS/body/ch.xhtml']='<svg><image xlink:href="../img/text.jpg"/></svg>';
 assert(parse().imageOnly);
 files['META-INF/encryption.xml']='<EncryptionMethod Algorithm="locked"/>';
 assert.throws(parse,/加密/);
}
const word=parseBook({name:'test.docx',files:{
 'word/document.xml':'<w:p><a:blip r:embed="rId3"/><w:t>正文</w:t></w:p>',
 'word/_rels/document.xml.rels':'<Relationship Id="rId3" Target="media/hero.jpg"/>'
},images:['word/media/b.png','word/media/hero.jpg']});
assert.equal(word.covers[0],'word/media/hero.jpg');
assert.equal(parseBook({name:'test.txt',text:'纯文字'}).covers.length,0);
console.log('PASS EPUB 2/3, EPUBD, EQUB, SVG, image-only detection, DOCX covers and plain fallback');
for(const v of [2,3]){
 const nav=v===3?'nav.xhtml':'book.ncx'
 const files={
 'OPS/p.opf':'<manifest><item id="t" href="menu/'+nav+'" '+(v===3?'properties="nav"':'')+'/><item id="a" href="x%20x.xhtml"/><item id="b" href="b.xhtml"/></manifest><spine toc="t">'+(v===3?'<itemref idref="t"/>':'')+'<itemref idref="a"/><itemref idref="b"/></spine>',
 ['OPS/menu/'+nav]:v===3?'<nav epub:type="toc"><ol><li><a href="../x%20x.xhtml#p">甲</a><ol><li><a href="../x%20x.xhtml#q"><span>乙</span></a></li></ol></li></ol></nav><nav epub:type="page-list"><a href="../b.xhtml">9</a></nav>':'<ncx:navMap><navPoint><navLabel><text>甲</text></navLabel><content src="../x%20x.xhtml#p"/><navPoint><navLabel><text>乙</text></navLabel><content src="../x%20x.xhtml#q"/></navPoint></navPoint></ncx:navMap>',
 'OPS/x x.xhtml':'<body><section id="p"><h2>甲</h2><p>正文一</p></section><a name="q"></a>正文二</body>',
 'OPS/b.xhtml':'<body><h1>丙</h1>正文三</body>'
 };
 const b=check('epub','',files)
 assert.deepEqual(Array.from(b.chapters,c=>c.title+c.text),['甲正文一','乙正文二','丙正文三'])
}
console.log('EPUB 2 NCX + EPUB 3 NAV passed')
