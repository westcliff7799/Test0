import SwiftUI

@main
struct ReadoutApp: App {
    @StateObject private var player = Player.shared
    @StateObject private var library = LibraryStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(player)
                .environmentObject(library)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { library.saveNow() }
        }
    }
}

struct ContentView: View {
    enum Tab: Hashable { case listen, library, settings }

    @EnvironmentObject private var player: Player
    @EnvironmentObject private var library: LibraryStore
    @State private var tab: Tab = .listen

    var body: some View {
        TabView(selection: $tab) {
            ListenView(openLibrary: { tab = .library })
                .tabItem { Label("Listen", systemImage: "waveform") }
                .tag(Tab.listen)
            LibraryView(onOpen: { tab = .listen })
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(Tab.library)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .overlay(alignment: .top) { ToastView() }
        .onAppear {
            if library.documents.isEmpty { tab = .library }
        }
    }
}

struct ToastView: View {
    @EnvironmentObject private var player: Player

    var body: some View {
        Group {
            if let toast = player.toast {
                Text(toast.text)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(.spring(duration: 0.3), value: player.toast)
        .task(id: player.toast?.id) {
            guard let id = player.toast?.id else { return }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if player.toast?.id == id { player.toast = nil }
        }
        .allowsHitTesting(false)
    }
}
