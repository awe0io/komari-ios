import SwiftUI
import simd

/// 首页概览里的“你的服务器星球”：陆地是一颗颗小点，每台服务器用你给它选的图标标在所在的国家，
/// 从主服务器往其他服务器连一道弧线。围着你的服务器来回轻轻摆动（不整圈转，免得它们转到背面），
/// 手指拖动可以转着看，点图标进入那台服务器。开了“减弱动态效果”就不摆动。
struct GlobeView: View {
    struct Marker: Identifiable, Hashable {
        var id: String
        var lat: Double
        var lon: Double
        var region: String?
        var style: ServerStyle?
        var online: Bool
    }

    var markers: [Marker]
    /// 弧线从这台服务器连出去（置顶的第一台，没有就是第一台在线的）。
    var hubID: String?
    var onSelect: (String) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// 切到别的标签、推入详情页、滚出屏幕时停帧：看不见还每秒重画 30 次，白白费电
    @State private var isVisible = false
    @Environment(\.colorScheme) private var colorScheme
    /// 摆动从这个时刻算起；拖动时为 nil，地球停在手指下面。
    @State private var spinStart: Date? = Date()
    @State private var yaw: Double?
    @State private var pitch: Double?
    @State private var dragBase: (yaw: Double, pitch: Double)?

    /// 左右各摆 0.25 弧度（约 14°），24 秒一个来回。
    private static let swayAmplitude = 0.25
    private static let swayPeriod = 24.0
    private static let pitchLimit = 0.65
    private static let iconSize: CGFloat = 20

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30,
                                paused: reduceMotion || spinStart == nil || !isVisible || scenePhase != .active)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, angles: angles(at: timeline.date))
            } symbols: {
                ForEach(markers) { marker in
                    MarkerIcon(marker: marker, size: Self.iconSize)
                        .tag(marker.id)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .contentShape(Circle())
        .gesture(drag)
        .onTapGesture(coordinateSpace: .local) { location in
            select(at: location)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("服务器分布")
        .accessibilityValue("\(markers.count) 台服务器，\(markers.filter { !$0.online }.count) 台离线")
    }

    // MARK: 角度

    /// 默认朝向：所有服务器的平均位置落在露出来的那块（球心偏左上一点）。
    private var homeAngles: (yaw: Double, pitch: Double) {
        let points = markers.map { GlobeGeometry.point(lat: $0.lat, lon: $0.lon) }
        guard !points.isEmpty else { return (GlobeGeometry.yaw(centering: 105), 0.35) }
        let sum = points.reduce(SIMD3<Double>.zero, +)
        let lat = atan2(sum.y, (sum.x * sum.x + sum.z * sum.z).squareRoot())
        let lon = atan2(-sum.z, sum.x) * 180 / .pi
        // 南半球的服务器（新西兰、智利）要往下倾，不然会落在卡片下边被裁掉
        return (GlobeGeometry.yaw(centering: lon + 16), min(max(lat - 0.23, -Self.pitchLimit), Self.pitchLimit))
    }

    private func angles(at date: Date) -> (yaw: Double, pitch: Double) {
        let home = homeAngles
        var currentYaw = yaw ?? home.yaw
        if let spinStart, !reduceMotion {
            currentYaw += Self.swayAmplitude * sin(date.timeIntervalSince(spinStart) * 2 * .pi / Self.swayPeriod)
        }
        return (currentYaw, pitch ?? home.pitch)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                if dragBase == nil {
                    // 把摆过的角度收进来，再停下摆动
                    dragBase = angles(at: Date())
                    spinStart = nil
                }
                guard let base = dragBase else { return }
                let radius = 110.0
                yaw = base.yaw - value.translation.width / radius
                pitch = min(max(base.pitch + value.translation.height / radius, -Self.pitchLimit), Self.pitchLimit)
            }
            .onEnded { _ in
                dragBase = nil
                spinStart = Date()
            }
    }

    // MARK: 点选

    private func select(at location: CGPoint) {
        // 视图是正方形，用它的边长算投影
        let side = lastSide
        guard side > 0 else { return }
        let projection = Projection(size: CGSize(width: side, height: side), angles: angles(at: Date()))
        let candidates = markers
            .compactMap { marker -> (id: String, distance: CGFloat, depth: Double)? in
                guard let p = projection.project(GlobeGeometry.point(lat: marker.lat, lon: marker.lon)), p.depth > 0.15 else { return nil }
                let distance = hypot(p.point.x - location.x, p.point.y - location.y)
                return distance < 26 ? (marker.id, distance, p.depth) : nil
            }
        // 点在图标（连光圈）上时选画在最上面的那个，和看到的一致；都没点中再选最近的
        let ring = Self.iconSize / 2 + 4
        let hit = candidates.filter { $0.distance <= ring }.max { $0.depth < $1.depth }
            ?? candidates.min { $0.distance < $1.distance }
        if let hit { onSelect(hit.id) }
    }

    /// Canvas 画的时候记下边长，点选时用。
    @State private var sideBox = SideBox()
    private var lastSide: CGFloat { sideBox.side }

    // MARK: 绘制

    private func draw(in context: inout GraphicsContext, size: CGSize, angles: (yaw: Double, pitch: Double)) {
        sideBox.side = min(size.width, size.height)
        let projection = Projection(size: size, angles: angles)
        let radius = projection.radius
        let center = projection.center
        let dark = colorScheme == .dark

        // 球体：迎光的左上方亮一些
        let disc = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(disc, with: .radialGradient(
            Gradient(colors: dark
                ? [Palette.accent.opacity(0.30), Palette.accent.opacity(0.08)]
                : [Palette.accent.opacity(0.12), Palette.accent.opacity(0.03)]),
            center: CGPoint(x: center.x - radius * 0.4, y: center.y - radius * 0.45),
            startRadius: 0,
            endRadius: radius * 1.5
        ))
        context.stroke(disc, with: .color(Palette.accent.opacity(dark ? 0.35 : 0.18)), lineWidth: 1)

        // 陆地：按光照分四层，背光和靠边的淡
        let light = simd_normalize(SIMD3<Double>(-0.45, 0.55, 0.7))
        let dot = max(radius / 110, 0.75)
        var layers = [Path(), Path(), Path(), Path()]
        for point in GlobeGeometry.land {
            let p = projection.rotation * point
            guard p.z > 0 else { continue }
            let lit = max(simd_dot(p, light), 0) * 0.7 + p.z * 0.3
            let layer = lit > 0.7 ? 0 : lit > 0.5 ? 1 : lit > 0.3 ? 2 : 3
            let x = center.x + p.x * radius
            let y = center.y - p.y * radius
            layers[layer].addEllipse(in: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2))
        }
        let landColor = dark ? Color.white : Palette.accent
        let opacities = dark ? [0.85, 0.6, 0.38, 0.18] : [0.75, 0.52, 0.32, 0.15]
        for (index, path) in layers.enumerated() {
            context.fill(path, with: .color(landColor.opacity(opacities[index])))
        }

        // 弧线：主服务器连到其他每一台
        if let hub = markers.first(where: { $0.id == hubID }) {
            let from = GlobeGeometry.point(lat: hub.lat, lon: hub.lon)
            for marker in markers where marker.id != hub.id {
                let to = GlobeGeometry.point(lat: marker.lat, lon: marker.lon)
                drawArc(from: from, to: to, online: marker.online && hub.online, projection: projection, in: &context)
            }
        }

        // 服务器图标：正面才画，转到边上时淡出；离线的套一圈红色
        let sorted = markers
            .compactMap { marker -> (Marker, Projection.Point)? in
                projection.project(GlobeGeometry.point(lat: marker.lat, lon: marker.lon)).map { (marker, $0) }
            }
            .filter { $0.1.depth > 0 }
            .sorted { $0.1.depth < $1.1.depth }
        for (marker, p) in sorted {
            let fade = min(p.depth / 0.3, 1)
            let ring = Self.iconSize / 2 + 4
            let ringRect = CGRect(x: p.point.x - ring, y: p.point.y - ring, width: ring * 2, height: ring * 2)
            context.fill(
                Path(ellipseIn: ringRect),
                with: .color((marker.online ? Palette.accent : Palette.danger).opacity((marker.online ? 0.18 : 0.35) * fade))
            )
            if let icon = context.resolveSymbol(id: marker.id) {
                var layer = context
                layer.opacity = fade * (marker.online ? 1 : 0.7)
                layer.draw(icon, at: p.point)
            }
        }
    }

    private func drawArc(from: SIMD3<Double>, to: SIMD3<Double>, online: Bool, projection: Projection, in context: inout GraphicsContext) {
        let angle = acos(min(max(simd_dot(from, to), -1), 1))
        guard angle > 0.01 else { return }
        let steps = 40
        var path = Path()
        var drawing = false
        for step in 0...steps {
            let t = Double(step) / Double(steps)
            // 球面插值，中间抬高一点
            let a = sin((1 - t) * angle) / sin(angle)
            let b = sin(t * angle) / sin(angle)
            let lift = 1 + 0.18 * min(angle, 1.6) * sin(.pi * t)
            let point = (from * a + to * b) * lift
            let p = projection.rotation * point
            // 在球后面、又没探出球的边缘时不画
            let hidden = p.z < 0 && (p.x * p.x + p.y * p.y) < 1
            let screen = CGPoint(x: projection.center.x + p.x * projection.radius, y: projection.center.y - p.y * projection.radius)
            if hidden {
                drawing = false
            } else if drawing {
                path.addLine(to: screen)
            } else {
                path.move(to: screen)
                drawing = true
            }
        }
        let color = online ? Palette.accent : Palette.danger
        context.stroke(path, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: online ? [] : [3, 3]))
    }
}

/// 点选时要用到 Canvas 的边长；放在引用类型里，画的时候改它不会触发重绘。
private final class SideBox {
    var side: CGFloat = 0
}

/// 地图上的一个标记：你给服务器选的图标，没选就是国旗（垫一块白底，转到哪里都看得清）。
private struct MarkerIcon: View {
    var marker: GlobeView.Marker
    var size: CGFloat

    var body: some View {
        if marker.style?.symbol != nil {
            ServerIcon(region: marker.region, style: marker.style, size: size)
                .saturation(marker.online ? 1 : 0)
        } else {
            Text(marker.region ?? "")
                .font(.system(size: size * 0.7))
                .frame(width: size, height: size)
                .background(Palette.surface, in: Circle())
                .saturation(marker.online ? 1 : 0)
        }
    }
}

/// 某个朝向下，球面上的点怎么投到屏幕上。
struct Projection {
    struct Point {
        var point: CGPoint
        /// 朝向自己的程度：1 是正中间，0 是边缘，负数在背面。
        var depth: Double
    }

    let rotation: simd_double3x3
    let center: CGPoint
    let radius: Double

    init(size: CGSize, angles: (yaw: Double, pitch: Double)) {
        rotation = GlobeGeometry.rotation(yaw: angles.yaw, pitch: angles.pitch)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        // 留出标记图标探出边缘的位置
        radius = min(size.width, size.height) / 2 - 2
    }

    func project(_ point: SIMD3<Double>) -> Point? {
        let p = rotation * point
        return Point(point: CGPoint(x: center.x + p.x * radius, y: center.y - p.y * radius), depth: p.z)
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

    /// 同一个国家有好几台时，绕着国家标注点错开（向日葵排法），不叠在一起。
    /// 260 点的地球上 1° 大约 2.2 点，图标 20 点宽，所以间隔按 10° 算；经度越靠两极越密，按纬度放宽。
    static func spread(_ coordinate: (Double, Double), index: Int) -> (Double, Double) {
        guard index > 0 else { return coordinate }
        let angle = Double(index) * 2.4
        let distance = 10 * Double(index).squareRoot()
        let lat = min(max(coordinate.0 + distance * sin(angle), -85), 85)
        let stretch = 1 / max(cos(coordinate.0 * .pi / 180), 0.3)
        return (lat, coordinate.1 + distance * cos(angle) * stretch)
    }
}
