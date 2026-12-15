import Foundation
import Observation
import UIKit
import KomariKit

/// 检查 GitHub 上有没有新版。回到前台时查一次，6 小时内不重复查；设置页可以手动查。
@Observable
@MainActor
final class UpdateModel {
    enum State: Equatable {
        case idle, checking, upToDate, failed
    }

    private(set) var state: State = .idle
    /// 比当前装的新的版本；没有就是 nil。
    private(set) var available: AppRelease?

    @ObservationIgnored private let isDemo: Bool
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let lastCheckKey = "update.lastCheck.v1"
    /// 查到的新版存起来：6 小时内重开 App 不再查，提示也不能丢。
    private static let availableKey = "update.available.v1"
    private static let interval: TimeInterval = 6 * 60 * 60

    init(isDemo: Bool) {
        self.isDemo = isDemo
        if isDemo {
            // 截图里看得到“有新版本”那一行
            available = AppRelease(version: "1.0.0", build: 99,
                                   ipaURL: AppRelease.sourceURL, pageURL: AppRelease.sourceURL)
        } else if let data = defaults.data(forKey: Self.availableKey),
                  let saved = try? JSONDecoder().decode(AppRelease.self, from: data),
                  saved.isNewer(than: Self.currentVersion, build: Self.currentBuild) {
            // 已经装上这一版的话就不算新版了
            available = saved
        }
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var currentBuild: Int? {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String).flatMap(Int.init)
    }

    /// 回到前台时调用：离上次查不到 6 小时就跳过。
    func checkIfDue() async {
        guard !isDemo else { return }
        let last = defaults.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > Self.interval else { return }
        await check()
    }

    func check() async {
        guard !isDemo, state != .checking else { return }
        state = .checking
        do {
            let latest = try await AppRelease.latest()
            defaults.set(Date(), forKey: Self.lastCheckKey)
            if let latest, latest.isNewer(than: Self.currentVersion, build: Self.currentBuild) {
                available = latest
                state = .idle
            } else {
                available = nil
                state = .upToDate
            }
            defaults.set(available.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.availableKey)
        } catch is CancellationError {
            // 页面退出、任务被取消不算检查失败
            state = .idle
        } catch let error as URLError where error.code == .cancelled {
            state = .idle
        } catch {
            state = .failed
        }
    }

    /// 手机上装了的自签工具（按 SideStore、AltStore 的顺序）。
    var installedStores: [SideloadStore] {
        SideloadStore.allCases.filter { store in
            URL(string: "\(store.scheme)://").map { UIApplication.shared.canOpenURL($0) } ?? false
        }
    }
}
