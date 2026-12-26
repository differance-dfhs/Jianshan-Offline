import SwiftUI

@main
struct FolioApp:App {
    @StateObject private var library = Library()
    var body:some Scene {
        WindowGroup {
            Home().environmentObject(library)
                #if os(macOS)
                .frame(minWidth:385,idealWidth:393,maxWidth:540,minHeight:650,idealHeight:805)
                #endif
        }
    }
}
#if DEBUG && os(iOS)
#Preview("书架") { Home().environmentObject(Library(preview:true)) }
#Preview("排版") { ReadingOptions(automatic:.constant(false),wallpaper:PageWallpaper(),style:.constant(Typography()),fixed:false) }
#endif
