// 使用独立的非持久 WebKit 会话，在隐藏窗口检查本机发行目录。不播放声音或切换前台窗口。
import AppKit
import WebKit

private struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ message: String) { description = message }
}

@main struct OfflineCheck {
    @MainActor static func main() async {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure("请传入完整的 Stage Studio 发行目录") }
            let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL
            _ = NSApplication.shared
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.mediaTypesRequiringUserActionForPlayback = .all
            let frame = NSRect(x: 0, y: 0, width: 1300, height: 850)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = WKWebView(frame: frame, configuration: config)
            window.contentView = view
            defer { view.stopLoading(); window.contentView = nil; window.close() }
            func check(_ condition: Bool, _ description: String) throws {
                if !condition { throw Failure(description) }
            }
            func evaluate(_ expression: String) async throws -> Any? {
                // 返回简单类型，避免 WebKit 尝试将 DOM 对象传回 Swift。
                try await view.evaluateJavaScript("(() => { " + expression + " })() ?? false")
            }
            func waitFor(_ expression: String, _ description: String) async throws {
                for _ in 0..<200 {
                    if (try? await evaluate("return Boolean(" + expression + ")")) as? Bool == true { return }
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
                throw Failure("等待失败 · " + description)
            }
            func load(_ relative: String) async throws {
                let url = folder.appendingPathComponent(relative)
                try check(FileManager.default.fileExists(atPath: url.path), "找不到 " + relative)
                view.loadFileURL(url, allowingReadAccessTo: folder)
                for _ in 0..<250 {
                    if !view.isLoading && view.url?.path == url.path {
                        try await waitFor("document.readyState==='complete'", relative)
                        return
                    }
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
                throw Failure("无法载入 " + relative)
            }
            func setWidth(_ width: Int) async throws {
                window.setContentSize(NSSize(width: width, height: 810))
                window.contentView?.layoutSubtreeIfNeeded()
                try await waitFor("innerWidth === \(width) && document.documentElement.scrollWidth <= innerWidth + 1",
                                  "检查视口宽度 \(width)")
            }
            try await load("排练速查.html")
            let count = try await evaluate("return document.querySelectorAll('#list a').length") as? Int ?? 0
            try check(count == 38, "速查页目录数不符")
            for en in [false, true] {
                if en { _ = try await evaluate("document.querySelector('#locale').click()") }
                let language = en ? "en" : "zh-Hans"
                try await waitFor("document.documentElement.lang==='\(language)'", "切换速查语言")
                let tutorial = en ? "教程网站/en/index.html" : "教程网站/index.html"
                try await waitFor("document.getElementById('learn').getAttribute('href')==='\(tutorial)'", "速查页的教程入口")
                var movies = 0
                for i in 0..<count {
                    _ = try await evaluate("document.querySelectorAll('#list a')[\(i)].click()")
                    try await waitFor("document.querySelectorAll('#list a')[\(i)].hasAttribute('aria-current') && document.querySelector('#how').textContent.length>10 && document.querySelector('#hint').textContent.length>10",
                                      "速查页 \(language) 第 \(i + 1) 项")
                    if try await evaluate("return !document.getElementById('movie').hidden") as? Bool == true {
                        movies += 1
                        try await waitFor("movie.muted && movie.paused && !movie.error && movie.readyState>=1 && movie.videoWidth>0 && movie.duration>1", "影片元数据 \(i)")
                        if i == 1 {
                            _ = try await evaluate("document.querySelectorAll('#chapters button')[3].click()")
                            try await waitFor("Math.abs(movie.currentTime-32)<0.05 && movie.paused", "第 32 秒定位")
                        }
                    } else {
                        try await waitFor("shot.complete && shot.naturalWidth>0 && shot.src===original.href && shot.alt===document.querySelector('#title').textContent", "静帧 \(i)")
                    }
                }
                try check(movies == 3, "速查页影片数不符")
                try await waitFor("document.querySelector('#next').disabled", "末项按钮")
                for width in [320, 390, 768, 1024, 1280, 1300] { try await setWidth(width) }
            }
            print("WebKit · 中英文各 \(count) 项 · 35 张静帧 · 3 部影片 · 静音及 32 秒定位 · 6 档宽度")
            let website = folder.appendingPathComponent("教程网站")
            let articles = try FileManager.default.contentsOfDirectory(atPath: website.path)
                .filter { $0.hasSuffix(".html") && $0 != "index.html" }.count
            try check(articles >= 100, "缺少教程文章")
            for (prefix, query) in [("", "写谱"), ("en/", "MuseScore")] {
                try await load("教程网站/" + prefix + "index.html")
                try await waitFor("document.documentElement.classList.contains('enhanced') && document.querySelectorAll('.entries a').length===\(articles)", "教程首页和全文索引")
                _ = try await evaluate("document.querySelector('.hero-search').click();const input=document.querySelector('#query');input.value='\(query)';input.dispatchEvent(new Event('input'))")
                try await waitFor("document.querySelector('#results a[aria-selected=true]')?.getAttribute('href')==='score.html'", "查找记谱")
                _ = try await evaluate("document.querySelector('#results a').click()")
                try await waitFor("location.pathname.endsWith('/score.html') && document.querySelector('.shot img')?.naturalWidth>0 && document.documentElement.classList.contains('enhanced')", "记谱文章")
                _ = try await evaluate("document.querySelector('.shot').click()")
                try await waitFor("document.querySelector('#viewer').open && document.querySelector('#viewer img').naturalWidth>0", "查看大图")
                _ = try await evaluate("document.querySelector('#viewer').close()")
                for width in [320, 390, 768, 1024, 1280, 1300] { try await setWidth(width) }
            }
            try check(!window.isVisible, "检查期间窗口不应显示")
            print("WebKit · 双语搜索、记谱图文与放大、6 档宽度通过 · 窗口全程隐藏")
        } catch {
            fputs("离线阅读检查失败 · \(error)\n", stderr)
            exit(1)
        }
    }
}
