# TUI Wrapping Fixtures

[中文文档](README.zh-CN.md)

Captured locally on 2026-12-29 without LLM API calls, user config changes, or reading private panes.

## Sources
- **Pi (`pi 1.12.0`)**: Rendered directly with the installed `@earendil-works/pi-coding-agent` dependency `@earendil-works/pi-tui` `Markdown` component (`outputPad = 1` matches `AssistantMessageComponent` default; `paddingY = 1` matches `UserMessageComponent`; `outputPad = 2` tests wider outer margins). OSC 8 hyperlinks and ANSI SGR escape sequences were stripped to match plain text copied from Rex.
- **Antigravity CLI (`agy 1.6.4`)**: Captured in an isolated `python3` PTY running `agy --no-server` with no LLM prompt sent (draft text typed into the prompt editor, startup callout box visible). Personal email lines were excluded; nothing outside prompt/callout lines was saved.

## Fixture List

| Raw Fixture | Expected Fixture | Width | Origin | What It Tests |
| --- | --- | --- | --- | --- |
| `pi_tui_w64_raw.txt` | `pi_tui_w64_expected.txt` | 64 | Pi `Markdown(padX=1, padY=0)` | Full viewport right-padding (blank lines are 64 spaces!), CJK wrap, English wrap, mixed CJK/code/path/URL mid-token wrap, bullet/nested/task/ordered lists, `│ ` blockquote, fenced code block (Pi-wrapped inside fence!), box-drawing table |
| `pi_tui_w64_raw_trimmed.txt` | `pi_tui_w64_expected.txt` | 64 | Same, right-trimmed | Same as above without trailing spaces |
| `pi_tui_w108_raw.txt` | `pi_tui_w108_expected.txt` | 108 | Pi `Markdown(padX=1, padY=0)` | Wide-pane right-padding (blank lines are 108 spaces), CJK mid-word break (`如\n何`), wide lists/blockquote/code/table |
| `pi_tui_w108_raw_trimmed.txt` | `pi_tui_w108_expected.txt` | 108 | Same, right-trimmed | Same as above without trailing spaces |
| `pi_tui_w64_midline_selection.txt` | `pi_tui_w64_midline_expected.txt` | 64 | Slice of `pi_tui_w64_raw_trimmed.txt` | Mid-line mouse selection: line 1 has 0 leading spaces, line 2 has 1 leading space |
| `pi_tui_cjk_heading_hr_w64_raw.txt` | `pi_tui_cjk_heading_hr_w64_expected.txt` | 64 | Pi `Markdown(padX=1, padY=1)` | Heading without `#`, `─` HR (62 chars), fullwidth `，` and `：` at continuation line start, URL break right after literal `-` (`keyboard-\nshortcuts`) |
| `pi_tui_cjk_heading_hr_w108_raw.txt` | `pi_tui_cjk_heading_hr_w108_expected.txt` | 108 | Pi `Markdown(padX=1, padY=1)` | Same at 108 cols (`─` HR capped at 80 chars, `：` at line start) |
| `pi_tui_pad2_w60_raw.txt` | `pi_tui_pad2_w60_expected.txt` | 60 | Pi `Markdown(padX=2, padY=0)` | Uniform 2-space outer margin on narrow CJK prose |
| `agy_tui_editor_w108_raw.txt` | `agy_tui_editor_w108_expected.txt` | 108 | `agy 1.6.4` PTY prompt editor | `> ` prompt prefix + 2-space hanging continuation indent, mixed CJK/English/path/URL |
| `agy_tui_callout_w64_raw.txt` | _(preserve conservatively)_ | 64 | `agy 1.6.4` PTY callout box | ` ┃ ` (space + U+2503 + space) heavy-bar gutter on wrapped UI notice |

## Notes on Conservative Expectations
- **Fenced code blocks**: `pi_tui_w64_expected.txt` preserves every line break inside ```` ```lua ```` verbatim, even though Pi itself hard-wrapped the long URL string inside the fence at column 64. Smart Copy must never attempt to rewrite fenced code blocks.
- **Box-drawing tables & `│ ` blockquotes**: Preserved verbatim (Pi converts Markdown `> ` quotes to `│ ` borders and `| ... |` tables to Unicode box-drawing tables).
- **`agy` `w=64` editor line**: Excluded because the startup notice toast overlaid the editor line in the minimal VT capture script; only clean, verified captures (`agy` `w=108` editor and `agy` `w=64` callout) are stored.
