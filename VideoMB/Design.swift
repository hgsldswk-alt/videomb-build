
import SwiftUI

enum Theme {
    static let accent = Color(red: 47 / 255, green: 62 / 255, blue: 158 / 255)
    static let coral = Color(red: 240 / 255, green: 122 / 255, blue: 90 / 255)
    static let fog = Color(red: 143 / 255, green: 169 / 255, blue: 196 / 255)
    static let mint = Color(red: 140 / 255, green: 197 / 255, blue: 176 / 255)
    static let paper = Color(red: 245 / 255, green: 243 / 255, blue: 238 / 255)
    static let ink = Color(red: 0.11, green: 0.15, blue: 0.26)
    static let indigoDark = Color(red: 36 / 255, green: 49 / 255, blue: 127 / 255)
    static let indigoLight = Color(red: 96 / 255, green: 115 / 255, blue: 202 / 255)
    static let selected = Color(red: 240 / 255, green: 242 / 255, blue: 1)
    static let muted = Color(red: 0.32, green: 0.36, blue: 0.45)
    static let soft = Color(red: 0.91, green: 0.93, blue: 0.98)
    static let peach = Color(red: 1, green: 0.91, blue: 0.87)
}

extension View {
    func paperCard() -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.ink.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}

struct ActionLabel: View {
    let title: String
    let icon: String
    var primary = false
    var compact = false

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: compact ? 44 : 52)
            .foregroundStyle(primary ? Color.white : Theme.accent)
            .background(primary ? Theme.accent : Theme.soft, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct ActionButton: View {
    let title: String
    let icon: String
    let id: String
    var primary = false
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ActionLabel(title: L.t(title), icon: icon, primary: primary, compact: compact)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

struct ToolButton: View {
    let label: String
    let icon: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(Theme.accent)
                .background(.white, in: RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.soft, lineWidth: 1) }
                .shadow(color: Theme.ink.opacity(0.06), radius: 10, x: 0, y: 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.t(label))
        .accessibilityIdentifier(id)
    }
}

struct Well: View {
    let icon: String
    let color: Color

    var body: some View {
        Image(systemName: icon)
            .font(.body.weight(.medium))
            .foregroundStyle(Theme.accent)
            .frame(width: 38, height: 38)
            .background(color, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let met: Bool
    var available = true

    var body: some View {
        Label(L.t(available ? (met ? "result.met" : "result.over") : "home.recordOnly"),
              systemImage: available ? (met ? "checkmark" : "exclamationmark") : "clock")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .foregroundStyle(met && available ? Color(red: 0.43, green: 0.18, blue: 0.12) : Theme.muted)
            .background(met && available ? Theme.coral : Theme.soft, in: Capsule())
            .accessibilityIdentifier("result.status")
    }
}

struct SizeText: View {
    let size: String
    let fontSize: CGFloat
    var color = Theme.ink
    var unitScale: CGFloat = 0.42
    @ScaledMetric(relativeTo: .title) private var scale: CGFloat = 1.0

    init(size: String, fontSize: CGFloat, color: Color = Theme.ink, unitScale: CGFloat = 0.42) {
        self.size = size
        self.fontSize = fontSize
        self.color = color
        self.unitScale = unitScale
    }

    var body: some View {
        let number = size.hasSuffix(" MB") ? String(size.dropLast(3)) : size
        (
            Text(number).font(.system(size: fontSize * scale, weight: .bold, design: .rounded))
            + Text(" MB").font(.system(size: fontSize * scale * unitScale, weight: .semibold, design: .rounded))
        )
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .monospacedDigit()
    }
}

struct SectionTitle: View {
    let key: String

    var body: some View {
        Text(L.t(key)).font(.headline).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }
}
