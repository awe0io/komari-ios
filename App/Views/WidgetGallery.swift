import SwiftUI

/// 演示模式截图用：把桌面和锁屏小组件画出来检查样子。
struct WidgetGallery: View {
    private let snapshot = PanelSnapshot.preview

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(spacing: 20) {
                    tile(SmallStatusView(snapshot: snapshot), width: 170, height: 170)
                    VStack(spacing: 12) {
                        CircularStatusView(snapshot: snapshot)
                            .frame(width: 72, height: 72)
                            .background(.ultraThinMaterial, in: Circle())
                        RectangularStatusView(snapshot: snapshot)
                            .padding(10)
                            .frame(width: 170, height: 72)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark)
                }
                tile(MediumStatusView(snapshot: snapshot), width: 364, height: 170)
                tile(LargeStatusView(snapshot: snapshot), width: 364, height: 382)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .background(
            LinearGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.55), Color(red: 0.45, green: 0.25, blue: 0.5)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private func tile(_ content: some View, width: CGFloat, height: CGFloat) -> some View {
        content
            .padding(16)
            .frame(width: width, height: height)
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
