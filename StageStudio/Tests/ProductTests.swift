import Foundation

/// 只在测试目录模拟升级，不创建或移动用户的文稿。
func runProductTests() throws {
    let files = FileManager.default
    let support = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? files.removeItem(at: support) }
    try expect(StudioProduct.name == "Stage Studio", "两种语言只用一个产品名")

    for folder in StudioProduct.Folder.allCases {
        let current = support.appendingPathComponent("Stage Studio/" + folder.rawValue, isDirectory: true)
        let legacy = support.appendingPathComponent("幕序/" + folder.rawValue, isDirectory: true)
        try expect(folder.url(in: support) == current, "新装使用英文产品目录 · \(folder)")
        try expect(!files.fileExists(atPath: current.path), "查找位置不创建空库")
        try files.createDirectory(at: legacy, withIntermediateDirectories: true)
        let marker = legacy.appendingPathComponent("fixture")
        try Data("original".utf8).write(to: marker)
        try expect(folder.url(in: support) == legacy, "升级后沿用原库 · \(folder)")
        try files.createDirectory(at: current, withIntermediateDirectories: true)
        try expect(folder.url(in: support) == current, "两处均有目录时优先使用新库 · \(folder)")
        try expect(try Data(contentsOf: marker) == Data("original".utf8), "旧文件原地保留")
    }
}
