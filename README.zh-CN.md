# Rex Smart Copy

面向 macOS [Rex](https://www.superlogical.com/rex) 终端的智能复制插件。专门解决在 Rex 中运行 TUI AI 编程助手（如 **Pi**、**Antigravity CLI**）时，鼠标框选复制会保留 TUI 软换行硬回车与续行缩进的问题。

本插件完全基于 Rex 官方 Lua 插件机制实现，**不修改 Rex 本体**，也不依赖任何特定 Agent。

[English README](README.md)

---

## 核心特性

- **纯本地、纯 Lua 5.1**：核心转换逻辑位于 [`lua/rex_smart_copy/`](lua/rex_smart_copy/)，无外部依赖、无网络请求、无 LLM 调用，兼容 Rex 1.0.1 内嵌的 **Lua 5.1**（`jit == nil`）及 LuaJIT / Lua 5.5。
- **零剪贴板内容日志**：绝不打印、记录或落盘任何剪贴板正文。`rex.action` 返回值和可选日志（默认 `log = false`）只包含数值/布尔元数据（`changed`、`raw_bytes`、`out_bytes`、`raw_lines`、`out_lines`、`cols`）。
- **默认不抢占任何快捷键**：遵循 Rex 插件市场规范，`key` 默认为 `nil`（仅注册 `smart_copy` 命令面板动作）；推荐在配置中显式绑定无冲突的 **`Cmd+Option+C`（`alt+cmd+c`）**，完全保留原生 `Cmd+C`（`pane.copy`）和 `Cmd+Shift+C`（`pane.copy_mode.enter`）。
- **保守策略（宁留不断错）**：无法确定换行是否为 TUI 自动折行时保留原换行；遇到围栏代码块、未加围栏代码、表格、标题、分隔线、引用块边框（`│ ` / ` ┃ `）或非 UTF-8 二进制内容时保守保留原样。
- **写前复核与保守失败策略**：
  - 转换后与原文一致时不调用 `pbcopy`，保护剪贴板中的富文本等附加格式。
  - 遇到 NUL 字节或非法 UTF-8 序列时直接跳过，不改写剪贴板。
  - 确需写回时会在调用 `pbcopy` 前再次执行 `pbpaste` 复核；若剪贴板已在转换期间变化（`skipped = "clipboard_changed"`）或复核失败，则跳过写入，避免覆盖新复制内容。注意：**二次读取与 `pbcopy` 之间仍存在极短的非原子时间窗口，且无法识别“同文不同富文本格式”的替换**。
  - 区分“尚未尝试写入”与“写入已发出但结果未知”：读取/复核/转换/`pbcopy` 启动失败时提示 `(clipboard preserved)`；若 `pbcopy` 已启动后超时或返回非零退出码，则提示 `(clipboard state unknown; write was attempted)`，**绝不宣称原剪贴板已保留，也不会盲目回写旧文本**。
  - 错误信息、日志与返回值均绝不包含剪贴板正文。

---

## 环境要求与实测兼容版本

| 组件 | 实测版本 / 路径 | 说明 |
| --- | --- | --- |
| macOS `Rex.app` | `1.0.2` (build `2522`) | `/Applications/Rex.app` |
| `rex` CLI / Server | `1.0.1` (`fd6318a2`, API rev `31`) | 内嵌纯 **`Lua 5.1`**（`jit == nil`） |
| 剪贴板工具 | `/usr/bin/pbpaste`, `/usr/bin/pbcopy` | macOS 系统内置 |
| 本地测试 Lua（可选） | `luajit 2.1` / `lua 5.5.1` | 仅用于运行 [`tests/`](tests/) 自动化测试 |
| 实测 TUI 样本来源 | Pi `1.12.0`、`agy 1.6.4` | Codex `0.180.0` 已安装但暂未采集实测样本 |

### Rex 1.0.1 关键实测差异（与在线文档相比）

- **标准库精简**：`utf8`、`bit`、`buffer`、`string.pack`、`table.move`、`table.pack`、`table.unpack` 在 Rex 1.0.1 中均为 `nil`；`io.popen` 和 `os.execute` 会报错并要求改用 `rex.exec`。
- **无内置剪贴板 / Toast API**：`rex.clipboard`、`rex.profile`、`rex.exec.session` 均为 `nil`，且没有原生客户端 toast/HUD 通知接口。
- **Rex Server 缺少区域环境变量**：服务进程（如 `Rex.app` 启动的后台进程）`PATH=/usr/bin:/bin:/usr/sbin:/sbin`，且**未设置 `LANG` / `LC_ALL` / `LC_CTYPE`**。因此插件始终使用绝对路径 `/usr/bin/pbpaste`、`/usr/bin/pbcopy`，并显式传入 `env = { LANG = "en_US.UTF-8", LC_CTYPE = "UTF-8" }`（实测 `rex.exec` 会合并到已有环境，保留 `PATH` 和 `HOME`）。
- **`rex.exec` 是带 `__call` 元方法的 table**：在 Rex 1.0.1 中，`type(rex.exec) == "table"`（因为上面挂载了 `rex.exec.start`），不能用 `type(rex.exec) == "function"` 判断可用性，须通过 `getmetatable(v).__call` 检查可调用性（插件已内置 `is_callable` 辅助函数）。
- **`rex.client.perform` 不可直接调用**：在 Rex 1.0.1 中，`rex.client.perform` 在 `init.lua` 加载期、`rex.action` 执行期和 `rex do` 中均为 `nil`（`rex.client` 上仅存在 `queue`）。如需同步触发客户端动作，只能通过 `rex.call("client.perform", { client_id = ..., action = ..., ... })` 尝试。
- **`rex.on` 仅用于 `rex do`**：在 `init.lua` 中使用 `rex.on("terminal.selection_copied", ...)` 会发出警告且不会触发。相比后台常驻监听，`init.lua` 注册显式 `rex.action` + 快捷键无竞态、零常驻进程。

---

## 目录结构

```text
rex-smart-copy/
├── .gitignore
├── LICENSE                            # MIT 许可证
├── README.md                          # 英文文档（插件市场规范顺序）
├── README.zh-CN.md                    # 中文文档
├── init.lua                           # 插件入口（支持 require("plugins.smart-copy") 与 rexpkg）
├── lua/rex_smart_copy/                # 纯 Lua 5.1 七模块无环核心（零 Rex 依赖）
│   ├── utf8.lua                       # UTF-8 解码、东亚宽度、规范字符集与 O(L) 裁剪
│   ├── token.lua                      # Token 提取、URL/路径与小数/词内断点判断
│   ├── inline.lua                     # 行内赋参/调用/反引号、元叙述豁免与 CLI 续行
│   ├── classify.lua                   # 行分类、ATX 标题、代码打分与 explain_code_score
│   ├── layout.lua                     # 边距剥离、围栏/块识别、定界符与代码密度分析
│   ├── boundary.lua                   # 边界决策引擎与零开销诊断记录
│   └── unwrap.lua                     # 5 阶段流水线入口：smart_copy / diagnose / format_diagnostics
├── plugin/
│   └── rex_smart_copy_plugin.lua      # Rex Lua 插件封装（M.setup / M.run）
├── scripts/
│   ├── install.sh                     # 可选幂等安装脚本（自动备份、标记块写入、校验与回滚）
│   └── uninstall.sh                   # 可选卸载脚本（仅移除受管标记块，自动备份与重载）
├── fixtures/                          # 真实 Pi / Antigravity CLI 换行样本与预期结果
│   ├── README.md                      # 英文样本说明
│   ├── README.zh-CN.md                # 中文样本说明
│   └── *.txt                          # 原始与预期样本文件
└── tests/                             # 模块化自动化测试套件
    ├── run_tests.lua                  # 总运行器（编排下列 test_*.lua 模块）
    ├── test_utf8.lua
    ├── test_token.lua
    ├── test_inline.lua
    ├── test_code.lua
    ├── test_layout.lua
    ├── test_boundary.lua              # 含 unwrap.diagnose / format_diagnostics 测试
    ├── test_invariants.lua            # 5 项不变量（含 golden_baseline 与可选本地快照对比）
    ├── golden_baseline.lua            # 可分发双哈希黄金基线
    ├── test_fixtures.lua              # 真实 Pi / agy 样本回归
    ├── test_plugin.lua                # 插件层测试（默认无键位、入口、竞态、失败策略、隐私）
    └── recognition.lua                # 上下文边界识别基准（1,547 项开发集 + 压力集）
```

---

## 安装、配置与卸载

### 为什么推荐 `Cmd+Option+C` 而不是 `Cmd+Shift+C`？

在 Rex for Mac 中，**`Cmd+Shift+C`（`shift+cmd+c`）是默认快捷键，绑定到 `pane.copy_mode.enter`（进入 Copy Mode）**。因此插件默认不绑定任何快捷键（`key = nil`），推荐显式配置无冲突的 **`Cmd+Option+C`（`alt+cmd+c`）**。

其他无冲突备选：`ctrl+cmd+c`（`Cmd+Ctrl+C`）、`ctrl+shift+c`（`Ctrl+Shift+C`）。

### 方式一：通过 `rexpkg` 安装（上架市场后可用）

```bash
rexpkg install smart-copy
```

在 `~/.config/rex/rexpkg/options.lua` 中按需绑定快捷键：

```lua
return {
  ["smart-copy"] = {
    key = "alt+cmd+c",
  },
}
```

然后执行 `rex config reload`。

### 方式二：手动克隆安装（即刻可用）

```bash
git clone https://github.com/gr00v1n/rex-smart-copy ~/.config/rex/plugins/smart-copy
```

在 `~/.config/rex/init.lua` 中加入：

```lua
-- 推荐：绑定无冲突的 Cmd+Option+C
require("plugins.smart-copy").setup{ key = "alt+cmd+c" }

-- 或仅注册命令面板动作，不绑定任何快捷键：
-- require("plugins.smart-copy").setup()
```

校验并重载配置：

```bash
rex config check && rex config reload
```

### 方式三：使用可选脚本（受管标记块 + 自动备份/回滚）

```bash
# 预览将要写入的受管配置块（不修改任何文件）
./scripts/install.sh --dry-run

# 使用推荐快捷键 alt+cmd+c 安装并重载 Rex 配置
./scripts/install.sh

# 或自定义快捷键（如 ctrl+cmd+c）
./scripts/install.sh --key ctrl+cmd+c
```

安装脚本的行为：
1. 修改前先创建备份目录 `~/.config/rex/backups/smart-copy-<UTC时间戳>/`：
   - 若 `init.lua` 已存在，复制原文件为 `init.lua`；
   - 若 `init.lua` 原本不存在，写入 `init.lua.absent` 标记；
   - 对 `~/Library/Application Support/com.superlogical.rex/Shortcuts/shortcuts.json` 做**只读快照**（`shortcuts.json.readonly`）并记录 SHA-256 到 `backup-meta.txt`，**绝不修改**原 `shortcuts.json`。
2. 仅通过标记注释 `-- >>> rex-smart-copy begin` / `-- <<< rex-smart-copy end` 在 `~/.config/rex/init.lua`（或 `$REX_CONFIG`）中幂等插入/更新配置块，保留你已有的其他 Lua 配置和文件权限。若检测到损坏或重复的标记块，会直接中止而不改动文件。
3. 自动执行 `rex config check`；若校验失败，**自动从备份回滚**。
4. 自动执行 `rex config reload` 使配置立即生效。

### 插件可配置项（`setup(opts)`）

| 选项 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `key` | `string \| nil` | `nil` | 可选的 Rex 快捷键（如 `"alt+cmd+c"`）；默认不绑定任何快捷键 |
| `action_name` | `string` | `"smart_copy"` | 注册的 `rex.action` 名称 |
| `title` | `string` | `"Smart Copy (Unwrap TUI)"` | 命令面板显示标题 |
| `description` | `string` | `"Unwrap soft-wrapped TUI prose..."` | 命令面板说明 |
| `category` | `string` | `"Clipboard"` | 命令面板分类 |
| `keywords` | `string` | `"copy unwrap smart tui markdown wrap"` | 命令面板搜索关键词 |
| `timeout` | `number` | `5` | `pbpaste` / `pbcopy` 子进程超时时间（秒） |
| `preserve_on_error` | `boolean` | `true` | 仅在**尚未尝试写入**前失败时于错误信息中注明 `(clipboard preserved)`；若 `pbcopy` 已发出后超时或退出非零，则始终提示 `(clipboard state unknown; write was attempted)`，且不会盲目回写旧文本 |
| `bind` | `boolean` | `true` | 当设置了 `key` 时，是否自动执行 `rex.bind(key, action_name)` |
| `auto_copy_selection` | `boolean` | `false` | **实验性，默认关闭（fail-closed）**。启用后会在 `ctx.client_id` 存在时先通过 `rex.call("client.perform", ...)` 尝试调用 `pane.copy`。请求发出前缺少 `client_id` 或 `rex.call` 不可用时报告 `(clipboard preserved)`；**请求一旦发出**，由于 `client.perform` 超时不会通知或取消客户端执行，任何异常、`nil` / `timeout` 或失败/拒绝回执都会立即中止并报告 `(aborted; clipboard state unknown)`（不调用 `pbpaste` / `pbcopy`，也不回写）。此外 `performed_by` 仅证明客户端执行了动作，不证明存在选区或剪贴板已更新；无选区行为尚未实机验证，请保持默认关闭 |
| `log` | `boolean` | `false` | 设为 `true` 时仅向 `rex.log` 输出字节数/行数/列宽等元数据，绝不包含正文 |
| `lua_root` | `string \| nil` | 自动推导 | 指向 `lua/` 目录，幂等前置到 `package.path` |

### 卸载与回滚

手动安装卸载：删除 `~/.config/rex/init.lua` 中的 `require("plugins.smart-copy")...` 行并删除 `~/.config/rex/plugins/smart-copy`，执行 `rex config reload`。

脚本安装卸载：

```bash
# 预览卸载操作
./scripts/uninstall.sh --dry-run

# 仅移除受管标记块（若最初 init.lua 不存在且移除后为空，会自动删除 init.lua）
./scripts/uninstall.sh

# 即使原本有空文件，移除后若为空也一并删除
./scripts/uninstall.sh --remove-empty
```

如需手动从备份还原 `init.lua`：

```bash
cp -p ~/.config/rex/backups/smart-copy-<UTC时间戳>/init.lua ~/.config/rex/init.lua
rex config check && rex config reload
```

---

## 使用方式

1. **推荐流程（零侵入原生复制）**：
   - 鼠标选中 TUI 文本 → 按 **`Cmd+C`** 正常复制原始内容；
   - 再按你配置的快捷键（如 **`Cmd+Option+C`** / `alt+cmd+c`），插件会读取剪贴板、结合当前终端列宽（`com.superlogical.terminal.size`）智能去除 TUI 软换行与续行缩进并写回剪贴板；
   - 按 **`Cmd+V`** 粘贴得到整理后的文本。
2. **命令面板**：按 `Cmd+Shift+P`，搜索并执行 **`Smart Copy (Unwrap TUI)`**。
3. **命令行调用**：
   ```bash
   rex do smart_copy --json
   ```
   返回示例（仅含元数据，不含剪贴板正文）：
   ```json
   { "changed": true, "raw_bytes": 90, "out_bytes": 84, "raw_lines": 3, "out_lines": 1, "cols": 131 }
   ```
   只读连通性自检（仅执行 `/usr/bin/true`，**不读写剪贴板**）：
   ```bash
   rex do smart_copy probe=true --json
   ```
   ```json
   { "cols": 131, "exec_ok": true, "exec_type": "table", "probe": true }
   ```

> **提示**：由于 Rex 1.0.1 没有公开的原生 toast/HUD 通知 API，快捷键触发后界面不会弹出提示框。如需排查是否生效，可先将 `log = true` 或直接运行 `rex do smart_copy --json` 查看元数据。

---

## 启用前后的复制结果对比

### 示例 1：中文长段落（含中段起选导致的非对称缩进）

**启用前（原生 `Cmd+C`）：**

```text
热气从锅
  沿升起，混着豆浆和油条的气味。新的
  一天已经开始。
```

**启用后（`Cmd+C` → `Cmd+Option+C`）：**

```text
热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。
```

### 示例 2：Pi `1.12.0` 窄窗口（`w=64`）标题、分隔线、全角标点与 URL 断行

来源样本：[`fixtures/pi_tui_cjk_heading_hr_w64_raw.txt`](fixtures/pi_tui_cjk_heading_hr_w64_raw.txt) → [`pi_tui_cjk_heading_hr_w64_expected.txt`](fixtures/pi_tui_cjk_heading_hr_w64_expected.txt)

**启用前（注意 `不存在\n，需新建`、`官方文档\n：https://...` 与 `keyboard-\nshortcuts`）：**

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

**启用后（保留标题、分隔线、编号列表、连字符 `keyboard-shortcuts` 及中英文空格）：**

```text
标题：终端复制换行问题

热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小店已经坐满了早起的上班族和附近居民。

──────────────────────────────────────────────────────────────

1. 配置文件路径：/Users/alice/.config/rex/init.lua（当前不存在，需新建）。
2. 官方文档：https://www.superlogical.com/rex/docs/customize/keyboard-shortcuts?ref=smart-copy#writing-keys，说明 shift+cmd+c 默认绑定到 pane.copy_mode.enter。
```

### 示例 3：Pi `1.12.0` 复合排版（段落、列表、嵌套、引用、代码块、表格）

来源样本：[`fixtures/pi_tui_w64_raw_trimmed.txt`](fixtures/pi_tui_w64_raw_trimmed.txt) → [`pi_tui_w64_expected.txt`](fixtures/pi_tui_w64_expected.txt)

- **中英文混排段落 / 路径 / URL**：自动合回单段，且长路径与 URL 内不插入多余空格。
- **无序 / 嵌套 / 任务 / 有序列表**：各列表项独立保留，悬挂缩进的续行正确合并回对应项。
- **围栏代码块（` ```lua `）**：**原样保留所有换行与相对缩进**，即便 Pi 自身在 `w=64` 下强行把代码内超长 URL 折断也不擅自改写。
- **Unicode 制表符表格（`┌─┬─┐` / `│ ... │`）与 `│ ` 引用块**：原样保留所有行和列边框。

### 示例 4：Antigravity CLI（`agy 1.6.4`）输入框续行（`w=108`）

来源样本：[`fixtures/agy_tui_editor_w108_raw.txt`](fixtures/agy_tui_editor_w108_raw.txt) → [`agy_tui_editor_w108_expected.txt`](fixtures/agy_tui_editor_w108_expected.txt)

**启用前：**

```text
> 热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小店已经坐满了早起的上班族。This is a long
  English draft line with /Users/alice/projects/rex/plugin/lua/rex_smart_copy/unwrap.lua and
  https://www.superlogical.com/rex/docs/reference/lua?section=extensions-to-lua-51
```

**启用后：**

```text
> 热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小店已经坐满了早起的上班族。This is a long English draft line with /Users/alice/projects/rex/plugin/lua/rex_smart_copy/unwrap.lua and https://www.superlogical.com/rex/docs/reference/lua?section=extensions-to-lua-51
```

### 行内参数、函数调用与保留结构

- **智能拼接**：支持行内赋值（`width=80`、`timeout=5`）、平衡函数/方法调用（`print(value)`、`console.\nlog(x)`）、行内 CLI 命令续行（`python -m\n pip install -U pip ...`）、小数/版本号断行（`0.\n55`、`v1.\n2`）、行尾 `.`/`...` 后紧跟中文避头标点（`...\n、lua/...`）以及中文紧邻路径/URL/参数（`unwrap.\nlua`、`/tmp/s4-state.\njson、`、`--max-\nretries`）。完整 ASCII URL 或路径后接中文正文时自动补单个空格；中文 URL 在 `/`/`?`/`=` 后或中文字符中断行时保持无空格直拼。
- **结构保留**：原样保留围栏代码块（反引号、波浪号及未闭合围栏，含有效行尾空格/Tab/空白行）、未加围栏的代码/YAML/Shell 提示符（含中文标识符赋值与调用、独立 `pwd`/`whoami` 以及 YAML 嵌套列表）、Markdown 与 Unicode 制表符表格、标题、分隔线、`│ ` / ` ┃ ` 竖线引用与提示框、列表项边界（含重新编号的有序子列表与多层嵌套树）、独立计数行（`Node 22.\n2 packages...`）以及相互独立的 URL 或本地绝对路径（`/Users/...`、`~/...`、`./...`、`../...`）。

---

## 独立纯 Lua 库与自动化测试

核心转换引擎 [`lua/rex_smart_copy/`](lua/rex_smart_copy/) 零 Rex 依赖，可在 Lua 5.1、LuaJIT 与 Lua 5.3–5.5 中直接独立调用，采用严格单向的七模块无环依赖（`utf8` → `token` → `inline` → `classify` → `layout` → `boundary` → `unwrap`）：

```lua
package.path = "/path/to/rex-smart-copy/lua/?.lua;" .. package.path
local unwrap = require("rex_smart_copy.unwrap")
local cleaned = unwrap.smart_copy(raw_text, { cols = 80 })

-- 仅开发排查用的边界诊断（smart_copy 中零额外开销；不触碰剪贴板或文件）：
local report = unwrap.diagnose(raw_text, { cols = 80 })
print(unwrap.format_diagnostics(report))
```

运行自动化测试（`tests/run_tests.lua` 编排 `test_utf8`、`test_token`、`test_inline`、`test_code`、`test_layout`、`test_boundary`、`test_invariants`、`test_fixtures` 与可分发的 `golden_baseline.lua` 摘要表）：

```bash
luajit tests/run_tests.lua && lua tests/run_tests.lua
luajit tests/test_plugin.lua && lua tests/test_plugin.lua
rex do tests/run_tests.lua
rex do tests/test_plugin.lua
lua tests/recognition.lua . check
```

最新验证结果（LuaJIT 2.1、Lua 5.5.1 与 Rex 内嵌 Lua 5.1 一致）：

- `tests/run_tests.lua`（模块化行为测试、5 项不变量与可分发 `tests/golden_baseline.lua` 双哈希黄金基线、语言/大小写无关小数 vs 计数行判断、句末与三行短内行二次粘贴幂等、行中短语起选与宽视口中英文专有名词续行、完整相邻边界诊断、完整 ASCII URL/路径与中文正文空格、O(N) 列表折行统计及真实 TUI 样本回归）：公开克隆下为 **`135 passed, 0 failed, 1 skipped`**（不存在本地重构前快照时自动跳过该可选对比项；连同插件测试合计 **`150` 通过 + `1` 跳过**），存在本地重构前快照时为 **`136 passed, 0 failed`**（本地合计 **`151`**）。
- `tests/test_plugin.lua`（默认 `key = nil`、`init.lua` 入口、写前剪贴板复核、`auto_copy_selection` fail-closed 与请求发出后状态未知提示、写入超时文案、UTF-8/NUL 保护、`probe=true` 与零正文泄露断言）：**`15 passed, 0 failed`**。
- `tests/recognition.lua . check`（上下文边界识别基准）：开发集 **`1,547 / 1,547` 精确匹配**（`0` 漏合、`0` 误合、`0` 仅空格差异、`0` 非幂等）；压力集 `word-wrap` **`98/115`**（`0` 误合），`mixed` **`21/21`**（`0` 漏合、`0` 误合）。
- 真实 `@earendil-works/pi-tui` `Markdown` 渲染回归（12 段技术文案 × 3 种布局 × 13 档列宽 `42..131`，Rex Lua 5.1）：**`281 / 281` 精确且幂等**。
- 性能（Rex 内嵌 Lua 5.1，线性 O(N)/O(L)）：40 行中文段落约 `31.6 ms`；超长单行尾缀/裁剪压测（`n = 2048 | 4096 | 8192`）呈 ~2× 线性扩展（如 `('a'):rep(n)..'\nnext'`：`23.3 | 44.0 | 87.9 ms`）；640 项折行列表（`cols=147`）约 `243.2–338.5 ms`。

---

## 已知限制与可能发生错误合并的场景

1. **需要两步操作**：由于 `auto_copy_selection` 默认关闭（避免未验证的 `pane.copy` 误清剪贴板），当前流程是先 `Cmd+C` 再触发 Smart Copy。
2. **无原生 Toast / HUD 反馈**：Rex 1.0.1 未提供公开 toast API，触发后无弹窗提示。如需排查状态，可开启 `log = true` 或运行 `rex do smart_copy --json`。
3. **写前复核非原子**：在 `pbcopy` 前再次执行 `pbpaste` 可避免覆盖转换期间已变化的内容，但复核与写回之间仍存在极短的非原子窗口，且无法识别“同文不同富文本格式”的替换。
4. **纯文本 UTF-8 写回**：当文本确实被改写时，通过 `/usr/bin/pbcopy` 写回只会保留纯文本 UTF-8，不保留原有 RTF/HTML 富文本样式；当文本无需改写、剪贴板已变或不是合法 UTF-8 时不会调用 `pbcopy`，原剪贴板完全不受影响。
5. **保守保留围栏代码块与竖线引用**：围栏代码块绝不展开换行（即便 Pi 在 `w=64` 等窄窗口下于围栏内强制折行）。`│ `（U+2502）引用块与 ` ┃ `（U+2503）提示框无论单选还是整篇复制均保留前缀与换行。
6. **围栏内行尾空白与视口填充的取舍**：围栏代码块内的行尾空格、Tab 与空白行默认原样保留；仅当整段选区每行都以 ASCII 空格补齐到固定屏幕宽度 `W >= 40`（且无行尾 Tab）时，剥离对齐到 `W` 的 ASCII 空格填充（此时若源码行尾空格恰好补满至 `W`，无法与 TUI 填充区分）。
7. **纯文本折行的固有歧义**：诗歌、歌词、宽度贴近列宽的刻意对齐无围栏文本，或在精确行宽处断于大写单词前的含空格路径（如 `.../Current/Rex\nServer.app/...`），在缺少文件系统或语义信息时仍可能出现误合并或保守保留。
8. **尚未采集样本的 Agent/视图**：Codex CLI（`0.180.0`）换行样本与窄窗口下的 Antigravity CLI 输入框/表格/代码块回复样本尚未收录为 fixtures。

---

## 许可证

[MIT](LICENSE)
