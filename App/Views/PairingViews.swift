import SwiftUI
import AVFoundation
import UIKit
import KomariKit

// MARK: - 扫码

/// 全屏的扫码页：相机画面 + 中间的取景框。认出二维码就回调一次。
///
/// 左右对称：顶部左边关闭、右边手电筒，标题居中；取景框居中；底部一张玻璃提示卡。
struct QRScannerView: View {
    /// 演示模式截图用：模拟器没有相机，用一张暗色渐变代替画面。
    var demo = false
    var onScan: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var access = CameraAccess.current
    @State private var torchOn = false
    @State private var found = false
    /// 扫到后等取景框变绿再回调；用户这时点了关闭就取消，不再打开绑定页
    @State private var scanCallback: Task<Void, Never>?

    private let hasTorch = CameraAccess.hasTorch
    private var showsTorch: Bool { demo || (access == .authorized && hasTorch) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch demo ? CameraAccess.authorized : access {
            case .authorized where demo:
                LinearGradient(colors: [Color(white: 0.32), Color(white: 0.12)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                ScannerMask(found: found)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            case .authorized:
                CameraPreview { value in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    // 先让取景框变绿、收一下，看清“扫到了”，再关掉相机页
                    withMotion(Motion.spring) { found = true }
                    scanCallback?.cancel()
                    scanCallback = Task {
                        try? await Task.sleep(for: .seconds(0.35))
                        guard !Task.isCancelled else { return }
                        onScan(value)
                    }
                }
                .ignoresSafeArea()
                ScannerMask(found: found)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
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

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if access == .authorized || demo {
                    hintCard
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            if !demo, access == .notDetermined {
                access = await CameraAccess.request()
            }
        }
        .onDisappear {
            scanCallback?.cancel()
            if torchOn { CameraAccess.setTorch(false) }
        }
    }

    /// 关闭 · 标题 · 手电筒，两边按钮同样大小，标题正中。
    private var topBar: some View {
        HStack {
            ScannerGlassButton(systemImage: "xmark", label: "关闭") { dismiss() }
            Spacer(minLength: 8)
            Text("扫码添加")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            ScannerGlassButton(systemImage: torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                               label: torchOn ? "关闭手电筒" : "打开手电筒", isOn: torchOn) {
                torchOn.toggle()
                CameraAccess.setTorch(torchOn)
            }
            .opacity(showsTorch ? 1 : 0)
            .disabled(!showsTorch)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var hintCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "qrcode")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 3) {
                Text("将二维码放入框内")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text("在面板后台打开插件“Komari App 扫码绑定”的“绑定 App”页面，5 分钟内有效")
                    .font(Typo.secondaryBody)
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .floatingGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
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

/// 暗色遮罩，中间挖出取景框，四个角画圆角括号。取景框在整屏正中。
private struct ScannerMask: View {
    var found = false

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width - 120, 300)
            let frame = CGRect(x: (proxy.size.width - side) / 2, y: (proxy.size.height - side) / 2,
                               width: side, height: side)
            ZStack {
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: proxy.size))
                    path.addRoundedRect(in: frame, cornerSize: CGSize(width: 29, height: 29), style: .continuous)
                }
                .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))

                ViewfinderCorners(radius: 32, length: 44)
                    .stroke(found ? Palette.success : .white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .frame(width: side + 6, height: side + 6)
                    .scaleEffect(found && !Motion.reduceMotion ? 0.94 : 1)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
    }
}

/// 取景框的四个圆角括号。
private struct ViewfinderCorners: Shape {
    var radius: CGFloat
    var length: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = radius, l = length
        // 左上
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        // 右上
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        // 右下
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        // 左下
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return path
    }
}

/// 相机页上的圆形玻璃按钮。iOS 26 用系统的玻璃按钮样式（自带点按反馈），低版本退回一层材质。
private struct ScannerGlassButton: View {
    var systemImage: String
    var label: String
    var isOn = false
    var action: () -> Void

    var body: some View {
        let icon = Image(systemName: systemImage)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(isOn ? Palette.accent : Color.white)
            .frame(width: 38, height: 38)
            .contentShape(Circle())
        Group {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                Button(action: action) { icon }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
            } else {
                Button(action: action) { icon.padding(5).background(.ultraThinMaterial, in: Circle()) }
                    .buttonStyle(.plain)
            }
            #else
            Button(action: action) { icon.padding(5).background(.ultraThinMaterial, in: Circle()) }
                .buttonStyle(.plain)
            #endif
        }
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

    /// 直接开关手电筒，不依赖 SwiftUI 刷新相机视图。
    static func setTorch(_ on: Bool) {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch,
              (try? device.lockForConfiguration()) != nil
        else { return }
        if on {
            try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
        } else {
            device.torchMode = .off
        }
        device.unlockForConfiguration()
    }
}

/// 相机画面，认出第一个二维码就停。
private struct CameraPreview: UIViewControllerRepresentable {
    var onScan: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onScan = onScan
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {
        controller.onScan = onScan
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
        updateRotation()
    }

    /// 预览画面跟着界面方向转：iPad、横屏时不然会歪 90°。
    private func updateRotation() {
        guard let connection = preview?.connection,
              let orientation = view.window?.windowScene?.interfaceOrientation else { return }
        let angle: CGFloat
        switch orientation {
        case .landscapeLeft: angle = 180
        case .landscapeRight: angle = 0
        case .portraitUpsideDown: angle = 270
        default: angle = 90
        }
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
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
/// 从外部打开的链接（`confirm`）先停在确认这一步：链接谁都能做，不能一点开就把面板加进来。
struct PairingView: View {
    let link: PairingLink
    var onFinish: () -> Void = {}
    /// 绑定一成功就回调（不等点“完成”：用户也可能直接下拉关掉）
    var onPaired: (Instance) -> Void = { _ in }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase
    @State private var attempt = 0

    init(link: PairingLink, confirm: Bool = false, onFinish: @escaping () -> Void = {},
         onPaired: @escaping (Instance) -> Void = { _ in }) {
        self.link = link
        self.onFinish = onFinish
        self.onPaired = onPaired
        _phase = State(initialValue: confirm ? .confirming : .working)
    }

    enum Phase: Equatable {
        case confirming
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
        .presentationDetents([.height(phase == .confirming ? 430 : 380)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(phase == .working)
        .motion(Motion.spring, value: phase)
        .task(id: attempt) {
            guard phase != .confirming else { return }
            await pair()
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch phase {
        case .confirming:
            Image(systemName: "qrcode")
                .font(.system(size: 52))
                .foregroundStyle(Palette.accent)
        case .working:
            ProgressView()
                .controlSize(.large)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.white, Palette.success)
                .transition(.pop)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 52))
                .foregroundStyle(Palette.danger)
                .transition(.opacity)
        }
    }

    private var title: String {
        switch phase {
        case .confirming: return "添加“\(displayName)”？"
        case .working: return "正在添加“\(displayName)”"
        case .done(let name): return "已添加“\(name)”"
        case .failed: return "没能添加"
        }
    }

    private var message: String {
        switch phase {
        case .confirming:
            var lines = [link.url.absoluteString]
            if link.url.scheme?.lowercased() == "http" {
                lines.append("这个地址没有加密（http），密码和会话会明文传输。")
            }
            if app.hasPanel(at: link.url) {
                lines.append("这个面板已经添加过，确认后改用扫码登录。")
            } else {
                lines.append("确认是你自己的面板再添加。")
            }
            return lines.joined(separator: "\n")
        case .working: return KomariAddress.display(link.url)
        case .done: return "已经登录，可以查看和管理服务器了。以后在面板后台的“绑定 App”页面可以解绑这台手机。"
        case .failed(let reason): return reason
        }
    }

    @ViewBuilder
    private var button: some View {
        switch phase {
        case .confirming:
            VStack(spacing: 12) {
                Button("添加") {
                    phase = .working
                    attempt += 1
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
            }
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
            onPaired(instance)
        } catch is CancellationError {
            return
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        if app.isDemo { LaunchOptions.signalReady() }
    }
}
