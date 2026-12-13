package org.jianshan.reader.open;

import java.io.*;
import java.nio.charset.*;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.regex.*;

// Only this table of byte ranges crosses the WebView bridge for large documents.
final class BookIndex {
    private static final Pattern HEADING=Pattern.compile("(?im)^[ \\t　]*(?:第[零一二三四五六七八九十百千万两〇\\d]+[部卷回章节篇]|chapter\\s+[ivxlcdm\\d]+\\b|#{1,6} )[^\\r\\n]{0,82}$");
    private final File dest;
    private int count=0;
    BookIndex(File dest){this.dest=dest;}
    static final class Part {
        final String title;
        final long start;
        final int length;
        Part(String title,long start,int length){this.title=title;this.start=start;this.length=length;}
    }
    private static Charset charset(BufferedInputStream in)throws IOException{
        in.mark(65536);
        byte[] bytes=new byte[32768];int n=in.read(bytes);in.reset();
        if(n>=2&&((bytes[0]==-1&&bytes[1]==-2)||(bytes[0]==-2&&bytes[1]==-1)))return StandardCharsets.UTF_16;
        if(n>0)for(int cut=0;cut<=Math.min(n-1,3);cut++){
            try{StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes,0,n-cut));return StandardCharsets.UTF_8;}
            catch(CharacterCodingException ignored){}
        }
        return Charset.forName("GB18030");
    }
    private int store(RandomAccessFile out,List<Part> toc,String title,int part,String s)throws IOException{
        s=s.trim();if(s.isEmpty())return part;
        byte[] b=s.getBytes(StandardCharsets.UTF_8);
        long start=out.getFilePointer();
        if(++count>32000||b.length>200000||start+b.length>300000000)throw new IOException("文档展开后过大");
        out.write(b);
        toc.add(new Part(part==1?title:title+" · "+part,start,b.length));return part+1;
    }
    List<Part> append(InputStream input,boolean markup,String title,int max)throws IOException{
        List<Part> toc=new ArrayList<>();
        try(BufferedInputStream in=new BufferedInputStream(input);Reader r=new InputStreamReader(in,charset(in));
            RandomAccessFile out=new RandomAccessFile(dest,"rw")){
            out.seek(out.length());
            char[] buf=new char[16384];int used=0,part=1,total=0;
            boolean inside=false;
            while(true){
                int n=r.read(buf,used,buf.length-used);
                if(n<0&&used==0)break;
                if(n>0){used+=n;total+=n;if(total>max)throw new IOException("文档展开后过大");}
                if(used<buf.length&&n>=0)continue;
                int end=used;
                if(n>=0){
                    for(int j=end-1;j>used/2;j--)if(buf[j]=='\n'){end=j+1;break;}
                    if(Character.isHighSurrogate(buf[end-1]))end--;
                }
                String s=new String(buf,0,end);
                used-=end;System.arraycopy(buf,end,buf,0,used);
                if(s.startsWith("\ufeff"))s=s.substring(1);
                if(markup){
                    if(inside)s="<"+s;
                    int last=s.lastIndexOf('<');
                    inside=last>s.lastIndexOf('>');
                    if(inside)s=s.substring(0,last);
                    s=s.replaceAll("(?i)</(?:\\w+:)?(?:p|h[1-6]|div|tr)>|<br\\b[^>]*>","\n")
                        .replaceAll("<[^>]*>","").replace("&lt;","<").replace("&gt;",">")
                        .replace("&quot;","\"").replace("&apos;","'").replace("&nbsp;"," ").replace("&amp;","&");
                }
                Matcher m=HEADING.matcher(s);int first=0;
                while(m.find()){
                    store(out,toc,title,part,s.substring(first,m.start()));
                    title=m.group().trim();part=1;first=m.end();
                }
                part=store(out,toc,title,part,s.substring(first));
            }
        }
        return toc;
    }
    String read(long start,int length)throws IOException{
        if(start<0||length<1||length>200000)throw new IOException("无效章节");
        try(RandomAccessFile in=new RandomAccessFile(dest,"r")){
            in.seek(start);byte[] buf=new byte[length];in.readFully(buf);return new String(buf,StandardCharsets.UTF_8);
        }
    }
}
