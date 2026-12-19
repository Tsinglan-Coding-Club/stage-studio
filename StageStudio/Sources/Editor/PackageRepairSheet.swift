import AppKit

@MainActor
enum PackageRepairSheet {
    static func open(_ url: URL, into store: PackageStore) throws -> (project: StageProject, repaired: Bool)? {
        do { return (try store.open(url), false) }
        catch var repair as PackageRepair {
            let references = AssetReferences(repair.project)
            var status = ""
            while !repair.remaining.isEmpty {
                let pending = repair.remaining
                let alert = NSAlert()
                alert.messageText = L("“\(url.lastPathComponent)”有 \(pending.count) 项素材待找回", "Restore missing or damaged assets in “\(url.lastPathComponent)” (\(pending.count) remaining)")
                alert.informativeText = status + L("选择原素材或包含备份的文件夹。文件改过名字也可按 SHA-256 匹配。全部找回后打开独立副本，原工程保持不变。", "Choose an original file or a folder with backups. SHA-256 checksums identify renamed files. Once all assets are restored, \(StudioProduct.name) opens a copy and leaves the original intact.")
                let scroll = NSTextView.scrollableTextView()
                scroll.frame = NSRect(x: 0, y: 0, width: 490, height: 190)
                if let text = scroll.documentView as? NSTextView {
                    text.setAccessibilityLabel(L("待找回的素材与使用位置", "Assets to restore and their references"))
                    text.isEditable = false
                    text.font = .systemFont(ofSize: 12)
                    text.textContainerInset = NSSize(width: 6, height: 6)
                    text.string = pending.map { issue in
                        let asset = issue.asset
                        let uses = references[asset.id].map(\.summary)
                        return ([issue.summary, "SHA-256  " + asset.sha256] + uses).joined(separator: "\n")
                    }.joined(separator: "\n\n")
                }
                alert.accessoryView = scroll
                alert.addButton(withTitle: L("选择文件…", "Choose File…"))
                alert.addButton(withTitle: L("搜索文件夹…", "Search Folder…"))
                alert.addButton(withTitle: L("取消", "Cancel")).keyEquivalent = "\u{1b}"
                let choice = alert.runModal()
                guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return nil }
                let folder = choice == .alertSecondButtonReturn
                let panel = NSOpenPanel()
                panel.title = folder ? L("搜索备份文件夹及子目录", "Search Backup Folder and Subfolders") : L("选择一份原素材", "Choose an Original File")
                panel.prompt = folder ? L("搜索", "Search") : L("选择", "Choose")
                panel.canChooseFiles = !folder
                panel.canChooseDirectories = folder
                panel.treatsFilePackagesAsDirectories = true
                panel.resolvesAliases = false
                guard panel.runModal() == .OK, let source = panel.url else { continue }
                do {
                    guard let result = try search(source, for: repair) else { continue }
                    let found = pending.count - result.remaining.count
                    status = found > 0 ? L("本次已找回 \(found) 项。\n", "Recovered \(found) in this search.\n") : L("没有匹配的可读文件，请换一个位置。\n", "No readable files matched. Try a different location.\n")
                    repair = result
                } catch { status = error.localizedDescription + "\n" }
            }
            return (try store.open(url, repairing: repair), true)
        }
    }

    @MainActor private final class SearchResult {
        var value: Result<PackageRepair, Error>?
    }

    /// 在模态面板的运行循环接收结果，扫描大目录期间仍可中止。
    private static func search(_ source: URL, for repair: PackageRepair) throws -> PackageRepair? {
        let alert = NSAlert()
        alert.messageText = L("正在核对“\(source.lastPathComponent)”的文件内容…", "Checking “\(source.lastPathComponent)”…")
        alert.addButton(withTitle: L("停止查找", "Stop Searching")).keyEquivalent = "\u{1b}"
        let bar = NSProgressIndicator(frame: .init(x: 0, y: 0, width: 310, height: 16))
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        alert.accessoryView = bar
        let progress = Progress(totalUnitCount: -1)
        let outcome = SearchResult()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try repair.searching(source, progress: progress) }
            RunLoop.main.perform(inModes: [.modalPanel]) {
                MainActor.assumeIsolated {
                    guard !progress.isCancelled else { return }
                    outcome.value = result
                    NSApp.stopModal()
                }
            }
        }
        alert.runModal()
        progress.cancel()
        return try outcome.value?.get()
    }
}
