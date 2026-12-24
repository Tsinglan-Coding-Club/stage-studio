# AI agent collaboration (MCP)

Connect external AI agents to **Stage Studio** over a local Model Context Protocol (MCP) server so they can design 32∶10 stage layouts, create sanitized vector artwork, choreograph Magic Move transitions and subtitles, edit interactive games and Clap Rhythm scores, and render slides to inspect their own work.

## Enable the local live bridge

1. Choose **Production → AI Agent Collaboration (MCP)…** (or search `MCP` in `⇧⌘P`), or click the `MCP` status pill in the bottom status bar.
2. Toggling collaboration on defaults to **Live Apply**. Each batch is validated atomically and committed as a single `⌘Z` undo step, with an automatic **Version History** safety copy saved before the first edit of the session.
3. To inspect changes before committing them, switch to **Review**. Incoming edits appear as a banner above the canvas with side-by-side before and after thumbnails so you can apply them, open them as a new copy, or discard them. Choose **Read-Only** to restrict agents to inspection, linting, and rendering.

## Connect an MCP client

1. Click **Copy MCP Config** inside the collaboration sheet and paste the generated `stdio` JSON snippet into your MCP client (for example Antigravity, Claude Code, Cursor, or Codex).
2. Click **Export Agent Skill…** to share the bundled skill guide covering `2560 × 800` coordinates, safe zones, readable stage font sizes, sanitized SVG rules, and `ScoreToken` rhythm notation.
3. When working with a web chat that does not support MCP, click **Copy Slide Context** to copy the current slide detail, show outline, and path to an annotated PNG render.

## Stage safety and local file access

1. The bridge binds only a private local `AF_UNIX` socket verified against your user UID and never opens TCP or network ports. When set to **Off**, no socket is created.
2. During rehearsal or live presentation, all external edits and renders are blocked to protect playback timing. Slides with unapplied tool drafts are also protected from overwriting.
3. By default, agents may import readable regular non-symlink local media or MIDI files. Add one or more allowed folders in the collaboration sheet if you want to restrict imports to a specific directory allowlist.

> Inline SVG artwork is validated against scripts, event handlers, external references, `data:` URIs, and `DOCTYPE` declarations. Ask agents to call `render_slide` and `analyze_slide_layout` after editing to verify framing and contrast.
