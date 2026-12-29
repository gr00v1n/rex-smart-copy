# TUI 换行样本集（Fixtures）

[English](README.md)

以下样本于 2026-12-29 在本地采集，未调用任何 LLM API、未修改用户配置，也未读取隐私窗格内容。

## 样本来源
- **Pi (`pi 1.12.0`)**：直接使用本地安装的 `@earendil-works/pi-coding-agent` 依赖 `@earendil-works/pi-tui` 的 `Markdown` 组件渲染（`outputPad = 1` 对应 `AssistantMessageComponent` 默认值；`paddingY = 1` 对应 `UserMessageComponent`；`outputPad = 2` 用于测试更宽的外边距）。已剥离 OSC 8 超链接与 ANSI SGR 转义序列，以匹配从 Rex 复制的纯文本。
- **Antigravity CLI (`agy 1.6.4`)**：在隔离的 `python3` PTY 中运行 `agy --no-server` 采集，未发送任何 LLM 提示词（仅在输入框中键入草稿文本，并保留启动提示框）。已排除个人邮箱行，未保存输入框与提示框之外的任何内容。

## 样本清单

| 原始样本 | 预期输出样本 | 列宽 | 来源 | 测试内容 |
| --- | --- | --- | --- | --- |
| `pi_tui_w64_raw.txt` | `pi_tui_w64_expected.txt` | 64 | Pi `Markdown(padX=1, padY=0)` | 满视口宽右侧空格填充（空行含 64 个空格）、中文折行、英文折行、中英文/代码/路径/URL 词内折行、无序/嵌套/任务/有序列表、`│ ` 引用块、围栏代码块（Pi 在窄窗口下会于围栏内强制折行）、Unicode 制表符表格 |
| `pi_tui_w64_raw_trimmed.txt` | `pi_tui_w64_expected.txt` | 64 | 同上（已去行尾空格） | 与上一行相同，但不含行尾填充空格 |
| `pi_tui_w108_raw.txt` | `pi_tui_w108_expected.txt` | 108 | Pi `Markdown(padX=1, padY=0)` | 宽窗口右侧空格填充（空行含 108 个空格）、中文词中断行（`如\n何`）、宽窗口列表/引用块/代码块/表格 |
| `pi_tui_w108_raw_trimmed.txt` | `pi_tui_w108_expected.txt` | 108 | 同上（已去行尾空格） | 与上一行相同，但不含行尾填充空格 |
| `pi_tui_w64_midline_selection.txt` | `pi_tui_w64_midline_expected.txt` | 64 | 截取自 `pi_tui_w64_raw_trimmed.txt` | 行中鼠标起选：第 1 行 0 前导空格，第 2 行保留 1 个前导空格 |
| `pi_tui_cjk_heading_hr_w64_raw.txt` | `pi_tui_cjk_heading_hr_w64_expected.txt` | 64 | Pi `Markdown(padX=1, padY=1)` | 无 `#` 渲染标题、`─` 分隔线（62 字符）、续行行首全角 `，` 与 `：`、紧接字面连字符后的 URL 断行（`keyboard-\nshortcuts`） |
| `pi_tui_cjk_heading_hr_w108_raw.txt` | `pi_tui_cjk_heading_hr_w108_expected.txt` | 108 | Pi `Markdown(padX=1, padY=1)` | 同上，108 列宽（`─` 分隔线封顶 80 字符，`：` 位于续行行首） |
| `pi_tui_pad2_w60_raw.txt` | `pi_tui_pad2_w60_expected.txt` | 60 | Pi `Markdown(padX=2, padY=0)` | 窄窗口中文正文上的统一 2 空格外边距 |
| `agy_tui_editor_w108_raw.txt` | `agy_tui_editor_w108_expected.txt` | 108 | `agy 1.6.4` PTY 输入框 | `> ` 提示符前缀 + 2 空格悬挂续行缩进，中英文/路径/URL 混排 |
| `agy_tui_callout_w64_raw.txt` | _（保守保留原样）_ | 64 | `agy 1.6.4` PTY 提示框 | 折行界面提示文本上的 ` ┃ `（空格 + U+2503 + 空格）粗竖线边框 |

## 保守预期说明
- **围栏代码块**：`pi_tui_w64_expected.txt` 原样保留 ```` ```lua ```` 内的每一个换行，即使 Pi 本身在第 64 列处强行折断了代码块内的长 URL 字符串。Smart Copy 绝不擅自改写围栏代码块内的换行。
- **Unicode 制表符表格与 `│ ` 引用块**：原样保留（Pi 会将 Markdown `> ` 引用转为 `│ ` 边框，将 `| ... |` 表格转为 Unicode 制表符表格）。
- **`agy` `w=64` 输入框行**：由于在极简 VT 解析脚本中启动提示浮层覆盖了输入框行，因此未收录该行；仅保留干净且已核实的采集结果（`agy` `w=108` 输入框与 `agy` `w=64` 提示框）。
