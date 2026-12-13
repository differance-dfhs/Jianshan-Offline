import Foundation

struct Issue: LocalizedError {
    let errorDescription: String?
    init(_ text:String) { errorDescription = text }
}
extension String {
    var clean: String { trimmingCharacters(in:.whitespacesAndNewlines) }
}
struct Chapter: Codable {
    var title: String
    var text: String = ""
}
extension String {
    var normalizedTitle:String {
        let plain = self.clean.replacingOccurrences(of:"(?i)[（\\[【(](?:完本|完结|精校版|完整版|全文阅读|无删减|连载中|小说|正版)[）\\]】)]$",with:"",options:.regularExpression)
        let folded = plain.folding(options:[.widthInsensitive,.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"zh_CN"))
        let simplified = folded.applyingTransform(StringTransform("Traditional-Simplified"),reverse:false) ?? folded
        return simplified.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
}
import ImageIO
import JavaScriptCore
import zlib

// Central-directory sizes let us bound decompression before allocating. No path is extracted.
private struct BookArchive {
    let data:Data
    struct Item { let offset:Int, size:Int, length:Int, method:Int, crc:UInt32 }
    private var items=[String:Item]()
    var names:[String] { Array(items.keys) }
    static let bad=Issue("压缩文档损坏、已加密或格式不支持")
    init(_ bytes:Data) throws {
        data=bytes
        guard bytes.count>=22 else { throw Self.bad }
        let end=bytes.count-22
        guard let e=stride(from:end,through:max(0,end-65535),by:-1).first(where:{
            bytes.le32($0)==0x06054b50 && $0+bytes.le16($0+20)==end
        }) else { throw Self.bad }
        let count=bytes.le16(e+10)
        var p=bytes.le32(e+16)
        guard count<=10000, p+bytes.le32(e+12)<=e else { throw Self.bad }
        for _ in 0..<count {
            guard p+46<=e,bytes.le32(p)==0x02014b50,bytes.le16(p+8)&1==0 else { throw Self.bad }
            let len=bytes.le16(p+28), next=p+46+len+bytes.le16(p+30)+bytes.le16(p+32)
            let local=bytes.le32(p+42)
            guard next<=e,local+30<=e,bytes.le32(local)==0x04034b50 else { throw Self.bad }
            let key=String(decoding:bytes[p+46..<p+46+len],as:UTF8.self)
            let offset=local+30+bytes.le16(local+26)+bytes.le16(local+28)
            let size=bytes.le32(p+20),length=bytes.le32(p+24)
            guard offset+size<=e,items[key]==nil else { throw Self.bad }
            if !key.hasSuffix("/") && !key.hasPrefix("__MACOSX/") {
                items[key]=Item(offset:offset,size:size,length:length,method:bytes.le16(p+10),crc:UInt32(bytes.le32(p+16)))
            }
            p=next
        }
        if items["META-INF/encryption.xml"] != nil { throw Issue("不支持加密文档") }
    }
    func read(_ name:String,limit:Int) throws -> Data {
        guard let i=items[name],i.length<=limit else { throw Issue("文件缺失或解压后超过大小限制") }
        let output:Data
        if i.method==0 && i.size==i.length {
            output=data.subdata(in:i.offset..<i.offset+i.size)
        } else if i.method==8 {
            var bytes=Data(count:i.length+1)
            try data.withUnsafeBytes { (input:UnsafeRawBufferPointer) in
                try bytes.withUnsafeMutableBytes { (out:UnsafeMutableRawBufferPointer) in
                    var z=z_stream()
                    guard inflateInit2_(&z,-MAX_WBITS,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK else { throw Self.bad }
                    defer { inflateEnd(&z) }
                    z.next_in=UnsafeMutablePointer(mutating:input.bindMemory(to:UInt8.self).baseAddress!.advanced(by:i.offset))
                    z.avail_in=UInt32(i.size)
                    z.next_out=out.bindMemory(to:UInt8.self).baseAddress!
                    z.avail_out=UInt32(out.count)
                    guard inflate(&z,Z_FINISH)==Z_STREAM_END, z.total_out==i.length else { throw Self.bad }
                }
            }
            bytes.removeLast()
            output=bytes
        } else { throw Self.bad }
        let sum=output.withUnsafeBytes { crc32(0,$0.bindMemory(to:UInt8.self).baseAddress,UInt32($0.count)) }
        guard sum==i.crc else { throw Self.bad }
        return output
    }
}
private extension Data {
    func le16(_ n:Int)->Int { Int(self[n]) | Int(self[n+1])<<8 }
    func le32(_ n:Int)->Int { le16(n) | le16(n+2)<<16 }
}

enum LocalFile {
    static let images:Set<String>=["jpg","jpeg","png","gif","bmp","webp"]
    static let archives:Set<String>=["epub","zip","fbz","odt","ods","odp","ott","docx","docm","dotx","pptx","pptm","ppsx","xlsx","xlsm","cbz"]
    static let textParts:Set<String>=["xml","opf","xhtml","html","xht","htm","txt","fb2","md","markdown"]
    static func file(_ url:URL,limit:Int=20_000_000) throws -> Data {
        guard url.isFileURL else { throw Issue("请选择本地文件") }
        let access=url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size<=limit else { throw Issue("文件超过 \(limit/1_000_000) MB") }
        return try Data(contentsOf:url,options:.mappedIfSafe)
    }
    static func decode(_ data:Data)throws -> String {
        if data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]),let t=String(data:data,encoding:.utf16) { return t }
        let gb=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let t=String(data:data,encoding:.utf8) ?? String(data:data,encoding:gb) else { throw Issue("无法解码，请使用 UTF-8、UTF-16 或 GB18030") }
        return t
    }
    static func readBook(_ url:URL)throws -> (Book,[Chapter]) {
        let ext=url.pathExtension.lowercased()
        var book=Book(title:url.deletingPathExtension().lastPathComponent,author:"本地书籍",art:Int.random(in:1...6))
        let packed=archives.contains(ext)
        let data=try file(url,limit:ext=="pdf" || packed ? 150_000_000:images.contains(ext) ? 24_000_000:16_000_000)
        var payload:[String:Any]=["name":url.lastPathComponent]
        var pages=[String]()
        if packed {
            let zip=try BookArchive(data)
            var files=[String:String](),remaining=16_000_000
            for name in zip.names {
                let suffix=(name as NSString).pathExtension.lowercased()
                if images.contains(suffix) { pages.append(name) }
                if ext != "cbz" && textParts.contains(suffix) {
                    let bytes=try zip.read(name,limit:remaining)
                    remaining-=bytes.count
                    files[name]=try decode(bytes)
                }
            }
            if ext=="cbz" || (ext=="zip" && files.isEmpty) {
                pages.sort { $0.localizedStandardCompare($1) == .orderedAscending }
                guard !pages.isEmpty else { throw Issue("未找到图片页") }
            } else { pages=[];payload["files"]=files }
        } else if ext=="pdf" {
            guard let source=CGDataProvider(data:data as CFData),let pdf=CGPDFDocument(source),pdf.isUnlocked,(1...10000).contains(pdf.numberOfPages) else { throw Issue("无法打开 PDF，请检查文件是否损坏或加密") }
            pages=Array(repeating:"pdf",count:pdf.numberOfPages)
        } else if images.contains(ext) { pages=["image"] }
        else if ["mobi","azw","azw3","prc","pdb"].contains(ext) { payload["binary"]=data.base64EncodedString() }
        else { payload["text"]=try decode(data) }
        if !pages.isEmpty {
            book.fixed=true
            let dest=Disk.folder.appendingPathComponent(book.id+"-pages")
            try FileManager.default.createDirectory(at:Disk.folder,withIntermediateDirectories:true)
            try data.write(to:dest,options:.atomic)
            let list=pages.enumerated().map { Chapter(title:"第 \($0.offset+1) 页",text:$0.element) }
            do { _=try render(book,list[0],0) } catch { Disk.discard(book);throw error }
            return (book,list)
        }
        // The only executable code comes from our bundled parser. Document data is an argument.
        guard let script=Resources.url("books","js"),let context=JSContext() else { throw Issue("找不到本地解析器") }
        context.evaluateScript(try String(contentsOf:script,encoding:.utf8))
        let result=context.objectForKeyedSubscript("parseBook")?.call(withArguments:[payload])
        if let ex=context.exception { throw Issue(ex.toString() ?? "文档解析失败") }
        guard let dict=result?.toDictionary(),let items=dict["chapters"] as? [[String:String]],!items.isEmpty else { throw Issue("未找到可读正文") }
        if let t=dict["title"] as? String,!t.clean.isEmpty { book.title=t }
        if let a=dict["author"] as? String,!a.clean.isEmpty { book.author=a }
        return (book,items.map{Chapter(title:$0["title"] ?? "正文",text:$0["text"] ?? "")})
    }
    static func render(_ book:Book,_ chapter:Chapter,_ index:Int)throws -> CGImage {
        let url=Disk.folder.appendingPathComponent(book.dataID+"-pages")
        let bad=Issue("这一页无法显示")
        if chapter.text=="pdf" {
            guard let pdf=CGPDFDocument(url as CFURL),let page=pdf.page(at:index+1) else { throw bad }
            let size=page.getBoxRect(.cropBox).size
            guard size.width>0,size.height>0,size.width.isFinite,size.height.isFinite else { throw bad }
            let k:CGFloat=2400/max(size.width,size.height)
            var w=max(1,Int(size.width*k)),h=max(1,Int(size.height*k))
            if page.rotationAngle%180 != 0 { swap(&w,&h) }
            guard let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { throw bad }
            let bounds=CGRect(x:0,y:0,width:w,height:h)
            c.setFillColor(gray:1,alpha:1);c.fill(bounds)
            c.concatenate(page.getDrawingTransform(.cropBox,rect:bounds,rotate:0,preserveAspectRatio:true))
            c.drawPDFPage(page)
            guard let image=c.makeImage() else { throw bad }
            return image
        }
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        let input=chapter.text=="image" ? bytes:try BookArchive(bytes).read(chapter.text,limit:24_000_000)
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2400]
        guard let src=CGImageSourceCreateWithData(input as CFData,nil),let img=CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else { throw bad }
        return img
    }
}
