import SwiftUI
import ActivityKit
#if !RELAY_PORTABLE
import NowPlaying
#endif

@main
struct RelayApp: App {
    var body: some Scene { WindowGroup { Player() } }
}

@MainActor @Observable
final class Model {
    var relay = Relay.load()
    var state: Playback?
    var error = ""
    var busy = false
    var pairing = false
    var live = !Activity<Listening>.activities.isEmpty
#if !RELAY_PORTABLE
    var remote: RemoteMediaSession<SessionData>?
#endif
    private var reading = false
    private var revision = 0

    func pair(_ address: String, _ pin: String) async {
        guard !pairing else { return }
        pairing = true
        defer { pairing = false }
        do {
            relay = try await Relay.pair(address, pin: pin)
            error = ""
            await refresh()
        } catch { self.error = error.localizedDescription }
    }

    func forget() async {
        guard !busy else { return }
        busy = true
        revision += 1
        await stop()
        var warning = ""
        do { try await relay?.unpair() }
        catch { warning = "Could not revoke on PC. Remove the pairing in Windows settings." }
        do {
            try Relay.forget()
            relay = nil
            state = nil
            error = warning
        } catch { self.error = error.localizedDescription }
        busy = false
    }

    func command(_ action: String, value: Double? = nil) async {
        guard let relay, !busy else { return }
        busy = true
        revision += 1
        do {
            try await relay.control(action, value: value)
            try await Task.sleep(for: .milliseconds(350))
            busy = false
            await refresh()
        } catch {
            busy = false
            self.error = error.localizedDescription
        }
    }

    func refresh() async {
        guard let relay, !reading, !busy else { return }
        let version = revision
        reading = true
        defer { reading = false }
        do {
            let s = try await relay.state()
            guard version == revision, !Task.isCancelled else { return }
            state = s
            error = ""
            guard s.connected else { await stop(); return }
#if !RELAY_PORTABLE
            if let remote {
                try await remote.update(SessionData(id: relay.id, state: s))
            }
#endif
            if live {
                let items = Activity<Listening>.activities.filter { $0.attributes.id == relay.id }
                live = !items.isEmpty
                for item in items where item.content.state != Listening.ContentState(s) ||
                    (item.content.staleDate?.timeIntervalSinceNow ?? 0) < 20 {
                    await item.update(ActivityContent(state: .init(s), staleDate: Date().addingTimeInterval(45)))
                }
            }
        } catch {
            if version == revision && !Task.isCancelled {
                self.error = error.localizedDescription
                state = nil
                await stop()
            }
        }
    }

    func stop() async {
        live = false
        for item in Activity<Listening>.activities {
            await item.end(nil, dismissalPolicy: .immediate)
        }
#if !RELAY_PORTABLE
        let previous = remote
        remote = nil
        try? await previous?.end()
#endif
    }

    func select(island: Bool) async {
        guard let relay, let state, !busy else { return }
        busy = true
        revision += 1
        defer { busy = false }
#if RELAY_PORTABLE
        let disable = live
#else
        let disable = island ? live : remote != nil
#endif
        await stop()
        guard !disable else { return }
        do {
            if island {
                _ = try Activity<Listening>.request(attributes: Listening(id: relay.id),
                    content: ActivityContent(state: .init(state), staleDate: Date().addingTimeInterval(45)),
                    pushType: nil)
                live = true
            } else {
#if !RELAY_PORTABLE
                let data = SessionData(id: relay.id, state: state)
                remote = try await RemoteMediaSession<SessionData>.start(attributes: data)
                try await remote?.requestToBecomeSystemPrimary()
#endif
            }
        } catch {
            self.error = error.localizedDescription
            await stop()
        }
    }
}

struct Player: View {
    @State private var model = Model()
    @State private var address = ""
    @State private var pin = ""
    @State private var art: UIImage?
    @State private var seek: Double?
    @State private var confirm = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    if let relay = model.relay {
                        Label(model.state?.computer ?? relay.base.host ?? "PC", systemImage: "desktopcomputer")
                            .foregroundStyle(.secondary)
                        if let s = model.state {
                            if s.connected { controls(s) }
                            else { Text("Start a track in Apple Music on Windows.") }
                            if s.appControl == true {
                                Button(s.appRunning == true ? "Close Apple Music on PC" : "Open Apple Music on PC") {
                                    Task { await model.command(s.appRunning == true ? "app-close" : "app-open") }
                                }.buttonStyle(.bordered)
                            }
                        } else if model.error.isEmpty { ProgressView() }
                        Button("Unpair", role: .destructive) { confirm = true }
                    } else {
                        Image("RelayMark").resizable().frame(width: 92, height: 92).clipShape(RoundedRectangle(cornerRadius: 21)).accessibilityHidden(true)
                        Text("Connect to your PC").font(.title2.bold())
                        TextField("PC address and port", text: $address).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("8-digit PIN", text: $pin).keyboardType(.numberPad)
                        Text("Use Tailscale or trusted Wi-Fi. With single connection enabled, pairing replaces your browser session.")
                            .foregroundStyle(.secondary).font(.footnote)
                        Button("Pair") {
                            Task { await model.pair(address,pin); pin = "" }
                        }.buttonStyle(.borderedProminent).disabled(pin.count != 8 || address.isEmpty)
                        if model.pairing { ProgressView() }
                    }
                    if !model.error.isEmpty { Text(model.error).foregroundStyle(.orange).font(.callout) }
                }.padding(24).textFieldStyle(.roundedBorder).disabled(model.busy || model.pairing)
            }
            .navigationTitle("relay.")
            .confirmationDialog("Disconnect this iPhone?", isPresented: $confirm) {
                Button("Unpair", role: .destructive) { Task { await model.forget() } }
            }
        }
        .tint(.pink)
        .task(id: phase) {
            guard phase == .active else { return }
#if !RELAY_PORTABLE
            if model.remote == nil, let id = model.relay?.id {
                model.remote = try? await RemoteMediaSession<SessionData>.sessions().first { $0.id == id }
            }
#endif
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    @ViewBuilder func controls(_ s: Playback) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22).fill(.pink.opacity(0.12))
            if let art { Image(uiImage: art).resizable().scaledToFit() }
            else { Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.pink) }
        }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 310)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .task(id: s.artKey) {
                art = nil
                guard !s.artKey.isEmpty, let bytes = try? await model.relay?.artwork(), !Task.isCancelled else { return }
                art = UIImage(data: bytes)
            }
        VStack {
            Text(s.title).font(.title2.bold())
            Text(s.artist).foregroundStyle(.secondary)
        }.multilineTextAlignment(.center)
        if s.duration > 0 {
            Slider(value: Binding(get: { min(s.duration, max(0, seek ?? s.position)) }, set: { seek = $0 }),
                   in: 0...s.duration) { editing in
                if !editing, let value = seek {
                    Task { await model.command("seek", value: value); seek = nil }
                }
            }.disabled(!s.capabilities.seek).accessibilityLabel("Position")
        }
        HStack(spacing: 36) {
            key("previous","backward.fill",s.capabilities.previous)
            key("toggle",s.playing ? "pause.fill" : "play.fill",s.capabilities.play)
            key("next","forward.fill",s.capabilities.next)
        }.font(.largeTitle)
        VStack {
            Button(model.live ? "End Live Activity" : "Dynamic Island & Lock Screen") {
                Task { await model.select(island: true) }
            }
#if !RELAY_PORTABLE
            Button(model.remote == nil ? "System Now Playing" : "End Now Playing") {
                Task { await model.select(island: false) }
            }
#endif
            Text("Reopen Relay to refresh changes made on the PC.")
                .font(.footnote).foregroundStyle(.secondary)
        }.buttonStyle(.bordered)
    }

    func key(_ action: String, _ icon: String, _ enabled: Bool) -> some View {
        Button { Task { await model.command(action) } } label: {
            Image(systemName: icon).frame(width: 48, height: 48)
        }.disabled(!enabled).accessibilityLabel(Text(action == "toggle" ? "Play or pause" : action))
    }
}
