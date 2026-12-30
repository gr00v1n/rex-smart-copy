# Rex Smart Copy

Unwrap TUI soft-wrapped lines and continuation indentation on the macOS clipboard while preserving lists, tables, code blocks, and intentional breaks.

[中文文档](README.zh-CN.md)

---

## Install

### With `rexpkg` *(once listed in the registry)*

```sh
rexpkg install smart-copy
```

Smart Copy **does not bind any key by default**. To bind a shortcut with `rexpkg`, set `key` in `~/.config/rex/rexpkg/options.lua`:

```lua
return {
  ["smart-copy"] = {
    key = "alt+cmd+c", -- Cmd+Option+C (recommended on macOS)
  },
}
```

Then run `rex config reload`.

> Why `alt+cmd+c` instead of `shift+cmd+c`? On Rex for Mac, `shift+cmd+c` (`Cmd+Shift+C`) is bound by default to `pane.copy_mode.enter` (Enter Copy Mode). `alt+cmd+c` (`Cmd+Option+C`), `ctrl+cmd+c`, and `ctrl+shift+c` have no conflict with Rex defaults.

### Manual install

Clone the repository into Rex's `plugins/` directory:

```sh
git clone https://github.com/gr00v1n/rex-smart-copy ~/.config/rex/plugins/smart-copy
```

Add one line to `~/.config/rex/init.lua`:

```lua
-- Bind Cmd+Option+C (recommended)
require("plugins.smart-copy").setup{ key = "alt+cmd+c" }
```

Or omit `key` to expose the action in the Command Palette only without binding a shortcut:

```lua
require("plugins.smart-copy").setup()
```

Reload Rex configuration:

```sh
rex config check && rex config reload
```

*(For an optional managed-block installer with automatic backup and rollback, see [`scripts/install.sh`](scripts/install.sh) and [`scripts/uninstall.sh`](scripts/uninstall.sh).)*

---

## Options

Pass any subset of options to `setup(opts)`. Calling `setup()` with no arguments works out of the box and registers only the `smart_copy` action with zero key bindings.

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `key` | `string \| nil` | `nil` | Optional Rex keybinding (e.g. `"alt+cmd+c"`). Nothing is bound unless explicitly set. |
| `action_name` | `string` | `"smart_copy"` | Name passed to `rex.action`. |
| `title` | `string` | `"Smart Copy (Unwrap TUI)"` | Display title in the Command Palette. |
| `description` | `string` | `"Unwrap soft-wrapped TUI prose..."` | Description shown in the Command Palette. |
| `category` | `string` | `"Clipboard"` | Command Palette category. |
| `keywords` | `string` | `"copy unwrap smart tui markdown wrap"` | Space-separated search keywords. |
| `timeout` | `number` | `5` | Timeout in seconds for `/usr/bin/pbpaste` and `/usr/bin/pbcopy` calls. |
| `preserve_on_error` | `boolean` | `true` | Appends `(clipboard preserved)` **only** when a failure happens before `pbcopy` starts (or before `auto_copy_selection` dispatches `client.perform`). If `pbcopy` times out or exits non-zero after being invoked, the error always reports `(clipboard state unknown; write was attempted)` and never writes the old text back. |
| `bind` | `boolean` | `true` | Whether to call `rex.bind(key, action_name)` when `key` is set. |
| `auto_copy_selection` | `boolean` | `false` | **Experimental, off by default (fail-closed).** When enabled and `ctx.client_id` is available, calls `rex.call("client.perform", { action = "pane.copy", ... })` first. Pre-dispatch failures report `(clipboard preserved)`; once dispatched, any throw, `nil`/`timeout`, or rejected response aborts immediately with `(aborted; clipboard state unknown)` without calling `pbpaste` or `pbcopy`. Rex's `performed_by` confirms the action ran, not that a selection existed or changed the clipboard. |
| `log` | `boolean` | `false` | When `true`, writes numeric/boolean metadata only (`changed`, byte/line counts, `cols`, `skipped`) via `rex.log`. Never logs clipboard text. |
| `lua_root` | `string \| nil` | auto-detected | Directory containing `rex_smart_copy/`. Automatically resolved relative to the plugin file and prepended idempotently to `package.path`. |

---

## Supported Clients

- **Rex for macOS (`1.0+`)** — relies on macOS built-in `/usr/bin/pbpaste` and `/usr/bin/pbcopy`.
- Tested on `Rex.app 1.0.2` (build `2522`) and `rex` CLI/Server `1.0.1` (API rev `31`, embedded **Lua 5.1**, `jit == nil`).
- Verified TUI wrapping samples: **Pi `1.12.0`** and **Antigravity CLI (`agy`) `1.6.4`**.

---

## What It Runs and Reads

- **Subprocesses**: Calls `/usr/bin/pbpaste` (initial read, plus a pre-write recheck when text changed) and `/usr/bin/pbcopy` (only when transformed text differs from raw input) via `rex.exec` with `env = { LANG = "en_US.UTF-8", LC_CTYPE = "UTF-8" }` because Rex Server starts without `LANG`/`LC_CTYPE` set.
- **Health probe**: Calling `smart_copy` with `probe = true` runs `/usr/bin/true` and reads terminal column width only; it never reads or writes the clipboard.
- **Rex block call**: Optionally calls `rex.block.call("com.superlogical.terminal", "size", {})` to read `columns` as a wrap-width hint (gracefully falls back to width inference if unavailable).
- **Privacy**: 100% local in-memory Lua 5.1 transformation. Zero network requests, zero LLM calls, zero temp files, and zero logging, printing, or returning of clipboard text (errors, optional logs, and JSON return values contain metadata only). Invalid UTF-8 or NUL bytes are skipped without touching the clipboard.

---

## Usage

1. Select text in a TUI running inside Rex and copy normally with **`Cmd+C`**.
2. Trigger Smart Copy via:
   - Your configured keybinding (e.g. **`Cmd+Option+C`** if `key = "alt+cmd+c"`), or
   - Command Palette (`Cmd+Shift+P`) → **`Smart Copy (Unwrap TUI)`**, or
   - CLI:
     ```sh
     rex do smart_copy --json
     ```
     Example metadata output (no clipboard text):
     ```json
     { "changed": true, "raw_bytes": 90, "out_bytes": 84, "raw_lines": 3, "out_lines": 1, "cols": 131 }
     ```
3. Paste cleaned text with **`Cmd+V`**.

Read-only connectivity probe (runs `/usr/bin/true`; never touches the clipboard):

```sh
rex do smart_copy probe=true --json
```

```json
{ "cols": 131, "exec_ok": true, "exec_type": "table", "probe": true }
```

---

## Before & After Examples

### Chinese paragraph with asymmetric mid-line selection

Before (`Cmd+C`):

```text
热气从锅
  沿升起，混着豆浆和油条的气味。新的
  一天已经开始。
```

After Smart Copy:

```text
热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。
```

### Mixed CJK/English, fullwidth punctuation, and hyphenated URL (Pi `1.12.0`, `w=64`)

Source: [`fixtures/pi_tui_cjk_heading_hr_w64_raw.txt`](fixtures/pi_tui_cjk_heading_hr_w64_raw.txt) → [`pi_tui_cjk_heading_hr_w64_expected.txt`](fixtures/pi_tui_cjk_heading_hr_w64_expected.txt)

Before:

```text
 标题：终端复制换行问题

 热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的
 小店已经坐满了早起的上班族和附近居民。

 ──────────────────────────────────────────────────────────────

 1. 配置文件路径：/Users/alice/.config/rex/init.lua（当前不存在
    ，需新建）。
 2. 官方文档
    ：https://www.superlogical.com/rex/docs/customize/keyboard-
    shortcuts?ref=smart-copy#writing-keys，说明 shift+cmd+c 默
    认绑定到 pane.copy_mode.enter。
```

After:

```text
标题：终端复制换行问题

热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小店已经坐满了早起的上班族和附近居民。

──────────────────────────────────────────────────────────────

1. 配置文件路径：/Users/alice/.config/rex/init.lua（当前不存在，需新建）。
2. 官方文档：https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts?ref=smart-copy#writing-keys，说明 shift+cmd+c 默认绑定到 pane.copy_mode.enter。
```

### Inline parameters, function calls, and preserved structure

- Unwraps inline assignments (`width=80`, `timeout=5`), balanced calls (`print(value)`, `console.\nlog(x)`), inline CLI continuations (`python -m\n pip install -U pip ...`), decimal/version splits (`0.\n55`, `v1.\n2`), trailing `.`/`...` before CJK kinsoku punctuation (`...\n、lua/...`), and CJK-adjacent paths/URLs/flags (`unwrap.\nlua`, `/tmp/s4-state.\njson、`, `--max-\nretries`). Complete ASCII URLs/paths followed by Chinese prose get a single space, while Chinese URLs broken after `/`/`?`/`=` or mid-CJK keep `""`.
- Preserves fenced code blocks (backticks, tildes, unclosed fences, including trailing spaces/tabs/blank lines), un-fenced code/YAML/shell prompts (including CJK-identifier assignments/calls, standalone `pwd`/`whoami`, and YAML nested lists), Markdown & Unicode box-drawing tables, headings, horizontal rules, `│ ` / ` ┃ ` vertical-bar quotes/callouts, list item boundaries (including restarted ordered sub-lists and nested trees), independent count lines (`Node 22.\n2 packages...`), and separate URLs or strict local paths (`/Users/...`, `~/...`, `./...`, `../...`).

---

## Standalone Pure-Lua Library & Testing

The transformation engine under [`lua/rex_smart_copy/`](lua/rex_smart_copy/) has zero Rex dependencies and runs directly in Lua 5.1, LuaJIT, and Lua 5.3–5.5. It is structured as a strictly unidirectional 7-module acyclic DAG (`utf8` → `token` → `inline` → `classify` → `layout` → `boundary` → `unwrap`):

```lua
package.path = "/path/to/rex-smart-copy/lua/?.lua;" .. package.path
local unwrap = require("rex_smart_copy.unwrap")
local cleaned = unwrap.smart_copy(raw_text, { cols = 80 })

-- Dev-only boundary diagnostics (zero overhead in smart_copy; never touches clipboard/files):
local report = unwrap.diagnose(raw_text, { cols = 80 })
print(unwrap.format_diagnostics(report))
```

Run the automated test suites (`tests/run_tests.lua` orchestrates `test_utf8`, `test_token`, `test_inline`, `test_code`, `test_layout`, `test_boundary`, `test_invariants`, `test_fixtures`, and the distributable `golden_baseline.lua` digest table):

```sh
luajit tests/run_tests.lua && lua tests/run_tests.lua
luajit tests/test_plugin.lua && lua tests/test_plugin.lua
rex do tests/run_tests.lua
rex do tests/test_plugin.lua
lua tests/recognition.lua . check
```

Latest verified results (identical on LuaJIT 2.1, Lua 5.5.1, and Rex embedded Lua 5.1):

- `tests/run_tests.lua` (modular behavioral suites, 5 invariants including distributable `tests/golden_baseline.lua` dual-hash baseline, language-/case-agnostic decimal vs count guards, sentence-end & 3-line short-interior idempotency, mid-line partial phrase & wide-viewport CJK+ASCII proper-noun wraps, complete boundary diagnostics, complete ASCII URL/path + CJK spacing, O(N) list wrap-stats, and real TUI fixtures): **`135 passed, 0 failed, 1 skipped`** in a public clone (the optional local pre-refactor snapshot cross-check is skipped when `backups/` is absent; total **`150` passed + `1` skipped** with plugin tests), and **`136 passed, 0 failed`** when a local pre-refactor snapshot is present (total **`151`** locally).
- `tests/test_plugin.lua` (default `key = nil`, `init.lua` entrypoint, pre-write clipboard recheck, `auto_copy_selection` fail-closed & post-dispatch unknown state, post-write timeout wording, UTF-8/NUL guards, `probe=true`, privacy assertions): **`15 passed, 0 failed`**.
- `tests/recognition.lua . check` (context-boundary benchmark): **`1,547 / 1,547` dev exact** (`0` missed, `0` false merges, `0` space-only, `0` non-idempotent); stress `word-wrap` `98/115` (`0` false merges), `mixed` `21/21`.
- Real `@earendil-works/pi-tui` `Markdown` render regression (12 paragraphs × 3 layouts × 13 widths `42..131`, Rex Lua 5.1): **`281 / 281` exact & idempotent**.
- Performance (Rex Lua 5.1, linear O(N)/O(L)): 40-line CJK prose ~`31.6 ms`; long single-line suffix/trim stress (`n = 2048 | 4096 | 8192`) scales ~2× linearly (e.g. `('a'):rep(n)..'\nnext'`: `23.3 | 44.0 | 87.9 ms`); 640-item wrapped list (`cols=147`) ~`243.2–338.5 ms`.

---

## Known Limitations

- **Two-step workflow**: `auto_copy_selection` stays `false` by default until `pane.copy` with no active selection is empirically proven not to clear the clipboard; use `Cmd+C` followed by your Smart Copy shortcut or Command Palette action.
- **No native toast/HUD feedback**: Rex `1.0.1` has no public client notification API. Use `log = true` or `rex do smart_copy --json` when inspecting metadata.
- **Non-atomic pre-write recheck**: Re-running `pbpaste` before `pbcopy` prevents overwriting a clipboard that changed during transformation, but a tiny non-atomic window remains between the recheck and `pbcopy`, and same-text rich-format changes cannot be detected.
- **Plain UTF-8 write-back**: When text actually changes, `/usr/bin/pbcopy` writes plain UTF-8 text (dropping any RTF/HTML flavors). When unchanged, changed externally, or invalid UTF-8, `pbcopy` is not called.
- **Conservative preservation**: Fenced code blocks are never unwrapped (even when narrow TUIs such as Pi at `w=64` wrap lines inside fences). `│ ` (U+2502) blockquotes and ` ┃ ` (U+2503) callout boxes keep their prefixes and line breaks both standalone and inside full-document selections.
- **Viewport padding vs trailing source spaces**: Inside fenced code blocks, trailing spaces/tabs/blank lines are preserved verbatim unless the entire selection is uniformly ASCII-space-padded to a fixed viewport width `W >= 40` with no trailing tabs (in which case trailing spaces aligned to `W` cannot be distinguished from TUI padding).
- **Inherent plain-text wrap ambiguity**: Poetry, lyrics, aligned un-fenced text near wrap width, or space-containing paths broken right before a capitalized word (e.g. `.../Current/Rex\nServer.app/...`) may be mis-merged or kept conservatively without filesystem/semantic lookup.
- **Untested agents/views**: Codex CLI (`0.180.0`) wrapping and narrow-pane Antigravity CLI editor/table/code replies have not yet been captured as fixtures.

---

## License

[MIT](LICENSE)
