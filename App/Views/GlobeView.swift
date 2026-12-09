import SwiftUI
import simd

/// 首页概览里的点阵地球：陆地是一颗颗小点，有服务器的国家打一个标记（在线蓝、离线红）。
/// 慢慢自转，手指拖动可以转着看；开了“减弱动态效果”就不自转。
struct GlobeView: View {
    struct Marker: Hashable {
        var code: String
        var flag: String
        var online: Int
        var total: Int
    }

    var markers: [Marker]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// 自转从这个时刻算起；拖动时为 nil，地球停在手指下面。
    @State private var spinStart: Date? = Date()
    @State private var yaw: Double?
    @State private var pitch: Double?
    @State private var dragBase: (yaw: Double, pitch: Double)?

    /// 每秒转 0.12 弧度，一圈大约 50 秒。
    private static let spinSpeed = 0.12
    private static let pitchLimit = 0.65

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || spinStart == nil)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, yaw: currentYaw(at: timeline.date), pitch: currentPitch)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Circle())
        .gesture(drag)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("服务器分布")
        .accessibilityValue(accessibilityText)
    }

    // MARK: 角度

    /// 默认朝向：所有服务器的平均位置转到正面。
    private var homeAngles: (yaw: Double, pitch: Double) {
        let points = markers.compactMap { GlobeGeometry.coordinate($0.code) }.map { GlobeGeometry.point(lat: $0.0, lon: $0.1) }
        guard !points.isEmpty else { return (GlobeGeometry.yaw(centering: 105), 0.3) }
        let sum = points.reduce(SIMD3<Double>.zero, +)
        let lat = atan2(sum.y, (sum.x * sum.x + sum.z * sum.z).squareRoot()) * 180 / .pi
        let lon = atan2(-sum.z, sum.x) * 180 / .pi
        return (GlobeGeometry.yaw(centering: lon), min(max(lat * .pi / 180, 0), Self.pitchLimit))
    }

    private func currentYaw(at date: Date) -> Double {
        let base = yaw ?? homeAngles.yaw
        guard let spinStart, !reduceMotion else { return base }
        return base - date.timeIntervalSince(spinStart) * Self.spinSpeed
    }

    private var currentPitch: Double { pitch ?? homeAngles.pitch }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragBase == nil {
                    // 把自转转过的角度收进来，再停下自转
                    dragBase = (currentYaw(at: Date()), currentPitch)
                    spinStart = nil
                }
                guard let base = dragBase else { return }
                let radius = 80.0
                yaw = base.yaw - value.translation.width / radius
                pitch = min(max(base.pitch + value.translation.height / radius, -Self.pitchLimit), Self.pitchLimit)
            }
            .onEnded { _ in
                dragBase = nil
                spinStart = Date()
            }
    }

    // MARK: 绘制

    private func draw(in context: inout GraphicsContext, size: CGSize, yaw: Double, pitch: Double) {
        let radius = min(size.width, size.height) / 2 - 1
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let rotation = GlobeGeometry.rotation(yaw: yaw, pitch: pitch)
        let dark = colorScheme == .dark

        // 球体底色和轮廓
        let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(disc, with: .color(Palette.accent.opacity(dark ? 0.10 : 0.05)))
        context.stroke(disc, with: .color(Palette.accent.opacity(dark ? 0.28 : 0.18)), lineWidth: 1)

        // 陆地：按朝向分三层，越靠边越淡
        let dot = max(radius / 90, 0.7)
        var layers = [Path(), Path(), Path()]
        for point in GlobeGeometry.land {
            let p = rotation * point
            guard p.z > 0 else { continue }
            let x = center.x + p.x * radius
            let y = center.y - p.y * radius
            let layer = p.z > 0.6 ? 0 : p.z > 0.3 ? 1 : 2
            layers[layer].addEllipse(in: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2))
        }
        let landColor = dark ? Color.white : Palette.accent
        for (index, path) in layers.enumerated() {
            let opacity = dark ? [0.62, 0.38, 0.16][index] : [0.55, 0.32, 0.14][index]
            context.fill(path, with: .color(landColor.opacity(opacity)))
        }

        // 服务器标记：正面才画，靠边时变淡
        for marker in markers {
            guard let coordinate = GlobeGeometry.coordinate(marker.code) else { continue }
            let p = rotation * GlobeGeometry.point(lat: coordinate.0, lon: coordinate.1)
            guard p.z > 0 else { continue }
            let fade = min(p.z / 0.25, 1)
            let x = center.x + p.x * radius
            let y = center.y - p.y * radius
            let color = marker.online == marker.total ? Palette.accent : Palette.danger
            let halo = dot * 6
            context.fill(
                Path(ellipseIn: CGRect(x: x - halo, y: y - halo, width: halo * 2, height: halo * 2)),
                with: .color(color.opacity(0.22 * fade))
            )
            let core = dot * 3
            context.fill(
                Path(ellipseIn: CGRect(x: x - core, y: y - core, width: core * 2, height: core * 2)),
                with: .color(color.opacity(fade))
            )
            if fade > 0.6, !marker.flag.isEmpty {
                context.opacity = fade
                context.draw(Text(marker.flag).font(.system(size: 13)), at: CGPoint(x: x + halo + 2, y: y - halo), anchor: .leading)
                context.opacity = 1
            }
        }
    }

    private var accessibilityText: String {
        let names = markers.map { marker in
            marker.total > 1 ? "\(marker.flag) \(marker.total) 台" : marker.flag
        }
        return names.isEmpty ? "没有可显示位置的服务器" : names.joined(separator: "，")
    }
}

/// 地球的几何：陆地点、国家坐标、旋转。
enum GlobeGeometry {
    /// 陆地上的采样点（单位向量）。y 朝北，正面朝 +z。
    static let land: [SIMD3<Double>] = {
        guard let bits = Data(base64Encoded: GlobeData.landBits) else { return [] }
        let count = GlobeData.sampleCount
        let golden = Double.pi * (3 - 5.0.squareRoot())
        var points: [SIMD3<Double>] = []
        points.reserveCapacity(3000)
        for i in 0..<count where bits[i / 8] >> (i % 8) & 1 == 1 {
            let y = 1 - (Double(i) + 0.5) * 2 / Double(count)
            let r = (1 - y * y).squareRoot()
            let a = Double(i) * golden
            points.append(SIMD3(cos(a) * r, y, sin(a) * r))
        }
        return points
    }()

    /// 经纬度（度）→ 单位向量，和生成脚本用同一套公式。
    static func point(lat: Double, lon: Double) -> SIMD3<Double> {
        let la = lat * .pi / 180
        let lo = lon * .pi / 180
        return SIMD3(cos(la) * cos(lo), sin(la), -cos(la) * sin(lo))
    }

    /// 让某条经线转到正面的偏航角。
    static func yaw(centering lon: Double) -> Double {
        lon * .pi / 180 + .pi / 2
    }

    /// 先绕竖轴转 yaw，再前后倾 pitch（正数时北边朝向自己）。
    static func rotation(yaw: Double, pitch: Double) -> simd_double3x3 {
        let cy = cos(yaw), sy = sin(yaw)
        let cp = cos(pitch), sp = sin(pitch)
        let turn = simd_double3x3(rows: [
            SIMD3(cy, 0, -sy),
            SIMD3(0, 1, 0),
            SIMD3(sy, 0, cy),
        ])
        let tilt = simd_double3x3(rows: [
            SIMD3(1, 0, 0),
            SIMD3(0, cp, -sp),
            SIMD3(0, sp, cp),
        ])
        return tilt * turn
    }

    /// 服务器的地区（国旗 emoji 或两位国家代码）→ 国家代码。
    static func countryCode(_ region: String?) -> String? {
        guard let region = region?.trimmingCharacters(in: .whitespaces), !region.isEmpty else { return nil }
        let scalars = region.unicodeScalars.filter { (0x1F1E6...0x1F1FF).contains($0.value) }
        if scalars.count == 2 {
            let code = String(String.UnicodeScalarView(scalars.compactMap { Unicode.Scalar($0.value - 0x1F1E6 + 65) }))
            return GlobeData.countries[code] != nil ? code : nil
        }
        let upper = region.uppercased()
        return upper.count == 2 && GlobeData.countries[upper] != nil ? upper : nil
    }

    static func coordinate(_ code: String) -> (Double, Double)? {
        GlobeData.countries[code]
    }

    /// 国家代码 → 国旗 emoji。
    static func flag(_ code: String) -> String {
        String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) }))
    }
}
