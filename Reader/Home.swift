import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import PhotosUI

enum SectionTab:Int,CaseIterable {
    case shelf,stats,awards
    var title:String { ["书架","统计","奖项"][rawValue] }
    var symbol:String { ["books.vertical","chart.bar","trophy"][rawValue] }
}
extension View {
    @ViewBuilder func crystal<S:Shape>(_ shape:S, press:Bool = false) -> some View {
        if #available(iOS 26, macOS 26, *) {
            self.glassEffect(.regular.interactive(press),in:shape)
                .background(.background.opacity(0.34),in:shape)

        } else {
            self.background(.ultraThinMaterial,in:shape)

                .shadow(color:.black.opacity(0.09),radius:9,y:4)
        }
    }
    @ViewBuilder func glassGroup(distance:CGFloat = 8) -> some View {
        if #available(iOS 26, macOS 26, *) {
            GlassEffectContainer(spacing:distance) { self }
        } else { self }
    }
    @ViewBuilder func lens(_ id:String,in space:Namespace.ID)->some View {
        if #available(iOS 26,macOS 26,*) { self.glassEffectID(id,in:space) }
        else { self }
    }
}

struct FloatingDock:View {
    @Binding var tab:SectionTab
    @Namespace private var lens
    @GestureState private var slide:CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        HStack(spacing:0) {
            ForEach(SectionTab.allCases,id:\.self) { item in
                Button {
                    withAnimation(reduce ? nil:.easeInOut(duration:0.32)) { tab=item }
                } label:{
                    HStack(spacing:7) {
                        Image(systemName:item.symbol).symbolVariant(tab==item ? .fill:.none)
                            .font(.system(size:20,weight:.regular)).frame(height:23)
                        Text(item.title).font(.system(size:14,weight:.semibold))
                    }
                    .foregroundStyle(tab==item ? Color.blue:Color.primary.opacity(0.78))
                    .frame(maxWidth:.infinity).frame(height:48).contentShape(Capsule())
                    .background {
                        if tab==item {
                            Capsule().fill(Color.blue.opacity(slide==0 ? 0.1:0.18))
                                .matchedGeometryEffect(id:"selection",in:lens)
                                .offset(x:slide)
                        }
                    }
                }.buttonStyle(.plain).accessibilityAddTraits(tab==item ? .isSelected:[])
            }
        }
        .padding(5).frame(maxWidth:312).crystal(Capsule(),press:true)
        .selectionFeedback(tab)
        .simultaneousGesture(DragGesture(minimumDistance:8)
            .updating($slide){ v,state,_ in state = min(88,max(-88,v.translation.width*0.78)) }
            .onEnded { v in
                let delta = v.predictedEndTranslation.width
                if abs(delta)>30,let next = SectionTab(rawValue:tab.rawValue+(delta>0 ? 1:-1)) {
                    withAnimation(reduce ? nil:.easeInOut) { tab=next }
                }
            })
        .padding(.horizontal,22).padding(.bottom,8)
    }
}
struct Home:View {
    @EnvironmentObject var library:Library
    private enum Destination:Hashable { case find }
    @State private var path:[Destination]=[]
    @State private var tab = SectionTab.shelf
    @AppStorage("app.appearance") private var mode=AppAppearance.system
    @Environment(\.colorScheme) private var scheme
    @State private var pendingRead:Book?
    @State private var folderPick=false
    @State private var picking = false
    var body:some View {
        NavigationStack(path:$path) {
            ZStack(alignment:.bottom) {
                Group {
                    switch tab {
                    case .shelf:
                        Shelf(find:{path.append(.find)},add:{picking=true},folder:{folderPick=true})
                    case .stats: ReadingStats()
                    case .awards: Awards()
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).transition(.opacity)
                FloatingDock(tab:$tab)
            }
            #if os(iOS)
            .toolbar(.hidden,for:.navigationBar)
            #endif
            .navigationDestination(for:Destination.self) { destination in
                LocalSearch().navigationTitle("搜索书架")
                #if os(iOS)
                .toolbar(.visible,for:.navigationBar)
                .navigationBarTitleDisplayMode(.inline)
                #endif
            }
        }
        .tint(.accentInk)
        .overlay { if library.busy { ImportStatus(message:library.importStatus) } }
        .fileImporter(isPresented:$folderPick,allowedContentTypes:[.folder]) { result in
            do {let url=try result.get();Task {await library.importFolder(url)}}
            catch {library.message=error.localizedDescription}
        }
        .preferredColorScheme(mode.scheme)
        .sheet(item:$library.details,onDismiss:{
            if let pendingRead { library.open(pendingRead);self.pendingRead=nil }
        }) { book in BookDetails(original:book,onRead:{pendingRead=$0}) }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.item]) { result in
            do {
                let url = try result.get()
                Task { await library.importBook(url) }
            } catch { library.message = error.localizedDescription }
        }
        .alert("见山",isPresented:Binding(get:{ library.message != nil },set:{if !$0 { library.message=nil }})) {
            Button("好") { library.message = nil }
        } message:{ Text(library.message ?? "") }
        #if os(iOS)
        .fullScreenCover(item:$library.current) { book in ReadingSession(initial:book,night:(mode.scheme ?? scheme) == .dark) }
        #else
        .sheet(item:$library.current) { book in ReadingSession(initial:book,night:(mode.scheme ?? scheme) == .dark).frame(width:393,height:760) }
        #endif
    }
}
private struct LocalSearch:View {
    @EnvironmentObject var library:Library
    @State private var directory=""
    @State private var query=""
    var body:some View {
        let matches=library.state.books.filter { $0.archived != true && (directory.isEmpty || ($0.sourceFolder ?? "未分类")==directory) && (query.clean.isEmpty || ($0.title+" "+$0.author).localizedCaseInsensitiveContains(query.clean)) }
        List {
            Picker("所在目录",selection:$directory) {
                Text("所有目录").tag("")
                ForEach(Set(library.state.books.map{$0.sourceFolder ?? "未分类"}).sorted(),id:\.self) { Text($0).tag($0) }
            }
            if matches.isEmpty { Label("未找到本地书籍",systemImage:"books.vertical").foregroundStyle(.secondary) }
            ForEach(matches) { book in
            Button { library.open(book) } label:{
                HStack(spacing:16) {
                    Cover(book:book).frame(width:52)
                    VStack(alignment:.leading,spacing:5) {
                        Text(book.title).font(.headline)
                        Text(book.author).foregroundStyle(.secondary).font(.subheadline)
                    }
                }
            }.buttonStyle(.plain)
            }
        }.searchable(text:$query,prompt:"书名或作者").onDisappear {query=""}
    }
}

private struct BookPage<Art:View,Content:View,Actions:View>:View {
    let title:String
    let author:String
    var busy=false
    @ViewBuilder let art:(CGFloat)->Art
    @ViewBuilder let content:()->Content
    @ViewBuilder let actions:()->Actions
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var night:Bool { scheme == .dark }
    private var base:Color { night ? Color(hex:0x121214):.white }
    var body:some View {
        GeometryReader { g in
            let width=min(184,max(120,min(g.size.width*0.415,g.size.height*0.218)))
            ZStack(alignment:.topTrailing) {
                base.ignoresSafeArea()
                VStack(spacing:0) {
                    ScrollView {
                        VStack(spacing:0) {
                            art(width)
                                .shadow(color:.black.opacity(night ? 0.46:0.23),radius:15,x:0,y:12)
                                .padding(.top,52).padding(.bottom,27)
                                .frame(maxWidth:.infinity)
                            Text(title).font(.system(size:27,design:.serif))
                                .fontWeight(.semibold).multilineTextAlignment(.center).padding(.horizontal,24)
                                .accessibilityAddTraits(.isHeader)
                            if !author.isEmpty {
                                Text(author).font(.system(size:15)).tracking(1.2).foregroundStyle(Color(hex:night ? 0xC0C0C3:0x606063))
                                    .multilineTextAlignment(.center).padding(.horizontal,22).padding(.top,7)
                            }
                            VStack(alignment:.leading,spacing:17) { content() }
                                .frame(maxWidth:590,alignment:.leading).padding(.horizontal,25).padding(.vertical,26)
                        }.frame(maxWidth:.infinity)
                    }.scrollIndicators(.hidden)
                    HStack(spacing:13) { actions() }.glassGroup()
                        .padding(.horizontal,22).padding(.vertical,13)
                        .background(LinearGradient(colors:[base.opacity(0),base.opacity(0.96),base],startPoint:.top,endPoint:.bottom)
                            .padding(.top,-24).ignoresSafeArea(edges:.bottom).allowsHitTesting(false))
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                Button { dismiss() } label:{
                    Image(systemName:"xmark").font(.system(size:16,weight:.medium))
                        .frame(width:44,height:44).contentShape(Circle())
                }.buttonStyle(.plain)
                    .crystal(Circle(),press:true)
                    .padding(.top,12).padding(.trailing,17)
                    .accessibilityLabel("关闭详情").disabled(busy)
            }
        }.foregroundStyle(Color.primary)
        .tint(Color.primary)
        #if os(macOS)
        .frame(width:393,height:760)
        #endif
    }
}

private struct BookAction:View {
    let title:String
    let icon:String
    var primary=false
    let action:()->Void
    private var label:some View {
        Label(title,systemImage:icon).font(.system(size:16,weight:.semibold))
            .frame(maxWidth:.infinity,minHeight:52).contentShape(Capsule())
    }
    var body:some View {
        Button(action:action) {
            label.foregroundStyle(Color.primary.opacity(primary ? 1:0.75))
                .modifier(OptionGlass(selected:primary))
        }.buttonStyle(.plain)
    }
}

struct ReadingStats:View {
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var library:Library
    @State private var week = 0
    @State private var selected:Date?
    @State private var all = false
    private var calendar:Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2
        return cal
    }
    private var days:[Date] {
        let start = calendar.dateInterval(of:.weekOfYear,for:Date())!.start
        return (0..<7).map { calendar.date(byAdding:.day,value:week*7+$0,to:start)! }
    }
    private var rows:[ReadingDay] { library.history.days }
    private func seconds(_ records:[ReadingDay])->Double { records.reduce(0){$0+$1.seconds} }
    private func duration(_ value:Double)->String {
        let n = Int(value)
        if n<60 { return "\(n)秒" }
        if n<3600 { return "\(n/60)分钟" }
        return "\(n/3600)小时\(n%3600/60)分"
    }
    private func dateText(_ date:Date)->String {
        "\(calendar.component(.month,from:date))/\(calendar.component(.day,from:date))"
    }
    private func shift(_ amount:Int) {
        withAnimation(.easeInOut) { week=min(0,week+amount); selected=nil; all=false }
    }
    var body:some View {
        let visibleDays=Set(days)
        let weekRows = rows.filter { visibleDays.contains(calendar.startOfDay(for:$0.day)) }
        let scope = all ? rows : weekRows.filter { selected==nil || calendar.startOfDay(for:$0.day) == selected }
        let grouped = Dictionary(grouping:scope,by:\.bookID).values.sorted { seconds($0)>seconds($1) }
        ScrollView {
            VStack(alignment:.leading,spacing:22) {
                Text("阅读统计").font(.system(size:30,weight:.bold))
                VStack(alignment:.leading,spacing:9) {
                    Text("今天已读").font(.subheadline).foregroundStyle(.secondary)
                    Text(duration(seconds(rows.filter { calendar.isDateInToday($0.day) })))
                        .font(.system(size:38,weight:.semibold,design:.rounded)).minimumScaleFactor(0.7).lineLimit(1)
                    HStack {
                        metric("累计时长",duration(seconds(rows)))
                        metric("阅读天数","\(Set(rows.map(\.day)).count) 天")
                        metric("读过的书","\(Set(rows.map(\.bookID)).count) 本")
                    }.padding(.top,10)
                }
                PaperStack(books:library.state.books,rows:rows) { book,note in
                    Task { @MainActor in
                        try? await Task.sleep(for:.milliseconds(350))
                        library.record(book,chapter:note.chapter,offset:note.start,progress:book.progress ?? 0)
                        library.open(book)
                    }
                }.task {await library.restorePaperSizes()}
                VStack(spacing:14) {
                    HStack {
                        Button { shift(-1) } label: { Image(systemName:"chevron.left").frame(width:32,height:38) }.accessibilityLabel("上一周")
                        Spacer()
                        Button { shift(-week) } label:{
                            Text("\(dateText(days[0])) – \(dateText(days[6]))   ·   \(duration(seconds(weekRows)))").font(.subheadline.weight(.medium))
                        }
                        Spacer()
                        Button { shift(1) } label: { Image(systemName:"chevron.right").frame(width:32,height:38) }.disabled(week==0).accessibilityLabel("下一周")
                    }
                    bars
                }.buttonStyle(.plain).padding(16).crystal(RoundedRectangle(cornerRadius:26))
                    .simultaneousGesture(DragGesture(minimumDistance:25).onEnded { g in
                        if abs(g.translation.width)>abs(g.translation.height) { shift(g.translation.width<0 ? 1:-1) }
                    })
                ReadingHeatmap(rows:rows,selected:selected) { day in
                    let start=calendar.dateInterval(of:.weekOfYear,for:Date())!.start
                    let monday=calendar.dateInterval(of:.weekOfYear,for:day)!.start
                    week=(calendar.dateComponents([.day],from:start,to:monday).day ?? 0)/7
                    all=false;selected=selected==day ? nil:day
                }
                HStack {
                    Text(all ? "全部阅读" : selected.map { dateText($0)+" 阅读" } ?? (week==0 ? "本周阅读":"当周阅读")).font(.title3.bold())
                    Spacer()
                    Button(all ? "按周查看":"查看全部") { all.toggle();selected=nil }.buttonStyle(.plain).foregroundStyle(Color.primary)
                }
                if grouped.isEmpty {
                    Text(rows.isEmpty ? "打开一本书，阅读时长会自动记录在这里。":"这段时间没有阅读记录。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(grouped,id:\.first?.id) { group in
                    if let item = group.first {
                        Button {
                            if let book = library.state.books.first(where:{$0.id==item.bookID}) { library.open(book) }
                        } label:{
                            HStack(spacing:14) {
                                Cover(book:Book(title:item.title,author:item.author,art:item.art)).frame(width:46)
                                VStack(alignment:.leading,spacing:6) {
                                    Text(item.title).font(.headline).lineLimit(1)
                                    Text("阅读 \(group.count) 天").foregroundStyle(.secondary).font(.caption)
                                }
                                Spacer()
                                Text(duration(seconds(group))).font(.subheadline.monospacedDigit())
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Text("仅统计前台正文阅读。打开菜单或离开应用时暂停，3 分钟无操作后暂停，翻页继续计时。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(22).padding(.bottom,100)
        }.background((scheme == .dark ? Color(hex:0x121214):Color.white).ignoresSafeArea())
    }
    func metric(_ label:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:7) {
            Text(value).font(.system(size:17,weight:.semibold)).minimumScaleFactor(0.65).lineLimit(1)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var bars:some View {
        let values = days.map { date in seconds(rows.filter { calendar.isDate($0.day,inSameDayAs:date) }) }
        let peak = max(1,values.max() ?? 0)
        return HStack(alignment:.bottom,spacing:5) {
            ForEach(0..<7,id:\.self) { n in
                let date = days[n]
                let active = selected == date
                Button { selected = active ? nil:date; all=false } label:{
                    VStack(spacing:8) {
                        Text(values[n]>0 ? duration(values[n]):" ").font(.system(size:10)).lineLimit(1).minimumScaleFactor(0.65)
                        Capsule().fill(values[n]>0 ? Color.primary.opacity(selected == nil || active ? 0.87:0.32):Color.secondary.opacity(0.16))
                            .frame(width:16,height:max(4,88*values[n]/peak))
                        Text(["一","二","三","四","五","六","日"][n]).font(.caption).foregroundStyle(active || calendar.isDateInToday(date) ? Color.primary:.secondary)
                    }.frame(maxWidth:.infinity).contentShape(Rectangle())
                }.accessibilityLabel("\(dateText(date))，阅读\(duration(values[n]))")
            }
        }.frame(height:138,alignment:.bottom)
    }
}

struct BookDetails:View {
    @EnvironmentObject private var library:Library
    @Environment(\.dismiss) private var dismiss
    let original:Book
    @State private var picking = false
    @State private var notice = ""
    @State private var working = false
    var saved:Book? { library.state.books.first(where:{$0.id==original.id}) }
    var book:Book { saved ?? (library.current?.id==original.id ? library.current : nil) ?? original }
    var onRead:((Book)->Void)? = nil
    @State private var coverOptions=false
    @State private var showPhotos=false
    @State private var photo:PhotosPickerItem?
    var body:some View {
        BookPage(title:book.title,author:book.author,busy:working) { width in
            Cover(book:book).frame(width:width)
        } content:{
            if saved != nil {
                HStack {
                    Label(book.progress.map { "已读 \(Int($0*100))%" } ?? "未读",systemImage:"book")
                    Spacer()
                    Label("\(book.marks?.count ?? 0) 个书签",systemImage:"bookmark")
                }.font(.subheadline).foregroundStyle(.secondary)
                HonorDetails(awards:BookHonor.list(book,in:library.state.awards))
            }
            if !notice.isEmpty { Text(notice).foregroundStyle(.secondary).font(.subheadline) }
        } actions:{
                BookAction(title:book.coverFile == nil ? "添加封面":"更换封面",icon:"photo") { coverOptions=true }.disabled(working)
            BookAction(title:library.current == nil ? (book.progress == nil ? "开始阅读":"继续阅读"):"返回阅读",icon:"book",primary:true) {
                if library.current==nil { onRead?(book) }
                dismiss()
            }.disabled(working)
        }
        .confirmationDialog("更换封面",isPresented:$coverOptions,titleVisibility:.visible) {
            Button("从相册选取") { showPhotos=true }
            Button("从文件中选取") { picking=true }
            if book.coverFile != book.originalCover { Button("恢复原封面") { updateCover(book.originalCover) } }
        }
        .interactiveDismissDisabled(working)
        .photosPicker(isPresented:$showPhotos,selection:$photo,matching:.images)
        .readerChange(of:photo) { _,item in
            guard let item,!working else { return }
            working=true
            Task {
                defer { working=false;photo=nil }
                do {
                    guard let data=try await item.loadTransferable(type:Data.self) else { throw Issue("未能读取照片") }
                    updateCover(try Disk.saveCover(await Disk.coverJPEG(data)));notice="封面已更新"
                } catch { notice=error.localizedDescription }
            }
        }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.image]) { result in
            do { setCover(try result.get()) } catch { notice=error.localizedDescription }
        }
    }
    func updateCover(_ file:String?) {
        guard let i = library.state.books.firstIndex(where:{$0.id==original.id}) else { return }
        library.state.books[i].coverFile = file
        if library.current?.id==original.id { library.current?.coverFile=file }
    }
    func setCover(_ url:URL) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do { updateCover(try await Disk.cover(url));notice="封面已更新" }
            catch { notice=error.localizedDescription }
        }
    }
}

private struct ReadingHeatmap:View {
    let rows:[ReadingDay]
    let selected:Date?
    let select:(Date)->Void
    @Environment(\.colorScheme) var scheme
    private let cal=Calendar.current
    private func shade(_ seconds:Double)->Color {
        let i=seconds<=0 ? 0:seconds<600 ? 1:seconds<1800 ? 2:seconds<3600 ? 3:4
        let levels=scheme == .dark ? [0x31343A,0x304866,0x436FA5,0x6399D9,0xA2C9FF]:[0xEDEFF3,0xCDDEF6,0x91B8ED,0x508BD8,0x215FAB]
        return Color(hex:levels[i])
    }
    private func date(_ offset:Int)->Date {
        cal.date(byAdding:.day,value:offset,to:cal.startOfDay(for:Date()))!
    }
    private func label(_ day:Date,_ seconds:Double)->String {
        let m=cal.component(.month,from:day),d=cal.component(.day,from:day)
        let value=seconds>0 && seconds<60 ? "不足 1 分钟":"\(Int(seconds/60)) 分钟"
        return "\(m)月\(d)日 · "+value
    }
    var body:some View {
        let today=date(0),start=date(-364)
        let offset=(cal.component(.weekday,from:today)+5)%7
        let totals=rows.reduce(into:[Date:Double]()) { $0[cal.startOfDay(for:$1.day),default:0]+=$1.seconds }
        let count=totals.filter { $0.key>=start && $0.key<=today && $0.value>0 }.count
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("阅读热力图").font(.headline)
                Spacer()
                Text("近一年 · \(count) 天").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment:.bottom,spacing:7) {
                VStack(spacing:0) {
                    ForEach(0..<7,id:\.self) { n in
                        Text(n.isMultiple(of:2) ? ["一","","三","","五","","日"][n]:"").frame(height:18)
                    }
                }.font(.caption2).foregroundStyle(.secondary)
                ScrollView(.horizontal,showsIndicators:false) {
                    LazyHStack(alignment:.bottom,spacing:0) {
                        ForEach(0...52,id:\.self) { w in
                            let monday=(w-52)*7-offset
                            let first=date(monday)
                            VStack(spacing:0) {
                                Text(cal.component(.day,from:first)<=7 ? "\(cal.component(.month,from:first))月":"")
                                    .font(.system(size:10)).foregroundStyle(.secondary)
                                    .fixedSize().frame(width:18,height:22)
                                ForEach(0..<7,id:\.self) { n in
                                    let day=date(monday+n)
                                    let value=totals[day] ?? 0
                                    if day<start || day>today { Color.clear.frame(width:18,height:18) }
                                    else {
                                        Button { select(day) } label:{
                                            RoundedRectangle(cornerRadius:3).fill(shade(value)).frame(width:14,height:14)
                                                .overlay { if day==selected { RoundedRectangle(cornerRadius:3).stroke(Color.primary,lineWidth:1.5) } }
                                                .frame(width:18,height:18).contentShape(Rectangle())
                                        }.accessibilityLabel(label(day,value))
                                    }
                                }
                            }
                        }
                    }
                }.frame(height:148).latestAtEnd()
            }
            HStack(spacing:4) {
                if let selected { Text(label(selected,totals[selected] ?? 0)).lineLimit(1).minimumScaleFactor(0.75) }
                else { Text("左右滑动查看").foregroundStyle(.secondary) }
                Spacer()
                Text("少")
                ForEach([0,1,600,1800,3600],id:\.self) { value in
                    RoundedRectangle(cornerRadius:2).fill(shade(Double(value))).frame(width:11,height:11)
                }
                Text("多")
            }.font(.caption2)
        }.buttonStyle(.plain).padding(16).crystal(RoundedRectangle(cornerRadius:24))
    }
}

extension View {
    @ViewBuilder func selectionFeedback<T:Equatable>(_ value:T)->some View {
        if #available(iOS 17,macOS 14,*) { self.sensoryFeedback(.selection,trigger:value) }
        else { self }
    }
    @ViewBuilder func readerChange<T:Equatable>(of value:T,initial:Bool=false,_ change:@escaping (T,T)->Void)->some View {
        if #available(iOS 17,macOS 14,*) { self.onChange(of:value,initial:initial,change) }
        else { self.onAppear {if initial {change(value,value)}}.onChange(of:value) { [value] next in change(value,next) } }
    }
}
private extension View {
    @ViewBuilder func latestAtEnd()->some View {
        if #available(iOS 17,macOS 14,*) {self.defaultScrollAnchor(.trailing)}
        else {self}
    }
}

private struct PaperStack:View {
    let books:[Book]
    let rows:[ReadingDay]
    var jump:(Book,ReadingInk)->Void
    @State private var expanded=false
    @State private var notebook=false
    var body:some View {
        let times=Dictionary(grouping:rows,by:\.bookID).mapValues{$0.reduce(0.0){$0+$1.seconds}}
        let used=books.filter{$0.readMM>0}.sorted{$0.readMM>$1.readMM}
        let mm=used.reduce(0.0){$0+$1.readMM}
        VStack(alignment:.leading,spacing:14) {
            Button { withAnimation(.easeInOut(duration:0.22)){expanded.toggle()} } label:{
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Label("累计阅读高度",systemImage:expanded ? "chevron.up":"chevron.down").font(.caption).foregroundStyle(.secondary)
                        Text(mm>0 && mm<0.1 ? "＜0.1 mm":mm<10 ? String(format:"%.1f mm",mm):String(format:"%.1f cm",mm/10)).font(.system(size:30,weight:.semibold,design:.rounded)).monospacedDigit()
                        Text("约 \(Int((mm*20).rounded())) 页 · \(used.count) 本").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(spacing:1) {
                        ForEach(used.prefix(10).reversed()) { b in
                            RoundedRectangle(cornerRadius:3).fill(Color(hex:[0x385b68,0xae7953,0x898676,0x303f59,0x849a96][abs(b.art%5)]).gradient)
                                .overlay(alignment:.leading){Rectangle().fill(.white.opacity(0.55)).frame(width:1).padding(.leading,11)}
                                .frame(width:90+CGFloat(b.title.count%5)*5,height:min(14,4+log1p(b.readMM)*2)).offset(x:b.title.count.isMultiple(of:2) ? 4:-3)
                        }
                        Divider().frame(width:120)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                Text("按最远进度估算，每面约 600 字，每张双面纸厚 0.1 毫米。分段书按字节估算，固定版面按页数计。跳章会影响结果，可读取本地目录的旧书自动补算。")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(used){b in
                    HStack{
                        VStack(alignment:.leading,spacing:4){
                            Text(b.title).lineLimit(1)
                            let secs=Int(times[b.id] ?? 0)
                            Text((secs>=60 ? String(secs/60)+" 分钟":String(secs)+" 秒")+" · "+String(b.editionInk.count)+" 条批注").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format:"%.1f / %.1f mm",b.readMM,Double(b.paperPages ?? 0)*0.05)).monospacedDigit()
                    }
                        .font(.footnote)
                }
            }
            Button {notebook=true} label:{
                HStack{Label("全部批注 · "+String(books.reduce(0){$0+$1.editionInk.count}),systemImage:"highlighter");Spacer();Image(systemName:"chevron.right")}.font(.subheadline)
            }.buttonStyle(.plain)
        }.padding(20).crystal(RoundedRectangle(cornerRadius:26))
        .sheet(isPresented:$notebook) {
            InkBrowser(books:books,choose:{b,n in notebook=false;jump(b,n)},edit:nil)
        }
    }
}
