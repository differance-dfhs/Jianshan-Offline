import SwiftUI
import ImageIO

struct PageMark: Codable, Identifiable, Equatable {
    var id = UUID()
    let chapter:Int
    let title:String
    let offset:Int
    let page:Int
    let quote:String
    let edition:String
    func position(in chapters:[Chapter],book:Book)->Int? {
        if chapters.indices.contains(chapter) && (edition==book.dataID || chapters[chapter].title.clean==title.clean) { return chapter }
        return chapters.firstIndex{$0.title.clean==title.clean}
    }
}

struct Book: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String
    var author: String
    var art: Int
    var edition:String?
    var dataID:String { edition ?? id }
    var annotations:[ReadingInk]?
    var peakRead:Double?
    var paperPages:Int?
    var marks:[PageMark]?
    var sourceFolder:String?
    var fileHash:String?
    var coverFile:String?
    var originalCover:String?
    var fixed:Bool?
    var chapter = 0
    var archived:Bool?
    var offset = 0
    var progress: Double?
    var lastOpened = Date.distantPast
}
enum Resources {
    static func url(_ name:String,_ ext:String) -> URL? {
        #if os(macOS)
        if let path = ProcessInfo.processInfo.environment["FOLIO_RESOURCES"] {
            let dir = ext == "png" ? "Art/" : (ext == "js" ? "../Android/assets/" : "")
            let url = URL(fileURLWithPath:path).appendingPathComponent(dir+name+"."+ext)
            return FileManager.default.fileExists(atPath:url.path) ? url : nil
        }
        #endif
        return Bundle.main.url(forResource:name,withExtension:ext)
    }
}
// Retain only the last decoded directory, keyed by the actual file revision.
private actor RecentDirectory {
    static let shared=RecentDirectory()
    private var entry:(URL,Date,Int,[Chapter])?
    func read(_ url:URL)throws->[Chapter] {
        let stamp=try url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
        if let (path,date,size,chapters)=entry,path==url,date==stamp.contentModificationDate,size==stamp.fileSize {return chapters}
        let chapters=try Disk.read([Chapter].self,url)
        entry=nil
        if let date=stamp.contentModificationDate,let size=stamp.fileSize,size<=8_000_000 {
            entry=(url,date,size,chapters)
        }
        return chapters
    }
}
enum Disk {
    static let folder:URL = {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["FOLIO_RESOURCES"] != nil {
            return URL.temporaryDirectory.appendingPathComponent("FolioCheck-"+UUID().uuidString)
        }
        #endif
        return URL.applicationSupportDirectory.appendingPathComponent("JianshanOpenLibrary")
    }()
    static func read<T:Decodable>(_ type:T.Type,_ url:URL) throws -> T {
        try JSONDecoder().decode(type,from:Data(contentsOf:url))
    }
    static func save<T:Encodable>(_ value:T,_ name:String) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try JSONEncoder().encode(value).write(to:folder.appendingPathComponent(name),options:.atomic)
    }
    static func cachedPaperSize(_ book:Book) async -> (Int,Int)? {
        let url = folder.appendingPathComponent(book.dataID)
        guard let toc=try? await RecentDirectory.shared.read(url), !toc.isEmpty else{return nil}
        return (Book.paperEstimate(toc,fixed:book.fixed==true),toc.count)
    }
    static func load(_ book:Book) async throws -> [Chapter] {
        let url = folder.appendingPathComponent(book.dataID)
        let result = try await RecentDirectory.shared.read(url)
        guard !result.isEmpty else { throw Issue("找不到章节") }
        return result
    }
}

@MainActor final class Library:ObservableObject {
    struct State: Codable {
        var awards:[PrizeGroup]?
        var books: [Book] = []
    }
    private var delayedRecord:Task<Void,Never>?
    private let writes=DispatchQueue(label:"reader.library.save",qos:.utility)
    private var recording=false
    @Published var state = State() { didSet { if !recording { persist() } } }
    func archive(_ ids:Set<String>,hidden:Bool) {
        var books=state.books
        for i in books.indices where ids.contains(books[i].id) {books[i].archived=hidden}
        state.books=books
    }
    func deleteCopies(_ ids:Set<String>) {
        guard writable else {message="书架只读，未删除副本";return}
        var updated=state
        let removed=updated.books.filter{ids.contains($0.id) && $0.archived != true}
        guard !removed.isEmpty else{return}
        updated.books.removeAll{ids.contains($0.id) && $0.archived != true}
        // Retire metadata atomically before discarding the app's copy. Never use an import URL.
        do {try writes.sync {try Disk.save(updated,"library.json")}}
        catch { message=error.localizedDescription;return }
        delayedRecord?.cancel();delayedRecord=nil
        recording=true;state=updated;recording=false
        for book in removed {
            UserDefaults.standard.removeObject(forKey:"anchor."+book.dataID)
            Disk.discard(book)
        }
    }
    func flushPosition() {
        if delayedRecord != nil { persist(background:true) }
        writes.sync {}
    }
    @Published var message: String?
    @Published var current:Book?
    @Published var details:Book?
    @Published var importStatus="正在载入"
    @Published var busy = false
    let history = ReadingHistory()
    private var writable = true
    init(preview:Bool = false) {
        writable = !preview
        let url = Disk.folder.appendingPathComponent("library.json")
        if writable { UserDefaults.standard.removeObject(forKey:"search.history.v1") }
        if writable && FileManager.default.fileExists(atPath:url.path) {
            do {
                var saved = try Disk.read(State.self,url)
                // Older editions stored other entries in the same array. Keep local files only.
                if !UserDefaults.standard.bool(forKey:"localLibraryV1") {
                    let raw = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any]
                    let local = (raw?["books"] as? [[String:Any]] ?? []).filter { $0["entry"] == nil }.compactMap { $0["id"] as? String }
                    let ids = Set(local)
                    saved.books.removeAll { !ids.contains($0.id) || $0.id.allSatisfy(\.isNumber) }
                    if var groups=saved.awards {
                        for i in groups.indices {
                            for (rank,prize) in groups[i].entries where prize.id.contains("://") {
                                groups[i].entries[rank]?.id=UUID().uuidString
                            }
                        }
                        saved.awards=groups
                    }
                    try Disk.save(saved,"library.json")
                    UserDefaults.standard.set(true,forKey:"localLibraryV1")
                }
                state = saved
            }
            catch { writable = false; message = "书架读取失败，已暂停写入以保护原数据。" }
        }
    }
    private func persist(background:Bool=false) {
        delayedRecord?.cancel(); delayedRecord=nil
        guard writable else { return }
        let snapshot=state
        if background {
            writes.async { [weak self] in
                do { try Disk.save(snapshot,"library.json") }
                catch {
                    let reason=error.localizedDescription
                    Task { @MainActor [weak self] in self?.message=reason }
                }
            }
        }else{
            do { try writes.sync { try Disk.save(snapshot,"library.json") } }
            catch { message=error.localizedDescription }
        }
    }
    func open(_ book:Book) {
        guard let idx = state.books.firstIndex(where:{$0.id == book.id}) else { return }
        recording=true
        state.books[idx].lastOpened = Date()
        recording=false
        persist(background:true)
        let key="anchor."+state.books[idx].dataID
        if let saved=UserDefaults.standard.array(forKey:key) as? [Int],saved.count==2,saved.allSatisfy({$0>=0}) {
            recording=true
            state.books[idx].chapter=saved[0];state.books[idx].offset=saved[1]
            recording=false
        }
        current = state.books[idx]
    }
    func restorePaperSizes() async {
        var found=[String:(Int,Int)]()
        for book in state.books where (book.paperPages ?? 0)<=0 && (max(book.progress ?? 0,book.peakRead ?? 0)>0 || book.chapter>0) {
            if Task.isCancelled{return}
            if let result=await Disk.cachedPaperSize(book){found[book.dataID]=result}
        }
        guard !found.isEmpty else{return}
        var books=state.books
        for i in books.indices where (books[i].paperPages ?? 0)<=0 {
            if let (size,total)=found[books[i].dataID] {
                let fraction=min(1,Double(books[i].chapter)/Double(total))
                books[i].peakRead=max(books[i].peakRead ?? 0,books[i].progress ?? 0,fraction)
                books[i].paperPages=size
            }
        }
        state.books=books
    }
    func record(_ book:Book, chapter:Int, offset:Int, progress:Double) {
        guard let idx = state.books.firstIndex(where:{$0.id == book.id && $0.dataID==book.dataID}) else {
            if var trial=current,trial.dataID==book.dataID {
                trial.chapter=chapter;trial.offset=offset;trial.progress=progress;current=trial
            }
            return
        }
        if state.books[idx].chapter==chapter && state.books[idx].offset==offset && state.books[idx].progress==progress { return }
        var copy = state.books[idx]
        if offset>=0 && offset<Int.max {
            UserDefaults.standard.set([chapter,offset],forKey:"anchor."+book.dataID)
        }
        copy.peakRead=max(copy.peakRead ?? 0,copy.progress ?? 0,progress)
        copy.chapter = chapter; copy.offset = offset; copy.progress = progress
        // Coalesce flips instead of encoding every imported rule on the page-turn path.
        recording=true
        state.books[idx] = copy
        recording=false
        delayedRecord?.cancel()
        delayedRecord=Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
            self?.persist(background:true)
        }
    }
    func store(_ book:Book,_ chapters:[Chapter]) throws {
        var book=book;book.paperPages=Book.paperEstimate(chapters,fixed:book.fixed==true)
        try Disk.save(chapters,book.dataID)
        state.books.insert(book,at:0)
        open(book)
    }
    func importBook(_ url:URL) async {
        guard !busy, writable else { return }
        busy=true
        defer { busy=false }
        do {
            let (book,chapters) = try await Task.detached { try LocalFile.readBook(url) }.value
            do { try store(book,chapters) }
            catch { Disk.discard(book);throw error }
        } catch { message=error.localizedDescription }
    }

}

struct ReadingDay:Codable,Identifiable {
    var day:Date
    var bookID:String
    var title:String
    var author:String
    var art:Int
    var seconds:TimeInterval
    var coverFile:String?
    var id:String { bookID + String(day.timeIntervalSince1970) }
}

@MainActor final class ReadingHistory {
    private(set) var days:[ReadingDay]
    private let defaults:UserDefaults
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        days = (try? JSONDecoder().decode([ReadingDay].self,from:defaults.data(forKey:"days-v1") ?? Data())) ?? []
    }
    func add(_ book:Book,from start:Date,to end:Date) {
        guard end>start, end.timeIntervalSince(start)<210 else { return }
        let calendar = Calendar.current
        var instant = start
        while instant<end {
            guard let interval = calendar.dateInterval(of:.day,for:instant) else { break }
            let stop = min(end,interval.end)
            let seconds = stop.timeIntervalSince(instant)
            if let i = days.lastIndex(where:{$0.day==interval.start && $0.bookID==book.id}) {
                days[i].seconds += seconds
            } else {
                days.append(ReadingDay(day:interval.start,bookID:book.id,title:book.title,author:book.author,art:book.art,seconds:seconds,coverFile:book.coverFile))
            }
            instant = stop
        }
        defaults.set(try? JSONEncoder().encode(days),forKey:"days-v1")
    }
}

struct ReadingMeter:ViewModifier {
    @EnvironmentObject private var library:Library
    @Environment(\.scenePhase) private var phase
    @State private var last:Date?
    @State private var expires = Date.distantPast
    let book:Book
    let visible:Bool
    let event:Int
    func flush(_ now:Date) {
        guard let last else { return }
        library.history.add(book,from:last,to:min(expires,now))
        self.last = now<expires ? now:nil
    }
    func restart() {
        let now = Date()
        flush(now)
        if visible && phase == .active {
            last = now; expires = now.addingTimeInterval(180)
        } else { last = nil }
    }
    func body(content:Content)->some View {
        content.onAppear { restart() }
            .readerChange(of:visible) { _,_ in restart() }
            .readerChange(of:phase) { _,_ in restart() }
            .readerChange(of:event) { _,_ in restart() }
            .onDisappear { flush(Date());last = nil }
            .task {
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(10)) } catch { return }
                    flush(Date())
                }
            }
    }
}

extension Disk {
    static func cover(_ url:URL) async throws -> String {
        let data = try LocalFile.file(url)
        return try saveCover(await coverJPEG(data))
    }
    static func coverJPEG(_ data:Data) async throws -> Data {
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:900]
        guard let src = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else { throw Issue("封面不是可读取的图片") }
        return try jpeg(image)
    }
    static func jpeg(_ image:CGImage) throws -> Data {
        let bytes = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(bytes,"public.jpeg" as CFString,1,nil) else { throw Issue("无法保存封面") }
        CGImageDestinationAddImage(target,image,nil)
        guard CGImageDestinationFinalize(target) else { throw Issue("无法生成封面") }
        return bytes as Data
    }
    static func saveCover(_ bytes:Data) throws -> String {
        let name = UUID().uuidString + ".jpg"
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try bytes.write(to:folder.appendingPathComponent(name),options:.atomic)
        return name
    }
    static func discard(_ book:Book) {
        guard UUID(uuidString:book.dataID) != nil else { return }
        for name in [book.dataID,book.dataID+"-pages",book.dataID+"-body"] {
            try? FileManager.default.removeItem(at:folder.appendingPathComponent(name))
        }
    }
}

extension Library {
    func importFolder(_ folder:URL) async {
        guard writable,!busy else {return}
        busy=true;importStatus="正在扫描文件夹…"
        let access=folder.startAccessingSecurityScopedResource()
        defer {
            if access { folder.stopAccessingSecurityScopedResource() }
            busy=false;importStatus="正在载入"
        }
        let scan=await Task.detached { ()->([URL],Int) in
            var urls=[URL](),errors=0
            let keys:[URLResourceKey]=[.isRegularFileKey,.isSymbolicLinkKey]
            guard let it=FileManager.default.enumerator(at:folder,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles,.skipsPackageDescendants],errorHandler:{ _,_ in errors+=1;return true }) else { return ([],1) }
            while let url=it.nextObject() as? URL {
                guard LocalFile.bookExtensions.contains(url.pathExtension.lowercased()) else {continue}
                guard let v=try? url.resourceValues(forKeys:Set(keys)) else {errors+=1;continue}
                if v.isRegularFile==true && v.isSymbolicLink != true { urls.append(url) }
            }
            return (urls.sorted{$0.path.localizedStandardCompare($1.path) == .orderedAscending},errors)
        }.value
        var known=Set(state.books.compactMap(\.fileHash))
        var added=0,duplicates=0,failed=scan.1
        for (i,url) in scan.0.enumerated() {
            importStatus="正在导入  \(i+1) / \(scan.0.count)\n"+url.lastPathComponent
            do {
                let hashes=known
                let result=try await Task.detached { () throws -> Book? in
                    let bytes=try LocalFile.file(url,limit:256_000_000)
                    let digest=LocalFile.hash(bytes)
                    if hashes.contains(digest) { return nil }
                    let (book,chapters)=try LocalFile.readBook(url,bytes:bytes,digest:digest)
                    do {try Disk.save(chapters,book.dataID)}
                    catch {Disk.discard(book);throw error}
                    var imported=book;imported.paperPages=Book.paperEstimate(chapters,fixed:book.fixed==true)
                    return imported
                }.value
                guard var book=result else {duplicates+=1;continue}
                book.sourceFolder=folder.lastPathComponent
                let base=folder.resolvingSymlinksInPath().pathComponents
                let parent=url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
                if parent.starts(with:base) {book.sourceFolder=([folder.lastPathComponent]+parent.dropFirst(base.count)).joined(separator:"/")}
                if let digest=book.fileHash {known.insert(digest)}
                state.books.insert(book,at:0);added+=1
            }catch { failed+=1 }
        }
        message=scan.0.isEmpty && failed==0 ? "没有找到支持的书籍文件" : "已导入 \(added) 本，跳过重复 \(duplicates) 本，失败 \(failed) 项。"
    }
}

struct ReadingInk:Identifiable,Codable,Equatable {
    var id=UUID()
    var edition:String
    var chapter:Int
    var title:String
    var start:Int
    var quote:String
    var memo=""
    var kind=0
    var color=0
    static let labels=["高亮","加粗","着重号","波浪线","竖线","横线"]
    static let palette:[Int]=[0xd99121,0x289779,0x447cde,0xcd5273,0x9461ce]
    var tint:Color {Color(hex:Self.palette.indices.contains(color) ? Self.palette[color]:Self.palette[0])}
    var range:NSRange {NSRange(location:start,length:quote.utf16.count)}
}
extension Book {
    var editionInk:[ReadingInk] {(annotations ?? []).filter{$0.edition==dataID}}
    var readMM:Double {Double(paperPages ?? 0)*max(0,min(1,max(progress ?? 0,peakRead ?? 0)))*0.05}
    static func paperEstimate(_ chapters:[Chapter],fixed:Bool)->Int {
        if fixed {return chapters.count}
        let count=chapters.reduce(0){ $0+($1.length.map{$0/3} ?? $1.text.utf16.count) }
        return (count+599)/600
    }
}
