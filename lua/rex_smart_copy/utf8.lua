-- Pure-Lua UTF-8 decoder, East Asian display-width helpers, canonical
-- CJK/punctuation/delimiter sets, and O(L) whitespace trimmers.
-- Compatible with Lua 5.1, LuaJIT, 5.2, 5.3, 5.4, and 5.5 (no bitwise ops,
-- no dependency on the Lua 5.3+ `utf8` standard library).

local M = {}

local byte = string.byte
local sub = string.sub

-- Decode one UTF-8 character starting at byte index `pos` (1-indexed).
-- Returns: codepoint (or nil if invalid byte), next_pos, is_valid
function M.decode_at(s, pos)
  pos = pos or 1
  local len = #s
  if pos > len then
    return nil, pos, false
  end

  local b1 = byte(s, pos)
  if b1 < 0x80 then
    return b1, pos + 1, true
  elseif b1 >= 0xC2 and b1 <= 0xDF then
    if pos + 1 <= len then
      local b2 = byte(s, pos + 1)
      if b2 >= 0x80 and b2 <= 0xBF then
        local cp = (b1 - 0xC0) * 64 + (b2 - 0x80)
        return cp, pos + 2, true
      end
    end
  elseif b1 >= 0xE0 and b1 <= 0xEF then
    if pos + 2 <= len then
      local b2 = byte(s, pos + 1)
      local b3 = byte(s, pos + 2)
      local b2_ok = b2 >= 0x80 and b2 <= 0xBF
      local b3_ok = b3 >= 0x80 and b3 <= 0xBF
      if b1 == 0xE0 then
        b2_ok = b2 >= 0xA0 and b2 <= 0xBF
      elseif b1 == 0xED then
        b2_ok = b2 >= 0x80 and b2 <= 0x9F
      end
      if b2_ok and b3_ok then
        local cp = (b1 - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
        return cp, pos + 3, true
      end
    end
  elseif b1 >= 0xF0 and b1 <= 0xF4 then
    if pos + 3 <= len then
      local b2 = byte(s, pos + 1)
      local b3 = byte(s, pos + 2)
      local b4 = byte(s, pos + 3)
      local b2_ok = b2 >= 0x80 and b2 <= 0xBF
      if b1 == 0xF0 then
        b2_ok = b2 >= 0x90 and b2 <= 0xBF
      elseif b1 == 0xF4 then
        b2_ok = b2 >= 0x80 and b2 <= 0x8F
      end
      if b2_ok and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
        local cp = (b1 - 0xF0) * 262144 + (b2 - 0x80) * 4096 + (b3 - 0x80) * 64 + (b4 - 0x80)
        return cp, pos + 4, true
      end
    end
  end

  -- Invalid UTF-8 byte: advance by 1 byte so iteration always terminates.
  return nil, pos + 1, false
end

-- Check whether a codepoint is zero-width (control or combining/variation/ZWJ).
function M.is_zero_width(cp)
  if cp == nil then
    return false
  end
  if cp < 0x20 or (cp >= 0x7F and cp <= 0x9F) then
    return true
  end
  if (cp >= 0x0300 and cp <= 0x036F)
    or (cp >= 0x1AB0 and cp <= 0x1AFF)
    or (cp >= 0x1DC0 and cp <= 0x1DFF)
    or (cp >= 0x200B and cp <= 0x200F)
    or (cp >= 0x202A and cp <= 0x202E)
    or (cp >= 0x2060 and cp <= 0x206F)
    or (cp >= 0x20D0 and cp <= 0x20FF)
    or (cp >= 0x3099 and cp <= 0x309A)
    or (cp >= 0xFE00 and cp <= 0xFE0F)
    or cp == 0xFEFF
    or (cp >= 0xE0100 and cp <= 0xE01EF)
  then
    return true
  end
  return false
end

-- Check whether a codepoint is a CJK / East Asian ideograph, kana, or hangul.
-- Note: excludes CJK punctuation (handled separately by is_cjk_punct).
function M.is_cjk_ideograph(cp)
  if cp == nil then
    return false
  end
  return (cp >= 0x2E80 and cp <= 0x2FFF)       -- CJK Radicals / Kangxi / IDC
    or (cp >= 0x3040 and cp <= 0x3098)         -- Hiragana (non-combining)
    or (cp >= 0x309B and cp <= 0x309F)         -- Hiragana
    or (cp >= 0x30A0 and cp <= 0x30FF)         -- Katakana
    or (cp >= 0x3100 and cp <= 0x312F)         -- Bopomofo
    or (cp >= 0x3130 and cp <= 0x318F)         -- Hangul Compatibility Jamo
    or (cp >= 0x3190 and cp <= 0x31FF)         -- Kanbun / Bopomofo Ext / Katakana Ext
    or (cp >= 0x3200 and cp <= 0x32FF)         -- Enclosed CJK
    or (cp >= 0x3300 and cp <= 0x33FF)         -- CJK Compatibility
    or (cp >= 0x3400 and cp <= 0x4DBF)         -- CJK Unified Ideographs Ext A
    or (cp >= 0x4E00 and cp <= 0x9FFF)         -- CJK Unified Ideographs
    or (cp >= 0xA000 and cp <= 0xA4CF)         -- Yi
    or (cp >= 0xAC00 and cp <= 0xD7A3)         -- Hangul Syllables
    or (cp >= 0xF900 and cp <= 0xFAFF)         -- CJK Compatibility Ideographs
    or (cp >= 0x20000 and cp <= 0x2FFFD)       -- CJK Unified Ideographs Ext B-F+
    or (cp >= 0x30000 and cp <= 0x3FFFD)       -- CJK Unified Ideographs Ext G-I+
end

-- Check whether a codepoint is CJK / fullwidth punctuation or symbol.
function M.is_cjk_punct(cp)
  if cp == nil then
    return false
  end
  return (cp >= 0x3000 and cp <= 0x303E)       -- CJK Symbols and Punctuation
    or (cp >= 0xFE10 and cp <= 0xFE19)         -- Vertical Forms
    or (cp >= 0xFE30 and cp <= 0xFE6F)         -- CJK Compatibility Forms / Small Variants
    or (cp >= 0xFF01 and cp <= 0xFF60)         -- Fullwidth Forms
    or (cp >= 0xFFE0 and cp <= 0xFFE6)         -- Fullwidth Signs
end

-- True for any CJK ideograph/kana/hangul OR CJK/fullwidth punctuation.
function M.is_cjk(cp)
  return M.is_cjk_ideograph(cp) or M.is_cjk_punct(cp)
end

-- Canonical CJK/fullwidth punctuation & delimiter tables (single source of truth).
M.INLINE_CJK_PUNCT = {
  [0xFF0C] = true, -- ，
  [0x3001] = true, -- 、
  [0x3002] = true, -- 。
  [0xFF1B] = true, -- ；
  [0xFF1A] = true, -- ：
  [0xFF09] = true, -- ）
  [0xFF01] = true, -- ！
  [0xFF1F] = true, -- ？
  [0x3011] = true, -- 】
  [0x300D] = true, -- 」
  [0x300F] = true, -- 』
  [0x300B] = true, -- 》
}

M.INLINE_ATTACH_PUNCT = {
  [0xFF0C] = true, [0x3001] = true, [0x3002] = true, [0xFF1B] = true,
  [0xFF1A] = true, [0xFF09] = true, [0xFF01] = true, [0xFF1F] = true,
  [0x3011] = true, [0x300D] = true, [0x300F] = true, [0x300B] = true,
  [0x29] = true,   -- )
  [0x5D] = true,   -- ]
}

M.DELIM_CLOSE = {
  [0xFF08] = 0xFF09, -- （ ）
  [0x0028] = 0x0029, -- ( )
  [0x3010] = 0x3011, -- 【 】
  [0x300C] = 0x300D, -- 「 」
  [0x300E] = 0x300F, -- 『 』
  [0x300A] = 0x300B, -- 《 》
}

M.DELIM_IS_CLOSE = {
  [0xFF09] = true,
  [0x0029] = true,
  [0x3011] = true,
  [0x300D] = true,
  [0x300F] = true,
  [0x300B] = true,
}

M.DELIM_FULLWIDTH_CLOSE = {
  [0xFF09] = true,
  [0x3011] = true,
  [0x300D] = true,
  [0x300F] = true,
  [0x300B] = true,
}

-- CJK punctuation that never starts an intentional standalone line (kinsoku).
function M.is_cjk_kinsoku_start(cp)
  return M.INLINE_CJK_PUNCT[cp] == true
end

-- Curly / smart quotes commonly used in both Chinese and English prose.
function M.is_smart_quote_open(cp)
  return cp == 0x201C or cp == 0x2018 -- “ ‘
end

function M.is_smart_quote_close(cp)
  return cp == 0x201D or cp == 0x2019 -- ” ’
end

-- Check whether a codepoint is wide (2 terminal columns).
function M.is_wide(cp)
  if cp == nil then
    return false
  end
  if M.is_zero_width(cp) then
    return false
  end
  if (cp >= 0x1100 and cp <= 0x115F)           -- Hangul Jamo init
    or M.is_cjk_ideograph(cp)
    or M.is_cjk_punct(cp)
    or (cp >= 0x1F300 and cp <= 0x1FAFF)       -- Common Emoji / Pictographs
  then
    return true
  end
  return false
end

-- Return terminal column width for a single Unicode codepoint.
function M.char_width(cp)
  if cp == nil then
    return 1
  end
  if M.is_zero_width(cp) then
    return 0
  end
  if M.is_wide(cp) then
    return 2
  end
  return 1
end

-- Compute display width of UTF-8 string `s` in terminal columns.
function M.display_width(s, tab_width)
  if not s or s == "" then
    return 0
  end
  tab_width = tab_width or 4
  local width = 0
  local pos = 1
  local len = #s
  while pos <= len do
    local cp, next_pos = M.decode_at(s, pos)
    if cp == 0x09 then -- '\t'
      width = width + (tab_width - (width % tab_width))
    else
      width = width + M.char_width(cp)
    end
    pos = next_pos
  end
  return width
end

-- Return true if string contains at least one CJK ideograph/kana/hangul/punct.
function M.has_cjk(s)
  if not s or s == "" then
    return false
  end
  local pos = 1
  local len = #s
  while pos <= len do
    local cp, next_pos = M.decode_at(s, pos)
    if M.is_cjk(cp) then
      return true
    end
    pos = next_pos
  end
  return false
end

-- Return true if string contains at least one CJK ideograph (punct alone excluded).
function M.has_ideograph(s)
  if not s or s == "" then
    return false
  end
  local pos = 1
  local len = #s
  while pos <= len do
    local cp, next_pos = M.decode_at(s, pos)
    if M.is_cjk_ideograph(cp) then
      return true
    end
    pos = next_pos
  end
  return false
end

-- Count CJK ideographs in `s`.
function M.count_ideographs(s)
  if not s or s == "" then
    return 0
  end
  local n = 0
  local pos = 1
  local len = #s
  while pos <= len do
    local cp, next_pos = M.decode_at(s, pos)
    if M.is_cjk_ideograph(cp) then
      n = n + 1
    end
    pos = next_pos
  end
  return n
end

-- Return true if string contains at least one CJK/fullwidth punctuation mark.
function M.has_cjk_punct(s)
  if not s or s == "" then
    return false
  end
  local pos = 1
  local len = #s
  while pos <= len do
    local cp, next_pos = M.decode_at(s, pos)
    if M.is_cjk_punct(cp) then
      return true
    end
    pos = next_pos
  end
  return false
end

-- Return first UTF-8 character substring and its codepoint (nil, nil if empty).
function M.first_char(s)
  if not s or s == "" then
    return nil, nil
  end
  local cp, next_pos = M.decode_at(s, 1)
  return sub(s, 1, next_pos - 1), cp
end

-- Return last UTF-8 character substring and its codepoint (nil, nil if empty).
-- O(1): scans backward at most 4 bytes over UTF-8 continuation bytes (0x80..0xBF).
function M.last_char(s)
  if not s or s == "" then
    return nil, nil
  end
  local len = #s
  local p = len
  local min_p = len - 3
  if min_p < 1 then
    min_p = 1
  end
  while p > min_p do
    local b = byte(s, p)
    if b >= 0x80 and b <= 0xBF then
      p = p - 1
    else
      break
    end
  end
  local cp, next_pos, ok = M.decode_at(s, p)
  if ok and next_pos == len + 1 then
    return sub(s, p, len), cp
  end
  -- Invalid UTF-8 tail byte: match previous behavior safely.
  return sub(s, len, len), nil
end

-- Return the display width of the first whitespace-delimited token of `s`.
function M.first_token_width(s, tab_width)
  if not s or s == "" then
    return 0
  end
  local tok = s:match("^%s*(%S+)")
  if not tok then
    return 0
  end
  return M.display_width(tok, tab_width)
end

-- Return the display width of the first visual unit of `s`:
-- for CJK opening char, returns that single char's width (2);
-- otherwise returns the width of the first whitespace-delimited token.
function M.first_wrap_unit_width(s, tab_width)
  if not s or s == "" then
    return 0
  end
  local trimmed = s:match("^%s*(.*)$") or ""
  if trimmed == "" then
    return 0
  end
  local ch, cp = M.first_char(trimmed)
  if M.is_cjk(cp) then
    return M.char_width(cp)
  end
  local tok = trimmed:match("^(%S+)")
  return M.display_width(tok or ch, tab_width)
end

-- Check whether a codepoint is a box-drawing or block-border character.
function M.is_box_drawing(cp)
  if cp == nil then
    return false
  end
  return (cp >= 0x2500 and cp <= 0x257F)
end

-- Check whether a codepoint is a sentence-ending punctuation mark.
function M.is_sentence_end(cp)
  return cp == 0x2E    -- '.'
    or cp == 0x21      -- '!'
    or cp == 0x3F      -- '?'
    or cp == 0x3002    -- '。'
    or cp == 0xFF01    -- '！'
    or cp == 0xFF1F    -- '？'
end

-- Check whether a codepoint is a colon (ASCII or fullwidth).
function M.is_colon(cp)
  return cp == 0x3A or cp == 0xFF1A -- ':' '：'
end

-- Check whether a codepoint is a semicolon (ASCII or fullwidth).
function M.is_semicolon(cp)
  return cp == 0x3B or cp == 0xFF1B -- ';' '；'
end

-- Check whether a codepoint is an ASCII letter or digit.
function M.is_ascii_alnum(cp)
  if cp == nil then
    return false
  end
  return (cp >= 0x30 and cp <= 0x39)
    or (cp >= 0x41 and cp <= 0x5A)
    or (cp >= 0x61 and cp <= 0x7A)
end

-- Byte-level ASCII helpers (zero nil checks for tight O(L) byte scans).
function M.is_ascii_alpha_byte(b)
  return (b >= 0x41 and b <= 0x5A) or (b >= 0x61 and b <= 0x7A)
end

function M.is_ascii_alnum_byte(b)
  return (b >= 0x41 and b <= 0x5A) or (b >= 0x61 and b <= 0x7A) or (b >= 0x30 and b <= 0x39)
end

-- Strip trailing spaces, tabs, and CR characters (O(L) backward byte scan).
function M.trim_trailing_ws(line)
  local len = #line
  local p = len
  while p >= 1 do
    local b = byte(line, p)
    if b == 0x20 or b == 0x09 or b == 0x0D then
      p = p - 1
    else
      break
    end
  end
  if p == len then
    return line
  end
  return sub(line, 1, p)
end

-- Two-pointer whitespace trim (leading spaces/tabs, trailing spaces/tabs/CR; O(L)).
function M.trim_ws(line)
  local len = #line
  local s = 1
  while s <= len do
    local b = byte(line, s)
    if b == 0x20 or b == 0x09 then
      s = s + 1
    else
      break
    end
  end
  local e = len
  while e >= s do
    local b = byte(line, e)
    if b == 0x20 or b == 0x09 or b == 0x0D then
      e = e - 1
    else
      break
    end
  end
  if s == 1 and e == len then
    return line
  end
  return sub(line, s, e)
end

-- Strip trailing ASCII spaces only (O(L), preserves trailing tabs inside fences).
function M.trim_trailing_spaces(line)
  local len = #line
  local p = len
  while p >= 1 and byte(line, p) == 0x20 do
    p = p - 1
  end
  if p == len then
    return line
  end
  return sub(line, 1, p)
end

-- Strip `target_cols` leading columns of spaces/tabs from `s`.
-- If `s` has fewer than `target_cols` columns of leading whitespace,
-- strips all leading whitespace.
function M.strip_leading_cols(s, target_cols, tab_width)
  if not s or s == "" or target_cols <= 0 then
    return s or ""
  end
  tab_width = tab_width or 4
  local cols = 0
  local pos = 1
  local len = #s
  while pos <= len and cols < target_cols do
    local b = byte(s, pos)
    if b == 0x20 then -- ' '
      cols = cols + 1
      pos = pos + 1
    elseif b == 0x09 then -- '\t'
      local next_cols = cols + (tab_width - (cols % tab_width))
      if next_cols <= target_cols then
        cols = next_cols
        pos = pos + 1
      else
        -- Partial tab consumption: replace remaining space columns.
        return string.rep(" ", next_cols - target_cols) .. sub(s, pos + 1)
      end
    else
      break
    end
  end
  return sub(s, pos)
end

return M
