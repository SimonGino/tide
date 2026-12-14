import AVFoundation
import SwiftUI
import TideModels
import UIKit

struct QRScannerSheet: View {
    let onPaired: (TidePairingConfig) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var statusHint = "将 Mac 端 Tide 设置页的配对二维码放入框内"

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                switch authorizationStatus {
                case .authorized:
                    QRCameraPreviewView { rawCode in
                        if let config = TidePairingConfig.decode(from: rawCode) {
                            let generator = UINotificationFeedbackGenerator()
                            generator.notificationOccurred(.success)
                            onPaired(config)
                            dismiss()
                            return true
                        } else {
                            statusHint = "这不是有效的 Tide 配对二维码，请扫描 Mac 端 Tide 设置页的二维码"
                            return false
                        }
                    }
                    .ignoresSafeArea()

                    overlayReticle

                case .notDetermined:
                    ProgressView("正在请求相机权限…")
                        .tint(.white)
                        .foregroundStyle(.white)
                        .task {
                            let granted = await AVCaptureDevice.requestAccess(for: .video)
                            authorizationStatus = granted ? .authorized : .denied
                        }

                default:
                    VStack(spacing: 14) {
                        Image(systemName: "camera.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("需要相机权限才能扫码配对")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text("请前往系统「设置 → Tide → 相机」开启权限，或返回使用剪贴板粘贴配对码。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button("前往系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("扫码配对 Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
        }
    }

    private var overlayReticle: some View {
        VStack(spacing: 24) {
            Spacer()
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 3)
                .frame(width: 240, height: 240)
                .shadow(color: .black.opacity(0.5), radius: 10)

            Text(statusHint)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.black.opacity(0.65), in: Capsule())
                .padding(.horizontal, 20)
            Spacer()
        }
    }
}

private struct QRCameraPreviewView: UIViewControllerRepresentable {
    /// Returns `true` when the scanned QR payload is accepted and scanning should stop.
    let onDetect: @MainActor (String) -> Bool

    func makeUIViewController(context: Context) -> QRCameraViewController {
        QRCameraViewController(onDetect: onDetect)
    }

    func updateUIViewController(_ uiViewController: QRCameraViewController, context: Context) {}
}

@MainActor
private final class QRCameraViewController: UIViewController {
    private let onDetect: @MainActor (String) -> Bool
    private let controller = CaptureSessionController()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var metadataDelegate: QRMetadataBridge?
    private var isConfigured = false

    init(onDetect: @escaping @MainActor (String) -> Bool) {
        self.onDetect = onDetect
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: controller.session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        self.previewLayer = layer

        configureSessionIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        controller.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        controller.stop()
    }

    private func configureSessionIfNeeded() {
        guard !isConfigured else { return }
        isConfigured = true

        let bridge = QRMetadataBridge { [weak self] code in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.onDetect(code) {
                    self.controller.stop()
                }
            }
        }
        self.metadataDelegate = bridge
        controller.configure(delegate: bridge)
    }
}

private final class CaptureSessionController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.tide.ios.qr-capture")

    func configure(delegate: AVCaptureMetadataOutputObjectsDelegate) {
        queue.async { [self] in
            session.beginConfiguration()
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else {
                session.commitConfiguration()
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(delegate, queue: DispatchQueue.main)
            output.metadataObjectTypes = [.qr]
            session.commitConfiguration()
        }
    }

    func start() {
        queue.async { [self] in
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }
}

private final class QRMetadataBridge: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    private let onCode: @Sendable (String) -> Void
    private var lastHandledAt: Date = .distantPast

    init(onCode: @escaping @Sendable (String) -> Void) {
        self.onCode = onCode
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let now = Date()
        guard now.timeIntervalSince(lastHandledAt) >= 0.8 else { return }
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let value = readable.stringValue,
              !value.isEmpty else {
            return
        }
        lastHandledAt = now
        onCode(value)
    }
}
