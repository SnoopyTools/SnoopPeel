import SwiftUI

/// SnoopPeel's small design system — one accent, soft cards, consistent spacing,
/// works in light and dark.
enum Theme {
    static let accent = Color(red: 0.36, green: 0.42, blue: 0.98)   // indigo
    static let accentSoft = Color(red: 0.36, green: 0.42, blue: 0.98).opacity(0.14)
    static let good = Color(red: 0.18, green: 0.70, blue: 0.47)
    static let warn = Color(red: 0.95, green: 0.62, blue: 0.20)
    static let bad = Color(red: 0.92, green: 0.34, blue: 0.36)

    static let corner: CGFloat = 16
    static let gap: CGFloat = 14
}

/// A soft rounded card container.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}

/// A labelled status pill.
struct Pill: View {
    let text: String
    var color: Color = Theme.accent
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }
}

/// Primary filled button style.
struct PrimaryButton: ButtonStyle {
    var enabled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(enabled ? Theme.accent : Color.gray.opacity(0.35))
            )
            .foregroundStyle(.white)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A row with a leading glyph, title/subtitle, and trailing content.
struct AppRow<Trailing: View>: View {
    let title: String
    let subtitle: String
    var systemImage: String = "app.dashed"
    var tint: Color = Theme.accent
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.16))
                .frame(width: 40, height: 40)
                .overlay(Image(systemName: systemImage).foregroundStyle(tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

/// Empty-state placeholder.
struct EmptyHint: View {
    let systemImage: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage).font(.system(size: 40)).foregroundStyle(.secondary.opacity(0.6))
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}
