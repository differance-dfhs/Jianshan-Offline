import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ReadingSession:View {
    @Environment(Library.self) private var library
    let initial:Book
    var night:Bool?=nil
    var body:some View {
        let active=library.current ?? initial
        Reader(book:active,night:night).id(active.dataID)
    }
}

struct Reader:View {
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book
    @State private var chapters:[Chapter] = []
    @State private var marks:[PageMark]
    @State private var index:Int
    @State private var anchor:Int
    @Environment(\.scenePhase) private var scenePhase
    @State private var bodyText = ""
    @State private var fixedImage:CGImage?
    private var fixed:Bool { book.fixed == true }
    private var ready:Bool { fixed ? fixedImage != nil : pages != nil }
    @State private var pages:Typesetter?
    @State private var page = 0
    @State private var version = 0
    @Namespace private var glass
    @State private var lift:CGFloat = 0
    @State private var retry = 0
    @State private var error:String?
    @State private var controls = false
    @State private var panel:Panel?
    @State private var drag:CGFloat = 0
    @State private var style:Typography
    @State private var wallpaper = PageWallpaper()
    @State private var previousPaper = Paper.white
    @State private var hint = ""
    @AppStorage("reader.pinNavigation") private var pinned=false
    @AppStorage("reader.hideStatus") private var hideStatus=false
    @AppStorage("reader.volume") private var volume=false
    @AppStorage("reader.bothNext") private var bothNext=false
    @AppStorage("reader.turnStyle") private var turnStyle=TurnStyle.smooth
    @AppStorage("readHint") private var hasRead = false
    private enum Panel:String,Identifiable {
        case toc, settings, details
        var id:String { rawValue }
    }
    init(book:Book,showingMenu:Bool=false,night:Bool?=nil) {
        _controls = State(initialValue:showingMenu)
        _marks=State(initialValue:book.marks ?? [])
        self.book = book
        _index = State(initialValue:book.chapter)
        _anchor = State(initialValue:book.offset)
        var saved=Typography.load()
        let last=Paper(rawValue:UserDefaults.standard.integer(forKey:"reader.dayPaper")) ?? .white
        let day=saved.paper == .night ? last:saved.paper
        _previousPaper=State(initialValue:day)
        // An explicit reader choice survives dismissal, relaunch and book changes.
        if let dark = UserDefaults.standard.object(forKey:"reader.night") as? Bool ?? night {
            saved.paper=dark ? .night:day
        }
        _style = State(initialValue:saved)
    }
    private var title:String { chapters.indices.contains(index) ? chapters[index].title : book.title }
    var body:some View {
        ZStack {
            ReadingBackground(paper:style.paper,wallpaper:wallpaper).ignoresSafeArea()
                .task { await wallpaper.restore() }
            paperView
            // Never mount the full-page gesture surface behind interactive controls.
            if ready && !controls && panel == nil && error == nil {
                touchView.transition(.identity)
            }
            if !hasRead && !controls && ready {
                note(turnStyle == .vertical ? "上下滑动翻页，轻点中间打开菜单":"左右滑动翻页，上滑打开菜单")
                    .task { try? await Task.sleep(for:.seconds(3)); if !Task.isCancelled { hasRead = true } }
            }
            if !hint.isEmpty {
                note(hint).id(hint).task { try? await Task.sleep(for:.seconds(1.3)); if !Task.isCancelled { hint = "" } }
            }
            if pinned && !controls && ready && lift==0 {
                VStack { navigation;Spacer() }.zIndex(1)
            }
            menuLayer.zIndex(2)
        }.foregroundStyle(style.paper.ink).buttonStyle(.plain).tint(.accentInk)
        #if os(iOS)
        .statusBarHidden(hideStatus)
        .modifier(VolumePaging(enabled:volume && scenePhase == .active && !controls && panel==nil && ready && error==nil,turn:turn))
        #endif
        .modifier(ReadingMeter(book:book,visible:ready && !controls && panel == nil && error == nil,event:index*100000+page))
        .preferredColorScheme(style.paper == .night ? .dark:.light)
        .task(id:"\(index)-\(retry)") { await load() }
        .onChange(of:scenePhase) { _,phase in if phase != .active { library.flushPosition() } }
        .onDisappear { library.flushPosition() }
        .onChange(of:style) { old,value in
            if (old.paper == .night) != (value.paper == .night) {
                UserDefaults.standard.set(value.paper == .night,forKey:"reader.night")
            }
            let day=value.paper == .night ? old.paper:value.paper
            if day != .night { UserDefaults.standard.set(day.rawValue,forKey:"reader.dayPaper") }
            value.save()
        }
        .accessibilityAction(named:"菜单") { toggle() }
        .accessibilityAction(named:"下一页") { turn(1) }
        .accessibilityAction(named:"上一页") { turn(-1) }
        #if os(macOS)
        .background {
            HStack {
                Button("上一页") { turn(-1) }.keyboardShortcut(.leftArrow,modifiers:[])
                Button("下一页") { turn(1) }.keyboardShortcut(.rightArrow,modifiers:[])
                Button("返回") { exitReader() }.keyboardShortcut(.cancelAction)
            }.opacity(0)
        }
        #endif
        .sheet(item:$panel) { panel in
            switch panel {
            case .details:
                BookDetails(original:book)
            case .settings:
                ReadingOptions(wallpaper:wallpaper,style:$style)
                    .presentationDetents([.height(528),.large]).presentationDragIndicator(.visible)
                    #if os(macOS)
                    .frame(width:375,height:540)
                    #endif
            case .toc:
                ReaderContents(book:book,chapters:chapters,current:index,marks:marks,close:{ self.panel=nil },choose:{ n,offset in
                    jump(n,offset:offset)
                    self.panel=nil
                    controls=false
                },remove:removeMark)
            }
        }
    }
    private var paperView:some View {
            VStack(spacing:0) {
                Color.clear.frame(height:pinned ? 68:10)
                GeometryReader { proxy in
                    let key = PageLayout(size:proxy.size,style:style,index:index,version:version)
                    ZStack {
                        if let error {
                            VStack(spacing:14) {
                                Text(error).multilineTextAlignment(.center)
                                Button("重试") { retry += 1 }
                                Button("退出阅读") { exitReader() }
                            }
                        } else if let fixedImage {
                            Image(decorative:fixedImage,scale:1).resizable().scaledToFit()
                        } else if let pages, pages.ranges.indices.contains(page) {
                            #if os(iOS)
                            if turnStyle == .curl && !reduceMotion {
                                TurningPaper(pages:pages,page:page).id(ObjectIdentifier(pages.engine))
                            } else { sliding(pages,proxy.size) }
                            #else
                            sliding(pages,proxy.size)
                            #endif
                        } else { ProgressView() }
                    }.frame(width:proxy.size.width,height:proxy.size.height).clipped()
                    .onChange(of:key,initial:true) { _,_ in reflow(proxy.size) }
                }
                HStack {
                    Text(Date(),style:.time)
                    #if os(iOS)
                    ReaderBattery()
                    #endif
                    Spacer()
                    if fixed { Text("\(index+1) / \(chapters.count) 页") } else if let pages { Text("\(page+1) / \(pages.ranges.count) 页") }
                }.font(.system(size:11).monospacedDigit()).foregroundStyle(style.paper.ink.opacity(0.48)).frame(height:37)
            }.overlay(alignment:.top) {
                if !fixed && !pinned && !controls && page==0 && ready {
                    HStack {
                        Text("《"+book.title+"》").lineLimit(1)
                        Text("·")
                        Text(title).lineLimit(1).truncationMode(.middle)
                    }.font(.system(size:12)).foregroundStyle(style.paper.ink.opacity(0.48))
                        .frame(height:42).allowsHitTesting(false)
                }
            }.padding(.horizontal,fixed ? 0:style.margin).frame(maxWidth:fixed ? .infinity:720)
    }
    private func sliding(_ layout:Typesetter,_ size:CGSize)->some View {
        let vertical=turnStyle == .vertical
        let stride=vertical ? size.height+12 : size.width+CGFloat(style.margin)*2
        return ForEach(max(0,page-1)..<min(page+2,layout.ranges.count),id:\.self) { number in
            let amount=CGFloat(number-page)*stride+drag
            PrintedPage(layout:layout,page:number)
                .frame(width:size.width,height:size.height)
                .offset(x:vertical ? 0:amount,y:vertical ? amount:0)
                .accessibilityHidden(number != page)
        }
    }
    @ViewBuilder private var touchView:some View {
            if error == nil {
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { p in
                            hasRead = true
                            if (0.30...0.70).contains(p.x/max(1,g.size.width)) { toggle() }
                            else { turn(bothNext || p.x > g.size.width/2 ? 1:-1) }
                        }
                        .gesture(DragGesture(minimumDistance:16).onChanged { v in
                            let d = v.translation
                            let vertical=turnStyle == .vertical
                            if (abs(d.height)>abs(d.width)) == vertical {
                                let distance=vertical ? d.height:d.width
                                let blocked=(page==0 && distance>0) || (page+1==pages?.ranges.count && distance<0)
                                if !reduceMotion && (turnStyle == .smooth || vertical) {
                                    drag=distance*(blocked ? 0.17:1)
                                }
                                lift=0
                            } else if !vertical { lift=min(1,max(0,-d.height/110)) }
                        }.onEnded { v in
                            let d=v.predictedEndTranslation
                            hasRead=true
                            if turnStyle == .vertical {
                                if abs(d.height)>abs(d.width) && abs(d.height)>58 { turn(d.height<0 ? 1:-1) }
                            } else if abs(d.height)>abs(d.width) {
                                if d.height < -65 { withAnimation(.snappy) { controls=true } }
                                else if d.height > 90 && v.startLocation.y < g.size.height*0.32 { exitReader() }
                            } else if abs(d.width)>65 { turn(d.width<0 ? 1:-1) }
                            withAnimation(reduceMotion || turnStyle == .instant ? nil:.snappy(duration:0.23)) { drag=0;lift=0 }
                        })
                        .accessibilityHidden(true)
                }
            }
    }
    private var navigation:some View {
        HStack {
            Button(action:exitReader) {
                Image(systemName:"chevron.left").frame(width:48,height:48).crystal(Circle(),press:true)
                    .frame(width:54,height:54).contentShape(Rectangle())
            }.accessibilityLabel("退出阅读").accessibilityIdentifier("reader.exit")
            Spacer(minLength:4)
            Button { record();panel = .details } label:{
                HStack(spacing:7) {
                    Text(book.title).font(.system(size:15,weight:.medium)).lineLimit(1)
                    Image(systemName:"chevron.down").font(.caption2.bold()).opacity(0.65)
                }.padding(.horizontal,16).frame(height:44).crystal(Capsule(),press:true).contentShape(Capsule())
            }.accessibilityLabel(book.title+"，书籍详情").accessibilityIdentifier("reader.details")
            Spacer(minLength:4)
            bookmarkButton
        }.font(.system(size:19)).foregroundStyle(style.paper.ink).padding(.horizontal,18).padding(.top,6).glassGroup()
    }
    @ViewBuilder private var menuLayer:some View {
            if controls || (!ready && bodyText.isEmpty) || lift>0 {
                VStack(spacing:0) {
                    navigation
                    // Only the space strictly between the bars may dismiss the menu.
                    if controls && ready && error == nil {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { toggle() }
                            .gesture(DragGesture(minimumDistance:24).onEnded { value in
                                let delta=value.translation
                                guard abs(delta.height)>abs(delta.width) else { return }
                                if delta.height < -45 { controls=false;panel = .settings }
                                else if delta.height > 45 { toggle() }
                            }).accessibilityHidden(true)
                    } else { Spacer() }
                    if !chapters.isEmpty { toolbar }
                }.opacity(controls || !ready ? 1:Double(lift))
                    .offset(y:controls || !ready ? 0:60*(1-lift))
                    .allowsHitTesting(panel == nil && (controls || !ready))
                    .transition(.opacity)
            }
    }
    func note(_ text:String)->some View {
        VStack { Spacer(); Text(text).font(.system(size:13)).foregroundStyle(.white).padding(12).background(.black.opacity(0.76),in:Capsule()).padding(.bottom,55) }.allowsHitTesting(false)
    }
    private var toolbar:some View {
        VStack(spacing:12) {
            VStack(spacing:8) {
            Text(title).lineLimit(1).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing:14) {
                Button(fixed ? "上一页":"上一章") { jump(index-1) }.disabled(index==0)
                if fixed {
                    Slider(value:Binding(get:{ Double(index) },set:{ jump(Int($0)) }),in:0...Double(max(1,chapters.count-1)),step:1)
                        .disabled(chapters.count<2).accessibilityLabel("页码")
                } else {
                Slider(value:Binding(get:{ Double(page) },set:{ setPage(Int($0)) }),in:0...Double(max(1,(pages?.ranges.count ?? 1)-1)),step:1)
                    .disabled((pages?.ranges.count ?? 1)<2).accessibilityLabel("本章页码")
                }
                Button(fixed ? "下一页":"下一章") { jump(index+1) }.disabled(index+1>=chapters.count)
            }.font(.system(size:14))
            }.padding(.horizontal,18).padding(.vertical,14).crystal(RoundedRectangle(cornerRadius:26)).lens("position",in:glass)
            HStack(spacing:0) {
                tool("目录","list.bullet") { panel = .toc }.accessibilityIdentifier("reader.toc")
                tool("设置","slider.horizontal.3") { controls = false; panel = .settings }
                tool(style.paper == .night ? "日间":"夜间",style.paper == .night ? "sun.max":"moon") { night() }
            }.crystal(Capsule()).lens("actions",in:glass)
        }.glassGroup().padding(.horizontal,18).padding(.bottom,10)
        .simultaneousGesture(DragGesture(minimumDistance:25).onEnded { g in
            if abs(g.translation.height)>abs(g.translation.width) {
                if g.translation.height < -44 { controls=false;panel = .settings }
                if g.translation.height > 44 { controls=false }
            }
        })
    }
    func tool(_ title:String,_ symbol:String,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            VStack(spacing:6) { Image(systemName:symbol).font(.system(size:21)).frame(height:25);Text(title).font(.caption) }
                .frame(maxWidth:.infinity,minHeight:68).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var pageMark:PageMark? {
        if fixed { return marks.first { $0.chapter==index } }
        guard let pages,pages.ranges.indices.contains(page) else { return nil }
        return marks.first { mark in
            mark.position(in:chapters,book:book)==index && pages.page(for:mark.offset)==page
        }
    }
    private var bookmarkButton:some View {
        let saved=pageMark != nil
        return Button(action:toggleMark) {
            ZStack {
                if saved {
                    Image(systemName:"bookmark.fill").foregroundStyle(ribbonColor)
                        .transition(reduceMotion ? .opacity:.offset(y:-20).combined(with:.opacity).combined(with:.scale(scale:0.72)))
                } else {
                    Image(systemName:"bookmark").transition(.opacity)
                }
            }.foregroundStyle(style.paper.ink).frame(width:48,height:48).crystal(Circle())
                .frame(width:54,height:54).contentShape(Rectangle())
        }.accessibilityLabel(saved ? "移除此页书签":"添加书签")
            .accessibilityIdentifier("reader.bookmark").disabled(!ready)
            .sensoryFeedback(.selection,trigger:saved)
    }
    private func persistMarks() {
        if let i=library.state.books.firstIndex(where:{$0.id==book.id}) {
            library.state.books[i].marks=marks
        } else if library.current?.dataID==book.dataID { library.current?.marks=marks }
    }
    private func removeMark(_ mark:PageMark) {
        withAnimation(.easeOut(duration:0.18)) { marks.removeAll{$0.id==mark.id} }
        persistMarks()
    }
    private func toggleMark() {
        if let mark=pageMark { removeMark(mark);return }
        if fixed {
            marks.insert(PageMark(chapter:index,title:title,offset:0,page:index+1,quote:title,edition:book.dataID),at:0)
            persistMarks();return
        }
        guard let pages,pages.ranges.indices.contains(page) else { return }
        let r=pages.ranges[page]
        let start=max(pages.start,r.location)
        let length=max(0,r.location+r.length-start)
        let quote=(pages.content.string as NSString).substring(with:NSRange(location:start,length:length)).clean
        let mark=PageMark(chapter:index,title:title,offset:r.location,page:page+1,quote:String(quote.prefix(88)),edition:book.dataID)
        withAnimation(reduceMotion ? .easeOut(duration:0.15):.spring(response:0.38,dampingFraction:0.61)) {
            marks.insert(mark,at:0)
        }
        persistMarks()
    }
    func exitReader() {
        guard library.current?.id==book.id else { return }
        record();library.flushPosition()
        library.current=nil
    }
    func night() {
        if style.paper == .night { style.paper = previousPaper }
        else { previousPaper = style.paper; style.paper = .night }
    }
    func toggle() { withAnimation(.easeOut(duration:0.16)) { controls.toggle() } }
    func jump(_ dest:Int,last:Bool = false,offset:Int=0) {
        guard chapters.indices.contains(dest) else { return }
        if fixed {
            guard dest != index else { return }
            fixedImage=nil;error=nil;index=dest;return
        }
        if dest == index,let pages { setPage(pages.page(for:offset));return }
        anchor = last ? Int.max:offset
        bodyText = chapters[dest].text; pages = nil; error = nil; page = 0
        index = dest
        if !bodyText.isEmpty { version+=1 }
    }
    func turn(_ delta:Int) {
        if fixed { jump(index+delta);return }
        guard let pages else { return }
        if pages.ranges.indices.contains(page+delta) {
            withAnimation(reduceMotion || turnStyle == .instant || turnStyle == .curl ? nil:.easeOut(duration:0.25)) { drag=0;setPage(page+delta) }
        } else if chapters.indices.contains(index+delta) {
            jump(index+delta,last:delta<0)
        } else { hint = delta>0 ? "全书完":"已是第一页" }
    }
    func setPage(_ dest:Int) {
        guard let pages, pages.ranges.indices.contains(dest) else { return }
        page = dest
        anchor = pages.ranges[page].location
        record()
    }
    func record() {
        if fixed, fixedImage != nil, !chapters.isEmpty {
            library.record(book,chapter:index,offset:0,progress:Double(index+1)/Double(chapters.count))
            return
        }
        guard let pages, !chapters.isEmpty else { return }
        let within = page+1 == pages.ranges.count ? 1:Double(page)/Double(pages.ranges.count)
        library.record(book,chapter:index,offset:anchor,progress:(Double(index)+within)/Double(chapters.count))
    }
    func load() async {
        if !bodyText.isEmpty { return }
        error = nil
        do {
            if chapters.isEmpty { chapters = try await Disk.load(book) }
            try Task.checkCancellation()
            guard chapters.indices.contains(index) else { throw Issue("原章节已不存在，请选择目录") }
            if fixed {
                let pos=index,item=chapters[index],target=book
                let rendered=try await Task.detached { try LocalFile.render(target,item,pos) }.value
                try Task.checkCancellation()
                fixedImage=rendered;record();return
            }
            let item=chapters[index],target=book
            let value = try await Task.detached { try LocalFile.body(target,item) }.value
            try Task.checkCancellation()
            bodyText = value
            version += 1
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func reflow(_ size:CGSize) {
        guard !bodyText.isEmpty, size.width>60,size.height>55 else { return }
        let layout = Typesetter(title:title,body:bodyText,bounds:size,style:style)
        guard !layout.ranges.isEmpty else { return }
        page = layout.page(for:anchor)
        if anchor >= layout.content.length { anchor = layout.ranges[page].location }
        pages = layout
        record()
    }
}

extension Typography {
    static func load()->Typography {
        guard let data = UserDefaults.standard.data(forKey:"type"),
              var result = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        // Older settings derived paragraph spacing from the line spacing.
        if result.paragraphGap==nil { result.paragraphGap=result.spacing+4 }
        if result.fontSchema == nil {
            result.font=max(0,result.font-1)
            result.fontSchema=2
        }
        return result
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self),forKey:"type") }
}

private let ribbonColor=Color(hex:0xd85548)

#if os(iOS)
private struct ReaderBattery:View {
    @State private var level:Float = -1
    @State private var wasMonitoring=false
    private func refresh() { level=UIDevice.current.batteryLevel }
    var body:some View {
        HStack(spacing:4) {
            if level >= 0 {
                let percent=Int((level*100).rounded())
                Image(systemName:"battery.\(min(100,Int((level*4).rounded())*25))percent")
                Text("\(percent)%")
            }
        }.accessibilityElement(children:.combine)
        .onAppear {
            wasMonitoring=UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled=true
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for:UIDevice.batteryLevelDidChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onDisappear { if !wasMonitoring { UIDevice.current.isBatteryMonitoringEnabled=false } }
    }
}
#endif

struct ReaderContents:View {
    let book:Book
    let chapters:[Chapter]
    let current:Int
    let marks:[PageMark]
    let close:()->Void
    let choose:(Int,Int)->Void
    let remove:(PageMark)->Void
    @State private var bookmarks=false
    @State private var seeking:Int?
    @State private var scrubbing=false
    @Environment(\.colorScheme) private var scheme
    @Namespace private var tabs
    private var ink:Color { scheme == .dark ? Color(hex:0x85baff):Color(hex:0x245da5) }
    private var paper:Color { scheme == .dark ? Color(hex:0x17191e):Color(hex:0xfafaf9) }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:16) {
                Cover(book:book).frame(width:50,height:72)
                VStack(alignment:.leading,spacing:7) {
                    Text(book.title).font(.system(size:21,weight:.semibold,design:.serif)).lineLimit(2)
                    if !book.author.isEmpty { Text(book.author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength:0)
                Button(action:close) {
                    Image(systemName:"xmark").font(.system(size:14,weight:.semibold)).foregroundStyle(scheme == .dark ? Color.white:Color(hex:0x323942))
                        .frame(width:36,height:36).background(.primary.opacity(0.055),in:Circle()).frame(width:46,height:46).contentShape(Rectangle())
                }.accessibilityLabel("关闭目录")
            }.padding(.horizontal,23).padding(.top,28).padding(.bottom,18)
            HStack(spacing:26) {
                tab(false,"目录",chapters.count)
                tab(true,"书签",marks.count)
                Spacer()
            }.padding(.horizontal,25)
            Divider().opacity(0.54)
            if bookmarks {
                if marks.isEmpty {
                    VStack(spacing:14) {
                        Image(systemName:"bookmark").font(.system(size:34,weight:.light)).foregroundStyle(.tertiary)
                        Text("轻点阅读菜单右上角的书签，留住这一页").font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            ForEach(marks) { mark in
                                let target=mark.position(in:chapters,book:book)
                                HStack(alignment:.top,spacing:8) {
                                    Button {
                                        if let target { choose(target,mark.offset) }
                                    } label:{
                                        VStack(alignment:.leading,spacing:9) {
                                            Text(mark.title).font(.headline).lineLimit(1)
                                            Text(mark.quote).font(.system(size:15,design:.serif)).lineSpacing(5)
                                                .foregroundStyle(.secondary).lineLimit(3)
                                            Text(target == nil ? "当前版本未找到此章":"标记时 · 本章第 \(mark.page) 页")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,18).contentShape(Rectangle())
                                    }.disabled(target==nil)
                                    Button { remove(mark) } label:{
                                        Image(systemName:"bookmark.fill").foregroundStyle(ribbonColor).frame(width:44,height:48).contentShape(Rectangle())
                                    }.accessibilityLabel("移除此书签")
                                }
                                Divider().opacity(0.48)
                            }
                        }.padding(.leading,25).padding(.trailing,14).padding(.bottom,25)
                    }
                }
            } else {
                let marked=Set(marks.compactMap{$0.position(in:chapters,book:book)})
                ScrollViewReader { proxy in
                    if chapters.count>1 {
                        let n=min(chapters.count-1,max(0,seeking ?? current))
                        VStack(spacing:2) {
                            HStack {
                                Text(chapters[n].title).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer()
                                Text("\(n+1) / \(chapters.count)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                            }
                            Slider(value:Binding(get:{Double(n)},set:{ value in
                                let dest=Int(value.rounded())
                                seeking=dest
                                if !scrubbing { proxy.scrollTo(dest,anchor:.center) }
                            }),in:0...Double(chapters.count-1),step:1) { active in
                                scrubbing=active
                                if !active { proxy.scrollTo(seeking ?? current,anchor:.center) }
                            }.accessibilityLabel("快速定位章节").tint(ink)
                        }.padding(.horizontal,16).padding(.vertical,10).crystal(RoundedRectangle(cornerRadius:20))
                            .padding(.horizontal,16).padding(.vertical,9)
                    }
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(chapters.indices,id:\.self) { n in
                                let active=n==current
                                Button { choose(n,0) } label:{
                                    HStack(spacing:12) {
                                        Group {
                                            if active { Image(systemName:"text.alignleft").font(.system(size:15,weight:.semibold)) }
                                            else { Text(String(format:"%02d",n+1)).font(.system(size:12,design:.rounded)).monospacedDigit().foregroundStyle(.tertiary) }
                                        }.frame(minWidth:24)
                                        Text(chapters[n].title).font(.system(size:16,weight:active ? .semibold:.regular))
                                            .lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength:4)
                                        if marked.contains(n) { Image(systemName:"bookmark.fill").font(.system(size:13)).foregroundStyle(ribbonColor).accessibilityLabel("含书签") }
                                    }.padding(.horizontal,14).padding(.vertical,9).frame(minHeight:54)
                                    .foregroundStyle(active ? ink:Color.primary)
                                    .background(active ? ink.opacity(0.09):(seeking==n ? ink.opacity(0.055):Color.clear),in:RoundedRectangle(cornerRadius:15))
                                    .contentShape(Rectangle())
                                }.id(n)
                            }
                        }.padding(.horizontal,12).padding(.vertical,12)
                    }.onAppear { proxy.scrollTo(seeking ?? current,anchor:.center) }
                }
            }
        }.background(alignment:.top) {
            LinearGradient(colors:[ink.opacity(0.085),.clear],startPoint:.topLeading,endPoint:.bottom).frame(height:200)
        }.background(paper).buttonStyle(.plain)
        .overlay(alignment:.top) {
            Capsule().fill(.primary.opacity(scheme == .dark ? 0.30:0.18))
                .frame(width:32,height:3.5).padding(.top,10)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .presentationDragIndicator(.hidden)
        #if os(macOS)
        .frame(width:384,height:610)
        #endif
    }
    private func tab(_ saved:Bool,_ title:String,_ count:Int)->some View {
        Button {
            withAnimation(.easeOut(duration:0.18)) { bookmarks=saved }
        } label:{
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(title).font(.system(size:17,weight:.semibold))
                Text("\(count)").font(.system(size:12,weight:.medium,design:.rounded))
            }.foregroundStyle(bookmarks==saved ? Color.primary:Color.secondary)
                .frame(height:45).contentShape(Rectangle()).overlay(alignment:.bottom) {
                    if bookmarks==saved { Capsule().fill(ink).frame(width:23,height:3).matchedGeometryEffect(id:"line",in:tabs) }
                }
        }.accessibilityAddTraits(bookmarks==saved ? .isSelected:[])
    }
}
#if os(iOS)
import AVFAudio

// Scope audio observation to unobstructed reading, leaving other audio playing.
private struct VolumePaging:ViewModifier {
    let enabled:Bool
    let turn:(Int)->Void
    @State private var token:NSKeyValueObservation?
    func body(content:Content)->some View {
        content.onChange(of:enabled,initial:true) { _,active in
            if active { start() } else { stop() }
        }.onDisappear { stop() }
    }
    private func start() {
        guard token==nil else { return }
        let session=AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient,mode:.default)
            try session.setActive(true)
            token=session.observe(\.outputVolume,options:[.old,.new]) { _,event in
                guard let before=event.oldValue,let after=event.newValue,before != after else { return }
                DispatchQueue.main.async {
                    guard token != nil, UIApplication.shared.applicationState == .active else { return }
                    turn(after<before ? 1:-1)
                }
            }
        } catch { try? session.setActive(false) }
    }
    private func stop() {
        guard let token else { return }
        token.invalidate()
        self.token=nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}

// Use the system's page-curl renderer. The reader owns hit testing and chapter changes.
private struct TurningPaper:UIViewControllerRepresentable {
    let pages:Typesetter
    let page:Int
    @MainActor final class Coordinator {
        var displayed:Int?
        var animating=false
        var pending:TurningPaper?
        func show(_ item:TurningPaper,on vc:UIPageViewController) {
            if animating { pending=item;return }
            if displayed==item.page { return }
            let old=displayed
            displayed=item.page
            let target=UIHostingController(rootView:PrintedPage(layout:item.pages,page:item.page))
            target.safeAreaRegions=[]
            target.view.backgroundColor = .clear
            let animate=old.map { abs($0-item.page)==1 } ?? false
            animating=animate
            vc.setViewControllers([target],direction:(old ?? 0)>item.page ? .reverse:.forward,animated:animate) { [weak self,weak vc] _ in
                guard let self,let vc else { return }
                self.animating=false
                if let next=self.pending { self.pending=nil;self.show(next,on:vc) }
            }
        }
    }
    func makeCoordinator()->Coordinator { Coordinator() }
    func makeUIViewController(context:Context)->UIPageViewController {
        let vc=UIPageViewController(transitionStyle:.pageCurl,navigationOrientation:.horizontal)
        vc.view.backgroundColor = .clear
        vc.view.isUserInteractionEnabled=false
        context.coordinator.show(self,on:vc)
        return vc
    }
    func updateUIViewController(_ vc:UIPageViewController,context:Context) {
        context.coordinator.show(self,on:vc)
    }
}
#endif

