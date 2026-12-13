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
file.writeUInt16BE(1,112);assert.throws(()=>parseBook({name:'locked.mobi',binary:file.toString('base64')}));
for(const name of ['broken.epub','bad.txt','rules.json','old.doc'])assert.throws(()=>parseBook({name}));
console.log('PASS',checked.size,'extensions, chapter order, metadata and invalid input');
