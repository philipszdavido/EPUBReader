import SwiftUI

@main
struct EPUBReaderApp: App {
    @StateObject private var store = LibraryStore()

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            LibraryView().environmentObject(store)
        }
        .defaultSize(width: 960, height: 720)
        #else
        WindowGroup {
            LibraryView().environmentObject(store)
        }
        #endif
    }
}
