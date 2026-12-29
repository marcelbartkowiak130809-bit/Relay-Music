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
    var sampled = Date()
    var browsing = false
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
        guard let relay, !reading, !busy, !browsing else { return }
        let version = revision
        reading = true
        defer { reading = false }
        do {
            let s = try await relay.state()
            guard version == revision, !Task.isCancelled else { return }
            sampled = Date()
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
                for item in items where !item.content.state.matches(s) ||
                    (item.content.staleDate?.timeIntervalSinceNow ?? 0) < 20 {
                    await item.update(Listening.content(s))
                }
            }
        } catch {
            if version == revision && !Task.isCancelled {
                self.error = error.localizedDescription
                state = nil
                if case RelayError.pairing = error { await stop() }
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
                    content: Listening.content(state),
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
    @StateObject private var nearby = Nearby()
    @AppStorage("nearbyCode") private var nearbyCode = ""
    @State private var draftCode = ""
    @State private var configuring = false
    @State private var address = ""
    @State private var pin = ""
    @State private var art: UIImage?
    @State private var seek: Double?
    @State private var volume: Double?
    @State private var confirm = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var player = model
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let relay = model.relay {
                        HStack {
                            Text("relay.").font(.largeTitle.bold()).foregroundStyle(Color.relayLilac)
                            Spacer()
                            Label(model.state?.computer ?? relay.base.host ?? "PC", systemImage: "desktopcomputer")
                                .font(.subheadline).lineLimit(1)
                            Menu {
                                Button("Nearby") { draftCode = nearbyCode; configuring = true }
                                if let s = model.state, s.appControl == true {
                                    Button(s.appRunning == true ? "Close Apple Music on PC" : "Open Apple Music on PC") {
                                        Task { await model.command(s.appRunning == true ? "app-close" : "app-open") }
                                    }
                                }
                                Button("Unpair", role: .destructive) { confirm = true }
                            } label: { Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44,height: 44) }
                            .accessibilityLabel("PC options")
                        }
                        if !nearbyCode.isEmpty {
                            Button { draftCode = nearbyCode; configuring = true } label: {
                                Label("Nearby · " + nearby.status, systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.footnote.weight(.medium))
                            }
                        }
                        if let s = model.state {
                            if s.connected { controls(s) }
                            else if s.appRunning == false && s.appControl == true {
                                Button("Open Apple Music on PC") { Task { await model.command("app-open") } }.buttonStyle(.borderedProminent)
                            } else { Text("Start a track in Apple Music on Windows.") }
                            if s.appRunning != false {
                                HStack(spacing: 12) {
                                    Button { model.browsing = true } label: {
                                        Label("Playlists", systemImage: "music.note.list").frame(maxWidth: .infinity)
                                    }
                                    if s.connected {
                                        Button { Task { await model.select(island: true) } } label: {
                                            Label(model.live ? "End Live" : "Go Live", systemImage: model.live ? "stop.circle" : "waveform")
                                                .frame(maxWidth: .infinity)
                                        }
                                    }
                                }.buttonStyle(.bordered).controlSize(.large)
#if !RELAY_PORTABLE
                                if s.connected {
                                    Button(model.remote == nil ? "System Now Playing" : "End Now Playing") {
                                        Task { await model.select(island: false) }
                                    }
                                }
#endif
                            }
                        } else if model.error.isEmpty { ProgressView() }
                    } else {
                        Text("relay.").font(.largeTitle.bold())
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
            .background(LinearGradient(colors: [.relayGlow, .relayBase, .relayBase], startPoint: .topTrailing, endPoint: .bottomLeading).ignoresSafeArea())
            .sheet(isPresented: $player.browsing, onDismiss: { Task { await model.refresh() } }) {
                if let relay = model.relay { LibraryBrowser(relay: relay) }
            }
            .alert("Relay Nearby", isPresented: $configuring) {
                TextField("6-digit Nearby code", text: $draftCode).keyboardType(.numberPad)
                Button("Connect") {
                    nearbyCode = draftCode
                    nearby.stop()
                    startNearby()
                }.disabled(draftCode.count != 6 || !draftCode.utf8.allSatisfy { (48...57).contains($0) })
                Button("Turn off", role: .destructive) { nearbyCode = ""; nearby.stop() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Run RelayNearby.exe on your PC, enter its six digits and tap Go Live. Bluetooth signals changes. Keep your network connection on.")
            }
            .onChange(of: model.live) { _, _ in startNearby() }
            .confirmationDialog("Disconnect this iPhone?", isPresented: $confirm) {
                Button("Unpair", role: .destructive) { Task { nearby.stop(); nearbyCode = ""; await model.forget() } }
            }
        }
        .preferredColorScheme(.dark).tint(Color.relayLilac)
        .task(id: phase) {
            guard phase == .active else { return }
            startNearby()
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

    private func startNearby() {
        guard let id = model.relay?.id else { nearby.stop(); return }
        nearby.configure(nearbyCode, id: id, live: model.live)
    }

    @ViewBuilder func controls(_ s: Playback) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22).fill(Color.relayLilac.opacity(0.12))
            if let art { Image(uiImage: art).resizable().scaledToFit() }
            else { Image(systemName: "music.note").font(.largeTitle).foregroundStyle(Color.relayLilac) }
        }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 300)
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .task(id: s.artKey) {
                art = nil
                guard !s.artKey.isEmpty, let bytes = try? await model.relay?.artwork(), !Task.isCancelled else { return }
                art = UIImage(data: bytes)
            }
        VStack {
            Text(s.title).font(.title2.bold())
            Text(s.artist).foregroundStyle(.secondary)
            if !s.album.isEmpty { Text(s.album).font(.caption).foregroundStyle(Color.relayLilac).lineLimit(1) }
        }.multilineTextAlignment(.center)
        if s.duration > 0 {
            TimelineView(.periodic(from: model.sampled, by: 1)) { tick in
                let elapsed = s.playing ? max(0, tick.date.timeIntervalSince(model.sampled)) : 0
                let current = min(s.duration, max(0, seek ?? (s.position + elapsed)))
                VStack(spacing: 0) {
                    Slider(value: Binding(get: { current }, set: { seek = $0 }), in: 0...s.duration) { editing in
                        if !editing, let value = seek {
                            Task { await model.command("seek", value: value); seek = nil }
                        }
                    }.disabled(!s.capabilities.seek).accessibilityLabel("Position")
                    HStack { Text(clock(current)); Spacer(); Text(clock(s.duration)) }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        HStack(spacing: 0) {
            mode("shuffle", "shuffle", s.shuffle == true, s.capabilities.shuffle == true)
            Spacer()
            key("previous","backward.fill",s.capabilities.previous)
            Spacer()
            Button { Task { await model.command("toggle") } } label: {
                Image(systemName: s.playing ? "pause.fill" : "play.fill")
                    .font(.title).foregroundStyle(Color.relayBase).frame(width: 64,height: 64)
                    .background(Color.relayLilac, in: Circle())
            }.disabled(!s.capabilities.play).accessibilityLabel(s.playing ? "Pause" : "Play")
            Spacer()
            key("next","forward.fill",s.capabilities.next)
            Spacer()
            mode("repeat", s.repeat == "Track" ? "repeat.1" : "repeat",
                 s.repeat == "Track" || s.repeat == "List", s.capabilities.repeat == true)
        }.font(.title2)
        if let level = s.volume {
            HStack(spacing: 10) {
                Image(systemName: (volume ?? level) == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                Slider(value: Binding(get: { volume ?? level }, set: { volume = $0 }), in: 0...100, step: 1) { editing in
                    if !editing, let value = volume {
                        Task { await model.command("volume", value: value); volume = nil }
                    }
                }.accessibilityLabel("Windows volume")
                Text("\(Int(volume ?? level))%").font(.footnote.monospacedDigit()).frame(width: 44)
            }.foregroundStyle(Color.relayLilac).padding(.horizontal,12).padding(.vertical,6)
                .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func clock(_ seconds: Double) -> String {
        let n = Int(max(0, seconds))
        return String(format: "%d:%02d", n / 60, n % 60)
    }

    func mode(_ action: String, _ symbol: String, _ active: Bool, _ enabled: Bool) -> some View {
        Button { Task { await model.command(action) } } label: {
            Image(systemName: symbol).font(.body.bold()).frame(width: 44, height: 44)
                .foregroundStyle(active ? Color.relayLilac : Color.secondary)
                .background(Color.relayLilac.opacity(active ? 0.16 : 0), in: Circle())
        }.disabled(!enabled).accessibilityLabel(Text(action)).accessibilityValue(active ? "On" : "Off")
    }

    func key(_ action: String, _ icon: String, _ enabled: Bool) -> some View {
        Button { Task { await model.command(action) } } label: {
            Image(systemName: icon).frame(width: 48, height: 48)
        }.disabled(!enabled).accessibilityLabel(Text(action == "toggle" ? "Play or pause" : action))
    }
}
