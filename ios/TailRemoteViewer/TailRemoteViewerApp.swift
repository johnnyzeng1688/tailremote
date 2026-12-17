import SwiftUI

@main
struct TailRemoteViewerApp: App {
    @StateObject private var store = HostStore()

    var body: some Scene {
        WindowGroup {
            HostListView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}
