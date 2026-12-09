import Foundation
import Observation
import KomariKit

/// 网页后台里“照声明生成”的设置表单，App 里画成原生表单：插件设置、通知渠道的地址和密钥。
///
/// 改了就存：停顿 0.8 秒整份提交，离开页面时补交。必填项空着时先不提交，页面上标出来。
/// 提交失败退回上一次存好的值，用顶部提示说明。
@Observable
@MainActor
final class ManagedConfigModel {
    enum Source: Hashable {
        case plugin(String)
        case channel(String)
    }

    let source: Source
    let admin: AdminModel

    private(set) var config: ManagedConfig?
    private(set) var loadError: KomariError?
    private(set) var isSaving = false
    /// 最近一次存好的时间，页脚写“已保存”
    private(set) var savedAt: Date?
    var toast: String?

    @ObservationIgnored private var saved: ManagedConfig?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var queue: Task<Void, Never>?

    init(source: Source, admin: AdminModel) {
        self.source = source
        self.admin = admin
    }

    var isDemo: Bool { admin.isDemo }

    var hasUnsavedChanges: Bool {
        guard let config, let saved else { return false }
        return config.payload != saved.payload
    }

    // MARK: - 读取

    func load() async {
        if isDemo {
            config = config ?? DemoData.managedConfig(for: source)
            saved = config
            return
        }
        do {
            let api = await admin.dashboard.authorizedClient()
            let loaded: ManagedConfig
            switch source {
            case .plugin(let short): loaded = try await api.pluginConfiguration(short)
            case .channel(let id): loaded = try await api.channelConfiguration(id)
            }
            // 正在改的时候不拿面板上的旧值盖掉
            if !hasUnsavedChanges { config = loaded }
            saved = loaded
            loadError = nil
        } catch is CancellationError {
            return
        } catch {
            loadError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    // MARK: - 修改

    func value(_ item: ManagedConfigItem) -> JSONValue {
        config?.value(item) ?? item.fallback
    }

    func set(_ item: ManagedConfigItem, _ value: JSONValue) {
        guard var config, !item.key.isEmpty, config.value(item) != value else { return }
        config.values[item.key] = value
        self.config = config
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            self?.commit()
        }
    }

    /// 离开页面时调用：还没提交的改动马上提交。
    func flush() {
        debounce?.cancel()
        commit()
    }

    private func commit() {
        guard let config, config.missingRequired.isEmpty, hasUnsavedChanges else { return }
        let previous = saved
        saved = config
        guard !isDemo else {
            savedAt = Date()
            return
        }
        let payload = config.payload
        let source = source
        let earlier = queue
        queue = Task { [weak self] in
            await earlier?.value
            guard let self else { return }
            self.isSaving = true
            defer { self.isSaving = false }
            do {
                let api = await self.admin.dashboard.authorizedClient()
                switch source {
                case .plugin(let short): try await api.setPluginConfiguration(short, values: payload)
                case .channel(let id): try await api.setChannelConfiguration(id, values: payload)
                }
                self.savedAt = Date()
            } catch {
                // 只在这次提交的还是当前内容时才退回，后面又改了的就不动
                if self.config?.payload == payload, let previous {
                    self.config = previous
                }
                self.saved = previous
                self.toast = "没能保存设置：\(AdminModel.message(error))"
            }
        }
    }
}
