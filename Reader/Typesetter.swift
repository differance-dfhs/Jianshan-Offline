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
    var spacing:Double = 10
    var paragraphGap:Double? = 13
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

    init(title:String,body:String,bounds:CGSize,style:Typography,faces:[String]?=nil,scroll:Bool=false,pictures:[Int:CGImage]=[:]) {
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
        heading.paragraphSpacing = compact ? 28:min(78,bounds.height*0.108)
        ruleGap=compact ? 14:24
        heading.lineSpacing = 4
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .justified
        paragraph.lineSpacing = style.spacing
        paragraph.paragraphSpacing = style.paragraphGap ?? (style.spacing + 4)
        paragraph.firstLineHeadIndent = min((style.size + style.kern)*(style.indent ?? 2),max(0,(vertical ? bounds.height:bounds.width)-style.size*2))
        paragraph.tailIndent = -max(2,style.size*0.08)
        let names=faces ?? Self.families(style.font),family=names[0]
        let color = style.paper == .night ? (style.paper.ink.cgColor ?? CGColor(gray:0.75,alpha:1)):CGColor(gray:(style.gray ?? 39)/255,alpha:1)
        rule=color.copy(alpha:0.68) ?? color
        let titleFace=names[1]
        let titleSize=min(compact ? 22.0:30.0,max(22,style.size+8))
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
        content = data
        let framesetter = CTFramesetterCreateWithAttributedString(data)
        engine = framesetter
        let path = CGPath(rect:CGRect(origin:.zero,size:bounds),transform:nil)
        rect = path
        let firstSize=vertical ? CGSize(width:bounds.width*0.84,height:bounds.height):CGSize(width:bounds.width,height:bounds.height-min(bounds.height*0.4,max(42,bounds.height*0.18)))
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
        cg.move(to:CGPoint(x:0,y:y));cg.addLine(to:CGPoint(x:size.width,y:y));cg.strokePath()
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
    case instant,smooth,curl,vertical,cover
    var title:String { switch self {
        case .instant:"无动画"
        case .smooth:"平滑"
        case .cover:"覆盖"
        case .curl:"仿真"
        case .vertical:"上下滚动"
    } }
}

// A tiny typeset page explains each gesture without relying on platform-specific symbols.
private struct TurnSample:View {
    let mode:TurnStyle
    var body:some View {
        Canvas { context,_ in
            let ink=GraphicsContext.Shading.color(.primary)
            func stroke(_ points:[CGPoint],_ alpha:Double=1){
                var line=Path();line.addLines(points)
                context.stroke(line,with:.color(.primary.opacity(alpha)),style:StrokeStyle(lineWidth:1.25,lineCap:.round,lineJoin:.round))
            }
            func leaf(_ x:CGFloat,_ y:CGFloat,_ alpha:Double=1) {
                let shape=Path(roundedRect:CGRect(x:x,y:y,width:23,height:31),cornerRadius:4)
                context.fill(shape,with:.color(.primary.opacity(0.035)))
                context.stroke(shape,with:.color(.primary.opacity(alpha)),lineWidth:1.15)
                for j in 0..<3 {
                    let h=y+8+CGFloat(j)*5
                    stroke([CGPoint(x:x+5,y:h),CGPoint(x:x+(j==2 ? 13:18),y:h)],alpha*0.52)
                }
            }
            switch mode {
            case .cover: leaf(15,4);leaf(4,4)
            case .instant: leaf(9,4)
            case .smooth:
                leaf(14,4,0.45)
                stroke([.init(x:24,y:25),.init(x:3,y:25),.init(x:8,y:20)])
                stroke([.init(x:3,y:25),.init(x:8,y:30)])
            case .curl:
                var outline=Path()
                outline.move(to:.init(x:8,y:5));outline.addLine(to:.init(x:33,y:5))
                outline.addLine(to:.init(x:33,y:21))
                outline.addQuadCurve(to:.init(x:19,y:35),control:.init(x:30,y:32))
                outline.addLine(to:.init(x:8,y:35));outline.closeSubpath()
                context.stroke(outline,with:ink,style:StrokeStyle(lineWidth:1.2,lineJoin:.round))
                var fold=Path()
                fold.move(to:.init(x:19,y:35))
                fold.addQuadCurve(to:.init(x:33,y:21),control:.init(x:18,y:20))
                context.stroke(fold,with:ink,lineWidth:1.25)
                for j in [12,17,22] {stroke([.init(x:13,y:CGFloat(j)),.init(x:j==22 ? 18:27,y:CGFloat(j))],0.5)}
            case .vertical:
                leaf(3,4,0.6)
                stroke([.init(x:30,y:11),.init(x:34,y:7),.init(x:38,y:11)])
                stroke([.init(x:34,y:7),.init(x:34,y:33)])
                stroke([.init(x:30,y:29),.init(x:34,y:33),.init(x:38,y:29)])
            }
        }.frame(width:40,height:40).accessibilityHidden(true)
    }
}
struct OptionGlass:ViewModifier {
    let selected:Bool
    func body(content:Content)->some View {
        content.crystal(Capsule(),press:true)
            .overlay { Capsule().strokeBorder(Color.primary.opacity(selected ? 0.55:0.03),lineWidth:selected ? 1.1:0.6).allowsHitTesting(false) }
            .shadow(color:.black.opacity(selected ? 0.09:0.025),radius:6,y:3)
    }
}
struct ReadingOptions:View {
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
    @State private var section=0
    @State private var resetting=false
    @Binding var style:Typography
    private var accent:Color { Color.primary }
    var body:some View {
        VStack(spacing:16) {
            HStack {
                Text("阅读设置").font(.system(size:21,weight:.bold))
                Spacer()
                Button { resetting=true } label:{
                    Label("恢复默认",systemImage:"arrow.counterclockwise").font(.system(size:13,weight:.medium))
                        .padding(.horizontal,13).frame(height:38).contentShape(Capsule())
                }.buttonStyle(.plain).crystal(Capsule(),press:true)
                Button { dismiss() } label:{
                    Image(systemName:"checkmark").font(.system(size:16,weight:.semibold)).frame(width:44,height:44)
                }.buttonStyle(.plain).crystal(Circle(),press:true).accessibilityLabel("完成")
            }
            HStack(spacing:9) {
                ForEach(0..<3,id:\.self) { i in
                    Button { section=i } label:{
                        HStack(spacing:6) {
                            Image(systemName:["textformat.size","book.pages","sun.max"][i]).font(.system(size:15))
                            Text(["排版","翻页","显示"][i]).font(.system(size:15,weight:.semibold))
                        }.frame(maxWidth:.infinity,minHeight:44).contentShape(Capsule())
                            .foregroundStyle(Color.primary.opacity(section==i ? 1:0.62))
                            .modifier(OptionGlass(selected:section==i))
                    }.buttonStyle(.plain).accessibilityAddTraits(section==i ? .isSelected:[])
                }
            }.glassGroup(distance:5)
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    switch section {
                    case 1: turning
                    case 2: display
                    default: typography
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4).padding(.horizontal,2)
            }.scrollIndicators(.hidden)
        }.padding(.horizontal,20).padding(.top,18).tint(accent)
        .background((scheme == .dark ? Color(hex:0x121214):Color.white).ignoresSafeArea())
        .confirmationDialog("恢复默认阅读设置？",isPresented:$resetting,titleVisibility:.visible) {
            Button("恢复默认",role:.destructive) {
                style=Typography();oled=false;autoDelay=30;automatic=false;pinned=false;hideStatus=false;bothNext=false;volume=false;turnStyle = .smooth;wallpaper.reset()
            }
        }
    }
    private var turning:some View {
        Group {
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:10) {
                ForEach(TurnStyle.allCases,id:\.self) { item in
                    let chosen=turnStyle==item
                    Button {
                        if item == .vertical {style.upright=false}
                        withAnimation(.easeInOut(duration:0.2)){turnStyle=item}
                    } label:{
                        HStack(spacing:7) {
                            TurnSample(mode:item)
                            Text(item.title).font(.system(size:14,weight:.medium)).lineLimit(1).minimumScaleFactor(0.78)
                            Spacer(minLength:0)
                            Image(systemName:"checkmark.circle.fill").font(.system(size:15)).opacity(chosen ? 1:0)
                        }.padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:70)
                            .foregroundStyle(Color.primary.opacity(chosen ? 1:0.68))
                            .background(Color.primary.opacity(chosen ? 0.075:0.015),in:RoundedRectangle(cornerRadius:21))
                            .crystal(RoundedRectangle(cornerRadius:21),press:true)
                            .overlay {RoundedRectangle(cornerRadius:21).strokeBorder(Color.primary.opacity(chosen ? 0.38:0.06),lineWidth:1)}
                            .contentShape(RoundedRectangle(cornerRadius:21))
                    }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected:[])
                }
            }.glassGroup(distance:6)
            Text(turnStyle == .vertical ? "上下连续滚动，拉到顶部后再下拉添加书签。" : "左右滑动翻页，下拉添加书签，轻点中央打开菜单。")
                .font(.footnote).foregroundStyle(.secondary)
            Stepper("自动翻页 · 每 \(Int(autoDelay)) 秒",value:$autoDelay,in:5...120,step:5)
            Button(automatic ? "暂停自动翻页":"开始自动翻页") {automatic.toggle();dismiss()}
                .frame(maxWidth:.infinity,minHeight:44).crystal(Capsule(),press:true)
            HStack { Text("轻点左右两侧均翻到下一页");Spacer();Toggle("轻点左右两侧均翻到下一页",isOn:$bothNext).labelsHidden() }.frame(minHeight:48)
            Divider()
            HStack { Text("音量键翻页");Spacer();Toggle("音量键翻页",isOn:$volume).labelsHidden() }.frame(minHeight:48)
            Text("音量减翻到下一页，音量加返回上一页。iPhone 会同时调整音量，达到上下限后同向按键无效。")
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }.font(.system(size:16)).toggleStyle(.switch)
    }
    private var currentPaper:Paper? { wallpaper.enabled ? nil : style.paper }
    private func swatch(_ paper:Paper)->some View {
        let selected=currentPaper==paper
        return Button {
            style.paper=paper
            wallpaper.enabled=false
        } label:{
            Capsule().fill(paper.background).frame(width:68,height:44)
                .overlay { Capsule().strokeBorder(selected ? accent:Color.secondary.opacity(0.24),lineWidth:selected ? 1.7:0.7) }
                .overlay {
                    if selected { Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(paper.ink) }
                }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityLabel(paper.title).accessibilityAddTraits(selected ? .isSelected:[]).id(paper)
    }
    private var paperStrip:some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing:10) {
                    ForEach(Paper.allCases,id:\.self) { paper in
                        swatch(paper)
                    }
                }
            }.scrollIndicators(.hidden)
            .readerChange(of:currentPaper,initial:true) { _,id in
                if let id { proxy.scrollTo(id) }
            }
        }.frame(height:46)
    }
    private var display:some View {
        Group {
            Toggle("竖排 · 从右向左",isOn:Binding(get:{style.upright==true},set:{style.upright=$0;if $0 && turnStyle == .vertical {turnStyle = .smooth}})).frame(minHeight:46)
            Toggle("繁体转简体",isOn:Binding(get:{style.simplify==true},set:{style.simplify=$0})).frame(minHeight:46)
            if style.paper != .night {
                row("灰度",Binding(get:{style.gray ?? 39},set:{style.gray=$0}),0...128,1)
            }
            HStack { Text("隐藏系统状态栏");Spacer();Toggle("隐藏系统状态栏",isOn:$hideStatus).labelsHidden() }.frame(minHeight:46)
            HStack { Text("常驻书名操作栏");Spacer();Toggle("常驻书名操作栏",isOn:$pinned).labelsHidden() }.frame(minHeight:46)
            Divider()
            Toggle("夜间使用 OLED 纯黑",isOn:$oled)
            Text("阅读背景").font(.headline)
            paperStrip
            BackgroundControls(style:style,wallpaper:wallpaper)
        }.toggleStyle(.switch)
    }
    private var typography:some View {
        Group {
            HStack {
                ForEach(0..<3,id:\.self) { i in
                    Button(["紧凑","舒展","大字"][i]) {
                        style.size=[17,20,29][i];style.spacing=[6,10,12][i];style.paragraphGap=[6.0,13,18][i]
                        style.margin=[18,23,20][i];style.kern=0.5;style.indent=2;style.footer=36
                    }.frame(maxWidth:.infinity,minHeight:40).crystal(Capsule(),press:true)
                }
            }
            Button { chooseFont=true } label:{
                HStack {
                    Text("正文字体 · 导入").font(.system(size:15))
                    Spacer()
                    let face=ReadingFonts.selected(style.font)
                    Text(face.name).font(.custom(face.postscript,size:18)).lineLimit(1)
                    Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(.horizontal,17).frame(height:54).crystal(Capsule(),press:true)
            }.buttonStyle(.plain)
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
            VStack(spacing:4) {
                row("缩进",Binding(get:{style.indent ?? 2},set:{style.indent=$0}),0...4,0.5)
                row("页底",Binding(get:{style.footer ?? 37},set:{style.footer=$0}),24...98,2)
                row("字号",$style.size,12...56,1)
                row("字重",Binding(get:{ style.weight ?? 0 },set:{ style.weight=$0 }),0...5,1)
                row("行距",$style.spacing,2...18,1)
                row("段距",Binding(get:{ style.paragraphGap ?? 13 },set:{ style.paragraphGap=$0 }),0...36,1)
                row("字距",$style.kern,0...4,0.5)
                row("边距",$style.margin,14...42,2)
            }
        }
    }
    func row(_ title:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double)->some View {
        HStack(spacing:5) {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:15,weight:.medium))
                Text(value.wrappedValue.formatted()).font(.system(size:13).monospacedDigit()).foregroundStyle(accent)
            }.frame(width:44,alignment:.leading)
            stepButton(title,"minus",value,range,-step)
            GeometryReader { g in
                let travel=max(1,g.size.width-24)
                let fraction=(value.wrappedValue-range.lowerBound)/(range.upperBound-range.lowerBound)
                ZStack(alignment:.leading) {
                    Capsule().fill(.secondary.opacity(0.16)).frame(height:5)
                    Capsule().fill(accent).frame(width:12+travel*fraction,height:5)
                    Circle().fill(.white).frame(width:24,height:24)
                        .shadow(color:.black.opacity(0.18),radius:4,y:2)
                        .overlay(Circle().stroke(accent.opacity(0.15),lineWidth:0.7)).offset(x:travel*fraction)
                }.frame(height:44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { event in
                    let f=max(0,min(1,(event.location.x-12)/travel))
                    let next=range.lowerBound+(Double(f)*(range.upperBound-range.lowerBound)/step).rounded()*step
                    if value.wrappedValue != next { value.wrappedValue=next }
                })
            }.frame(height:44).accessibilityElement().accessibilityLabel(title)
                .accessibilityValue(value.wrappedValue.formatted())
                .accessibilityAdjustableAction { direction in
                    value.wrappedValue=min(range.upperBound,max(range.lowerBound,value.wrappedValue+(direction == .increment ? step:-step)))
                }
            stepButton(title,"plus",value,range,step)
        }.frame(minHeight:60)
    }
    func stepButton(_ title:String,_ symbol:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ delta:Double)->some View {
        let next=min(range.upperBound,max(range.lowerBound,value.wrappedValue+delta))
        return Button { value.wrappedValue=next } label:{
            Image(systemName:symbol).font(.system(size:14,weight:.medium)).frame(width:33,height:33)
                .crystal(Circle(),press:true).frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(next==value.wrappedValue).accessibilityLabel((delta>0 ? "增大":"减小")+title)
    }
}
