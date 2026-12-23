import SwiftUI

@main
struct SideEffectsApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var store: LibraryStore
    @State private var player: Player
    @State private var importer: Importer
    @State private var app = AppState()

    init() {
        #if DEBUG
        DemoLibrary.resetIfAsked()
        #endif
        let store = LibraryStore()
        _store = State(initialValue: store)
        _player = State(initialValue: Player(store: store))
        _importer = State(initialValue: Importer(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(player)
                .environment(importer)
                .environment(app)
                .onOpenURL { url in
                    app.tab = .inbox
                    importer.start([url])
                }
                #if DEBUG
                .task { await DemoLibrary.seedIfAsked(importer: importer) }
                #endif
        }
        .onChange(of: phase) {
            guard phase != .active else { return }
            player.saveSession()
            Task { await store.saveNow() }
        }
    }
}
