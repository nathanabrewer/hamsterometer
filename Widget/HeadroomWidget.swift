import HeadroomKit
import SwiftUI
import WidgetKit

struct HeadroomProvider: TimelineProvider {
    func placeholder(in context: Context) -> HeadroomEntry {
        HeadroomEntry(date: Date(), snapshot: .placeholder, state: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (HeadroomEntry) -> Void) {
        completion(context.isPreview && WidgetSnapshot.load() == nil ? placeholder(in: context) : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HeadroomEntry>) -> Void) {
        // The app asks for reloads while it runs; this is the fallback so a
        // stopped app shows up as "paused" rather than as frozen numbers.
        completion(Timeline(entries: [currentEntry()], policy: .after(Date().addingTimeInterval(5 * 60))))
    }

    private func currentEntry() -> HeadroomEntry {
        guard let snapshot = WidgetSnapshot.load() else {
            return HeadroomEntry(date: Date(), snapshot: .placeholder, state: .empty)
        }
        let stale = Date().timeIntervalSince(snapshot.updated) > 15 * 60
        return HeadroomEntry(date: Date(), snapshot: snapshot, state: stale ? .stale : .live)
    }
}

@main
struct HeadroomWidgetBundle: WidgetBundle {
    var body: some Widget {
        HeadroomWidget()
    }
}

struct HeadroomWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HeadroomWidget", provider: HeadroomProvider()) { entry in
            HeadroomWidgetFamilyView(entry: entry)
                .containerBackground(for: .widget) { Palette.surface }
        }
        .configurationDisplayName("Headroom")
        .description("CPU, GPU and memory at a glance, with the last hour of history.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Reads the family from the environment and hands it to the shared view.
struct HeadroomWidgetFamilyView: View {
    @Environment(\.widgetFamily) private var family
    var entry: HeadroomEntry

    var body: some View {
        HeadroomWidgetView(entry: entry, family: family)
    }
}
