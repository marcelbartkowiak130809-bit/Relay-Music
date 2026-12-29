import ActivityKit
import AppIntents
import SwiftUI

struct Listening: ActivityAttributes {
    let id: String
    struct ContentState: Codable, Hashable {
        let title, artist: String
        let playing: Bool
        init(_ s: Playback) {
            title = String(s.title.prefix(100))
            artist = String(s.artist.prefix(80))
            playing = s.playing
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
                guard state.connected && Listening.ContentState(state) == before else { break }
                try await Task.sleep(for: .milliseconds(delay))
                state = try await relay.state()
            }
        }
        for item in Activity<Listening>.activities where item.attributes.id == session {
            guard state.connected else { await item.end(nil, dismissalPolicy: .immediate); continue }
            await item.update(ActivityContent(state: .init(state), staleDate: Date().addingTimeInterval(45)))
        }
        return .result()
    }
}
