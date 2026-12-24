import AppKit
import Foundation

#if !STUDIO_TEST
@main enum StudioMain {
    @MainActor static func main() {
        do {
            var args = CommandLine.arguments
            StudioLanguage.current = StudioLanguage.preferred(defaults: .standard, arguments: args)
            if let index = args.firstIndex(of: "--lang"), args.indices.contains(index + 1) {
                args.removeSubrange(index...(index + 1))
            }
            if args.count == 3 && args[1] == "--examples" {
                try exportExamples(URL(fileURLWithPath: args[2], isDirectory: true))
                return
            }
            if args.count == 3 && args[1] == "--check" {
                let editor = try EditorStore.blank()
                try editor.open(URL(fileURLWithPath: args[2]))
                let concerns = PlaybackPlan.concerns(in: editor.project, assets: editor.assets)
                let show = editor.project
                let counts = L("\(show.acts.count) 幕 · \(show.pages.count) 页 · \(show.assets.count) 份依赖",
                               "Acts: \(show.acts.count) · Slides: \(show.pages.count) · Assets: \(show.assets.count)")
                print(show.title + " · " + counts)
                for concern in concerns { print(concern) }
                if !concerns.isEmpty { exit(2) }
                return
            }
            if args.count == 2 && args[1] == "--mcp" {
                let app = NSApplication.shared
                app.setActivationPolicy(.prohibited)
                AgentMCPServer().runStdio()
                return
            }
            if args.contains("--check") || args.contains("--examples") || args.contains("--mcp") {
                fputs("StageStudio [--lang zh|en] --check FILE | --examples DIRECTORY | --mcp\n", stderr)
                exit(64)
            }
            let application = NSApplication.shared
            let initial: EditorStore
            let files = args.dropFirst().filter { $0.lowercased().hasSuffix(".stageshow") || $0.lowercased().hasSuffix(".stagegame") }
            if !files.isEmpty {
                initial = try EditorStore.blank()
                initial.welcome = .startup
            } else if RecentProjects(defaults: .standard, legacyURLs: NSDocumentController.shared.recentDocumentURLs).showsOnLaunch {
                initial = try EditorStore.blank()
                initial.welcome = .startup
            } else {
                do { initial = try EditorStore.example(english: StudioLanguage.isEnglish) }
                catch {
                    initial = try EditorStore.blank()
                    initial.issue = L("示例读取失败，已打开空白工程。\n", "Could not open the sample. A blank show is ready.\n") + error.localizedDescription
                }
            }
            let delegate = StudioApplication(initial, additionalFiles: files.map { URL(fileURLWithPath: $0) })
            application.delegate = delegate
            withExtendedLifetime(delegate) { application.run() }
        } catch {
            fputs(L("\(StudioProduct.name) 启动失败：\(error.localizedDescription)\n", "\(StudioProduct.name) could not start. \(error.localizedDescription)\n"), stderr)
            if CommandLine.arguments.count <= 1 { NSAlert(error: error).runModal() }
            exit(1)
        }
    }
    private static func exportExamples(_ output: URL) throws {
        let language = StudioLanguage.current
        defer { StudioLanguage.current = language }
        let pairs = [
            ("主音归来.stageshow", "节奏火锅.stagegame", "星火合奏.stageshow"),
            ("The Return of the Tonic.stageshow", "Hot Pot Rhythm.stagegame", "Sparks in Concert.stageshow")
        ]
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        // 在创建任一示例之前检查六个目标，保护使用者已编辑的文档。
        for name in pairs.flatMap({ [$0.0, $0.1, $0.2] }) {
            guard !FileManager.default.fileExists(atPath: output.appendingPathComponent(name).path) else {
                throw StudioError.invalid(L("目标目录已有示例，请使用空目录。", "The destination already contains samples. Choose an empty folder."))
            }
        }
        for (index, names) in pairs.enumerated() {
            StudioLanguage.current = index == 0 ? .chinese : .english
            let editor = try EditorStore.example(english: index == 1)
            let stage = output.appendingPathComponent(names.0)
            let game = output.appendingPathComponent(names.1)
            try editor.save(to: stage)
            guard let gamePage = editor.project.pages.first(where: { $0.game != nil }) else {
                throw StudioError.invalid(L("缺少示例游戏。", "The sample game is missing."))
            }
            editor.selectPage(gamePage.id)
            try editor.exportGame(to: game)
            try editor.open(stage)
            try editor.open(game)
            try editor.newSparksShow(english: index == 1)
            let sparks = output.appendingPathComponent(names.2)
            try editor.save(to: sparks)
            try editor.open(sparks)
        }
        StudioLanguage.current = language
        print(L("中英文示例已写入并重开：", "Chinese and English samples saved and reopened in ") + output.path)
    }
}
#endif
