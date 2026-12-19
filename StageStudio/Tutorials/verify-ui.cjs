/* 可选浏览器回归。使用独立无头浏览器和空白配置，正式网站不需要 Node.js。 */
"use strict";
const assert = require("node:assert/strict");
const {readdirSync,mkdirSync}=require("node:fs");
const path=require("node:path");
const {pathToFileURL}=require("node:url");
const {chromium}=require("playwright-core");
const base=path.resolve(process.argv[2]);
const out=process.argv[3] && path.resolve(process.argv[3]);
if(out) mkdirSync(out,{recursive:true});
const url=filename=>pathToFileURL(path.join(base,filename)).href;
const errors = [];
const screen=async (p,filename)=>{ if(out) await p.screenshot({path:path.join(out,filename+".png")}); };
async function run(browser){
  const context=await browser.newContext({offline:true,viewport:{width:1400,height:955},colorScheme:"light",reducedMotion:"reduce"});
  context.setDefaultTimeout(5000);
  async function page(){
    const p=await context.newPage();
    p.on("pageerror",err=>errors.push(p.url()+" "+String(err)));
    p.on("requestfailed",r=>errors.push(r.url()+" "+r.failure()?.errorText));
    p.on("request",r=>{if(!r.url().startsWith("file:"))errors.push("unexpected request "+r.url());});
    return p;
  }
  const p=await page();
  const checkWidth = async target => {
    assert.equal(await target.locator(".brand b").textContent(), "Stage Studio");
    assert.match(await target.title(), /Stage Studio/);
    const info=await target.evaluate(()=>{
      const root=document.documentElement;
      return {overflow:root.scrollWidth>window.innerWidth+1,width:window.innerWidth,
        enhanced:root.classList.contains("enhanced"),bad:[...document.querySelectorAll('img[src]')].filter(i=>!i.complete||!i.naturalWidth).map(i=>i.src)};
    });
    assert.ok(info.enhanced && !info.overflow && !info.bad.length, target.url()+" "+JSON.stringify(info));
  };
  await p.goto(url("index.html"));
  await checkWidth(p);
  const count=await p.locator(".entries a").count();
  assert.ok(count>0);
  const titles = async () => p.locator(".entries a").evaluateAll(links =>
    links.map(a=>[a.getAttribute("href"),a.querySelector("strong,h3")?.textContent.trim()]));
  const zh = await titles();
  const checkTitles = async rows => {
    const misses=await p.evaluate(samples=>{
      const q=document.querySelector("#query"), failures=[];
      for(const [href,title] of samples) {
        q.value=title;
        q.dispatchEvent(new Event("input",{bubbles:true}));
        const first=document.querySelector("#results a[aria-selected='true']")?.getAttribute("href");
        if(!title || first!==href) failures.push({title,href,first});
      }
      return failures;
    },rows);
    assert.deepEqual(misses,[]);
  };
  await screen(p,"01-home");
  await p.locator(".hero-search").click();
  const query=p.locator("#query");
  const search=async (q,slug)=>{
    await query.fill(q);
    await p.waitForFunction(slug=>document.querySelector('#results [aria-selected="true"]')?.getAttribute("href")===slug+".html",slug,{timeout:2200})
      .catch(async e=>{throw Error("query "+q+" expected "+slug+" got "+await p.evaluate(()=>document.querySelector('#results a')?.getAttribute('href')||'no results')+" "+String(e))});
  };
  await search("MuseScore","score");
  await search("多文稿","documents");
  await search("Shift+Command+G","game-slide");
  await search("数值绑定","bindings");
  await search("当前功能教程","help");
  await search("跨小节写谱","cross-bar");
  await search("旋律转拍掌","melody-onsets");
  await search("恢复工具草稿","draft-recovery");
  await search("暗色模式","theme");
  await search("怎么等比例缩放？","resize");
  await search("图片怎么保持比例","resize");
  await search("侧栏按钮","slide-library");
  await search("如何选择音符","score");
  await search("编辑多个文件","documents");
  await search("撤销","shortcuts");
  await search("全屏投送","fullscreen");
  await query.fill("x99-no-such-lesson");
  assert.equal(await p.locator("#results a").count(),0);
  await query.press("Enter");
  assert.equal(p.url(),url("index.html"));
  await query.fill("字幕");
  assert.ok(await p.locator("#results a").count()>=4);
  await screen(p,"02-search");
  await query.press("ArrowDown");
  assert.equal(await query.getAttribute("aria-activedescendant"),"match-1");
  await query.press("ArrowUp");
  await search("拍掌谱","score");
  await Promise.all([p.waitForURL(url("score.html")),query.press("Enter")]);
  await p.waitForLoadState();
  await screen(p,"03-score");
  await p.locator('.shot[href$="zh-window-score-notes.webp"]').click();
  await p.locator("#viewer img").waitFor({state:"visible"});
  await p.locator("#viewer img").click();
  assert.ok(await p.locator("#viewer").evaluate(el=>el.classList.contains("actual-size")));
  await p.keyboard.press("Escape");
  assert.equal(await p.locator("#viewer").isVisible(),false);
  await p.locator(".language").click();
  assert.equal(p.url(),url("en/score.html"));
  await p.locator(".page-headings a").nth(1).click();
  assert.ok(p.url().endsWith("#s2"));
  await p.locator(".paging a.next").click();
  assert.equal(p.url(),url("en/cross-bar.html"));
  assert.equal(await p.locator(".paging a.prev").getAttribute("href"),"score.html");
  await p.locator(".paging a.next").click();
  assert.equal(p.url(),url("en/rhythm-grid.html"));
  await p.waitForLoadState();
  await p.locator("html.enhanced").waitFor();
  await p.keyboard.press("Meta+k");
  await search("Multiple files","documents");
  await search("拉伸和旋转对象","resize");
  await query.press("Escape");
  await p.locator(".brand").click();
  await p.waitForLoadState();
  assert.equal(p.url(),url("en/index.html"));
  await screen(p,"04-en");
  await p.locator('a[href="#g-game"]').click();
  assert.ok(await p.locator("#g-game").evaluate(s=>s.getBoundingClientRect().top>50 && s.getBoundingClientRect().top<135));
  await p.locator(".search-button").click();
  const en = await titles();
  assert.equal(en.length,count);
  await checkTitles([...zh,...en]);
  await search("How do I switch themes?","theme");
  await search("Sidebars","slide-library");
  await search("dots and rests","notation");
  await query.press("Escape");
  await p.setViewportSize({width:390,height:844});
  await p.goto(url("index.html"));
  await p.locator(".hero-search").click();
  await checkTitles([...zh,...en]);
  await query.press("Escape");
  console.log("双向检索标题通过 · "+4*count+" 次首项匹配");
  await screen(p,"05-mobile");
  assert.equal(await p.locator(".toc").getAttribute("open"),null);
  await p.locator(".toc summary").click();
  await p.locator('.toc a[href="#g-score"]').click();
  assert.equal(await p.locator(".toc").getAttribute("open"),null);
  assert.ok(await p.locator("#g-score").evaluate(s=>s.getBoundingClientRect().top>40 && s.getBoundingClientRect().top<135));
  await p.locator('.entries a[href="score.html"]').click();
  await p.emulateMedia({colorScheme:"dark"});
  await screen(p,"06-mobile-dark");
  await p.keyboard.press("/");
  assert.ok(await query.isVisible());
  await search("拉伸和旋转","resize");
  await query.press("Escape");
  await p.goto(url("en/shortcuts.html"));
  await p.emulateMedia({media:"print"});
  assert.ok(!await p.locator(".masthead").isVisible() && await p.locator("article").isVisible());
  await p.emulateMedia({media:"screen"});
  for(const width of [320,360,390,580,581,728,731,840,841,981,1181,1600]){
    await p.setViewportSize({width,height:810});
    for(const f of ["index.html","en/index.html","en/shortcuts.html"]){
      await p.goto(url(f));
      await checkWidth(p);
    }
  }
  console.log("离线操作通过 · 全文检索、快捷键、图片放大、双语、打印、目录及 12 档宽度");
  const files=["","en/"].flatMap(prefix=>readdirSync(path.join(base,prefix)).filter(item=>item.endsWith(".html")).map(item=>prefix+item));
  assert.equal(files.length,(count+1)*2);
  let done=0;
  await Promise.all([0,1,2].map(async n=>{
    const tab=await page();
    const subset=files.filter((_,i)=>i%3===n);
    for(const f of subset){
      await tab.setViewportSize({width:1320,height:812});
      await tab.goto(url(f));
      await checkWidth(tab);
      await tab.setViewportSize({width:360,height:760});
      await checkWidth(tab);
      await tab.setViewportSize({width:320,height:675});
      await checkWidth(tab);
      done++;
    }
    await tab.close();
  }));
  const fallback=await browser.newPage({offline:true,javaScriptEnabled:false,viewport:{width:390,height:820}});
  await fallback.goto(url("index.html"));
  assert.equal(await fallback.locator(".entries a").count(),count);
  await fallback.locator('.entries a[href="documents.html"]').click();
  assert.ok(await fallback.locator("article").isVisible());
  assert.equal(await fallback.locator(".hero-search, .search-button").isVisible(),false);
  await fallback.close();
  assert.deepEqual(errors,[]);
  console.log("逐页离线加载通过 · "+done+" 个页面 × 3 种宽度 · 0 外部请求 · 0 脚本错误 · 关闭脚本仍可阅读");
  await context.close();
}
(async()=>{
 const browser=await chromium.launch({headless:true,
   executablePath:process.env.CHROME_PATH||"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
   args:["--disable-background-networking","--disable-sync","--disable-component-update","--no-default-browser-check"]});
 try{await run(browser)}finally{await browser.close()}
})().catch(err=>{console.error(err);if(errors.length) console.error(errors.slice(0,4));process.exitCode=1});
