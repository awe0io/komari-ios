import Foundation

/// 下载到本机的文件（面板备份、远程服务器上的文件、网页后台导出的东西）都放在临时目录的
/// `downloads` 下，一次一个子文件夹。备份里有所有 agent token，远程文件可能是私钥：
/// 预览、分享关掉就删（`discard`），App 启动时把上次剩下的清掉（`clearAll`）。
public enum Downloads {
    public static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("downloads", isDirectory: true)
    }

    /// 新建一个子文件夹，返回里面放这个文件的路径。名字是面板给的，不可信：
    /// 只取最后一段，去掉控制字符，空名和 `.`、`..` 换成 `fallback`，保证跑不出这个文件夹。
    public static func destination(for name: String, fallback: String = "download") throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(safeName(name, fallback: fallback), isDirectory: false)
        guard url.standardizedFileURL.deletingLastPathComponent().path == folder.standardizedFileURL.path else {
            throw KomariError.transport("文件名不合法")
        }
        return url
    }

    /// 能放心拼进路径的文件名。
    public static func safeName(_ name: String, fallback: String = "download") -> String {
        if let cleaned = clean(name) { return cleaned }
        return clean(fallback) ?? "download"
    }

    private static func clean(_ name: String) -> String? {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let scalars = last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return nil }
        return cleaned
    }

    /// 删掉一次下载（连同它的子文件夹）。不在 `downloads` 下的不动。
    public static func discard(_ url: URL?) {
        guard let url else { return }
        let folder = url.standardizedFileURL.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().path == root.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// 清掉所有下载。App 启动时调。
    public static func clearAll() {
        try? FileManager.default.removeItem(at: root)
        // 旧版本放在这里
        try? FileManager.default.removeItem(
            at: FileManager.default.temporaryDirectory.appendingPathComponent("web-downloads", isDirectory: true))
    }
}
