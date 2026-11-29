import SwiftUI

@main
struct EPUBReaderApp: App {
    @StateObject private var store = LibraryStore()
    @State private var showAbout = false

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            LibraryView(showAbout: $showAbout).environmentObject(store)
        }
        .defaultSize(width: 960, height: 720)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About EPUB Reader") {
                    showAbout = true
                }
            }
        }
        #else
        WindowGroup {
            LibraryView(showAbout: $showAbout).environmentObject(store)
        }
        #endif
    }
}
