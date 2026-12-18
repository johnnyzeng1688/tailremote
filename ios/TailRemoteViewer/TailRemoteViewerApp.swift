import SwiftUI

@main
struct TailRemoteViewerApp: App {
    @StateObject private var store = HostStore()
    @StateObject private var languages = LanguageSettings()

    var body: some Scene {
        WindowGroup {
            HostListView()
                .environmentObject(store)
                .environmentObject(languages)
                .environment(\.locale, Locale(identifier: languages.language.rawValue))
                .preferredColorScheme(.dark)
        }
    }
}
