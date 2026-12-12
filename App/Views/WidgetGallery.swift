import HamsterometerKit
import SwiftUI
import WidgetKit

/// The three widget sizes side by side, drawn with the widget's own view and
/// the same snapshot file the widget reads. Used for documentation captures.
struct WidgetGallery: View {
    var snapshot: WidgetSnapshot

    private let sizes: [(WidgetFamily, CGSize)] = [
        (.systemSmall, CGSize(width: 170, height: 170)),
        (.systemMedium, CGSize(width: 364, height: 170)),
        (.systemLarge, CGSize(width: 364, height: 382)),
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            ForEach(Array(sizes.enumerated()), id: \.offset) { _, item in
                HamsterometerWidgetView(entry: HamsterometerEntry(date: Date(), snapshot: snapshot, state: .live), family: item.0)
                    .padding(16)
                    .frame(width: item.1.width, height: item.1.height)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.border))
            }
        }
        .padding(24)
    }
}
