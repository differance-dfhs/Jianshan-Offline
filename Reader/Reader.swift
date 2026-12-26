import SwiftUI
import AVFoundation
import PDFKit
#if os(iOS)
import UIKit
#endif

struct ReadingSession:View {
    @EnvironmentObject private var library:Library
    let initial:Book
    var night:Bool?=nil
    var body:some View {
        let active=library.current ?? initial
        Reader(book:active,night:night).id(active.dataID)
    }
}

struct Reader:View {
    @EnvironmentObject private var library:Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book
    @StateObject private var narrator=ChapterNarrator()
    @AppStorage("app.appearance") private var appMode=AppAppearance.system
    @State private var chapters:[Chapter] = []
    @State private var marks:[PageMark]
    @State private var index:Int
    @State private var anchor:Int
    @Environment(\.scenePhase) private var scenePhase
    @State private var leaves=[Int:PreparedLeaf]()
    @State private var failed=Set<Int>()
    @State private var layoutKey:PageLayout?
    @State private var request=0
    @State private var page=0
    private var pages:Typesetter? {leaves[index]?.layout}
    private var fixedImage:CGImage? {leaves[index]?.image}
    private var fixed:Bool {book.fixed == true}
    private var ready:Bool {leaves[index] != nil}
    #if os(iOS)
    @State private var scrollHandle=ScrollHandle()
    private var rolling:Bool {turnStyle == .vertical}
    private var curling:Bool {turnStyle == .curl && !reduceMotion}
    #else
    private var rolling:Bool {false}
    private var curling:Bool {false}
    #endif
    @Namespace private var glass
    @State private var lift:CGFloat = 0
    @State private var retry = 0
    @State private var error:String?
    @State private var controls = false
    @State private var panel:Panel?
    @State private var drag:CGFloat = 0
    @State private var automatic=false
    @State private var forward=true
    @AppStorage("reader.autoDelay") private var autoDelay=30.0
    @State private var style:Typography
    @StateObject private var wallpaper = PageWallpaper()
    @State private var previousPaper = Paper.white
    @State private var hint = ""
    @AppStorage("reader.pinNavigation") private var pinned=false
    @AppStorage("reader.hideStatus") private var hideStatus=false
    @AppStorage("reader.volume") private var volume=false
    @AppStorage("reader.bothNext") private var bothNext=false
    @AppStorage("reader.turnStyle") private var turnStyle=TurnStyle.smooth
    @AppStorage("readHint") private var hasRead = false
    private enum Panel:String,Identifiable {
        case toc, settings, details,listen,notebook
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
        if let dark = night ?? (UserDefaults.standard.object(forKey:"reader.night") as? Bool) {
            saved.paper=dark ? .night:day
        }
        _style = State(initialValue:saved)
    }
    private var title:String { chapters.indices.contains(index) ? chapters[index].title : book.title }

    @State private var activeInk:ReadingInk?
    @State private var inkAnchor:CGRect?
    private func closeInk(){activeInk=nil;painted=[];inkAnchor=nil}
    @State private var choosing=false
    @State private var painted:[CGRect]=[]
    private var thisCopy:Book { library.state.books.first(where:{$0.dataID==book.dataID}) ?? library.current ?? book }
    private func changeInk(_ note:ReadingInk,_ remove:Bool) {
        var next=(thisCopy.annotations ?? []).filter{$0.id != note.id}
        if !remove {next.insert(note,at:0)}
        if let i=library.state.books.firstIndex(where:{$0.dataID==book.dataID}){library.state.books[i].annotations=next}
        else if library.current?.dataID==book.dataID {library.current?.annotations=next}
        closeInk();panel=nil;retry+=1
    }
    @State private var printedOrigin=CGPoint.zero
    private func inkHit(_ raw:CGPoint)->(Int,Int,Int,CGFloat)? {
        let point=CGPoint(x:raw.x-printedOrigin.x,y:raw.y-printedOrigin.y)
        #if os(iOS)
        if rolling {return scrollHandle.view?.inkHit(point)}
        #endif
        guard let x=pages?.character(page,point:point) else{return nil}
        return (index,page,x,0)
    }
    private func select(_ drag:DragGesture.Value,finish:Bool) {
        guard !fixed,ready,!controls,panel==nil,
              let a=inkHit(drag.startLocation),let b=inkHit(drag.location),a.0==b.0,
              let layout=leaves[a.0]?.layout else{return}
        let body=layout.content.string as NSString
        let raw=NSRange(location:min(a.2,b.2),length:abs(b.2-a.2)+1)
        guard raw.length<=2000,NSMaxRange(raw)<=body.length else{return}
        let range=body.rangeOfComposedCharacterSequences(for:raw)
        let quote=body.substring(with:range)
        guard !quote.clean.isEmpty else{return}
        painted=layout.fragments(a.1,range).map{CGRect(x:$0.minX,y:a.3+layout.rect.boundingBox.height-$0.maxY,width:$0.width,height:$0.height)}
        if finish {
            let local=painted.reduce(CGRect.null){$0.union($1)}
            inkAnchor=local.isNull ? CGRect(origin:drag.location,size:.zero):local.offsetBy(dx:printedOrigin.x,dy:printedOrigin.y)
            activeInk=thisCopy.editionInk.first(where:{$0.chapter==a.0 && range.length<=2 && NSLocationInRange(range.location,$0.range)}) ??
                ReadingInk(edition:book.dataID,chapter:a.0,title:chapters[a.0].title,start:range.location,quote:quote)
            automatic=false
        }
    }
    private var inkGesture:some Gesture {
        LongPressGesture(minimumDuration:0.38,maximumDistance:10).sequenced(before:DragGesture(minimumDistance:0,coordinateSpace:.global))
            .onChanged { value in
                if case .second(true,let d)=value {choosing=true;if let d {select(d,finish:false)}}
            }.onEnded {value in
                if case .second(true,let d?)=value {select(d,finish:true)}
                if activeInk==nil {painted=[]};choosing=false;drag=0
            }
    }
    private var canAdvance:Bool {automatic && !controls && panel==nil && scenePhase == .active && ready && error==nil}
    private func autoTurn() async {
        while canAdvance && !Task.isCancelled {
            do { try await Task.sleep(for:.seconds(autoDelay)) } catch {return}
            guard canAdvance,!Task.isCancelled else{return}
            if index+1>=chapters.count && (fixed || page+1 >= (pages?.ranges.count ?? 0)) {automatic=false;hint="全书完";return}
            turn(1)
        }
    }
    private var readingSurface:some View {
        ZStack {
            ReadingBackground(paper:style.paper,wallpaper:wallpaper).ignoresSafeArea()
            paperView
        }
        .id(turnStyle == .cover ? "\(index)-\(page)" : "page")
        .transition(.asymmetric(insertion:.identity,removal:.move(edge:forward ? .leading:.trailing)))
    }
    private var contents:some View {
        ZStack {
            readingSurface
            // Never mount the full-page gesture surface behind interactive controls.
            if ready && !rolling && !curling && !controls && panel == nil && error == nil {
                touchView.transition(.identity)
            }
            if !hasRead && !controls && ready {
                note(turnStyle == .vertical ? "上下连续滚动，轻点中间打开菜单":"左右滑动翻页，轻点中央打开菜单")
                    .task { try? await Task.sleep(for:.seconds(3)); if !Task.isCancelled { hasRead = true } }
            }
            if !hint.isEmpty {
                note(hint).id(hint).task { try? await Task.sleep(for:.seconds(1.3)); if !Task.isCancelled { hint = "" } }
            }
            if pinned && !verticalBook && !controls && ready && lift==0 {
                VStack { navigation;Spacer() }.zIndex(1)
            }
            menuLayer.zIndex(2)
        }.simultaneousGesture(inkGesture,including:!fixed && ready && !controls && panel==nil && activeInk==nil ? .all:.subviews)
        .overlay {
            if let activeInk {
                InkEditor(note:activeInk,existing:thisCopy.editionInk.contains(where:{$0.id==activeInk.id}),
                    anchor:inkAnchor,save:changeInk,cancel:closeInk).id(activeInk.id)
            }
        }
        .foregroundStyle(style.paper.ink).buttonStyle(.plain).tint(.accentInk)
        #if os(iOS)
        .statusBarHidden(hideStatus)
        .modifier(VolumePaging(enabled:volume && activeInk==nil && !narrator.busy && scenePhase == .active && !controls && panel==nil && ready && error==nil,turn:turn))
        #endif
    }
    var body:some View {
        contents
        .modifier(ReadingMeter(book:book,visible:ready && !controls && panel == nil && error == nil,event:index*100000+page))
        .preferredColorScheme(style.paper == .night ? .dark:.light)
        .readerChange(of:scenePhase) { _,phase in if phase != .active { syncScroll();library.flushPosition() } }
        .task {await wallpaper.restore()}
        .task(id:canAdvance) {await autoTurn()}
        .onDisappear { narrator.schedule(0);narrator.stop();library.flushPosition() }
        .readerChange(of:index) { _,_ in narrator.stop() }
        .readerChange(of:style) { old,value in
            if (old.paper == .night) != (value.paper == .night) {
                appMode=value.paper == .night ? .night:.day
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
        #if os(iOS)
        .allowsHitTesting(panel != .settings)
        .accessibilityHidden(panel == .settings)
        .overlay(alignment:.bottom) {
            if panel == .settings {
                Color.black.opacity(0.16).ignoresSafeArea()
                    .onTapGesture { panel=nil }.accessibilityHidden(true)
                    .transition(.opacity)
                ReadingOptions(automatic:$automatic,wallpaper:wallpaper,style:$style,fixed:fixed,close:{panel=nil},showContents:{panel = .toc})
                    .transition(reduceMotion ? .opacity:.move(edge:.bottom))
            }
        }
        .animation(reduceMotion ? nil:.easeOut(duration:0.21),value:panel == .settings)
        .sheet(item:presentedPanel) { destination in panelContent(destination) }
        #else
        .sheet(item:$panel) { destination in panelContent(destination) }
        #endif
    }
    #if os(iOS)
    // Settings live over the printed page. Only the other destinations use a system sheet.
    private var presentedPanel:Binding<Panel?> {
        Binding(get:{panel == .settings ? nil:panel},set:{value in
            if panel != .settings {panel=value}
        })
    }
    #endif
    @ViewBuilder private func panelContent(_ destination:Panel)->some View {
            switch destination {
            case .notebook:
                InkBrowser(books:[thisCopy],choose:{ _,n in
                    jump(n.chapter,offset:n.start);panel=nil;controls=false
                },edit:{n in controls=false;panel=nil;inkAnchor=nil;activeInk=n})
            case .details:
                BookDetails(original:book)
            case .listen:
                NarrationPanel(player:narrator,title:title,start:readAloud)
                    .onAppear { if !narrator.busy {readAloud()} }
                    .presentationDetents([.height(458),.large]).presentationDragIndicator(.visible)
            case .settings:
                #if os(iOS)
                EmptyView()
                #else
                ReadingOptions(automatic:$automatic,wallpaper:wallpaper,style:$style,fixed:fixed,showContents:{panel = .toc})
                    .frame(width:375,height:540)
                    #endif
            case .toc:
                ReaderContents(book:thisCopy,notebook:{self.panel = .notebook},chapters:chapters,current:index,marks:marks,close:{ self.panel=nil },choose:{ n,offset in
                    jump(n,offset:offset)
                    self.panel=nil
                    controls=false
                },remove:removeMark)
            }
    }
    private var verticalBook:Bool {style.upright==true && !fixed}
    private var verticalTitle:some View {
        GeometryReader { area in
            let limit=max(4,Int(area.size.height/17))
            let line="︽"+book.title+"︾  ·  "+title
            let label=line.count>limit ? String(line.prefix(limit-1))+"…":line
            Text(label.map(String.init).joined(separator:"\n"))
                .font(.system(size:12,design:.serif)).lineSpacing(1).multilineTextAlignment(.center)
                .foregroundStyle(style.paper.ink.opacity(pinned ? 0.82:0.52))
                .frame(width:area.size.width,height:area.size.height)
                .accessibilityLabel(book.title+"，"+title)
        }
    }
    @AppStorage("reader.pageInfo") private var info=PageInfo()
    private var readingFraction:Double {
        guard !chapters.isEmpty else{return 0}
        let total=max(1,pages?.ranges.count ?? 1)
        let within=fixed || page+1>=total ? 1:Double(page)/Double(total)
        return min(1,max(0,(Double(index)+within)/Double(chapters.count)))
    }
    private func pageBand(_ place:PageInfo.Place)->some View {
        let current=fixed ? index+1:page+1
        let total=fixed ? chapters.count:(pages?.ranges.count ?? 0)
        let showPage=info[.page]==place
        let showTotal=info[.total]==place
        return HStack(spacing:7) {
            if info[.chapter]==place {
                Text(title).truncationMode(.middle).layoutPriority(-1)
            }
            if info[.time]==place {
                TimelineView(.periodic(from:Date(),by:15)) { tick in Text(tick.date,style:.time) }
            }
            #if os(iOS)
            if info[.battery]==place {ReaderBattery()}
            #endif
            Spacer(minLength:0)
            if info[.progress]==place {Text(String(format:"%.1f%%",readingFraction*100))}
            if total>0 && (showPage || showTotal) {
                Text(showPage && showTotal ? "\(current) / \(total) 页":showPage ? "第 \(current) 页":"共 \(total) 页")
            }
        }
        .font(.system(size:11).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.74)
        .foregroundStyle(style.paper.ink.opacity(0.55)).padding(.horizontal,fixed ? 14:0)
        .opacity(ready && !controls ? 1:0).allowsHitTesting(false)
    }
    private var paperView:some View {
            VStack(spacing:0) {
                if pinned && !verticalBook { Color.clear.frame(height:68) }
                if info.has(.top) {
                    pageBand(.top).frame(height:32)
                } else if !pinned || verticalBook {Color.clear.frame(height:10)}
                GeometryReader { proxy in
                    let key = PageLayout(size:proxy.size,style:style,index:index,version:retry,scroll:rolling)
                    ZStack {
                        if let error {
                            VStack(spacing:14) {
                                Text(error).multilineTextAlignment(.center)
                                Button("重试") { retry += 1 }
                                Button("退出阅读") { exitReader() }
                            }
                        } else if rolling && ready && layoutKey?.scroll==true {
                            #if os(iOS)
                            ContinuousPaper(leaves:leaves,chapter:index,anchor:anchor,request:request,handle:scrollHandle,pull:pullBookmark,
                                moved:{ n,p,o in
                                    guard leaves[n] != nil else{return}
                                    index=n;page=p;anchor=o;record()
                                },retry:{jump($0)},failed:failed,tapped:{ x in
                                    hasRead=true
                                    if (0.3...0.7).contains(x.x) && (0.32...0.68).contains(x.y){toggle()}else{turn(bothNext || x.x>=0.40 ? 1:-1)}
                                })
                            #endif
                        } else if curling && ready {
                            #if os(iOS)
                            TurningPaper(leaves:leaves,pull:pullBookmark,position:.init(chapter:index,page:page),completed:{ destination in
                                guard leaves[destination.chapter] != nil else{return}
                                index=destination.chapter;page=destination.page
                                anchor=pages?.ranges[page].location ?? 0
                                hasRead=true;record()
                            },tap:{ x in
                                hasRead=true
                                if (0.3...0.7).contains(x.x) && (0.32...0.68).contains(x.y) {toggle()}else{turn(bothNext || x.x>=0.40 ? 1:-1)}
                            })
                            #endif
                        } else if let fixedImage {
                            Image(decorative:fixedImage,scale:1).resizable().scaledToFit()
                        } else if let pages, pages.ranges.indices.contains(page) {
                            sliding(pages,proxy.size)
                        } else { ProgressView() }
                    }.frame(width:proxy.size.width,height:proxy.size.height).clipped()
                    .readerChange(of:proxy.frame(in:.global).origin,initial:true){_,p in printedOrigin=p}
                    .overlay {
                        ZStack(alignment:.topLeading) {
                            Color.clear
                            ForEach(painted.indices,id:\.self){i in
                                let rect=painted[i]
                                Rectangle().fill(Color.blue.opacity(0.25)).frame(width:rect.width,height:rect.height)
                                    .offset(x:rect.minX,y:rect.minY)
                            }
                        }.allowsHitTesting(false)
                    }
                    .task(id:key) { await load(key) }
                }
                if info.has(.bottom) {
                    pageBand(.bottom).frame(height:style.footer ?? 37)
                } else { Color.clear.frame(height:max(8,(style.footer ?? 37)-24)) }
            }.padding(.trailing,verticalBook && pinned ? 48:0)
            .overlay(alignment:.trailing) {
                if verticalBook && !controls && ready {
                    if pinned {
                        VStack(spacing:8) {
                            Button(action:exitReader) { Image(systemName:"chevron.left").frame(width:44,height:44).crystal(Circle(),press:true) }.accessibilityLabel("退出阅读")
                            Button { record();panel = .details } label:{verticalTitle.frame(width:44).contentShape(Rectangle())}
                            bookmarkButton
                        }.frame(width:44).padding(.vertical,10)
                    } else if page==0 && info[.chapter] == .opening {
                        verticalTitle.frame(width:20).padding(.bottom,37).allowsHitTesting(false)
                    }
                }
            }.overlay(alignment:.top) {
                if info[.chapter] == .opening && !verticalBook && !rolling && !fixed && !pinned && !controls && page==0 && ready {
                    HStack {
                        Text("《"+book.title+"》").lineLimit(1)
                        Text("·")
                        Text(title).lineLimit(1).truncationMode(.middle)
                    }.font(.system(size:12)).foregroundStyle(style.paper.ink.opacity(0.48))
                        .frame(height:42).padding(.top,info.has(.top) ? 24:0).allowsHitTesting(false)
                }
            }.padding(.horizontal,fixed ? 0:style.margin).frame(maxWidth:fixed ? .infinity:720)
    }
    private func sliding(_ layout:Typesetter,_ size:CGSize)->some View {
        let vertical=turnStyle == .vertical
        let stride=vertical ? size.height+12 : size.width+CGFloat(style.margin)*2
        return ForEach(max(0,page-1)..<min(page+2,layout.ranges.count),id:\.self) { number in
            let amount=CGFloat(number-page)*stride+drag
            PrintedPage(layout:layout,page:number).equatable()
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
                            if (0.30...0.70).contains(p.x/max(1,g.size.width)) && (0.32...0.68).contains(p.y/max(1,g.size.height)) { toggle() }
                            else { turn(bothNext || p.x >= g.size.width*0.40 ? 1:-1) }
                        }
                        .gesture(DragGesture(minimumDistance:10).onChanged { v in
                            guard !choosing else{return}
                            let d = v.translation
                            let vertical=turnStyle == .vertical
                            if (abs(d.height)>abs(d.width)) == vertical {
                                let distance=vertical ? d.height:d.width
                                let blocked=(page==0 && distance>0) || (page+1==pages?.ranges.count && distance<0)
                                if !reduceMotion && (turnStyle == .smooth || vertical) {
                                    drag=distance*(blocked ? 0.17:1)
                                }
                                lift=0
                            }
                        }.onEnded { v in
                            guard !choosing && panel==nil && activeInk==nil else{return}
                            let d=v.translation
                            hasRead=true
                            if d.height>0 && d.height>abs(d.width)*1.65 {
                                if d.height>=52 {pullBookmark()}
                            } else if abs(d.width)>=12 && turnStyle != .vertical {turn(d.width<0 ? 1:-1)}
                            else if abs(d.height)>=18 {turn(d.height<0 ? 1:-1)}
                            withAnimation(reduceMotion || turnStyle == .instant ? nil:.easeInOut(duration:0.23)) { drag=0;lift=0 }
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
            if controls || !ready || lift>0 {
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

    private var quickPlayer:some View {
        VStack(spacing:9) {
            HStack(spacing:12) {
                Cover(book:book).frame(width:33,height:48)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(size:16,weight:.semibold)).lineLimit(1)
                    Label(narrator.paused ? "已暂停":narrator.status,systemImage:"waveform")
                        .font(.caption).foregroundStyle(Color.blue).lineLimit(1)
                }
                Spacer()
                Button {narrator.stop()} label:{ Image(systemName:"xmark").frame(width:42,height:42) }.accessibilityLabel("结束朗读")
            }
            HStack {
                Button(narrator.speed.formatted()+"×"){narrator.cycleSpeed()}.frame(minWidth:43,minHeight:44)
                Spacer()
                Button {narrator.skip(-1)} label:{Image(systemName:"backward.end.fill").frame(width:40,height:44)}.accessibilityLabel("上一句")
                Spacer()
                Button {narrator.togglePause()} label:{
                    Image(systemName:narrator.paused ? "play.fill":"pause.fill").font(.title3)
                        .frame(width:48,height:48).foregroundStyle(.white)
                        .background(LinearGradient(colors:[Color(hex:0x7fbaff),Color(hex:0x2e76de)],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                        .shadow(color:.blue.opacity(0.23),radius:7,y:4)
                }.accessibilityLabel(narrator.paused ? "继续朗读":"暂停朗读")
                Spacer()
                Button {narrator.skip(1)} label:{Image(systemName:"forward.end.fill").frame(width:40,height:44)}.accessibilityLabel("下一句")
                Spacer()
                Button {controls=false;panel = .listen} label:{ Image(systemName:"slider.horizontal.3").frame(width:43,height:44) }.accessibilityLabel("音色与定时")
            }
        }.padding(.horizontal,17).padding(.vertical,14)
    }
    private var toolbar:some View {
        VStack(spacing:0) {
            if narrator.busy {quickPlayer} else {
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
            }.padding(.horizontal,18).padding(.vertical,14)
            }
            HStack(spacing:0) {
                tool("目录",icon:ContentsGlyph()) { controls=false;panel = .toc }.accessibilityIdentifier("reader.toc")
                if !narrator.busy && (!fixed || (chapters.indices.contains(index) && chapters[index].text=="pdf")) {tool("朗读","headphones") {syncScroll();readAloud();if !narrator.busy && !fixed {controls=false;panel = .listen}}}
                tool("设置","slider.horizontal.3") { controls = false; panel = .settings }
                tool(style.paper == .night ? "日间":"夜间",style.paper == .night ? "sun.max":"moon") { night() }
            }.padding(.horizontal,8)
        }.tint(.primary).frame(maxWidth:640).frame(maxWidth:.infinity)
            .background(RoundedRectangle(cornerRadius:25,style:.continuous).fill(style.paper.background).padding(.bottom,-40))
            .environment(\.colorScheme,style.paper == .night ? .dark:.light)
        .simultaneousGesture(DragGesture(minimumDistance:25).onEnded { g in
            if abs(g.translation.height)>abs(g.translation.width) {
                if g.translation.height < -44 { controls=false;panel = .settings }
                if g.translation.height > 44 { controls=false }
            }
        })
    }
    func tool(_ title:String,_ symbol:String,_ action:@escaping ()->Void)->some View {
        tool(title,icon:Image(systemName:symbol).font(.system(size:21)),action)
    }
    private func tool<Icon:View>(_ title:String,icon:Icon,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            icon.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
        }.buttonStyle(ReadingIconPress()).accessibilityLabel(title)
    }
    private struct ReadingIconPress:ButtonStyle {
        @Environment(\.accessibilityReduceMotion) private var reduce
        func makeBody(configuration c:Configuration)->some View {
            c.label.foregroundStyle(Color.primary.opacity(c.isPressed ? 1:0.74))
                .scaleEffect(c.isPressed && !reduce ? 1.14:1)
                .animation(reduce ? nil:.spring(response:0.22,dampingFraction:0.75),value:c.isPressed)
        }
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
            .selectionFeedback(saved)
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
    private func readAloud(){
        if fixed {
            let url=Disk.folder.appendingPathComponent(book.dataID+"-pages"),target=index
            narrator.status="正在提取本页文字…"
            Task {
                let text=await Task.detached { PDFDocument(url:url)?.page(at:target)?.string ?? "" }.value
                guard index==target,(panel == .listen || controls) else{return}
                narrator.start(text)
                if !narrator.busy {hint=narrator.status}
            }
            return
        }
        guard let pages,pages.ranges.indices.contains(page) else{narrator.status="正文尚未加载";return}
        let start=max(pages.start,rolling ? anchor:pages.ranges[page].location)
        guard start<pages.content.length else {narrator.status="本章已读完";return}
        narrator.start((pages.content.string as NSString).substring(from:start).replacingOccurrences(of:"\u{fffc}",with:""))
    }
    private func pullBookmark() {
        guard ready,!controls,panel==nil else{return}
        syncScroll()
        guard pageMark==nil else {hint="本页已有书签";return}
        toggleMark()
        hint="已添加书签"
        #if os(iOS)
        UIImpactFeedbackGenerator(style:.light).impactOccurred()
        #endif
    }
    private func toggleMark() {
        syncScroll()
        if let mark=pageMark { removeMark(mark);return }
        if fixed {
            marks.insert(PageMark(chapter:index,title:title,offset:0,page:index+1,quote:title,edition:book.dataID),at:0)
            persistMarks();return
        }
        guard let pages,pages.ranges.indices.contains(page) else { return }
        let r=pages.ranges[page]
        let start=min(pages.content.length,max(pages.start,rolling ? anchor:r.location))
        let length=max(0,r.location+r.length-start)
        let quote=(pages.content.string as NSString).substring(with:NSRange(location:start,length:length)).clean
        let mark=PageMark(chapter:index,title:title,offset:rolling ? anchor:r.location,page:page+1,quote:String(quote.prefix(88)),edition:book.dataID)
        withAnimation(reduceMotion ? .easeOut(duration:0.15):.spring(response:0.38,dampingFraction:0.61)) {
            marks.insert(mark,at:0)
        }
        persistMarks()
    }
    func exitReader() {
        guard library.current?.id==book.id else { return }
        syncScroll();record();library.flushPosition()
        library.current=nil
    }
    func night() {
        if style.paper == .night { style.paper = previousPaper }
        else { previousPaper = style.paper; style.paper = .night }
    }
    func toggle() { if automatic {automatic=false;hint="自动翻页已暂停"};syncScroll();withAnimation(.easeOut(duration:0.16)) { controls.toggle() } }
    func jump(_ dest:Int,last:Bool = false,offset:Int=0) {
        guard chapters.indices.contains(dest) else { return }
        anchor=last ? Int.max:offset
        index=dest;error=nil;request+=1
        page=pages?.page(for:anchor) ?? 0
        if let pages,anchor>=pages.content.length {anchor=pages.ranges[page].location}
        if ready {record()}else{failed.remove(dest);retry+=1}
    }
    private func syncScroll(){
        #if os(iOS)
        if rolling {scrollHandle.view?.commit()}
        #endif
    }
    func turn(_ delta:Int) {
        guard activeInk==nil else{return}
        forward=delta>0
        #if os(iOS)
        if rolling {scrollHandle.view?.advance(delta,animated:!reduceMotion);return}
        #endif
        if fixed { withAnimation(turnStyle == .cover && !reduceMotion ? .easeOut(duration:0.32):nil){jump(index+delta)};return }
        guard let pages else { return }
        if pages.ranges.indices.contains(page+delta) {
            withAnimation(reduceMotion || turnStyle == .instant || turnStyle == .curl ? nil:.timingCurve(0.22,0.68,0.22,1,duration:0.27)) { drag=0;setPage(page+delta) }
        } else if chapters.indices.contains(index+delta) {
            withAnimation(turnStyle == .cover && !reduceMotion ? .easeOut(duration:0.32):nil){jump(index+delta,last:delta<0)}
        } else { hint = delta>0 ? "全书完":"已是第一页" }
    }
    func setPage(_ dest:Int) {
        guard let pages, pages.ranges.indices.contains(dest) else { return }
        page = dest
        anchor = pages.ranges[page].location
        if rolling {request+=1}
        record()
    }
    func record() {
        if fixed, fixedImage != nil, !chapters.isEmpty {
            library.record(book,chapter:index,offset:0,progress:Double(index+1)/Double(chapters.count))
            return
        }
        guard pages != nil, !chapters.isEmpty else { return }
        library.record(book,chapter:index,offset:anchor,progress:readingFraction)
    }
    // The worker is the only owner until it hands the completed layout to the main actor.
    private struct PreparedText: @unchecked Sendable { let value:Typesetter }
    private func prepare(_ n:Int,_ key:PageLayout) async throws -> PreparedLeaf {
        let target=book,item=chapters[n],notes=thisCopy.editionInk.filter{$0.chapter==n}
        if fixed {
            let rendering=Task.detached { try LocalFile.render(target,item,n) }
            let image=try await rendering.value
            try Task.checkCancellation()
            return PreparedLeaf(layout:nil,image:image)
        }
        let text=try await Task.detached {try LocalFile.body(target,item)}.value
        try Task.checkCancellation()
        // Resolve the user font registry on the UI thread before creating immutable frames.
        let faces=Typesetter.families(key.style.font)
        let task=Task.detached(priority:n==key.index ? .userInitiated:.utility) {
            PreparedText(value:Typesetter(title:item.title,body:text,bounds:key.size,style:key.style,faces:faces,scroll:key.scroll,pictures:LocalFile.pictures(target,text),notes:notes))
        }
        let layout=await withTaskCancellationHandler(operation:{await task.value.value},onCancel:{task.cancel()})
        try Task.checkCancellation()
        guard !layout.ranges.isEmpty else {throw Issue("无法排版这一章")}
        return PreparedLeaf(layout:layout,image:nil)
    }
    private func load(_ key:PageLayout) async {
        guard key.size.width>60,key.size.height>55 else {return}
        let pos=key.index
        error=nil
        do {
            if chapters.isEmpty {
                let result=try await Disk.load(book)
                try Task.checkCancellation()
                chapters=result
                if let i=library.state.books.firstIndex(where:{$0.dataID==book.dataID}),(library.state.books[i].paperPages ?? 0)<=0 {
                    library.state.books[i].paperPages=Book.paperEstimate(result,fixed:fixed)
                }
            }
            guard chapters.indices.contains(pos) else {throw Issue("原章节已不存在，请选择目录")}
            let rebuild=layoutKey?.version != key.version || layoutKey?.size != key.size || layoutKey?.style != key.style || layoutKey?.scroll != key.scroll
            if rebuild || leaves[pos]==nil {
                if rebuild && ready {try await Task.sleep(for:.milliseconds(55))}
                let value=try await prepare(pos,key)
                try Task.checkCancellation()
                guard index==pos else{return}
                leaves.removeAll();failed=[]
                leaves[pos]=value
                request+=1
                page=value.layout?.page(for:anchor) ?? 0
                if let layout=value.layout,anchor>=layout.content.length {anchor=layout.ranges[page].location}
                record()
            }
            layoutKey=key
            let radius=key.scroll && !fixed ? 2:1
            if leaves.keys.contains(where:{abs($0-pos)>radius}) {leaves=leaves.filter {abs($0.key-pos)<=radius}}
            if !failed.isEmpty {failed=[]}
            // Avoid starting unnecessary reads while scrubbing the directory.
            if !key.scroll {try await Task.sleep(for:.milliseconds(80))}
            for delta in 1...radius {
                for n in [pos+delta,pos-delta] where chapters.indices.contains(n) && leaves[n]==nil {
                    if delta>1 && leaves[(pos+n)/2]==nil {continue}
                    try Task.checkCancellation()
                    do {
                        let value=try await prepare(n,key)
                        try Task.checkCancellation()
                        guard index==pos else{return}
                        leaves[n]=value
                    } catch {
                        if key.scroll && !Task.isCancelled {failed.insert(n)}
                    }
                }
            }
        }catch{if !Task.isCancelled && index==pos {self.error=error.localizedDescription}}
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
    let notebook:()->Void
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
                Button("批注 "+String(book.editionInk.count),action:notebook).font(.subheadline).foregroundStyle(.secondary)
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
                    }
                    .padding(.trailing,chapters.count>1 ? 24:0)
                    .overlay(alignment:.trailing) {
                        if chapters.count>1 {
                            let n=min(chapters.count-1,max(0,seeking ?? current))
                            GeometryReader { g in
                                let travel=max(1,g.size.height-38)
                                ZStack(alignment:.top) {
                                    Capsule().fill(.secondary.opacity(0.16)).frame(width:2)
                                    Capsule().fill(.secondary.opacity(0.72)).frame(width:5,height:38)
                                        .offset(y:travel*CGFloat(n)/CGFloat(chapters.count-1))
                                }.frame(maxWidth:.infinity).contentShape(Rectangle())
                                .gesture(DragGesture(minimumDistance:0).onChanged{v in
                                    let ratio=max(0,min(1,(v.location.y-19)/travel))
                                    let to=Int((ratio*CGFloat(chapters.count-1)).rounded())
                                    scrubbing=true
                                    if seeking != to { seeking=to;proxy.scrollTo(to,anchor:.center) }
                                }.onEnded{_ in scrubbing=false})
                                .accessibilityLabel("快速定位章节")
                                .accessibilityValue("\(n+1) / \(chapters.count)")
                                .accessibilityAdjustableAction{d in
                                    let to=max(0,min(chapters.count-1,n+(d == .increment ? 1:-1)))
                                    seeking=to;proxy.scrollTo(to,anchor:.center)
                                }
                            }.frame(width:36).padding(.vertical,16)
                        }
                    }
                    .overlay {
                        if scrubbing,let n=seeking {
                            Text("\(n+1) / \(chapters.count)   "+chapters[n].title).lineLimit(1)
                                .font(.subheadline).padding().crystal(Capsule()).padding(.horizontal,30).allowsHitTesting(false)
                        }
                    }
                    .onAppear { proxy.scrollTo(seeking ?? current,anchor:.center) }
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
        content.readerChange(of:enabled,initial:true) { _,active in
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

// UIKit controls the curl under the finger. Only completed turns change progress.
private struct TurningPaper:UIViewControllerRepresentable {
    struct Position:Equatable {
        let chapter:Int,page:Int
    }
    let leaves:[Int:PreparedLeaf]
    let pull:()->Void
    let position:Position
    let completed:(Position)->Void
    let tap:(CGPoint)->Void
    func adjacent(_ pos:Position,_ delta:Int)->Position? {
        if let layout=leaves[pos.chapter]?.layout,layout.ranges.indices.contains(pos.page+delta) {
            return Position(chapter:pos.chapter,page:pos.page+delta)
        }
        let other=pos.chapter+delta
        guard let leaf=leaves[other] else {return nil}
        let count=leaf.layout?.ranges.count ?? 1
        return Position(chapter:other,page:delta>0 ? 0:count-1)
    }
    private final class Leaf:UIHostingController<AnyView> {
        let position:Position
        init(_ pos:Position,_ content:AnyView) {
            position=pos
            super.init(rootView:content)
            if #available(iOS 16.4,*) {safeAreaRegions=[]}
            view.backgroundColor = .clear
        }
        @MainActor required dynamic init?(coder:NSCoder){fatalError("Unavailable")}
    }
    @MainActor final class Coordinator:NSObject,UIPageViewControllerDataSource,UIPageViewControllerDelegate,UIGestureRecognizerDelegate {
        var model:TurningPaper
        var animating=false
        var interactive=false
        var pending:TurningPaper?
        init(_ value:TurningPaper){model=value}
        func controller(_ pos:Position)->UIViewController? {
            guard let leaf=model.leaves[pos.chapter] else{return nil}
            if let image=leaf.image {
                return Leaf(pos,AnyView(Image(decorative:image,scale:1).resizable().scaledToFit()))
            }
            guard let layout=leaf.layout,layout.ranges.indices.contains(pos.page) else{return nil}
            return Leaf(pos,AnyView(PrintedPage(layout:layout,page:pos.page)))
        }
        func neighbor(_ vc:UIViewController,_ delta:Int)->UIViewController? {
            guard let p=(vc as? Leaf)?.position,let next=model.adjacent(p,delta) else{return nil}
            return controller(next)
        }
        func pageViewController(_ pageViewController:UIPageViewController,viewControllerBefore vc:UIViewController)->UIViewController? {neighbor(vc,-1)}
        func pageViewController(_ pageViewController:UIPageViewController,viewControllerAfter vc:UIViewController)->UIViewController? {neighbor(vc,1)}
        func pageViewController(_ vc:UIPageViewController,willTransitionTo pendingViewControllers:[UIViewController]) {
            interactive=true
        }
        func pageViewController(_ vc:UIPageViewController,didFinishAnimating finished:Bool,previousViewControllers:[UIViewController],transitionCompleted completed:Bool) {
            interactive=false
            if completed,let pos=(vc.viewControllers?.first as? Leaf)?.position {
                model.completed(pos)
            }
        }
        @objc func tapped(_ recognizer:UITapGestureRecognizer) {
            guard !interactive,!animating,let view=recognizer.view else{return}
            let p=recognizer.location(in:view)
            model.tap(CGPoint(x:p.x/max(1,view.bounds.width),y:p.y/max(1,view.bounds.height)))
        }
        @objc func down(_ pan:UIPanGestureRecognizer){
            let d=pan.translation(in:pan.view)
            if pan.state == .ended && d.y>=52 && d.y>abs(d.x)*1.65 {model.pull()}
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer)->Bool {
            guard let pan=gestureRecognizer as? UIPanGestureRecognizer else{return true}
            let v=pan.velocity(in:pan.view)
            return v.y>abs(v.x)*1.65
        }
        func show(_ item:TurningPaper,on vc:UIPageViewController) {
            if animating {pending=item;return}
            let old=(vc.viewControllers?.first as? Leaf)?.position
            let changed=model.leaves[item.position.chapter]?.layout?.engine !== item.leaves[item.position.chapter]?.layout?.engine
            model=item
            guard !interactive,old != item.position || changed,let target=controller(item.position) else{return}
            let forward=old.map{item.position.chapter != $0.chapter ? item.position.chapter>$0.chapter:item.position.page>$0.page} ?? true
            let animate=old.map{item.adjacent($0,forward ? 1:-1)==item.position} ?? false
            animating=animate
            vc.setViewControllers([target],direction:forward ? .forward:.reverse,animated:animate) { [weak self,weak vc] _ in
                guard let self,let vc else{return}
                self.animating=false
                if let next=self.pending {self.pending=nil;self.show(next,on:vc)}
            }
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeUIViewController(context:Context)->UIPageViewController {
        let vc=UIPageViewController(transitionStyle:.pageCurl,navigationOrientation:.horizontal)
        vc.view.backgroundColor = .clear
        vc.dataSource=context.coordinator;vc.delegate=context.coordinator
        for gesture in vc.gestureRecognizers where gesture is UITapGestureRecognizer {gesture.isEnabled=false}
        vc.view.addGestureRecognizer(UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tapped(_:))))
        let pull=UIPanGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.down(_:)))
        pull.delegate=context.coordinator
        for gesture in vc.gestureRecognizers where gesture is UIPanGestureRecognizer {gesture.require(toFail:pull)}
        vc.view.addGestureRecognizer(pull)
        vc.view.layer.speed=0.78
        context.coordinator.show(self,on:vc)
        return vc
    }
    func updateUIViewController(_ vc:UIPageViewController,context:Context){context.coordinator.show(self,on:vc)}
}
#endif


private struct PreparedLeaf {
    let layout:Typesetter?
    let image:CGImage?
}
#if os(iOS)
// Explicit jumps and volume keys are separate from native scroll notifications.
@MainActor private final class ScrollHandle {
    weak var view:ContinuousPaper.Surface?
}

private struct ContinuousPaper:UIViewRepresentable {
    let leaves:[Int:PreparedLeaf]
    let chapter:Int
    let anchor:Int
    let request:Int
    let handle:ScrollHandle
    let pull:()->Void
    let moved:(Int,Int,Int)->Void
    let retry:(Int)->Void
    let failed:Set<Int>
    let tapped:(CGPoint)->Void

    func makeUIView(context:Context)->Surface {
        let surface=Surface()
        surface.delegate=surface
        surface.showsVerticalScrollIndicator=false
        surface.contentInsetAdjustmentBehavior = .never
        surface.alwaysBounceVertical=true
        surface.addGestureRecognizer(UITapGestureRecognizer(target:surface,action:#selector(Surface.tap(_:))))
        handle.view=surface
        return surface
    }
    func updateUIView(_ view:Surface,context:Context){view.update(self)}

    final class Tile:UIView {
        var layout:Typesetter?
        var number=0
        override func draw(_ rect:CGRect) {
            guard let layout,let cg=UIGraphicsGetCurrentContext() else {return}
            layout.draw(number,in:cg,size:layout.rect.boundingBox.size)
        }
    }

    final class Surface:UIScrollView,UIScrollViewDelegate {
        struct Key:Hashable {let chapter:Int,number:Int}
        struct Row {
            var key:Key {Key(chapter:chapter,number:number)}
            let chapter:Int,number:Int,frame:CGRect
        }
        private var rows=[Row]()
        private var visible=[Key:UIView]()
        private var model:ContinuousPaper?
        private var builtSize=CGSize.zero
        private var changing=false
        private var lastRow = -1
        @objc func tap(_ gesture:UITapGestureRecognizer){
            let point=gesture.location(in:self)
            if let row=rows.first(where:{$0.frame.contains(point)}),model?.failed.contains(row.chapter)==true {
                model?.retry(row.chapter);return
            }
            model?.tapped(CGPoint(x:point.x/max(1,bounds.width),y:(point.y-contentOffset.y)/max(1,bounds.height)))
        }
        func inkHit(_ p:CGPoint)->(Int,Int,Int,CGFloat)? {
            let point=CGPoint(x:p.x,y:p.y+contentOffset.y)
            guard let row=rows.first(where:{$0.frame.contains(point)}),
                  let layout=model?.leaves[row.chapter]?.layout,
                  let offset=layout.character(row.number,point:CGPoint(x:p.x,y:point.y-row.frame.minY)) else{return nil}
            return (row.chapter,row.number,offset,row.frame.minY-contentOffset.y)
        }
        func advance(_ d:Int,animated:Bool) {
            let target=contentOffset.y+CGFloat(d)*max(1,bounds.height-45)
            setContentOffset(CGPoint(x:0,y:max(0,min(target,contentSize.height-bounds.height))),animated:animated)
        }
        override func layoutSubviews(){
            super.layoutSubviews()
            if builtSize != bounds.size,let model { update(model) }
            displayTiles()
        }
        func update(_ next:ContinuousPaper){
            guard !changing else {return}
            let prior=model
            model=next
            guard bounds.width>0,bounds.height>0 else {return}
            let oldRow=rows.first { $0.frame.maxY>max(0,contentOffset.y) }
            let rel=contentOffset.y-(oldRow?.frame.minY ?? 0)
            let jump=prior?.request != next.request || builtSize != bounds.size ||
                prior?.leaves[next.chapter]?.layout?.engine !== next.leaves[next.chapter]?.layout?.engine
            let keys=next.leaves.keys.sorted()
            if !jump,prior?.leaves.keys.sorted()==keys,prior?.failed==next.failed {return}
            changing=true
            defer {changing=false}
            if jump || prior?.failed != next.failed {
                visible.values.forEach{$0.removeFromSuperview()}
                visible.removeAll()
            }
            rows.removeAll(keepingCapacity:true)
            builtSize=bounds.size;lastRow = -1
            var y:CGFloat=0,target:CGFloat=0
            for k in Set(keys).union(next.failed).sorted() {
                let leaf=next.leaves[k]
                let layout=leaf?.layout
                let count=layout?.ranges.count ?? 1
                let targetPage=jump && k==next.chapter ? (layout?.page(for:next.anchor) ?? 0):-1
                for n in 0..<count {
                    let h:CGFloat
                    if let layout { h=layout.heights[n] }
                    else if let image=leaf?.image { h=ceil(bounds.width*CGFloat(image.height)/CGFloat(image.width))+6 }
                    else {h=86}
                    let box=CGRect(x:0,y:y,width:bounds.width,height:h)
                    rows.append(Row(chapter:k,number:n,frame:box))
                    if !jump,let oldRow,oldRow.chapter==k,oldRow.number==n {target=y+rel}
                    if n==targetPage {
                        target=y
                        if let layout,next.anchor>layout.ranges[n].location {
                            let frame=layout.frame(n)
                            let lines=CTFrameGetLines(frame) as! [CTLine]
                            if let line=lines.lastIndex(where:{ CTLineGetStringRange($0).location<=next.anchor }){
                                target+=top(frame,lines[line],line,layout)
                            }
                        }
                    }
                    y+=h
                }
            }
            // A short chapter must remain reachable at the top until its neighbor arrives.
            let tail=rows.last?.frame.minY ?? 0
            contentSize=CGSize(width:bounds.width,height:max(y,tail+bounds.height))
            let newY=max(0,min(target,contentSize.height-bounds.height))
            if jump || abs(newY-contentOffset.y)>0.5 {
                contentOffset=CGPoint(x:0,y:newY)
            }
            displayTiles()
        }
        private func top(_ frame:CTFrame,_ line:CTLine,_ i:Int,_ layout:Typesetter)->CGFloat {
            var p=CGPoint.zero,ascent:CGFloat=0
            CTFrameGetLineOrigins(frame,CFRange(location:i,length:1),&p)
            CTLineGetTypographicBounds(line,&ascent,nil,nil)
            return max(0,layout.rect.boundingBox.height-p.y-ascent)
        }
        private func displayTiles(){
            guard let model,!rows.isEmpty else{return}
            let window=bounds.insetBy(dx:0,dy:-bounds.height*0.65)
            var unused=Set(visible.keys)
            for row in rows {
                if row.frame.minY>window.maxY {break}
                guard row.frame.intersects(window) else {continue}
                let key=row.key
                unused.remove(key)
                if let tile=visible[key] {
                    if tile.frame != row.frame {tile.frame=row.frame}
                    continue
                }
                let v:UIView
                if let layout=model.leaves[row.chapter]?.layout {
                    let tile=Tile(frame:row.frame);tile.layout=layout;tile.number=row.number;tile.backgroundColor = .clear
                    tile.isOpaque=false;tile.isAccessibilityElement=true
                    let range=layout.ranges[row.number]
                    tile.accessibilityLabel=(layout.content.string as NSString).substring(with:NSRange(location:range.location,length:range.length))
                    v=tile
                }else if let img=model.leaves[row.chapter]?.image {
                    let image=UIImageView(image:UIImage(cgImage:img));image.contentMode = .scaleAspectFit
                    image.frame=row.frame;v=image
                }else{
                    let label=UILabel(frame:row.frame);label.textAlignment = .center;label.text="载入失败，轻点重试";v=label
                }
                addSubview(v);visible[key]=v
            }
            for key in unused {visible.removeValue(forKey:key)?.removeFromSuperview()}
        }
        func commit(_ precise:Bool=true){
            guard !changing,let model,
                  let i=rows.firstIndex(where:{$0.frame.maxY>max(0,contentOffset.y)}) else {return}
            let row=rows[i]
            guard model.leaves[row.chapter] != nil,precise || i != lastRow else{return}
            lastRow=i
            var offset=0
            if let layout=model.leaves[row.chapter]?.layout {
                offset=layout.ranges[row.number].location
                if precise && contentOffset.y-row.frame.minY>1 {
                    let frame=layout.frame(row.number)
                    let lines=CTFrameGetLines(frame) as! [CTLine]
                    let y=contentOffset.y-row.frame.minY
                    if let n=lines.indices.last(where:{top(frame,lines[$0],$0,layout)<=y+1}){
                        offset=CTLineGetStringRange(lines[n]).location
                    }
                }
            }
            model.moved(row.chapter,row.number,offset)
        }
        func scrollViewDidScroll(_ scrollView:UIScrollView){commit(false)}
        func scrollViewDidEndDecelerating(_ scrollView:UIScrollView){commit()}
        func scrollViewDidEndScrollingAnimation(_ scrollView:UIScrollView){commit()}
        func scrollViewDidEndDragging(_ scrollView:UIScrollView,willDecelerate decelerate:Bool){if contentOffset.y < -42 {model?.pull()};if !decelerate {commit()}}
    }
}
#endif

@MainActor private final class ChapterNarrator:NSObject,ObservableObject,AVSpeechSynthesizerDelegate {
    private let engine=AVSpeechSynthesizer()
    private var current:AVSpeechUtterance?
    @Published var active=false
    @Published var busy=false
    @Published var status="从本页开始 · 读至本章末尾"
    @Published var speed:Double=1
    @Published var voiceID=UserDefaults.standard.string(forKey:"reader.voiceID") ?? "" {
        didSet {UserDefaults.standard.set(voiceID,forKey:"reader.voiceID")}
    }
    @Published var minutes=0
    private var timer:Task<Void,Never>?
    func schedule(_ value:Int){
        timer?.cancel();minutes=value
        guard value>0 else{return}
        timer=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(value*60))} catch{return}
            self?.stop();self?.minutes=0;self?.status="定时已结束"
        }
    }
    override init(){super.init();engine.delegate=self}

    @Published var paused=false
    private var original=""
    private var origin=0
    private var spokenAt=0
    func togglePause(){
        guard busy else{return}
        if paused {
            if engine.continueSpeaking(){paused=false;status="正在朗读"}
        } else if engine.pauseSpeaking(at:.immediate){paused=true}
    }
    func cycleSpeed(){
        let options=[0.8,1.0,1.25,1.5]
        speed=options[((options.firstIndex(of:speed) ?? 1)+1)%options.count]
        if busy {skip(0)}
    }
    func skip(_ delta:Int){
        let text=original as NSString
        guard text.length>0 else{return}
        let at=min(spokenAt,text.length-1)
        var found=NSNotFound,prev=0
        text.enumerateSubstrings(in:NSRange(location:0,length:text.length),options:.bySentences){_,range,_,stop in
            if NSMaxRange(range)>at {
                found=delta<0 ? prev:(delta>0 ? NSMaxRange(range):range.location)
                stop.pointee=true
            }
            prev=range.location
        }
        if found==NSNotFound || found>=text.length{stop();return}
        start(original,from:found)
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,willSpeakRangeOfSpeechString range:NSRange,utterance:AVSpeechUtterance) {
        Task { @MainActor in if self.current===utterance {self.spokenAt=self.origin+range.location} }
    }
    func start(_ full:String,from offset:Int=0){
        original=full;origin=offset;spokenAt=offset
        let text=(full as NSString).substring(from:offset)
        let remaining=minutes
        stop()
        if remaining>0 {schedule(remaining)}
        guard !text.clean.isEmpty else{status="本页没有可朗读的文字";return}
        #if os(iOS)
        busy=true
        let audio=AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playback,mode:.spokenAudio)
            try audio.setActive(true)
            engine.usesApplicationAudioSession=true
        } catch {stop();status="音频启动失败，请稍后重试";return}
        #endif
        let speech=AVSpeechUtterance(string:text)
        let sample=text.prefix(300).unicodeScalars
        let language=sample.contains(where:{(0x3040...0x30FF).contains($0.value)}) ? "ja-JP":
            (sample.contains(where:{(0x3400...0x9FFF).contains($0.value)}) ? "zh-CN":"en-US")
        guard let voice=ReaderVoiceProvider.resolve(voiceID,language) else {
            stop();status="请在系统设置中下载对应语言的朗读声音";return
        }
        speech.voice=voice
        speech.volume=1
        speech.rate=AVSpeechUtteranceDefaultSpeechRate*Float(speed)
        current=speech;busy=true;status="正在准备声音…";engine.speak(speech)
        Task { [weak self] in
            try? await Task.sleep(for:.seconds(7))
            guard let self,self.current===speech,!self.active else{return}
            self.stop();self.status="语音未启动，请检查系统语音后重试"
        }
    }
    func stop(){
        schedule(0)
        guard busy || current != nil else{return}
        current=nil;active=false;paused=false;busy=false;status="从本页开始 · 读至本章末尾"
        engine.stopSpeaking(at:.immediate)
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        #endif
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didStart utterance:AVSpeechUtterance){
        Task { @MainActor in
            guard self.current===utterance else{return}
            self.active=true
            #if os(iOS)
            let audio=AVAudioSession.sharedInstance()
            self.status=audio.outputVolume==0 ? "媒体音量为零，请按音量加键":"正在朗读 · "+(audio.currentRoute.outputs.first?.portName ?? "本机")
            #else
            self.status="正在朗读"
            #endif
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didCancel utterance:AVSpeechUtterance){
        Task { @MainActor in if self.current===utterance {self.stop();self.status="朗读中断，请重试"} }
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance){
        Task { @MainActor in if self.current===utterance {self.stop();self.status="本章朗读完毕"} }
    }
}
private struct NarrationPanel:View {
    @ObservedObject var player:ChapterNarrator
    let title:String
    let start:()->Void
    var body:some View {
        VStack(spacing:18) {
            Image(systemName:player.active ? "waveform":"headphones").font(.system(size:32,weight:.light))
            VStack(spacing:6) {
                Text(title).font(.system(size:16,weight:.semibold)).lineLimit(1)
                Text(player.status).font(.footnote).foregroundStyle(.secondary)
            }
            Picker("定时停止",selection:Binding(get:{player.minutes},set:{player.schedule($0)})){
                ForEach([0,5,15,30,45,60],id:\.self){n in Text(n==0 ? "不定时":"\(n) 分钟后停止").tag(n)}
            }.pickerStyle(.menu)
            Picker("朗读音色",selection:$player.voiceID) {
                Text("自动选择系统音色").tag("")
                ForEach(ReaderVoiceProvider.voices(),id:\.identifier){v in Text(v.name+" · "+v.language).tag(v.identifier)}
            }.pickerStyle(.menu)
            HStack(spacing:8) {
                ForEach([0.8,1.0,1.25,1.5],id:\.self) { rate in
                    Button {player.speed=rate;if player.busy {player.skip(0)}} label:{
                        Text(rate.formatted()+"×").font(.subheadline.monospacedDigit())
                            .frame(maxWidth:.infinity,minHeight:40).background(.primary.opacity(player.speed==rate ? 0.12:0),in:Capsule())
                    }
                }
            }.crystal(Capsule())
            Button {if player.busy {player.stop()}else{start()}} label:{
                Label(player.busy ? "停止朗读":"开始朗读",systemImage:player.busy ? "stop.fill":"play.fill")
                    .frame(maxWidth:.infinity,minHeight:48).crystal(Capsule(),press:true)
            }
        }.padding(24).buttonStyle(.plain)
    }
}

// Local voice-provider extension point. No remote endpoint or embedded token.
@MainActor enum ReaderVoiceProvider {
    static var voices:()->[AVSpeechSynthesisVoice] = {AVSpeechSynthesisVoice.speechVoices()}
    static var resolve:(String,String)->AVSpeechSynthesisVoice? = { identifier,language in
        if !identifier.isEmpty,let voice=AVSpeechSynthesisVoice(identifier:identifier){return voice}
        return AVSpeechSynthesisVoice(language:language)
    }
}

struct InkBrowser:View {
    let books:[Book]
    var choose:(Book,ReadingInk)->Void
    var edit:((ReadingInk)->Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var scope:String?
    private var annotated:[Book] {books.filter{!$0.editionInk.isEmpty}}
    struct Entry:Identifiable {
        let book:Book
        let note:ReadingInk
        var id:UUID {note.id}
    }
    var results:[Entry] {
        books.filter{scope==nil || $0.id==scope}.flatMap{book in book.editionInk.compactMap{n in
            let haystack=[book.title,n.title,n.quote,n.memo].joined(separator:" ")
            return query.isEmpty || haystack.localizedCaseInsensitiveContains(query) ? Entry(book:book,note:n):nil
        }}
    }
    var body:some View {
        NavigationStack {
            VStack(spacing:0) {
                if edit==nil && !annotated.isEmpty {
                    ScrollView(.horizontal){
                        HStack(spacing:8) {
                            Button("全部"){scope=nil}.foregroundStyle(scope==nil ? Color.blue:Color.secondary).padding(.horizontal,10)
                            ForEach(annotated){b in
                                Button {scope=b.id} label:{
                                    Text(b.title+" · "+String(b.editionInk.count)).font(.subheadline).lineLimit(1).padding(.horizontal,14).frame(height:40)
                                        .background(scope==b.id ? Color.blue.opacity(0.11):Color.primary.opacity(0.04),in:Capsule())
                                        .foregroundStyle(scope==b.id ? Color.blue:Color.primary)
                                }
                            }
                        }.padding(.horizontal,14)
                    }.scrollIndicators(.hidden)
                }
                List(results) { e in
                VStack(alignment:.leading,spacing:9) {
                    HStack {
                        Text(e.book.title+" · "+e.note.title).lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        if let edit {Button("编辑"){edit(e.note)}.buttonStyle(.borderless)}
                    }.font(.caption)
                    Button { choose(e.book,e.note) } label:{
                        VStack(alignment:.leading,spacing:8) {
                            Text(e.note.quote).font(.system(.body,design:.serif)).padding(.leading,10)
                                .overlay(alignment:.leading){Rectangle().fill(e.note.tint).frame(width:3)}
                            if !e.note.memo.isEmpty {Text(e.note.memo).font(.subheadline)}
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(.vertical,8).listRowSeparator(.hidden)
                }.listStyle(.plain)
            }
            .overlay{if results.isEmpty {Text(query.isEmpty ? "长按正文并拖动选字，松手写批注":"没有匹配的批注").foregroundStyle(.secondary)}}
            .searchable(text:$query,prompt:"书名、章节、原文或想法")
            .navigationTitle(edit == nil ? "全部批注":"本书批注")
            .toolbar { Button("完成"){dismiss()} }
        }
    }
}
private struct InkEditor:View {
    @State var note:ReadingInk
    let existing:Bool
    let anchor:CGRect?
    let save:(ReadingInk,Bool)->Void
    let cancel:()->Void
    @State private var writing=false
    @FocusState private var focused:Bool
    @State private var confirming=false
    private let symbols=["highlighter","bold","textformat","scribble","line.vertical","underline"]
    private func position(_ g:GeometryProxy,_ w:CGFloat,_ h:CGFloat)->CGPoint {
        let box=g.frame(in:.global)
        guard let a=anchor else { return CGPoint(x:g.size.width/2,y:g.size.height/2) }
        let above=a.minY-box.minY-h/2-12, below=a.maxY-box.minY+h/2+12
        let lo=h/2+6,hi=max(lo,g.size.height-lo)
        let y=above>=lo ? above:(below<=hi ? below:(a.midY>box.midY ? lo:hi))
        return CGPoint(x:min(g.size.width-w/2-9,max(w/2+9,a.midX-box.minX)),y:min(hi,max(lo,y)))
    }
    @ViewBuilder private func symbol(_ i:Int)->some View {
        switch i {
        case 2:
            VStack(spacing:0){Text("A").font(.system(size:16,weight:.medium));Circle().frame(width:3,height:3)}
        case 3:
            Canvas {ctx,_ in
                var path=Path()
                for x in 0...22 {
                    let p=CGPoint(x:CGFloat(x),y:10+sin(CGFloat(x)*0.66)*2.5)
                    if x==0 {path.move(to:p)}else{path.addLine(to:p)}
                }
                ctx.stroke(path,with:.foreground,style:StrokeStyle(lineWidth:1.8,lineCap:.round))
            }.frame(width:22,height:20)
        case 4:
            HStack(spacing:3) {
                Capsule().frame(width:2,height:17)
                Image(systemName:"text.alignleft").font(.system(size:12))
            }
        default: Image(systemName:symbols[i])
        }
    }
    private var tools:some View {
        VStack(spacing:0){
            HStack(spacing:0){
                ForEach(0..<6,id:\.self){i in
                    Button { note.kind=i } label:{
                        symbol(i).frame(width:36,height:36)
                            .foregroundStyle(note.kind==i ? note.tint:Color.primary)
                            .background(note.kind==i ? note.tint.opacity(0.12):Color.clear,in:RoundedRectangle(cornerRadius:12))
                            .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel(ReadingInk.labels[i]).accessibilityAddTraits(i==note.kind ? .isSelected:[])
                }
                Button { writing.toggle();focused=writing } label:{
                    Image(systemName:"square.and.pencil").frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                }.accessibilityLabel("写想法")
            }
            HStack(spacing:0){
                ForEach(0..<5,id:\.self){i in
                    Button {note.color=i} label:{
                        Circle().fill(Color(hex:ReadingInk.palette[i])).frame(width:22,height:22)
                            .overlay{if i==note.color{Image(systemName:"checkmark").font(.system(size:11,weight:.bold)).foregroundStyle(.white)}}
                            .frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())
                    }.accessibilityLabel(["琥珀","松绿","蓝","玫瑰","紫"][i]).accessibilityAddTraits(i==note.color ? .isSelected:[])
                }
                if existing {
                    Button {confirming=true} label:{Image(systemName:"trash").font(.system(size:16)).foregroundStyle(.red).frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())}
                        .accessibilityLabel("移除批注")
                        .confirmationDialog("移除这条批注？",isPresented:$confirming,titleVisibility:.visible){
                            Button("移除",role:.destructive){save(note,true)}
                        }
                }
                Button {save(note,false)} label:{Image(systemName:"checkmark").font(.system(size:17,weight:.semibold)).foregroundStyle(.blue).frame(maxWidth:.infinity,minHeight:44).contentShape(Rectangle())}
                    .accessibilityLabel("保存标注")
            }
            if writing {
                TextField("写下想法…",text:$note.memo,axis:.vertical).lineLimit(2,reservesSpace:true).focused($focused)
                    .font(.system(size:16)).padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:14)).padding(.horizontal,4).padding(.bottom,4)
            }
        }.font(.system(size:18)).buttonStyle(.plain).foregroundStyle(.primary).padding(.horizontal,6).padding(.vertical,4)
    }
    var body:some View {
        GeometryReader { g in
            let width=min(326,max(0,g.size.width-18)),height:CGFloat=writing ? 168:96
            Color.clear.contentShape(Rectangle()).onTapGesture{cancel()}
            tools.frame(width:width).crystal(RoundedRectangle(cornerRadius:25,style:.continuous))
                .position(position(g,width,height))
                .animation(.easeInOut(duration:0.17),value:writing)
                .accessibilityAction(.escape){cancel()}
        }.onAppear{writing = !note.memo.isEmpty}
    }
}
