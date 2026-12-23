import SwiftUI
import UniformTypeIdentifiers

enum Route: Hashable {
    case songs, albums, artists, genres, favorites, playlists
    case album(String), artist(String), genre(String), playlist(String)
}

enum AppTab: Hashable {
    case library, search, inbox
}

/// What is on screen: the tab, where each tab has navigated to, and which sheet is open.
@MainActor @Observable
final class AppState {
    enum Sheet: Identifiable {
        case edit([String])
        case addToPlaylist([String])
        var id: String {
            switch self {
            case .edit(let ids): "edit" + ids.joined()
            case .addToPlaylist(let ids): "add" + ids.joined()
            }
        }
    }

    enum ImportKind {
        case library, songs
        var types: [UTType] { self == .library ? [.folder] : [.audio] }
    }

    struct Notice: Equatable {
        let id = UUID()
        let text: String
        let symbol: String
    }

    var tab = AppTab.library
    var libraryPath: [Route] = []
    var searchPath: [Route] = []
    var showsNowPlaying = false
    var sheet: Sheet?
    var removing: [String]?
    var importKind = ImportKind.songs
    var showsImporter = false
    private(set) var notice: Notice?

    func open(_ route: Route) {
        showsNowPlaying = false
        if tab == .search {
            searchPath.append(route)
        } else {
            tab = .library
            libraryPath.append(route)
        }
    }

    func chooseFiles(_ kind: ImportKind) {
        importKind = kind
        showsImporter = true
    }

    func show(_ text: String, symbol: String = "checkmark") {
        let notice = Notice(text: text, symbol: symbol)
        self.notice = notice
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(for: .seconds(symbol == "checkmark" ? 2 : 5))
            if self.notice == notice { self.notice = nil }
        }
    }
}
