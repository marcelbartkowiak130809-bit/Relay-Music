import SwiftUI

struct LibraryBrowser: View {
    let relay: Relay
    @Environment(\.dismiss) private var dismiss
    @State private var playlist: LibraryEntry?
    @State private var entries = [LibraryEntry]()
    @State private var query = ""
    @State private var notice = ""
    @State private var waiting = false
    @State private var revision = 0

    var filtered: [LibraryEntry] {
        if query.isEmpty { return entries }
        return entries.filter { row in
            [row.name, row.title, row.artist].compactMap { $0 }.joined(separator: " ").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if waiting { ProgressView().frame(maxWidth: .infinity) }
                if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                if !waiting && !query.isEmpty && filtered.isEmpty { Text("No results") }
                ForEach(filtered) { item in
                    Button {
                        if let playlist {
                            waiting = true
                            Task {
                                defer { waiting = false }
                                do {
                                    try await relay.playTrack(item.id, in: playlist.id)
                                    dismiss()
                                } catch { notice = error.localizedDescription }
                            }
                        } else { playlist = item; revision += 1 }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: playlist == nil ? "music.note.list" : "play.fill")
                            VStack(alignment: .leading) {
                                Text(item.title ?? item.name ?? item.id).foregroundStyle(.white)
                                if let artist = item.artist, !artist.isEmpty {
                                    Text(artist).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let duration = item.duration { Text(duration).font(.caption.monospacedDigit()) }
                            if playlist == nil { Image(systemName: "chevron.right") }
                        }
                    }.disabled(waiting)
                }
            }
            .scrollContentBackground(.hidden).background(Color.relayBase)
            .navigationTitle(playlist?.name ?? "Playlists").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: playlist == nil ? "Filter playlists" : "Filter tracks")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if playlist != nil {
                        Button("Back") { playlist = nil; revision += 1 }.disabled(waiting)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }.disabled(waiting)
                    Button("Done") { dismiss() }
                }
            }
            .task(id: revision) {
                waiting = true
                defer { waiting = false }
                entries = []
                notice = ""
                query = ""
                do {
                    let page = try await relay.browse(playlist?.id)
                    entries = page.items ?? []
                    notice = page.message ?? ""
                    if page.complete == false { notice = "Some tracks may be missing." }
                    if entries.isEmpty && notice.isEmpty { notice = "Nothing found in Apple Music on PC." }
                } catch { notice = error.localizedDescription }
            }
        }.tint(Color.relayLilac).preferredColorScheme(.dark)
    }
}
