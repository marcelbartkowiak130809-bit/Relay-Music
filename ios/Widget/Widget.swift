import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private struct Panel: View {
    let context: ActivityViewContext<Listening>
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "desktopcomputer").foregroundStyle(.pink)
                VStack(alignment: .leading) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.artist).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                Text(context.isStale ? "Last known" : "relay.").font(.caption.bold())
            }
            HStack(spacing: 26) {
                key("previous", "backward.fill", "Previous")
                key("toggle", context.isStale ? "playpause.fill" : (context.state.playing ? "pause.fill" : "play.fill"), "Play or pause")
                key("next", "forward.fill", "Next")
            }.buttonStyle(.plain)
        }
    }
    func key(_ action: String, _ icon: String, _ label: String) -> some View {
        Button(intent: Transport(action, context.attributes.id)) {
            Image(systemName: icon).font(.title2).frame(width: 44,height: 44)
        }.accessibilityLabel(Text(label))
    }
}

@main
struct RelayWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Listening.self) { context in
            Panel(context: context).padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Panel(context: context) }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(.pink)
            } compactTrailing: {
                Image(systemName: context.isStale ? "clock" : (context.state.playing ? "play.fill" : "pause.fill"))
            } minimal: {
                Image(systemName: "music.note").foregroundStyle(.pink)
            }
        }
    }
}
