import LinkPresentation
import SwiftUI
import UIKit

// MARK: - Window Capture & Photo Saver Utilities

@MainActor
enum WindowScreenshotCapture {
    static func captureKeyWindow() -> UIImage? {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first else {
            return nil
        }

        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        return renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
    }
}

@MainActor
final class PhotoAlbumSaver: NSObject {
    private static var activeSavers: [ObjectIdentifier: PhotoAlbumSaver] = [:]
    private let completion: (Result<Void, Error>) -> Void

    private init(completion: @escaping (Result<Void, Error>) -> Void) {
        self.completion = completion
        super.init()
    }

    static func save(_ image: UIImage, completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        let saver = PhotoAlbumSaver(completion: completion)
        let id = ObjectIdentifier(saver)
        activeSavers[id] = saver
        UIImageWriteToSavedPhotosAlbum(
            image,
            saver,
            #selector(handleWriteCompleted(_:didFinishSavingWithError:contextInfo:)),
            nil
        )
    }

    @objc
    private func handleWriteCompleted(
        _ image: UIImage,
        didFinishSavingWithError error: Error?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        let id = ObjectIdentifier(self)
        Self.activeSavers.removeValue(forKey: id)
        if let error {
            completion(.failure(error))
        } else {
            completion(.success(()))
        }
    }
}

private final class ShareImageItemSource: NSObject, UIActivityItemSource {
    let image: UIImage
    let title: String

    init(image: UIImage, title: String) {
        self.image = image
        self.title = title
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        image
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        image
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.imageProvider = NSItemProvider(object: image)
        return metadata
    }
}

struct ActivityViewControllerSheet: UIViewControllerRepresentable {
    let image: UIImage
    let title: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let source = ShareImageItemSource(image: image, title: title)
        return UIActivityViewController(activityItems: [source], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Screenshot Quick Share Overlay

struct ScreenshotShareOverlay: View {
    let image: UIImage
    var shareTitle: String = "Tide 截图"
    let onDismiss: () -> Void
    var onOpenDailyBill: (() -> Void)? = nil

    @State private var isShowingSystemShare = false
    @State private var toastMessage: String?
    @State private var toastHideTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.46)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                Spacer(minLength: 14)

                // Centered floating screenshot preview card
                GeometryReader { geo in
                    VStack(spacing: 10) {
                        Spacer(minLength: 0)
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(.white.opacity(0.45), lineWidth: 0.75)
                            )
                            .shadow(color: .black.opacity(0.32), radius: 22, y: 10)
                            .frame(maxWidth: geo.size.width * 0.74, maxHeight: geo.size.height * 0.92)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)

                // Bottom rounded share panel
                bottomPanel
            }

            if let toastMessage {
                VStack {
                    Text(toastMessage)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.78), in: Capsule())
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                        .padding(.top, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $isShowingSystemShare) {
            ActivityViewControllerSheet(image: image, title: shareTitle)
                .presentationDetents([.medium, .large])
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                Text("选择「发给好友」可直接选微信、TG、钉钉等联系人发图")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 0) {
                    shareTile(
                        title: "发给好友",
                        subtitle: "微信·TG·钉钉",
                        background: AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.04, green: 0.76, blue: 0.42),
                                    Color(red: 0.06, green: 0.58, blue: 0.62)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    ) {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                    } action: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        isShowingSystemShare = true
                    }

                    shareTile(
                        title: "保存相册",
                        subtitle: nil,
                        background: AnyShapeStyle(Color(red: 0.14, green: 0.52, blue: 0.96))
                    ) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.white)
                    } action: {
                        saveToPhotos()
                    }

                    shareTile(
                        title: "复制图片",
                        subtitle: nil,
                        background: AnyShapeStyle(Color(red: 0.36, green: 0.38, blue: 0.90))
                    ) {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                    } action: {
                        UIPasteboard.general.image = image
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showToast("已复制到剪贴板")
                    }

                    if let onOpenDailyBill {
                        shareTile(
                            title: "今日账单",
                            subtitle: nil,
                            background: AnyShapeStyle(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.96, green: 0.58, blue: 0.18),
                                        Color(red: 0.88, green: 0.36, blue: 0.24)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        ) {
                            Image(systemName: "doc.text.image")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.white)
                        } action: {
                            onDismiss()
                            onOpenDailyBill()
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 20)

            Rectangle()
                .fill(Color(.secondarySystemBackground))
                .frame(height: 8)

            Button {
                onDismiss()
            } label: {
                Text("取消")
                    .font(.system(size: 16.5, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 15)
                    .padding(.bottom, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(
            Color(.systemBackground)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 22,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 22,
                        style: .continuous
                    )
                )
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func shareTile<Icon: View>(
        title: String,
        subtitle: String?,
        background: AnyShapeStyle,
        @ViewBuilder icon: () -> Icon,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(background)
                        .frame(width: 54, height: 54)
                        .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                    icon()
                }
                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(" ")
                            .font(.system(size: 9.5))
                            .hidden()
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func saveToPhotos() {
        PhotoAlbumSaver.save(image) { result in
            switch result {
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                showToast("已保存到系统相册")
            case .failure:
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                showToast("保存失败，请检查相册添加权限")
            }
        }
    }

    private func showToast(_ text: String) {
        toastHideTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            toastMessage = text
        }
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.1))
            withAnimation(.easeIn(duration: 0.2)) {
                toastMessage = nil
            }
        }
    }
}
