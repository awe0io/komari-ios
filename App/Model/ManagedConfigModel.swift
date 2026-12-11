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

    /// 已经提交（或正在提交）的内容，用来判断还有没有没交的改动
    @ObservationIgnored private var saved: ManagedConfig?
    /// 面板上确认存好的内容；提交失败退回它，而不是退回排在前面、还没确认的那次
    @ObservationIgnored private var confirmed: ManagedConfig?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var queue: Task<Void, Never>?
    /// 还没交完的提交数。有提交在路上时，读到的面板值可能是旧的，不拿来盖
    @ObservationIgnored private var inFlight = 0
    /// 每改一次加一，读取期间改过就不拿读到的值盖掉
    @ObservationIgnored private var edits = 0
    /// 每次提交的编号，只有最后一次提交失败才退回
    @ObservationIgnored private var generation = 0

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
            confirmed = config
            return
        }
        let editsBefore = edits
        do {
            let loaded = try await fetch(from: admin.dashboard.authorizedClient())
            loadError = nil
            // 有提交在路上，读到的可能是提交前的值，交给提交自己收尾
            guard inFlight == 0 else { return }
            confirmed = loaded
            // 正在改、或者读的时候改过，就不拿面板上的值盖掉
            if edits == editsBefore, !hasUnsavedChanges {
                config = loaded
                saved = loaded
            }
        } catch is CancellationError {
            return
        } catch {
            loadError = (error as? KomariError) ?? .transport(error.localizedDescription)
        }
    }

    private func fetch(from api: KomariClient) async throws -> ManagedConfig {
        switch source {
        case .plugin(let short): return try await api.pluginConfiguration(short)
        case .channel(let id): return try await api.channelConfiguration(id)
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
        edits += 1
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
        guard let config, config.isComplete, hasUnsavedChanges else { return }
        saved = config
        guard !isDemo else {
            confirmed = config
            savedAt = Date()
            return
        }
        let payload = config.payload
        let source = source
        let earlier = queue
        // 记下是哪个面板的：排队期间换了面板地址，就不把这份设置交给新地址
        let panel = admin.dashboard.instance.url
        generation += 1
        let number = generation
        inFlight += 1
        isSaving = true
        // 强引用 self：离开页面后设置页的模型就没人持有了，排着的提交也得交完
        queue = Task {
            await earlier?.value
            defer {
                self.inFlight -= 1
                self.isSaving = self.inFlight > 0
            }
            let api = await self.admin.dashboard.authorizedClient()
            guard api.baseURL == panel else { return }
            do {
                switch source {
                case .plugin(let short): try await api.setPluginConfiguration(short, values: payload)
                case .channel(let id): try await api.setChannelConfiguration(id, values: payload)
                }
                self.didSave(config)
            } catch {
                // 插件是先存再重启的：重启失败也报错，但设置其实已经存上了。再读一次确认
                if case .plugin = source,
                   let stored = try? await self.fetch(from: api), stored.payload == payload {
                    self.didSave(config)
                    self.toast = "设置已保存，但插件没能重新启动：\(AdminModel.message(error))"
                } else {
                    // 只有最后一次提交失败才退回；后面又交了的，等后面那次的结果
                    if number == self.generation {
                        if self.config?.payload == payload, let confirmed = self.confirmed {
                            self.config = confirmed
                        }
                        self.saved = self.confirmed
                    }
                    self.toast = "没能保存设置：\(AdminModel.message(error))"
                }
            }
            // 插件存完会重新启动，刷新一下状态
            if case .plugin = source { await self.admin.system.loadPlugins() }
        }
    }

    private func didSave(_ config: ManagedConfig) {
        confirmed = config
        savedAt = Date()
    }
}
