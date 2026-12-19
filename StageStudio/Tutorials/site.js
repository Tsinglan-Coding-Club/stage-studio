/* 所有文章正文和跳转都是普通 HTML。本脚本只负责本地增强，无网络请求。 */
(() => {
  "use strict";
  const $ = s => document.querySelector(s);
  const all = s => Array.from(document.querySelectorAll(s));
  const en = document.documentElement.lang === "en";
  const label = (zh,eng) => en ? eng : zh;
  const finder = $("#finder"), viewer = $("#viewer");
  const input = $("#query"), results = $("#results");
  const normalize = text => text.normalize("NFKC").toLowerCase()
    .replace(/\b(command|cmd)\s*\+\s*/g,"⌘")
    .replace(/\b(option|alt)\s*\+\s*/g,"⌥").replace(/\bshift\s*\+\s*/g,"⇧")
    .replace(/⌘([⇧⌥])/g,"$1⌘")
    .replace(/\s+/g," ").trim();
  const records = window.MUXU_LESSONS.map(([id,title,group,body,alias]) =>
    ({id,title,group,body,fields:[title,alias,group,body].map(normalize)}));
  const popular = ["first-show","score","documents","resize","blackout","troubleshoot"];
  const rank = (row, terms) => {
    let points = 0;
    for (const t of terms) {
      const index = row.fields.findIndex(f => f.includes(t));
      if (index === -1) return -1;
      points += [300,170,80,20][index] + (row.fields[index] === t ? 90 : 0) +
        (row.fields[index].startsWith(t) ? 28 : 0);
    }
    return points;
  };
  const snippet = (row, terms) => {
    const text = row.body.slice(row.title.length).trim();
    const offset = normalize(text);
    const positions = terms.map(t => offset.indexOf(t)).filter(x => x >= 0);
    const found = positions.length ? Math.min(...positions) : 0;
    const start = Math.max(0, found - (en ? 34 : 14));
    const end = start + (en ? 122 : 53);
    return (start > 0 ? "…" : "") + text.slice(start, end) + (end < text.length ? "…" : "");
  };
  function element(tag, text, className) {
    const node = document.createElement(tag);
    node.textContent = text;
    if (className) node.className=className;
    return node;
  }
  let active = -1;
  function highlight(i, scroll=true) {
    const links = results.children;
    if (active >= 0 && links[active]) links[active].setAttribute("aria-selected","false");
    active = i;
    if (i < 0 || !links[i]) {
      input.removeAttribute("aria-activedescendant");
      return;
    }
    const link = links[i];
    link.setAttribute("aria-selected","true");
    input.setAttribute("aria-activedescendant",link.id);
    if (scroll) link.scrollIntoView({block:"nearest"});
  }
  function filter() {
    const value = normalize(input.value);
    let terms = value.split(" ").filter(Boolean);
    const lookup = words => records.map(record=>[record, rank(record,words)]).filter(([,score])=>score>=0)
      .sort((a,b)=>b[1]-a[1]).map(([r])=>r);
    let matches = terms.length ? lookup(terms) : popular.map(slug=>records.find(row=>row.id===slug));
    if (value && !matches.length) {
      // 保留标题和快捷键的精确匹配。完整问句未命中时，再按操作词检索。
      const shorter = value.replace(/^(?:how (?:do i|can i|to)|where (?:is|are|can i))\s+/, "")
        .replace(/请问|如何|怎么才能|怎么样|怎么|怎样|哪里可以|在哪里|为什么|能不能|可以把|我想|应该|是否能/g, " ")
        .replace(/[?？。.!！]+$/, "").trim();
      if (shorter && shorter !== value) {
        terms = shorter.split(" ").filter(Boolean);
        matches = lookup(terms);
      }
    }
    $("#matches").textContent = terms.length
      ? label("找到 " + matches.length + " 篇教程",matches.length + (matches.length === 1 ? " result" : " results"))
      : label("常用教程","Popular tutorials");
    results.replaceChildren();
    if (!matches.length) {
      const empty = element("div",label("没有找到匹配的教程。试试更短的词，例如「写谱」「图片」或「字幕」。",
        "No matches. Try a shorter term such as “score”, “image” or “subtitle”."),"no-match");
      empty.setAttribute("role","presentation");
      results.appendChild(empty);
      highlight(-1);
      return;
    }
    const list = document.createDocumentFragment();
    for (const [index,row] of matches.entries()) {
      const a = document.createElement("a");
      a.href = row.id + ".html";
      a.setAttribute("role","option");
      a.setAttribute("aria-selected","false");
      a.id = "match-" + index;
      a.tabIndex = -1;
      a.append(element("b",row.title),element("small",row.group),element("span",snippet(row,terms)));
      a.addEventListener("pointermove", () => highlight(index,false));
      list.append(a);
    }
    results.appendChild(list);
    results.scrollTop = 0;
    highlight(0,false);
  }
  function openFind() {
    if (finder.open || viewer.open) return;
    finder.showModal();
    input.value = "";
    filter();
    input.focus();
  }
  all("[data-search]").forEach(b=>b.addEventListener("click",openFind));
  input.addEventListener("input",filter);
  input.addEventListener("keydown",event=>{
    if (event.isComposing) return;
    // 搜索框默认用 Esc 先清空文字。这里按操作提示直接返回阅读位置。
    if (event.key === "Escape") {
      event.preventDefault();
      finder.close();
      return;
    }
    if (active === -1) return;
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const count = results.children.length;
      highlight((active + (event.key === "ArrowDown" ? 1 : count-1)) % count);
    } else if (event.key === "Enter") {
      event.preventDefault();
      results.children[active].click();
    }
  });
  document.addEventListener("keydown",event=>{
    if (event.isComposing || event.defaultPrevented || finder.open || viewer.open) return;
    if (((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k")
        || (event.key === "/" && !(event.metaKey || event.altKey || event.ctrlKey))) {
      event.preventDefault();
      openFind();
    }
  });
  all("dialog").forEach(dialog=>{
    dialog.querySelector("[data-close]").addEventListener("click",()=>dialog.close());
    dialog.addEventListener("click",e=>{
      if (e.target !== dialog) return;
      const box=dialog.getBoundingClientRect();
      if (e.clientX<box.left || e.clientX>box.right || e.clientY<box.top || e.clientY>box.bottom) dialog.close();
    });
  });
  all(".shot").forEach(a=>a.addEventListener("click",e=>{
    if (e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) return;
    e.preventDefault();
    const image = viewer.querySelector("img");
    image.src = a.href;
    image.alt = a.querySelector("img").alt;
    viewer.classList.remove("actual-size");
    viewer.showModal();
    viewer.querySelector(".zoom-area").scrollTo(0,0);
  }));
  const zoom = $(".zoom-area");
  zoom.addEventListener("click",e=>{
    if (e.target.tagName !== "IMG") return;
    const box = e.target.getBoundingClientRect();
    const x=(e.clientX-box.left)/box.width, y=(e.clientY-box.top)/box.height;
    if (viewer.classList.toggle("actual-size")) {
      zoom.scrollTo(x*zoom.scrollWidth-zoom.clientWidth/2,y*zoom.scrollHeight-zoom.clientHeight/2);
    } else zoom.scrollTo(0,0);
  });
  $("[data-print]")?.addEventListener("click",()=>window.print());
  window.addEventListener("pageshow", e => {
    if (e.persisted) for (const d of [finder,viewer]) if (d.open) d.close();
  });
  const toc = $(".toc");
  const small = matchMedia("(max-width: 840px)");
  function adapt() {
    toc.open = !small.matches;
    if (!small.matches && document.body.classList.contains("lesson")) {
      const current = toc.querySelector('[aria-current="page"]');
      if (current && current.offsetTop > toc.clientHeight-64) toc.scrollTop = current.offsetTop-toc.clientHeight/2;
    }
  }
  adapt();
  small.addEventListener("change",adapt);
  toc.addEventListener("click",event=>{
    if (event.target.closest("a") && small.matches) toc.open=false;
  });
  const links = all('.home .group-link, .page-headings a');
  const parts = links.map(link=>$(link.hash));
  if (parts.length) {
    let focused = -1;
    let pending = false;
    function follow() {
      let index=0;
      parts.forEach((target,n)=>{if(target.getBoundingClientRect().top <= 126) index=n;});
      if (window.scrollY+window.innerHeight > document.documentElement.scrollHeight-5) index=parts.length-1;
      if (focused !== index) {
        links.forEach((a,i)=>i===index ? a.setAttribute("aria-current","location") : a.removeAttribute("aria-current"));
        focused=index;
      }
      if (document.body.classList.contains("home")) document.body.classList.toggle("scrolled", $(".hero-search").getBoundingClientRect().bottom<64);
      pending=false;
    }
    function requestFollow(){ if (!pending) { pending=true; requestAnimationFrame(follow); } }
    window.addEventListener("scroll",requestFollow,{passive:true});
    window.addEventListener("resize",requestFollow);
    window.addEventListener("load",requestFollow);
    follow();
  }
  document.documentElement.classList.add("enhanced");
})();
