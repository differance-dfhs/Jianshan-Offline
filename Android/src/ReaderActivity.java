package org.jianshan.reader.open;

import android.app.*;
import android.os.*;
import android.content.*;
import android.database.Cursor;
import android.provider.OpenableColumns;
import android.provider.DocumentsContract;
import android.graphics.*;
import android.net.Uri;
import android.view.*;
import android.webkit.*;
import android.util.AtomicFile;
import android.annotation.SuppressLint;
import java.io.*;
import java.nio.charset.*;
import java.util.*;
import android.speech.tts.TextToSpeech;
import android.speech.tts.UtteranceProgressListener;
import android.speech.tts.Voice;
import java.util.concurrent.*;
import org.json.*;

public final class ReaderActivity extends Activity {
    static final String HOST="appassets.androidplatform.net";
    final ExecutorService disk=Executors.newSingleThreadExecutor();
    final ConcurrentHashMap<String,byte[]> answers=new ConcurrentHashMap<>();
    android.widget.FrameLayout root;
    WebView view;
    int pending=-1;
    String kind;
    boolean pickingJSON;
    boolean live;
    @SuppressLint("SetJavaScriptEnabled")
    public void onCreate(Bundle state) {
        super.onCreate(state);
        view=new WebView(this);
        root=new android.widget.FrameLayout(this);
        root.addView(view,new android.widget.FrameLayout.LayoutParams(-1,-1));
        root.setBackgroundColor(Color.rgb(248,249,252));
        setContentView(root);
        view.setBackgroundColor(Color.rgb(248,249,252));
        root.setOnApplyWindowInsetsListener((v,in)->applyInsets(in));
        Window window=getWindow();
        window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
        window.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS);
        window.setStatusBarColor(Color.TRANSPARENT);
        if(Build.VERSION.SDK_INT>=29){
            window.setStatusBarContrastEnforced(false);
            window.setNavigationBarContrastEnforced(false);
            window.setNavigationBarColor(Color.TRANSPARENT);
        }
        if(Build.VERSION.SDK_INT>=30)window.setDecorFitsSystemWindows(false);
        else {
            View decor=window.getDecorView();
            decor.setSystemUiVisibility(decor.getSystemUiVisibility()|View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|(Build.VERSION.SDK_INT==29?View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION:0));
        }
        setCutout(true);
        WebSettings w=view.getSettings();
        w.setBlockNetworkLoads(true);
        w.setStandardFontFamily("sans-serif");
        w.setSansSerifFontFamily("sans-serif");
        new AtomicFile(new File(getFilesDir(),"user-sources.json")).delete();
        w.setJavaScriptEnabled(true);w.setDomStorageEnabled(true);w.setAllowFileAccess(false);w.setAllowContentAccess(false);
        w.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        w.setSupportMultipleWindows(false);w.setTextZoom(100);
        view.setWebViewClient(new WebViewClient(){
            public boolean shouldOverrideUrlLoading(WebView v,WebResourceRequest req){return true;}
            public WebResourceResponse shouldInterceptRequest(WebView v,WebResourceRequest req){
                Uri uri=req.getUrl();
                if(HOST.equals(uri.getHost()) && "https".equals(uri.getScheme())) {
                    try {
                        String p=uri.getPath().substring(1);
                        if(p.matches("reply/[0-9]+")) {
                            byte[] b=answers.remove(p.substring(6));
                            if(b!=null)return local("text/plain",new ByteArrayInputStream(b));
                        } else if(p.matches("page/[a-f0-9]{32}/[0-9]{1,5}")){
                            return local("image/jpeg",new ByteArrayInputStream(page(p.split("/"))));
                        } else if(p.startsWith("data/")){
                            File f=file(p.substring(5));
                            return local(p.endsWith(".jpg")?"image/jpeg":p.endsWith(".ttf")?"font/ttf":p.endsWith(".otf")?"font/otf":"text/plain",new FileInputStream(f));
                        } else if(!p.contains("..") && p.matches("[A-Za-z0-9_./-]+")){
                            String mime=p.endsWith(".html")?"text/html":p.endsWith(".css")?"text/css":p.endsWith(".js")?"application/javascript":p.endsWith(".png")?"image/png":p.endsWith(".jpg")?"image/jpeg":p.endsWith(".otf")?"font/otf":p.endsWith(".ttf")?"font/ttf":"application/json";
                            return local(mime,getAssets().open(p));
                        }
                    } catch(Exception ignored){}
                }
                return new WebResourceResponse("text/plain","utf-8",404,"Not Found",Collections.emptyMap(),new ByteArrayInputStream(new byte[0]));
            }
            public void onPageFinished(WebView v,String url){live=true;lastSafeArea="";root.requestApplyInsets();event("window.life&&life(true)");}
        });
        view.addJavascriptInterface(new Port(),"ReaderHost");
        view.loadUrl("https://"+HOST+"/index.html");
    }
    boolean extendCutout;
    String lastSafeArea="";
    void publishSafeArea(int left,int top,int right,int bottom){
        String pixels=left+","+top+","+right+","+bottom;
        if(!live||pixels.equals(lastSafeArea))return;
        lastSafeArea=pixels;
        event("window.readerInsets&&readerInsets("+pixels+")");
    }
    WindowInsets applyInsets(WindowInsets in){
        int l=0,t=0,r=0,b=0;
        if(Build.VERSION.SDK_INT>=28&&extendCutout){
            DisplayCutout cut=in.getDisplayCutout();
            if(cut==null&&root.getRootWindowInsets()!=null)cut=root.getRootWindowInsets().getDisplayCutout();
            if(cut!=null){
                l=cut.getSafeInsetLeft();t=cut.getSafeInsetTop();
                r=cut.getSafeInsetRight();b=cut.getSafeInsetBottom();
            }
        }
        if(Build.VERSION.SDK_INT>=30){
            // Paint the page under the cutout, but reserve navigation, IME and caption bars.
            int types=WindowInsets.Type.navigationBars()|WindowInsets.Type.captionBar()|WindowInsets.Type.ime();
            if(!extendCutout)types|=WindowInsets.Type.displayCutout();
            if(!hideStatus){
                android.graphics.Insets status=in.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars());
                t=Math.max(t,status.top);l=Math.max(l,status.left);r=Math.max(r,status.right);
            }
            android.graphics.Insets p=in.getInsets(types);
            int ime=in.getInsets(WindowInsets.Type.ime()).bottom;
            int mandatory=in.getInsets(WindowInsets.Type.mandatorySystemGestures()).bottom;
            root.setPadding(p.left,p.top,p.right,ime);
            int bottom=Math.max(b,Math.max(mandatory,p.bottom));
            publishSafeArea(Math.max(0,l-p.left),Math.max(0,t-p.top),Math.max(0,r-p.right),Math.max(0,bottom-ime));
            return WindowInsets.CONSUMED;
        }
        root.setPadding(0,0,0,0);
        if(!hideStatus)t=Math.max(t,Math.max(in.getStableInsetTop(),in.getSystemWindowInsetTop()));
        if(Build.VERSION.SDK_INT==29){
            l=Math.max(l,in.getSystemWindowInsetLeft());
            r=Math.max(r,in.getSystemWindowInsetRight());
            b=Math.max(b,Math.max(in.getSystemWindowInsetBottom(),in.getMandatorySystemGestureInsets().bottom));
        }
        publishSafeArea(l,t,r,b);
        return in;
    }
    void setCutout(boolean extend){
        if(Build.VERSION.SDK_INT<28||extendCutout==extend)return;
        extendCutout=extend;
        Window window=getWindow();
        WindowManager.LayoutParams params=window.getAttributes();
        params.layoutInDisplayCutoutMode=!extend?WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_DEFAULT:
            Build.VERSION.SDK_INT>=30?WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS:
            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
        window.setAttributes(params);
        if(!extend)publishSafeArea(0,0,0,0);
        root.requestApplyInsets();
    }
    WebResourceResponse local(String mime,InputStream s){
        return new WebResourceResponse(mime,mime.startsWith("text/")||mime.contains("javascript")||mime.contains("json")?"utf-8":null,200,"OK",Collections.singletonMap("Cache-Control","no-store"),s);
    }
    boolean pageKeys=false;
    boolean hideStatus;
    void applyStatusBar(){
        Window window=getWindow();
        if(Build.VERSION.SDK_INT>=30){
            WindowInsetsController bars=window.getInsetsController();
            if(bars==null)return;
            if(hideStatus){
                bars.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                bars.hide(WindowInsets.Type.statusBars());
            }else{
                bars.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_DEFAULT);
                bars.show(WindowInsets.Type.statusBars());
            }
        }else{
            View decor=window.getDecorView();
            int mask=View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY;
            if(hideStatus)window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            else window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            int flags=decor.getSystemUiVisibility();
            decor.setSystemUiVisibility(hideStatus?flags|mask:flags&~mask);
        }
        root.requestApplyInsets();
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused&&root!=null)root.post(this::applyStatusBar);
    }
    String windowTheme="";
    int heldKey=-1;
    @Override public boolean dispatchKeyEvent(KeyEvent e){
        int key=e.getKeyCode();
        if(key==KeyEvent.KEYCODE_VOLUME_UP||key==KeyEvent.KEYCODE_VOLUME_DOWN){
            if(e.getAction()==KeyEvent.ACTION_UP && heldKey==key){heldKey=-1;return true;}
            if(pageKeys && live && e.getAction()==KeyEvent.ACTION_DOWN){
                if(e.getRepeatCount()==0){
                    heldKey=key;
                    event(key==KeyEvent.KEYCODE_VOLUME_DOWN?"volumeTurn(1)":"volumeTurn(-1)");
                }
                return true;
            }
        }
        return super.dispatchKeyEvent(e);
    }
    void event(String code){runOnUiThread(()->{if(view!=null && live)view.evaluateJavascript(code,null);});}
    @Override protected void onPause(){event("window.life&&life(false)");super.onPause();}
    @Override protected void onResume(){super.onResume();root.post(this::applyStatusBar);event("window.life&&life(true)");}
    @Override public void onBackPressed(){
        if(!live){super.onBackPressed();return;}
        view.evaluateJavascript("window.backPress?backPress():false",r->{if(!"true".equals(r))moveTaskToBack(true);});
    }
    @Override protected void onDestroy(){live=false;if(speaker!=null){speaker.stop();speaker.shutdown();}disk.shutdown();if(view!=null)view.destroy();view=null;super.onDestroy();}
    File file(String name)throws IOException{
        if(!name.matches("[A-Za-z0-9_-]{1,110}\\.(txt|jpg|json|ttf|otf)"))throw new IOException("文件名无效");
        return new File(getFilesDir(),name);
    }
    void save(String key,byte[] bytes)throws IOException{
        AtomicFile f=new AtomicFile(file(key));FileOutputStream stream=f.startWrite();
        try{stream.write(bytes);f.finishWrite(stream);}catch(IOException e){f.failWrite(stream);throw e;}
    }
    // New books keep a compact table of contents. Older inline records still open.
    void writeLocal(String key,String value)throws Exception{
        if(value.length()>64000&&key.matches("b[a-f0-9]{32}_0_toc[.]json")){
            JSONArray toc=new JSONArray(value);
            File body=new File(getFilesDir(),key.substring(1,33)+".body");
            try(RandomAccessFile out=new RandomAccessFile(body,"rw")){
                out.seek(out.length());
                for(int i=0;i<toc.length();i++){
                    JSONObject item=toc.getJSONObject(i);
                    if(item.has("start")||!item.has("text"))continue;
                    byte[] bytes=item.getString("text").getBytes(StandardCharsets.UTF_8);
                    if(bytes.length==0||bytes.length>200000)continue;
                    item.put("start",out.getFilePointer()).put("length",bytes.length);
                    item.remove("text");out.write(bytes);
                }
            }
            value=toc.toString();
        }
        save(key,value.getBytes(StandardCharsets.UTF_8));
    }
    void reply(int id,String value,String err){
        String text=value==null?"":value;
        boolean large=text.length()>60000;
        if(large)answers.put(""+id,text.getBytes(StandardCharsets.UTF_8));
        event("window.receive&&receive("+id+","+JSONObject.quote(large?"":text)+","+JSONObject.quote(err==null?"":err)+","+large+")");
    }
    String decode(byte[] data){
        if(data.length>1&&((data[0]==-1&&data[1]==-2)||(data[0]==-2&&data[1]==-1)))return new String(data,StandardCharsets.UTF_16);
        try{return StandardCharsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(data)).toString();}
        catch(Exception e){return new String(data,Charset.forName("GB18030"));}
    }
    static byte[] bytes(InputStream input,int limit)throws IOException{
        if(input==null)throw new IOException("无法读取文件");
        try(InputStream in=input;ByteArrayOutputStream out=new ByteArrayOutputStream()){
            byte[] block=new byte[16384];int n;
            while((n=in.read(block))!=-1){
                if(out.size()+n>limit)throw new IOException("文件过大，请换用较小的文件");
                out.write(block,0,n);
            }
            return out.toByteArray();
        }
    }
    static byte[] jsonImage(Object item,int depth){
        if(depth>5)return null;
        if(item instanceof String){
            String text=(String)item;
            if(text.startsWith("data:image/"))text=text.substring(text.indexOf(',')+1);
            try{
                byte[] bytes=android.util.Base64.decode(text,android.util.Base64.DEFAULT);
                BitmapFactory.Options info=new BitmapFactory.Options();info.inJustDecodeBounds=true;
                BitmapFactory.decodeByteArray(bytes,0,bytes.length,info);
                if(info.outWidth>0&&info.outHeight>0)return bytes;
            }catch(IllegalArgumentException ignored){}
        }else if(item instanceof JSONObject){
            for(String key:new String[]{"image","background","wallpaper","base64","data","imageBase64","backgroundImage","images"}){
                byte[] data=jsonImage(((JSONObject)item).opt(key),depth+1);
                if(data!=null)return data;
            }
        }else if(item instanceof JSONArray){
            JSONArray list=(JSONArray)item;
            for(int i=0;i<Math.min(list.length(),32);i++){
                byte[] data=jsonImage(list.opt(i),depth+1);if(data!=null)return data;
            }
        }
        return null;
    }
    static byte[] wallpaperBytes(byte[] data)throws Exception{
        int n=0;
        while(n<data.length && n<128 && ((data[n]&255)<=32 || data[n]==-17 || data[n]==-69 || data[n]==-65))n++;
        if(n>=data.length || (data[n]!='{' && data[n]!='[' && data[n]!='"'))return data;
        try{
            Object json=new JSONTokener(new String(data,n,data.length-n,StandardCharsets.UTF_8)).nextValue();
            byte[] image=jsonImage(json,0);
            if(image!=null)return image;
        }catch(JSONException ignored){}
        throw new IOException("JSON 需包含 Base64 图片或图片数据地址");
    }
    void image(String key,byte[] data)throws Exception{
        BitmapFactory.Options opt=new BitmapFactory.Options();opt.inJustDecodeBounds=true;
        BitmapFactory.decodeByteArray(data,0,data.length,opt);
        if(opt.outWidth<=0||opt.outHeight<=0)throw new IOException(key.startsWith("paper")?"请选择 JPG、PNG 或内含图片的 JSON 文件":"封面文件不是可读取的图片");
        opt.inJustDecodeBounds=false;opt.inSampleSize=1;
        int limit=key.startsWith("paper")?2400:880;
        while(Math.max(opt.outWidth,opt.outHeight)/opt.inSampleSize>limit)opt.inSampleSize*=2;
        Bitmap b=BitmapFactory.decodeByteArray(data,0,data.length,opt);
        if(b==null)throw new IOException(key.startsWith("paper")?"无法读取这张背景图，请选择有效的 JPG 或 PNG":"无法读取这张封面，请选择有效图片");
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        try{
            if(!b.compress(Bitmap.CompressFormat.JPEG,92,out))throw new IOException("图片保存失败");
            save(key,out.toByteArray());
        }finally{b.recycle();}
    }
    void failed(int id,Exception e){
        String message=e.getMessage();
        reply(id,null,message==null?"无法读取本地文件":message);
    }
    @Override public void onConfigurationChanged(android.content.res.Configuration config){
        super.onConfigurationChanged(config);
        root.post(this::applyStatusBar);
        if(view!=null)view.evaluateJavascript("if(typeof systemChanged==='function')systemChanged()",null);
    }
    private TextToSpeech speaker;
    private boolean speechReady;
    private int speechGeneration;
    private volatile String voiceName="",voiceOptions="[]";
    private String phrase="";
    private float speed;
    private void playPhrase(){
        if(!speechReady||phrase.isEmpty())return;
        Locale language=phrase.matches("(?s).*[ぁ-ヿ].*")?Locale.JAPANESE:
                phrase.matches("(?s).*[㐀-鿿].*")?Locale.CHINESE:Locale.ENGLISH;
        Voice selected=null;
        if(speaker.getVoices()!=null)for(Voice voice:speaker.getVoices()){
            if(!voice.isNetworkConnectionRequired() && voice.getLocale().getLanguage().equals(language.getLanguage())
                    && (selected==null||voice.getQuality()>selected.getQuality()))selected=voice;
        }
        JSONArray voices=new JSONArray();
        if(speaker.getVoices()!=null)for(Voice v:speaker.getVoices()){
            if(v.isNetworkConnectionRequired())continue;
            voices.put(v.getName());
            if(v.getName().equals(voiceName))selected=v;
        }
        if(!voiceOptions.equals(voices.toString())){
            voiceOptions=voices.toString();
            event("window.refreshVoices&&refreshVoices()");
        }
        if(selected!=null&&speaker.setVoice(selected)==TextToSpeech.SUCCESS){
            speaker.setSpeechRate(speed);
            if(speaker.speak(phrase,TextToSpeech.QUEUE_FLUSH,null,String.valueOf(speechGeneration))==TextToSpeech.SUCCESS)return;
        }
        event("speechEnded("+speechGeneration+",false)");
    }
    private void speak(String value,float rate,int generation){
        speechGeneration=generation;phrase=value;speed=rate;
        if(speaker!=null){speaker.stop();playPhrase();return;}
        if(value.isEmpty())return;
        speaker=new TextToSpeech(this,status->runOnUiThread(()->{
            if(!live)return;
            if(status!=TextToSpeech.SUCCESS){speaker.shutdown();speaker=null;event("speechEnded("+speechGeneration+",false)");return;}
            speechReady=true;
            speaker.setOnUtteranceProgressListener(new UtteranceProgressListener(){
                public void onStart(String id){}
                public void onDone(String id){event("speechEnded("+id+",true)");}
                public void onError(String id){event("speechEnded("+id+",false)");}
            });
            playPhrase();
        }));
    }
    public final class Port {
        // Keep small libraries in Web Storage. Use an atomic private snapshot beyond its quota.
        @JavascriptInterface public String largeLibrary(){
            try{return new String(new AtomicFile(file("library-large.json")).readFully(),StandardCharsets.UTF_8);}
            catch(IOException missing){return "";}
        }
        @JavascriptInterface public boolean saveLargeLibrary(String data){
            try{save("library-large.json",data.getBytes(StandardCharsets.UTF_8));return true;}
            catch(IOException error){return false;}
        }
        @JavascriptInterface public String voiceList(){return voiceOptions;}
        @JavascriptInterface public void chooseVoice(String id){voiceName=id==null?"":id;}
        @JavascriptInterface public void speech(String value,float rate,int generation){
            runOnUiThread(()->speak(value,rate,generation));
        }

        @JavascriptInterface public void controls(boolean keys,boolean hide,boolean expand){
            runOnUiThread(()->{
                if(view==null)return;
                pageKeys=keys;
                hideStatus=hide;
                setCutout(expand);
                applyStatusBar();
            });
        }
        @JavascriptInterface public boolean systemDark(){
            return (getResources().getConfiguration().uiMode & android.content.res.Configuration.UI_MODE_NIGHT_MASK)==android.content.res.Configuration.UI_MODE_NIGHT_YES;
        }
        @JavascriptInterface public int battery(){return ((BatteryManager)getSystemService(BATTERY_SERVICE)).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);}
        @JavascriptInterface public void theme(String color,boolean dark){ paintWindow(color,dark,false); }
        @JavascriptInterface public void shelfTheme(String color,boolean dark){ paintWindow(color,dark,true); }
        private void paintWindow(String color,boolean dark,boolean shelf){
            runOnUiThread(()->{
                if(view==null)return;
                try {
                    String requested=color+dark+shelf;
                    if(requested.equals(windowTheme))return;
                    int bg=Color.parseColor(color);
                    int bottom=shelf?(dark?0xff0b1218:0xfff7f9fc):bg;
                    root.setBackgroundColor(bottom);
                    view.setBackgroundColor(bg);
                    getWindow().setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(bg));
                    getWindow().setStatusBarColor(Color.TRANSPARENT);
                    getWindow().setNavigationBarColor(Build.VERSION.SDK_INT>=29?Color.TRANSPARENT:bottom);
                    if(Build.VERSION.SDK_INT>=30){
                        WindowInsetsController bars=getWindow().getInsetsController();
                        int mask=WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS|WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                        if(bars!=null)bars.setSystemBarsAppearance(dark?0:mask,mask);
                    }else{
                        View decor=getWindow().getDecorView();
                        int mask=View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR|View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
                        decor.setSystemUiVisibility((decor.getSystemUiVisibility()&~mask)|(dark?0:mask));
                    }
                    windowTheme=requested;
                }catch(IllegalArgumentException ignored){}
            });
        }
        @JavascriptInterface public String wordBytes(String key,int start)throws IOException{
            if(!key.matches("[a-f0-9]{32}")||start<0||start%131072!=0)return "";
            try(RandomAccessFile f=new RandomAccessFile(new File(getFilesDir(),key+".word"),"r")){
                if(start>=f.length())return "";
                byte[] chunk=new byte[(int)Math.min(131072L,f.length()-start)];
                f.seek(start);f.readFully(chunk);
                return android.util.Base64.encodeToString(chunk,android.util.Base64.NO_WRAP);
            }
        }
        @JavascriptInterface public void call(int id,String op,String raw){
            if(op.equals("pick")){runOnUiThread(()->choose(id,raw));return;}
            disk.execute(()->{
                try{
                    JSONObject o=new JSONObject(raw);String k=o.optString("key"),r="";
                    switch(op){
                        case "folderNext":r=folderNext(o).toString();break;
                        case "finishImport":r=finishImport(k,o);break;
                        case "pdfText":
                            if(!k.matches("[a-f0-9]{32}"))throw new IOException("无效书籍");
                            if(Build.VERSION.SDK_INT<35)throw new IOException("PDF 文字提取需要 Android 15 或更新版本");
                            r=pdfText(k,o.getInt("index"));break;
                        case "section":
                            if(!k.matches("[a-f0-9]{32}"))throw new IOException("无效书籍");
                            r=new BookIndex(new File(getFilesDir(),k+".body")).read(o.getLong("start"),o.getInt("length"));break;
                        case "discard":
                            if(!k.matches("[a-z0-9]{1,65}"))throw new IOException("无效书籍");
                            file("b"+k+"_0_toc.json").delete();
                            new File(getFilesDir(),k+".pages").delete();
                            new File(getFilesDir(),k+".body").delete();
                            new File(getFilesDir(),k+".import").delete();
                            new File(getFilesDir(),k+".word").delete();
                            break;
                        case "write":writeLocal(k,o.getString("value"));break;
                        case "erase":file(k).delete();break;
                        default:throw new IOException("无效请求");
                    }
                    reply(id,r,null);
                }catch(Exception e){failed(id,e);}
            });
        }
    }
    void choose(int id,String raw){
        try{
            if(pending>=0){reply(id,null,"请先完成上次选择");return;}
            JSONObject options=new JSONObject(raw);
            kind=options.getString("kind");
            pickingJSON=kind.startsWith("paper")&&"json".equals(options.optString("format"));
            pending=id;
            if(kind.equals("folder")){
                startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),32);
                return;
            }
            if(kind.endsWith(".jpg")&&"album".equals(options.optString("format"))){
                if(Build.VERSION.SDK_INT>=33){
                    try{
                        startActivityForResult(new Intent(android.provider.MediaStore.ACTION_PICK_IMAGES).setType("image/*"),32);
                        return;
                    }catch(ActivityNotFoundException ignored){}
                }
                try{
                    startActivityForResult(new Intent(Intent.ACTION_PICK).setType("image/*"),32);
                    return;
                }catch(ActivityNotFoundException ignored){}
            }
            Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
            i.setType(kind.endsWith(".jpg")&&!kind.startsWith("paper")?"image/*":"*/*");
            if(kind.startsWith("paper"))i.putExtra(Intent.EXTRA_MIME_TYPES,pickingJSON
                ?new String[]{"application/json","text/json","text/plain","application/octet-stream"}
                :new String[]{"image/*","application/octet-stream"});
            startActivityForResult(i,32);
        }catch(Exception e){pending=-1;failed(id,e);}
    }
    @Override protected void onActivityResult(int code,int status,Intent intent){
        super.onActivityResult(code,status,intent);
        if(code!=32||pending<0)return;
        int id=pending;String mode=kind;boolean json=pickingJSON;pending=-1;pickingJSON=false;
        if(status!=RESULT_OK||intent==null||intent.getData()==null){reply(id,null,"cancel");return;}
        Uri u=intent.getData();
        disk.execute(()->{
            try{
                if(mode.equals("folder")){reply(id,scanFolder(u).toString(),null);return;}
                if(mode.equals("book")){reply(id,hashedBook(u,false).toString(),null);return;}
                boolean font=mode.equals("font");
                byte[] b=bytes(getContentResolver().openInputStream(u),font?100000000:mode.endsWith(".jpg")?40000000:20000000);
                if(mode.endsWith(".jpg")){image(mode,json?wallpaperBytes(b):b);reply(id,mode,null);return;}
                String name="本地书籍";
                try(Cursor c=getContentResolver().query(u,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)){if(c!=null&&c.moveToFirst())name=c.getString(0);}
                if(font){
                    int header=b.length<12?0:java.nio.ByteBuffer.wrap(b).getInt();
                    if(header!=0x00010000 && header!=0x4f54544f)throw new IOException("请选择可用的 TTF 或 OTF 字体");
                    String key="font"+UUID.nameUUIDFromBytes(b)+(header==0x4f54544f?".otf":".ttf");
                    save(key,b);
                    reply(id,new JSONObject().put("name",name).put("key",key).toString(),null);
                }else reply(id,new JSONObject().put("name",name).put("text",decode(b)).toString(),null);
            }catch(Exception e){failed(id,e);}
        });
    }

    // Only URIs returned by the system provider for the chosen tree are consumed.
    private final Map<Uri,String> folders=new HashMap<>();
    private final Deque<Uri> queuedBooks=new ArrayDeque<>();
    private final Set<String> knownBooks=new HashSet<>();
    private static final String BOOK_EXT="epub|epubd|equb|fb2|fbz|mobi|azw|azw3|prc|pdb|pdf|cbz|doc|docx|docm|dotx|odt|ott|txt|text|md|markdown|mdown|mkd|rst|org|asciidoc|adoc|tex|rtf|html|htm|xhtml|xht|shtml";

    JSONObject scanFolder(Uri tree)throws Exception{
        queuedBooks.clear();folders.clear();
        Map<String,String> paths=new HashMap<>();
        String root=DocumentsContract.getTreeDocumentId(tree);
        paths.put(root,new File(root).getName().replaceFirst("^.*:",""));
        knownBooks.clear();
        Deque<String> todo=new ArrayDeque<>();
        Set<String> seen=new HashSet<>();
        todo.add(DocumentsContract.getTreeDocumentId(tree));
        String[] fields={DocumentsContract.Document.COLUMN_DOCUMENT_ID,OpenableColumns.DISPLAY_NAME,DocumentsContract.Document.COLUMN_MIME_TYPE};
        int errors=0;
        while(!todo.isEmpty()){
            String parent=todo.remove();
            if(!seen.add(parent))continue;
            Uri children=DocumentsContract.buildChildDocumentsUriUsingTree(tree,parent);
            try(Cursor c=getContentResolver().query(children,fields,null,null,null)){
                if(c==null){errors++;continue;}
                while(c.moveToNext()){
                    String id=c.getString(0),name=c.getString(1);
                    if(id==null||name==null||name.startsWith(".")||name.equals("__MACOSX"))continue;
                    if(DocumentsContract.Document.MIME_TYPE_DIR.equals(c.getString(2))){todo.add(id);paths.put(id,paths.get(parent)+"/"+name);}
                    else if(name.toLowerCase(Locale.ROOT).matches(".*\\.("+BOOK_EXT+")"))
                        {Uri uri=DocumentsContract.buildDocumentUriUsingTree(tree,id);queuedBooks.add(uri);folders.put(uri,paths.get(parent));}
                }
            }catch(RuntimeException denied){errors++;}
        }
        return new JSONObject().put("count",queuedBooks.size()).put("errors",errors);
    }
    JSONObject folderNext(JSONObject options)throws Exception{
        JSONArray hashes=options.optJSONArray("known");
        if(hashes!=null)for(int i=0;i<hashes.length();i++)knownBooks.add(hashes.getString(i));
        if(options.has("added"))knownBooks.add(options.getString("added"));
        Uri uri=queuedBooks.remove();return hashedBook(uri,true).put("folder",folders.remove(uri));
    }
    JSONObject hashedBook(Uri uri,boolean batch)throws Exception{
        java.security.MessageDigest digest=java.security.MessageDigest.getInstance("SHA-256");
        try(InputStream in=getContentResolver().openInputStream(uri)){
            if(in==null)throw new IOException("文件不可用");
            byte[] buffer=new byte[65536];int total=0,n;
            while((n=in.read(buffer))!=-1){
                if((total+=n)>FILE_LIMIT)throw new IOException("请选择 256 MB 以内的文档");
                digest.update(buffer,0,n);
            }
        }
        String hash=android.util.Base64.encodeToString(digest.digest(),android.util.Base64.NO_WRAP);
        if(batch&&knownBooks.contains(hash))return new JSONObject().put("duplicate",true);
        return importBook(uri).put("fileHash",hash);
    }
    private static final String IMAGES=".*\\.(jpg|jpeg|png|webp|bmp|gif)";
    private static final String PACKS="epub|epubd|equb|zip|fbz|odt|ods|odp|ott|docx|docm|dotx|pptx|pptm|ppsx|xlsx|xlsm|cbz";
    private static final int TEXT_LIMIT=24000000;
    private static final int FILE_LIMIT=256000000;

    // No archive paths are ever used as local filenames.
    private List<String> images(java.util.zip.ZipFile zip) throws IOException {
        if(zip.size()>10000)throw new IOException("压缩包内文件过多");
        List<String> names=new ArrayList<>();
        Enumeration<? extends java.util.zip.ZipEntry> it=zip.entries();
        while(it.hasMoreElements()){
            String n=it.nextElement().getName();
            if(!n.startsWith("__MACOSX/")&&n.toLowerCase(Locale.ROOT).matches(IMAGES))names.add(n);
        }
        android.icu.text.RuleBasedCollator numeric=(android.icu.text.RuleBasedCollator)android.icu.text.Collator.getInstance(Locale.ROOT);
        numeric.setNumericCollation(true);
        Collections.sort(names,numeric::compare);
        return names;
    }
    private static JSONArray sections(List<BookIndex.Part> list)throws JSONException{
        JSONArray result=new JSONArray();
        for(BookIndex.Part p:list)result.put(new JSONObject().put("title",p.title).put("start",p.start).put("length",p.length));
        return result;
    }
    private String finishImport(String id,JSONObject o)throws Exception{
        if(!id.matches("[a-f0-9]{32}"))throw new IOException("无效书籍");
        File source=new File(getFilesDir(),id+".import");
        String key="cover"+id+".jpg";
        new File(getFilesDir(),id+".word").delete();
        if(!source.exists()){
            String encoded=o.optString("embedded");
            if(encoded.isEmpty()||encoded.length()>8500000)return "";
            try{image(key,android.util.Base64.decode(encoded,android.util.Base64.DEFAULT));return key;}
            catch(Exception ignored){return "";}
        }
        try(java.util.zip.ZipFile zip=new java.util.zip.ZipFile(source)){
            if(o.optBoolean("imageOnly")){
                int count=images(zip).size();
                if(count<1||!source.renameTo(new File(getFilesDir(),id+".pages")))throw new IOException("图册无法保存");
                byte[] first=page(new String[]{"page",id,"0"});
                try{image(key,first);}catch(Exception ignored){return "";}
                return key;
            }
            if(o.optBoolean("inlineImages")&&!source.renameTo(new File(getFilesDir(),id+".pages")))throw new IOException("插图暂存失败");
            JSONArray covers=o.optJSONArray("covers");
            if(covers!=null)for(int i=0;i<Math.min(12,covers.length());i++){
                java.util.zip.ZipEntry e=zip.getEntry(covers.getString(i));
                if(e==null||e.getSize()>24000000)continue;
                try{image(key,bytes(zip.getInputStream(e),24000000));return key;}catch(Exception ignored){}
            }
            return "";
        }finally{source.delete();}
    }
    JSONObject importBook(Uri uri)throws Exception{
        String name=null;
        try(Cursor c=getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)){
            if(c!=null&&c.moveToFirst())name=c.getString(0);
        }
        if(name==null)name="本地书籍";
        if(!name.contains(".")||!name.toLowerCase(Locale.ROOT).matches(".*\\.(epub|epubd|equb|zip|docx?|cbz|pdf)")){
            try(DataInputStream probe=new DataInputStream(getContentResolver().openInputStream(uri))){
                if(probe.readInt()==0x504b0304&&!name.toLowerCase(Locale.ROOT).matches(".*\\.("+PACKS+")"))name+=".zip";
            }catch(IOException ignored){}
        }
        String ext=name.substring(name.lastIndexOf('.')+1).toLowerCase(Locale.ROOT);
        String key=UUID.randomUUID().toString().replace("-","");
        JSONObject f=new JSONObject().put("name",name).put("id",key);
        boolean pack=ext.matches(PACKS);
        boolean text=ext.matches("txt|text|md|markdown|rst|log|csv|tsv|html|htm|xhtml");
        if(!pack&&!text&&!ext.equals("doc")&&!ext.equals("pdf")&&!name.toLowerCase(Locale.ROOT).matches(IMAGES)){
            byte[] b=bytes(getContentResolver().openInputStream(uri),TEXT_LIMIT);
            if(ext.matches("mobi|azw|azw3|prc|pdb"))return f.put("binary",android.util.Base64.encodeToString(b,android.util.Base64.NO_WRAP));
            return f.put("text",decode(b));
        }
        File file=new File(getFilesDir(),key+".pages"),body=new File(getFilesDir(),key+".body");
        BookIndex index=new BookIndex(body);
        boolean keep=false;
        try{
            try(InputStream in=getContentResolver().openInputStream(uri);OutputStream out=new FileOutputStream(file)){
                if(in==null)throw new IOException("文件不可用");
                byte[] buf=new byte[65536];int len=0,n;
                while((n=in.read(buf))!=-1){
                    if((len+=n)>FILE_LIMIT)throw new IOException("请选择 256 MB 以内的文档");
                    out.write(buf,0,n);
                }
            }
            if(text){
                if(file.length()<=2000000)return f.put("text",decode(bytes(new FileInputStream(file),2000000)));
                JSONArray parts=sections(index.append(new FileInputStream(file),ext.matches("x?html?"),"正文",FILE_LIMIT));
                if(parts.length()==0)throw new IOException("未找到正文");
                return f.put("chapters",parts);
            }
            if(ext.equals("doc")){
                try(DataInputStream in=new DataInputStream(new FileInputStream(file))){pack=in.readInt()==0x504b0304;}
                if(!pack){
                    f.put("wordSize",file.length());
                    if(!file.renameTo(new File(getFilesDir(),key+".word")))throw new IOException("文档暂存失败");
                    return f;
                }
            }
            int count=1;
            if(ext.equals("pdf")){
                try(ParcelFileDescriptor fd=ParcelFileDescriptor.open(file,ParcelFileDescriptor.MODE_READ_ONLY);
                    android.graphics.pdf.PdfRenderer pdf=new android.graphics.pdf.PdfRenderer(fd)){
                    count=pdf.getPageCount();
                }
            }else if(pack){
                try(java.util.zip.ZipFile zip=new java.util.zip.ZipFile(file)){
                    if(zip.size()>10000)throw new IOException("压缩包内文件过多");
                    JSONObject content=new JSONObject(),large=new JSONObject();
                    long remaining=180000000,inline=0;
                    Enumeration<? extends java.util.zip.ZipEntry> it=zip.entries();
                    while(!ext.equals("cbz")&&it.hasMoreElements()){
                        java.util.zip.ZipEntry e=it.nextElement();String n=e.getName();
                        if(e.isDirectory()||n.startsWith("__MACOSX/")||!n.toLowerCase(Locale.ROOT).matches(".*\\.(xml|opf|ncx|xht|x?html?|txt|fb2|md|markdown|svg|rels)"))continue;
                        if(n.endsWith(".rels")&&!n.equals("word/_rels/document.xml.rels"))continue;
                        long size=e.getSize();
                        if(content.has(n)||large.has(n)||size<0||(remaining-=size)<0)throw new IOException("压缩包异常或解压后过大");
                        boolean section=n.equals("word/document.xml")||((ext.startsWith("epub")||ext.equals("equb")||ext.equals("zip"))&&n.toLowerCase(Locale.ROOT).matches(".*\\.(x?html?|xht)"));
                        boolean navigation=n.toLowerCase(Locale.ROOT).matches("(.*/)?(toc|nav|navigation|contents)\\.x?html?");
                        if(section&&(size>2000000||(!navigation&&inline+size>6000000))){
                            large.put(n,sections(index.append(zip.getInputStream(e),true,new File(n).getName(),(int)size)));
                        }else{
                            if((inline+=size)>TEXT_LIMIT)throw new IOException("文档结构过大，请转换为 PDF");
                            content.put(n,decode(bytes(zip.getInputStream(e),(int)size)));
                        }
                    }
                    if(!ext.equals("cbz")&&(!ext.equals("zip")||content.length()+large.length()>0)){
                        List<String> pictures=images(zip);
                        if(!pictures.isEmpty()&&!file.renameTo(new File(getFilesDir(),key+".import")))throw new IOException("文档暂存失败");
                        return f.put("files",content).put("sections",large).put("images",new JSONArray(pictures));
                    }
                    count=images(zip).size();
                }
            }
            if(count<1||count>10000)throw new IOException("未找到可读页面或页数超过限制");
            byte[] first=page(new String[]{"page",key,"0"});
            try{image("cover"+key+".jpg",first);f.put("autoPhoto","cover"+key+".jpg");}catch(Exception ignored){}
            JSONArray toc=new JSONArray();
            for(int i=1;i<=count;i++)toc.put(new JSONObject().put("title","第 "+i+" 页"));
            keep=true;
            return f.put("pdf",ext.equals("pdf")).put("fixed",true).put("chapters",toc);
        }catch(Exception e){
            body.delete();new File(getFilesDir(),key+".import").delete();
            if(e instanceof SecurityException)throw new IOException("文档已加密或无权访问");
            throw e;
        }
        finally{if(!keep)file.delete();}
    }
    @android.annotation.TargetApi(35)
    private String pdfText(String id,int index)throws Exception{
        File file=new File(getFilesDir(),id+".pages");
        try(ParcelFileDescriptor fd=ParcelFileDescriptor.open(file,ParcelFileDescriptor.MODE_READ_ONLY);
            android.graphics.pdf.PdfRenderer pdf=new android.graphics.pdf.PdfRenderer(fd);
            android.graphics.pdf.PdfRenderer.Page page=pdf.openPage(index)){
            StringBuilder out=new StringBuilder();
            for(android.graphics.pdf.content.PdfPageTextContent item:page.getTextContents()){
                out.append(item.getText()).append('\n');
                if(out.length()>100000)break;
            }
            return out.toString();
        }
    }
    synchronized byte[] page(String[] parts)throws Exception{
        File file=new File(getFilesDir(),parts[1]+".pages");
        int index=Integer.parseInt(parts[2]),header;
        try(DataInputStream s=new DataInputStream(new FileInputStream(file))){header=s.readInt();}
        Bitmap b=null;
        try{
            if(header==0x25504446){
                try(ParcelFileDescriptor fd=ParcelFileDescriptor.open(file,ParcelFileDescriptor.MODE_READ_ONLY);
                    android.graphics.pdf.PdfRenderer pdf=new android.graphics.pdf.PdfRenderer(fd);
                    android.graphics.pdf.PdfRenderer.Page p=pdf.openPage(index)){
                    float scale=2400f/Math.max(p.getWidth(),p.getHeight());
                    b=Bitmap.createBitmap(Math.max(1,Math.round(p.getWidth()*scale)),Math.max(1,Math.round(p.getHeight()*scale)),Bitmap.Config.ARGB_8888);
                    b.eraseColor(Color.WHITE);
                    p.render(b,null,null,android.graphics.pdf.PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
                }
            }else{
                byte[] data;
                if(header==0x504b0304){
                    try(java.util.zip.ZipFile zip=new java.util.zip.ZipFile(file)){
                        String n=images(zip).get(index);
                        data=bytes(zip.getInputStream(zip.getEntry(n)),24000000);
                    }
                }else data=bytes(new FileInputStream(file),24000000);
                BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;
                BitmapFactory.decodeByteArray(data,0,data.length,o);
                o.inJustDecodeBounds=false;o.inSampleSize=1;
                while(Math.max(o.outWidth,o.outHeight)/o.inSampleSize>2600)o.inSampleSize*=2;
                b=BitmapFactory.decodeByteArray(data,0,data.length,o);
            }
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            if(b==null||!b.compress(Bitmap.CompressFormat.JPEG,92,out))throw new IOException("页面无法解码");
            return out.toByteArray();
        }finally{if(b!=null)b.recycle();}
    }
}
