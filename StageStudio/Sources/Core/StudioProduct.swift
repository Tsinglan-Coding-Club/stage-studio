import Foundation

/// 产品名在所有界面语言中相同。原有文稿类型、偏好键和包标识继续有效。
enum StudioProduct {
    static let name = "Stage Studio"
    static var guideTitle: String { name + L(" 操作指南", " User Guide") }

    enum Folder: String, CaseIterable {
        case templates = "模板"
        case versions = "版本"
        case recovery = "恢复"
        case logs = "放映记录"

        /// 每类资料独立选择目录。旧版已有的库原地沿用，不自动搬动文稿或恢复锁。
        func url(in support: URL) -> URL {
            let current = support.appendingPathComponent(StudioProduct.name, isDirectory: true)
                .appendingPathComponent(rawValue, isDirectory: true)
            let legacy = support.appendingPathComponent("幕序", isDirectory: true)
                .appendingPathComponent(rawValue, isDirectory: true)
            let fm = FileManager.default
            var isDirectory: ObjCBool = false
            if !fm.fileExists(atPath: current.path),
               fm.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return legacy
            }
            return current
        }
    }
}
