import AppKit
import SwiftUI

struct AboutView: View {
    var embeddedInSettings: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private static let repositoryURL = URL(string: "https://github.com/SimonGino/tide")!

    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let shortVersion = (info?["CFBundleShortVersionString"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "0.2.0"
        let buildNumber = (info?["CFBundleVersion"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }

        if let buildNumber, buildNumber != shortVersion {
            return "版本 \(shortVersion) (\(buildNumber))"
        }
        return "版本 \(shortVersion)"
    }

    private var bundledAppIcon: NSImage? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 12) {
            appIconView

            VStack(spacing: 3) {
                Text("Tide")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text(versionLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            VStack(spacing: 3) {
                Text("原生 macOS 菜单栏 AI 模型额度监控")
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.88))

                Text("Claude · Antigravity · Codex")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            Divider()
                .opacity(0.5)
                .padding(.horizontal, 16)

            HStack(spacing: 12) {
                Button("GitHub 仓库") {
                    NSWorkspace.shared.open(Self.repositoryURL)
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))

                Text("·")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)

                Text("MIT License")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 22)
        .frame(
            maxWidth: embeddedInSettings ? .infinity : 300,
            maxHeight: embeddedInSettings ? .infinity : 240
        )
        .background(embeddedInSettings ? Color.clear : Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var appIconView: some View {
        if let icon = bundledAppIcon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 64, height: 64)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(TideTheme.fillColor(for: .normal, colorScheme: colorScheme).gradient)
                Image(systemName: "water.waves")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)
            .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
        }
    }
}
