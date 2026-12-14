import AppKit
import SwiftUI
import TideCore

enum TideTheme {
    static let popoverWidth: CGFloat = 324
    static let barWidth: CGFloat = 54
    static let barHeight: CGFloat = 4.5

    static func fillColor(for severity: QuotaSeverity, colorScheme: ColorScheme) -> Color {
        switch severity {
        case .normal:
            colorScheme == .dark
                ? Color(red: 0.43, green: 0.66, blue: 0.72)
                : Color(red: 0.37, green: 0.55, blue: 0.59)
        case .warning:
            colorScheme == .dark
                ? Color(red: 0.88, green: 0.64, blue: 0.30)
                : Color(red: 0.78, green: 0.55, blue: 0.21)
        case .low:
            colorScheme == .dark
                ? Color(red: 0.89, green: 0.36, blue: 0.36)
                : Color(red: 0.72, green: 0.23, blue: 0.23)
        }
    }

    static func trayBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.065)
            : Color.black.opacity(0.042)
    }

    static func pillBackground(isSelected: Bool, colorScheme: ColorScheme) -> Color {
        if isSelected {
            return colorScheme == .dark ? Color.white.opacity(0.16) : Color.white
        }
        return colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)
    }

    static func trackBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }
}

struct ProviderIconView: View {
    let provider: ProviderID
    var size: CGFloat = 15

    var body: some View {
        Group {
            if let nsImage = Self.loadSVGImage(for: provider) {
                Rectangle()
                    .fill(brandStyle)
                    .mask(
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    )
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.85, weight: .semibold))
                    .foregroundStyle(brandStyle)
            }
        }
        .frame(width: size, height: size)
    }

    private var brandStyle: AnyShapeStyle {
        switch provider {
        case .claude:
            AnyShapeStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
        case .antigravity:
            AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: 0.26, green: 0.52, blue: 0.96),
                        Color(red: 0.35, green: 0.67, blue: 0.95),
                        Color(red: 0.20, green: 0.66, blue: 0.53)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        case .codex:
            AnyShapeStyle(Color.primary)
        }
    }

    private var fallbackSymbol: String {
        switch provider {
        case .claude: "sparkle"
        case .antigravity: "triangle"
        case .codex: "circle.hexagongrid"
        }
    }

    private static func loadSVGImage(for provider: ProviderID) -> NSImage? {
        let name = provider.iconFileName.replacingOccurrences(of: ".svg", with: "")
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: "svg",
            subdirectory: "ProviderIcons"
        ),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = true
        return image
    }
}
