import HamsterometerKit
import SwiftUI

/// A titled panel with the chart surface behind it.
struct Card<Content: View, Accessory: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                accessory()
            }
            content()
        }
        .padding(10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.border, lineWidth: 1))
    }
}

/// A legend entry: a colored mark carries identity, text stays in text inks.
struct LegendItem: View {
    var color: Color
    var label: String
    var value: String?
    var dashed = false

    var body: some View {
        HStack(spacing: 4) {
            if dashed {
                Capsule().fill(color.opacity(0.5)).frame(width: 10, height: 2)
            } else {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            }
            Text(label).foregroundStyle(.secondary)
            if let value { Text(value).monospacedDigit() }
        }
        .font(.system(size: 11))
    }
}

struct StatTile: View {
    var title: String
    var value: String
    var caption: String?
    var status: (style: StatusStyle, label: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if let status {
                StatusBadge(style: status.style, label: status.label)
            } else if let caption {
                Text(caption).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

struct StatusBadge: View {
    var style: StatusStyle
    var label: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: style.symbol).foregroundStyle(style.color)
            Text(label).foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .lineLimit(1)
    }
}

extension PressureLevel {
    var style: StatusStyle {
        switch self {
        case .normal: .good
        case .warning: .warning
        case .critical: .critical
        }
    }
}

extension ThermalLevel {
    var style: StatusStyle {
        switch self {
        case .nominal: .good
        case .fair: .warning
        case .serious: .serious
        case .critical: .critical
        }
    }
}

struct RangePicker: View {
    @Binding var range: TimeRange

    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(TimeRange.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

struct VerdictView: View {
    var verdict: Verdict
    var large = false

    var body: some View {
        HStack(alignment: .center, spacing: large ? 12 : 8) {
            Image(systemName: verdict.symbol)
                .font(.system(size: large ? 26 : 18, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: large ? 36 : 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(verdict.title).font(.system(size: large ? 20 : 15, weight: .semibold))
                Text(verdict.detail).font(.system(size: large ? 13 : 12)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var iconColor: Color {
        switch verdict.severity {
        case .normal: .primary
        case .warning: Palette.warning
        case .critical: Palette.critical
        }
    }
}

extension View {
    /// Fades a placeholder while the first samples arrive.
    func placeholder(_ active: Bool) -> some View {
        redacted(reason: active ? .placeholder : [])
    }
}
