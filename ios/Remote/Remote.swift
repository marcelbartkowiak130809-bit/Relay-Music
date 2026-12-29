import ExtensionFoundation
import Foundation
import NowPlaying
import Observation

@main
struct RemoteExtension: RemoteMediaSessionExtension {
    var configuration: RemoteMediaSessionExtensionConfiguration<Self> {
        RemoteMediaSessionExtensionConfiguration(extension: self)
    }

    func session(_ attributes: SessionData) async throws -> WindowsSession {
        guard let relay = Relay.load(), relay.id == attributes.id else { throw RelayError.pairing }
        return WindowsSession(attributes, relay)
    }
}

@Observable @MainActor
final class WindowsSession: RemoteMediaSessionRepresentable {
    let id: String
    let relay: Relay
    var data: SessionData
    private var sending = false
    init(_ data: SessionData, _ relay: Relay) {
        id = data.id
        self.data = data
        self.relay = relay
    }
    func update(_ attributes: SessionData) { data = attributes }
    var devices: [MediaDevice] {
        [MediaDevice(id: id, name: data.state.computer, type: .speaker, capabilities: [])]
    }
    var playbackSnapshot: MediaPlaybackSnapshot? {
        MediaPlaybackSnapshot(state: data.state.playing ? .playing() : .paused,
                              defaultPlaybackRate: 1, elapsedTime: data.state.position,
                              timestamp: data.timestamp)
    }
    var content: (any MediaContentRepresentable)? {
        let s = data.state
        guard s.connected else { return nil }
        let key = s.artKey.isEmpty ? [s.title,s.artist,s.album].joined(separator: "|") : s.artKey
        return MusicContent(id: key, songTitle: s.title, artistName: s.artist, albumName: s.album,
                            type: .audio, duration: s.duration > 0 ? .finite(s.duration) : nil,
                            artwork: Artwork(id: key) { [relay] _ in
            let bytes = try await relay.artwork()
            return try ArtworkRepresentation(data: bytes)
        })
    }
    private func send(_ action: String, playing: Bool? = nil, value: Double? = nil) async throws {
        guard !sending, Relay.load()?.id == id else { throw RelayError.server("Session unavailable") }
        sending = true
        defer { sending = false }
        if let playing {
            let current = try await relay.state()
            if current.playing == playing {
                update(SessionData(id: id, state: current))
                return
            }
        }
        try await relay.control(action, value: value)
        try await Task.sleep(for: .milliseconds(350))
        update(SessionData(id: id, state: try await relay.state()))
    }
    var commands: [MediaCommand] {
        let c = data.state.capabilities
        return [
            .play { try await self.send("toggle", playing: true) }.enabled(c.play),
            .pause { try await self.send("toggle", playing: false) }.enabled(c.play),
            .next { try await self.send("next") }.enabled(c.next),
            .previous { try await self.send("previous") }.enabled(c.previous),
            .seekToPosition { try await self.send("seek", value: $0) }.enabled(c.seek)
        ]
    }
}
