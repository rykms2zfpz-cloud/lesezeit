import SwiftUI

@main
struct LesezeitApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(library)
                .task { library.start(settings: settings) }
        }
        #if os(macOS)
        .defaultSize(width: 1240, height: 820)
        .commands { CommandGroup(replacing: .newItem) {} }
        #endif

        #if os(macOS)
        Settings {
            NavigationStack { SettingsView() }
                .environmentObject(settings)
                .environmentObject(library)
                .frame(width: 560, height: 600)
        }
        #endif
    }
}
