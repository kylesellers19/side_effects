import SwiftUI

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(Importer.self) private var importer
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        @Bindable var store = store
        TabView(selection: $app.tab) {
            Tab("Library", systemImage: "music.note.house", value: AppTab.library) {
                NavigationStack(path: $app.libraryPath) {
                    LibraryView().withRoutes()
                }
                .miniPlayer()
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search) {
                NavigationStack(path: $app.searchPath) {
                    SearchView().withRoutes()
                }
                .miniPlayer()
            }
            Tab("Inbox", systemImage: "tray.and.arrow.down", value: AppTab.inbox) {
                NavigationStack { InboxView() }
                    .miniPlayer()
            }
            .badge(store.review.count)
        }
        .tint(.accent)
        .overlay(alignment: .top) { NoticeView() }
        .sheet(isPresented: $app.showsNowPlaying) { NowPlayingView() }
        .songSheets(active: !app.showsNowPlaying)
        .fileImporter(isPresented: $app.showsImporter, allowedContentTypes: app.importKind.types, allowsMultipleSelection: true) { result in
            app.tab = .inbox
            switch result {
            case .success(let urls): importer.start(urls)
            case .failure(let error): importer.fail(error.localizedDescription)
            }
        }
        .onChange(of: player.message) {
            guard let message = player.message else { return }
            app.show(message, symbol: "exclamationmark.triangle")
            player.message = nil
        }
        .alert("Library Problem", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) {
        } message: {
            Text(store.problem ?? "")
        }
    }
}

extension Color {
    /// Behind white text. The dark mode accent is too light for that.
    static let buttonFill = Color(red: 200 / 255, green: 64 / 255, blue: 26 / 255)
}

extension View {
    func withRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .songs: SongsView()
            case .albums: AlbumsView()
            case .artists: GroupsView(kind: .artists)
            case .genres: GroupsView(kind: .genres)
            case .favorites: FavoritesView()
            case .playlists: PlaylistsView()
            case .album(let id): AlbumView(id: id)
            case .artist(let name): ArtistView(name: name)
            case .genre(let name): GenreView(name: name)
            case .playlist(let id): PlaylistView(id: id)
            }
        }
    }

    func miniPlayer() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() }
    }

    /// Edit, add to playlist and remove. Attached to whichever screen is in front, since only that one can present.
    func songSheets(active: Bool) -> some View { modifier(SongSheets(active: active)) }
}

private struct SongSheets: ViewModifier {
    let active: Bool
    @Environment(LibraryStore.self) private var store
    @Environment(Player.self) private var player
    @Environment(AppState.self) private var app

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { active ? app.sheet : nil }, set: { if active { app.sheet = $0 } })) { sheet in
                switch sheet {
                case .edit(let ids): EditDetailsView(tracks: store.tracks(ids), mode: .edit)
                case .addToPlaylist(let ids): AddToPlaylistView(tracks: ids)
                }
            }
            .alert(
                removalTitle,
                isPresented: Binding(get: { active && app.removing != nil }, set: { if !$0, active { app.removing = nil } }),
                presenting: app.removing
            ) { ids in
                Button("Remove from iPhone", role: .destructive) {
                    player.forget(Set(ids))
                    store.remove(Set(ids))
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The copy on your Mac isn't affected.")
            }
    }

    private var removalTitle: String {
        let ids = app.removing ?? []
        return ids.count == 1 ? "Remove “\(store.tracks[ids[0]]?.title ?? "this song")”?" : "Remove \(ids.count) songs?"
    }
}

/// A short confirmation or problem at the top of the screen.
struct NoticeView: View {
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = app.notice {
                Label(notice.text, systemImage: notice.symbol)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: .rect(cornerRadius: 20))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .animation(.snappy, value: app.notice)
        .allowsHitTesting(false)
    }
}
