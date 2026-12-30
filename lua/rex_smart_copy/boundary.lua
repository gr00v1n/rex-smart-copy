-- Stage 4 of Rex Smart Copy pipeline: unified boundary decision evaluators
-- (`KEEP`, `JOIN_EMPTY`, `JOIN_SPACE` + explicit reason codes) and zero-overhead
-- development diagnostics (`diag == nil` allocates zero diagnostic state).
-- Depends on `utf8`, `token`, `inline`, `classify`, `layout`. Pure Lua 5.1+.

local u = require("rex_smart_copy.utf8")
local tok = require("rex_smart_copy.token")
local inline = require("rex_smart_copy.inline")
local c = require("rex_smart_copy.classify")
local layout = require("rex_smart_copy.layout")

local M = {}

local function decision_from_sep(do_join, sep)
  if not do_join then return "KEEP" end
  return sep == "" and "JOIN_EMPTY" or "JOIN_SPACE"
end

function M.has_hard_stop_before_next(a_trimmed, b_trimmed, allow_inline_cjk_colon, a_width, wrap_width)
  local _, lcp = u.last_char(a_trimmed)
  if u.is_colon(lcp) and not (allow_inline_cjk_colon and lcp == 0xFF1A) then
    return true, "COLON_LIST_HEADER"
  end
  if tok.is_separate_url_or_path(tok.last_token(a_trimmed), tok.first_token(b_trimmed), a_width, wrap_width) then
    return true, "SEPARATE_URL_OR_PATH"
  end
  return false, nil
end

function M.is_standalone_paren_block(a, b, left, right, chunk_idx, cols, aw, tab_width)
  if chunk_idx < 2 or not cols or a.indent_cols ~= 0 or b.indent_cols <= a.indent_cols then
    return false
  end
  local _, lfirst = u.first_char(left)
  local _, rlast = u.last_char(right)
  local match = (lfirst == 0xFF08 and rlast == 0xFF09) or (lfirst == 0x0028 and rlast == 0x0029)
  if not match then return false end
  local bw = b.width or u.display_width(b.raw, tab_width)
  return (aw + bw + 2) < (cols * 0.6)
end

local function head_reason_code(head)
  if not head then return "PAIRED_DELIMITER_PROSE" end
  if head.kind == "assign" then return "INLINE_ASSIGNMENT_IN_PROSE" end
  if head.kind == "call" then return "INLINE_CALL_IN_PROSE" end
  if head.kind == "backtick" then return "INLINE_BACKTICK_IN_PROSE" end
  return "INLINE_WRAP"
end

local function eval_aligned_non_paired(ctx)
  local a, b, left, right = ctx.a, ctx.b, ctx.left, ctx.right
  local ascii_tail, aw, width = ctx.ascii_tail, ctx.aw, ctx.width
  local explicit_cols, tab_width, list_ctx = ctx.explicit_cols, ctx.tab_width, ctx.list_ctx
  if ctx.has_mid_token_break and layout.get_code_score(b) < 3 and not c.is_yaml_kv(b.raw)
    and not (ctx.mid_dot == false and M.has_hard_stop_before_next(ascii_tail, right, false, aw, width))
  then
    if ctx.mid_dot then return "", ctx.mid_dot_reason or "TOKEN_DOTTED_IDENT_OR_EXT" end
    if ctx.mid_hyphen then return "", "TOKEN_HYPHEN_CONT" end
    local _, _, tk_reason = tok.check_token_join(ascii_tail, right, width, tab_width, aw, false, left)
    return "", tk_reason or "TOKEN_LONG_ASCII_WRAP"
  end
  if not ctx.head and ctx.lcp == 0x2E and ctx.r_is_cjk_punct and layout.get_code_score(b) < 3 and not c.is_yaml_kv(b.raw) then
    return "", "CJK_KINSOKU_CONTINUATION"
  end
  if not ctx.head and ctx.a_has_prose and not ctx.tail_is_url_or_path then
    local cli_sep = inline.check_inline_cli_continuation(left, right, aw, width, explicit_cols, a.indent_cols, b.indent_cols, false, tab_width)
    if cli_sep then return cli_sep, "INLINE_CLI_CONTINUATION" end
  end
  local first_cp = u.decode_at(right, 1)
  local is_nested_list = ctx.base_list_ind ~= nil and list_ctx and list_ctx.min_list_indent ~= nil and ctx.base_list_ind > list_ctx.min_list_indent
  local has_list_proof = (list_ctx and list_ctx.has_later_item)
    or is_nested_list
    or (list_ctx and (list_ctx.total_list_items or 0) >= 2)
    or u.is_cjk_kinsoku_start(first_cp)
    or (aw >= 62 and not a.has_unclosed_delim and not (explicit_cols and aw > explicit_cols))
  local right_unverified_assign = not inline.is_meta_prose_eq(right) and inline.is_assign_expr(right)
  if not ctx.head and ctx.a_has_prose and aw >= 40 and has_list_proof
    and layout.get_code_score(b) < 3 and not c.is_yaml_kv(b.raw)
    and not right_unverified_assign
    and not M.has_hard_stop_before_next(left, right, false, aw, width)
    and (not width or aw >= layout.min_prose_fill(width))
  then
    return tok.join_separator(left, right, width, tab_width, aw, false, false), "FLUSH_LIST_CONTINUATION"
  end
  return nil, nil
end

-- Shared SC-18 guard: prevent an already-unwrapped or lone sentence-ending line
-- from swallowing a shorter independent sentence on a second pass.
function M.can_join_across_sentence_end(a_width, b_width, wrap_width, wrap_from_observed, explicit_cols, has_independent_wrap, a_no_space)
  if a_no_space then
    return true
  end
  if explicit_cols ~= nil and a_width ~= nil and a_width > explicit_cols then
    return false
  end
  if wrap_from_observed and wrap_width ~= nil
    and (explicit_cols == nil or a_width == nil or a_width < explicit_cols - 3)
  then
    if (b_width ~= nil and b_width >= wrap_width - 8) or has_independent_wrap == true then
      return true
    end
    return false
  end
  return true
end

local function eval_inline_head_width(head, a, b, c_next, left, right, fragment, aw, width, tab_width)
  if b.indent_cols > a.indent_cols + 6 then return false end
  if not width and aw >= 28 and b.indent_cols > a.indent_cols then
    width = math.max(aw, b.width or u.display_width(b.raw, tab_width))
  end
  if not width then return false end
  local expr_slice = head.expr_cjk_unit
  if #fragment > 0 and #expr_slice > #fragment then
    expr_slice = expr_slice:sub(#fragment + 1)
  end
  local expr_cjk_unit_w = u.display_width(expr_slice, tab_width)
  local ws_unit_w = u.first_wrap_unit_width(right, tab_width)
  local std_ok = (aw + 1 + expr_cjk_unit_w) >= width - 4 and (
    aw >= math.floor(width * 0.55)
    or (expr_cjk_unit_w >= math.floor(width * 0.30) and aw >= math.floor(width * 0.45))
  )
  local b_wrapped_mid_cjk = false
  if c_next and not head.is_path_assign then
    local bw = b.width or u.display_width(b.raw, tab_width)
    local _, blcp = u.last_char(right)
    local c_trim = c_next.trim_text or u.trim_ws(c_next.raw)
    local _, crcp = u.first_char(c_trim)
    if bw >= width - 3 and not u.is_sentence_end(blcp) and u.is_cjk_ideograph(crcp) then
      b_wrapped_mid_cjk = true
    end
  end
  local left_is_clause = head.is_path_assign or (
    not b_wrapped_mid_cjk and aw >= 28 and (
      left:find("，", 1, true) ~= nil
      or left:match("将$") ~= nil or left:match("成$") ~= nil or left:match("为$") ~= nil
      or left:match("设置$") ~= nil or left:match("设为$") ~= nil
      or left:match("改成$") ~= nil or left:match("改为$") ~= nil
      or left:match("打开$") ~= nil or left:match("正文$") ~= nil
    )
  )
  local ws_ok = ws_unit_w > expr_cjk_unit_w
    and (aw + 1 + ws_unit_w) >= width - 2
    and ws_unit_w >= math.floor(width * 0.45)
    and aw >= math.max(24, math.floor(width * 0.35))
    and left_is_clause
  return std_ok or ws_ok
end

-- Decide one physical boundary before code voting or list splitting.
-- Returns: sep (""|" "|nil), reason_code (or nil).
function M.decide_inline_boundary(a, b, c_next, width, explicit_cols, chunk_idx, tab_width, list_ctx)
  if b.indent_cols < a.indent_cols then return nil, nil end
  local base_list_ind = list_ctx and list_ctx.active_indent or nil
  local aligned = base_list_ind ~= nil and b.indent_cols == base_list_ind
    and (a.kind == "list_item" or a.inline_sep ~= nil)
  if not aligned and a.kind == "list_item" and b.indent_cols == a.indent_cols then
    aligned, base_list_ind = true, a.indent_cols
  end
  local left = a.trim_text or u.trim_ws(a.kind == "list_item" and a.meta.rest or a.raw)
  local right = b.trim_text or u.trim_ws(b.raw)
  local aw = a.width or u.display_width(a.raw, tab_width)
  local paired = b.paired == true
  if paired and M.is_standalone_paren_block(a, b, left, right, chunk_idx, explicit_cols, aw, tab_width) then
    return nil, nil
  end

  local tail = tok.last_token(left)
  local ascii_tail = tok.trailing_token_run(left)
  local mid_dot, mid_dot_reason = tok.is_mid_token_dot(ascii_tail, right, paired, aw, width, left)
  local mid_hyphen = tok.is_mid_token_hyphen(ascii_tail, right)
  local has_mid_token_break = mid_dot or mid_hyphen
  if not has_mid_token_break and ascii_tail ~= "" and aligned then
    local tk_j, tk_d = tok.check_token_join(ascii_tail, right, width, tab_width, aw, false, left)
    if tk_j and tk_d then has_mid_token_break = true end
  end

  local fragment = inline.extract_split_fragment(tail, right, aw, width, explicit_cols)
  local head = inline.inspect_inline_head(fragment .. right)
  if not head and fragment ~= "" then
    fragment, head = "", inline.inspect_inline_head(right)
  end

  local _, lcp = u.last_char(left)
  local a_has_prose = u.has_ideograph(left) or a.has_prose_ctx == true
  local paired_english = paired and b.paired_prose == true and not a_has_prose
  local r_is_cjk_punct = u.is_cjk_kinsoku_start(u.decode_at(right, 1))
  local tail_is_url_or_path = tok.is_open_url_token(tail) or (tok.is_path_token(tail) and not has_mid_token_break)
  local left_stops = u.is_colon(lcp) or u.is_semicolon(lcp)
    or (u.is_sentence_end(lcp) and fragment == "" and not has_mid_token_break and not (lcp == 0x2E and r_is_cjk_punct))
  if left_stops or left:match("^#") or (not a_has_prose and not paired_english)
    or (not a.inline_sep and layout.get_code_score(a) >= 3) or c.is_yaml_kv(left)
  then
    return nil, nil
  end
  if not head and not aligned then
    if a_has_prose and not tail_is_url_or_path then
      local cli_sep = inline.check_inline_cli_continuation(left, right, aw, width, explicit_cols, a.indent_cols, b.indent_cols, paired, tab_width)
      if cli_sep then return cli_sep, "INLINE_CLI_CONTINUATION" end
    end
    return nil, nil
  end
  if tail_is_url_or_path and (head or not aligned or paired) then
    return nil, nil
  end
  if aligned and not paired then
    return eval_aligned_non_paired({
      a = a, b = b, left = left, right = right, ascii_tail = ascii_tail, aw = aw,
      width = width, explicit_cols = explicit_cols, tab_width = tab_width, list_ctx = list_ctx,
      head = head, a_has_prose = a_has_prose, tail_is_url_or_path = tail_is_url_or_path,
      lcp = lcp, r_is_cjk_punct = r_is_cjk_punct, has_mid_token_break = has_mid_token_break,
      mid_dot = mid_dot, mid_dot_reason = mid_dot_reason, mid_hyphen = mid_hyphen,
      base_list_ind = base_list_ind,
    })
  end

  local reason
  if not head then
    if layout.get_code_score(b) >= 3 or c.is_yaml_kv(b.raw) then return nil, nil end
    if M.has_hard_stop_before_next(ascii_tail ~= "" and ascii_tail or left, right, false, aw, width) then return nil, nil end
    if not (u.has_ideograph(right) or b.paired_prose) then return nil, nil end
    reason = "PAIRED_DELIMITER_PROSE"
  elseif aligned and paired and head.kind == "call" and mid_dot then
    return "", mid_dot_reason or "TOKEN_DOTTED_IDENT_OR_EXT"
  else
    if head.needs_paired and not paired then return nil, nil end
    if not paired and not head.tail_has_ideograph then return nil, nil end
    if head.expr_end <= #fragment then return nil, nil end
    if not a_has_prose and not paired_english then return nil, nil end
    if not paired and not eval_inline_head_width(head, a, b, c_next, left, right, fragment, aw, width, tab_width) then
      return nil, nil
    end
    reason = head_reason_code(head)
  end
  if fragment ~= "" or lcp == 0x28 or has_mid_token_break then
    return "", reason
  end
  return tok.join_separator(left, right, width, tab_width, aw, false, false), reason
end

local BARE_BLOCK_KEYWORDS = {
  ["else"] = true, ["do"] = true, ["try"] = true, ["begin"] = true,
  ["repeat"] = true, ["then"] = true, ["finally"] = true,
}

local CALLOUT_LABELS = {
  note = true, notes = true, tip = true, tips = true,
  warning = true, caution = true, important = true,
  example = true, examples = true, summary = true, overview = true,
  usage = true, output = true, input = true, result = true, results = true,
  todo = true, fixme = true, status = true, author = true,
  license = true, version = true, title = true,
  default = true, defaults = true, options = true, config = true,
}

local NUMBERED_HEADER_PREFIXES = {
  step = true, part = true, phase = true, stage = true,
  chapter = true, section = true, item = true, case = true,
  rule = true, option = true, figure = true, table = true,
}

local function is_short_midline_phrase_wrap(a, b, a_full, b_trim, block_info, b_starts_lower)
  if not (block_info and block_info.line_count == 2) then return false end
  if a.indent_cols ~= 0 or b.indent_cols < 1 or b.indent_cols > 6 then return false end
  if layout.get_code_score(a) ~= 0 or layout.get_code_score(b) ~= 0 then return false end
  if c.is_yaml_kv(a.raw) or c.is_yaml_kv(b.raw) then return false end
  if inline.is_assign_expr(a_full) or inline.is_assign_expr(b_trim) then return false end
  if layout.get_inline_head(a, a_full) or layout.get_inline_head(b, b_trim) then return false end
  if a_full:find("  ", 1, true) or a_full:find("\t", 1, true)
    or b_trim:find("  ", 1, true) or b_trim:find("\t", 1, true)
  then
    return false
  end
  if a_full:match("^[<%$%%#%-]") or a_full:match("[{%[;\\|>]$") or b_trim:match("^[-%$%%#/<{%[]") then
    return false
  end
  local a_lower = a_full:lower()
  if BARE_BLOCK_KEYWORDS[a_lower] or CALLOUT_LABELS[a_lower] then
    return false
  end
  local hdr_prefix = a_lower:match("^([%l]+)%s+[%w%.%-]+$")
  if hdr_prefix and NUMBERED_HEADER_PREFIXES[hdr_prefix] then
    return false
  end
  if a_full:find("[%a%d]") == nil and b_trim:find("[%a%d]") == nil then
    return false
  end
  if not a_full:find(" ", 1, true) and not u.has_cjk(a_full) and not b_starts_lower then
    local _, b_lcp = u.last_char(b_trim)
    if u.is_sentence_end(b_lcp) or u.is_semicolon(b_lcp) then
      return false
    end
    local tok_count = 0
    for _ in b_trim:gmatch("%S+") do
      tok_count = tok_count + 1
      if tok_count > 3 then return false end
    end
  end
  return true
end

local function eval_cont_indent_prose(ctx, block_info)
  if not (block_info and block_info.cont_indent and block_info.cont_indent > 0 and block_info.cont_indent <= 6) then
    return false
  end
  if ctx.a_ends_sentence or ctx.a_ends_semi then
    return false
  end
  local a_ind, b_ind = ctx.a.indent_cols, ctx.b.indent_cols
  if a_ind < block_info.cont_indent and b_ind == block_info.cont_indent then
    if block_info.max_w >= 28 then
      local b_is_safe_prose = layout.get_code_score(ctx.b) < 3 and not (ctx.b_ih and not ctx.b.inline_sep) and not c.is_yaml_kv(ctx.b.raw)
      local mixed_cjk_edge = u.is_cjk_ideograph(ctx.lcp) or u.is_cjk_ideograph(ctx.rcp) or u.is_cjk_kinsoku_start(ctx.rcp)
      return b_is_safe_prose and (
        mixed_cjk_edge or ctx.b_starts_lower or (block_info.max_w >= ctx.a_trim_w + 8)
        or (layout.get_code_score(ctx.a) < 3 and ctx.b_prose_ok and ctx.b_no_flag_prefix
          and (ctx.a_has_cjk or ctx.b_has_cjk or ctx.b_starts_upper))
      )
    end
    return is_short_midline_phrase_wrap(ctx.a, ctx.b, ctx.a_full, ctx.b_trim, block_info, ctx.b_starts_lower)
  elseif a_ind == block_info.cont_indent and b_ind == block_info.cont_indent then
    if (ctx.a_has_cjk or ctx.b_has_cjk) and (ctx.a_trim_w >= block_info.max_w - 6) and block_info.max_w >= 28 then
      return true
    end
    if ctx.b_starts_lower and (ctx.a_trim_w >= block_info.max_w - 14) and block_info.max_w >= 30 then
      return true
    end
  end
  return false
end

local function eval_wrap_width_prose(ctx, sep, wrap_width, wrap_from_observed, cols, block_info, block_short_interior, tab_width)
  local next_unit_w = u.first_wrap_unit_width(ctx.b_trim, tab_width)
  if ctx.b_ih and ctx.b_ih.tail_has_ideograph then
    next_unit_w = u.display_width(ctx.b_ih.expr_cjk_unit, tab_width)
  end
  local needed = ctx.a_width + (sep == " " and 1 or 0) + next_unit_w
  local is_cjk_join = (sep == "" and (u.is_cjk(ctx.lcp) or u.is_cjk(ctx.rcp)))
  local tol = is_cjk_join and 3 or 2
  if not cols and wrap_from_observed and ctx.a_ends_sentence and ctx.b_starts_upper and wrap_width < 68 and not block_info.has_clear_wrap then
    return false, "SENTENCE_END_STOP"
  end
  if not block_short_interior and needed >= wrap_width - tol then
    local min_fill = is_cjk_join and (wrap_width - 5) or math.floor(wrap_width * 0.55)
    if ctx.a_trim_w >= min_fill then
      return true, "OVERFLOW_WRAP_PROSE"
    end
    if not ctx.a_ends_sentence and not ctx.a_ends_semi and needed > wrap_width
      and (ctx.a_width >= math.floor(wrap_width * 0.35) or next_unit_w >= math.floor(wrap_width * 0.45))
    then
      return true, "OVERFLOW_WRAP_PROSE"
    end
  end
  local wide_mixed_cjk = u.is_cjk_ideograph(ctx.lcp) or u.is_cjk_ideograph(ctx.rcp) or u.is_cjk_kinsoku_start(ctx.rcp)
    or ((ctx.a_has_cjk or ctx.b_has_cjk) and ctx.b_starts_upper and ctx.b_no_flag_prefix and layout.get_code_score(ctx.a) < 3)
  if not block_short_interior and cols and cols >= 96 and ctx.a_trim_w >= 62 and not ctx.a_ends_sentence and not ctx.a_ends_semi and ctx.b_prose_ok and (ctx.b_starts_lower or wide_mixed_cjk) then
    return true, "WIDE_VIEWPORT_PROSE"
  end
  return false, (ctx.a_ends_sentence or ctx.a_ends_semi) and "SENTENCE_END_STOP" or "WIDTH_BELOW_WRAP_THRESHOLD"
end

-- Decide if a prose pair (a -> b) should unwrap.
-- Returns: do_join, sep, reason_code.
function M.decide_prose_boundary(a, b, wrap_width, wrap_from_observed, opts, block_info, nxt_entry)
  if b.inline_sep then
    return true, b.inline_sep, b.inline_reason or "INLINE_WRAP"
  end
  local tab_width = opts and opts.tab_width or 4
  local cols = opts and opts.cols or nil
  local a_trim = a.tail_tok or a.trim_inner or u.trim_ws(a.raw)
  local a_full = a.trim_inner or u.trim_ws(a.raw)
  local b_trim = b.trim_inner or u.trim_ws(b.raw)
  if a_trim == "" or b_trim == "" then
    return false, "", "BLANK_LINE"
  end
  local a_width = a.width or u.display_width(a.raw, tab_width)
  local a_trim_w = a.trim_w or u.display_width(a_trim, tab_width)
  local a_has_cjk = a.has_cjk
  if a_has_cjk == nil then a_has_cjk = u.has_cjk(a_full) end
  local b_has_cjk = b.has_cjk
  if b_has_cjk == nil then b_has_cjk = u.has_cjk(b_trim) end
  local is_cont_line = block_info and block_info.cont_indent and a.indent_cols == block_info.cont_indent and b.indent_cols == block_info.cont_indent
  local allow_inline_cjk_colon = is_cont_line and a_trim_w >= 20 and a_has_cjk
  local stop, stop_reason = M.has_hard_stop_before_next(a_trim, b_trim, allow_inline_cjk_colon, a_width, wrap_width)
  if stop then return false, "", stop_reason end

  local _, lcp = u.last_char(a_trim)
  local _, rcp = u.first_char(b_trim)
  local a_ends_sentence = u.is_sentence_end(lcp) and not (lcp == 0x2E and u.is_cjk_kinsoku_start(rcp))
  local a_ends_semi = u.is_semicolon(lcp)
  local b_first_ch = u.first_char(b_trim)
  local b_starts_upper = b_first_ch ~= nil and b_first_ch:match("^[A-Z]$") ~= nil
  local b_starts_lower = b_first_ch ~= nil and b_first_ch:match("^[a-z]$") ~= nil

  local a_no_space = a.no_space
  if a_no_space == nil then a_no_space = not a_full:find("[ \t]") end
  local b_width = b.width or u.display_width(b.raw, tab_width)
  if a_ends_sentence and not M.can_join_across_sentence_end(
    a_width, b_width, wrap_width, wrap_from_observed, cols,
    block_info and block_info.has_independent_wrap, a_no_space
  ) then
    return false, "", "SENTENCE_END_STOP"
  end

  local tok_join, tok_definite, tok_reason = tok.check_token_join(a_trim, b_trim, wrap_width, tab_width, a_width, a_no_space, a_full)
  if tok_join and tok_definite then
    return true, "", tok_reason or "TOKEN_LONG_ASCII_WRAP"
  end
  if lcp == 0x2E and u.is_cjk_kinsoku_start(rcp) then
    return true, "", "CJK_KINSOKU_CONTINUATION"
  end

  local sep = tok.join_separator(a_trim, b_trim, wrap_width, tab_width, a_width, a_no_space, tok_join)
  local block_short_interior = (not b.inline_sep) and nxt_entry ~= nil
    and layout.is_short_unwrapped_interior(
      a_width, b_trim, b_width,
      nxt_entry.trim_inner or u.trim_ws(nxt_entry.raw),
      nxt_entry.inline_sep, wrap_width, tab_width
    )
  local b_ih = layout.get_inline_head(b, b_trim)
  local ctx = {
    a = a, b = b, a_full = a_full, b_trim = b_trim, a_width = a_width, a_trim_w = a_trim_w,
    a_has_cjk = a_has_cjk, b_has_cjk = b_has_cjk,
    b_starts_upper = b_starts_upper, b_starts_lower = b_starts_lower,
    b_no_flag_prefix = b_trim:match("^[-%$%%#/<{%[]") == nil,
    b_prose_ok = layout.get_code_score(b) < 3 and not b_ih and not inline.is_assign_expr(b_trim) and not c.is_yaml_kv(b.raw),
    b_ih = b_ih, lcp = lcp, rcp = rcp, a_ends_sentence = a_ends_sentence, a_ends_semi = a_ends_semi,
  }
  if not block_short_interior and eval_cont_indent_prose(ctx, block_info) then
    return true, sep, "CONT_INDENT_PROSE"
  end
  if wrap_width then
    local ok, reason = eval_wrap_width_prose(ctx, sep, wrap_width, wrap_from_observed, cols, block_info, block_short_interior, tab_width)
    return ok, sep, reason
  end
  return false, sep, (a_ends_sentence or a_ends_semi) and "SENTENCE_END_STOP" or "WIDTH_BELOW_WRAP_THRESHOLD"
end

-- Decide whether a continuation line joins onto the current list item.
function M.decide_list_continuation_boundary(cl, item, tail_tok, tail_no_space, active_cur, list_wrap_w, opts, tab_width, list_from_obs, has_ind_wrap, nxt_entry)
  local right_trim = cl.trim_inner or u.trim_ws(cl.raw)
  local _, lcp = u.last_char(tail_tok)
  local _, rcp = u.first_char(right_trim)
  local left_full = active_cur.raw or tail_tok
  local tok_join, tok_def, tok_reason = tok.check_token_join(tail_tok, right_trim, list_wrap_w, tab_width, active_cur.width, tail_no_space, left_full)
  if cl.inline_sep then
    return true, cl.inline_sep, cl.inline_reason or "FLUSH_LIST_CONTINUATION"
  end
  if tok_join and tok_def then
    return true, "", tok_reason or "TOKEN_LONG_ASCII_WRAP"
  end
  local stop, stop_reason = M.has_hard_stop_before_next(tail_tok, right_trim, false, active_cur.width, list_wrap_w)
  if stop then
    return false, nil, stop_reason
  end
  if cl.indent_cols >= item.indent_cols + 1 and lcp == 0x2E and u.is_cjk_kinsoku_start(rcp) then
    return true, "", "CJK_KINSOKU_CONTINUATION"
  end
  local cl_w = cl.width or u.display_width(cl.raw, tab_width)
  local block_short_interior = nxt_entry ~= nil
    and layout.is_short_unwrapped_interior(
      active_cur.width, right_trim, cl_w,
      nxt_entry.trim_inner or u.trim_ws(nxt_entry.raw),
      nxt_entry.inline_sep, list_wrap_w, tab_width
    )
  if cl.indent_cols >= item.indent_cols + 1 and not u.is_sentence_end(lcp) and not u.is_semicolon(lcp) then
    local sep = tok.join_separator(tail_tok, right_trim, list_wrap_w, tab_width, active_cur.width, tail_no_space, tok_join)
    if block_short_interior then
      return false, sep, "WIDTH_BELOW_WRAP_THRESHOLD"
    end
    local next_unit_w = u.first_wrap_unit_width(right_trim, tab_width)
    local needed = active_cur.width + (sep == " " and 1 or 0) + next_unit_w
    if (list_wrap_w and needed >= list_wrap_w - 4)
      or u.is_cjk_kinsoku_start(rcp)
      or (cl.indent_cols == item.content_indent_cols and right_trim:match("^[a-z]") and not list_wrap_w and active_cur.width >= 30)
      or (not list_wrap_w and active_cur.width >= 30)
      or (opts and opts.cols and opts.cols >= 96 and cl.indent_cols >= item.indent_cols + 1
        and active_cur.width >= 62
        and not u.is_sentence_end(lcp)
        and layout.get_code_score(cl) < 3 and not cl.inline_head
        and not inline.is_assign_expr(right_trim)
        and not c.is_yaml_kv(cl.raw))
    then
      return true, sep, "HANGING_LIST_CONTINUATION"
    end
    return false, sep, "WIDTH_BELOW_WRAP_THRESHOLD"
  end
  if u.is_sentence_end(lcp) then
    if cl.indent_cols >= item.indent_cols + 1 and list_wrap_w then
      local explicit_cols = opts and opts.cols or nil
      if not M.can_join_across_sentence_end(active_cur.width, cl_w, list_wrap_w, list_from_obs, explicit_cols, has_ind_wrap, tail_no_space) then
        return false, nil, "SENTENCE_END_STOP"
      end
      local sep = tok.join_separator(tail_tok, right_trim, list_wrap_w, tab_width, active_cur.width, tail_no_space, tok_join)
      local next_unit_w = u.first_wrap_unit_width(right_trim, tab_width)
      if active_cur.width + (sep == " " and 1 or 0) + next_unit_w >= list_wrap_w - 3 then
        return true, sep, "HANGING_LIST_CONTINUATION"
      end
    end
    return false, nil, "SENTENCE_END_STOP"
  end
  return false, nil, "WIDTH_BELOW_WRAP_THRESHOLD"
end

-- Pairwise SC-10 colon sub-prose merge check (used only when `opts.cols` is nil).
function M.decide_colon_subprose_merge(prev_phys, nxt_line, sub_max_w, tab_width)
  local prev_inner = u.trim_ws(prev_phys)
  local prev_w = u.display_width(prev_inner, tab_width)
  local pi = tok.last_token(prev_inner)
  local nt = u.trim_ws(nxt_line)
  local _, plc = u.last_char(pi)
  local _, nfc = u.first_char(nt)
  if prev_w >= 30 and prev_w >= sub_max_w - 6
    and u.is_cjk(plc) and u.is_cjk(nfc)
    and not u.is_sentence_end(plc) and not u.is_colon(plc) and not u.is_semicolon(plc)
  then
    return true, "CONT_INDENT_PROSE"
  end
  return false, "WIDTH_BELOW_WRAP_THRESHOLD"
end

-- ============================================================================
-- Zero-overhead development diagnostics (only called when `diag ~= nil`)
-- ============================================================================

function M.make_evidence(a, b, wrap_width, in_list, structural_conflict, tab_width)
  local a_text = a and (a.trim_text or a.trim_inner or u.trim_ws(a.raw)) or ""
  local b_text = b and (b.trim_text or b.trim_inner or u.trim_ws(b.raw)) or ""
  local b_head = b and layout.get_inline_head(b, b_text) or false
  local open_d = b and b.paired_open_cp and ("U+" .. string.format("%04X", b.paired_open_cp)) or nil
  local close_d = b and b.paired_close_cp and ("U+" .. string.format("%04X", b.paired_close_cp)) or nil
  return {
    left_width = a and (a.width or u.display_width(a.raw, tab_width or 4)) or 0,
    right_width = b and (b.width or u.display_width(b.raw, tab_width or 4)) or 0,
    wrap_width = wrap_width,
    open_delimiter = open_d,
    matching_delimiter = close_d,
    assignment_detected = inline.is_assign_expr(b_text) or inline.is_assign_expr(a_text),
    inline_head_kind = b_head and b_head.kind or nil,
    left_code_score = a and layout.get_code_score(a) or 0,
    right_code_score = b and layout.get_code_score(b) or 0,
    narrative_text = u.has_ideograph(a_text) or u.has_ideograph(b_text),
    structural_conflict = structural_conflict == true,
    in_list = in_list == true,
  }
end

function M.record_boundary(diag, from_line, to_line, decision, sep, reason, evidence)
  if not diag then return end
  diag.by_from = diag.by_from or {}
  diag.by_from[from_line] = {
    from_line = from_line,
    to_line = to_line,
    decision = decision,
    sep = sep or "",
    reason = reason or "UNKNOWN",
    evidence = evidence,
  }
end

function M.record_join_boundary(diag, a, b, do_join, sep, reason, wrap_width, in_list, structural_conflict, tab_width)
  if not diag or not a or not b then return end
  local from_line = (a.line_no or 0) + (diag.line_offset or 0)
  local to_line = (b.line_no or 0) + (diag.line_offset or 0)
  local ev = M.make_evidence(a, b, wrap_width, in_list, structural_conflict, tab_width)
  M.record_boundary(diag, from_line, to_line, decision_from_sep(do_join, sep), do_join and sep or "", reason, ev)
end

function M.format_diagnostics(report)
  if not report or not report.boundaries then
    return ""
  end
  local lines = {}
  for _, b in ipairs(report.boundaries) do
    local ev = b.evidence or {}
    local ev_parts = {
      "left_w=" .. tostring(ev.left_width),
      "right_w=" .. tostring(ev.right_width),
      "wrap_w=" .. tostring(ev.wrap_width),
      "code=" .. tostring(ev.left_code_score) .. "/" .. tostring(ev.right_code_score),
    }
    if ev.inline_head_kind then ev_parts[#ev_parts + 1] = "head=" .. ev.inline_head_kind end
    if ev.open_delimiter then ev_parts[#ev_parts + 1] = "delim=" .. ev.open_delimiter .. "->" .. tostring(ev.matching_delimiter) end
    if ev.assignment_detected then ev_parts[#ev_parts + 1] = "assign=true" end
    if ev.narrative_text then ev_parts[#ev_parts + 1] = "narrative=true" end
    if ev.in_list then ev_parts[#ev_parts + 1] = "in_list=true" end
    if ev.structural_conflict then ev_parts[#ev_parts + 1] = "structural=true" end
    lines[#lines + 1] = string.format(
      "Boundary %d -> %d | Decision: %s | Reason: %s | Evidence: %s",
      b.from_line, b.to_line, b.decision, b.reason, table.concat(ev_parts, ", ")
    )
  end
  return table.concat(lines, "\n")
end

return M
