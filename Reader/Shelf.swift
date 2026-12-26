import SwiftUI
import ImageIO

extension Color {
    static let accentInk = Color(red:0.105,green:0.445,blue:0.952)
    init(hex:Int) { self.init(red:Double(hex>>16)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255) }
}
private enum ShelfImages {
    static let cache:NSCache<NSURL,CGImage> = {
        let cache=NSCache<NSURL,CGImage>()
        cache.countLimit=64
        cache.totalCostLimit=22*1024*1024
        return cache
    }()
    static func image(_ url:URL,small:Bool=false)->CGImage? {
        let key=small ? url.appendingPathExtension("thumbnail"):url
        if let image=cache.object(forKey:key as NSURL) { return image }
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:small ? 320:896]
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        cache.setObject(image,forKey:key as NSURL,cost:image.height*image.bytesPerRow)
        return image
    }
}
struct Cover: View {
    let book: Book
    var body: some View {
        Color.clear.aspectRatio(0.694,contentMode:.fit)
            .overlay {
                GeometryReader { g in
                    let width = g.size.width
                    ZStack {
                        if let name = book.coverFile,
                           let image = ShelfImages.image(Disk.folder.appendingPathComponent(name),small:width<155) {
                            Image(decorative:image,scale:1).resizable().scaledToFill()
                                .frame(width:width,height:g.size.height).clipped()
                        } else if book.art >= 7 { modern(width) }
                        else {
                            if let url = Resources.url("print\(book.art)","png"),
                               let art = ShelfImages.image(url) {
                                Image(decorative:art,scale:1).resizable()
                            }
                            let light = [1,3].contains(book.art)
                            VStack(alignment:.trailing,spacing:width*0.045) {
                                let vertical = [3,4,6].contains(book.art) && book.title.count<7
                                Text(vertical ? book.title.map(String.init).joined(separator:"\n") : book.title)
                                    .font(.system(size:width*(vertical ? (book.title.count > 4 ? 0.138:0.161) : 0.163),design:.serif))
                                    .fontWeight(.semibold).lineLimit(vertical ? 6:3).minimumScaleFactor(0.6)
                                    .multilineTextAlignment(.center)
                                if !vertical {
                                    Text(book.author).font(.system(size:width*0.074)).tracking(width*0.015).lineLimit(1)
                                } else {
                                    RoundedRectangle(cornerRadius:1).fill(Color(hex:light ? 0xEFD69B:0xB34128))
                                        .frame(width:width*0.07,height:width*0.092).padding(.trailing,width*0.065)
                                }
                            }
                            .foregroundStyle(Color(hex:light ? 0xFAEACF:0x242728))
                            .padding(.horizontal,width*0.137).padding(.top,width*0.11)
                            .shadow(color:book.art==3 ? .black.opacity(0.6):.clear,radius:1)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:[3,4,6].contains(book.art) ? .topTrailing:.top)
                        }
                        LinearGradient(stops:[.init(color:.black.opacity(0.24),location:0),.init(color:.white.opacity(0.18),location:0.022),.init(color:.black.opacity(0.11),location:0.044),.init(color:.clear,location:0.072)],startPoint:.leading,endPoint:.trailing)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius:3))
            .overlay(RoundedRectangle(cornerRadius:3).stroke(.black.opacity(0.06),lineWidth:0.5))
            .shadow(color:.black.opacity(0.13),radius:3,x:0,y:2)
            .accessibilityHidden(true)
    }
    @ViewBuilder func modern(_ w:CGFloat) -> some View {
        switch book.art {
        case 7:
            Color(hex:0xEA532D)
            Canvas { context,size in
                for i in 1...44 {
                    let t = CGFloat(i)/44
                    var path = Path()
                    path.move(to:.init(x:w*t,y:w*1.5))
                    path.addQuadCurve(to:.init(x:w*(t-0.15),y:w*(0.86+0.18*sin(t*9))),control:.init(x:w*(t+0.34),y:w*(1.14+t*0.45)))
                    context.stroke(path,with:.color(Color(hex:0x151718)),lineWidth:w*0.014)
                }
            }
            Text(book.title).lineLimit(2).minimumScaleFactor(0.6).font(.system(size:w*0.29,weight:.black)).foregroundStyle(.black).offset(y:-w*0.39)
            Text(book.author).lineLimit(1).font(.system(size:w*0.082,weight:.bold)).foregroundStyle(.black).offset(y:-w*0.156)
        case 8:
            Color(hex:0xF6DACC)
            ForEach(0..<22,id:\.self) { i in
                Ellipse().stroke(Color(hex:0x87384C),lineWidth:w*0.009)
                    .frame(width:w*0.33,height:w*0.86).rotationEffect(.degrees(Double(i)*8.182)).offset(y:w*0.28)
            }
            Text(book.title).lineLimit(2).minimumScaleFactor(0.6).font(.custom("Baskerville-Bold",size:w*0.165))
                .multilineTextAlignment(.center).foregroundStyle(Color(hex:0x502539)).offset(y:-w*0.4)
        default:
            Color(hex:0x3765B5)
            ForEach(0..<13,id:\.self) { i in
                RoundedRectangle(cornerRadius:w*0.09).stroke(.white.opacity(0.8),lineWidth:w*0.008)
                    .frame(width:w*(1.24-CGFloat(i)*0.086),height:w*(1.24-CGFloat(i)*0.086))
                    .rotationEffect(.degrees(Double(i)*6)).offset(y:w*0.42)
            }
            Text(book.title).lineLimit(2).minimumScaleFactor(0.6).font(.system(size:w*0.15,weight:.bold)).foregroundStyle(.white).offset(y:-w*0.41)
        }
    }
}

// Quantize by hue, so white margins and black lettering do not muddy the tint.
enum CoverColor {
    static func pigment(_ url:URL)->Int? {
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:64]
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        let side=36
        guard let context=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,
                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue),
              let data=context.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        context.draw(image,in:CGRect(x:0,y:0,width:side,height:side))
        var bins=Array(repeating:SIMD4<Double>.zero,count:24)
        for i in stride(from:0,to:side*side*4,by:4) where data[i+3]>185 {
            let r=Double(data[i]),g=Double(data[i+1]),b=Double(data[i+2])
            let high=max(r,g,b),low=min(r,g,b),chroma=high-low
            guard high>36, chroma>15 else { continue }
            let hue = high==r ? (g-b)/chroma : high==g ? 2+(b-r)/chroma : 4+(r-g)/chroma
            let bucket=Int((hue*4+24).rounded())%24
            bins[bucket] += SIMD4(r,g,b,1)*chroma
        }
        let swatches=bins.indices.map { bins[($0+23)%24]*0.45+bins[$0]+bins[($0+1)%24]*0.45 }
        guard let best=swatches.max(by:{$0.w<$1.w}),best.w>240 else { return nil }
        let rgb=best/best.w
        let high=max(rgb.x,rgb.y,rgb.z),low=min(rgb.x,rgb.y,rgb.z)
        func channel(_ value:Double)->Int { Int(90+130*(value-low)/max(35,high-low)) }
        return channel(rgb.x)*65536+channel(rgb.y)*256+channel(rgb.z)
    }
}
extension Book {
    var hue:Color {
        Color(hex:[0x6787BE,0x267597,0xCE9146,0xC36151,0x7A9ABC,0xD98E49,0x509E9C,0xE45B41,0xEA7CA2,0x537AD4][min(9,max(0,art))])
    }
}
private struct ShelfGlyph:View {
    @Environment(\.colorScheme) private var mode
    let symbol:String
    init(_ symbol:String) { self.symbol=symbol }
    var body:some View {
        Image(systemName:symbol).renderingMode(.template).symbolRenderingMode(.monochrome)
            .foregroundStyle(Color(hex:mode == .dark ? 0xeff5fa:0x203340))
    }
}

private struct SpineRack:View {
    let books:[Book]
    let current:Int
    let height:CGFloat
    let pick:(Int)->Void
    let reveal:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    private func art(_ b:Book)->CGImage? {
        if let file=b.coverFile,let image=ShelfImages.image(Disk.folder.appendingPathComponent(file),small:true){return image}
        let n=(1...6).contains(b.art) ? b.art:4
        guard let url=Resources.url("print\(n)","png") else{return nil}
        return ShelfImages.image(url,small:true)
    }
    private func binding(_ b:Book,_ idx:Int)->some View {
        let chosen=current==idx
        let colors=[0xf3ede0,0x224555,0xeee6d2,0xaf6257,0xe9e5d9,0xdbc199,0xb6d1c8,0xb84b35,0xe7acb5,0x344568]
        let h=max(80,height-CGFloat((b.title.count*17+abs(b.art%7)*7)%22))
        let size=max(12,min(17,(h*0.54)/CGFloat(max(1,min(13,b.title.count)))-2))
        let count=max(2,Int(h*0.54/(size+2)))
        return VStack(spacing:0){
            if h>150 {
                Text(String(format:"%02d",idx+1)).font(.system(size:10,weight:.medium)).monospacedDigit()
                    .tracking(1).opacity(0.75).padding(.bottom,14)
            }
            ForEach(Array(b.title.prefix(count).enumerated()),id:\.offset){ index,c in
                Text(index==count-1 && b.title.count>count ? "⋮":String(c)).font(.system(size:size,weight:.medium,design:.serif)).frame(height:size+2)
            }
            Spacer(minLength:2)
            Image(systemName:"mountain.2.fill").font(.system(size:12)).foregroundStyle(.white).shadow(radius:2)
        }.foregroundStyle(Color(hex:[1,3,7,9].contains(b.art) ? 0xfff3da:0x2a3134))
            .padding(.vertical,14).frame(width:51,height:h)
            .background(alignment:.bottom) {
                if let image=art(b) {
                    Image(decorative:image,scale:1).resizable().scaledToFill()
                        .frame(width:51,height:h*0.52,alignment:.bottom).clipped()
                        .mask(LinearGradient(colors:[.clear,.black,.black],startPoint:.top,endPoint:.bottom))
                }
            }
            .background(Color(hex:colors[abs(b.art%colors.count)]))
            .overlay(LinearGradient(colors:[.black.opacity(0.13),.white.opacity(0.07),.white.opacity(0.15),.clear,.black.opacity(0.13)],startPoint:.leading,endPoint:.trailing))
            .clipShape(RoundedRectangle(cornerRadius:4))
            .shadow(color:.black.opacity(0.16),radius:chosen ? 7:3,y:chosen ? 8:4)
            .offset(y:chosen ? -18:0)
    }
    var body:some View {
        GeometryReader { g in
            ScrollViewReader { reader in
                ScrollView(.horizontal,showsIndicators:false){
                    LazyHStack(alignment:.bottom,spacing:3){
                        ForEach(books.indices,id:\.self){i in
                            Button {pick(i)} label:{binding(books[i],i)}
                                .buttonStyle(.plain).id(i).accessibilityLabel(books[i].title)
                                .accessibilityAddTraits(i==current ? .isSelected:[])
                        }
                    }.frame(minWidth:max(0,g.size.width-32),minHeight:height+22,alignment:.bottom)
                        .padding(.horizontal,16).padding(.vertical,15)
                }
                .onAppear{if books.count>Int(g.size.width/50){reader.scrollTo(current,anchor:.center)}}
                .animation(reduce ? nil:.spring(response:0.38,dampingFraction:0.82),value:current)
                .simultaneousGesture(DragGesture(minimumDistance:16).onEnded{ d in
                    if d.translation.height < -38 && -d.translation.height>abs(d.translation.width)*1.12 {reveal()}
                })
            }
        }.frame(height:height+60)
    }
}
struct BookRail:View {
    @AppStorage("shelf.spines") private var spines=false
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var library:Library
    @Environment(\.accessibilityReduceMotion) private var reduce
    let books:[Book]
    @Binding var selection:Int
    @State private var displacement:CGFloat = 0
    var width:CGFloat=144
    var reveal:()->Void={}
    private var step:CGFloat { width+26 }
    func resolved(_ n:Int)->Int { (n % books.count + books.count) % books.count }
    func tile(_ n:Int, in size:CGSize)->some View {
        let delta = CGFloat(n-selection) + displacement/step
        let distance:CGFloat = min(1,abs(delta))
        let position=CGPoint(x:size.width*0.5+step*delta,y:size.height*0.5)
        return Cover(book:books[resolved(n)])
            .frame(width:width,height:width*1.44)
            .shadow(color:Color.black.opacity(0.16),radius:14,x:0,y:12)
            .opacity(1-Double(distance))
            .position(position).zIndex(3-Double(abs(delta)))
    }
    var body:some View {
        let center = resolved(selection)
        let book = books[center]
        let awards=BookHonor.list(book,in:library.state.awards)
        VStack(spacing:0) {
            if spines {
                SpineRack(books:books,current:center,height:width*1.44,pick:{i in
                    if i==center{library.open(book)}else{settle(i)}
                },reveal:reveal)
            } else {
            GeometryReader { proxy in
                ZStack {
                    ForEach((selection-2)..<(selection+3),id:\.self) { n in
                        if books.count>1 || n==selection { tile(n,in:proxy.size) }
                    }
                }.frame(width:proxy.size.width,height:proxy.size.height)
                .contentShape(Rectangle())
                .overlay {
                    Button { library.open(book) } label:{
                        Color.clear.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("打开"+book.title)
                }
                .highPriorityGesture(DragGesture(minimumDistance:9).onChanged { gesture in
                    let dx = gesture.translation.width
                    if gesture.translation.height < -38 && -gesture.translation.height>abs(dx)*1.12 { reveal();return }
                    if abs(dx)>abs(gesture.translation.height) {
                        let end = books.count==1
                        displacement = min(step*1.1,max(-step*1.1,dx*(end ? 0.22 : 1)))
                    }
                }.onEnded { gesture in
                    let dx = gesture.predictedEndTranslation.width
                    let change = abs(dx)>41 && abs(displacement)>6 && abs(dx)>abs(gesture.predictedEndTranslation.height)
                    settle(selection + (change ? (dx<0 ? 1:-1):0))
                })
            }.frame(height:width*1.44+60)
            .accessibilityElement(children:.ignore).accessibilityLabel("选书，\(book.title)")
            .accessibilityAdjustableAction { direction in settle(selection + (direction == .increment ? 1:-1)) }
            }
            let fraction = min(1,max(0,book.progress ?? 0))
            HStack(spacing:9) {
                Text(book.title).font(.system(size:25,weight:.semibold,design:.serif))
                    .lineLimit(1).minimumScaleFactor(0.8)
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.15),lineWidth:2)
                    if fraction>0 {
                        Circle().trim(from:0,to:CGFloat(fraction))
                            .stroke(Color.primary.opacity(0.78),style:StrokeStyle(lineWidth:2,lineCap:.round))
                            .rotationEffect(.degrees(-90))
                    }
                }.frame(width:16,height:16).accessibilityElement()
                    .accessibilityLabel("阅读进度").accessibilityValue("\(Int(fraction*100))%")
            }.padding(.horizontal,26).contentTransition(.opacity)
            if !awards.isEmpty {
                Button { library.details=book } label:{ ShelfHonor(awards:awards) }
                    .buttonStyle(.plain).padding(.top,10)
            }
            HStack(spacing:10) {
            Button { library.open(book) } label:{
                HStack(spacing:7) {
                    ShelfGlyph("book.fill").font(.system(size:15))
                    Text(book.progress == nil ? "开始阅读":"继续阅读").font(.system(size:15,weight:.semibold))
                }.frame(width:142,height:45).foregroundStyle(Color(hex:scheme == .dark ? 0xEFF5FA:0x203340)).contentShape(Capsule())
            }.buttonStyle(.plain).crystal(Capsule(),press:true)
            Button { library.details=book } label:{
                ShelfGlyph("ellipsis").frame(width:45,height:45).contentShape(Circle())
            }.buttonStyle(.plain).crystal(Circle(),press:true).accessibilityLabel("书籍详情、更换封面")
            }.glassGroup().padding(.top,awards.isEmpty ? 24:19)
            HStack(spacing:5) {
                if books.count>9 { Text("\(center+1) / \(books.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                else { ForEach(books.indices,id:\.self) { i in
                    Capsule().fill(Color.primary.opacity(i==center ? 0.68:0.17)).frame(width:i==center ? 15:4,height:4)
                } }
            }.padding(.top,16)
        }.selectionFeedback(center)
    }
    func settle(_ n:Int) {
        withAnimation(reduce ? nil:.spring(duration:0.42,bounce:0.03)) {
            displacement=0
            selection = books.count>1 ? n:0
        }
    }
}

enum AppAppearance:String,CaseIterable {
    case system,day,night
    var title:String { switch self { case .system:"跟随系统";case .day:"日间";case .night:"夜间" } }
    var scheme:ColorScheme? { switch self { case .system:nil;case .day:.light;case .night:.dark } }
}
private struct ShelfTop:PreferenceKey {
    static var defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=nextValue() }
}
struct Shelf: View {
    @State private var atTop=true
    @State private var beganAtTop:Bool?
    @AppStorage("app.appearance") private var mode=AppAppearance.system
    @EnvironmentObject private var library:Library
    @AppStorage("listMode") private var list = false
    @State private var removing=false
    @State private var showingArchive=false
    @State private var selectionIDs=Set<String>()
    @State private var selecting=false
    private var activeBooks:[Book] {library.state.books.filter{$0.archived != true}}
    private func archiveBooks(_ ids:Set<String>,_ hidden:Bool){
        library.archive(ids,hidden:hidden)
        selectionIDs=[];selecting=false;rail=0
    }
    private func deleteSelected(){
        library.deleteCopies(selectionIDs)
        selectionIDs=[];selecting=false;rail=0
    }
    @State private var order = 0
    @State private var rail = 0
    @State private var expanded=false
    @State private var palette:[String:Color]=[:]
    @State private var previousTint:Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func fold(_ value:Bool) {
        if !value {selectionIDs=[];selecting=false}
        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.36)) { expanded=value }
    }
    private var foldButton:some View {
        Button { fold(!expanded) } label:{
            HStack(spacing:10) {
                ShelfGlyph("books.vertical").font(.system(size:16))
                Text("全部藏书").font(.system(size:16,weight:.semibold))
                Text("\(activeBooks.count)").font(.system(size:13,weight:.medium,design:.rounded))
                    .foregroundStyle(Color(hex:scheme == .dark ? 0xC9D5DF:0x425463)).monospacedDigit()
                Path { p in
                    p.move(to:CGPoint(x:0,y:0))
                    p.addLine(to:CGPoint(x:6.5,y:6.5))
                    p.addLine(to:CGPoint(x:13,y:0))
                }
                    .stroke(Color(hex:scheme == .dark ? 0xEFF5FA:0x293F4D),
                            style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                    .frame(width:13,height:6.5)
                    .accessibilityHidden(true)
                    .rotationEffect(.degrees(expanded ? 0:180))
            }.foregroundStyle(Color(hex:scheme == .dark ? 0xeff5fa:0x203340)).padding(.horizontal,24).frame(height:50).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起全部藏书":"展开全部藏书")
            .accessibilityHint(expanded ? "下拉返回封面轮播":"上滑展开全部藏书")
            .accessibilityIdentifier("shelf.fold")
    }
    @AppStorage("shelf.spines") private var spineMode=false
    private func showcase(_ books:[Book])->some View {
        GeometryReader { g in
            let available=max(0,g.size.height-86)
            let hasAwards = library.state.awards?.contains { !$0.entries.isEmpty } == true
            // Keep the rail height stable when swiping between winners and other books.
            let reserve: CGFloat = hasAwards ? 326:284
            let width=max(94,min(252,g.size.width*0.54,(available-reserve)/1.44))
            let showcase=VStack(spacing:0) {
                Spacer(minLength:3)
                BookRail(books:books,selection:$rail,width:width,reveal:{fold(true)})
                Spacer(minLength:14)
                foldButton.padding(.bottom,12)
            }.frame(minHeight:available).frame(maxWidth:.infinity).contentShape(Rectangle())
            if available<reserve+136 {
                ScrollView { showcase }.scrollIndicators(.hidden).padding(.bottom,80)
            } else { showcase.frame(height:available) }
        }.contentShape(Rectangle())
    }
    @Environment(\.colorScheme) private var scheme
    let find: ()->Void
    let add: ()->Void
    let folder: ()->Void
    var sorted: [Book] {
        let books = activeBooks
        switch order {
        case 1: return books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case 2: return books
        default: return books.sorted { $0.lastOpened > $1.lastOpened }
        }
    }
    var body: some View {
        let recent = activeBooks.sorted { $0.lastOpened > $1.lastOpened }
        let focus=recent.isEmpty ? nil:recent[(rail % recent.count + recent.count)%recent.count]
        let nearby=recent.isEmpty ? [] : [0,1,-1,2,-2,3,-3].prefix(recent.count).map {
            recent[((rail+$0)%recent.count+recent.count)%recent.count]
        }
        let tint=focus?.coverFile.flatMap { palette[$0] ?? previousTint } ?? focus?.hue ?? .accentInk
        VStack(spacing:0) {
            HStack(spacing:0) {
                Text("书架").font(.system(size:30,weight:.bold))
                Spacer()
                HStack(spacing:12) {
                Button(action:find) { ShelfGlyph("magnifyingglass").frame(width:44,height:46) }.accessibilityLabel("找书").crystal(Circle(),press:true)
                HStack(spacing:2) {
                Menu {
                    Button("导入本地书籍",systemImage:"doc.badge.plus",action:add)
                    Button("导入文件夹",systemImage:"folder.badge.plus",action:folder)
                } label: { ShelfGlyph("plus").frame(width:40,height:46) }
                .accessibilityLabel("导入书籍")
                #if os(macOS)
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                #endif
                Menu {
                    Button(spineMode ? "首页切换为封面":"首页切换为书脊",systemImage:spineMode ? "book.closed":"books.vertical") {
                        withAnimation(.easeInOut(duration:0.25)){spineMode.toggle()}
                    }
                    Button("已移出 · 恢复书籍",systemImage:"tray") {showingArchive=true}
                    Menu("外观",systemImage:"circle.lefthalf.filled") {
                        Picker("外观",selection:Binding(get:{ mode },set:{ choice in
                            UserDefaults.standard.removeObject(forKey:"reader.night")
                            mode=choice
                        })) {
                            ForEach(AppAppearance.allCases,id:\.self) { Text($0.title).tag($0) }
                        }
                    }
                    Picker("排序",selection:$order) {
                        Text("最近阅读").tag(0); Text("书名").tag(1); Text("加入顺序").tag(2)
                    }
                    Button(list ? "切换为网格":"切换为列表",systemImage:list ? "square.grid.2x2":"list.bullet") { list.toggle() }
                } label: { ShelfGlyph("ellipsis").frame(width:40,height:44) }
                #if os(macOS)
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                #endif
                .fixedSize().tint(.primary).accessibilityLabel("书架设置")
                }.padding(.horizontal,4).crystal(Capsule(),press:true)
                }.glassGroup()
            }.font(.system(size:19,weight:.regular)).buttonStyle(.plain)
            .padding(.leading,22).padding(.trailing,20).padding(.vertical,9)
            if recent.isEmpty {
                ImportShelf(file:add,folder:folder)
            } else if !expanded {
                showcase(recent).transition(.opacity.combined(with:.scale(scale:0.96)))
            } else {
                HStack {
                    foldButton
                    Spacer()
                    Button(selecting ? "取消":"选择") {selecting.toggle();selectionIDs=[]}.padding(.horizontal,8)

                    Button { withAnimation(.easeInOut) { list.toggle() } } label:{
                        ShelfGlyph(list ? "square.grid.2x2":"list.bullet").frame(width:44,height:44)
                    }.buttonStyle(.plain).crystal(Circle(),press:true).accessibilityLabel("切换排列方式")
                }.padding(.horizontal,22).padding(.vertical,14)
                if selecting {
                    HStack {
                        Text("已选 \(selectionIDs.count) 本")
                        Spacer()
                        Button("移出书架"){archiveBooks(selectionIDs,true)}
                        Button("删除",role:.destructive){removing=true}
                    }.disabled(selectionIDs.isEmpty).padding(.horizontal,22)
                } else {Text("长按书籍可选择、换封面、移出或删除").font(.caption).foregroundStyle(.secondary)}
                ScrollView {
                LazyVGrid(columns:list ? [GridItem(.flexible())]:[GridItem(.adaptive(minimum:88,maximum:150),spacing:18,alignment:.top)],alignment:.leading,spacing:25) {
                    ForEach(sorted) { b in
                        Button {
                            if !selecting {library.open(b)}
                            else if !selectionIDs.insert(b.id).inserted {selectionIDs.remove(b.id)}
                        } label:{
                            let layout = list ? AnyLayout(HStackLayout(spacing:18)) : AnyLayout(VStackLayout(alignment:.leading,spacing:10))
                            layout {
                                Cover(book:b).frame(width:list ? 63:nil).overlay(alignment:.topTrailing) {
                                    if let prize=BookHonor.list(b,in:library.state.awards).first {
                                        Image(systemName:"trophy.fill").font(.system(size:11)).foregroundStyle(prize.color)
                                            .frame(width:24,height:24).background(.white.opacity(0.95),in:Circle())
                                            .padding(5).accessibilityLabel(prize.name+" 第"+String(prize.rank)+"名")
                                    }
                                }
                                VStack(alignment:.leading,spacing:4) {
                                    Text(b.title).font(.system(size:list ? 17:15,weight:.medium)).lineLimit(1).minimumScaleFactor(0.86)
                                    if let progress = b.progress {
                                        Text(progress >= 1 ? "已读完":"已读 \(Int(progress*100))%").foregroundStyle(Color.accentInk)
                                    } else {
                                        Text(b.author + ([8,9].contains(b.art) ? " · 英文":"")).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                }.font(.system(size:12)).frame(maxWidth:.infinity,alignment:.leading)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment:.topLeading) {
                            if selecting {Image(systemName:selectionIDs.contains(b.id) ? "checkmark.circle.fill":"circle").font(.title2).background(.regularMaterial,in:Circle()).padding(3).allowsHitTesting(false)}
                        }
                        .contextMenu {
                            Button("选择",systemImage:"checkmark.circle"){selecting=true;selectionIDs=[b.id]}
                            Button("阅读",systemImage:"book") { library.open(b) }
                            Button("更换封面",systemImage:"slider.horizontal.3") { library.details = b }
                            Button("移出书架",systemImage:"tray") { archiveBooks([b.id],true) }
                            Button("删除应用内副本",systemImage:"trash",role:.destructive){selectionIDs=[b.id];removing=true}
                        }
                    }
                }.padding(.horizontal,22).padding(.top,5).padding(.bottom,110)
                .background { GeometryReader { geo in
                    Color.clear.preference(key:ShelfTop.self,value:geo.frame(in:.named("collection")).minY)
                } }
                }.coordinateSpace(name:"collection").onPreferenceChange(ShelfTop.self) { atTop=$0 >= -1 }
                .scrollIndicators(.hidden).transition(.move(edge:.bottom).combined(with:.opacity))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance:12,coordinateSpace:.global).onChanged { g in
            let d=g.translation
            if beganAtTop==nil { beganAtTop=atTop }
            guard !recent.isEmpty,abs(d.height)>abs(d.width)*1.12 else { return }
            if !expanded && d.height < -38 { fold(true) }
            else if expanded && beganAtTop==true && d.height>48 { fold(false) }
        }.onEnded { _ in beganAtTop=nil })
        .task(id:nearby.map { $0.coverFile ?? $0.id }) {
            if let focus,focus.coverFile==nil { previousTint=focus.hue }
            for item in nearby {
                guard !Task.isCancelled else { break }
                guard let file=item.coverFile else { continue }
                if palette[file]==nil {
                    let url=Disk.folder.appendingPathComponent(file)
                    let value=await Task.detached(priority:.userInitiated) {
                        _=ShelfImages.image(url)
                        return CoverColor.pigment(url)
                    }.value
                    guard !Task.isCancelled else { break }
                    if palette.count>=128 {
                        let keep=Set(nearby.compactMap(\.coverFile))
                        palette=palette.filter { keep.contains($0.key) }
                    }
                    palette[file]=value.map { Color(hex:$0) } ?? item.hue
                }
                if file==focus?.coverFile { previousTint=palette[file] }
            }
        }
        .selectionFeedback(expanded)
        .background(alignment:.top) {
            ZStack {
                LinearGradient(colors:[tint.opacity(scheme == .dark ? 0.36:0.31),.clear],startPoint:.top,endPoint:.bottom)
                RadialGradient(colors:[tint.opacity(0.39),.clear],center:.init(x:0.32,y:0.40),startRadius:0,endRadius:292)
                RadialGradient(colors:[tint.opacity(0.23),.clear],center:.init(x:0.88,y:0.25),startRadius:0,endRadius:210)
            }.animation(reduceMotion ? nil:.easeOut(duration:0.26),value:tint).frame(maxHeight:.infinity).ignoresSafeArea().allowsHitTesting(false)
        }
        .readerChange(of:library.state.books.map(\.id)) { _,_ in rail = 0 }
        .readerChange(of:library.current?.id) { _,id in if id != nil { rail = 0;expanded=false } }
        .confirmationDialog("删除所选 \(selectionIDs.count) 本的应用内副本？",isPresented:$removing,titleVisibility:.visible) {
            Button("删除副本、进度、书签和批注",role:.destructive){deleteSelected()}
            Button("取消",role:.cancel){}
        } message:{Text("无法撤销。保留外部原文件和统计。只想隐藏，请选移出书架，可在书架设置中恢复。")}
        .sheet(isPresented:$showingArchive) {
            NavigationStack {
                List {
                    Text("移出只隐藏书籍，保留进度、书签和批注。").foregroundStyle(.secondary)
                    ForEach(library.state.books.filter{$0.archived==true}) { book in
                        HStack {Text(book.title);Spacer();Button("恢复"){archiveBooks([book.id],false)}}
                    }
                }.navigationTitle("已移出").toolbar {Button("完成"){showingArchive=false}}
            }
        }
    }
}

struct ImportShelf:View {
    let file:()->Void
    let folder:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @State private var open=false
    @State private var picking=false
    private let formats=["EPUB","PDF","TXT","DOC"]
    private let inks=[0x147b69,0xd75249,0x8056b3,0x306cce]
    var body:some View {
        ViewThatFits(in:.vertical) {
            stack(scale:1)
            stack(scale:0.68)
            buttons
        }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(.horizontal,20)
        .onAppear { open=true }
    }
    private func stack(scale:CGFloat)->some View {
        VStack(spacing:0) {
            ZStack {
                ForEach(0..<4,id:\.self) { i in
                    let spread=(open && !picking) || reduce
                    let color=Color(hex:inks[i])
                    VStack(alignment:.leading,spacing:9) {
                        Text(formats[i]).font(.system(size:12,weight:.heavy,design:.rounded)).tracking(0.4)
                        Image(systemName:["book.closed","doc.richtext","text.alignleft","doc.text"][i])
                            .font(.system(size:21,weight:.medium)).padding(.vertical,4)
                        ForEach(0..<3,id:\.self) { line in
                            Capsule().fill(color.opacity(0.32)).frame(width:line==2 ? 34:54,height:3)
                        }
                    }.foregroundStyle(color).padding(13)
                    .frame(width:94,height:128,alignment:.topLeading)
                    .background(LinearGradient(colors:[.white,color.opacity(0.18)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .background(Color.white).clipShape(RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.95),lineWidth:1.3))
                    .shadow(color:color.opacity(0.18),radius:11,x:-3,y:8)
                    .rotationEffect(.degrees(spread ? Double(i)*13-19.5:0))
                    .offset(x:spread ? (CGFloat(i)-1.5)*56:0,y:spread ? (i==0 || i==3 ? 8:-6):8)
                    .animation(reduce ? nil:.spring(response:picking ? 0.26:0.56,dampingFraction:0.78).delay(picking ? 0:0.04*Double(i)),value:spread)
                }
            }.frame(width:300,height:184).scaleEffect(scale).frame(height:184*scale)
                .background(RadialGradient(colors:[Color.blue.opacity(scheme == .dark ? 0.18:0.09),.clear],center:.center,startRadius:0,endRadius:158))
                .accessibilityHidden(true)
            Text("从第一本书开始").font(.system(size:23,weight:.semibold,design:.serif)).padding(.top,13)
            Text("选一本书，或一次导入整个文件夹").font(.subheadline).foregroundStyle(.secondary).padding(.top,8)
            buttons.padding(.top,25)
        }.padding(.bottom,18)
    }
    private var buttons:some View {
        VStack(spacing:12) {
            Button { pick(file) } label:{
                Label("导入本地书籍",systemImage:"plus").font(.headline)
                    .frame(maxWidth:.infinity).frame(height:52).foregroundStyle(.white)
                    .background(LinearGradient(colors:[Color(hex:0x539bff),Color(hex:0x245bdf)],startPoint:.topLeading,endPoint:.bottomTrailing),in:Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.45))).shadow(color:.blue.opacity(0.2),radius:10,y:5)
            }
            Button { pick(folder) } label:{
                Label("导入文件夹",systemImage:"folder.badge.plus").font(.system(size:16,weight:.medium))
                    .frame(maxWidth:.infinity).frame(height:50).crystal(Capsule(),press:true)
            }
        }.buttonStyle(.plain).frame(maxWidth:265).disabled(picking)
    }
    private func pick(_ action:@escaping ()->Void) {
        if reduce {action();return}
        picking=true
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(210))
            action()
            try? await Task.sleep(for:.milliseconds(370))
            picking=false
        }
    }
}

struct ImportStatus:View {
    let message:String
    var body:some View {
        ZStack {
            Color.black.opacity(0.13).ignoresSafeArea()
            VStack(spacing:15) {
                ProgressView()
                Text(message).font(.subheadline.weight(.medium)).multilineTextAlignment(.center).monospacedDigit().lineLimit(3)
            }.padding(25).frame(maxWidth:270).crystal(RoundedRectangle(cornerRadius:27))
        }
    }
}
