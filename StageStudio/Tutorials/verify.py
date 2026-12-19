#!/usr/bin/env python3
"""检查文章、语言、插图、导航、全文索引和离线资源，既可验发行目录也可验应用内资源。"""
import argparse
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

sys.dont_write_bytecode = True
from build import ROOT, SLUGS, GROUPS, FIGURES, SCREENSHOT_REQUESTS, require, read_lesson

class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.path = path
        self.links, self.ids, self.images = [], set(), []
        self.placeholders = 0
        self.headlines = 0
        self.titles = 0
        self.lang = None
        self.alternate = None
        self.switch = None
        source = path.read_text(encoding="utf-8")
        require(re.search(r"<title>[^<]*Stage Studio[^<]*</title>", source), f"页面标题缺少产品名 {path}")
        require('<b>Stage Studio</b>' in source, f"导航品牌不一致 {path}")
        require(not re.search(r"幕序|\bMuxu\b", source), f"页面仍含旧产品名 {path}")
        self.feed(source)
        self.close()

    def handle_starttag(self, tag, attrs):
        data = dict(attrs)
        if tag == "html":
            self.lang = data.get("lang")
        if tag == "title":
            self.titles += 1
        if tag == "h1":
            self.headlines += 1
        if tag == "a" and "language" in data.get("class","").split():
            self.switch = data.get("href")
        if tag == "link" and data.get("rel") == "alternate":
            self.alternate = data["href"]
        if "id" in data:
            require(data["id"] not in self.ids, f"{self.path} 重复锚点 {data['id']}")
            self.ids.add(data['id'])
        if tag == "figure" and "shot-placeholder" in data.get("class", "").split():
            require(data.get("data-shot", "").endswith(".webp"), f"占位图缺少目标文件名 {self.path}")
            self.placeholders += 1
        if tag == 'img':
            require('alt' in data, f'图片缺少替代文字 {self.path}')
            if data.get('src','').endswith(".webp"):
                require(data["alt"].strip(), f"无说明的配图 {self.path}")
                self.images.append(data["src"])
        for key in ("src", "href"):
            if key in data:
                self.links.append(data[key])

def verify(root):
    pages = {f.resolve():Page(f) for f in root.rglob("*.html")}
    expected = {root / base / f"{s}.html" for s in ['index',*SLUGS] for base in ['', 'en']}
    require(pages.keys() == expected, f"网站文档有出入 {pages.keys() ^ expected}")
    references = 0
    pictures = 0
    placeholders = 0
    used = set()
    for path,page in pages.items():
        en = path.parent.name == 'en'
        lang_key = 'en' if en else 'zh'
        require(page.lang == ('en' if en else 'zh-Hans') and page.headlines == page.titles == 1, f'语言或标题异常 {path}')
        alternate = root/('' if en else 'en')/path.name
        require(page.alternate and (path.parent/page.alternate).resolve()==alternate, f'没有成对语言跳转 {path}')
        require(page.switch == page.alternate, f'缺少语言开关 {path}')
        if path.stem == 'index':
            for key, _, _, _ in GROUPS:
                require("g-"+key in page.ids, f'缺少目录 {key}')
            for slug in SLUGS:
                require(slug+'.html' in page.links, f'目录中缺少 {slug}')
        else:
            expected_real = sum(path.stem in row[0].split() for row in FIGURES)
            expected_pending = 0
            for item in SCREENSHOT_REQUESTS:
                if path.stem in item["slugs"].split():
                    candidate = ROOT / "images" / f"{lang_key}-{item['id'].replace('/', '-')}.webp"
                    if candidate.is_file() and candidate.stat().st_size > 512:
                        expected_real += 1
                    else:
                        expected_pending += 1
            require(len(page.images) == expected_real and page.placeholders == expected_pending,
                    f'本篇配图或占位不符 {path} (实图 {len(page.images)}/{expected_real}, 占位 {page.placeholders}/{expected_pending})')
        pictures += len(page.images)
        placeholders += page.placeholders
        for link in page.links:
            u = urlsplit(link)
            require(not u.scheme and not u.netloc and not u.path.startswith('/'), f'离线页面不能引用外部地址 {link}')
            resolved = (path.parent/unquote(u.path)).resolve() if u.path else path
            if resolved not in used:
                require(root in resolved.parents and resolved.is_file() and resolved.stat().st_size, f'{path.name} 缺少 {link}')
                used.add(resolved)
            if u.fragment:
                require(resolved in pages and unquote(u.fragment) in pages[resolved].ids, f'无效锚点 {link}')
            references += 1
    for lang in ('en','zh'):
        raw=(root/'assets'/f'search-{lang}.js').read_text(encoding="utf-8").strip()
        prefix = 'window.MUXU_LESSONS='
        require(raw.startswith(prefix) and raw.endswith(';'), f'不是有效的索引文件 {lang}')
        rows = json.loads(raw[len(prefix):-1])
        require([row[0] for row in rows]==SLUGS, f'缺少搜索结果 {lang}')
        for slug,title,_,body,_ in rows:
            lesson = read_lesson(slug,lang)
            require(lesson[0] == title and lesson[3] == body, f'正文和全文索引不一致 {slug}')
    css=(root/'assets/style.css').read_text(encoding="utf-8")
    for url in re.findall(r'url\(["\x27]?([^)"\x27]+)',css):
        media = (root/'assets'/url).resolve()
        require(root in media.parents and media.is_file(), f'外部或缺失的样式资源 {url}')
    for file in (root/'assets').glob("*.webp"):
        require(file in used, f'未引用图像 {file}')
        with file.open('rb') as stream:
            header=stream.read(12)
            require(header[:4]==b'RIFF' and header[8:]==b'WEBP', f'无效 WebP {file}')
    print(f'网站静态检查通过 · {len(pages)} 个 HTML · {references} 处引用 · {pictures} 处正文配图 · {placeholders} 处截图占位 · 2 份全文索引')

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    verify(parser.parse_args().folder.resolve())
