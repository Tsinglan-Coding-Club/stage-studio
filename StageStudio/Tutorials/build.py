#!/usr/bin/env python3
"""使用 Python 标准库生成可直接用 file:// 打开的独立双语网站。"""
import argparse
import html
import json
import re
import shutil
import sys
from pathlib import Path

sys.dont_write_bytecode = True
from catalog import GROUPS, FIGURES, SCREENSHOT_REQUESTS, ALIASES

# 与打包、交付核验和速查页共用 Info.plist 版本来源。
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Tools"))
from release_version import read_versions
VERSION, _ = read_versions()

ROOT = Path(__file__).resolve().parent
ART = ROOT.parent / "Resources" / "Artwork"
SLUGS = [slug for _, _, _, names in GROUPS for slug in names.split()]
OWNER = {slug: key for key, _, _, names in GROUPS for slug in names.split()}
ESC = html.escape
GLYPHS = {
    "search": '<circle cx="10.5" cy="10.5" r="7.5"/><path d="m16 16 5 5"/>',
    "language": '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c5 4 5 14 0 18-5-4-5-14 0-18Z"/>',
    "down": '<path d="m6 9 6 6 6-6"/>',
    "right": '<path d="m9 6 6 6-6 6"/>',
    "prev": '<path d="M20 12H4m7-7-7 7 7 7"/>',
    "next": '<path d="M4 12h16m-7-7 7 7-7 7"/>',
    "close": '<path d="m6 6 12 12M18 6 6 18"/>',
    "list": '<path d="M8 5h13M8 12h13M8 19h13M3 5h.2M3 12h.2M3 19h.2"/>',
    "print": '<path d="M6 9V3h12v6M6 17H3V9h18v8h-3M7 14h10v7H7zM17 12h1"/>',
    "zoom": '<circle cx="10.5" cy="10.5" r="7.5"/><path d="m16 16 5 5M7 10.5h7m-3.5-3.5v7"/>',
    "start": '<path d="M3 5c4-1 6-.7 9 1 3-1.7 5-2 9-1v14c-4-1-6-.7-9 1-3-1.7-5-2-9-1ZM12 6v14"/>',
    "slides": '<rect x="3" y="4" width="18" height="14" rx="2"/><path d="M8 21h8M6 14l4-4 3 3 2-2 3 3"/><circle cx="15.8" cy="7.7" r="1"/>',
    "media": '<path d="M3 10v4m4-8v12m5-15v18m5-14v10m4-7v4"/>',
    "motion": '<path d="M5 17c-2-11 15-1 14-11m-5 1 5-4 2 6"/><circle cx="5" cy="19" r="2"/>',
    "game": '<path d="M8 6h8c3 0 4 2 5 8s-2 7-5 3l-1-1H9l-1 1c-3 4-6 3-5-3S5 6 8 6ZM6 11h4M8 9v4m7-1h.2M17 10h.2"/>',
    "score": '<path d="M9 17V6l11-3v12M9 9l11-3"/><ellipse cx="6" cy="18" rx="3" ry="2.4"/><ellipse cx="17" cy="16" rx="3" ry="2.4"/>',
    "cues": '<rect x="2" y="4" width="20" height="16" rx="2"/><path d="M6 12h4m4 0h4M6 16h12"/>',
    "rehearse": '<circle cx="12" cy="12" r="9"/><path d="m10 8 6 4-6 4z"/>',
    "show": '<path d="M2 4h20M4 4v12h16V4m-8 12v5m-5 0 5-5 5 5M9 8l-2 2 2 2m6-4 2 2-2 2"/>',
    "care": '<path d="M4 4h13l4 4v12H4ZM8 4v6h8V4M8 20v-6h9v6"/>',
    "up": '<path d="M12 20V4m-7 7 7-7 7 7"/>',
    "tip": '<circle cx="12" cy="12" r="9"/><path d="M12 11v5m0-9v.5"/>',
    "camera": '<path d="M4 8h3l2-2h6l2 2h3a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2Z"/><circle cx="12" cy="13.5" r="3.5"/>',
}
def icon(name):
    return ('<svg class="symbol" aria-hidden="true" viewBox="0 0 24 24" fill="none" '
            'stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round">'
            + GLYPHS[name] + '</svg>')

def require(value, message):
    if not value:
        raise ValueError(message)

def inline(s):
    spans = []
    for i, part in enumerate(re.split(r'(\*\*[^*]+?\*\*|`[^`]+`)', s)):
        if not i % 2:
            require('**' not in part and '`' not in part, '未配对标记 ' + part)
            spans.append(ESC(part))
        elif part.startswith('**'):
            spans.append('<strong>' + inline(part[2:-2]) + '</strong>')
        else:
            value = part[1:-1]
            tag = 'kbd' if (len(value) <= 5 and not value.startswith(('.', '/'))) or value in ('.', 'Shift', 'Delete', 'Return', 'Escape', 'Space') else 'code'
            spans.append(f'<{tag}>{ESC(value)}</{tag}>')
    return ''.join(spans)

def read_lesson(slug, language):
    src = ROOT / "lessons" / f"{slug}.{language}.md"
    source = src.read_text(encoding="utf-8").strip()
    lines = [row.strip() for row in source.splitlines() if row.strip()]
    require(lines[0].startswith('# ') and len([a for a in lines if a.startswith('# ')]) == 1,
            f'{src} 需要一个一级标题')
    require(not lines[1].startswith('#') and lines[2].startswith('## '), f'{src} 缺少导语或小标题')
    title = lines[0][2:]
    sections = []
    current_list = None
    step = 0
    for row in lines[2:]+['']:
        match = re.match(r'^(\d+)\. (.+)$', row)
        tag = 'ol' if match else 'ul' if row.startswith('- ') else None
        if current_list and current_list != tag:
            sections[-1][1].append(f'</{current_list}>')
        if tag and tag != current_list:
            sections[-1][1].append(f'<{tag}>')
            step = 0
        current_list = tag
        if row.startswith('## '):
            sections.append((row[3:], []))
        elif tag:
            step += 1
            if match:
                require(int(match.group(1)) == step, f'{src} 编号不连续 {row}')
            sections[-1][1].append('<li>' + inline(match.group(2) if match else row[2:]) + '</li>')
        elif row.startswith('> '):
            sections[-1][1].append('<aside class="tip">' + icon("tip") + '<p>' + inline(row[2:]) + '</p></aside>')
        elif row:
            require(not row.startswith('#'), f'{src} 不支持该标题层级')
            sections[-1][1].append('<p>' + inline(row) + '</p>')
    require(2 <= len(sections) <= 6 and all(body for _,body in sections), f'{src} 章节缺失')
    plain = re.sub(r'\s+', ' ', re.sub(r'[#`*>]', '', source))
    return (title, inline(lines[1]), sections, plain)

class Site:
    def __init__(self, destination, language, lessons):
        self.english = language == 'en'
        self.language = language
        self.prefix = '../' if self.english else ''
        self.other = '../' if self.english else 'en/'
        self.out = destination / ('en' if self.english else '')
        self.out.mkdir(parents=True, exist_ok=True)
        self.groups = {k: (self.l(zh,en), slugs.split()) for k,zh,en,slugs in GROUPS}
        self.lessons = lessons[language]
        self.other_lessons = lessons['zh' if self.english else 'en']
        self.section_media = {}
        bound = set()
        for slugs, key, zh, en in FIGURES:
            file = language + '-' + key.replace('/', '-') + '.webp'
            src = ROOT / 'images' / file
            require(src.is_file() and src.stat().st_size > 512, "找不到网站配图 " + str(src))
            shutil.copyfile(src, destination / 'assets' / file)
            for slug in slugs.split():
                require(slug in self.lessons and (slug, 1, key) not in bound, f'请检查插图绑定 {slug}')
                bound.add((slug, 1, key))
                self.section_media.setdefault((slug, 1), []).append(("image", file, self.l(zh, en)))
        for item in SCREENSHOT_REQUESTS:
            key = item["id"]
            section = item.get("section", 1)
            file = language + '-' + key.replace('/', '-') + '.webp'
            src = ROOT / 'images' / file
            has_webp = src.is_file() and src.stat().st_size > 512
            if has_webp:
                shutil.copyfile(src, destination / 'assets' / file)
            caption = self.l(item["zh"], item["en"])
            scene = self.l(item["scene_zh"], item["scene_en"])
            steps = self.l(item["steps_zh"], item["steps_en"])
            for slug in item["slugs"].split():
                require(slug in self.lessons and 1 <= section <= len(self.lessons[slug][2]), f'请检查占位插图章节 {slug} #{section}')
                require((slug, section, key) not in bound, f'重复绑定插图 {slug} {key}')
                bound.add((slug, section, key))
                entry = ("image", file, caption) if has_webp else ("placeholder", file, caption, scene, steps)
                self.section_media.setdefault((slug, section), []).append(entry)

    def l(self, chinese, english):
        return english if self.english else chinese

    def head(self, slug, title, intro):
        l = self.l
        base = self.prefix + 'assets/'
        home = slug == 'index'
        doc = ESC(re.sub('<[^>]+>', '', html.unescape(intro)))
        edition = l("Stage Studio 使用教程","Stage Studio Tutorials")
        aria = l('主导航','Main navigation')
        search = l("搜索教程", "Search tutorials")
        language = l("English", "简体中文")
        nav = ''
        for name, href, text in [('index', 'index.html#catalog', l('全部教程','All tutorials')),
                                 ('shortcuts','shortcuts.html',l('快捷键','Shortcuts')),
                                 ('troubleshoot','troubleshoot.html',l('问题排查','Troubleshooting'))]:
            current = ' aria-current="page"' if name == slug else ''
            nav += f'<a href="{href}"{current}>{text}</a>'
        shortcut = (f'<button class="search-button js" type="button" data-search aria-label="{search}">'
                    f'{icon("search")}<span>{search}</span><kbd>⌘ K</kbd></button>')
        return f"""<!doctype html>
<html lang="{l("zh-Hans", "en")}" id="top">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>{ESC(title)} · {edition}</title>
<meta name="description" content="{doc}">
<meta name="color-scheme" content="light dark">
<meta name="referrer" content="no-referrer">
<link rel="icon" href="{base}icon.svg" type="image/svg+xml">
<link rel="alternate" hreflang="{l('en', 'zh-Hans')}" href="{self.other}{slug}.html">
<link rel="stylesheet" href="{base}style.css">
<script src="{base}search-{self.language}.js" defer></script>
<script src="{base}site.js" defer></script>
</head>
<body class="{'home' if home else 'lesson'}">
<a class="skip" href="#main">{l("跳到正文","Skip to content")}</a>
<header class="masthead"><div class="wrap topbar">
<a class="brand" href="index.html"><img src="{base}icon.svg" width="42" height="42" alt=""><b>Stage Studio</b><span>{l("使用教程","Tutorials")}</span></a>
<nav aria-label="{aria}">{nav}</nav>
{shortcut}
<a class="language" hreflang="{l('en','zh-Hans')}" lang="{l('en','zh-Hans')}" href="{self.other}{slug}.html">{icon("language")}{language}</a>
</div></header>"""

    def footer(self):
        l = self.l
        search = l('搜索教程','Search tutorials')
        close = l('关闭','Close')
        return f"""<footer><div class="wrap footer-line"><span>{l(f"Stage Studio {VERSION} · 使用教程",f"Stage Studio {VERSION} · Tutorials")}</span>
<a href="#top">{l("回到顶部","Back to top")}{icon('up')}</a></div></footer>
<dialog id="finder" aria-label="{search}">
<div class="search-bar">{icon('search')}<input type="search" aria-label="{search}" placeholder="{l('输入功能名、操作步骤或快捷键','Search features, steps or shortcuts')}" autocomplete="off" spellcheck="false" id="query" role="combobox" aria-expanded="true" aria-controls="results" aria-autocomplete="list">
<button type="button" class="square" data-close aria-label="{close}">{icon("close")}</button></div>
<p id="matches" aria-live="polite"></p><div id="results" role="listbox" aria-label="{l('搜索结果','Search results')}"></div>
<div class="search-footer"><span><kbd>↑</kbd><kbd>↓</kbd> {l("选择","Select")}</span><span><kbd>↩</kbd> {l("打开","Open")}</span><span><kbd>Esc</kbd> {close}</span></div>
</dialog>
<dialog id="viewer" aria-label="{l("界面大图","Screenshot viewer")}"><button type="button" class="square" data-close aria-label="{close}">{icon("close")}</button><div class="zoom-area"><img alt=""></div></dialog>
</body></html>
"""

    def side(self, slug):
        l = self.l
        links = []
        home = slug == 'index'
        for key,(group, slugs) in self.groups.items():
            active = slug in slugs
            attr = ' aria-current="location"' if active else ''
            href = f'#g-{key}' if home else f'index.html#g-{key}'
            links.append(f'<a class="group-link" href="{href}"{attr}>{icon(key)}<span>{ESC(group)}</span><small>{len(slugs)}</small></a>')
            if active:
                links.append('<div class="siblings">')
                for item in slugs:
                    state = ' aria-current="page"' if item == slug else ''
                    links.append(f'<a{state} href="{item}.html">{ESC(self.lessons[item][0])}</a>')
                links.append('</div>')
        title = l("教程目录", "Contents")
        return f"""<aside class="directory"><details open class="toc"><summary>{icon('list')}{title}<span>{len(SLUGS)}</span>{icon("down")}</summary>
<nav aria-label="{title}">{''.join(links)}</nav></details></aside>"""

    def index(self):
        l = self.l
        hero_title = l('从第一张幻灯片<span>到开演</span>','From first slide to showtime')
        text = l("从新建演出开始，学习页面设计、互动游戏、写谱、排练与放映。","Learn to design slides, score games, rehearse and run your show.")
        title = l("功能目录","All tutorials")
        pieces = [self.head("index", title, text)]
        hot = ''.join(f'<a href="{slug}.html">{label}</a>' for slug,label in [
            ('first-show',l('快速入门','Quick start')),('score',l('写拍掌谱','Clap score')),
            ('documents',l('多文稿','Multiple files')),('displays',l('观众屏','Displays'))])
        pieces.append(f"""<main class="wrap" id="main">
<section class="hero">
<div class="art" aria-hidden="true"><img src="{'../' if self.english else ''}assets/spark-note.svg" alt=""></div>
<div class="hero-content">
<div class="eyebrow"><i></i>{l(f"Stage Studio {VERSION}  ·  Mac 版",f"Stage Studio {VERSION}   ·   FOR MAC")}</div>
<h1>{hero_title}</h1>
<button type="button" class="hero-search js" data-search>{icon('search')}<span>{l("搜索功能、操作步骤或快捷键","Search features, steps or shortcuts")}</span><kbd>⌘ K</kbd></button>
<noscript><a href="#catalog">{l("浏览全部教程 ↓", "Browse all tutorials ↓")}</a></noscript>
<div class="quick">{hot}</div>
</div></section><div class="layout" id="catalog">{self.side('index')}<div class="groups">""")
        for key,(group, slugs) in self.groups.items():
            pieces.append(f'<section class="group" id="g-{key}"><h2>{ESC(group)}</h2><ul class="entries">')
            for slug in slugs:
                name,intro,_,_ = self.lessons[slug]
                pieces.append(f'<li><a href="{slug}.html"><h3>{ESC(name)}{icon("next")}</h3><p>{intro}</p></a></li>')
            pieces.append('</ul></section>')
        pieces.append('</div></div></main>')
        pieces.append(self.footer())
        (self.out/'index.html').write_text('\n'.join(pieces),encoding="utf-8")

    def article(self, slug):
        l = self.l
        title,intro,sections,_ = self.lessons[slug]
        group = OWNER[slug]
        prevnext = []
        idx = SLUGS.index(slug)
        for j, cls, label in [(idx-1,'prev',l("上一篇","Previous")), (idx+1,'next',l("下一篇","Next"))]:
            if not 0 <= j < len(SLUGS):
                continue
            related = SLUGS[j]
            prevnext.append(f'<a class="{cls}" href="{related}.html"><small>{icon(cls)}{label}</small><span>{ESC(self.lessons[related][0])}</span></a>')
        headings = ''
        bits = []
        for i,(name,body) in enumerate(sections, start=1):
            headings += f'<a href="#s{i}">{ESC(name)}</a>'
            bits.append(f'<section id="s{i}"><h2>{ESC(name)}</h2>{"".join(body)}</section>')
            for media in self.section_media.get((slug, i), []):
                if media[0] == "image":
                    _, file, caption = media
                    src = self.prefix + 'assets/' + file
                    image_label = l('查看大图', 'View larger image')
                    bits.append(f"""<figure><a href="{src}" class="shot" aria-label="{image_label} · {ESC(caption)}"><img src="{src}" alt="{ESC(caption)}" decoding="async"><span>{icon("zoom")}</span></a><figcaption>{ESC(caption)}</figcaption></figure>""")
                else:
                    _, file, caption, scene, steps = media
                    badge = l("待补充界面截图", "Screenshot Needed")
                    scene_label = l("画面重点：", "Expected view: ")
                    steps_label = l("截图步骤：", "How to capture: ")
                    bits.append(f"""<figure class="shot-placeholder" data-shot="{ESC(file)}"><div class="placeholder-frame"><div class="placeholder-head"><span class="placeholder-badge">{icon("camera")}{badge}</span><code>{ESC(file)}</code></div><p class="placeholder-scene"><strong>{scene_label}</strong>{ESC(scene)}</p><p class="placeholder-steps"><strong>{steps_label}</strong>{ESC(steps)}</p></div><figcaption>{ESC(caption)}</figcaption></figure>""")
        related = {
            "first-show":["documents", "clap-templates", "score", "rehearsal"],
            "sparks":["magic-move", "triggers", "blackout", "monitors"],
            "documents":["draft-tabs", "save", "recovery"],
            "draft-tabs":["documents","draft-recovery","versions","recovery"],
            "recovery":["draft-recovery","versions","save"],
            "draft-recovery":["draft-tabs","score-text","speaker-notes","recovery"],
            "commands":["help","shortcuts","documents"],
            "help":["commands","shortcuts","rhythm-grid","notation"],
            "score-text":["cross-bar","draft-recovery","score"],
            "cross-bar":["score","score-text","loop-practice"],
            "notation":["melody-onsets","parts","score"],
            "melody-onsets":["notation","phrases","cross-bar"],
            "replace-track":["beat-analysis","tempo","loops","difficulty"],
            "crop":["resize","object-geometry","layers"],
            "shortcuts":["commands", "score", "presentation"],
            "theme":["language", "dock"],
            "resize":["shapes","crop","object-geometry","multi-select"],
            "game-slide":["clap-templates","my-templates","slide-style"],
            "clap-templates":["slide-style","my-templates","game-export"],
            "slide-style":["clap-templates","my-templates","game-objects"],
            "score":["cross-bar","rhythm-grid","notation","score-text","loop-practice"],
            "rhythm-grid":["score","score-text","parts"],
            "tempo":["beat-analysis","calibration"],
            "preview":["rehearsal", "joining","loop-practice"],
            "blackout":["monitors","fallback","manual"],
            "monitors":["displays", "blackout", "performance"],
            "presentation":["preflight","displays","monitors"],
            "troubleshoot":["draft-tabs", "resize", "joining", "controllers", "fallback","repair","recovery"],
        }
        if slug in related:
            links = ''.join(f'<a href="{x}.html">{ESC(self.lessons[x][0])}{icon("next")}</a>' for x in related[slug])
            bits.append(f'<aside class="related"><h2>{l("相关教程","Related tutorials")}</h2>{links}</aside>')
        crumb = l('全部教程','All tutorials')
        content = self.head(slug,title,intro) + f"""
<main id="main" class="wrap layout">{self.side(slug)}
<article>
<div class="crumbs"><a href="index.html#catalog">{crumb}</a>{icon("right")}<a href="index.html#g-{group}">{ESC(self.groups[group][0])}</a></div>
<h1>{ESC(title)}</h1><p class="lead">{intro}</p>
{''.join(bits)}
<nav class="paging" aria-label="{l("更多教程","More tutorials")}">{''.join(prevnext)}</nav>
</article>
<aside class="page-headings"><h2>{l("本文内容","On this page")}</h2>
<nav aria-label="{l("本文内容","On this page")}">{headings}</nav>
<button type="button" data-print class="js">{icon("print")}{l("打印本篇","Print article")}</button></aside>
</main>""" + self.footer()
        (self.out / (slug+'.html')).write_text(content,encoding="utf-8")

    def build(self):
        self.index()
        records = []
        for slug in SLUGS:
            self.article(slug)
            title, _, _, body = self.lessons[slug]
            records.append([slug,title,self.groups[OWNER[slug]][0],body,
                            self.other_lessons[slug][0]+' '+ALIASES.get(slug,'')])
        # 用本地脚本加载索引，避免 file:// 下 fetch 和模块脚本的跨源限制。
        js = 'window.MUXU_LESSONS=' + json.dumps(records, ensure_ascii=False, separators=(',',':')).replace('<','\\u003c') + ';\n'
        (self.out / (self.prefix+'assets/search-'+self.language+'.js')).write_text(js,encoding="utf-8")

def build(out):
    require(not out.exists() or (out.is_dir() and not any(out.iterdir())), f'请选空目录，保留现有内容 {out}')
    require(len(set(SLUGS)) == len(SLUGS) and all(re.fullmatch('[a-z0-9-]+',x) for x in SLUGS), "文章编号不唯一或格式不正确")
    require(set(ALIASES) <= set(SLUGS), "有未登记的搜索别名")
    expected = {f'{s}.{lang}.md' for lang in ('zh','en') for s in SLUGS}
    actual = {p.name for p in (ROOT/'lessons').glob('*.md')}
    require(actual == expected, f'文章未配对或未登记 {actual ^ expected}')
    lessons = {lng: {row:read_lesson(row,lng) for row in SLUGS} for lng in ('zh','en')}
    assets = out/'assets'
    assets.mkdir(parents=True)
    for name in ('style.css','site.js'):
        shutil.copyfile(ROOT/name, assets/name)
    for name in ('icon.svg','spark-sky.svg','spark-note.svg','spark-star.svg'):
        shutil.copyfile(ART/name,assets/name)
    for language in lessons:
        Site(out,language,lessons).build()
    print(f'教程网站 · {len(SLUGS)} 个双语主题 · {len(GROUPS)} 组 · {len(list(assets.glob("*.webp")))} 张真实界面图')

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    build(parser.parse_args().output.resolve())
