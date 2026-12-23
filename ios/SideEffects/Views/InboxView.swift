import SwiftUI

struct InboxView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Importer.self) private var importer
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var selection = Set<String>()
    @State private var editMode = EditMode.inactive
    @State private var reviewing: Reviewing?
    @State private var discarding: Set<String>?
    @State private var hasSharedMusic = false

    private struct Reviewing: Identifiable {
        let tracks: [Track]
        var id: String { tracks.map(\.id).joined() }
    }

    var body: some View {
        List(selection: $selection) {
            if !editMode.isEditing {
                importSection
                if let progress = importer.progress { progressSection(progress) }
                if let summary = importer.summary { summarySection(summary) }
            }
            reviewSection
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .navigationTitle("Inbox")
        .toolbar { toolbar }
        .sheet(item: $reviewing, onDismiss: stopSelecting) { EditDetailsView(tracks: $0.tracks, mode: .review) }
        .alert(
            discarding?.count == 1 ? "Discard This Song?" : "Discard \(discarding?.count ?? 0) Songs?",
            isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
            presenting: discarding
        ) { ids in
            Button("Discard", role: .destructive) {
                store.discardReview(ids)
                stopSelecting()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The original file isn't affected.")
        }
        .task(id: phase) { hasSharedMusic = await ImportFiles.sharedFolderHasMusic() }
    }

    private var importSection: some View {
        Section {
            Button { app.chooseFiles(.library) } label: { Label("Import Mac Library", systemImage: "folder") }
            Button { app.chooseFiles(.songs) } label: { Label("Import Songs", systemImage: "music.note") }
            if hasSharedMusic {
                Button { importer.start([ImportFiles.sharedFolder]) } label: {
                    Label("Import Music Copied with Finder", systemImage: "cable.connector")
                }
            }
        } footer: {
            Text("Music is copied to this iPhone. Your original files are never changed.")
        }
        .disabled(importer.isRunning)
    }

    private func progressSection(_ progress: Importer.Progress) -> some View {
        Section("Importing") {
            VStack(alignment: .leading, spacing: 8) {
                Text(progress.name.isEmpty ? "Looking for music…" : progress.name).lineLimit(2)
                ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                if progress.total > 0 {
                    Text("\(progress.done) of \(progress.total)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.vertical, 4)
            Button("Cancel Import", role: .cancel) { importer.cancel() }
        }
    }

    private func summarySection(_ summary: ImportSummary) -> some View {
        Section {
            if let stopped = summary.stopped {
                Label(stopped, systemImage: "exclamationmark.triangle").foregroundStyle(.primary)
            } else {
                Label(text(for: summary), systemImage: summary.cancelled ? "xmark.circle" : "checkmark.circle")
                    .foregroundStyle(.primary)
            }
            ForEach(summary.failures) { failure in
                VStack(alignment: .leading, spacing: 2) {
                    Text(failure.name)
                    Text(failure.reason).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack {
                Text("Last Import")
                Spacer()
                Button("Clear") { importer.clearSummary() }.font(.subheadline).textCase(nil).frame(minHeight: 44)
            }
        }
    }

    private func text(for summary: ImportSummary) -> String {
        var parts: [String] = []
        if summary.added > 0 { parts.append("\(summary.added) added") }
        if summary.needReview > 0 { parts.append("\(summary.needReview) to check below") }
        if summary.updated > 0 { parts.append("\(summary.updated) updated") }
        if summary.alreadyHere > 0 { parts.append("\(summary.alreadyHere) already here") }
        if !summary.failures.isEmpty { parts.append("\(summary.failures.count) couldn't be imported") }
        let result = parts.isEmpty ? "Nothing new" : parts.joined(separator: ", ")
        return summary.cancelled ? "Cancelled. \(result)." : "\(result)."
    }

    @ViewBuilder private var reviewSection: some View {
        if !store.review.isEmpty {
            Section {
                ForEach(store.review) { item in
                    Button {
                        if !editMode.isEditing { reviewing = Reviewing(tracks: [item.track]) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.track.title.isEmpty ? item.originalName : item.track.title)
                                .foregroundStyle(.primary)
                            if item.track.artists.isEmpty {
                                Label("Needs an artist", systemImage: "exclamationmark.circle")
                                    .font(.subheadline).foregroundStyle(.accent)
                            } else {
                                Text(item.track.artist).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .tint(.primary)
                    .tag(item.id)
                    .swipeActions {
                        Button("Discard", systemImage: "trash") { discarding = [item.id] }.tint(.red)
                    }
                }
            } header: {
                Text("Check These Songs")
            } footer: {
                Text("These files had no title or artist inside. Tap one to check the suggestion, or choose Select to do several at once.")
            }
        } else if !importer.isRunning, importer.summary == nil {
            Section {
                Text("Nothing to check. Songs that arrive without a title or artist wait here.").foregroundStyle(.secondary)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if !store.review.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Done" : "Select") {
                    if editMode.isEditing { stopSelecting() } else { withAnimation { editMode = .active } }
                }
            }
        }
        if editMode.isEditing {
            ToolbarItem(placement: .topBarLeading) {
                let all = Set(store.review.map(\.id))
                Button(selection == all ? "Select None" : "Select All") { selection = selection == all ? [] : all }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                let chosen = store.review.map(\.track).filter { selection.contains($0.id) }
                Button("Discard", role: .destructive) { discarding = selection }.disabled(chosen.isEmpty)
                Spacer()
                Button("Edit Details") { reviewing = Reviewing(tracks: chosen) }.disabled(chosen.isEmpty)
                Spacer()
                Button("Add") {
                    store.accept(chosen)
                    stopSelecting()
                }
                .disabled(chosen.isEmpty || !chosen.allSatisfy(\.isComplete))
            }
        }
    }

    private func stopSelecting() {
        selection = []
        withAnimation { editMode = .inactive }
    }
}
