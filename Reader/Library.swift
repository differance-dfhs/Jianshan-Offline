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
    var marks:[PageMark]?
    var coverFile:String?
    var fixed:Bool?
    var chapter = 0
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
    static func fonts() {
        if let url = url("NotoSerifSC-Regular","otf") {
            CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
        }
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
    static func load(_ book:Book) async throws -> [Chapter] {
        let url = folder.appendingPathComponent(book.dataID)
        let result = try read([Chapter].self,url)
        guard !result.isEmpty else { throw Issue("找不到章节") }
        return result
    }
}

@Observable @MainActor final class Library {
    struct State: Codable {
        var awards:[PrizeGroup]?
        var books: [Book] = []
    }
    @ObservationIgnored private var delayedRecord:Task<Void,Never>?
    @ObservationIgnored private var recording=false
    var state = State() { didSet { if !recording { persist() } } }
    func flushPosition() {
        if delayedRecord != nil { persist() }
    }
    var message: String?
    var current:Book?
    var details:Book?
    var busy = false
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
    private func persist() {
        delayedRecord?.cancel(); delayedRecord=nil
        guard writable else { return }
        do { try Disk.save(state,"library.json") } catch { message = error.localizedDescription }
    }
    func open(_ book:Book) {
        guard let idx = state.books.firstIndex(where:{$0.id == book.id}) else { return }
        state.books[idx].lastOpened = Date()
        current = state.books[idx]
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
        copy.chapter = chapter; copy.offset = offset; copy.progress = progress
        // Coalesce flips instead of encoding every imported rule on the page-turn path.
        recording=true
        state.books[idx] = copy
        recording=false
        delayedRecord?.cancel()
        delayedRecord=Task { [weak self] in
            do { try await Task.sleep(for:.milliseconds(850)) } catch { return }
            self?.persist()
        }
    }
    func store(_ book:Book,_ chapters:[Chapter]) throws {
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
    func remove(_ book:Book) {
        state.books.removeAll { $0.id==book.id }
        Disk.discard(book)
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

@MainActor @Observable final class ReadingHistory {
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
    @Environment(Library.self) private var library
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
            .onChange(of:visible) { _,_ in restart() }
            .onChange(of:phase) { _,_ in restart() }
            .onChange(of:event) { _,_ in restart() }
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
        for name in [book.dataID,book.dataID+"-pages"] {
            try? FileManager.default.removeItem(at:folder.appendingPathComponent(name))
        }
    }
}
