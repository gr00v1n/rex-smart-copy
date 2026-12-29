-- Single-line classification, fence/table/heading/list/blockquote parsers,
-- and decomposed code-likeness scoring for Rex Smart Copy.
-- Depends on `utf8`, `token`, and `inline`. Pure Lua (5.1 / LuaJIT / 5.3-5.5).

local u = require("rex_smart_copy.utf8")
local tok = require("rex_smart_copy.token")
local inline = require("rex_smart_copy.inline")

local M = {}

local byte = string.byte
local sub = string.sub

-- Backward-compatible re-exports.
M.trim_trailing_ws = u.trim_trailing_ws
M.trim_ws = u.trim_ws
M.starts_with_url = tok.starts_with_url
M.starts_with_path_root = tok.starts_with_path_root
M.is_meta_prose_eq = inline.is_meta_prose_eq
M.inspect_inline_head = inline.inspect_inline_head
M.is_assign_expr = inline.is_assign_expr

-- Measure leading whitespace (spaces/tabs) in terminal columns.
function M.split_indent(line, tab_width)
  tab_width = tab_width or 4
  local ws, rest = line:match("^([ \t]*)(.*)$")
  ws = ws or ""
  rest = rest or ""
  local cols = ws ~= "" and u.display_width(ws, tab_width) or 0
  return ws, cols, rest
end

function M.is_blank(line)
  return line:match("^[ \t]*$") ~= nil
end

-- Detect a CommonMark-style fenced code delimiter (``` or ~~~, 3+ chars).
function M.parse_fence(line)
  local trimmed = line:match("^[ \t]*(.*)$") or ""
  local ticks, rest = trimmed:match("^(```+)(.*)$")
  if ticks then
    return "`", #ticks, rest
  end
  local tildes, trest = trimmed:match("^(~~~+)(.*)$")
  if tildes then
    return "~", #tildes, trest
  end
  return nil
end

-- Detect box-drawing horizontal/table border lines.
function M.is_box_border_line(line)
  local trimmed = u.trim_ws(line)
  if trimmed == "" then
    return false
  end
  local box_horiz, box_joint, other = 0, 0, 0
  local pos, len = 1, #trimmed
  while pos <= len do
    local cp, next_pos = u.decode_at(trimmed, pos)
    if cp == 0x2500 or cp == 0x2501 or cp == 0x2550
      or cp == 0x2504 or cp == 0x2505 or cp == 0x2508 or cp == 0x2509
      or cp == 0x254C or cp == 0x254D
    then
      box_horiz = box_horiz + 1
    elseif u.is_box_drawing(cp) then
      box_joint = box_joint + 1
    elseif cp == 0x20 or cp == 0x09 then
      -- ignore inner spaces
    else
      other = other + 1
    end
    pos = next_pos
  end
  return other == 0 and (box_horiz >= 3 or (box_horiz >= 1 and box_joint >= 2))
end

-- Detect horizontal rules (Markdown or box-drawing).
function M.is_hr(line)
  local trimmed = u.trim_ws(line)
  if trimmed == "" then
    return false
  end
  local compact = trimmed:gsub("[ \t]+", "")
  if #compact >= 3 and (
    compact:match("^%-+$")
    or compact:match("^%*+$")
    or compact:match("^_+$")
  ) then
    return true
  end
  return M.is_box_border_line(trimmed)
end

-- Detect Markdown ATX heading (# .. ######) per CommonMark Section 4.2.
function M.is_heading(line, tab_width)
  local ws, indent_cols, rest = M.split_indent(line, tab_width)
  if ws:find("\t", 1, true) or indent_cols > 3 then
    return false
  end
  local h_len, rlen = 0, #rest
  while h_len < rlen and byte(rest, h_len + 1) == 0x23 do
    h_len = h_len + 1
    if h_len > 6 then
      return false
    end
  end
  if h_len == 0 then
    return false
  end
  if h_len == rlen then
    return true
  end
  local nb = byte(rest, h_len + 1)
  return nb == 0x20 or nb == 0x09
end

-- Detect Markdown table separator row like `| --- | :---: | ---: |`.
function M.is_md_table_separator(line)
  local trimmed = u.trim_ws(line)
  if not trimmed:find("|", 1, true) then
    return false
  end
  local inner = trimmed:gsub("^|", ""):gsub("|$", "")
  local cells, has_dash = 0, false
  for part in (inner .. "|"):gmatch("([^|]*)|") do
    local p = u.trim_ws(part)
    if p == "" or not p:match("^:?%-+:?$") then
      return false
    end
    if p:find("-", 1, true) then
      has_dash = true
    end
    cells = cells + 1
  end
  return has_dash and cells >= 1
end

-- Detect Markdown table row.
function M.is_md_table_row(line)
  local trimmed = u.trim_ws(line)
  if trimmed == "" then
    return false
  end
  if M.is_md_table_separator(trimmed) then
    return true
  end
  local _, pipe_count = trimmed:gsub("|", "")
  return (sub(trimmed, 1, 1) == "|" or sub(trimmed, -1) == "|") and pipe_count >= 2
end

local BOX_VERTS = { "│", "┃", "║", "┆", "┇", "┊", "┋" }

local function starts_with_box_vert(s)
  for _, v in ipairs(BOX_VERTS) do
    if sub(s, 1, #v) == v then
      return v
    end
  end
  return nil
end

function M.count_box_verts(s)
  local count, pos, len = 0, 1, #s
  while pos <= len do
    local cp, next_pos = u.decode_at(s, pos)
    if cp == 0x2502 or cp == 0x2503 or cp == 0x2551
      or cp == 0x2506 or cp == 0x2507 or cp == 0x250A or cp == 0x250B
    then
      count = count + 1
    end
    pos = next_pos
  end
  return count
end

function M.is_box_table_row(line)
  local trimmed = u.trim_ws(line)
  if trimmed == "" then
    return false
  end
  if M.is_box_border_line(trimmed) then
    return true
  end
  local verts = M.count_box_verts(trimmed)
  return verts >= 2 or (verts == 1 and starts_with_box_vert(trimmed) ~= nil)
end

function M.is_tree_line(line)
  return line:find("├──", 1, true) ~= nil
    or line:find("└──", 1, true) ~= nil
    or line:find("├─", 1, true) ~= nil
    or line:find("└─", 1, true) ~= nil
    or line:find("│   ", 1, true) ~= nil
end

function M.parse_blockquote(line, tab_width)
  local ws, indent_cols, rest = M.split_indent(line, tab_width)
  if sub(rest, 1, 1) ~= ">" then
    return 0, "", line, indent_cols
  end
  local depth, p, prefix = 0, rest, ws
  while sub(p, 1, 1) == ">" do
    depth = depth + 1
    prefix = prefix .. ">"
    p = sub(p, 2)
    if sub(p, 1, 1) == " " then
      prefix = prefix .. " "
      p = sub(p, 2)
    end
  end
  return depth, prefix, p, indent_cols
end

local UNICODE_BULLETS = { "•", "◦", "▪", "‣", "⁃" }

function M.parse_list_item(line, tab_width)
  local _, indent_cols, rest = M.split_indent(line, tab_width)
  if rest == "" then
    return nil
  end
  local tmarker, trest = rest:match("^([%-%*%+]%s+%[[ xX]%]%s+)(.*)$")
  if tmarker then
    return {
      kind = "task", marker = tmarker, indent_cols = indent_cols,
      content_indent_cols = indent_cols + u.display_width(tmarker, tab_width), rest = trest,
    }
  end
  local amarker, arest = rest:match("^([%-%*%+]%s+)(.*)$")
  if amarker and arest ~= "" then
    return {
      kind = "unordered", marker = amarker, indent_cols = indent_cols,
      content_indent_cols = indent_cols + u.display_width(amarker, tab_width), rest = arest,
    }
  end
  for _, b in ipairs(UNICODE_BULLETS) do
    if sub(rest, 1, #b) == b then
      local sp, brest = sub(rest, #b + 1):match("^(%s+)(.*)$")
      if sp and brest ~= "" then
        local marker = b .. sp
        return {
          kind = "unordered", marker = marker, indent_cols = indent_cols,
          content_indent_cols = indent_cols + u.display_width(marker, tab_width), rest = brest,
        }
      end
    end
  end
  local digits, delim, sp, orest = rest:match("^(%d%d?%d?%d?)([%.%)])(%s+)(.*)$")
  if digits and orest ~= "" then
    local marker = digits .. delim .. sp
    return {
      kind = "ordered", marker = marker, indent_cols = indent_cols,
      content_indent_cols = indent_cols + u.display_width(marker, tab_width), rest = orest,
    }
  end
  return nil
end

local function count_plain_words(s)
  local n = 0
  for w in s:gmatch("%S+") do
    if w:match("^[%a][%a'%-]*[%,%.%!%?]?$") then
      n = n + 1
    end
  end
  return n
end

function M.is_yaml_kv(line)
  local _, _, rest = M.split_indent(line)
  if rest == "" or rest:match("^https?://") then
    return false
  end
  local key, val = rest:match("^([%a_\"'][%w_%-\"']*)%s*:%s*(.*)$")
  if not key then
    return false
  end
  if val == "" or val:match("^[%{%[%\"'|>]")
    or val == "true" or val == "false" or val == "null" or val == "~"
    or val:match("^%-?%d+%.?%d*$") or val:match("^%S+$")
    or key:match("^\"") or key:match("^'")
  then
    return true
  end
  return false
end

function M.is_json_line(line)
  local _, _, rest = M.split_indent(line)
  if rest == "" then
    return false
  end
  return rest:match('^"[^"]+"%s*:%s*') ~= nil
    or rest:match("^[{},%[%]%(%)%;]+$") ~= nil
    or rest:match('^"[^"]*",?$') ~= nil
end

-- Decomposed code_score helpers.
local STRUCT_END_KW = {
  ["end"] = true, ["end)"] = true, ["end,"] = true, ["end;"] = true,
  ["fi"] = true, ["done"] = true, ["esac"] = true, [";;"] = true,
  ["pass"] = true, ["break"] = true, ["continue"] = true,
  ["else:"] = true, ["try:"] = true, ["finally:"] = true,
  ["default:"] = true, ["return"] = true, ["return;"] = true,
}

local function score_hard_prefix_or_structural(rest)
  if M.is_tree_line(rest) then return 5, "TREE_LINE" end
  if rest:match("^%$%s+%S") or rest:match("^❯%s+%S") or rest:match("^%%%s+%S") then
    return 4, "SHELL_PROMPT"
  end
  if rest:match("^//") or rest:match("^/%*") or rest:match("^%*/") or rest:match("^%-%-%s") or rest == "--" then
    return 4, "CODE_COMMENT"
  end
  if rest == "#" or rest:match("^#+[ \t]") or rest:match("^###+$") then
    return 4, "HASH_COMMENT"
  end
  if rest:match("^@@ .+ @@") or rest:match("^diff %-%-git ") or rest:match("^%+%+%+ ") or rest:match("^%-%-%- ") then
    return 5, "DIFF_HEADER"
  end
  if rest:match("^[%{%}%]%[%(%)%;%,]+$") then return 5, "STRUCTURAL_PUNCT" end
  if STRUCT_END_KW[rest] then return 4, "CONTROL_KEYWORD" end
  if M.is_json_line(rest) then return 4, "JSON_LINE" end
  if rest:match("^</?[%a_][%w_%-:]*[^>]*>$") then return 4, "XML_TAG" end
  if rest:match("^#include%s*[<\"']") or rest:match("^#define%s+") or rest:match("^#!/") then
    return 5, "PREPROCESSOR_OR_SHEBANG"
  end
  return nil, nil
end

local STRONG_KW_PATTERNS = {
  "^def%s+[%a_][%w_]*%s*%(", "^async%s+def%s+[%a_][%w_]*%s*%(",
  "^class%s+[%a_][%w_]*[%s%(:{]", "^function%s*[%a_%.%:%s]*%(",
  "^local%s+function%s+", "^local%s+[%a_][%w_,%s]*=", "^local%s+[%a_][%w_]*$",
  "^const%s+[%a_%$%{%[][%w_%$,%s%{%}%[%]]*=", "^let%s+mut%s+",
  "^let%s+[%a_%$%{%[][%w_%$,%s%{%}%[%]]*=", "^var%s+[%a_%$][%w_%$]*%s*=",
  "^export%s+default%s+", "^export%s+const%s+", "^export%s+let%s+",
  "^export%s+var%s+", "^export%s+function%s+", "^export%s+class%s+",
  "^export%s+type%s+", "^export%s+interface%s+", "^export%s+async%s+",
  "^export%s+[%a_][%w_]*=", "^import%s+[%a_%*{]", "^from%s+[%a_%.]+%s+import%s+",
  "^func%s+[%a_%(]", "^pub%s+fn%s+", "^pub%s+struct%s+", "^pub%s+enum%s+",
  "^pub%s+mod%s+", "^pub%s+use%s+", "^pub%s+const%s+", "^pub%s+let%s+",
  "^pub%s+type%s+", "^fn%s+[%a_][%w_]*%s*[%(<]", "^impl%s+[%a_]",
  "^struct%s+[%a_][%w_]*%s*{?$", "^struct%s+[%a_][%w_]*%s+{",
  "^enum%s+[%a_][%w_]*%s*{?$", "^enum%s+[%a_][%w_]*%s+{",
  "^interface%s+[%a_][%w_]*%s*{?$", "^interface%s+[%a_][%w_]*%s+{",
  "^package%s+[%a_][%w_%.]*;?$", "^typedef%s+",
  "^public%s+class%s+", "^public%s+static%s+", "^public%s+void%s+",
  "^public%s+int%s+", "^public%s+final%s+", "^public%s+interface%s+",
  "^private%s+class%s+", "^private%s+static%s+", "^private%s+void%s+",
  "^private%s+int%s+", "^private%s+final%s+",
  "^elif%s+.+:$", "^elseif%s+.+%s+then$", "^if%s+.+%s+then$",
  "^if%s+.+:$", "^if%s*%(.*%)%s*{?$",
  "^for%s+.+%s+in%s+.+:$", "^for%s+.+%s+in%s+.+%s+do$", "^for%s*%(.*%)%s*{?$",
  "^while%s+.+:$", "^while%s+.+%s+do$", "^while%s*%(.*%)%s*{?$",
  "^except[%s:%(]", "^with%s+.+%s+as%s+[%a_].*:$",
  "^switch%s*%(.*%)%s*{?$", "^catch%s*%(.*%)%s*{?$", "^case%s+[^:]+:$",
  "^require%s*%(", "^require%s*[\"']", "^console%.[%a_]+%(",
  "^print%s*%(", "^fmt%.[%a_]+%(", "^println!%s*%(", "^module%.exports",
}

local function score_declaration_keywords(rest)
  for _, pat in ipairs(STRONG_KW_PATTERNS) do
    if rest:match(pat) then
      return 4, "DECLARATION_KEYWORD"
    end
  end
  return nil, nil
end

local GIT_CMDS = {
  status = true, diff = true, commit = true, push = true, pull = true,
  add = true, checkout = true, switch = true, branch = true, log = true,
  clone = true, reset = true, rebase = true, stash = true, fetch = true,
  merge = true, init = true, tag = true, show = true,
}
local GO_CMDS = {
  test = true, build = true, run = true, mod = true, get = true, fmt = true, vet = true,
}
local SHELL_CMDS = {
  npm = true, pnpm = true, yarn = true, cargo = true, pytest = true,
  pip = true, pip3 = true, brew = true, docker = true, kubectl = true,
  sudo = true, chmod = true, chown = true, mkdir = true, rm = true,
  cp = true, mv = true, grep = true, rg = true, sed = true,
  awk = true, curl = true, wget = true, luajit = true, python3 = true,
  deno = true, bun = true,
}
local AMBIG_SHELL_CMDS = {
  lua = true, python = true, node = true, source = true, cat = true, echo = true, rex = true,
}
local REX_SUBCMDS = {
  ["do"] = true, config = true, keymap = true, actions = true, block = true,
  client = true, session = true, version = true, whoami = true, help = true,
  pane = true, tab = true, window = true, server = true, capture = true,
  api = true, run = true, status = true, list = true, ls = true, logs = true,
  reload = true, check = true,
}

local function looks_like_shell_args(args)
  if not args or args == "" then
    return false
  end
  local has_dot = args:find(".", 1, true) ~= nil
  local has_slash = args:find("/", 1, true) ~= nil
  return args:match("^%-[%a%-]") ~= nil
    or args:match("%s%-[%a%-]") ~= nil
    or args:match("^[~/%.]/") ~= nil
    or args:match("^/[%w_%.%-]") ~= nil
    or (has_slash and args:match("[%w_%.%-]/[%w_%.%-]") ~= nil)
    or (has_dot and args:match("[%w_%-]%.[%a][%w]?[%w]?[%w]?$") ~= nil)
    or (has_dot and args:match("[%w_%-]%.[%a][%w]?[%w]?[%w]?%s") ~= nil)
    or args:find("|", 1, true) ~= nil
    or args:find("&&", 1, true) ~= nil
    or args:find("||", 1, true) ~= nil
    or args:find(">", 1, true) ~= nil
    or args:find("<", 1, true) ~= nil
    or args:find("$", 1, true) ~= nil
    or args:find("\"", 1, true) ~= nil
    or args:find("'", 1, true) ~= nil
    or args:match("^[%a_][%w_]*=") ~= nil
end

local function score_shell_command(rest)
  if rest == "pwd" or rest == "whoami" then
    return 4, "STANDALONE_SHELL_CMD"
  end
  local git_sub = rest:match("^git%s+([%a%-]+)")
  if git_sub and GIT_CMDS[git_sub] and (rest == "git " .. git_sub or rest:match("^git%s+" .. git_sub .. "%s")) then
    return 4, "SHELL_COMMAND"
  end
  local go_sub = rest:match("^go%s+([%a]+)")
  if go_sub and GO_CMDS[go_sub] and (rest == "go " .. go_sub or rest:match("^go%s+" .. go_sub .. "%s")) then
    return 4, "SHELL_COMMAND"
  end
  local shell_cmd, shell_args = rest:match("^([%a][%w_]*)%s+(%S.*)$")
  if shell_cmd and SHELL_CMDS[shell_cmd] then
    return 4, "SHELL_COMMAND"
  end
  local rex_sub = shell_cmd == "rex" and shell_args and shell_args:match("^([%a%-]+)") or nil
  if shell_cmd == "rex" and rex_sub and REX_SUBCMDS[rex_sub] and (shell_args == rex_sub or shell_args:match("^" .. rex_sub .. "%s")) then
    return 4, "SHELL_COMMAND"
  end
  if shell_cmd and AMBIG_SHELL_CMDS[shell_cmd] and looks_like_shell_args(shell_args) then
    return 4, "SHELL_COMMAND"
  end
  if rest:match("^cd%s+[~/%.%-%w]") or rest:match("^ls%s*%-") or rest:match("^make%s+[%w_%-]+$") then
    return 4, "SHELL_COMMAND"
  end
  return nil, nil
end

local function score_unicode_skeleton_constructs(rest, has_cjk)
  local delta, reason = 0, nil
  local code_skel = has_cjk and inline.strip_comments_and_strings(rest) or nil
  local skel_no_cjk_punct = code_skel and code_skel ~= "" and not u.has_cjk_punct(code_skel)

  if rest:match("^[%a_][%w_%.%:]*%s*%(.*%)%s*;?$") and not rest:match("%s[%a]+%s[%a]+%s") then
    delta, reason = delta + 3, "FUNCTION_CALL"
  elseif skel_no_cjk_punct and inline.is_unicode_call_line(code_skel) then
    delta, reason = delta + 3, "UNICODE_CALL"
  end

  local is_meta = inline.is_meta_prose_eq(rest)
  if not is_meta and rest:match("^[%a_][%w_%.%[%]]*%s*[%+%-%*/]?=%s*[^=]") then
    delta, reason = delta + 3, reason or "ASSIGNMENT"
  elseif not is_meta and skel_no_cjk_punct and inline.is_assign_expr(rest) then
    delta, reason = delta + 3, reason or "UNICODE_ASSIGNMENT"
  end
  return delta, reason
end

local function score_trailing_syntax_and_operators(rest, has_cjk, score, reason)
  local paren_pos = rest:find("(", 1, true)
  local has_cjk_before_paren = false
  if paren_pos and has_cjk then
    local p = 1
    while p < paren_pos do
      local cp, nxt = u.decode_at(rest, p)
      if u.is_cjk(cp) then
        has_cjk_before_paren = true
        break
      end
      p = nxt
    end
  end
  if rest:match("[%{%}]$") or rest:match("%[+$") or rest:match("[%]%}%);],$")
    or (rest:match("[%)%]]$") and paren_pos and not has_cjk_before_paren)
  then
    score, reason = score + 3, reason or "CODE_LINE_END"
  end
  if rest:match(";$") then
    if rest:match("[%(%)%{%}%[%]%.=]") or count_plain_words(rest) <= 4 then
      score, reason = score + 3, reason or "SEMICOLON_STMT"
    else
      score, reason = score + 1, reason or "SEMICOLON_WEAK"
    end
  end
  if rest:match("=$") or rest:match("&&$") or rest:match("||$") or rest:match("\\$") then
    score, reason = score + 2, reason or "CONTINUATION_OP"
  end

  local op_hits = 0
  if rest:find("=>", 1, true) then op_hits = op_hits + 1 end
  if rest:find("==", 1, true) or rest:find("~=", 1, true) or rest:find("!=", 1, true) then op_hits = op_hits + 1 end
  if rest:find("&&", 1, true) or rest:find("||", 1, true) then op_hits = op_hits + 1 end
  if rest:find("::", 1, true) then op_hits = op_hits + 1 end
  if rest:find("->", 1, true) then op_hits = op_hits + 1 end
  if rest:find("2>&1", 1, true) or rest:find(">/dev/null", 1, true) then op_hits = op_hits + 2 end
  if op_hits >= 2 then
    score, reason = score + 3, reason or "CODE_OPERATORS"
  elseif op_hits == 1 and count_plain_words(rest) <= 5 then
    score, reason = score + 2, reason or "CODE_OPERATOR_WEAK"
  end
  return score, reason
end

-- Compute code-likeness score and reason tag for a single non-blank line.
function M.explain_code_score(line)
  local _, _, rest = M.split_indent(line)
  if rest == "" then
    return 0, nil
  end
  local has_cjk = u.has_cjk(rest)
  local hard_sc, hard_r = score_hard_prefix_or_structural(rest)
  if hard_sc then
    return hard_sc, hard_r
  end

  local score, reason = 0, nil
  if rest:match("^@[%a_][%w_%.]*%(?") and not rest:match("^@[%a_]+%s+%a+%s+%a+") then
    score, reason = score + 3, "DECORATOR"
  end

  local kw_sc, kw_r = score_declaration_keywords(rest)
  if kw_sc then
    return kw_sc, kw_r
  end

  if rest:match("^return%s+") and (rest:match("[%;%(%)%[%]%{%}=%+%-%*/%.]") or count_plain_words(rest) <= 3) then
    score, reason = score + 3, reason or "RETURN_STMT"
  end
  if rest:match("^raise%s+[%a_][%w_%.]*%(") or rest:match("^yield%s+") or rest:match("^await%s+") then
    score, reason = score + 3, reason or "CONTROL_FLOW_STMT"
  end
  if rest:match("^assert%s+") then
    score, reason = score + 2, reason or "ASSERT_STMT"
  end

  local sh_sc, sh_r = score_shell_command(rest)
  if sh_sc then
    return sh_sc, sh_r
  end

  local u_delta, u_reason = score_unicode_skeleton_constructs(rest, has_cjk)
  score = score + u_delta
  reason = reason or u_reason

  score, reason = score_trailing_syntax_and_operators(rest, has_cjk, score, reason)

  if has_cjk and score < 3 then
    score, reason = 0, nil
  end
  if score > 0 and score < 3 and count_plain_words(rest) >= 7 and not rest:match("[;{}]$") then
    score, reason = 0, nil
  end
  if score == 0 and M.is_yaml_kv(rest) then
    score, reason = 1, "YAML_KV"
  end
  return score, reason
end

function M.code_score(line)
  local sc = M.explain_code_score(line)
  return sc
end

-- Compute high-level line type for a single line outside fenced code blocks.
function M.classify_line(line, tab_width)
  if M.is_blank(line) then
    return "blank", nil
  end
  local fence_char, fence_len, fence_info = M.parse_fence(line)
  if fence_char then
    return "fence", { char = fence_char, len = fence_len, info = fence_info }
  end
  if M.is_box_border_line(line) then
    return "table_border", nil
  end
  if M.is_hr(line) then
    return "hr", nil
  end
  if M.is_md_table_separator(line) or M.is_md_table_row(line) or M.is_box_table_row(line) then
    return "table_row", nil
  end
  if M.is_heading(line, tab_width) then
    return "heading", nil
  end
  local bq_depth, bq_prefix, bq_rest, bq_indent = M.parse_blockquote(line, tab_width)
  if bq_depth > 0 then
    return "blockquote", { depth = bq_depth, prefix = bq_prefix, rest = bq_rest, indent_cols = bq_indent }
  end
  local item = M.parse_list_item(line, tab_width)
  if item then
    return "list_item", item
  end
  return "text", nil
end

return M
