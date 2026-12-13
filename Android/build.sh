#!/usr/bin/env bash
# Build only the declared public assets in an isolated directory.
set -euo pipefail
cd "$(dirname "$0")"
sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}
bt=${BUILD_TOOLS:-"$sdk/build-tools/35.0.0"}
api=${API:-"$sdk/platforms/android-35/android.jar"}
aapt=${AAPT:-"$bt/aapt2"}
d8=${D8:-"$bt/d8"}
sig=${SIG:-"$bt/lib/apksigner.jar"}
for dep in "$api" "$aapt" "$d8" "$sig"; do
  if [[ ! -f "$dep" ]]; then echo "Missing Android SDK component: $dep" >&2; exit 1; fi
done
mkdir -p build
work=$(mktemp -d "$PWD/build/job.XXXXXXXX")
mkdir -p "$work"/{classes,dex,signer,pack/assets/art}
assets="$work/pack/assets"
cp assets/{core.js,books.js,awards.js,main.js,read.js,index.html,style.css} "$assets/"
cp ../Reader/Art/print[0-6].png "$assets/art/"
cp ../Reader/NotoSerifSC-Regular.otf "$assets/song.otf"
cp ../Reader/LICENSE "$assets/OFL.txt"
"$aapt" compile --dir res -o "$work/res.zip"
"$aapt" link -I "$api" --manifest AndroidManifest.xml -o "$work/pack/app.apk" "$work/res.zip"
javac --release 8 -encoding UTF-8 -classpath "$api" -d "$work/classes" src/ReaderActivity.java
args=(--lib "$api" --min-api 26 --output "$work/dex" "$work"/classes/org/jianshan/reader/open/*.class)
if [[ "$d8" == *.jar ]]; then
  java -cp "$d8" com.android.tools.r8.D8 "${args[@]}"
else
  "$d8" "${args[@]}"
fi
cp "$work/dex/classes.dex" "$work/pack/"
(cd "$work/pack" && zip -q -r app.apk classes.dex assets)
# Personal development key. Use a dedicated folder, kept outside the repository.
K=${KEYDIR:-"$HOME/.android/jianshan-open"}
mkdir -p "$K"
if [[ ! -e "$K/reader.p12" && ! -e "$K/sign.pass" ]]; then
  (umask 077; openssl rand -hex 28 > "$K/sign.pass")
  export SIGNPASS=$(cat "$K/sign.pass")
  (umask 077; keytool -genkeypair -keystore "$K/reader.p12" -storetype PKCS12 -alias jianshan -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Jianshan Development' -storepass:env SIGNPASS)
fi
export SIGNPASS=$(cat "$K/sign.pass")
javac -d "$work/signer" -cp "$sig" Sign.java
java -cp "$sig:$work/signer" Sign "$K/reader.p12" "$work/pack/app.apk" "$work/Jianshan.apk"
mv "$work/Jianshan.apk" build/Jianshan.apk
"$aapt" dump badging build/Jianshan.apk | sed -n '1,8p'
echo "Built Android/build/Jianshan.apk"
