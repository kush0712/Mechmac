import SwiftUI

enum RazerTheme {
    static let canvas = Color(red: 0.043, green: 0.051, blue: 0.059)        // #0B0D0F anodized black
    static let surface = Color(red: 0.075, green: 0.086, blue: 0.098)       // #131619 subtle surface
    static let control = Color(red: 0.110, green: 0.125, blue: 0.141)       // #1C2024 button / track fill
    static let hairline = Color(red: 0.125, green: 0.145, blue: 0.165)      // #20252A 1px divider
    static let green = Color(red: 0.267, green: 0.839, blue: 0.173)         // #44D62C Razer acid green
    static let textPrimary = Color(red: 0.945, green: 0.957, blue: 0.965)   // #F1F4F6
    static let textSecondary = Color(red: 0.545, green: 0.584, blue: 0.624) // #8B959F
    static let amber = Color(red: 0.918, green: 0.675, blue: 0.235)         // #EAAC3C
}

struct RazerPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color(red: 0.03, green: 0.07, blue: 0.02))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RazerTheme.green.opacity(configuration.isPressed ? 0.82 : 1.0),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}

struct RazerSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(RazerTheme.textPrimary)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 4 : 7)
            .background(
                RazerTheme.control.opacity(configuration.isPressed ? 0.7 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 5 : 7, style: .continuous)
            )
    }
}
