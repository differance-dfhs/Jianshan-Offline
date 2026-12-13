// Inspect tracked files before publishing, or a freshly extracted source archive.
const fs = require("node:fs");
const path = require("node:path");
const assert = require("node:assert/strict");
const {execFileSync} = require("node:child_process");
const apk = process.argv[2] && path.resolve(process.argv[2]);
process.chdir(path.join(__dirname,".."));
const files = fs.existsSync(".git")
  ? execFileSync("git",["ls-files","-z"],{encoding:"utf8"}).split("\0").filter(Boolean)
  : fs.readdirSync(".",{recursive:true}).filter(f=>!fs.lstatSync(f).isDirectory()).map(f=>f.split(path.sep).join("/"));
const expectedJSON = ["Reader/Assets.xcassets/Contents.json","Reader/Assets.xcassets/AppIcon.appiconset/Contents.json"];
const read = f => fs.readFileSync(f,"utf8");
assert.deepEqual(files.filter(f=>/\.json$/i.test(f)).sort(),expectedJSON.sort(),"Unexpected JSON files");
assert.deepEqual(files.filter(f=>/\.(tt[cf]|otf|woff2?)$/i.test(f)),["Reader/NotoSerifSC-Regular.otf"]);
for (const f of files) {
  assert(!fs.lstatSync(f).isSymbolicLink(),"Unexpected symlink: "+f);
  assert(!/(^|\/)(\.env.*|build|xcuserdata|\.swiftpm|node_modules|local\.properties)(\/|$)|\.(ipa|apk|aab|p8|p12|pem|key|jks|pass|keystore|mobileprovision|zip|db|sqlite|log)$/i.test(f),f);
  if (/\.(png|otf)$/.test(f)) continue;
  const data = read(f);
  assert(!/-----BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}/.test(data),f);
  if (/^(Reader\/.*\.swift|Android\/(src\/.*\.java|assets\/.*|qa\.cjs|build\.sh))$/.test(f)) {
    const remote = data.replaceAll("https://appassets.androidplatform.net/","");
    assert(!/https?:\/\/[a-z0-9]/i.test(remote),"Review embedded URL in "+f);
  }
}
const project = read("Folio.xcodeproj/project.pbxproj");
const ios = read("Reader/Library.swift");
const android = read("Android/assets/core.js");
assert(!project.includes("Books/") && !project.includes("DEVELOPMENT_TEAM"));
assert(!read("Android/build.sh").includes("Reader/Books/"));
for (const f of files) {
  assert(!/(^|\/)(books|sources|documents|library|readerfonts)\//i.test(f),f);
  assert(!/\.(jpg|jpeg|epub|mobi|pdf|db|sqlite3|plist|cer|pfx)$/i.test(f),f);
}
assert(ios.includes("var books: [Book] = []"));
assert(android.includes("{books:[],marks:{},days:{}"));
const manifest=read("Android/AndroidManifest.xml");
assert(!/uses-permission/.test(manifest),"Unexpected Android permission");
assert(read("Android/src/ReaderActivity.java").includes("setBlockNetworkLoads(true)"));
for(const f of files.filter(f=>/^(Reader\/.*\.swift|Android\/(src\/.*\.java|assets\/.*))$/.test(f))){
  assert(!/URLSession|AsyncImage|HttpURLConnection|bookSourceUrl|BookSearch|导入书源|换源|在线搜索|书源管理/.test(read(f)),f);
}

// Reject accidental use of personal build settings and unlisted runtime resources.
assert(project.includes('PRODUCT_BUNDLE_IDENTIFIER = "org.jianshan.reader.open";'));
assert(read("Android/AndroidManifest.xml").includes('package="org.jianshan.reader.open"'));
const art = Array.from({length:7}, (_, i) => "art/print"+i+".png");
const web = ["core.js","main.js","books.js","read.js","awards.js","index.html","style.css"];
assert.deepEqual(files.filter(f=>f.startsWith("Android/assets/")).sort(),web.map(f=>"Android/assets/"+f).sort());
assert.deepEqual(files.filter(f=>f.startsWith("Reader/") && !f.endsWith(".swift")).sort(),[
  ...expectedJSON, "Reader/Assets.xcassets/AppIcon.appiconset/Icon.png",
  "Reader/LICENSE", "Reader/NotoSerifSC-Regular.otf",
  ...art.map(f=>"Reader/Art/"+path.basename(f))
].sort());
if (apk) {
  const assets = new Map([
    ...web.map(f=>["assets/"+f,"Android/assets/"+f]),
    ...art.map(f=>["assets/"+f,"Reader/Art/"+path.basename(f)]),
    ["assets/song.otf","Reader/NotoSerifSC-Regular.otf"],
    ["assets/OFL.txt","Reader/LICENSE"]
  ]);
  const entries = execFileSync("unzip",["-Z1",apk],{encoding:"utf8"}).split(/\r?\n/);
  assert.deepEqual(entries.filter(f=>f.startsWith("assets/")&&!f.endsWith("/")).sort(),
    [...assets.keys()].sort(),"Unexpected APK assets");
  for (const [name,file] of assets) {
    const data = execFileSync("unzip",["-p",apk,name],{maxBuffer:48*1024*1024});
    assert(data.equals(fs.readFileSync(file)),"APK resource mismatch: "+name);
  }
  console.log("APK matches all",assets.size,"public assets.");
}
console.log("Public tree OK:",files.length,"files, zero books, zero sources, one open font.");
