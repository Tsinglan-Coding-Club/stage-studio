import AppKit

/// 校验菜单的落点，不实际唤起用户的浏览器。真正的发行目录还会跑一次全站检查。
@MainActor func runTutorialRouteTests() throws {
    let root = URL(fileURLWithPath: "/测试/Stage Studio/资源", isDirectory: true)
    let sources = URL(fileURLWithPath: "StageStudio/Tutorials/lessons", isDirectory: true)
    for english in [false, true] {
        let language = english ? "en" : "zh"
        let site = english ? "Tutorials/en" : "Tutorials"
        let home = StudioTutorials.home(english: english, root: root)
        try expect(home.path == root.path + "/" + site + "/index.html", "双语教程目录 · " + site)
        for topic in StudioTutorials.Topic.allCases {
            let url = StudioTutorials.article(topic, english: english, root: root)
            let source = sources.appendingPathComponent(topic.rawValue + "." + language + ".md")
            try expect(url.path == root.path + "/" + site + "/" + topic.rawValue + ".html" &&
                       FileManager.default.isReadableFile(atPath: source.path), "本地功能教程有对应文章 · " + source.lastPathComponent)
        }
    }
    let editor = try EditorStore.blank()
    let snapshot = editor.project
    let examples: [(EditorSheet, StudioTutorials.Topic)] = [
        (.captions, .subtitles), (.mixer, .mixer), (.gameEditor, .score), (.motionPath, .path),
        (.preferences, .displays), (.beatAnalysis, .beats), (.settlement, .outcomes),
        (.resources, .assets), (.replaceMusic, .track), (.workspaceLayouts, .layouts),
        (.transitionGallery, .transitions), (.transitionBatch, .transitionBatch),
        (.difficulties, .difficulty), (.masters, .masters), (.check, .preflight),
        (.versionHistory, .versions), (.findReplace, .find), (.commands, .commands),
        (.agentCollaboration, .aiMCP), (.agentProposal, .aiMCP)
    ]
    for (item, expected) in examples {
        editor.activeSheet = item
        try expect(StudioTutorials.current(in: editor) == expected, "制作面板教程映射 · " + item.rawValue)
    }
    editor.activeSheet = nil
    editor.libraryMode = false
    try expect(StudioTutorials.current(in: editor) == .slideLibrary, "页面库入口")
    editor.libraryMode = true
    try expect(StudioTutorials.current(in: editor) == .templates, "游戏模板入口")
    editor.libraryMode = nil
    editor.welcome = .startup
    try expect(StudioTutorials.current(in: editor) == .welcome && editor.project == snapshot && !editor.dirty,
               "欢迎页教程和查询操作均不进入文稿")
}
