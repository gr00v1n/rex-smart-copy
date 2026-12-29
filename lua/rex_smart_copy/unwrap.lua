-- Stage 5 pipeline orchestrator for Rex Smart Copy.
-- Depends on `utf8`, `token`, `classify`, `layout`, and `boundary`.
-- Pure Lua (5.1 / LuaJIT / 5.3 / 5.4 / 5.5), 100% local, zero side effects.

local u = require("rex_smart_copy.utf8")
local tok = require("rex_smart_copy.token")
local inline = require("rex_smart_copy.inline")
local c = require("rex_smart_copy.classify")
local layout = require("rex_smart_copy.layout")
local boundary = require("rex_smart_copy.boundary")

local M = {}

local function split_lines(text)
  local lines, has_trailing_nl = {}, false
  if text == "" then return lines, false end
  if text:sub(-1) == "\n" then
    has_trailing_nl = true
    text = text:sub(1, -2)
  end
  local start, len = 1, #text
  while start <= len + 1 do
    local nl = text:find("\n", start, true)
    if not nl then
      lines[#lines + 1] = text:sub(start)
      break
    end
    lines[#lines + 1] = text:sub(start, nl - 1)
    start = nl + 1
  end
  return lines, has_trailing_nl
end

local function structural_reason(kind)
  if kind == "blank" then return "BLANK_LINE" end
  if kind == "fence" or kind == "fenced_code" then return "FENCED_CODE" end
  if kind == "heading" then return "MARKDOWN_HEADING" end
  if kind == "table_row" or kind == "table_border" then return "TABLE_ROW" end
  if kind == "hr" then return "HORIZONTAL_RULE" end
  return "LIST_ITEM_BOUNDARY"
end

local function classify_normalized_lines(norm, is_fence_delim, is_fence_body, tab_width)
  local classified = {}
  for i, line in ipairs(norm) do
    if is_fence_body[i] or is_fence_delim[i] then
      classified[i] = { raw = line, kind = "fenced_code", indent_cols = 0, line_no = i }
    else
      local kind, meta = c.classify_line(line, tab_width)
      local _, ind = c.split_indent(line, tab_width)
      if kind == "heading" and ind >= 1 and ind <= 3 and i > 1 then
        local _, _, rest = c.split_indent(line, tab_width)
        local prev = classified[i - 1]
        if rest:match("^#[ \t]") and prev.kind ~= "blank" and prev.indent_cols < ind then
          local prev_trim = u.trim_trailing_ws(prev.raw)
          if prev_trim:match(":$") or prev_trim:match("{$")
            or c.is_yaml_kv(prev.raw) or c.code_score(prev.raw) >= 3
          then
            kind, meta = "text", nil
          end
        end
      end
      classified[i] = { raw = line, kind = kind, indent_cols = ind, meta = meta, line_no = i }
    end
  end
  return classified
end

local function unwrap_prose_segment(entries, opts, doc_wrap_width, doc_from_obs, diag)
  if #entries == 0 then return {}, {} end
  if #entries == 1 then return { entries[1].raw }, { { first = entries[1], last = entries[1] } } end

  local tab_width = opts and opts.tab_width or 4
  local block_info = layout.analyze_prose_block(entries, tab_width)
  local wrap_width, from_obs = layout.resolve_prose_wrap_width(entries, opts, doc_wrap_width, doc_from_obs)
  local e1 = entries[1]
  local out, spans, parts, has_joined = {}, {}, { u.trim_trailing_ws(e1.raw) }, false
  local span_first, span_last = e1, e1
  local cur_entry = {
    raw = e1.raw, trim_inner = e1.trim_inner, tail_tok = tok.last_token(e1.trim_inner),
    indent_cols = e1.indent_cols, width = e1.width, trim_w = e1.trim_w,
    has_cjk = e1.has_cjk, no_space = e1.no_space, line_no = e1.line_no,
    code_score = e1.code_score, inline_head = e1.inline_head,
  }

  local function flush_parts()
    out[#out + 1] = has_joined and (#parts == 1 and parts[1] or table.concat(parts)) or cur_entry.raw
    spans[#spans + 1] = { first = span_first, last = span_last }
  end

  for i = 2, #entries do
    local nxt = entries[i]
    local edge_width = wrap_width
    if not edge_width and i > 2 and entries[i - 1].inline_sep and block_info.max_w >= 28
      and entries[i - 2].width >= block_info.max_w - 2 and cur_entry.width >= block_info.max_w - 2
    then
      edge_width = block_info.max_w
    end
    local do_join, sep, reason = boundary.decide_prose_boundary(cur_entry, nxt, edge_width, from_obs, opts, block_info, entries[i + 1])
    if diag then
      boundary.record_join_boundary(diag, cur_entry, nxt, do_join, sep, reason, edge_width, false, false, tab_width)
    end
    local right_trim = nxt.trim_inner
    if do_join then
      if not has_joined then
        parts[1], has_joined = u.trim_trailing_ws(cur_entry.raw), true
      end
      if sep ~= "" then parts[#parts + 1] = sep end
      parts[#parts + 1] = right_trim
      span_last = nxt
      local _, lcp = u.last_char(cur_entry.tail_tok)
      local _, rcp = u.first_char(right_trim)
      cur_entry = {
        raw = nxt.raw, trim_inner = right_trim,
        tail_tok = tok.next_tail_token(cur_entry.tail_tok, sep, lcp, rcp, right_trim),
        indent_cols = nxt.indent_cols, width = nxt.width, trim_w = nxt.trim_w,
        has_cjk = nxt.has_cjk, no_space = nxt.no_space, line_no = nxt.line_no,
        code_score = nxt.code_score, inline_head = nxt.inline_head,
      }
    else
      flush_parts()
      parts, has_joined = { u.trim_trailing_ws(nxt.raw) }, false
      span_first, span_last = nxt, nxt
      cur_entry = {
        raw = nxt.raw, trim_inner = right_trim, tail_tok = tok.last_token(right_trim),
        indent_cols = nxt.indent_cols, width = nxt.width, trim_w = nxt.trim_w,
        has_cjk = nxt.has_cjk, no_space = nxt.no_space, line_no = nxt.line_no,
        code_score = nxt.code_score, inline_head = nxt.inline_head,
      }
    end
  end
  flush_parts()
  return out, spans
end

local function unwrap_colon_subprose(entries, start_j, item, opts, doc_wrap_width, doc_from_obs, tab_width, diag)
  local n, j, sub_prose = #entries, start_j, {}
  while j <= n and entries[j].kind == "text" and entries[j].indent_cols > item.indent_cols do
    if (not entries[j].inline_sep and layout.get_code_score(entries[j]) >= 3) or c.is_yaml_kv(entries[j].raw) then
      break
    end
    sub_prose[#sub_prose + 1] = entries[j]
    j = j + 1
  end
  if #sub_prose == 0 then return {}, j end

  local first_ws = sub_prose[1].raw:match("^([ \t]*)") or ""
  local sub_res, spans = unwrap_prose_segment(sub_prose, opts, doc_wrap_width, doc_from_obs, diag)
  if #sub_res >= 2 and not (opts and opts.cols) then
    local sub_max_w = 0
    for _, sl in ipairs(sub_res) do
      local sw = u.display_width(u.trim_ws(sl), tab_width)
      if sw > sub_max_w then sub_max_w = sw end
    end
    if sub_max_w >= 30 then
      local joined, prev_phys, prev_span = { sub_res[1] }, sub_res[1], spans[1]
      for si = 2, #sub_res do
        if boundary.decide_colon_subprose_merge(prev_phys, sub_res[si], sub_max_w, tab_width) then
          joined[#joined] = u.trim_trailing_ws(joined[#joined]) .. u.trim_ws(sub_res[si])
          if diag and prev_span and spans[si] then
            boundary.record_join_boundary(diag, prev_span.last, spans[si].first, true, "", "CONT_INDENT_PROSE", doc_wrap_width, true, false, tab_width)
            prev_span.last = spans[si].last
          end
        else
          joined[#joined + 1] = sub_res[si]
          prev_span = spans[si]
        end
        prev_phys = sub_res[si]
      end
      sub_res = joined
    end
  end
  for si, sl in ipairs(sub_res) do
    if si == 1 and not sl:match("^[ \t]") and first_ws ~= "" then
      sub_res[si] = first_ws .. sl
    end
  end
  return sub_res, j
end

local function gather_list_continuations(entries, start_j, item)
  local n, j, cont_lines = #entries, start_j, {}
  while j <= n do
    local nxt = entries[j]
    if nxt.kind ~= "text" then break end
    local nxt_trim = u.trim_ws(nxt.raw)
    if not nxt.inline_sep and (nxt.indent_cols <= item.indent_cols or layout.get_code_score(nxt) >= 3) then
      break
    end
    if c.is_yaml_kv(nxt.raw) or (c.is_yaml_kv(item.rest) and nxt_trim:match("^[%a_][%w_%-]*:%s")) then
      break
    end
    if j > start_j then
      local pt = u.trim_trailing_ws(entries[j - 1].raw)
      if pt:match(":$") or pt:match("：$") then break end
    end
    if nxt.inline_sep or nxt.indent_cols <= item.content_indent_cols + 4 then
      cont_lines[#cont_lines + 1] = nxt
      j = j + 1
    else
      break
    end
  end
  return cont_lines, j
end

local function unwrap_list_segment(entries, opts, doc_wrap_width, doc_from_obs, diag, trailing_text)
  local tab_width = opts and opts.tab_width or 4
  local out, i, n = {}, 1, #entries
  while i <= n do
    local e = entries[i]
    if e.kind ~= "list_item" then
      out[#out + 1] = e.raw
      if diag and i < n then
        local nxt = entries[i + 1]
        local r
        if inline.is_assign_expr(u.trim_ws(e.raw)) and inline.is_assign_expr(u.trim_ws(nxt.raw)) then
          r = "CONSECUTIVE_ASSIGNMENTS"
        elseif layout.get_code_score(e) >= 3 or layout.get_code_score(nxt) >= 3 then
          r = "RAW_CODE_LINE"
        elseif c.is_yaml_kv(e.raw) or c.is_yaml_kv(nxt.raw) then
          r = "YAML_MAPPING_BLOCK"
        else
          r = structural_reason(nxt.kind)
        end
        boundary.record_join_boundary(diag, e, nxt, false, "", r, doc_wrap_width, true, true, tab_width)
      end
      i = i + 1
    else
      local item, cur_raw = e.meta, e.raw
      local prev_full_w = u.display_width(e.raw, tab_width)
      local prev_trim = u.trim_trailing_ws(cur_raw)
      if prev_trim:match(":$") or prev_trim:match("：$") then
        out[#out + 1] = cur_raw
        local sub_res, next_j = unwrap_colon_subprose(entries, i + 1, item, opts, doc_wrap_width, doc_from_obs, tab_width, diag)
        if diag and i < n then
          boundary.record_join_boundary(diag, e, entries[i + 1], false, "", "COLON_LIST_HEADER", doc_wrap_width, true, true, tab_width)
        end
        for _, sl in ipairs(sub_res) do out[#out + 1] = sl end
        if diag and next_j > i + 1 and next_j <= n then
          boundary.record_join_boundary(diag, entries[next_j - 1], entries[next_j], false, "", structural_reason(entries[next_j].kind), doc_wrap_width, true, true, tab_width)
        end
        i = next_j
      else
        local cont_lines, next_j = gather_list_continuations(entries, i + 1, item)
        e.width = e.width or prev_full_w
        e.trim_inner = e.trim_inner or u.trim_ws(e.raw)
        local item_entries = { { raw = e.raw, indent_cols = item.indent_cols, width = prev_full_w, trim_inner = e.trim_inner } }
        for _, cl in ipairs(cont_lines) do
          cl.width = cl.width or u.display_width(cl.raw, tab_width)
          cl.trim_inner = cl.trim_inner or u.trim_ws(cl.raw)
          item_entries[#item_entries + 1] = { raw = cl.raw, indent_cols = cl.indent_cols, width = cl.width, trim_inner = cl.trim_inner }
        end
        local list_wrap_w, list_from_obs = layout.resolve_list_wrap_width(item_entries, opts, doc_wrap_width, doc_from_obs)
        local e_trim = u.trim_trailing_ws(cur_raw)
        local e_inner = e_trim:match("^[ \t]*(.*)$") or ""
        local parts, has_joined = { e_trim }, false
        local tail_tok = tok.last_token(e_inner)
        local tail_no_space = not e_inner:find("[ \t]")
        local active_cur = { raw = item.rest, indent_cols = item.content_indent_cols, width = prev_full_w, line_no = e.line_no, code_score = e.code_score }
        local prev_entry = e
        local wrap_stats = nil
        for ci, cl in ipairs(cont_lines) do
          local right_trim = cl.trim_inner
          local _, lcp = u.last_char(tail_tok)
          local _, rcp = u.first_char(right_trim)
          local has_ind_wrap = false
          if list_wrap_w ~= nil and list_from_obs and u.is_sentence_end(lcp) then
            if not wrap_stats then
              wrap_stats = layout.build_wrap_stats(item_entries, list_wrap_w, tab_width)
            end
            has_ind_wrap = layout.query_independent_wrap(wrap_stats, ci)
          end
          local nxt_entry = cont_lines[ci + 1] or (next_j > n and trailing_text or nil)
          local do_join, sep, reason = boundary.decide_list_continuation_boundary(cl, item, tail_tok, tail_no_space, active_cur, list_wrap_w, opts, tab_width, list_from_obs, has_ind_wrap, nxt_entry)
          if diag then
            boundary.record_join_boundary(diag, prev_entry, cl, do_join, sep, reason, list_wrap_w, true, false, tab_width)
          end
          local cl_w = cl.width
          if do_join then
            sep = sep or tok.join_separator(tail_tok, right_trim, list_wrap_w, tab_width, active_cur.width, tail_no_space)
            if not has_joined then parts[1], has_joined = u.trim_trailing_ws(cur_raw), true end
            if sep ~= "" then parts[#parts + 1] = sep end
            parts[#parts + 1] = right_trim
            tail_tok = tok.next_tail_token(tail_tok, sep, lcp, rcp, right_trim)
          else
            out[#out + 1] = has_joined and (#parts == 1 and parts[1] or table.concat(parts)) or cur_raw
            cur_raw, parts, has_joined = cl.raw, { u.trim_trailing_ws(cl.raw) }, false
            tail_tok = tok.last_token(right_trim)
          end
          tail_no_space = not right_trim:find("[ \t]")
          active_cur = { raw = cl.raw, indent_cols = cl.indent_cols, width = cl_w, line_no = cl.line_no }
          prev_entry = cl
        end
        out[#out + 1] = has_joined and (#parts == 1 and parts[1] or table.concat(parts)) or cur_raw
        if diag and next_j <= n then
          boundary.record_join_boundary(diag, prev_entry, entries[next_j], false, "", structural_reason(entries[next_j].kind), list_wrap_w, true, true, tab_width)
        end
        i = next_j
      end
    end
  end
  return out
end

local process_lines

local function process_blockquote_segment(entries, opts, doc_wrap_width, doc_from_obs, diag)
  local out, i, n = {}, 1, #entries
  while i <= n do
    local depth, prefix = entries[i].meta.depth, entries[i].meta.prefix
    local inner_lines, j = {}, i
    while j <= n and entries[j].meta.depth == depth do
      inner_lines[#inner_lines + 1] = entries[j].meta.rest
      j = j + 1
    end
    local sub_opts = {}
    if opts then
      for k, v in pairs(opts) do sub_opts[k] = v end
    end
    if sub_opts.cols then
      sub_opts.cols = math.max(20, sub_opts.cols - u.display_width(prefix, sub_opts.tab_width or 4))
    end
    local sub_diag = diag and { by_from = {}, line_offset = (diag.line_offset or 0) + entries[i].line_no - 1 } or nil
    local inner_out = process_lines(inner_lines, sub_opts, false, doc_wrap_width, doc_from_obs, sub_diag)
    if sub_diag then
      for k, b in pairs(sub_diag.by_from) do diag.by_from[k] = b end
    end
    local clean_prefix = prefix:gsub("[ \t]+$", "")
    for _, line in ipairs(inner_out) do
      out[#out + 1] = line == "" and clean_prefix or (prefix .. line)
    end
    if diag and j <= n then
      boundary.record_join_boundary(diag, entries[j - 1], entries[j], false, "", "BLOCKQUOTE_BOUNDARY", doc_wrap_width, false, true, opts and opts.tab_width or 4)
    end
    i = j
  end
  return out
end

local function process_chunk(chunk, opts, doc_wrap_w, doc_from_obs, out, diag)
  local tab_width = opts and opts.tab_width or 4
  local explicit_cols = opts and opts.cols or nil
  layout.analyze_chunk_delimiters(chunk)
  local min_list_indent, has_later_item, total_list_items = layout.annotate_chunk_list_context(chunk)

  local active_list_indent = nil
  for ci = 1, #chunk do
    local cur = chunk[ci]
    if ci == 1 then
      cur.has_prose_ctx = u.has_ideograph(cur.trim_text or "")
      if cur.kind == "list_item" then active_list_indent = cur.indent_cols end
    else
      local prev = chunk[ci - 1]
      if cur.kind == "list_item" then
        active_list_indent = cur.indent_cols
      elseif cur.kind == "text" then
        local list_ctx = {
          active_indent = active_list_indent, has_later_item = has_later_item[ci],
          min_list_indent = min_list_indent, total_list_items = total_list_items,
        }
        cur.inline_sep, cur.inline_reason = boundary.decide_inline_boundary(prev, cur, chunk[ci + 1], doc_wrap_w, explicit_cols, ci - 1, tab_width, list_ctx)
        if not (cur.inline_sep or (active_list_indent and cur.indent_cols > active_list_indent)) then
          active_list_indent = nil
        end
      end
      cur.has_prose_ctx = u.has_ideograph(cur.trim_text or "") or (cur.inline_sep ~= nil and prev.has_prose_ctx == true)
    end
  end

  local k, cn = 1, #chunk
  while k <= cn do
    if chunk[k].kind == "list_item" then
      local seg, base_item = { chunk[k] }, chunk[k].meta
      k = k + 1
      while k <= cn do
        local nxt = chunk[k]
        if nxt.kind == "list_item" then
          seg[#seg + 1], base_item, k = nxt, nxt.meta, k + 1
        elseif nxt.kind == "text" and (nxt.indent_cols > base_item.indent_cols
          or (nxt.inline_sep and (seg[#seg].kind == "list_item" or seg[#seg].inline_sep)))
        then
          seg[#seg + 1], k = nxt, k + 1
        else
          break
        end
      end
      local trailing_text = (k <= cn and chunk[k].kind == "text") and chunk[k] or nil
      local res = unwrap_list_segment(seg, opts, doc_wrap_w, doc_from_obs, diag, trailing_text)
      for _, line in ipairs(res) do out[#out + 1] = line end
      if diag and k <= cn then
        boundary.record_join_boundary(diag, seg[#seg], chunk[k], false, "", "LIST_ITEM_BOUNDARY", doc_wrap_w, true, true, tab_width)
      end
    else
      local text_seg = {}
      while k <= cn and chunk[k].kind == "text" do
        text_seg[#text_seg + 1], k = chunk[k], k + 1
      end
      local code_flags, prose_break_before, code_reasons = layout.detect_raw_code(text_seg, tab_width, diag ~= nil)
      local t, tn = 1, #text_seg
      while t <= tn do
        if code_flags[t] then
          out[#out + 1] = text_seg[t].raw
          if diag and t < tn then
            boundary.record_join_boundary(diag, text_seg[t], text_seg[t + 1], false, "", code_reasons[t] or "RAW_CODE_LINE", doc_wrap_w, false, true, tab_width)
          end
          t = t + 1
        else
          local prose_seg = { text_seg[t] }
          t = t + 1
          while t <= tn and not code_flags[t] and not (prose_break_before and prose_break_before[t]) do
            prose_seg[#prose_seg + 1], t = text_seg[t], t + 1
          end
          local res = unwrap_prose_segment(prose_seg, opts, doc_wrap_w, doc_from_obs, diag)
          for _, line in ipairs(res) do out[#out + 1] = line end
          if diag and t <= tn then
            local r = code_flags[t] and (code_reasons[t] or "RAW_CODE_LINE") or "WIDTH_BELOW_WRAP_THRESHOLD"
            boundary.record_join_boundary(diag, prose_seg[#prose_seg], text_seg[t], false, "", r, doc_wrap_w, false, code_flags[t] == true, tab_width)
          end
        end
      end
      if diag and k <= cn then
        boundary.record_join_boundary(diag, text_seg[#text_seg], chunk[k], false, "", structural_reason(chunk[k].kind), doc_wrap_w, false, true, tab_width)
      end
    end
  end
end

process_lines = function(lines, opts, allow_margin_strip, inherited_wrap_w, inherited_from_obs, diag)
  local tab_width = opts and opts.tab_width or 4
  local norm, is_fence_delim, is_fence_body = layout.normalize_lines(lines, opts, allow_margin_strip)
  local classified = classify_normalized_lines(norm, is_fence_delim, is_fence_body, tab_width)
  local doc_wrap_w, doc_from_obs = inherited_wrap_w, inherited_from_obs
  if not doc_wrap_w then
    doc_wrap_w, doc_from_obs = layout.estimate_doc_wrap_width(classified, opts)
  end

  local out, i, n = {}, 1, #classified
  while i <= n do
    local prev_i, e = i, classified[i]
    if e.kind == "blank" or e.kind == "fence" or e.kind == "fenced_code"
      or e.kind == "table_border" or e.kind == "table_row" or e.kind == "hr" or e.kind == "heading"
    then
      out[#out + 1] = e.raw
      if diag and i < n then
        boundary.record_join_boundary(diag, e, classified[i + 1], false, "", structural_reason(e.kind), doc_wrap_w, false, true, tab_width)
      end
      i = i + 1
    elseif e.kind == "blockquote" then
      local bq_prefix_w = e.meta.indent_cols + u.display_width(e.meta.prefix, tab_width)
      if e.meta.depth == 1 and e.meta.indent_cols == 0 and i < n
        and classified[i + 1].kind == "text" and classified[i + 1].indent_cols == bq_prefix_w
      then
        local seg = { {
          raw = e.raw, kind = "list_item", indent_cols = 0, line_no = e.line_no,
          meta = { kind = "prompt", marker = e.meta.prefix, indent_cols = 0, content_indent_cols = bq_prefix_w, rest = e.meta.rest },
        } }
        i = i + 1
        while i <= n and classified[i].kind == "text" and classified[i].indent_cols == bq_prefix_w do
          seg[#seg + 1], i = classified[i], i + 1
        end
        local trailing_text = (i <= n and classified[i].kind == "text") and classified[i] or nil
        local res = unwrap_list_segment(seg, opts, doc_wrap_w, doc_from_obs, diag, trailing_text)
        for _, line in ipairs(res) do out[#out + 1] = line end
        if diag and i <= n then
          boundary.record_join_boundary(diag, seg[#seg], classified[i], false, "", structural_reason(classified[i].kind), doc_wrap_w, true, true, tab_width)
        end
      else
        local seg = {}
        while i <= n and classified[i].kind == "blockquote" do
          seg[#seg + 1], i = classified[i], i + 1
        end
        local res = process_blockquote_segment(seg, opts, doc_wrap_w, doc_from_obs, diag)
        for _, line in ipairs(res) do out[#out + 1] = line end
        if diag and i <= n then
          boundary.record_join_boundary(diag, seg[#seg], classified[i], false, "", structural_reason(classified[i].kind), doc_wrap_w, false, true, tab_width)
        end
      end
    else
      local chunk = {}
      while i <= n and (classified[i].kind == "text" or classified[i].kind == "list_item") do
        chunk[#chunk + 1], i = classified[i], i + 1
      end
      process_chunk(chunk, opts, doc_wrap_w, doc_from_obs, out, diag)
      if diag and i <= n then
        boundary.record_join_boundary(diag, chunk[#chunk], classified[i], false, "", structural_reason(classified[i].kind), doc_wrap_w, false, true, tab_width)
      end
    end
    if i <= prev_i then
      out[#out + 1] = classified[prev_i].raw
      i = prev_i + 1
    end
  end
  return out, #norm, doc_wrap_w
end

-- Public API: transform clipboard text copied from a terminal TUI.
function M.smart_copy(text, opts)
  if text == nil then return "" end
  if type(text) ~= "string" then text = tostring(text) end
  if text == "" then return "" end
  local normalized = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines, has_trailing_nl = split_lines(normalized)
  local out_lines = process_lines(lines, opts, true, nil, false, nil)
  local result = table.concat(out_lines, "\n")
  if has_trailing_nl then result = result .. "\n" end
  return result
end

-- Dev-only diagnostic API: returns transformed text plus per-boundary decisions.
function M.diagnose(text, opts)
  if text == nil then text = "" end
  if type(text) ~= "string" then text = tostring(text) end
  if text == "" then
    return { output = "", boundaries = {}, lines_in = 0, lines_out = 0, doc_wrap_width = opts and opts.cols or nil }
  end
  local normalized = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines, has_trailing_nl = split_lines(normalized)
  local diag = { by_from = {}, line_offset = 0 }
  local out_lines, lines_in, doc_wrap_w = process_lines(lines, opts, true, nil, false, diag)
  local boundaries = {}
  for idx = 1, math.max(0, lines_in - 1) do
    if diag.by_from[idx] then
      boundaries[#boundaries + 1] = diag.by_from[idx]
    end
  end
  local result = table.concat(out_lines, "\n")
  if has_trailing_nl then result = result .. "\n" end
  return {
    output = result,
    boundaries = boundaries,
    lines_in = lines_in,
    lines_out = #out_lines,
    doc_wrap_width = doc_wrap_w,
  }
end

M.format_diagnostics = boundary.format_diagnostics

return M
