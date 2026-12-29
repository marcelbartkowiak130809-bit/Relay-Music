import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private struct Panel: View {
    let context: ActivityViewContext<Listening>
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "desktopcomputer").foregroundStyle(Color.relayLilac)
                VStack(alignment: .leading) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.artist).font(.subheadline).foregroundStyle(.secondary)
                }.lineLimit(1)
                Spacer()
                Button(intent: Transport("refresh", context.attributes.id)) {
                    HStack(spacing: 5) {
                        if context.isStale { Text("Refresh").font(.caption.bold()) }
                        Image(systemName: "arrow.clockwise").font(.body.bold())
                    }.padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(Color.relayLilac)
                        .background(Color.relayLilac.opacity(0.13), in: Capsule())
                }.buttonStyle(.plain).accessibilityLabel("Refresh from PC")
            }
            if let start = context.state.start, let end = context.state.end, end > start, !context.isStale {
                ProgressView(timerInterval: start...end, countsDown: false)
                    .labelsHidden().tint(Color.relayLilac).frame(height: 4)
            }
            HStack(spacing: 26) {
                key("previous", "backward.fill", "Previous")
                key("toggle", context.isStale ? "playpause.fill" : (context.state.playing ? "pause.fill" : "play.fill"), "Play or pause")
                key("next", "forward.fill", "Next")
            }.buttonStyle(.plain).foregroundStyle(Color.relayLilac)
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
            Panel(context: context).padding(.horizontal,16).padding(.vertical,10).foregroundStyle(.white).activityBackgroundTint(Color.relayBase)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Panel(context: context) }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(Color.relayLilac)
            } compactTrailing: {
                Image(systemName: context.isStale ? "clock" : (context.state.playing ? "play.fill" : "pause.fill"))
            } minimal: {
                Image(systemName: "music.note").foregroundStyle(Color.relayLilac)
            }.keylineTint(Color.relayLilac)
        }
    }
}
