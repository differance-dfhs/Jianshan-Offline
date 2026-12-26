import SwiftUI
import CoreText
import PhotosUI
import ImageIO
import UniformTypeIdentifiers

enum ReadingFonts {
    struct Face:Codable {
        let name:String
        let postscript:String
        var file:String?=nil
    }
    static let standard=[
        Face(name:"系统字体",postscript:"PingFangSC-Regular"),
        Face(name:"苹方中黑",postscript:"PingFangSC-Medium"),
    ]
    static var directory:URL {
        #if os(macOS)
        if let root=ProcessInfo.processInfo.environment["FOLIO_FONTS"] { return URL(fileURLWithPath:root) }
        #endif
        return URL.documentsDirectory.appendingPathComponent("ReaderFonts",isDirectory:true)
    }
    private static var indexURL: URL { directory.appendingPathComponent("faces.json") }
    private static var custom:[Face] = (try? JSONDecoder().decode([Face].self,from:Data(contentsOf:indexURL))) ?? []
    static var faces:[Face] { standard+custom }
    static func importFile(_ url:URL) throws -> Int {
        let access=url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext=url.pathExtension.lowercased()
        guard ["ttf","otf","ttc","otc"].contains(ext) else { throw Issue("请选择 TTF、OTF 或字体合集文件") }
        let bytes=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard bytes>0 && bytes<=100_000_000 else { throw Issue("字体为空或超过 100 MB") }
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let file=UUID().uuidString+"."+ext
        let dest=directory.appendingPathComponent(file)
        try FileManager.default.copyItem(at:url,to:dest)
        var committed=false
        defer { if !committed { try? FileManager.default.removeItem(at:dest) } }
        guard let descriptors=CTFontManagerCreateFontDescriptorsFromURL(dest as CFURL) as? [CTFontDescriptor],!descriptors.isEmpty else {
            throw Issue("无法识别字形，请检查字体文件")
        }
        let entries=descriptors.compactMap { desc -> Face? in
            guard let ps=CTFontDescriptorCopyAttribute(desc,kCTFontNameAttribute) as? String else { return nil }
            let font=CTFontCreateWithFontDescriptor(desc,18,nil)
            return Face(name:CTFontCopyDisplayName(font) as String,postscript:ps,file:file)
        }
        let known=available
        var names=Set(known.map{faces[$0].postscript})
        let extra=entries.filter{names.insert($0.postscript).inserted}
        if extra.isEmpty,let duplicate=known.first(where:{ i in entries.contains(where:{$0.postscript==faces[i].postscript}) }) { return duplicate }
        guard !extra.isEmpty, CTFontManagerRegisterFontsForURL(dest as CFURL,.process,nil) else { throw Issue("系统无法注册此字体，可能已安装或文件不兼容") }
        do {
            let first=faces.count
            let updated=custom+extra
            try JSONEncoder().encode(updated).write(to:indexURL,options:.atomic)
            custom=updated
            committed=true
            return first
        } catch { CTFontManagerUnregisterFontsForURL(dest as CFURL,.process,nil);throw error }
    }
    private static let registered:Set<Int> = Set(faces.indices.filter { n in
        let face=faces[n]
        guard let name=face.file else { return true }
        let url=directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath:url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
        }
        return (CTFontCopyPostScriptName(CTFontCreateWithName(face.postscript as CFString,18,nil)) as String)==face.postscript
    })
    static var available:[Int] { faces.indices.filter { registered.contains($0) || $0>=standard.count && isRegistered(faces[$0]) } }
    private static func isRegistered(_ face:Face) -> Bool {
        (CTFontCopyPostScriptName(CTFontCreateWithName(face.postscript as CFString,18,nil)) as String)==face.postscript
    }
    static func selected(_ i:Int)->Face { faces[faces.indices.contains(i) && (registered.contains(i) || isRegistered(faces[i])) ? i:0] }
}

enum Paper: Int, CaseIterable, Codable {
    case white, oat, fog, leaf, night
    var title:String { ["明亮","书纸","雾灰","浅青","夜间"][rawValue] }
    var background:Color { Color(hex:[0xffffff,0xf6f1e6,0xe8e9eb,0xe0ece6,0x191b1e][rawValue]) }
    var ink:Color { Color(hex:self == .night ? 0xb8bcc2 : 0x27282a) }
}
struct Typography: Equatable, Codable {
    var font = 0
    var fontSchema:Int? = 2
    var gray:Double?
    var upright:Bool?
    var simplify:Bool?
    var weight:Double? = 0
    var size:Double = 19
    var kern:Double = 0.5
    var spacing:Double = 8
    var paragraphGap:Double? = 9
    var margin:Double = 22
    var indent:Double?
    var footer:Double?
    var paper = Paper.white
}
struct PageLayout: Equatable {
    let size:CGSize
    let style:Typography
    let index:Int
    let version:Int
    let scroll:Bool
}
struct Typesetter {
    let ink:[ReadingInk]
    let frameOptions:CFDictionary?
    private var art=[Int:CGImage]()
    let engine: CTFramesetter
    let rect:CGPath
    let opening:CGPath
    let rule:CGColor
    let ruleGap:CGFloat
    let content:NSAttributedString
    let start:Int
    var ranges = [CFRange]()
    // Cache a small viewport, never all frames of a long chapter.
    private let frames = NSCache<NSNumber,FrameBox>()
    private final class FrameBox {
        let value:CTFrame
        init(_ frame:CTFrame){value=frame}
    }
    var heights=[CGFloat]()
    static func families(_ font:Int)->[String] {
        let script=ReadingFonts.available.first { ReadingFonts.faces[$0].name.contains("楷") }
        return [ReadingFonts.selected(font).postscript,ReadingFonts.selected(script ?? 0).postscript]
    }

    init(title:String,body:String,bounds:CGSize,style:Typography,faces:[String]?=nil,scroll:Bool=false,pictures:[Int:CGImage]=[:],notes:[ReadingInk]=[]) {
        let vertical=style.upright==true
        let options:CFDictionary?=vertical ? [kCTFrameProgressionAttributeName:CTFrameProgression.rightToLeft.rawValue] as CFDictionary:nil
        frameOptions=options
        func display(_ text:String)->String {
            style.simplify==true ? (text.applyingTransform(StringTransform("Traditional-Simplified"),reverse:false) ?? text):text
        }
        frames.countLimit=5
        let heading = NSMutableParagraphStyle()
        // Only the opening frame reserves headroom. Keep the original string offsets for bookmarks.
        let compact=bounds.height<420
        heading.alignment = .center
        heading.paragraphSpacing = compact ? 28:min(59,bounds.height*0.083)
        ruleGap=compact ? 13:18
        heading.lineSpacing = 4
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineSpacing = style.spacing
        paragraph.paragraphSpacing = style.paragraphGap ?? (style.spacing + 4)
        let extent=vertical ? bounds.height:bounds.width
        let guardSpace=min(extent*0.06,max(2,ceil(style.size*0.14)))
        let unit=style.size+max(0,style.kern)
        paragraph.headIndent=guardSpace
        paragraph.tailIndent = -guardSpace
        paragraph.firstLineHeadIndent=guardSpace+min(unit*(style.indent ?? 2),max(0,extent-2*guardSpace-2*unit))
        heading.headIndent=guardSpace
        heading.firstLineHeadIndent=guardSpace
        heading.tailIndent = -guardSpace
        let names=faces ?? Self.families(style.font),family=names[0]
        let color = style.paper == .night ? (style.paper.ink.cgColor ?? CGColor(gray:0.75,alpha:1)):CGColor(gray:(style.gray ?? 39)/255,alpha:1)
        rule=color.copy(alpha:0.28) ?? color
        let titleFace=names[1]
        let titleSize=min(compact ? 22.0:30.0,max(22,style.size+6))
        let data = NSMutableAttributedString(string:display(title)+"\n",attributes:[
            .font:CTFontCreateWithName(titleFace as CFString,titleSize,nil),.kern:1.2,
            .paragraphStyle:heading,.foregroundColor:color])
        start = data.length
        let lines = display(body).split(separator:"\n").map { String($0).clean }.filter { !$0.isEmpty }
        let attrs:[NSAttributedString.Key:Any]=[
            .font:CTFontCreateWithName(family as CFString,style.size,nil),.kern:style.kern,
            .strokeWidth:-min(5,max(0,style.weight ?? 0))*0.56,
            .paragraphStyle:paragraph,.foregroundColor:color]
        for (i,line) in lines.enumerated() {
            var value=line,attributes=attrs
            if line.first=="\u{e002}" || line.first=="\u{e000}" {
                let centered=paragraph.mutableCopy() as! NSMutableParagraphStyle
                centered.alignment = .center;centered.firstLineHeadIndent=0
                value=String(line.dropFirst())
                if line.first=="\u{e000}" {
                    if let id=Int(value.dropLast()),let image=pictures[id] {
                        art[data.length]=image;value="\u{fffc}"
                        centered.minimumLineHeight=min(290,(vertical ? bounds.width:bounds.height)*0.34)
                        attributes[.foregroundColor]=CGColor(gray:0,alpha:0)
                    } else {value="〔插图〕"}
                }
                attributes[.paragraphStyle]=centered
            }
            data.append(NSAttributedString(string:value+(i+1<lines.count ? "\n":""),attributes:attributes))
        }
        if vertical {data.addAttribute(.verticalGlyphForm,value:1,range:NSRange(location:0,length:data.length))}
        ink=notes.filter{n in n.start>=0 && n.start<=data.length && n.quote.utf16.count<=data.length-n.start}
        for n in ink where n.kind==1 {
            data.addAttribute(.strokeWidth,value:-4.0,range:n.range)
            if let c=n.tint.cgColor {data.addAttribute(.foregroundColor,value:c,range:n.range)}
        }
        content = data
        let framesetter = CTFramesetterCreateWithAttributedString(data)
        engine = framesetter
        let path = CGPath(rect:CGRect(origin:.zero,size:bounds),transform:nil)
        rect = path
        let firstSize=vertical ? CGSize(width:bounds.width*0.84,height:bounds.height):CGSize(width:bounds.width,height:bounds.height-min(bounds.height*0.4,max(42,bounds.height*0.135)))
        let first=CGPath(rect:CGRect(origin:.zero,size:firstSize),transform:nil)
        opening=first
        var offset = 0
        while offset<data.length {
            let frame = CTFramesetterCreateFrame(framesetter,CFRange(location:offset,length:0),offset==0 ? first:path,options)
            let r = CTFrameGetVisibleStringRange(frame)
            guard r.length>0 else { break }
            if Task.isCancelled { break }
            if ranges.count<2 {frames.setObject(FrameBox(frame),forKey:NSNumber(value:ranges.count))}
            ranges.append(r);offset+=r.length
            if scroll {
                // Remove unused space at text tile boundaries, preserving paragraph leading.
                let lines=CTFrameGetLines(frame) as! [CTLine]
                var point=CGPoint.zero,descent:CGFloat=0
                if let last=lines.last {
                    CTFrameGetLineOrigins(frame,CFRange(location:lines.count-1,length:1),&point)
                    CTLineGetTypographicBounds(last,nil,&descent,nil)
                }
                let paragraphEnd=data.mutableString.character(at:offset-1)==10
                let gap=offset==data.length ? 26:style.spacing+(paragraphEnd ? paragraph.paragraphSpacing:0)
                heights.append(ceil(bounds.height-point.y+descent+gap))
            }
        }
    }
    func page(for offset:Int)->Int {
        ranges.lastIndex { $0.location <= offset } ?? 0
    }
    func frame(_ page:Int)->CTFrame {
        let key=NSNumber(value:page)
        if let hit=frames.object(forKey:key) {return hit.value}
        let value=CTFramesetterCreateFrame(engine,CFRange(location:ranges[page].location,length:0),page==0 ? opening:rect,frameOptions)
        frames.setObject(FrameBox(value),forKey:key)
        return value
    }
}
extension Typesetter {
    func draw(_ page:Int,in cg:CGContext,size:CGSize) {
        cg.saveGState()
        defer {cg.restoreGState()}
        cg.textMatrix = .identity
        cg.translateBy(x:0,y:size.height)
        cg.scaleBy(x:1,y:-1)
        let frame=self.frame(page)
        drawInk(page,cg)
        CTFrameDraw(frame,cg)
        if !art.isEmpty,let rows=CTFrameGetLines(frame) as? [CTLine] {
            for (n,line) in rows.enumerated() {
                guard let image=art[CTLineGetStringRange(line).location] else{continue}
                let vertical=frameOptions != nil
                // Fit the picture between the actual adjoining baselines, including the chapter opening.
                let box=CTFrameGetPath(frame).boundingBox
                func axis(_ i:Int)->CGFloat{
                    var p=CGPoint.zero
                    CTFrameGetLineOrigins(frame,CFRange(location:i,length:1),&p)
                    return vertical ? p.x:p.y
                }
                let high=n>0 ? axis(n-1)-12 : (vertical ? box.maxX:box.maxY)
                let low=n+1<rows.count ? axis(n+1)+min(64,max(24,CTLineGetBoundsWithOptions(rows[n+1],[]).height+5)) : max(vertical ? box.minX:box.minY,axis(n)-24)
                let slot=max(1,min(290,high-low))
                let ratio=min((vertical ? slot:size.width)/CGFloat(image.width),(vertical ? size.height:slot)/CGFloat(image.height))*0.94
                let w=CGFloat(image.width)*ratio,h=CGFloat(image.height)*ratio
                let x=vertical ? high-(slot+w)/2:(size.width-w)/2
                let y=vertical ? (size.height-h)/2:high-(slot+h)/2
                cg.draw(image,in:CGRect(x:x,y:y,width:w,height:h))
            }
        }
        guard page==0,let lines=CTFrameGetLines(frame) as? [CTLine],
              let last=lines.lastIndex(where:{CTLineGetStringRange($0).location < self.start}) else { return }
        var point=CGPoint.zero
        CTFrameGetLineOrigins(frame,CFRange(location:last,length:1),&point)
        if frameOptions != nil {
            let x=point.x-ruleGap
            guard x>0 else{return}
            cg.setStrokeColor(rule);cg.setLineWidth(0.75)
            cg.move(to:CGPoint(x:x,y:0));cg.addLine(to:CGPoint(x:x,y:size.height));cg.strokePath()
            return
        }
        let y=point.y-self.ruleGap
        guard y>1 else { return }
        cg.setStrokeColor(self.rule);cg.setLineWidth(0.75)
        cg.move(to:CGPoint(x:size.width/2-24,y:y));cg.addLine(to:CGPoint(x:size.width/2+24,y:y));cg.strokePath()
    }
}
struct PrintedPage: View, Equatable {
    static func ==(lhs:Self,rhs:Self)->Bool {
        lhs.page==rhs.page && lhs.layout.engine === rhs.layout.engine
    }
    let layout:Typesetter
    let page:Int
    var body:some View {
        Canvas { ctx,size in
            ctx.withCGContext { cg in
                layout.draw(page,in:cg,size:size)
            }
        }.accessibilityElement(children:.ignore)
        .accessibilityLabel((layout.content.string as NSString).substring(with:NSRange(location:layout.ranges[page].location,length:layout.ranges[page].length)))
    }
}

enum WallpaperFile {
    static var url:URL { Disk.folder.appendingPathComponent("reading-background.jpg") }

    static func load() async -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src,0,nil)
    }

    static func read(_ url:URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) > 40_000_000 {
            throw Issue("图片超过 40 MB，请选择较小的图片")
        }
        let bytes=try Data(contentsOf:url)
        return try imageData(bytes)
    }

    static func imageData(_ bytes:Data) throws -> Data {
        guard bytes.count<=40_000_000 else { throw Issue("文件超过 40 MB") }
        let first=bytes.prefix(128).first { ![9,10,13,32,239,187,191].contains($0) }
        guard first==123 || first==91 || first==34 else { return bytes }
        func extract(_ item:Any,_ depth:Int)->Data? {
            guard depth<6 else { return nil }
            if var text=item as? String {
                if text.hasPrefix("data:image/"),let comma=text.firstIndex(of:",") { text=String(text[text.index(after:comma)...]) }
                guard let data=Data(base64Encoded:text,options:.ignoreUnknownCharacters),
                      CGImageSourceCreateWithData(data as CFData,nil) != nil else { return nil }
                return data
            }
            if let object=item as? [String:Any] {
                for key in ["image","background","wallpaper","base64","data","imageBase64","backgroundImage","images"] {
                    if let value=object[key],let result=extract(value,depth+1) { return result }
                }
            } else if let array=item as? [Any] {
                for value in array.prefix(32) { if let data=extract(value,depth+1) { return data } }
            }
            return nil
        }
        guard let json=try? JSONSerialization.jsonObject(with:bytes,options:.fragmentsAllowed),
              let data=extract(json,0) else { throw Issue("JSON 需包含 Base64 图片或图片数据地址") }
        return data
    }
    static func install(_ data:Data) async throws -> CGImage {
        guard data.count <= 40_000_000 else { throw Issue("图片超过 40 MB，请选择较小的图片") }
        let options:[CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:2560,
            kCGImageSourceShouldCacheImmediately:true
        ]
        guard let src = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else {
            throw Issue("无法读取图片，请换一张 JPEG、PNG 或 HEIC 图片")
        }
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil) else {
            throw Issue("无法准备背景图片")
        }
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.91] as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              let encoded = CGImageSourceCreateWithData(bytes,nil),
              let decoded = CGImageSourceCreateImageAtIndex(encoded,0,nil) else { throw Issue("无法保存背景图片") }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at:Disk.folder,withIntermediateDirectories:true)
        try (bytes as Data).write(to:url,options:.atomic)
        return decoded
    }
}

@MainActor final class PageWallpaper:ObservableObject {
    @Published private(set) var image:CGImage?
    @Published private(set) var working = false
    private let defaults:UserDefaults
    @Published var strength:Double {
        didSet { defaults.set(strength,forKey:"wallpaperStrength") }
    }
    @Published var enabled:Bool {
        didSet { defaults.set(enabled,forKey:"wallpaperEnabled") }
    }
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        strength = defaults.object(forKey:"wallpaperStrength") as? Double ?? 0.22
        enabled = defaults.bool(forKey:"wallpaperEnabled")
    }
    func restore() async {
        guard image==nil else { return }
        let stored = await WallpaperFile.load()
        if !working && image==nil { image = stored }
    }
    func install(_ data:Data) async throws {
        guard !working else { return }
        working = true
        defer { working=false }
        image = try await WallpaperFile.install(data)
        enabled=true
    }
    func reset() {
        enabled=false
        strength=0.22
    }
}

struct ReadingBackground:View {
    @AppStorage("reader.oled") private var oled=false
    let paper:Paper
    @ObservedObject var wallpaper:PageWallpaper
    var body:some View {
        (paper == .night && oled ? Color.black:paper.background).overlay {
            if paper == .night && oled {Color.black}
            else
            if wallpaper.enabled, let image = wallpaper.image {
                GeometryReader { proxy in
                    Image(decorative:image,scale:1).resizable().scaledToFill()
                        .frame(width:proxy.size.width,height:proxy.size.height)
                        .clipped()
                        .opacity(wallpaper.strength)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct BackgroundControls:View {
    let style:Typography
    @ObservedObject var wallpaper:PageWallpaper
    @State private var photo:PhotosPickerItem?
    @State private var files = false
    @State private var problem:String?
    @State private var reading = false
    var body:some View {
        VStack(spacing:12) {
            HStack {
                Text("图片背景").font(.subheadline.weight(.medium))
                Spacer()
                if reading { ProgressView().controlSize(.small) }
                PhotosPicker(selection:$photo,matching:.images) {
                    Label("相册",systemImage:"photo").padding(.horizontal,13).frame(height:42)
                }.crystal(Capsule(),press:true)
                Button { files=true } label:{
                    Label("文件",systemImage:"folder").padding(.horizontal,13).frame(height:42)
                }.crystal(Capsule(),press:true)
            }.buttonStyle(.plain).disabled(reading)
            if wallpaper.image != nil {
                HStack {
                    Text(wallpaper.enabled ? "淡一点":"使用已选图片").font(.footnote).foregroundStyle(.secondary)
                    if wallpaper.enabled {
                        Slider(value:$wallpaper.strength,in:0...1,step:0.01).accessibilityLabel("背景图片浓度")
                        Text(wallpaper.strength,format:.percent.precision(.fractionLength(0))).font(.caption.monospacedDigit())
                    } else { Spacer() }
                    Button(wallpaper.enabled ? "纯色":"启用") { wallpaper.enabled.toggle() }.font(.subheadline)
                }
                ReadingBackground(paper:style.paper,wallpaper:wallpaper)
                    .frame(height:68)
                    .overlay { Text("浮生若梦，为欢几何？").font(.custom(ReadingFonts.selected(style.font).postscript,size:18)).foregroundStyle(style.paper.ink) }
                    .clipShape(RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).stroke(.secondary.opacity(0.18),lineWidth:0.5))
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
        }
        .fileImporter(isPresented:$files,allowedContentTypes:[.image,.json,.data]) { result in
            switch result {
            case .success(let url): Task { await apply { try await WallpaperFile.read(url) } }
            case .failure(let error): problem=error.localizedDescription
            }
        }
        .readerChange(of:photo) { _,item in
            guard let item else { return }
            Task {
                await apply {
                    guard let data = try await item.loadTransferable(type:Data.self) else { throw Issue("未能读取照片") }
                    return data
                }
                photo=nil
            }
        }
        .interactiveDismissDisabled(reading)
    }
    func apply(_ data:() async throws -> Data) async {
        guard !reading else { return }
        reading=true
        problem=nil
        defer { reading=false }
        do { try await wallpaper.install(data()) }
        catch { problem=error.localizedDescription }
    }
}

enum TurnStyle:String,CaseIterable {
    case instant,smooth,curl,cover,vertical
    var title:String { switch self {
        case .instant:"无动画"
        case .smooth:"平滑"
        case .cover:"覆盖"
        case .curl:"仿真"
        case .vertical:"上下滚动"
    } }
}

// Keep the silhouettes legible on a light page and on night paper.
private struct TurnSample:View {
    let mode:TurnStyle
    let tint:Color
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        Canvas { context,_ in
            let face=GraphicsContext.Shading.color(scheme == .dark ? Color(hex:0x353941):.white)
            func line(_ points:[CGPoint],_ opacity:Double=1,_ weight:CGFloat=1.65){
                var path=Path();path.addLines(points)
                context.stroke(path,with:.color(tint.opacity(opacity)),style:StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round))
            }
            func lines(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat) {
                for i in 0..<4 {
                    let h=y+CGFloat(i)*6
                    line([CGPoint(x:x,y:h),CGPoint(x:x+w*(i==3 ? 0.58:1),y:h)],i==0 ? 0.8:0.48)
                }
            }
            func leaf(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat=40,_ height:CGFloat=50,behind:Bool=false) {
                let paper=Path(roundedRect:CGRect(x:x,y:y,width:width,height:height),cornerRadius:5)
                context.fill(paper,with:behind ? .color(tint.opacity(0.17)):face)
                if !behind {context.stroke(paper,with:.color(tint.opacity(0.34)),lineWidth:1.65)}
            }
            switch mode {
            case .instant:
                leaf(20,5);lines(27,16,26)
                line([CGPoint(x:34,y:47),CGPoint(x:46,y:47)],0.4)
            case .smooth:
                leaf(13,8,39,46,behind:true);leaf(25,5);lines(32,16,26)
                line([.init(x:40,y:45),.init(x:8,y:45),.init(x:13,y:40)],1,2.1)
                line([.init(x:8,y:45),.init(x:13,y:50)],1,2.1)
            case .cover:
                leaf(32,8,36,45,behind:true);leaf(13,5);lines(20,16,26)
                line([.init(x:58,y:17),.init(x:58,y:43)],0.4)
                line([.init(x:20,y:46),.init(x:37,y:46)],0.45)
            case .curl:
                var page=Path()
                page.move(to:.init(x:24,y:5));page.addLine(to:.init(x:56,y:5))
                page.addQuadCurve(to:.init(x:61,y:10),control:.init(x:61,y:5))
                page.addLine(to:.init(x:61,y:32))
                page.addQuadCurve(to:.init(x:39,y:55),control:.init(x:56,y:49))
                page.addLine(to:.init(x:24,y:55))
                page.addQuadCurve(to:.init(x:19,y:50),control:.init(x:19,y:55))
                page.addLine(to:.init(x:19,y:10))
                page.addQuadCurve(to:.init(x:24,y:5),control:.init(x:19,y:5))
                context.fill(page,with:face)
                context.stroke(page,with:.color(tint.opacity(0.4)),lineWidth:1.65)
                lines(26,16,27)
                var fold=Path()
                fold.move(to:.init(x:39,y:55))
                fold.addQuadCurve(to:.init(x:61,y:32),control:.init(x:40,y:34))
                fold.addQuadCurve(to:.init(x:39,y:55),control:.init(x:55,y:49))
                context.fill(fold,with:.color(tint.opacity(0.28)))
                context.stroke(fold,with:.color(tint),lineWidth:1.65)
            case .vertical:
                leaf(14,5,38);lines(21,16,24)
                line([.init(x:21,y:42),.init(x:42,y:42)],0.3)
                line([.init(x:21,y:48),.init(x:38,y:48)],0.3)
                line([.init(x:59,y:17),.init(x:64,y:12),.init(x:69,y:17)],1,1.95)
                line([.init(x:64,y:12),.init(x:64,y:48)],1,1.95)
                line([.init(x:59,y:43),.init(x:64,y:48),.init(x:69,y:43)],1,1.95)
            }
        }.frame(width:80,height:60).accessibilityHidden(true)
    }
}
private struct TurnSelector:View {
    let selection:TurnStyle
    let select:(TurnStyle)->Void
    @GestureState private var translation:CGFloat=0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    private let modes=TurnStyle.allCases
    private var blue:Color { Color(hex:scheme == .dark ? 0x88beff:0x256ec4) }
    private func sample(_ mode:TurnStyle,lit:Bool)->some View {
        Button {select(mode)} label:{
            VStack(spacing:6) {
                TurnSample(mode:mode,tint:lit ? blue:Color(hex:scheme == .dark ? 0xb2bcca:0x738194))
                    .scaleEffect(lit ? 0.96:0.9)
                    .shadow(color:lit ? blue.opacity(0.17):Color.black.opacity(0.09),radius:4,y:3)
                Text(mode.title).font(.system(size:14,weight:lit ? .medium:.regular))
                    .foregroundStyle(lit ? blue:Color.secondary)
            }.frame(maxWidth:.infinity,minHeight:100)
                .background(RadialGradient(colors:[blue.opacity(lit ? 0.13:0),.clear],center:.center,startRadius:0,endRadius:51))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selection==mode ? .isSelected:[])
    }
    var body:some View {
        GeometryReader { geo in
            let slots=geo.size.width>=490 ? modes.count:3
            let step=max(1,geo.size.width/CGFloat(slots))
            let index=modes.firstIndex(of:selection) ?? 1
            let position=min(CGFloat(modes.count-1),max(0,CGFloat(index)-translation/step))
            let first=min(CGFloat(modes.count-slots),max(0,position-CGFloat(slots/2)))
            HStack(spacing:0) {
                ForEach(modes.indices,id:\.self){i in
                    sample(modes[i],lit:i==Int(position.rounded())).frame(width:step)
                        .accessibilityHidden(CGFloat(i)<first || CGFloat(i)>=first+CGFloat(slots))
                }
            }.fixedSize(horizontal:true,vertical:false)
                .offset(x:-step*first)
                .frame(width:geo.size.width,height:100,alignment:.leading).clipped()
                .overlay {
                    HStack {
                        if first>0.05 { Image(systemName:"chevron.left") }
                        Spacer()
                        if first<CGFloat(modes.count-slots)-0.05 { Image(systemName:"chevron.right") }
                    }.font(.system(size:11,weight:.medium)).foregroundStyle(.secondary)
                        .padding(.horizontal,12).allowsHitTesting(false).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .animation(reduce || translation != 0 ? nil:.easeOut(duration:0.25),value:position)
                .highPriorityGesture(DragGesture(minimumDistance:7)
                    .updating($translation){g,state,_ in
                        if abs(g.translation.width)>abs(g.translation.height){state=g.translation.width}
                    }.onEnded {g in
                        guard abs(g.translation.width)>abs(g.translation.height) else{return}
                        let delta = -g.translation.width/step
                        let shift=Int(abs(delta)+0.69)*(delta<0 ? -1:1)
                        let next=max(0,min(modes.count-1,index+shift))
                        if next != index {select(modes[next])}
                    })
        }.frame(height:100)
    }
}
struct OptionGlass:ViewModifier {
    let selected:Bool
    func body(content:Content)->some View {
        content.crystal(Capsule(),press:true)

            .shadow(color:.black.opacity(selected ? 0.09:0.025),radius:6,y:3)
    }
}
// The light follows the touch. Commit once on release, so dragging never repaginates a book.
private struct ReadingStrip:View {
    let labels:[String]
    let selection:Int
    let select:(Int)->Void
    @GestureState private var x:CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    private var blue:Color { Color(hex:scheme == .dark ? 0x88beff:0x256ec4) }
    var body:some View {
        GeometryReader { geo in
            let width=geo.size.width/CGFloat(labels.count)
            let center=x.map {min(geo.size.width-width/2,max(width/2,$0))} ?? ((CGFloat(selection)+0.5)*width)
            let focus=min(labels.count-1,max(0,Int(center/max(1,width))))
            ZStack(alignment:.leading) {
                Ellipse().fill(RadialGradient(colors:[blue.opacity(x==nil ? 0.13:0.25),.clear],center:.center,startRadius:0,endRadius:width*0.55))
                    .frame(width:width*1.15,height:35).blur(radius:4)
                    .offset(x:center-width*0.575).allowsHitTesting(false)
                HStack(spacing:0){
                    ForEach(labels.indices,id:\.self){i in
                        Button {select(i)} label:{
                            VStack(spacing:4){
                                if i==0 {
                                    Text("Aa").font(.system(size:20,weight:i==focus ? .medium:.regular))
                                } else {
                                    Image(systemName:"sun.max")
                                        .font(.system(size:21,weight:i==focus ? .medium:.regular))
                                }
                            }.foregroundStyle(i==focus ? blue:Color.secondary)
                                .frame(width:width,height:geo.size.height).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(labels[i]).accessibilityAddTraits(i==selection ? .isSelected:[])
                    }
                }
            }.frame(width:geo.size.width,height:geo.size.height,alignment:.leading)
                .contentShape(Rectangle())
                .animation(reduce || x != nil ? nil:.easeOut(duration:0.23),value:center)
                .highPriorityGesture(DragGesture(minimumDistance:6)
                    .updating($x){g,state,_ in
                        if abs(g.translation.width)>abs(g.translation.height){state=g.location.x}
                    }.onEnded {g in
                        guard abs(g.translation.width)>abs(g.translation.height) else{return}
                        select(min(labels.count-1,max(0,Int(g.location.x/max(1,width)))))
                    })
        }.frame(height:44)
    }
}
// The ribbon and short lines distinguish the contents from the open-book turn mode.
struct ContentsGlyph:View {
    var body:some View {
        Path { path in
            path.addRoundedRect(in:CGRect(x:3.5,y:2.5,width:17,height:19),cornerSize:CGSize(width:3,height:3))
            path.move(to:CGPoint(x:13,y:2.5))
            path.addLine(to:CGPoint(x:13,y:9.5))
            path.addLine(to:CGPoint(x:15.25,y:7.9))
            path.addLine(to:CGPoint(x:17.5,y:9.5))
            path.addLine(to:CGPoint(x:17.5,y:2.5))
            for (y,end) in [(8.0,9.6),(12.5,16.6),(16.7,13.7)] {
                path.move(to:CGPoint(x:7,y:y))
                path.addLine(to:CGPoint(x:end,y:y))
            }
        }
        .stroke(style:StrokeStyle(lineWidth:1.55,lineCap:.round,lineJoin:.round))
        .frame(width:24,height:24).accessibilityHidden(true)
    }
}

private struct PaperControl:View {
    let title:String
    @Binding var value:Double
    let range:ClosedRange<Double>
    let step:Double
    let ends:[String]
    let surface:Color
    @GestureState private var moving=false
    private var sizeControl:Bool { title=="字号" }
    private var showsNumber:Bool { sizeControl || title=="灰度" }
    private func nudge(_ amount:Double){
        value=min(range.upperBound,max(range.lowerBound,value+amount*step))
    }
    var body:some View {
        GeometryReader { proxy in
            let inset:CGFloat=showsNumber ? 40:23
            let width=max(1,proxy.size.width-2*inset-36)
            let fraction=min(1,max(0,(value-range.lowerBound)/(range.upperBound-range.lowerBound)))
            ZStack {
                Capsule().fill(Color.primary.opacity(moving ? 0.092:0.055)).frame(height:36)
                HStack(spacing:0){
                    ForEach(0..<2,id:\.self){i in
                        if i==1 {Spacer(minLength:0)}
                        Button { nudge(i==0 ? -1:1) } label:{
                            Text(ends[i]).font(.system(size:sizeControl && i==1 ? 18:13))
                                .opacity(title=="灰度" && i==1 ? 0.64:1)
                                .frame(width:40,height:44).contentShape(Rectangle())
                        }.accessibilityLabel((i==0 ? "减小":"增大")+title)
                    }
                }.buttonStyle(.plain)
                ZStack(alignment:.leading) {
                    Color.clear.frame(height:44)
                    Circle().fill(surface)
                        .overlay(Circle().fill(Color.white.opacity(0.13)))
                        .shadow(color:Color.black.opacity(0.12),radius:6,y:2)
                        .overlay {
                            Text(showsNumber || moving ? value.formatted():title)
                                .font(.system(size:showsNumber ? 14:12,weight:.medium).monospacedDigit())
                                .foregroundStyle(moving ? Color.blue:Color.primary)
                        }.frame(width:36,height:36)
                        .scaleEffect(moving ? 1.08:1)
                        .offset(x:width*fraction)
                }.contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance:0)
                        .updating($moving){_,state,_ in state=true}
                        .onChanged { g in
                            let x=max(0,min(1,(g.location.x-18)/width))
                            let next=range.lowerBound+((range.upperBound-range.lowerBound)*x/step).rounded()*step
                            if next != value {value=next}
                        })
                    .padding(.horizontal,inset).accessibilityElement().accessibilityLabel(title).accessibilityValue(value.formatted())
                    .accessibilityAdjustableAction{ nudge($0 == .increment ? 1:-1) }
            }
        }.frame(height:44)
    }
}

// Match the matte rail and raised paper thumb used by the typography sliders.
private struct PaperSwitch<Swipe:Gesture>:ToggleStyle {
    let swipe:Swipe
    let surface:Color
    let tint:Color
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @GestureState private var drag:CGFloat=0
    func makeBody(configuration c:Configuration)->some View {
        let on=c.isOn
        let offset=max(-14,min(14,(on ? 14 : -14)+drag))
        return Button { c.isOn.toggle() } label:{
            HStack(spacing:12) {
                c.label.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                    .contentShape(Rectangle()).simultaneousGesture(swipe)
                ZStack {
                    Capsule().fill(on ? tint.opacity(0.23):Color.primary.opacity(0.075))
                        .frame(width:58,height:30)
                    Circle().fill(surface)
                        .overlay(Circle().fill(.white.opacity(scheme == .dark ? 0.19:0.34)))
                        .shadow(color:.black.opacity(0.15),radius:4,y:2)
                        .overlay {
                            Image(systemName:"checkmark").font(.system(size:12,weight:.semibold))
                                .foregroundStyle(tint).opacity(on ? 1:0)
                        }
                        .frame(width:28,height:28).offset(x:offset)
                }.frame(width:58,height:44).contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance:7)
                        .updating($drag) {g,v,_ in
                            if abs(g.translation.width)>abs(g.translation.height){v=g.translation.width}
                        }
                        .onEnded {g in
                            let dx=g.translation.width
                            guard abs(dx)>abs(g.translation.height),abs(dx)>9 else{return}
                            c.isOn=dx>0
                        })
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .animation(reduce || drag != 0 ? nil:.easeOut(duration:0.17),value:offset)
            .accessibilityRepresentation {Toggle(isOn:c.$isOn){c.label}.toggleStyle(.switch)}
    }
}

// Persist locations independently of the book and the typesetting cache.
struct PageInfo:RawRepresentable,Equatable {
    enum Field:Int,CaseIterable {
        case chapter,page,total,progress,time,battery
        var name:String { ["当前章标题","页码","总页数","全书进度","时间","电量"][rawValue] }
    }
    enum Place:Int,CaseIterable {
        case hidden,top,bottom,opening
        var name:String { ["隐藏","页眉","页脚","仅章首"][rawValue] }
    }
    private var places:[Place]=[.opening,.bottom,.bottom,.hidden,.bottom,.bottom]
    init() {}
    init?(rawValue:String) {
        guard rawValue.count==places.count else{return nil}
        for (i,char) in rawValue.enumerated() {
            guard let n=char.wholeNumberValue,let p=Place(rawValue:n),i==0 || p != .opening else{return nil}
            places[i]=p
        }
    }
    var rawValue:String { places.map{String($0.rawValue)}.joined() }
    subscript(field:Field)->Place {
        get {places[field.rawValue]}
        set {places[field.rawValue]=newValue}
    }
    func has(_ place:Place)->Bool {places.contains(place)}
}

private struct PageInfoOptions:View {
    @Binding var info:PageInfo
    let fixed:Bool
    let tint:Color
    var body:some View {
        VStack(spacing:3) {
            ForEach(PageInfo.Field.allCases,id:\.self){field in
                HStack(spacing:4) {
                    Text(field.name).font(.system(size:14))
                    Spacer(minLength:0)
                    HStack(spacing:0) {
                        ForEach(PageInfo.Place.allCases.filter{$0 != .opening || field == .chapter},id:\.self){place in
                            let selected=info[field]==place
                            Button {
                                info[field]=place
                            } label:{
                                Text(place.name).font(.system(size:13,weight:selected ? .medium:.regular))
                                    .foregroundStyle(selected ? tint:Color.secondary)
                                    .frame(width:place == .opening ? 54:46,height:31)
                                    .background(selected ? tint.opacity(0.13):.clear,in:Capsule())
                                    .frame(height:44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(field.name+"，"+place.name)
                                .accessibilityAddTraits(selected ? .isSelected:[])
                        }
                    }
                }
            }
            Text(fixed ? "页码按原文件计算。" : "页码和总页数按当前章节计算，随排版调整。")
                .font(.system(size:12)).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
        }
    }
}

struct ReadingOptions:View {
    @AppStorage("reader.pageInfo") private var info=PageInfo()
    @Binding var automatic:Bool
    @AppStorage("reader.autoDelay") private var autoDelay=30.0
    @AppStorage("reader.oled") private var oled=false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @AppStorage("reader.pinNavigation") private var pinned=false
    @AppStorage("reader.hideStatus") private var hideStatus=false
    @AppStorage("reader.volume") private var volume=false
    @AppStorage("reader.bothNext") private var bothNext=false
    @AppStorage("reader.turnStyle") private var turnStyle=TurnStyle.smooth
    @ObservedObject var wallpaper:PageWallpaper
    @State private var chooseFont=false
    @State private var pickFont=false
    @State private var fontProblem:String?
    @State private var importing=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var section=0
    @State private var resetting=false
    @Binding var style:Typography
    let fixed:Bool
    @State private var detail:Detail?
    @State private var fine=2
    private var blue:Color { Color(hex:scheme == .dark ? 0x88beff:0x256ec4) }
    private enum Detail:String { case type="精细排版",screen="文字与屏幕",image="自定义背景",interval="自动翻页",pageInfo="页眉与页脚" }
    private var accent:Color { scheme == .dark ? Color(hex:0xf4f4f6):Color(hex:0x1b2025) }
    var close:(()->Void)?=nil
    var showContents:()->Void={}
    private func finish() {
        if let close {close()} else {dismiss()}
    }

    #if os(iOS)
    @State private var expanded=false
    @GestureState private var pull:CGFloat=0
    private var compactHeight:CGFloat {
        switch detail {
        case .type:return 372
        case .screen:return fixed ? 237:324
        case .interval:return 226
        case .image:return 350
        case .pageInfo:return 412
        case nil:
            if section==1 {return volume ? 382:324}
            if section==2 {return fixed || style.paper == .night ? 270:314}
            return fixed ? 216:260
        }
    }
    private var handle:some View {
        Capsule().fill(Color.secondary.opacity(0.36)).frame(width:34,height:4)
            .frame(maxWidth:.infinity).frame(height:24).contentShape(Rectangle())
            .onTapGesture { expanded.toggle() }
            .gesture(DragGesture(minimumDistance:5)
                .updating($pull){g,v,_ in v=g.translation.height}
                .onEnded {g in
                    let dy=g.translation.height
                    if dy < -24 {expanded=true}
                    if dy>42 || (dy>12 && g.predictedEndTranslation.height>100) {
                        if expanded {expanded=false} else {finish()}
                    }
                })
            .accessibilityElement().accessibilityLabel(expanded ? "收起面板":"展开面板")
            .accessibilityAddTraits(.isButton).accessibilityAction {expanded.toggle()}
    }
    var body:some View {
        GeometryReader { geo in
            let limit=max(1,geo.size.height-8)
            let base=min(limit,expanded ? max(compactHeight,geo.size.height*0.76):compactHeight)
            VStack(spacing:0) {
                handle
                optionsContent
            }
            .frame(maxWidth:640)
            .frame(maxWidth:.infinity)
            .frame(height:min(limit,max(min(130,limit),base-pull)),alignment:.top)
            .background {
                // Extend only the paper below the home indicator and behind landscape cutouts.
                RoundedRectangle(cornerRadius:25,style:.continuous)
                    .fill(sheetPaper).padding(.bottom,-32)
                    .ignoresSafeArea(.container,edges:[.horizontal,.bottom])
                    .shadow(color:.black.opacity(0.07),radius:16,y:-3)
                    .onTapGesture { }
            }
            .contentShape(Rectangle())
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape){finish()}
            .animation(reduceMotion || pull != 0 ? nil:.easeOut(duration:0.2),value:base)
            .frame(maxHeight:.infinity,alignment:.bottom)
        }
    }
    #else
    var body:some View {optionsContent.background(sheetPaper)}
    #endif
    private var optionsContent:some View {
        VStack(spacing:0) {
            if let detail {
                HStack {
                    Button { self.detail=nil } label:{
                        Image(systemName:"chevron.left").frame(width:44,height:44,alignment:.leading).contentShape(Rectangle())
                    }.accessibilityLabel("返回")
                    Spacer()
                    Text(detail.rawValue).font(.system(size:15,weight:.medium))
                    Spacer()
                    finishReadingOptions
                }.buttonStyle(.plain)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    if let detail { details(detail) }
                    else if section==1 { turning }
                    else if section==2 { display }
                    else if fixed {
                        Text("原版页面保留文件内的字体与排版").foregroundStyle(.secondary).padding(.vertical,24)
                        paperLink("翻页方式"){section=1}
                    } else { typography }
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.top,detail==nil && section==0 ? 8:0).padding(.bottom,detail==nil ? 0:16)
            }.id(detail?.rawValue ?? String(section)).transition(.opacity)
            if detail==nil {
                GeometryReader { g in
                HStack(spacing:0) {
                    Button(action:showContents) {
                        ContentsGlyph().frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
                    }.accessibilityLabel("目录").accessibilityIdentifier("settings.toc")
                    ReadingStrip(labels:["排版","显示"],selection:section==2 ? 1:0){i in
                        withAnimation(reduceMotion ? nil:.easeOut(duration:0.2)){section=i==0 ? 0:2}
                    }.frame(width:g.size.width*0.5)
                    Button {detail=fixed ? .screen:.type} label:{
                        Image(systemName:"slider.horizontal.3").frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
                    }.accessibilityLabel(fixed ? "屏幕设置":"精细排版")
                }.font(.system(size:20,weight:.regular)).foregroundStyle(Color.primary.opacity(0.74))
                    .buttonStyle(.plain)
                }.frame(height:48)
            }
        }.font(.system(size:14)).padding(.horizontal,20).tint(blue).foregroundStyle(Color.primary)
        .toggleStyle(PaperSwitch(swipe:pageSwipe,surface:sheetPaper,tint:blue))
        .environment(\.colorScheme,style.paper == .night ? .dark:.light)
        .confirmationDialog("恢复默认阅读设置？",isPresented:$resetting,titleVisibility:.visible) {
            Button("恢复默认",role:.destructive) {
                style=Typography();info=PageInfo();oled=false;autoDelay=30;automatic=false;pinned=false;hideStatus=false;bothNext=false;volume=false;turnStyle = .smooth;wallpaper.reset()
            }
        }
    }
    private func link(_ name:String,_ value:String="",action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:6){
                Text(name)
                Spacer()
                Text(value).font(.system(size:13)).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var start:some View {
        Button(automatic ? "暂停":"开始") {automatic.toggle();finish()}
            .font(.system(size:13,weight:.medium)).frame(width:58,height:30)
            .foregroundStyle(blue)
            .background(Capsule().fill(blue.opacity(0.105))).frame(minHeight:44).contentShape(Rectangle()).buttonStyle(.plain)
    }
    private var pageSwipe:some Gesture {
        DragGesture(minimumDistance:15).onEnded {g in
            let dx=g.translation.width
            guard detail==nil,abs(dx)>34,abs(dx)>abs(g.translation.height)*1.5 else{return}
            withAnimation(reduceMotion ? nil:.easeOut(duration:0.22)){
                section=dx<0 ? 2:0
            }
        }
    }
    private var turning:some View {
        Group {
            TurnSelector(selection:turnStyle){item in
                if item == .vertical {style.upright=false}
                turnStyle=item
            }.padding(.horizontal,-8).padding(.bottom,10)
            VStack(spacing:0) {
            Toggle("轻点两侧均翻到下一页",isOn:$bothNext).frame(minHeight:44)
            Toggle("音量键翻页",isOn:$volume).frame(minHeight:44)
            if volume {Text("音量减翻到下一页，音量加返回上一页。系统音量会同时变化，到达上下限后同向按键无效。").font(.footnote).foregroundStyle(.secondary).padding(.bottom,12)}
            HStack(spacing:12) {
                link("自动翻页","\(Int(autoDelay)) 秒 / 页"){detail = .interval}
                start
            }.frame(minHeight:48)
            }
        }
    }
    private var resetButton:some View {
        Button("恢复默认设置"){resetting=true}.foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:54)
    }
    @ViewBuilder private func details(_ target:Detail)->some View {
        switch target {
        case .interval:
            row("秒/页",$autoDelay,5...120,5)
            start.frame(maxWidth:.infinity).padding(.vertical)
        case .pageInfo: PageInfoOptions(info:$info,fixed:fixed,tint:blue)
        case .type: fineTuning
        case .image: BackgroundControls(style:style,wallpaper:wallpaper).padding(.top,18)
        case .screen:
            if !fixed {
                Toggle("从右向左竖排",isOn:Binding(get:{style.upright==true},set:{style.upright=$0;if $0 && turnStyle == .vertical {turnStyle = .smooth}})).frame(minHeight:44)
                Toggle("繁体转简体",isOn:Binding(get:{style.simplify==true},set:{style.simplify=$0})).frame(minHeight:44)
            }
            Toggle("隐藏系统状态栏",isOn:$hideStatus).frame(minHeight:44)
            Toggle("常驻书名栏",isOn:$pinned).frame(minHeight:44)
            resetButton
        }
    }
    private var currentPaper:Paper? { wallpaper.enabled ? nil : style.paper }
    private func swatch(_ paper:Paper)->some View {
        let selected=currentPaper==paper
        return Button {
            style.paper=paper
            wallpaper.enabled=false
        } label:{
            Circle().fill(paper.background).frame(width:40,height:40)
                .shadow(color:.black.opacity(0.09),radius:3,y:1)
                .overlay {
                    if selected { Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(paper.ink) }
                }.frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(paper.title).accessibilityAddTraits(selected ? .isSelected:[]).id(paper)
    }
    private var customPaper:some View {
        Button { detail = .image } label:{
            ZStack {
                Circle().fill(Color.primary.opacity(0.065))
                if let image=wallpaper.image {
                    Image(decorative:image,scale:1).resizable().scaledToFill()
                        .frame(width:40,height:40).clipShape(Circle())
                    Circle().fill(.black.opacity(0.28))
                }
                Image(systemName:wallpaper.enabled && wallpaper.image != nil ? "checkmark":"photo")
                    .font(.system(size:17,weight:.medium))
                    .foregroundStyle(wallpaper.image == nil ? Color.primary.opacity(0.68):.white)
            }.frame(width:40,height:40).frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("自定义背景")
            .accessibilityAddTraits(wallpaper.enabled && wallpaper.image != nil ? .isSelected:[])
    }
    private var paperStrip:some View {
        GeometryReader { geo in
            let gap=min(20,max(8,(geo.size.width-264)/5))
            HStack(spacing:gap) {
                customPaper
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing:gap) {
                            ForEach(Paper.allCases,id:\.self) { paper in
                                swatch(paper)
                            }
                        }.padding(.vertical,4)
                    }.scrollIndicators(.hidden)
                    .readerChange(of:currentPaper,initial:true) { _,id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
            }.frame(height:52)
        }.frame(height:52)
    }
    private var display:some View {
        Group {
            paperStrip.padding(.bottom,8)
            if !fixed && style.paper != .night {
                PaperControl(title:"灰度",value:Binding(get:{style.gray ?? 39},set:{style.gray=$0}),
                             range:0...128,step:1,ends:["深","浅"],surface:sheetPaper)
            }
            VStack(spacing:0) {
            Toggle("夜间纯黑",isOn:$oled).frame(minHeight:44)
            link("页眉与页脚"){detail = .pageInfo}
            link(fixed ? "屏幕与状态栏":"文字与屏幕",fixed ? "":((style.upright==true ? "竖排":"横排")+" · "+(style.simplify==true ? "转简体":"原文"))){detail = .screen}
            }
        }
    }
    private var sheetPaper:Color {
        if style.paper == .night {return Color(hex:oled ? 0:0x191b1e)}
        return style.paper.background
    }
    private var finishReadingOptions:some View {
        Button {finish()} label:{
            Image(systemName:"xmark").font(.system(size:16,weight:.medium))
                .frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel("关闭设置")
    }
    private func paperLink(_ name:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:5){
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.system(size:12)).foregroundStyle(.secondary)
            }.padding(.horizontal,15).frame(maxWidth:.infinity).frame(height:36)
                .background(Color.primary.opacity(0.055),in:Capsule())
                .frame(height:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var typography:some View {
        VStack(spacing:15) {
            PaperControl(title:"字号",value:$style.size,range:12...56,step:1,ends:["A","A"],surface:sheetPaper)
            HStack(spacing:18) {
                PaperControl(title:"边距",value:$style.margin,range:14...42,step:2,ends:["小","大"],surface:sheetPaper)
                PaperControl(title:"行距",value:$style.spacing,range:2...18,step:1,ends:["紧","松"],surface:sheetPaper)
            }
            HStack(spacing:18) {
                paperLink(ReadingFonts.selected(style.font).name){chooseFont=true}
                    .accessibilityLabel("字体，"+ReadingFonts.selected(style.font).name)
            .sheet(isPresented:$chooseFont) {
                VStack(spacing:0) {
                    HStack {
                        Text("正文字体").font(.headline);Spacer()
                        Button { pickFont=true } label:{ Label("导入",systemImage:"plus") }.disabled(importing)
                        Button("完成") { chooseFont=false }.padding(.leading,10)
                    }.padding(20)
                    if importing { ProgressView("导入字体…") }
                    if let fontProblem { Text(fontProblem).font(.caption).foregroundStyle(.red).padding(.horizontal) }
                    ScrollView {
                        VStack(spacing:4) {
                            ForEach(ReadingFonts.available,id:\.self) { i in
                                let face=ReadingFonts.faces[i]
                                Button { style.font=i;chooseFont=false } label:{
                                    HStack {
                                        VStack(alignment:.leading,spacing:6) {
                                            Text(face.name).font(.caption).foregroundStyle(.secondary)
                                            Text("行到水穷处，坐看云起时。").font(.custom(face.postscript,size:19)).lineLimit(1).minimumScaleFactor(0.72)
                                        }
                                        Spacer()
                                        if style.font==i { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.primary) }
                                    }.padding(.horizontal,14).frame(height:72)
                                        .background(style.font==i ? Color.primary.opacity(0.08):.clear,in:RoundedRectangle(cornerRadius:15)).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal,12)
                    }
                }.fileImporter(isPresented:$pickFont,allowedContentTypes:[.font]+["otf","ttf","ttc","otc"].compactMap { UTType(filenameExtension:$0) }) { result in
                    guard case .success(let url)=result else { return }
                    importing=true; fontProblem=nil
                    Task { @MainActor in
                        defer { importing=false }
                        do {
                            style.font=try ReadingFonts.importFile(url)
                            chooseFont=false
                        } catch { fontProblem=error.localizedDescription }
                    }
                }.presentationDetents([.height(535),.large]).presentationDragIndicator(.visible)
                #if os(macOS)
                .frame(width:385,height:550)
                #endif
            }
                paperLink("翻页方式"){withAnimation(reduceMotion ? nil:.easeOut(duration:0.2)){section=1}}
            }.contentShape(Rectangle()).simultaneousGesture(pageSwipe)
        }
    }
    private func layoutChoice(_ i:Int)->some View {
        let size=[17.0,20,29][i],leading=[6.0,10,12][i],gap=[6.0,13,18][i],edge=[18.0,23,20][i]
        let active=style.size==size && style.spacing==leading && style.paragraphGap==gap && style.margin==edge && style.kern==0.5 && style.indent==2 && style.footer==36
        return Button {
            style.size=size;style.spacing=leading;style.paragraphGap=gap;style.margin=edge
            style.kern=0.5;style.indent=2;style.footer=36
        } label:{
            HStack(spacing:8) {
                VStack(alignment:.leading,spacing:CGFloat(2+i)){
                    ForEach(0..<(5-i),id:\.self){j in
                        Capsule().fill(active ? blue:accent.opacity(0.65)).frame(width:j==4-i ? 13:21,height:1+CGFloat(i)*0.5)
                    }
                }
                Text(["紧凑","舒展","大字"][i]).font(.system(size:14))
            }.frame(maxWidth:.infinity,minHeight:46)
                .foregroundStyle(active ? blue:Color.secondary)
                .background(active ? Color.blue.opacity(0.08):Color.clear,in:Capsule()).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
    }
    private var fineTuning:some View {
        VStack(spacing:10) {
            HStack(spacing:10) {
                ForEach(0..<3,id:\.self){i in layoutChoice(i)}
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:4),spacing:10){
                ForEach(0..<8,id:\.self){i in
                    Button { fine=i } label:{
                        Text(["字号","字重","行距","段距","字距","边距","缩进","页底"][i])
                            .font(.system(size:14)).frame(maxWidth:.infinity,minHeight:44)
                            .foregroundStyle(fine==i ? Color.blue:Color.primary)
                            .background(fine==i ? Color.blue.opacity(0.09):Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:14))
                    }.buttonStyle(.plain).accessibilityAddTraits(fine==i ? .isSelected:[])
                }
            }.padding(.top,8)
            switch fine {
            case 0:row("字号",$style.size,12...56,1)
            case 1:row("字重",Binding(get:{style.weight ?? 0},set:{style.weight=$0}),0...5,1)
            case 2:row("行距",$style.spacing,2...18,1)
            case 3:row("段距",Binding(get:{style.paragraphGap ?? 13},set:{style.paragraphGap=$0}),0...36,1)
            case 4:row("字距",$style.kern,0...4,0.5)
            case 5:row("边距",$style.margin,14...42,2)
            case 6:row("缩进",Binding(get:{style.indent ?? 2},set:{style.indent=$0}),0...4,0.5)
            default:row("页底",Binding(get:{style.footer ?? 36},set:{style.footer=$0}),24...98,2)
            }
            resetButton
        }
    }
    func row(_ title:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double)->some View {
        let isSize=title=="字号"
        let diameter:CGFloat=isSize ? 32:22
        return HStack(spacing:5) {
            if !isSize {
                HStack(spacing:7) {
                    Text(title)
                    Text(value.wrappedValue.formatted()).font(.system(size:13).monospacedDigit()).foregroundStyle(.secondary)
                }.fixedSize().frame(minWidth:62,alignment:.leading)
            }
            stepButton(title,"minus",value,range,-step)
            GeometryReader { g in
                let travel=max(1,g.size.width-diameter)
                let fraction=max(0,min(1,(value.wrappedValue-range.lowerBound)/(range.upperBound-range.lowerBound)))
                ZStack(alignment:.leading) {
                    Capsule().fill(.secondary.opacity(0.15)).frame(height:3)
                    Capsule().fill(blue).frame(width:diameter/2+travel*fraction,height:3)
                    Circle().fill(.white).frame(width:diameter,height:diameter)
                        .shadow(color:.black.opacity(0.16),radius:4,y:1)
                        .overlay {
                            if isSize {
                                Text(value.wrappedValue.formatted()).font(.system(size:13,weight:.medium).monospacedDigit()).foregroundStyle(.black)
                            }
                        }.offset(x:travel*fraction)
                }.frame(height:44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { event in
                    let f=max(0,min(1,(event.location.x-diameter/2)/travel))
                    let next=range.lowerBound+(Double(f)*(range.upperBound-range.lowerBound)/step).rounded()*step
                    if value.wrappedValue != next { value.wrappedValue=next }
                })
            }.frame(height:44).accessibilityElement().accessibilityLabel(title)
                .accessibilityValue(value.wrappedValue.formatted())
                .accessibilityAdjustableAction { direction in
                    value.wrappedValue=min(range.upperBound,max(range.lowerBound,value.wrappedValue+(direction == .increment ? step:-step)))
                }
            stepButton(title,"plus",value,range,step)
        }.frame(minHeight:46)
    }
    func stepButton(_ title:String,_ symbol:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ delta:Double)->some View {
        let next=min(range.upperBound,max(range.lowerBound,value.wrappedValue+delta))
        return Button { value.wrappedValue=next } label:{
            Group {
                if title=="字号" {
                    Text("A").font(.system(size:delta>0 ? 23:15))
                } else {
                    Image(systemName:symbol).font(.system(size:14,weight:.medium))
                }
            }
                .frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(next==value.wrappedValue).accessibilityLabel((delta>0 ? "增大":"减小")+title)
    }
}

extension Typesetter {
    // Core Text / NSString locations are UTF-16 offsets, independent of font or page.
    func character(_ page:Int,point:CGPoint)->Int? {
        guard ranges.indices.contains(page) else{return nil}
        let f=frame(page),box=rect.boundingBox
        let lines=CTFrameGetLines(f) as! [CTLine]
        var origins=[CGPoint](repeating:.zero,count:lines.count)
        guard !origins.isEmpty else{return nil}
        CTFrameGetLineOrigins(f,CFRange(location:0,length:0),&origins)
        let vertical=frameOptions != nil
        let d=vertical ? point.x:box.height-point.y
        func delta(_ k:Int)->CGFloat { abs(d-(vertical ? origins[k].x:origins[k].y)) }
        guard let k=lines.indices.min(by:{delta($0)<delta($1)}),delta(k)<48 else{return nil}
        let line=lines[k],span=CTLineGetStringRange(line)
        let x = vertical ? point.y-(box.height-origins[k].y):point.x-origins[k].x
        let hit=CTLineGetStringIndexForPosition(line,CGPoint(x:x,y:0))
        guard hit != kCFNotFound,hit>=start else{return nil}
        return min(hit,span.location+span.length-1)
    }
    func fragments(_ page:Int,_ range:NSRange)->[CGRect] {
        let f=frame(page)
        let lines=CTFrameGetLines(f) as! [CTLine]
        return lines.indices.compactMap { k in
            let line=lines[k],span=CTLineGetStringRange(line)
            let intersection=NSIntersectionRange(range,NSRange(location:span.location,length:span.length))
            guard intersection.length>0 else{return nil}
            var p=CGPoint.zero,asc:CGFloat=0,desc:CGFloat=0
            CTFrameGetLineOrigins(f,CFRange(location:k,length:1),&p)
            _=CTLineGetTypographicBounds(line,&asc,&desc,nil)
            let l=CTLineGetOffsetForStringIndex(line,intersection.location,nil)
            let r=CTLineGetOffsetForStringIndex(line,NSMaxRange(intersection),nil)
            if frameOptions != nil {
                return CGRect(x:p.x-(asc+desc)/2,y:p.y-max(l,r),width:asc+desc,height:abs(r-l))
            }
            return CGRect(x:p.x+min(l,r),y:p.y-desc,width:abs(r-l),height:asc+desc)
        }
    }
    func drawInk(_ page:Int,_ cg:CGContext) {
        let vertical=frameOptions != nil
        for note in ink where note.kind != 1 {
            guard let color=note.tint.cgColor else{continue}
            cg.saveGState()
            defer{cg.restoreGState()}
            cg.setStrokeColor(color);cg.setFillColor(color);cg.setLineWidth(1.25)
            for b in fragments(page,note.range) {
                let length=vertical ? b.height:b.width
                func point(_ t:CGFloat,_ dy:CGFloat)->CGPoint {
                    vertical ? CGPoint(x:b.maxX+1-dy,y:b.maxY-t):CGPoint(x:b.minX+t,y:b.minY-1+dy)
                }
                switch note.kind {
                case 2:
                    let step=max(6,vertical ? b.width:b.height)
                    let count=max(1,Int((length/step).rounded()))
                    for j in 0..<count {
                        let p=point((CGFloat(j)+0.5)*length/CGFloat(count),0)
                        cg.fillEllipse(in:CGRect(x:p.x-1.35,y:p.y-1.35,width:2.7,height:2.7))
                    }
                case 3:
                    cg.move(to:point(0,0))
                    for t in stride(from:CGFloat(1),through:length,by:1){cg.addLine(to:point(t,sin(t*0.82)*1.45))}
                    cg.strokePath()
                case 5: cg.move(to:point(0,0));cg.addLine(to:point(length,0));cg.strokePath()
                case 4: cg.fill(CGRect(x:b.minX-1,y:b.minY,width:2,height:b.height))
                default: cg.setAlpha(0.26);cg.fill(b)
                }
            }
        }
    }
}
