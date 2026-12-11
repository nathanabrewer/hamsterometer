import HamsterometerKit
import SwiftUI
import WidgetKit

struct HamsterometerProvider: TimelineProvider {
    func placeholder(in context: Context) -> HamsterometerEntry {
        HamsterometerEntry(date: Date(), snapshot: .placeholder, state: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (HamsterometerEntry) -> Void) {
        completion(context.isPreview && WidgetSnapshot.load() == nil ? placeholder(in: context) : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HamsterometerEntry>) -> Void) {
        // The app asks for reloads while it runs; this is the fallback so a
        // stopped app shows up as "paused" rather than as frozen numbers.
        completion(Timeline(entries: [currentEntry()], policy: .after(Date().addingTimeInterval(5 * 60))))
    }

    private func currentEntry() -> HamsterometerEntry {
        guard let snapshot = WidgetSnapshot.load() else {
            return HamsterometerEntry(date: Date(), snapshot: .placeholder, state: .empty)
        }
        let stale = Date().timeIntervalSince(snapshot.updated) > 15 * 60
        return HamsterometerEntry(date: Date(), snapshot: snapshot, state: stale ? .stale : .live)
    }
}

@main
struct HamsterometerWidgetBundle: WidgetBundle {
    var body: some Widget {
        HamsterometerWidget()
    }
}

struct HamsterometerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HamsterometerWidget", provider: HamsterometerProvider()) { entry in
            HamsterometerWidgetFamilyView(entry: entry)
                .containerBackground(for: .widget) { Palette.surface }
        }
        .configurationDisplayName("Hamsterometer")
        .description("CPU, GPU and memory at a glance, with the last hour of history.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Reads the family from the environment and hands it to the shared view.
struct HamsterometerWidgetFamilyView: View {
    @Environment(\.widgetFamily) private var family
    var entry: HamsterometerEntry

    var body: some View {
        HamsterometerWidgetView(entry: entry, family: family)
    }
}
