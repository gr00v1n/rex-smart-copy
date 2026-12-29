-- Token extraction, URL/path detection, and unified decimal/version/dotted
-- token continuation rules for Rex Smart Copy. Depends only on `utf8`.
-- Pure Lua (5.1 / LuaJIT / 5.3 / 5.4 / 5.5).

local u = require("rex_smart_copy.utf8")

local M = {}

local byte = string.byte
local sub = string.sub

M.KNOWN_FILE_EXTS = {
  lua = true, py = true, js = true, ts = true, tsx = true, jsx = true,
  json = true, yaml = true, yml = true, toml = true, md = true, txt = true,
  sh = true, zsh = true, go = true, rs = true, c = true, h = true,
  cpp = true, hpp = true, java = true, rb = true, sql = true, html = true,
  css = true, xml = true, svg = true, png = true, jpg = true, log = true,
  conf = true, cfg = true, ini = true, env = true, lock = true,
}

-- Unambiguously local / non-URL filesystem prefixes (always separate from URLs).
local STRICT_LOCAL_PREFIXES = {
  ["~/"] = true, ["./"] = true, ["../"] = true,
  ["/Users/"] = true, ["/System/"] = true, ["/Applications/"] = true,
  ["/Library/"] = true, ["/Volumes/"] = true, ["/private/"] = true,
}

-- Unix root directories that can also be real URL path segments.
local AMBIGUOUS_UNIX_ROOT_PREFIXES = {
  ["/lib/"] = true, ["/dev/"] = true, ["/bin/"] = true, ["/sbin/"] = true,
  ["/etc/"] = true, ["/var/"] = true, ["/opt/"] = true, ["/tmp/"] = true,
  ["/usr/"] = true, ["/home/"] = true, ["/proc/"] = true, ["/mnt/"] = true,
  ["/root/"] = true,
}

local COMMON_SHORT_WORDS = {
  ["and"] = true, ["or"] = true, ["for"] = true, ["the"] = true,
  ["to"] = true, ["in"] = true, ["on"] = true, ["at"] = true,
  ["of"] = true, ["with"] = true, ["by"] = true, ["is"] = true,
  ["are"] = true, ["was"] = true, ["were"] = true, ["as"] = true,
  ["from"] = true, ["into"] = true,
}

local TRIM_TAIL_PUNCT = {
  [0x60] = true, [0x27] = true, [0x22] = true, [0x29] = true,
  [0x5D] = true, [0x2C] = true, [0x2E] = true, [0x21] = true,
  [0x3F] = true, [0x3B] = true, [0x3A] = true,
}

local URL_SCHEME_PATTERNS = { "https?://", "file://", "ftp://", "ssh://", "www%.", "git@" }

-- Extract the last whitespace-delimited token of `s` (O(len of tail token)).
function M.last_token(s)
  local len = #s
  if len == 0 then
    return ""
  end
  local end_p = len
  while end_p >= 1 do
    local b = byte(s, end_p)
    if b == 0x20 or b == 0x09 or b == 0x0D then
      end_p = end_p - 1
    else
      break
    end
  end
  if end_p < 1 then
    return ""
  end
  local start_p = end_p
  while start_p > 1 do
    local b = byte(s, start_p - 1)
    if b == 0x20 or b == 0x09 or b == 0x0D then
      break
    end
    start_p = start_p - 1
  end
  return sub(s, start_p, end_p)
end

-- Extract the first whitespace-delimited token of `s`.
function M.first_token(s)
  return s:match("^%s*(%S+)") or ""
end

-- Strip surrounding CJK chars/punctuation from ASCII edge tokens.
function M.trailing_ascii_token(tok)
  local len = #tok
  if len == 0 or byte(tok, len) >= 0x80 then
    return tok
  end
  local p = len
  while p > 1 and byte(tok, p - 1) < 0x80 do
    p = p - 1
  end
  return sub(tok, p)
end

function M.leading_ascii_token(tok)
  local len = #tok
  if len == 0 or byte(tok, 1) >= 0x80 then
    return tok
  end
  local p = 1
  while p < len and byte(tok, p + 1) < 0x80 do
    p = p + 1
  end
  return sub(tok, 1, p)
end

local function is_token_run_byte(b)
  return u.is_ascii_alnum_byte(b)
    or b == 0x5F or b == 0x2E or b == 0x2F
    or b == 0x3A or b == 0x2D or b == 0x7E
end

-- Extract trailing run of `[%w_./:%-~]` bytes in O(len of tail run).
function M.trailing_token_run(s)
  local len = #s
  local p = len
  while p >= 1 and is_token_run_byte(byte(s, p)) do
    p = p - 1
  end
  if p == len then
    return ""
  end
  return sub(s, p + 1, len)
end

-- Advance bounded tail token context after joining `right_trim` via `sep`.
function M.next_tail_token(prev_tail_tok, sep, lcp, rcp, right_trim)
  if sep == ""
    and not u.is_cjk(lcp)
    and not u.is_cjk(rcp)
    and not right_trim:find("[ \t]")
  then
    local combined_len = #prev_tail_tok + #right_trim
    if combined_len <= 512 then
      return prev_tail_tok .. right_trim
    end
  end
  return M.last_token(right_trim)
end

function M.starts_with_url(s)
  local t = s:match("^[ \t]*(.*)$") or ""
  return t:match("^https?://") ~= nil
    or t:match("^file://") ~= nil
    or t:match("^ftp://") ~= nil
    or t:match("^ssh://") ~= nil
    or t:match("^git@") ~= nil
    or t:match("^www%.") ~= nil
end

function M.starts_with_path_root(s)
  local t = s:match("^[ \t]*(.*)$") or ""
  return t:match("^~/") ~= nil
    or t:match("^%.%./") ~= nil
    or t:match("^%./") ~= nil
    or t:match("^/[%a%d_%.%-]+/") ~= nil
    or t:match("^/[%a%d_%.%-]+$") ~= nil
end

function M.is_url_token(tok)
  local last_pos = nil
  for _, pat in ipairs(URL_SCHEME_PATTERNS) do
    local s, e = tok:find(pat, 1)
    while s do
      if not last_pos or s > last_pos then
        last_pos = s
      end
      s, e = tok:find(pat, e + 1)
    end
  end
  if not last_pos then
    return false
  end
  return not u.has_cjk(sub(tok, last_pos))
end

function M.has_closing_paren_tail(s)
  for i = #s, 1, -1 do
    local b = byte(s, i)
    if b == 0x29 then -- ')'
      return true
    elseif b == 0x2F or u.is_ascii_alnum_byte(b) then
      return false
    end
  end
  return false
end

function M.is_open_url_token(tok)
  return M.is_url_token(tok)
    and not (tok:find("(", 1, true) and M.has_closing_paren_tail(tok))
end

function M.is_path_token(tok)
  if tok == "" or tok:find("://", 1, true) then
    return false
  end
  local clean = tok:gsub("^[`'\"%(%[]+", "")
  local last_slash = nil
  for idx = #clean, 1, -1 do
    if byte(clean, idx) == 0x2F then -- '/'
      last_slash = idx
      break
    end
  end
  if last_slash and u.has_cjk_punct(sub(clean, last_slash + 1)) then
    return false
  end
  if clean:match("^~/") or clean:match("^%.%./") or clean:match("^%./") or clean:match("^/[%w_%.%-]") then
    return true
  end
  local _, slashes = clean:gsub("/", "")
  if slashes >= 2 and not clean:match("^[%a]+$") then
    return true
  end
  return slashes == 1 and clean:match("^[%w_%.%-]+/[%w_%.%-]*$") ~= nil
end

-- O(L) backward scan checking whether `tok` ends in `/<name>.<1..4-char-ext>`.
function M.ends_with_known_ext(tok)
  local end_p = #tok
  while end_p >= 1 and TRIM_TAIL_PUNCT[byte(tok, end_p)] do
    end_p = end_p - 1
  end
  if end_p < 4 then
    return false
  end
  local dot = nil
  local min_dot = end_p - 4
  if min_dot < 2 then min_dot = 2 end
  for i = end_p - 1, min_dot, -1 do
    local b = byte(tok, i)
    if b == 0x2E then
      dot = i
      break
    elseif not u.is_ascii_alnum_byte(b) then
      return false
    end
  end
  if not dot or not u.is_ascii_alpha_byte(byte(tok, dot + 1)) then
    return false
  end
  if byte(tok, dot - 1) == 0x2F then
    return false
  end
  for i = dot - 2, 1, -1 do
    if byte(tok, i) == 0x2F then
      return true
    end
  end
  return false
end

function M.is_path_cont_char(ch)
  return ch == "/" or ch == "?" or ch == "&" or ch == "="
    or ch == "#" or ch == "%" or ch == "_" or ch == "-"
    or ch == "~" or ch == "." or ch == ":"
end

function M.is_url_like_fragment(tok)
  return tok:find("/", 1, true) ~= nil
    or tok:find("?", 1, true) ~= nil
    or tok:find("&", 1, true) ~= nil
    or tok:find("=", 1, true) ~= nil
    or tok:find("#", 1, true) ~= nil
    or tok:find("%", 1, true) ~= nil
    or tok:find("_", 1, true) ~= nil
    or tok:find("-", 1, true) ~= nil
    or tok:find(".", 1, true) ~= nil
end

function M.is_plain_word(tok)
  return tok:match("^[%a][%a']*[,%.!?;:%)]*$") ~= nil
end

function M.path_root_prefix(tok)
  local clean = tok:gsub("^[`'\"%(%[]+", "")
  if clean:match("^~/") then return "~/" end
  if clean:match("^%.%./") then return "../" end
  if clean:match("^%./") then return "./" end
  local top = clean:match("^(/[A-Za-z0-9_%.%-]+)/")
  if top then return top .. "/" end
  return nil
end

function M.is_separate_url_or_path(left_tok, right_tok, a_width, wrap_width)
  if M.is_url_token(right_tok) and (M.is_url_token(left_tok) or M.is_path_token(left_tok)) then
    return true
  end
  local rr = M.path_root_prefix(right_tok)
  if not rr then
    return false
  end
  local is_strict = STRICT_LOCAL_PREFIXES[rr] == true
  local is_ambig = AMBIGUOUS_UNIX_ROOT_PREFIXES[rr] == true
  if M.is_url_token(left_tok) then
    if is_strict then
      return true
    end
    if is_ambig then
      local at_wrap = wrap_width ~= nil and a_width ~= nil and a_width >= (wrap_width - 2)
      return not at_wrap
    end
  end
  if M.is_path_token(left_tok) then
    local lr = M.path_root_prefix(left_tok)
    if is_strict or is_ambig or rr == lr then
      return true
    end
  end
  return false
end

function M.starts_with_ext_continuation(rt, lowercase_only)
  local pat = lowercase_only and "^([%l%d][%w_%-%.]*)(.*)$" or "^([%a%d][%w_%-%.]*)(.*)$"
  local ext, rest = rt:match(pat)
  if not ext then
    return false, nil
  end
  if rest == "" then
    return true, ext
  end
  local _, cp = u.first_char(rest)
  if u.is_cjk_ideograph(cp) or u.is_cjk_punct(cp) or cp == 0x29 or cp == 0x5D then
    return true, ext
  end
  return false, nil
end

-- O(L) backward byte checks for dotted identifiers and decimals.
function M.ends_with_ident_dot(s)
  local len = #s
  if len < 2 or byte(s, len) ~= 0x2E then
    return false
  end
  for i = len - 1, 1, -1 do
    local b = byte(s, i)
    if (b >= 0x41 and b <= 0x5A) or (b >= 0x61 and b <= 0x7A) or b == 0x5F then
      return true
    elseif (b >= 0x30 and b <= 0x39) or b == 0x2E then
      -- continue scanning backward
    else
      return false
    end
  end
  return false
end

function M.ends_with_digit_dot(s)
  local len = #s
  if len < 2 or byte(s, len) ~= 0x2E then
    return false
  end
  local b = byte(s, len - 1)
  return b >= 0x30 and b <= 0x39
end

-- Unified SC-15 language- & case-agnostic decimal/version split guard.
function M.is_decimal_dot_join(lt, rt, b_trimmed, a_width, wrap_width, left_full)
  if not M.ends_with_digit_dot(lt) or not rt:match("^%d") then
    return false
  end
  if b_trimmed:match("^%d+[%.%)]%s") then
    return false
  end
  local lt_clean = lt:gsub("^[`'\"%(%[{]+", "")
  if lt_clean:match("^[vV]%d+[%.%d]*%.$")
    or lt_clean:match("^%d+%.%d+[%.%d]*%.$")
    or lt:match("^[%(%[%{=%*%+%-%/<>~]%d+%.$")
    or rt:match("^%d+[%)%]%}%,%;%%]")
    or rt:match("^%d+%.%d")
  then
    return true
  end
  local lf = left_full or lt
  if lf:match("[%*%+%-%/%%=<>%(%[,][ \t]*%d+%.$") then
    return true
  end
  local after_digits = b_trimmed:match("^%d+(.*)$") or ""
  local ends_proper_label_num = lf:match("[%u][%w_%-]*[ \t]+%d+%.$") ~= nil
  if after_digits == "" then
    return not ends_proper_label_num
  end
  local first_cp = u.decode_at(after_digits, 1)
  if u.is_cjk_punct(first_cp) or after_digits:match("^[%.,;:!%?%)%]]") then
    return true
  end
  local lead_digits = rt:match("^(%d+)") or rt
  local hard_wrap_overflow = wrap_width ~= nil
    and a_width ~= nil
    and a_width >= wrap_width - 1
    and (a_width + #lead_digits) > wrap_width
  return (not ends_proper_label_num) and hard_wrap_overflow
end

-- Unified mid-token dotted continuation check shared by boundary & token layers.
function M.is_mid_token_dot(ascii_tail, right, paired, a_width, wrap_width, left_full)
  if M.ends_with_ident_dot(ascii_tail)
    and (right:match("^[%a_][%w_.]*%(") ~= nil or (paired and right:match("^[%l%d_]") ~= nil))
  then
    return true, "TOKEN_DOTTED_IDENT_OR_EXT"
  end
  local rt_ascii = M.leading_ascii_token(M.first_token(right))
  if M.is_decimal_dot_join(ascii_tail, rt_ascii, right, a_width, wrap_width, left_full) then
    return true, "TOKEN_DECIMAL_OR_VERSION"
  end
  return false, nil
end

function M.is_mid_token_hyphen(ascii_tail, right)
  return sub(ascii_tail, -1) == "-"
    and ascii_tail ~= "-"
    and not ascii_tail:match("^%-%-+$")
    and right:match("^[%w_]") ~= nil
end

local function check_hyphen_join(lt, l_last, r_first)
  if (l_last == "-" and lt ~= "-" and lt ~= "--" and lt ~= "---" and not lt:match("^%-%-+$"))
    and r_first and r_first:match("[%w_]")
  then
    return true
  end
  if l_last == "_" and lt ~= "_" and r_first and r_first:match("[%w_]") then
    return true
  end
  if (lt:match("^%-%-") or lt:match("^[%u%d_]+$")) and (r_first == "-" or r_first == "_") then
    return true
  end
  return false
end

local function check_url_join(lt, rt, l_last, r_first, a_width, wrap_width, tab_width, at_wrap, no_space_line)
  if M.is_path_cont_char(l_last) and not lt:match("[%.!?,;:]$") then
    return true
  end
  if byte(rt, 1) >= 0x80 then
    return false
  end
  local url_ext_ok, url_ext = M.starts_with_ext_continuation(rt, true)
  if l_last == "." and url_ext_ok and url_ext ~= "a" and url_ext ~= "i" then
    return true
  end
  local r_slash_ok = r_first ~= "/"
    or at_wrap
    or (wrap_width ~= nil and (a_width + u.display_width(rt, tab_width)) > wrap_width)
  if r_slash_ok and M.is_path_cont_char(r_first) and not M.is_plain_word(rt) then
    return true
  end
  if rt:match("^[%w_%-]+[/%?&=%%#]") then
    return true
  end
  if r_slash_ok and M.is_url_like_fragment(rt) and not M.is_plain_word(rt) then
    return true
  end
  if r_slash_ok and at_wrap and not M.is_plain_word(rt) then
    return true
  end
  if at_wrap and no_space_line and rt:match("^[%l%d]") and not COMMON_SHORT_WORDS[rt:match("^([%l]+)") or ""] then
    return true
  end
  if r_slash_ok and no_space_line and a_width >= 24 and rt:match("^[%l%d][%w_%-]*") and M.is_url_like_fragment(rt) then
    return true
  end
  return false
end

local function check_path_join(lt, rt, l_last, r_first, a_width, at_wrap_path, no_space_line)
  if l_last == "/" or l_last == "-" or l_last == "_" then
    return true
  end
  if l_last == "." and M.starts_with_ext_continuation(rt, false) then
    return true
  end
  if byte(rt, 1) >= 0x80 then
    return false
  end
  if not M.ends_with_known_ext(lt) then
    local r_is_upper = r_first ~= nil and r_first:match("^[A-Z]$") ~= nil
    if not r_is_upper then
      if M.is_path_cont_char(r_first) and not M.is_plain_word(rt) then
        return true
      end
      if at_wrap_path and (rt:find("/", 1, true) ~= nil or rt:match("^[%w_%-]+%.[%a][%w]?[%w]?[%w]?$") or not M.is_plain_word(rt)) then
        return true
      end
      if at_wrap_path and no_space_line and rt:match("^[%l%d]") and not COMMON_SHORT_WORDS[rt:match("^([%l]+)") or ""] then
        return true
      end
      if no_space_line and a_width >= 24 and rt:match("^[%l%d][%w_%-%.]*") and not M.is_plain_word(rt) then
        return true
      end
    end
  end
  return false
end

local function check_long_ascii_join(lt, rt, l_last, r_first, tab_width, at_wrap, no_space_line)
  if byte(rt, 1) >= 0x80 then
    return false
  end
  local lt_w = u.display_width(lt, tab_width)
  local l_is_ascii_tok_char = l_last ~= nil and l_last:match("^[%w_%-%./:=]$") ~= nil
  if no_space_line and lt_w >= 28 and l_is_ascii_tok_char and not lt:match("[%.!?,;:]$") then
    if at_wrap and r_first and r_first:match("[%w_%-%.]") then
      return true
    end
    if r_first and (r_first == "_" or r_first == "-" or r_first == "." or r_first == "/") then
      return true
    end
    if (rt:find("_", 1, true) or rt:find("-", 1, true) or rt:find("/", 1, true)) and not lt:find("[ \t]") and not M.is_plain_word(rt) then
      return true
    end
  end
  if at_wrap and lt_w >= 20 and l_is_ascii_tok_char and not lt:match("[%.!?,;:]$") then
    if r_first and r_first:match("[%w_%-%.]") and not M.is_plain_word(rt) then
      return true
    end
  end
  return false
end

-- Check if `a_trimmed` ends with a token forced-wrapped onto `b_trimmed`.
-- Returns: is_join, is_definite, reason_code (or nil).
function M.check_token_join(a_trimmed, b_trimmed, wrap_width, tab_width, a_width, a_no_space, left_full)
  local lt_raw = M.last_token(a_trimmed)
  local rt_raw = M.first_token(b_trimmed)
  if lt_raw == "" or rt_raw == "" then
    return false, false, nil
  end
  local lt = M.trailing_ascii_token(lt_raw)
  local rt = M.leading_ascii_token(rt_raw)
  if a_width == nil then
    a_width = u.display_width(a_trimmed, tab_width)
  end
  if M.is_separate_url_or_path(lt, rt, a_width, wrap_width) then
    return false, false, nil
  end

  local l_last = u.last_char(lt)
  local r_first = u.first_char(rt)
  local at_wrap = wrap_width ~= nil and a_width >= (wrap_width - 2)
  local at_wrap_path = wrap_width ~= nil and a_width >= (wrap_width - 3)
  local no_space_line = a_no_space
  if no_space_line == nil then
    no_space_line = not a_trimmed:find("[ \t]")
  end

  if check_hyphen_join(lt, l_last, r_first) then
    return true, true, "TOKEN_HYPHEN_CONT"
  end
  if M.is_url_token(lt) then
    if check_url_join(lt, rt, l_last, r_first, a_width, wrap_width, tab_width, at_wrap, no_space_line) then
      return true, true, "TOKEN_URL_WRAP"
    end
    return false, false, nil
  end
  if M.is_path_token(lt) then
    if check_path_join(lt, rt, l_last, r_first, a_width, at_wrap_path, no_space_line) then
      return true, true, "TOKEN_PATH_WRAP"
    end
    return false, false, nil
  end
  if M.ends_with_ident_dot(lt) then
    if rt:match("^[%a_][%w_.]*%(") then
      return true, true, "TOKEN_DOTTED_IDENT_OR_EXT"
    end
    local ext_ok, ext = M.starts_with_ext_continuation(rt, true)
    if ext_ok and ext and M.KNOWN_FILE_EXTS[ext:lower()] then
      return true, true, "TOKEN_DOTTED_IDENT_OR_EXT"
    end
  end
  if M.is_decimal_dot_join(lt, rt, b_trimmed, a_width, wrap_width, left_full) then
    return true, true, "TOKEN_DECIMAL_OR_VERSION"
  end
  if lt:match("^[%a%d_%-]+:[%x%w_%-]+$") and (at_wrap or (no_space_line and a_width >= 24)) and r_first and r_first:match("[%w_%-%./]") then
    return true, true, "TOKEN_COLON_PREFIX"
  end
  if check_long_ascii_join(lt, rt, l_last, r_first, tab_width, at_wrap, no_space_line) then
    return true, true, "TOKEN_LONG_ASCII_WRAP"
  end
  if r_first == "." and rt:match("^%.[%d%a]") and l_last and l_last:match("[%d%a]") and at_wrap then
    return true, true, "TOKEN_LEADING_DOT_CONT"
  end
  return false, false, nil
end

-- Determine the separator ("", " ") when joining trimmed `a` and trimmed `b`.
function M.join_separator(a_trimmed, b_trimmed, wrap_width, tab_width, a_width, a_no_space, pre_tok_join)
  if a_trimmed == "" or b_trimmed == "" then
    return ""
  end
  local token_join = pre_tok_join
  if token_join == nil then
    token_join = M.check_token_join(a_trimmed, b_trimmed, wrap_width, tab_width, a_width, a_no_space)
  end
  if token_join then
    return ""
  end
  local _, lcp = u.last_char(a_trimmed)
  local _, rcp = u.first_char(b_trimmed)
  if u.is_cjk_ideograph(lcp) and u.is_cjk_ideograph(rcp) then
    return ""
  end
  if u.is_cjk_punct(lcp) or u.is_cjk_punct(rcp) then
    return ""
  end
  if (u.is_smart_quote_open(lcp) or u.is_smart_quote_close(lcp)) and u.is_cjk(rcp) then
    return ""
  end
  if u.is_cjk(lcp) and (u.is_smart_quote_open(rcp) or u.is_smart_quote_close(rcp)) then
    return ""
  end
  return " "
end

return M
