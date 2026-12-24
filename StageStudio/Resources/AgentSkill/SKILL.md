---
name: stage-studio-mcp
description: Design, edit, choreograph, and verify interactive 32:10 stage shows (.stageshow) and clap rhythm games (.stagegame) in Stage Studio via MCP.
---

# Stage Studio MCP Skill

Use **Stage Studio**'s MCP tools to build and polish offline stage presentations and rhythm games on a **2560 × 800 (32:10)** ultra-wide stage canvas.

## Coordinate & Canvas Conventions
- Native stage size: **`2560 × 800`** (aspect ratio `32:10`).
- Origin: **top-left `(0, 0)`**, bottom-right `(2560, 800)`.
- Layer transform `(x, y)` is always the **CENTER** of the layer, not its top-left corner.
  - Bounding box: `left = x - width / 2`, `top = y - height / 2`, `right = x + width / 2`, `bottom = y + height / 2`.
- Safe zones:
  - Standard 5% safe box: `x ∈ [128, 2432]`, `y ∈ [40, 760]` (width ≤ `2304`, height ≤ `720`).
  - Subtitle / strict 10% safe box: `x ∈ [256, 2304]`, `y ∈ [80, 720]`.
- Keep all key headlines, subtitles, and interactive cues inside the safe box and clear of any venue edge mask returned by `studio_status`.

## Stage Typography & Visual Craft
- **Minimum readable font sizes** on 32:10 stage screens: body/captions ≥ `36–56 pt`, metadata/labels ≥ `28 pt` (never below `28 pt`), hero titles `110–190 pt`.
- **Contrast**: aim for WCAG contrast ratio ≥ `4.5:1` for body/captions and ≥ `3.0:1` for large display titles.
- **Design system first**: create shared `SlideMaster` backdrops (`upsert_master`) and `ShowTextStyle` typography roles (`upsert_text_style`) before placing individual slides. Use `@temp_id` references within a single `edit_stage` batch so the whole change is atomic and a single `⌘Z` undo step.
- **Vector artwork via `add_svg_layer` / `set_slot_svg`**:
  - Root `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 W H" preserveAspectRatio="none">`.
  - Keep SVGs ≤ 2 MB, pure geometric paths/gradients/shapes.
  - Forbidden: `<script>`, `<foreignObject>`, `<image>`, `<iframe>`, `<animate>`, `on*` event attributes, `DOCTYPE`/`ENTITY`, and external or `data:` URLs.
- **Magic Move choreography**: pair layers across consecutive slides with identical `magicKey` values (or use `apply_stage_macro` with `pair_magic_move`) and set slide transition to `magicMove` with `easeInOut` easing.
- **Co-screen layout**: for live rhythm games plus audio visualization, use `apply_stage_macro` (`apply_stage_layout: "game_plus_visualizer"`) or split left/right zones cleanly.

## Rhythm Game & `ScoreToken` Notation
`edit_rhythm_score` parses player phrases using Stage Studio's native `ScoreToken` syntax:
- Bars separated by `|`, notes separated by spaces.
- Duration denominator: `1` (whole), `2` (half), `4` (quarter), `8` (eighth), `16`, `32`, `64`.
- Dots: `.`, `..`, `...` (up to 3).
- Rests: `0` (default quarter rest) or `r4`, `r8`, `r4.`.
- Pitch (optional, MIDI 0–127): `8@64`, `4@60`.
- Tie to next note: trailing `~` (e.g., `4~`, `8@64~`).
- Example 4/4 bar pair: `4 8 8 4 r4 | 2~ 2`.
- After editing rhythm scores, inspect `validation` warnings returned by `edit_rhythm_score` (music duration, `joinBar` vs `bars`, `tempoPoints`).

## Recommended Closed-Loop Workflow
1. **Inspect**: call `studio_status`, `get_show_outline`, and `list_catalog` (plus `get_slide_detail` / `get_game_detail` for target slides).
2. **Design**: create/update masters, styles, layout, SVG art, motion, captions, and game rules via atomic `edit_stage`, `edit_game_design`, `edit_rhythm_score`, or `apply_stage_macro` calls (use `dry_run: true` first for risky bulk edits).
3. **Render & Diagnose**: call `render_slide` (try overlays `["safeArea", "grid", "layerBounds"]` and also a clean render), `render_storyboard` for sequences or Magic Move midpoints, and `analyze_slide_layout` + `run_preflight`.
4. **Self-Critique & Refine**: inspect the rendered PNG for overlap, clipping, balance, hierarchy, and readability. Fix any issues and re-render until clean.
5. **Respect Live Safety**: never force edits during `SHOW_RUNNING`; if `TOOL_DRAFT_CONFLICT` or `BUSY_USER_EDITING` occurs, inform the user instead of overwriting their draft.

---

# Stage Studio MCP 技能指南（中文速查）

- **舞台坐标系**：原生尺寸 `2560 × 800`（`32:10`），左上角为 `(0, 0)`。图层 `transform.x / y` 为**中心点**坐标。
- **安全区与排版**：核心文字和互动提示留在 5% 安全框（`x: 128..2432`, `y: 40..760`）或 10% 字幕安全框内；正文字号建议 ≥ `36 pt`，小标 ≥ `28 pt`，主标题 `110–190 pt`；确保文本与背景对比度充足。
- **设计流程**：先建立母版（`upsert_master`）与文字样式（`upsert_text_style`），在同一批 `edit_stage` 中用 `@temp_id` 串联引用，整批仅占一次 `⌘Z` 撤销。
- **矢量素材**：使用纯几何内联 SVG（禁止 `<script>`、`foreignObject`、`<image>`、外链、`data:` URI、`on*` 事件与 `DOCTYPE`）。
- **记谱语法（`ScoreToken`）**：小节用 `|` 分隔，音符用空格分隔。示例：`4 8 8 4 r4 | 2~ 2`，带音高写法 `8@64`，休止符 `0` 或 `r8`，延音线结尾加 `~`。
- **闭环工作流**：`查询状态与大纲 → 设计与事务编辑 → render_slide / render_storyboard 渲染并运行 analyze_slide_layout → 视觉自检并微调 → run_preflight 预检`。
