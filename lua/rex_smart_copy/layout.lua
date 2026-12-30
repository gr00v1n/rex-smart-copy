-- Stages 1-3 of Rex Smart Copy pipeline:
--   Stage 1: Margin stripping, fence marking, viewport padding normalization
--   Stage 2: Cached line feature extraction (code_score via `classify` table)
--   Stage 3: Wrap-width inference, delimiter stack, list context, raw code detection
-- Depends on `utf8`, `classify`, and `inline`. Pure Lua (5.1 / LuaJIT / 5.3-5.5).

local u = require("rex_smart_copy.utf8")
local tok = require("rex_smart_copy.token")
local c = require("rex_smart_copy.classify")
local inline = require("rex_smart_copy.inline")

local M = {}

local byte = string.byte
local sub = string.sub

-- ============================================================================
-- Margin stripping (decomposed from `strip_common_margin`)
-- ============================================================================

local GUTTER_CHARS = { "▎", "▏" }

-- Step 1: Strip uniform non-blockquote sidebar gutters (`▎ `, `▏ `).
-- `│` (U+2502) and `┃` (U+2503) are excluded so blockquotes/callouts stay intact.
local function strip_sidebar_gutter(lines, should_preserve_blank)
  for _, line in ipairs(lines) do
    if not c.is_blank(line) and (c.is_box_border_line(line) or c.is_tree_line(line)) then
      return lines
    end
  end
  for _, gc in ipairs(GUTTER_CHARS) do
    local ok = true
    for _, line in ipairs(lines) do
      if not c.is_blank(line) then
        local tl = line:match("^[ \t]*(.*)$") or ""
        if sub(tl, 1, #gc) ~= gc then
          ok = false
          break
        end
        local after = sub(tl, #gc + 1)
        if c.count_box_verts(after) > 0 then
          ok = false
          break
        end
        if after ~= "" and sub(after, 1, 1) ~= " " and sub(after, 1, 1) ~= "\t" then
          ok = false
          break
        end
      end
    end
    if ok then
      local work = {}
      for i, line in ipairs(lines) do
        if c.is_blank(line) then
          work[i] = should_preserve_blank(i) and line or ""
        else
          local tl = line:match("^[ \t]*(.*)$") or ""
          local after = sub(tl, #gc + 1)
          if sub(after, 1, 1) == " " then
            after = sub(after, 2)
          end
          work[i] = after
        end
      end
      return work
    end
  end
  local copy = {}
  for i, line in ipairs(lines) do
    copy[i] = line
  end
  return copy
end

-- Step 2: Strip uniform outer leading whitespace across all non-blank lines.
local function strip_uniform_indent(work, tab_width, should_preserve_blank)
  local min_indent = nil
  for _, line in ipairs(work) do
    if not c.is_blank(line) then
      local _, cols = c.split_indent(line, tab_width)
      if min_indent == nil or cols < min_indent then
        min_indent = cols
      end
    end
  end
  min_indent = min_indent or 0
  if min_indent == 0 then
    return nil, 0
  end
  local out = {}
  for i, line in ipairs(work) do
    if c.is_blank(line) and not should_preserve_blank(i) then
      out[i] = ""
    else
      out[i] = u.strip_leading_cols(line, min_indent, tab_width)
    end
  end
  return out, min_indent
end

local function is_same_list_family(a, b)
  if a.kind ~= b.kind then return false end
  if a.kind == "ordered" then
    local da = a.marker:match("([%.%)])%s*$")
    local db = b.marker:match("([%.%)])%s*$")
    return da ~= nil and da == db
  end
  local ma = a.marker:match("^(%S+)")
  local mb = b.marker:match("^(%S+)")
  return ma ~= nil and ma == mb
end

local function line_has_unclosed_paren(s)
  local d_fw, d_as, p = 0, 0, 1
  while p <= #s do
    local cp, nxt = u.decode_at(s, p)
    if cp == 0xFF08 then d_fw = d_fw + 1
    elseif cp == 0xFF09 and d_fw > 0 then d_fw = d_fw - 1
    elseif cp == 0x28 then d_as = d_as + 1
    elseif cp == 0x29 and d_as > 0 then d_as = d_as - 1
    end
    p = nxt
  end
  return d_fw > 0 or d_as > 0
end

local function slice_outer_margin(work, first_idx, strip_cols, tab_width, should_preserve_blank)
  local out = {}
  for i, line in ipairs(work) do
    if i <= first_idx then
      out[i] = line
    elseif c.is_blank(line) and not should_preserve_blank(i) then
      out[i] = ""
    else
      out[i] = u.strip_leading_cols(line, strip_cols, tab_width)
    end
  end
  return out, strip_cols
end

-- Step 3a: First-line outer-margin asymmetry for list selections (SC-13 guarded).
local function strip_asymmetric_list_margin(work, first_idx, first_item, tab_width, should_preserve_blank)
  if first_item.indent_cols ~= 0 or c.is_yaml_kv(first_item.rest) or c.code_score(first_item.rest) >= 3 then
    return nil, 0
  end
  local second_idx, rest_min = nil, nil
  for i = first_idx + 1, #work do
    if not c.is_blank(work[i]) then
      if not second_idx then second_idx = i end
      local _, cols = c.split_indent(work[i], tab_width)
      if rest_min == nil or cols < rest_min then rest_min = cols end
    end
  end
  if not second_idx or not rest_min or rest_min < 1 or rest_min > 4 then
    return nil, 0
  end

  local has_sibling, has_yaml_list_item, has_any_deeper_list_item = false, false, false
  local unordered_sib_count, seen_first_item_at_min, has_ordered_seq = 0, false, false
  local first_num = first_item.kind == "ordered" and tonumber(first_item.marker:match("^(%d+)")) or nil
  for i = first_idx + 1, #work do
    if not c.is_blank(work[i]) then
      local _, cols = c.split_indent(work[i], tab_width)
      local it = c.parse_list_item(work[i], tab_width)
      if it and cols >= rest_min and c.is_yaml_kv(it.rest) then
        has_yaml_list_item = true
        break
      end
      if cols == rest_min and it then
        if not seen_first_item_at_min then
          seen_first_item_at_min = true
          if first_item.kind == "ordered" and first_num and is_same_list_family(first_item, it) then
            local sib_num = tonumber(it.marker:match("^(%d+)"))
            if sib_num and sib_num == first_num + 1 then
              has_ordered_seq = true
            end
          end
        end
        if is_same_list_family(first_item, it) then
          has_sibling = true
          if it.kind ~= "ordered" then
            unordered_sib_count = unordered_sib_count + 1
          end
        end
      elseif cols > rest_min and it then
        has_any_deeper_list_item = true
      end
    end
  end
  if has_yaml_list_item then
    return nil, 0
  end

  local _, second_cols = c.split_indent(work[second_idx], tab_width)
  local second_item = c.parse_list_item(work[second_idx], tab_width)
  local ordered_ok = (first_item.kind ~= "ordered") or has_ordered_seq
  local t1 = second_cols >= rest_min and second_item == nil
  local t2 = second_cols > rest_min
  local has_outer_margin_proof = has_sibling and ordered_ok and (t1 or t2)

  local first_trim = u.trim_trailing_ws(first_item.rest)
  local first_ends_colon = first_trim:match(":$") ~= nil or first_trim:match("：$") ~= nil
  local _, first_last_cp = u.last_char(first_trim)
  local allow_simple_siblings = rest_min <= 2
    and not first_ends_colon
    and not line_has_unclosed_paren(first_trim)
    and (
      (has_ordered_seq and not has_any_deeper_list_item)
      or (unordered_sib_count >= 2 and (not has_any_deeper_list_item or u.is_sentence_end(first_last_cp)))
    )
  if has_sibling and ordered_ok and (has_outer_margin_proof or allow_simple_siblings) then
    return slice_outer_margin(work, first_idx, rest_min, tab_width, should_preserve_blank)
  end
  return nil, 0
end

-- Step 3b: Multi-paragraph outer-margin normalization (resilient to fences & `#` comments).
local function strip_multipara_outer_margin(work, first_idx, tab_width, should_preserve_blank)
  if c.code_score(work[first_idx]) >= 3 or c.parse_fence(work[first_idx]) then
    return nil, 0
  end
  local seen_blank, rest_min, has_post_blank_line = false, nil, false
  for i = first_idx + 1, #work do
    if c.is_blank(work[i]) then
      seen_blank = true
    else
      if seen_blank then has_post_blank_line = true end
      local _, cols = c.split_indent(work[i], tab_width)
      if rest_min == nil or cols < rest_min then rest_min = cols end
    end
  end
  if not has_post_blank_line or not rest_min or rest_min < 1 or rest_min > 4 then
    return nil, 0
  end

  local prose_or_list_at_min, single_hash_at_min = 0, 0
  local deeper_list_items, hard_code_or_yaml_at_min = 0, 0
  local in_post_blank, fence_ch, fence_len = false, nil, 0
  for i = first_idx + 1, #work do
    local line = work[i]
    if fence_ch then
      local fc, fl, finfo = c.parse_fence(line)
      if fc == fence_ch and fl >= fence_len and (finfo or ""):match("^[ \t]*$") then
        fence_ch, fence_len = nil, 0
      end
    elseif c.is_blank(line) then
      in_post_blank = true
    else
      local fc, fl = c.parse_fence(line)
      if fc then
        fence_ch, fence_len = fc, fl
      elseif in_post_blank then
        local _, cols = c.split_indent(line, tab_width)
        local it = c.parse_list_item(line, tab_width)
        local hd = c.is_heading(line, tab_width)
        local sc = c.code_score(line)
        local ykv = c.is_yaml_kv(line)
        local inner = line:match("^[ \t]*(.*)$") or ""
        local ih = inline.inspect_inline_head(inner)
        if cols == rest_min then
          if hd and inner:match("^#[ \t]") then
            single_hash_at_min = single_hash_at_min + 1
          elseif it or hd or (not ykv and sc == 0) or ih ~= nil then
            prose_or_list_at_min = prose_or_list_at_min + 1
          elseif (sc >= 3 and not ih) or ykv then
            hard_code_or_yaml_at_min = hard_code_or_yaml_at_min + 1
          end
        elseif cols > rest_min and it and sc < 3 and not ykv then
          deeper_list_items = deeper_list_items + 1
        end
      end
    end
  end
  if hard_code_or_yaml_at_min == 0 then
    prose_or_list_at_min = prose_or_list_at_min + single_hash_at_min
  end
  if prose_or_list_at_min >= 1
    and (prose_or_list_at_min + deeper_list_items) >= 2
    and prose_or_list_at_min > hard_code_or_yaml_at_min
    and (hard_code_or_yaml_at_min == 0 or prose_or_list_at_min >= 2)
  then
    return slice_outer_margin(work, first_idx, rest_min, tab_width, should_preserve_blank)
  end
  return nil, 0
end

function M.strip_common_margin(lines, tab_width, preserve_blank_ws)
  tab_width = tab_width or 4
  local function should_preserve_blank(i)
    return preserve_blank_ws == true or (type(preserve_blank_ws) == "table" and preserve_blank_ws[i])
  end
  local non_blank_count = 0
  for _, line in ipairs(lines) do
    if not c.is_blank(line) then
      non_blank_count = non_blank_count + 1
    end
  end
  if non_blank_count < 2 then
    return lines, 0
  end
  local work = strip_sidebar_gutter(lines, should_preserve_blank)
  local uniform_out, uniform_cols = strip_uniform_indent(work, tab_width, should_preserve_blank)
  if uniform_out then
    return uniform_out, uniform_cols
  end
  local first_idx = nil
  for i, line in ipairs(work) do
    if not c.is_blank(line) then
      first_idx = i
      break
    end
  end
  if first_idx then
    local first_item = c.parse_list_item(work[first_idx], tab_width)
    local out, stripped
    if first_item then
      out, stripped = strip_asymmetric_list_margin(work, first_idx, first_item, tab_width, should_preserve_blank)
    else
      out, stripped = strip_multipara_outer_margin(work, first_idx, tab_width, should_preserve_blank)
    end
    if out then
      return out, stripped
    end
  end
  return work, 0
end

-- ============================================================================
-- Stage 1: Fence marking, viewport right-padding, and line normalization
-- ============================================================================

function M.mark_fenced_lines(lines)
  local is_delim, is_body = {}, {}
  local in_fence, fence_char, fence_len = false, nil, 0
  for i, line in ipairs(lines) do
    local fc, fl, finfo = c.parse_fence(line)
    if in_fence then
      if fc == fence_char and fl >= fence_len and (finfo or ""):match("^[ \t]*$") then
        is_delim[i] = true
        in_fence, fence_char, fence_len = false, nil, 0
      else
        is_body[i] = true
      end
    elseif fc then
      is_delim[i] = true
      in_fence, fence_char, fence_len = true, fc, fl
    end
  end
  return is_delim, is_body
end

function M.detect_viewport_padding_width(lines, raw_widths)
  local n = #lines
  if n < 2 then return nil end
  local target_w = raw_widths[1]
  if not target_w or target_w < 40 then return nil end
  local trailing_sp = 0
  for i = 1, n do
    if raw_widths[i] ~= target_w then return nil end
    local line = lines[i]
    local last_b = #line > 0 and byte(line, #line) or nil
    if last_b == 0x09 then return nil end
    if last_b == 0x20 then trailing_sp = trailing_sp + 1 end
  end
  return trailing_sp >= 2 and target_w or nil
end

local function strip_box_gutter_once(line)
  local t = line:match("^[ \t]*(.*)$") or ""
  for _, gc in ipairs({ "│", "┃" }) do
    if sub(t, 1, #gc) == gc then
      local after = sub(t, #gc + 1)
      if after == "" or sub(after, 1, 1) == " " or sub(after, 1, 1) == "\t" then
        return after
      end
    end
  end
  return nil
end

local function trim_outer_blank_lines(norm, is_fence_delim, is_fence_body)
  local first_nb, last_nb = nil, nil
  for idx, line in ipairs(norm) do
    if is_fence_body[idx] or is_fence_delim[idx] or not c.is_blank(line) then
      if not first_nb then first_nb = idx end
      last_nb = idx
    end
  end
  if not first_nb or (first_nb == 1 and last_nb == #norm) then
    return norm, is_fence_delim, is_fence_body
  end
  local trimmed_norm, new_delim, new_body, out_idx = {}, {}, {}, 0
  for idx = first_nb, last_nb do
    out_idx = out_idx + 1
    trimmed_norm[out_idx] = norm[idx]
    new_delim[out_idx] = is_fence_delim[idx]
    new_body[out_idx] = is_fence_body[idx]
  end
  return trimmed_norm, new_delim, new_body
end

function M.normalize_lines(lines, opts, allow_margin_strip)
  local tab_width = opts and opts.tab_width or 4
  local trim_trailing = not (opts and opts.trim_trailing == false)
  local raw_widths, viewport_w = {}, nil
  if trim_trailing then
    for i, line in ipairs(lines) do
      raw_widths[i] = u.display_width(line, tab_width)
    end
    viewport_w = M.detect_viewport_padding_width(lines, raw_widths)
  end

  local work = allow_margin_strip and M.strip_common_margin(lines, tab_width, true) or lines
  local is_fence_delim, is_fence_body = M.mark_fenced_lines(work)

  local norm = {}
  local box_fence_char, box_fence_len = nil, 0
  for i, line in ipairs(work) do
    if not trim_trailing then
      norm[i] = line
    elseif is_fence_body[i] then
      if viewport_w and raw_widths[i] == viewport_w and #line > 0 and byte(line, #line) ~= 0x09 then
        norm[i] = u.trim_trailing_spaces(line)
      else
        norm[i] = line
      end
    elseif is_fence_delim[i] then
      norm[i] = u.trim_trailing_ws(line)
    else
      local box_after = strip_box_gutter_once(line)
      if box_after then
        local fc, fl, finfo = c.parse_fence(box_after)
        if box_fence_char then
          if fc == box_fence_char and fl >= box_fence_len and (finfo or ""):match("^[ \t]*$") then
            box_fence_char, box_fence_len = nil, 0
            norm[i] = u.trim_trailing_ws(line)
          elseif viewport_w and raw_widths[i] == viewport_w and #line > 0 and byte(line, #line) ~= 0x09 then
            norm[i] = u.trim_trailing_spaces(line)
          else
            norm[i] = line
          end
        elseif fc then
          box_fence_char, box_fence_len = fc, fl
          norm[i] = u.trim_trailing_ws(line)
        else
          norm[i] = u.trim_trailing_ws(line)
        end
      else
        box_fence_char, box_fence_len = nil, 0
        local bq_depth = c.parse_blockquote(line, tab_width)
        norm[i] = bq_depth > 0 and line or u.trim_trailing_ws(line)
      end
    end
  end

  if allow_margin_strip then
    return trim_outer_blank_lines(norm, is_fence_delim, is_fence_body)
  end
  return norm, is_fence_delim, is_fence_body
end

-- ============================================================================
-- Stage 2: Cached line features (ALWAYS calls `c.code_score` via table `c`)
-- ============================================================================

function M.get_code_score(entry)
  if not entry then return 0 end
  if entry.code_score == nil then
    entry.code_score = c.code_score(entry.raw)
  end
  return entry.code_score
end

function M.get_inline_head(entry, text)
  if not entry then return false end
  if entry.inline_head == nil then
    local t = text or entry.trim_text or entry.trim_inner or u.trim_ws(entry.raw)
    entry.inline_head = inline.inspect_inline_head(t) or false
  end
  return entry.inline_head
end

function M.extract_line_features(entry, tab_width)
  local w = entry.width
  if w == nil then
    w = u.display_width(u.trim_trailing_ws(entry.raw), tab_width)
    entry.width = w
  end
  local trim = u.trim_ws(entry.raw)
  entry.trim_inner = trim
  entry.trim_w = (entry.indent_cols == 0) and w or u.display_width(trim, tab_width)
  entry.has_cjk = u.has_cjk(trim)
  entry.no_space = not trim:find("[ \t]")
  return w, trim
end

-- ============================================================================
-- Stage 3: Wrap width, delimiters, list context, and raw code detection
-- ============================================================================

function M.min_prose_fill(width)
  return math.min(62, math.floor(width * 0.55))
end

function M.infer_wrap_width(entries, opts)
  local cols = opts and opts.cols or nil
  local tab_width = opts and opts.tab_width or 4
  local widths, max_w = {}, 0
  for _, e in ipairs(entries) do
    local w = e.width or u.display_width(e.raw, tab_width)
    widths[#widths + 1] = w
    if w > max_w then max_w = w end
  end
  if cols and cols > 0 then
    if #widths >= 3 and max_w >= 48 and max_w < cols - 10 then
      local near_max = 0
      for i = 1, #widths - 1 do
        if widths[i] >= max_w - 14 then near_max = near_max + 1 end
      end
      if near_max >= 2 then return max_w, true end
    end
    if max_w >= cols - 10 and max_w <= cols then
      return max_w, true
    end
    return cols, false
  end
  if max_w >= 40 then return max_w, true end
  return nil, false
end

function M.estimate_doc_wrap_width(classified, opts)
  local tab_width = opts and opts.tab_width or 4
  local candidates = {}
  for _, e in ipairs(classified) do
    if e.kind == "text" or e.kind == "list_item" then
      if e.width == nil then
        e.width = u.display_width(e.raw, tab_width)
      end
      candidates[#candidates + 1] = { raw = e.raw, width = e.width }
    end
  end
  if #candidates == 0 then
    return opts and opts.cols or nil, false
  end
  return M.infer_wrap_width(candidates, opts)
end

-- O(N) precomputed per-item wrap statistics + O(1) query (SC-22).
function M.build_wrap_stats(entries, wrap_width, tab_width)
  local stats = { total_non_sent = 0, total_near = 0, hit_non_sent = {}, hit_near = {} }
  if not wrap_width or not entries then
    return stats
  end
  for i = 1, #entries do
    local e = entries[i]
    local trim = e.trim_inner or u.trim_ws(e.raw)
    local w = e.width or u.display_width(u.trim_trailing_ws(e.raw), tab_width or 4)
    local _, lcp = u.last_char(trim)
    if w >= wrap_width - 4 and not u.is_sentence_end(lcp) then
      stats.hit_non_sent[i] = 1
      stats.total_non_sent = stats.total_non_sent + 1
    end
    if w >= wrap_width - 8 then
      stats.hit_near[i] = 1
      stats.total_near = stats.total_near + 1
    end
  end
  return stats
end

function M.query_independent_wrap(stats, skip_idx)
  if not stats then
    return false
  end
  local rem_non_sent = stats.total_non_sent - (skip_idx and stats.hit_non_sent[skip_idx] or 0)
  if rem_non_sent >= 1 then
    return true
  end
  local rem_near = stats.total_near - (skip_idx and stats.hit_near[skip_idx] or 0)
  return rem_near >= 2
end

function M.has_independent_wrap(entries, wrap_width, skip_idx, tab_width)
  if not wrap_width or not entries then
    return false
  end
  return M.query_independent_wrap(M.build_wrap_stats(entries, wrap_width, tab_width), skip_idx)
end

-- True when `mid_trim` is a short unwrapped interior line whose next line's
-- first wrap unit still fits well inside `prev_w - 6` (SC-18 non-sentence-end).
function M.is_short_unwrapped_interior(prev_w, mid_trim, mid_w, nxt_trim, nxt_inline_sep, wrap_w, tab_width)
  if nxt_inline_sep or not prev_w or not mid_w or not mid_trim or not nxt_trim or mid_trim == "" or nxt_trim == "" then
    return false
  end
  local _, lcp = u.last_char(mid_trim)
  local _, rcp = u.first_char(nxt_trim)
  if u.is_sentence_end(lcp) or u.is_colon(lcp) or u.is_semicolon(lcp) or u.is_cjk_kinsoku_start(rcp) then
    return false
  end
  if tok.check_token_join(mid_trim, nxt_trim, wrap_w, tab_width, mid_w, false, mid_trim) then
    return false
  end
  return (mid_w + 1 + u.first_wrap_unit_width(nxt_trim, tab_width)) <= (prev_w - 6)
end

function M.analyze_prose_block(entries, tab_width)
  local info = { cont_indent = nil, max_w = 0, has_clear_wrap = false, has_independent_wrap = false, line_count = #entries }
  if #entries == 0 then return info end
  local max_w, non_sentence_wide = 0, 0
  for i, e in ipairs(entries) do
    local w, trim = M.extract_line_features(e, tab_width)
    if w > max_w then max_w = w end
    if i < #entries then
      local _, lcp = u.last_char(trim)
      if w >= 55 and not u.is_sentence_end(lcp) then
        non_sentence_wide = non_sentence_wide + 1
      end
    end
  end
  info.max_w = max_w
  info.has_clear_wrap = non_sentence_wide >= 1
  if max_w >= 40 then
    info.has_independent_wrap = M.has_independent_wrap(entries, max_w, nil, tab_width)
  end
  if #entries >= 2 then
    local _, first_last_cp = u.last_char(entries[1].trim_inner)
    local first_ind, common_ind = entries[1].indent_cols, entries[2].indent_cols
    if not u.is_colon(first_last_cp) and common_ind > first_ind and common_ind <= 6 then
      local all_match = true
      for i = 3, #entries do
        if entries[i].indent_cols ~= common_ind then
          all_match = false
          break
        end
      end
      if all_match then
        info.cont_indent = common_ind
        if #entries >= 3 then
          for i = 2, #entries - 1 do
            local cur, nxt = entries[i], entries[i + 1]
            if M.is_short_unwrapped_interior(info.max_w, cur.trim_inner, cur.width, nxt.trim_inner, nxt.inline_sep, nil, tab_width) then
              info.cont_indent = nil
              break
            end
          end
        end
      end
    end
  end
  return info
end

function M.resolve_prose_wrap_width(entries, opts, doc_wrap_width, doc_from_obs)
  local wrap_width, from_obs = M.infer_wrap_width(entries, opts)
  if not wrap_width and doc_wrap_width then
    return doc_wrap_width, doc_from_obs
  elseif doc_wrap_width and wrap_width and opts and not opts.cols and doc_wrap_width > wrap_width then
    return doc_wrap_width, doc_from_obs
  elseif doc_wrap_width and wrap_width and opts and opts.cols and wrap_width == opts.cols and doc_wrap_width < opts.cols and doc_wrap_width >= 48 then
    return doc_wrap_width, doc_from_obs
  end
  return wrap_width, from_obs
end

function M.resolve_list_wrap_width(item_entries, opts, doc_wrap_width, doc_from_obs)
  local list_wrap_w, list_from_obs = doc_wrap_width, doc_from_obs
  local local_w, local_obs = M.infer_wrap_width(item_entries, opts)
  if opts and opts.cols then
    if local_w and local_w < opts.cols and local_w >= 48 and #item_entries >= 3 then
      return local_w, local_obs
    elseif not list_wrap_w then
      return opts.cols, false
    end
  elseif local_w and (not list_wrap_w or local_w > list_wrap_w) then
    return local_w, local_obs
  end
  return list_wrap_w, list_from_obs
end

local function count_english_words(s)
  local n = 0
  for w in s:gmatch("%S+") do
    if w:match("^[%a][%a'%-]*[,%.!%?%(%):;]?$") then
      n = n + 1
    end
  end
  return n
end

local function is_ascii_enumerator_paren(s, pos)
  if pos <= 1 then return false end
  local i, chars = pos - 1, 0
  while i >= 1 and chars < 3 do
    if u.is_ascii_alnum_byte(byte(s, i)) then
      chars, i = chars + 1, i - 1
    else
      break
    end
  end
  if chars == 0 then return false end
  if i == 0 then return true end
  local pb = byte(s, i)
  if pb == 0x20 or pb == 0x09 or pb == 0x28 then return true end
  if pb >= 0x80 and pb <= 0xBF then
    local prev_ch = u.last_char(sub(s, 1, i))
    local _, pcp = u.first_char(prev_ch or "")
    if u.DELIM_CLOSE[pcp] or u.is_cjk_punct(pcp) then return true end
  end
  return false
end

local function line_has_prose_opener(entry, s)
  if entry.kind == "heading" or entry.kind == "table_row" then return false end
  if M.get_code_score(entry) >= 3 then return false end
  if u.has_ideograph(s) then return true end
  return count_english_words(s) >= 3 and not s:match("^[%a_][%w_.]*%s*=")
end

local function scan_line_delimiters(chunk, idx, stack, in_block_comment)
  local entry = chunk[idx]
  local s = entry.trim_text
  local len, pos, in_quote = #s, 1, nil
  local opener_ok = line_has_prose_opener(entry, s)
  while pos <= len do
    local b = byte(s, pos)
    if in_block_comment then
      if b == 0x2A and pos + 1 <= len and byte(s, pos + 1) == 0x2F then
        in_block_comment, pos = false, pos + 2
      else
        pos = pos + 1
      end
    elseif in_quote then
      if b == 0x5C then pos = pos + 2
      elseif b == in_quote then in_quote, pos = nil, pos + 1
      else pos = pos + 1 end
    elseif b == 0x2D and pos + 1 <= len and byte(s, pos + 1) == 0x2D then
      break
    elseif b == 0x2F and pos + 1 <= len and (byte(s, pos + 1) == 0x2F or byte(s, pos + 1) == 0x2A) then
      local bn = byte(s, pos + 1)
      local prev_b = pos > 1 and byte(s, pos - 1) or nil
      if bn == 0x2F and prev_b ~= 0x3A then
        break
      elseif bn == 0x2A then
        in_block_comment, pos = true, pos + 2
      else
        pos = pos + 1
      end
    elseif b == 0x23 and (pos == 1 or byte(s, pos - 1) == 0x20 or byte(s, pos - 1) == 0x09) then
      break
    elseif b == 0x5B and pos + 1 <= len and byte(s, pos + 1) == 0x5B then
      local close_pos = s:find("]]", pos + 2, true)
      if close_pos then pos = close_pos + 2 else break end
    elseif b == 0x22 or b == 0x27 then
      local has_close, qi = false, pos + 1
      while qi <= len do
        local qb = byte(s, qi)
        if qb == 0x5C then qi = qi + 2
        elseif qb == b then has_close = true; break
        else qi = qi + 1 end
      end
      if has_close then in_quote = b end
      pos = pos + 1
    else
      local cp, next_pos = u.decode_at(s, pos)
      if u.DELIM_CLOSE[cp] then
        stack[#stack + 1] = { open_cp = cp, closer = u.DELIM_CLOSE[cp], line_idx = idx, prose = opener_ok }
      elseif u.DELIM_IS_CLOSE[cp] then
        local top = stack[#stack]
        if top and top.closer == cp then
          stack[#stack] = nil
          local open_idx = top.line_idx
          if idx > open_idx and (idx - open_idx) <= 4 then
            local valid, open_ind = true, chunk[open_idx].indent_cols
            for m = open_idx + 1, idx do
              if chunk[m].kind == "list_item" or chunk[m].indent_cols < open_ind then
                valid = false
                break
              end
            end
            if valid then
              for m = open_idx + 1, idx do
                chunk[m].paired = true
                chunk[m].paired_opener = open_idx
                chunk[m].paired_open_cp = top.open_cp
                chunk[m].paired_close_cp = top.closer
                if top.prose then chunk[m].paired_prose = true end
              end
            end
          end
        elseif cp == 0x0029 and top and u.DELIM_FULLWIDTH_CLOSE[top.closer] and is_ascii_enumerator_paren(s, pos) then
          -- CE-7 enumerator ignored inside fullwidth paren
        else
          stack = {}
        end
      end
      pos = next_pos
    end
  end
  return stack, in_block_comment
end

function M.analyze_chunk_delimiters(chunk)
  local stack, in_block_comment = {}, false
  for idx = 1, #chunk do
    local entry = chunk[idx]
    local raw_text = u.trim_ws(entry.kind == "list_item" and entry.meta.rest or entry.raw)
    entry.trim_text = raw_text
    local is_hard_code = entry.kind == "text" and M.get_code_score(entry) >= 3 and not M.get_inline_head(entry, raw_text)
    if is_hard_code then
      stack = {}
    else
      stack, in_block_comment = scan_line_delimiters(chunk, idx, stack, in_block_comment)
    end
  end
  for _, frame in ipairs(stack) do
    for m = frame.line_idx, #chunk do
      chunk[m].has_unclosed_delim = true
    end
  end
end

function M.annotate_chunk_list_context(chunk)
  local min_list_indent, has_later_item, total_list_items, seen_item = nil, {}, 0, false
  for ci = #chunk, 1, -1 do
    has_later_item[ci] = seen_item
    if chunk[ci].kind == "list_item" then
      seen_item = true
      total_list_items = total_list_items + 1
      if min_list_indent == nil or chunk[ci].indent_cols < min_list_indent then
        min_list_indent = chunk[ci].indent_cols
      end
    end
  end
  return min_list_indent, has_later_item, total_list_items
end

local function classify_block_code_reason(entries, distinct_indents, yaml_count, n)
  if yaml_count >= 2 and yaml_count == n then
    return "YAML_MAPPING_BLOCK"
  end
  if distinct_indents >= 3 then
    return "INDENTED_CODE_BLOCK"
  end
  local assign_count = 0
  for i = 1, n do
    if inline.is_assign_expr(entries[i].trim_text or u.trim_ws(entries[i].raw)) then
      assign_count = assign_count + 1
    end
  end
  if assign_count >= 2 then
    return "CONSECUTIVE_ASSIGNMENTS"
  end
  return "RAW_CODE_LINE"
end

function M.detect_raw_code(entries, tab_width, collect_reasons)
  local n = #entries
  local is_code, scores, yaml_flags, prose_break_before = {}, {}, {}, {}
  local code_reasons = collect_reasons and {} or nil
  local strong_count, nonzero_count, yaml_count = 0, 0, 0
  for i = 1, n do
    local sc = i > 1 and entries[i].inline_sep and 0 or M.get_code_score(entries[i])
    if sc >= 3 and entries[i].kind == "text" and not entries[i].inline_sep then
      local head = M.get_inline_head(entries[i])
      if head and not head.needs_paired and head.tail_has_ideograph then
        sc = 0
        if i > 1 then prose_break_before[i] = true end
      end
    end
    scores[i] = sc
    yaml_flags[i] = c.is_yaml_kv(entries[i].raw)
    if sc >= 3 then strong_count = strong_count + 1 end
    if sc >= 1 then nonzero_count = nonzero_count + 1 end
    if yaml_flags[i] then yaml_count = yaml_count + 1 end
  end

  local indent_set, distinct_indents = {}, 0
  for i = 1, n do
    local ind = entries[i].indent_cols
    if not indent_set[ind] then indent_set[ind], distinct_indents = true, distinct_indents + 1 end
  end
  local block_is_code = distinct_indents >= 3
    or (yaml_count >= 2 and yaml_count == n)
    or (n >= 2 and strong_count >= 2 and (nonzero_count / n) > 0.6)
    or (n == 1 and strong_count == 1)

  if block_is_code then
    local blk_reason = collect_reasons and classify_block_code_reason(entries, distinct_indents, yaml_count, n) or nil
    for i = 1, n do
      local linked = (i > 1 and entries[i].inline_sep) or (i < n and entries[i + 1].inline_sep)
      local flagged = not linked or distinct_indents >= 3 or yaml_flags[i] or scores[i] >= 3
      is_code[i] = flagged
      if code_reasons and flagged then code_reasons[i] = blk_reason end
    end
    return is_code, prose_break_before, code_reasons
  end

  local i = 1
  while i <= n do
    if scores[i] >= 3 then
      is_code[i] = true
      if code_reasons then
        local txt = entries[i].trim_text or u.trim_ws(entries[i].raw)
        code_reasons[i] = inline.is_assign_expr(txt) and "CONSECUTIVE_ASSIGNMENTS" or "RAW_CODE_LINE"
      end
      i = i + 1
    elseif yaml_flags[i] then
      local j = i
      while j <= n and yaml_flags[j] do j = j + 1 end
      if (j - i) >= 2 then
        for k = i, j - 1 do
          is_code[k] = true
          if code_reasons then code_reasons[k] = "YAML_MAPPING_BLOCK" end
        end
      end
      i = j
    else
      local trim = u.trim_trailing_ws(entries[i].raw)
      if i < n and (trim:match(":$") or trim:match("{$")) then
        local base_ind, j, body_code = entries[i].indent_cols, i + 1, false
        while j <= n and entries[j].indent_cols > base_ind do
          if scores[j] >= 1 or yaml_flags[j] or entries[j].raw:match("^[ \t]+%S+%s*=") then
            body_code = true
          end
          j = j + 1
        end
        if body_code then
          for k = i, j - 1 do
            is_code[k] = true
            if code_reasons then code_reasons[k] = "INDENTED_CODE_BLOCK" end
          end
          i = j
        else
          i = i + 1
        end
      else
        i = i + 1
      end
    end
  end
  for k = 2, n - 1 do
    if not is_code[k] and is_code[k - 1] and is_code[k + 1] then
      is_code[k] = true
      if code_reasons then code_reasons[k] = "RAW_CODE_LINE" end
    end
  end
  for k = 2, n do
    if not is_code[k] and is_code[k - 1] and entries[k].indent_cols > entries[k - 1].indent_cols then
      if scores[k] >= 1 or c.is_yaml_kv(entries[k].raw) then
        is_code[k] = true
        if code_reasons then code_reasons[k] = "INDENTED_CODE_BLOCK" end
      end
    end
  end
  local _ = tab_width
  return is_code, prose_break_before, code_reasons
end

return M
