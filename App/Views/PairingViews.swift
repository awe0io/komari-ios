import SwiftUI
import AVFoundation
import UIKit
import KomariKit

// MARK: - 扫码

/// 全屏的扫码页：相机画面 + 中间的取景框。认出二维码就回调一次。
struct QRScannerView: View {
    var onScan: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var access = CameraAccess.current
    @State private var torchOn = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch access {
            case .authorized:
                CameraPreview(torchOn: torchOn) { value in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onScan(value)
                }
                .ignoresSafeArea()
                viewfinder
            case .notDetermined:
                ProgressView().tint(.white)
            case .denied:
                unavailable(
                    title: "没有相机权限",
                    message: "在“设置”里允许 Komari 使用相机，就能扫码添加面板。",
                    action: ("去设置开启", {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    })
                )
            case .unavailable:
                unavailable(title: "没有可用的相机", message: "这台设备不能扫码，可以返回手动填写。", action: nil)
            }
        }
        .overlay(alignment: .topLeading) {
            // 铺满的相机页没法下拉关闭，所以放一个关闭按钮
            GlassCircleButton(systemImage: "xmark", label: "关闭") { dismiss() }
                .padding(.leading, 16)
                .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            if access == .authorized, CameraAccess.hasTorch {
                GlassCircleButton(systemImage: torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                  label: torchOn ? "关闭手电筒" : "打开手电筒", size: 56) {
                    torchOn.toggle()
                }
                .padding(.bottom, 32)
            }
        }
        .statusBarHidden()
        .task {
            if access == .notDetermined {
                access = await CameraAccess.request()
            }
        }
    }

    /// 暗色遮罩 + 中间透明的圆角取景框 + 上方的说明。
    private var viewfinder: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width - 96, 280)
            let frame = CGRect(x: (proxy.size.width - side) / 2, y: (proxy.size.height - side) / 2 - 24,
                               width: side, height: side)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: proxy.size))
                    path.addRoundedRect(in: frame, cornerSize: CGSize(width: 28, height: 28), style: .continuous)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))

                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.9), lineWidth: 3)
                    .frame(width: side, height: side)
                    .position(x: frame.midX, y: frame.midY)

                VStack(spacing: 6) {
                    Text("扫描面板后台的二维码")
                        .font(.system(size: 20, weight: .bold))
                    Text("在面板后台打开插件“Komari App 扫码绑定”的“绑定 App”页面")
                        .font(Typo.secondaryBody)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 32)
                .frame(width: proxy.size.width)
                .position(x: proxy.size.width / 2, y: frame.minY - 56)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func unavailable(title: String, message: String, action: (String, () -> Void)?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera")
                .font(.system(size: 40))
                .foregroundStyle(.white.opacity(0.7))
            Text(title)
                .font(.system(size: 20, weight: .bold))
            Text(message)
                .font(Typo.secondaryBody)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .padding(.top, 8)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 40)
    }
}

/// 相机页上的圆形玻璃按钮。
private struct GlassCircleButton: View {
    var systemImage: String
    var label: String
    var size: CGFloat = 44
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .floatingGlass(in: Circle())
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

enum CameraAccess: Equatable {
    case authorized, notDetermined, denied, unavailable

    static var current: CameraAccess {
        guard AVCaptureDevice.default(for: .video) != nil else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func request() async -> CameraAccess {
        await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
    }

    static var hasTorch: Bool {
        AVCaptureDevice.default(for: .video)?.hasTorch ?? false
    }
}

/// 相机画面，认出第一个二维码就停。
private struct CameraPreview: UIViewControllerRepresentable {
    var torchOn: Bool
    var onScan: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onScan = onScan
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {
        controller.onScan = onScan
        controller.setTorch(torchOn)
    }
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScan: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "komari.scanner")
    private var preview: AVCaptureVideoPreviewLayer?
    private var didScan = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input)
        else { return }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let session = self.session
        queue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = self.session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch,
              (device.torchMode == .on) != on,
              (try? device.lockForConfiguration()) != nil
        else { return }
        device.torchMode = on ? .on : .off
        device.unlockForConfiguration()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !didScan,
              let code = objects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first?.stringValue
        else { return }
        didScan = true
        let session = self.session
        queue.async { session.stopRunning() }
        onScan?(code)
    }
}

// MARK: - 添加中 / 成功 / 失败

/// 扫到绑定二维码（或者从系统相机打开链接）以后：领取会话、保存面板，告诉用户结果。
struct PairingView: View {
    let link: PairingLink
    var onFinish: () -> Void = {}

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .working
    @State private var attempt = 0

    enum Phase: Equatable {
        case working
        case done(String)
        case failed(String)
    }

    private var displayName: String {
        let name = (link.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "Komari" ? KomariAddress.display(link.url) : name
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            symbol
                .frame(height: 72)
                .padding(.bottom, 20)
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(Typo.secondaryBody)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 24)
            button
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .presentationDetents([.height(380)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(phase == .working)
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: phase)
        .task(id: attempt) { await pair() }
    }

    @ViewBuilder
    private var symbol: some View {
        switch phase {
        case .working:
            ProgressView()
                .controlSize(.large)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.white, Palette.success)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 52))
                .foregroundStyle(Palette.warning)
                .transition(.opacity)
        }
    }

    private var title: String {
        switch phase {
        case .working: return "正在添加“\(displayName)”"
        case .done(let name): return "已添加“\(name)”"
        case .failed: return "没能添加"
        }
    }

    private var message: String {
        switch phase {
        case .working: return KomariAddress.display(link.url)
        case .done: return "已经登录，可以查看和管理服务器了。以后在面板后台的“绑定 App”页面可以解绑这台手机。"
        case .failed(let reason): return reason
        }
    }

    @ViewBuilder
    private var button: some View {
        switch phase {
        case .working:
            Button("完成") {}
                .buttonStyle(PrimaryButtonStyle(isWorking: true))
                .disabled(true)
        case .done:
            Button("完成") {
                dismiss()
                onFinish()
            }
            .buttonStyle(PrimaryButtonStyle())
        case .failed:
            Button("重试") { attempt += 1 }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func pair() async {
        phase = .working
        do {
            let instance = try await app.pair(with: link)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            phase = .done(instance.name)
        } catch is CancellationError {
            return
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        if app.isDemo { LaunchOptions.signalReady() }
    }
}
