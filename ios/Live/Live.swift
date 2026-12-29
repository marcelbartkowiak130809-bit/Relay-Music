import ActivityKit
import AppIntents
import SwiftUI

struct Listening: ActivityAttributes {
    let id: String
    static func content(_ s: Playback) -> ActivityContent<ContentState> {
        let snapshot = ContentState(s)
        return ActivityContent(state: snapshot, staleDate: snapshot.end ?? Date().addingTimeInterval(60))
    }
    struct ContentState: Codable, Hashable {
        let title, artist: String
        let playing: Bool
        let start, end: Date?
        func matches(_ s: Playback) -> Bool {
            let other = ContentState(s)
            guard title == other.title, artist == other.artist, playing == other.playing else { return false }
            if let end, let date = other.end { return abs(date.timeIntervalSince(end)) < 3 }
            return end == nil && other.end == nil
        }
        init(_ s: Playback) {
            title = String(s.title.prefix(100))
            artist = String(s.artist.prefix(80))
            playing = s.playing
            if s.playing && s.duration > 0 && s.position >= 0 && s.position < s.duration {
                let origin = Date().addingTimeInterval(-s.position)
                start = origin
                end = origin.addingTimeInterval(s.duration)
            } else { start = nil; end = nil }
        }
    }
}

struct Transport: LiveActivityIntent {
    static var title: LocalizedStringResource = "Control Relay"
    static var isDiscoverable: Bool { false }
    @Parameter(title: "Action") var action: String
    @Parameter(title: "Session") var session: String
    init() {}
    init(_ action: String, _ id: String) {
        self.action = action
        self.session = id
    }
    func perform() async throws -> some IntentResult {
        guard ["previous","toggle","next","refresh"].contains(action),
              let relay = Relay.load(), relay.id == session else { throw RelayError.pairing }
        let items = Activity<Listening>.activities.filter { $0.attributes.id == session }
        guard let before = items.first?.content.state else { return .result() }
        if action != "refresh" {
            try await relay.control(action)
            try await Task.sleep(for: .milliseconds(400))
        }
        var state = try await relay.state()
        // Windows sometimes publishes new metadata after the transport command returns.
        if action != "refresh" {
            for delay in [500, 900] {
                guard state.connected && before.matches(state) else { break }
                try await Task.sleep(for: .milliseconds(delay))
                state = try await relay.state()
            }
        }
        for item in Activity<Listening>.activities where item.attributes.id == session {
            guard state.connected else { await item.end(nil, dismissalPolicy: .immediate); continue }
            await item.update(Listening.content(state))
        }
        return .result()
    }
}
