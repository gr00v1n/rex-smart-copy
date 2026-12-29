-- Inline technical expressions, Unicode identifier assignment/call helpers,
-- narrow meta-prose `key= <CJK>` checks, split-fragment recovery, and
-- mid-command CLI continuation recognition. Depends on `utf8` and `token`.
-- Pure Lua (5.1 / LuaJIT / 5.3 / 5.4 / 5.5).

local u = require("rex_smart_copy.utf8")

local M = {}

local byte = string.byte
local sub = string.sub

local CALL_KEYWORDS = {
  ["if"] = true, ["for"] = true, ["while"] = true, ["switch"] = true,
  ["catch"] = true, ["function"] = true, ["return"] = true,
  ["elseif"] = true, ["elif"] = true, ["local"] = true,
}

M.ENGLISH_PROSE_WORDS = {
  ["for"] = true, ["set"] = true, ["in"] = true, ["on"] = true, ["at"] = true,
  ["to"] = true, ["of"] = true, ["by"] = true, ["as"] = true, ["is"] = true,
  ["be"] = true, ["or"] = true, ["and"] = true, ["not"] = true, ["the"] = true,
  ["with"] = true, ["from"] = true, ["into"] = true, ["over"] = true,
  ["use"] = true, ["using"] = true, ["see"] = true, ["via"] = true, ["per"] = true,
  ["get"] = true, ["put"] = true, ["let"] = true, ["run"] = true, ["try"] = true,
  ["can"] = true, ["may"] = true, ["must"] = true, ["will"] = true,
  ["should"] = true, ["when"] = true, ["where"] = true, ["while"] = true,
  ["then"] = true, ["else"] = true, ["than"] = true, ["like"] = true,
  ["check"] = true, ["pass"] = true, ["keep"] = true, ["make"] = true,
  ["take"] = true, ["give"] = true, ["default"] = true, ["option"] = true,
  ["setting"] = true, ["param"] = true, ["value"] = true, ["config"] = true,
  ["mode"] = true, ["test"] = true,
}

M.CLI_LAUNCHERS = {
  python = true, python3 = true, pip = true, pip3 = true, uv = true,
  poetry = true, conda = true, npm = true, pnpm = true, yarn = true,
  npx = true, bun = true, deno = true, node = true, cargo = true,
  rustup = true, go = true, git = true, gh = true, docker = true,
  podman = true, kubectl = true, helm = true, brew = true, apt = true,
  sudo = true, env = true, rex = true, lua = true, luajit = true,
  pytest = true, curl = true, wget = true, make = true, cmake = true,
  sh = true, bash = true, zsh = true,
}

local CLI_ATTACH_CJK_PUNCT = {
  [0xFF0C] = true, [0x3002] = true, [0x3001] = true, [0xFF1B] = true,
  [0xFF1A] = true, [0xFF09] = true, [0x300D] = true,
}

local CLI_CLAUSE_CJK_PUNCT = {
  [0x3002] = true, [0xFF0C] = true, [0xFF1B] = true,
  [0xFF01] = true, [0xFF1F] = true, [0x3001] = true,
}

-- Narrow meta-prose parameter mentions (`key= 赋值（...）`, `cols= 列宽参数`).
-- Single source of truth shared across `classify` and `boundary` (SC-14).
function M.is_meta_prose_eq(rest)
  if not rest or rest == "" then
    return false
  end
  local _, tail = rest:match("^([%a_][%w_.]*)=[ \t]+(.*)$")
  if not tail or tail == "" then
    return false
  end
  if not u.is_cjk_ideograph(u.decode_at(tail, 1)) then
    return false
  end
  if tail:find("[%+%*/%%=%[%]%;]")
    or tail:find("%s%-%s")
    or tail:find("!=", 1, true)
    or tail:find("<=", 1, true)
    or tail:find(">=", 1, true)
    or tail:find("->", 1, true)
    or tail:find("=>", 1, true)
  then
    return false
  end
  for i = 2, #tail do
    local b = byte(tail, i)
    if b == 0x28 or b == 0x2E then -- '(' or '.'
      local pb = byte(tail, i - 1)
      if u.is_ascii_alnum_byte(pb) or pb == 0x5F then
        return false
      elseif pb >= 0x80 then
        local _, pcp = u.last_char(sub(tail, 1, i - 1))
        if u.is_cjk_ideograph(pcp) then
          return false
        end
      end
    end
  end
  return true
end

-- Strip trailing comments (#, //, --) and replace quoted string contents with ""/''.
function M.strip_comments_and_strings(rest)
  local parts = {}
  local len = #rest
  local i = 1
  local seg_start = 1
  while i <= len do
    local b = byte(rest, i)
    if b == 0x22 or b == 0x27 then
      local has_close = false
      local qi = i + 1
      while qi <= len do
        local qb = byte(rest, qi)
        if qb == 0x5C then
          qi = qi + 2
        elseif qb == b then
          has_close = true
          break
        else
          qi = qi + 1
        end
      end
      if has_close then
        if i > seg_start then
          parts[#parts + 1] = sub(rest, seg_start, i - 1)
        end
        local qch = string.char(b)
        parts[#parts + 1] = qch .. qch
        i = qi + 1
        seg_start = i
      else
        i = i + 1
      end
    elseif b == 0x2D and i + 1 <= len and byte(rest, i + 1) == 0x2D then
      if i > seg_start then parts[#parts + 1] = sub(rest, seg_start, i - 1) end
      seg_start = len + 1
      break
    elseif b == 0x2F and i + 1 <= len and byte(rest, i + 1) == 0x2F then
      local prev_b = i > 1 and byte(rest, i - 1) or nil
      if prev_b ~= 0x3A then
        if i > seg_start then parts[#parts + 1] = sub(rest, seg_start, i - 1) end
        seg_start = len + 1
        break
      end
      i = i + 1
    elseif b == 0x23 then
      local prev_b = i > 1 and byte(rest, i - 1) or nil
      if prev_b == nil or prev_b == 0x20 or prev_b == 0x09 then
        if i > seg_start then parts[#parts + 1] = sub(rest, seg_start, i - 1) end
        seg_start = len + 1
        break
      end
      i = i + 1
    else
      i = i + 1
    end
  end
  if seg_start <= len then
    parts[#parts + 1] = sub(rest, seg_start, len)
  end
  return u.trim_trailing_ws(table.concat(parts))
end

-- Scan a 1..12 char ASCII or CJK ideograph identifier segment starting at `pos`.
local function scan_unicode_ident(s, pos)
  local len = #s
  if pos > len then
    return nil
  end
  local p = pos
  local count = 0
  while p <= len and count < 13 do
    local b = byte(s, p)
    if b < 0x80 then
      local is_alpha_us = u.is_ascii_alpha_byte(b) or b == 0x5F
      local is_digit = b >= 0x30 and b <= 0x39
      if (count == 0 and is_alpha_us) or (count > 0 and (is_alpha_us or is_digit)) then
        count = count + 1
        p = p + 1
      else
        break
      end
    else
      local cp, nxt = u.decode_at(s, p)
      if u.is_cjk_ideograph(cp) then
        count = count + 1
        p = nxt
      else
        break
      end
    end
  end
  if count < 1 or count > 12 then
    return nil
  end
  return p, sub(s, pos, p - 1)
end

-- Scan `<ident>(.<ident>|[idx])*` with no internal whitespace.
local function scan_unicode_ident_chain(s, pos)
  local p, first = scan_unicode_ident(s, pos)
  if not p then
    return nil
  end
  local len = #s
  local has_dot = false
  while p <= len do
    local b = byte(s, p)
    if b == 0x2E then
      local np = scan_unicode_ident(s, p + 1)
      if not np then
        return nil
      end
      has_dot = true
      p = np
    elseif b == 0x5B then
      local depth = 1
      local qi = p + 1
      while qi <= len and depth > 0 do
        local qb = byte(s, qi)
        if qb == 0x5B then depth = depth + 1
        elseif qb == 0x5D then depth = depth - 1
        end
        qi = qi + 1
      end
      if depth ~= 0 then
        return nil
      end
      p = qi
    else
      break
    end
  end
  return p, first, has_dot
end

-- True if `rest` starts with an ASCII or CJK identifier-chain assignment (excluding `==`).
function M.is_assign_expr(rest)
  if not rest or rest == "" then
    return false
  end
  if rest:match("^[%a_][%w_%.%[%]]*%s*[%+%-%*/]?=%s*[^=]") then
    return true
  end
  local skel = M.strip_comments_and_strings(rest)
  if skel == "" or u.has_cjk_punct(skel) then
    return false
  end
  local p = scan_unicode_ident_chain(skel, 1)
  if not p then
    return false
  end
  local len = #skel
  while p <= len and (byte(skel, p) == 0x20 or byte(skel, p) == 0x09) do
    p = p + 1
  end
  if p > len then return false end
  local b = byte(skel, p)
  if (b == 0x2B or b == 0x2D or b == 0x2A or b == 0x2F) and p + 1 <= len and byte(skel, p + 1) == 0x3D then
    p = p + 1
  end
  if byte(skel, p) ~= 0x3D then
    return false
  end
  if p + 1 <= len and byte(skel, p + 1) == 0x3D then
    return false
  end
  p = p + 1
  while p <= len and (byte(skel, p) == 0x20 or byte(skel, p) == 0x09) do
    p = p + 1
  end
  return p <= len
end

-- True if `skel` (comment/string-stripped, zero CJK punct) is a standalone call line.
function M.is_unicode_call_line(skel)
  local p, first, has_dot = scan_unicode_ident_chain(skel, 1)
  if not p or CALL_KEYWORDS[first] then
    return false
  end
  local len = #skel
  while p <= len and (byte(skel, p) == 0x20 or byte(skel, p) == 0x09) do
    p = p + 1
  end
  if p > len or byte(skel, p) ~= 0x28 then
    return false
  end
  local depth = 1
  local i = p + 1
  local has_arg_code_hint = false
  while i <= len and depth > 0 do
    local bi = byte(skel, i)
    if bi == 0x28 then
      depth = depth + 1
    elseif bi == 0x29 then
      depth = depth - 1
    elseif bi == 0x2C or bi == 0x3D or bi == 0x22 or bi == 0x27 then
      has_arg_code_hint = true
    end
    i = i + 1
  end
  if depth ~= 0 then
    return false
  end
  local tail = sub(skel, i)
  if not tail:match("^[ \t]*;?[ \t]*$") then
    return false
  end
  return has_dot or has_arg_code_hint or (tail:find(";", 1, true) ~= nil)
end

local function is_scalar_byte(b)
  return u.is_ascii_alnum_byte(b)
    or b == 0x5F or b == 0x2E or b == 0x2F or b == 0x25
    or b == 0x2D or b == 0x7E or b == 0x3A or b == 0x7C
end

local function scan_quoted_scalar(rest, p, len, q)
  local i = p + 1
  while i <= len do
    local bi = byte(rest, i)
    if bi == 0x5C then
      i = i + 2
    elseif bi == q then
      if (i - p) > 48 then return nil end
      return i
    elseif bi >= 0x80 then
      return nil
    else
      i = i + 1
    end
  end
  return nil
end

local function scan_bracket_scalar(rest, p, len)
  if p + 1 <= len and byte(rest, p + 1) == 0x5B then
    return nil
  end
  local i = p + 1
  while i <= len do
    local bi = byte(rest, i)
    if bi == 0x5D then
      if (i - p) > 40 then return nil end
      return i
    elseif u.is_ascii_alnum_byte(bi) or bi == 0x2C or bi == 0x2E
      or bi == 0x2D or bi == 0x2B or bi == 0x20 or bi == 0x5F
    then
      i = i + 1
    else
      return nil
    end
  end
  return nil
end

local function scan_unquoted_scalar(rest, p, len, val_start)
  local b0 = byte(rest, p)
  if b0 == 0x2B or b0 == 0x2D then
    p = p + 1
    if p > len then return nil end
    b0 = byte(rest, p)
  end
  local is_path = b0 == 0x2F
  if not is_scalar_byte(b0) then
    return nil
  end
  local i = p
  while i <= len and is_scalar_byte(byte(rest, i)) do
    local bi = byte(rest, i)
    if i + 1 <= len then
      local bn = byte(rest, i + 1)
      if (bi == 0x2D and bn == 0x2D)
        or (bi == 0x2F and (bn == 0x2F or bn == 0x2A))
        or (bi == 0x2E and bn == 0x2E)
      then
        return nil
      end
    end
    i = i + 1
  end
  local val_end = i - 1
  local val_str = sub(rest, val_start, val_end)
  if not val_str:match("[%w_%%]$") then
    return nil
  end
  local is_numeric = val_str:match("^[+-]?%d+%.?%d*$") ~= nil
  if sub(val_str, 1, 1) == "/" then
    is_path = true
  end
  return val_end, is_numeric, is_path
end

function M.scan_inline_assign(rest)
  local key_s, key_e, key = rest:find("^([%a_][%w_.]*)")
  if not key_s then
    return nil
  end
  local p, len = key_e + 1, #rest
  if p <= len and byte(rest, p) == 0x20 then p = p + 1 end
  if p > len or byte(rest, p) ~= 0x3D then return nil end
  if p + 1 <= len and byte(rest, p + 1) == 0x3D then return nil end
  p = p + 1
  if p <= len and byte(rest, p) == 0x20 then p = p + 1 end
  if p > len then return nil end

  local b0 = byte(rest, p)
  local val_end, is_quoted, is_numeric, is_path = nil, false, false, false
  if b0 == 0x22 or b0 == 0x27 then
    val_end = scan_quoted_scalar(rest, p, len, b0)
    is_quoted = true
  elseif b0 == 0x5B then
    val_end = scan_bracket_scalar(rest, p, len)
  else
    val_end, is_numeric, is_path = scan_unquoted_scalar(rest, p, len, p)
  end
  if not val_end then
    return nil
  end
  return {
    kind = "assign",
    expr = sub(rest, 1, val_end),
    expr_end = val_end,
    is_path_assign = is_path,
    is_env_key = key:match("^[%u_][%u%d_]*$") ~= nil,
    is_numeric_assign = is_numeric,
    is_quoted_assign = is_quoted,
    has_dot_or_us = key:find("[_.]") ~= nil,
  }
end

function M.scan_inline_call(rest)
  local _, name_e, name = rest:find("^([%a_][%w_.]*)%(")
  if not name_e or CALL_KEYWORDS[name] then
    return nil
  end
  local len = #rest
  local depth, i, in_quote = 1, name_e + 1, nil
  while i <= len and depth > 0 do
    local bi = byte(rest, i)
    if in_quote then
      if bi == 0x5C then i = i + 2
      elseif bi == in_quote then in_quote = nil; i = i + 1
      else i = i + 1 end
    else
      if bi == 0x22 or bi == 0x27 then in_quote = bi; i = i + 1
      elseif bi == 0x28 then depth = depth + 1; i = i + 1
      elseif bi == 0x29 then depth = depth - 1; i = i + 1
      else i = i + 1 end
    end
  end
  if depth ~= 0 or in_quote ~= nil then
    return nil
  end
  local expr_end = i - 1
  return {
    kind = "call",
    expr = sub(rest, 1, expr_end),
    expr_end = expr_end,
    is_path_assign = false,
    is_env_key = false,
    is_numeric_assign = false,
    is_quoted_assign = false,
    has_dot_or_us = name:find("[_.]") ~= nil,
  }
end

function M.scan_inline_backtick(rest)
  if sub(rest, 1, 1) ~= "`" or sub(rest, 1, 3) == "```" then
    return nil
  end
  local close = rest:find("`", 2, true)
  if not close or close == 2 then
    return nil
  end
  return {
    kind = "backtick",
    expr = sub(rest, 1, close),
    expr_end = close,
    is_path_assign = false,
    is_env_key = false,
    is_numeric_assign = false,
    is_quoted_assign = false,
    has_dot_or_us = false,
  }
end

local function is_valid_inline_tail(head, pad, tail)
  local t1, t2 = sub(tail, 1, 1), sub(tail, 1, 2)
  if t1 == "#" or t1 == ";" or t1 == "{" or t1 == "|" or t1 == ">" or t1 == "<"
    or t1 == "+" or t1 == "=" or t2 == "--" or t2 == "//" or t2 == "/*"
    or t2 == "&&" or t2 == "||" or t2 == ".."
  then
    return false
  end
  if tail:match("^%S+%s+#") or tail:match("^%S+%s+%-%-") or tail:match("^%S+%s+//")
    or tail:match("^%)%s*[#;%{]") or tail:match("^%)%s+%-%-") or tail:match("^%)%s+//")
    or tail:match("^%s*[%a_][%w_]*%s+%-")
  then
    return false
  end

  local tail_cp = u.decode_at(tail, 1)
  local needs_paired, ok_tail = false, false
  if u.INLINE_CJK_PUNCT[tail_cp] then
    ok_tail = true
  elseif u.is_cjk_ideograph(tail_cp) then
    ok_tail = (pad == " " or (head.kind == "assign" and head.is_numeric_assign))
  elseif tail_cp == 0x29 or tail_cp == 0x5D then
    needs_paired, ok_tail = true, true
  elseif tail_cp == 0x2C and tail:match("^,%s+[%a_]") then
    needs_paired, ok_tail = true, true
  end
  if not ok_tail then
    return false
  end
  local tail_has_id = u.has_ideograph(tail)
  if head.is_path_assign and (head.is_env_key or pad ~= "" or not u.INLINE_CJK_PUNCT[tail_cp] or not tail_has_id) then
    return false
  end
  if head.kind == "call" then
    if not needs_paired and not tail_has_id then
      return false
    end
    if tail:match("^%S+%s*==?") and not tail_has_id then
      return false
    end
  end
  return true, tail_cp, needs_paired, tail_has_id
end

function M.inspect_inline_head(rest)
  if not rest or rest == "" then
    return nil
  end
  local head = M.scan_inline_assign(rest) or M.scan_inline_call(rest) or M.scan_inline_backtick(rest)
  if not head then
    return nil
  end
  local after = sub(rest, head.expr_end + 1)
  if after == "" then
    return nil
  end
  local pad, tail
  local b1 = byte(after, 1)
  if b1 == 0x20 then
    if #after >= 2 and (byte(after, 2) == 0x20 or byte(after, 2) == 0x09) then
      return nil
    end
    pad, tail = " ", sub(after, 2)
  elseif b1 == 0x09 then
    return nil
  else
    pad, tail = "", after
  end
  if tail == "" then
    return nil
  end

  local ok, tail_cp, needs_paired, tail_has_id = is_valid_inline_tail(head, pad, tail)
  if not ok then
    return nil
  end
  local pe = head.expr_end + #pad
  local pos, rlen = pe + 1, #rest
  while pos <= rlen do
    local cp, nxt = u.decode_at(rest, pos)
    if u.INLINE_ATTACH_PUNCT[cp] then
      pe, pos = nxt - 1, nxt
    else
      break
    end
  end
  head.pad = pad
  head.tail = tail
  head.tail_cp = tail_cp
  head.needs_paired = needs_paired
  head.tail_has_ideograph = tail_has_id
  head.expr_punct_end = pe
  head.expr_cjk_unit = sub(rest, 1, pe)
  return head
end

-- Recover an ASCII token fragment split across lines before an inline expression.
function M.extract_split_fragment(tail, right, aw, width, explicit_cols)
  local key = right:match("^([%a_][%w_.]*)%s*=")
  local tail_is_pure_alpha = tail:match("^[%a]+$") ~= nil
  local tail_is_eng_word = tail_is_pure_alpha and M.ENGLISH_PROSE_WORDS[tail:lower()] == true
  local frag_width_ok = width ~= nil and aw >= (width - 4)
  if tail_is_pure_alpha and key and explicit_cols then
    frag_width_ok = width ~= nil and aw >= (width - 1)
  end
  if frag_width_ok
    and not tail_is_eng_word
    and tail:match("^[%l_][%w_.=/%%%-]*$")
    and right:match("^[%w_./=%%%-]")
    and (not key or (not tail:find("=", 1, true) and (tail:find("[_.]") or key:find("[_.]") or not tail_is_eng_word)))
  then
    return tail
  end
  return ""
end

local function is_cli_token_byte(b)
  return u.is_ascii_alnum_byte(b)
    or b == 0x5F or b == 0x2E or b == 0x2D or b == 0x2F
    or b == 0x3A or b == 0x40 or b == 0x2B or b == 0x3D
end

local function is_cli_forbidden_token(tok)
  return tok:find("[|;><`$]") ~= nil or tok:find("&&", 1, true) ~= nil
end

local function extract_left_cli_tail(left)
  local len = #left
  local p = len
  while p >= 1 do
    local b0 = byte(left, p)
    if b0 == 0x20 or is_cli_token_byte(b0) then
      if b0 == 0x20 and p > 1 and byte(left, p - 1) == 0x20 then
        break
      end
      p = p - 1
    else
      break
    end
  end
  local prefix = sub(left, 1, p)
  local cmd_tail = sub(left, p + 1)
  while sub(cmd_tail, 1, 1) == " " do
    prefix = prefix .. " "
    cmd_tail = sub(cmd_tail, 2)
  end
  if cmd_tail == "" or not u.has_ideograph(prefix) or cmd_tail:find("\t", 1, true) or cmd_tail:find("  ", 1, true) then
    return nil
  end
  local first_tok, last_tok = nil, nil
  for tok in cmd_tail:gmatch("%S+") do
    if is_cli_forbidden_token(tok) then return nil end
    if not first_tok then first_tok = tok end
    last_tok = tok
  end
  if not first_tok or not first_tok:match("^[%l][%l%d_%-]*$") then
    return nil
  end
  local is_flag = last_tok:match("^%-[%a%-][%w%-]*$") ~= nil
  if not (is_flag or M.CLI_LAUNCHERS[first_tok]) then
    return nil
  end
  return first_tok, last_tok
end

local function scan_right_cli_tokens(right)
  local rlen, rp, tok_count = #right, 1, 0
  local first_tok, last_tok = nil, nil
  while rp <= rlen and tok_count < 8 do
    local tstart = rp
    while rp <= rlen and is_cli_token_byte(byte(right, rp)) do
      rp = rp + 1
    end
    if rp == tstart then break end
    local tok = sub(right, tstart, rp - 1)
    if is_cli_forbidden_token(tok) then return nil end
    if tok_count == 0 then
      if not tok:match("^[%a%d_%-][%w_%.%-%/%:@%+]*$") then return nil end
      first_tok = tok
    end
    last_tok = tok
    tok_count = tok_count + 1
    if rp > rlen then return nil end
    local nb = byte(right, rp)
    if nb == 0x20 then
      if rp + 1 <= rlen and (byte(right, rp + 1) == 0x20 or byte(right, rp + 1) == 0x09) then
        return nil
      end
      if rp + 1 <= rlen and byte(right, rp + 1) >= 0x80 then
        if u.is_cjk_ideograph(u.decode_at(right, rp + 1)) then
          rp = rp + 1
          break
        end
        return nil
      end
      rp = rp + 1
    elseif nb == 0x09 then
      return nil
    elseif nb >= 0x80 then
      break
    else
      return nil
    end
  end
  if tok_count < 1 or tok_count > 8 or rp > rlen then
    return nil
  end
  return first_tok, last_tok, rp
end

local function is_cli_tail_prose_ok(last_cli_tok, after_space, rem)
  local first_rem_cp = u.decode_at(rem, 1)
  local cjk_cnt, has_clause_punct = 0, false
  local pos, remlen = 1, #rem
  while pos <= remlen do
    local cp, nxt = u.decode_at(rem, pos)
    if u.is_cjk_ideograph(cp) then
      cjk_cnt = cjk_cnt + 1
    elseif CLI_CLAUSE_CJK_PUNCT[cp] then
      has_clause_punct = true
    end
    pos = nxt
  end
  if not after_space then
    return CLI_ATTACH_CJK_PUNCT[first_rem_cp] == true and cjk_cnt >= 2
  end
  if not u.is_cjk_ideograph(first_rem_cp) then
    return false
  end
  local is_flag_val_end = sub(last_cli_tok, 1, 1) == "-" and cjk_cnt <= 3 and not has_clause_punct
  return not is_flag_val_end and (cjk_cnt >= 4 or (cjk_cnt >= 2 and has_clause_punct))
end

-- Narrow mid-command CLI continuation check (SC-16).
function M.check_inline_cli_continuation(left, right, aw, width, explicit_cols, a_ind, b_ind, paired, tab_width)
  if right == "" then return nil end
  local r1, r2 = sub(right, 1, 1), sub(right, 1, 2)
  if r1 == "$" or r1 == "%" or r1 == "#" or r1 == "\"" or r1 == "'" or r1 == "`"
    or sub(right, 1, 3) == "❯"
    or r2 == "//" or r2 == "/*" or right:match("^%-%-[ \t]") or right == "--"
    or M.is_assign_expr(right)
  then
    return nil
  end
  if not extract_left_cli_tail(left) then
    return nil
  end
  local first_cli_tok, last_cli_tok, rp = scan_right_cli_tokens(right)
  if not first_cli_tok then
    return nil
  end
  local after_space = rp > 1 and byte(right, rp - 1) == 0x20
  if not is_cli_tail_prose_ok(last_cli_tok, after_space, sub(right, rp)) then
    return nil
  end
  if not paired then
    local first_cli_w = u.display_width(first_cli_tok, tab_width)
    local ok_w
    if width ~= nil then
      local min_fill = math.min(62, math.floor(width * 0.55))
      ok_w = (aw + 1 + first_cli_w >= width - 4)
        or (explicit_cols ~= nil and aw >= min_fill)
        or (b_ind > a_ind and aw >= 28)
    else
      ok_w = aw >= 28
    end
    if not ok_w then
      return nil
    end
  end
  return " "
end

return M
