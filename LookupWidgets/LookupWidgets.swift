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

/// R3 (anson 12-01). One look for every lookup 番外 starts itself; the stop control lives in the app.
struct LookupLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LookupActivityAttributes.self) { context in
            group(context) {
                R3LockScreen(title: context.attributes.trackTitle, state: context.state)
            }
            .widgetURL(taskURL(context))
            .activityBackgroundTint(WWDCIslandPalette.lockBackground)
            .activitySystemActionForegroundColor(WWDCIslandPalette.paper)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    group(context) { R3Cover(state: context.state, size: 52) }
                        .padding(.leading, 4).padding(.top, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    R3ExpandedCenter(title: context.attributes.trackTitle, state: context.state)
                        .padding(.top, 2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    R3Clock(state: context.state, size: 17, width: 52).padding(.trailing, 6).padding(.top, 2)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    R3ExpandedBottom(state: context.state)
                }
            } compactLeading: {
                R3Record(turns: context.state.turns ?? 0, size: 24)
            } compactTrailing: {
                R3Clock(state: context.state, size: 15, width: 42)
            } minimal: {
                R3Minimal(state: context.state)
            }
            .widgetURL(taskURL(context))
            .keylineTint(context.state.isDone ? R3Palette.brass : R3Palette.cobalt)
        }
    }
    private func taskURL(_ context: ActivityViewContext<LookupActivityAttributes>) -> URL? {
        if let id = UUID(uuidString: context.attributes.jobID) { return URL(string: "fanwai://task/" + id.uuidString) }
        // A lookup started in 番外 belongs to the page the reader left: opening 番外 is enough.
        return URL(string: "fanwai://task/app")
    }
    private func group<Content: View>(_ context: ActivityViewContext<LookupActivityAttributes>, @ViewBuilder content: () -> Content) -> some View {
        content().environment(\.lookupTaskID, context.attributes.jobID)
            .environment(\.lookupArtworkFile, context.attributes.artworkFile)
    }
}

@main struct FanwaiLookupWidgets: WidgetBundle {
    var body: some Widget { QuickLookupWidget(); LookupControl(); LookupLiveActivity() }
}
