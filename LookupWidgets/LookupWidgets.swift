import SwiftUI
import WidgetKit
import ActivityKit

struct LookupEntry: TimelineEntry { let date: Date }
struct LookupTimeline: TimelineProvider {
    func placeholder(in context: Context) -> LookupEntry { .init(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (LookupEntry) -> Void) { completion(.init(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LookupEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now)], policy: .never))
    }
}

struct QuickLookupWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FanwaiQuickLookup", provider: LookupTimeline()) { _ in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    OriginalVinylMark(size: 104).padding(.trailing, 12).padding(.top, 8)
                }
                Spacer(minLength: 2)
                HStack {
                    Text("查这首歌").font(.system(.subheadline).weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }.padding(.horizontal, 16).padding(.bottom, 16)
            }
            .foregroundStyle(WWDCIslandPalette.paper)
            .containerBackground(for: .widget) { WWDCIslandPalette.lockBackground }
            .widgetURL(URL(string: "fanwai://lookup"))
        }
        .configurationDisplayName("查这首歌")
        .description("打开番外，查正在听的歌。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct LookupControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "xyz.fanwai.app.lookup") {
            ControlWidgetButton(action: OpenLookupIntent()) {
                Label { Text("查这首歌") } icon: {
                    Image("LookupVinylGlyph").font(.system(size: 26, weight: .regular))
                }
            }
        }.displayName("查这首歌").description("打开番外，查正在听的歌。")
    }
}

struct LookupLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LookupActivityAttributes.self) { context in
            group(context) {
                if context.state.state == "running" || context.state.state == "saved" {
                    PianwaiLockScreenView(style: "B", title: context.attributes.trackTitle,
                        artist: context.attributes.artist, album: context.attributes.album,
                        phase: context.state.phase, phaseStartedAt: context.state.phaseStartedAt)
                } else {
                    HStack(spacing: 12) {
                        OriginalVinylMark(size: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(context.state.state == "failed" ? "没连上资料" : "查到一半停了").font(.headline)
                            Text("打开番外查看").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }.padding(14)
                }
            }
            .widgetURL(taskURL(context))
            .activityBackgroundTint(WWDCIslandPalette.lockBackground)
            .activitySystemActionForegroundColor(WWDCIslandPalette.paper)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    TopPhaseIndicator(phase: context.state.phase, showMiniVinyl: true)
                        .padding(.leading, 8).frame(height: 26, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TopTrailingControl(phase: context.state.phase, pillOnComplete: true)
                        .environment(\.lookupTaskID, context.attributes.jobID)
                        .padding(.trailing, 8).frame(height: 26, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    group(context) {
                        DirectionBBottomView(title: context.attributes.trackTitle, artist: context.attributes.artist,
                            album: context.attributes.album, phase: context.state.phase,
                            phaseStartedAt: context.state.phaseStartedAt)
                    }
                }
            } compactLeading: {
                OriginalVinylMark(size: 22)
            } compactTrailing: {
                CompactPhaseRing(phase: context.state.phase, size: 22)
            } minimal: {
                MinimalVinylHalo(phase: context.state.phase, size: 23)
            }
            .widgetURL(taskURL(context))
            .keylineTint(context.state.phase >= 3 ? WWDCIslandPalette.brass : WWDCIslandPalette.cobalt)
        }
    }
    private func taskURL(_ context: ActivityViewContext<LookupActivityAttributes>) -> URL? {
        guard let id = UUID(uuidString: context.attributes.jobID) else { return nil }
        return URL(string: "fanwai://task/" + id.uuidString)
    }
    private func group<Content: View>(_ context: ActivityViewContext<LookupActivityAttributes>, @ViewBuilder content: () -> Content) -> some View {
        content().environment(\.lookupTaskID, context.attributes.jobID)
            .environment(\.lookupArtworkFile, context.attributes.artworkFile)
    }
}

@main struct FanwaiLookupWidgets: WidgetBundle {
    var body: some Widget { QuickLookupWidget(); LookupControl(); LookupLiveActivity() }
}
