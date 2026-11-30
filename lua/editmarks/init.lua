-- editmarks.nvim — scimax-style editmarks (plain-text track changes) for
-- Neovim. Based on wilenius/criticmarkup.nvim.

local parser = require("editmarks.parser")

local M = {}

local ns = vim.api.nvim_create_namespace("editmarks")
local diag_ns = vim.api.nvim_create_namespace("editmarks.diagnostics")

local defaults = {
  -- Filetypes attached automatically.
  filetypes = { "org" },
  -- Mark formats recognised: "universal" (@@+…+@@) and/or "critic" ({++…++}).
  -- In Org, CriticMarkup's {~~…~~}, {==…==} and {++…++} collide with ~code~,
  -- =verbatim= and +strike+, so only the universal format is on by default.
  formats = { "universal" },
  -- Format used when creating marks.
  create_format = "universal",
  highlight = true,
  -- Conceal delimiters (only visible when 'conceallevel' > 0).
  conceal = false,
  -- Extmark priority. org.nvim's emphasis uses up to 150.
  priority = 200,
  default_mappings = true,
  -- Prefix for the buffer-local mappings (<prefix>a accept, …).
  prefix = "<LocalLeader>e",
  -- Optional keys for jumping between marks only. Off by default: marks are
  -- published as diagnostics, so ]d / [d (and any diagnostic UI) reach them.
  next_key = false,
  -- After accepting/rejecting the mark under the cursor with the mappings,
  -- move to the next mark.
  advance = true,
  prev_key = false,
  -- Attach an in-process language server offering accept/reject code
  -- actions (Neovim >= 0.10).
  lsp = true,
  -- Publish marks as vim.diagnostic entries (source "editmarks").
  diagnostics = {
    enabled = true,
    -- A vim.diagnostic.severity, or a table of them keyed by mark kind.
    severity = vim.diagnostic.severity.HINT,
    -- vim.diagnostic.config() for the editmarks namespace only. Marks are
    -- already highlighted inline, so no underline or virtual text.
    config = { underline = false, virtual_text = false, signs = true, severity_sort = true },
  },
  -- When set, new comments start with author_format:format(author).
  author = nil,
  author_format = "(Author: %s) ",
  -- Open the quickfix window after :Editmarks list / list-dir.
  open_quickfix = true,
  -- File globs searched by :Editmarks list-dir.
  dir_globs = { "*.org" },
}

M.config = vim.deepcopy(defaults)
vim.diagnostic.config(defaults.diagnostics.config, diag_ns)

-- Buffer text and positions -------------------------------------------------

-- Whole-buffer text as one string, plus 1-based byte offsets of each line
-- start so mark offsets can be mapped back to buffer positions.
local function text_of(lines)
  local offsets = { 1 }
  for i = 2, #lines do
    offsets[i] = offsets[i - 1] + #lines[i - 1] + 1
  end
  return table.concat(lines, "\n"), offsets
end

local function buf_text(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local text, offsets = text_of(lines)
  return text, offsets, lines
end

-- Map a 1-based byte offset to a (0-based row, 0-based col) position.
local function to_pos(offsets, offset)
  local lo, hi = 1, #offsets
  while lo < hi do
    local mid = math.ceil((lo + hi) / 2)
    if offsets[mid] <= offset then
      lo = mid
    else
      hi = mid - 1
    end
  end
  return lo - 1, offset - offsets[lo]
end

local function scan(text)
  return parser.scan(text, M.config.formats)
end

local function bufnr_of(bufnr)
  if bufnr == nil or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

--- Marks in a buffer, each with 0-based start/end positions added
--- (srow, scol, erow, ecol; ecol exclusive) and its description.
function M.marks(bufnr)
  bufnr = bufnr_of(bufnr)
  local text, offsets = buf_text(bufnr)
  local result = {}
  for _, m in ipairs(scan(text)) do
    m.srow, m.scol = to_pos(offsets, m.from)
    local erow, ecol = to_pos(offsets, m.to)
    m.erow, m.ecol = erow, ecol + 1
    m.text = parser.describe(text, m)
    result[#result + 1] = m
  end
  return result
end

-- Accept / reject -------------------------------------------------------------

local function apply(bufnr, offsets, text, mark, action)
  local srow, scol = to_pos(offsets, mark.from)
  local erow, ecol = to_pos(offsets, mark.to)
  local replacement = parser.resolve(text, mark, action)
  vim.api.nvim_buf_set_text(bufnr, srow, scol, erow, ecol + 1, vim.split(replacement, "\n", { plain = true }))
end

local function resolve_at_cursor(action)
  local bufnr = vim.api.nvim_get_current_buf()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local text, offsets = buf_text(bufnr)
  local cursor = offsets[row] + col
  for _, mark in ipairs(scan(text)) do
    if mark.from > cursor then
      break
    end
    if cursor <= mark.to then
      apply(bufnr, offsets, text, mark, action)
      M.refresh(bufnr)
      -- Leave the cursor where the mark began, so advance() finds the next.
      local srow, scol = to_pos(offsets, mark.from)
      local line = vim.api.nvim_buf_get_lines(bufnr, srow, srow + 1, false)[1] or ""
      vim.api.nvim_win_set_cursor(0, { srow + 1, math.max(0, math.min(scol, #line - 1)) })
      return true
    end
  end
  vim.notify("editmarks: no mark under cursor", vim.log.levels.INFO)
  return false
end

local kind_alias = {
  insert = "insert",
  inserts = "insert",
  insertion = "insert",
  insertions = "insert",
  delete = "delete",
  deletes = "delete",
  deletion = "delete",
  deletions = "delete",
  comment = "comment",
  comments = "comment",
  typo = "typo",
  typos = "typo",
  highlight = "highlight",
  highlights = "highlight",
}

--- Normalise a kind name ("typos", "comments", "deletion", …) or nil.
function M.kind(name)
  return kind_alias[(name or ""):lower()]
end

-- A set of kinds from a list of names, or nil (all kinds) when empty.
local function kind_set(kinds)
  if kinds == nil or #kinds == 0 then
    return nil
  end
  local set = {}
  for _, k in ipairs(kinds) do
    local norm = M.kind(k)
    if not norm then
      error("editmarks: unknown mark kind " .. tostring(k))
    end
    set[norm] = true
  end
  return set
end

local function wanted(set, m)
  return set == nil or set[m.kind] == true
end

-- Resolve every mark overlapping 1-based lines line1..line2 (whole buffer
-- when nil), optionally only marks of the given kinds. Returns the number
-- of marks resolved.
local function resolve_range(action, line1, line2, kinds)
  local set = kind_set(kinds)
  local bufnr = vim.api.nvim_get_current_buf()
  local text, offsets, lines = buf_text(bufnr)
  line1 = line1 or 1
  line2 = line2 or #lines
  local from = offsets[line1]
  local to = offsets[line2] + #lines[line2] - 1
  local marks = scan(text)
  local n = 0
  -- Back to front so earlier offsets stay valid.
  for i = #marks, 1, -1 do
    local mark = marks[i]
    if mark.from <= to and mark.to >= from and wanted(set, mark) then
      apply(bufnr, offsets, text, mark, action)
      n = n + 1
    end
  end
  M.refresh(bufnr)
  return n
end

--- Accept the mark under the cursor.
function M.accept()
  return resolve_at_cursor("accept")
end

--- Reject the mark under the cursor.
function M.reject()
  return resolve_at_cursor("reject")
end

--- Accept every mark overlapping 1-based lines line1..line2 (optionally
--- only `kinds`, e.g. { "typo" }).
function M.accept_range(line1, line2, kinds)
  return resolve_range("accept", line1, line2, kinds)
end

--- Reject every mark overlapping 1-based lines line1..line2.
function M.reject_range(line1, line2, kinds)
  return resolve_range("reject", line1, line2, kinds)
end

--- Accept every mark in the buffer (optionally only `kinds`).
function M.accept_all(kinds)
  return resolve_range("accept", nil, nil, kinds)
end

--- Reject every mark in the buffer (optionally only `kinds`).
function M.reject_all(kinds)
  return resolve_range("reject", nil, nil, kinds)
end

-- Highlighting --------------------------------------------------------------

local kind_hl = {
  insert = "EditmarkInsert",
  delete = "EditmarkDelete",
  comment = "EditmarkComment",
  typo = "EditmarkTypo",
  highlight = "EditmarkHighlight",
}

local function extmark(bufnr, offsets, from, to, hl, conceal, priority)
  if to < from then
    return -- empty part
  end
  local srow, scol = to_pos(offsets, from)
  local erow, ecol = to_pos(offsets, to)
  vim.api.nvim_buf_set_extmark(bufnr, ns, srow, scol, {
    end_row = erow,
    end_col = ecol + 1,
    hl_group = hl,
    conceal = conceal and "" or nil,
    priority = priority or M.config.priority,
  })
end

local function decorate(bufnr, offsets, m)
  local conceal = M.config.conceal
  local hl = kind_hl[m.kind]
  local body_from, body_to = m.from + m.open_len, m.to - m.close_len
  -- Attributes from lower-priority highlights (org.nvim emphasis, or
  -- markdown strikethrough) are merged into ours, so a +strike+ or ~code~
  -- look could leak into a mark. EditmarkIgnore is `nocombine`, which drops
  -- whatever is underneath it; it sits just below the coloured marks.
  extmark(bufnr, offsets, m.from, m.to, "EditmarkIgnore", false, M.config.priority - 1)
  extmark(bufnr, offsets, m.from, body_from - 1, hl, conceal)
  extmark(bufnr, offsets, body_to + 1, m.to, hl, conceal)
  if m.kind == "typo" then
    extmark(bufnr, offsets, body_from, m.sep - 1, "EditmarkTypoOld", false)
    extmark(bufnr, offsets, m.sep, m.sep + m.sep_len - 1, "EditmarkTypo", false)
    extmark(bufnr, offsets, m.sep + m.sep_len, body_to, "EditmarkTypoNew", false)
  else
    extmark(bufnr, offsets, body_from, body_to, hl, false)
  end
end

--- Rescan the buffer and redraw all mark highlights.
local kind_label = {
  insert = "Insertion",
  delete = "Deletion",
  comment = "Comment",
  typo = "Typo",
  highlight = "Highlight",
}

local function severity_of(kind)
  local sev = M.config.diagnostics.severity
  if type(sev) == "table" then
    return sev[kind] or vim.diagnostic.severity.HINT
  end
  return sev
end

local function publish(bufnr, text, offsets, marks)
  if not M.config.diagnostics.enabled then
    vim.diagnostic.reset(diag_ns, bufnr)
    return
  end
  local diags = {}
  for _, m in ipairs(marks) do
    local srow, scol = to_pos(offsets, m.from)
    local erow, ecol = to_pos(offsets, m.to)
    local desc = parser.describe(text, m):gsub("^%w+: ", "")
    diags[#diags + 1] = {
      lnum = srow,
      col = scol,
      end_lnum = erow,
      end_col = ecol + 1,
      severity = severity_of(m.kind),
      source = "editmarks",
      code = m.kind,
      message = kind_label[m.kind] .. ": " .. desc,
    }
  end
  vim.diagnostic.set(diag_ns, bufnr, diags)
end

--- Rescan the buffer, redraw mark highlights and publish diagnostics.
function M.refresh(bufnr)
  bufnr = bufnr_of(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  local text, offsets = buf_text(bufnr)
  local marks = scan(text)
  if M.config.highlight then
    for _, m in ipairs(marks) do
      decorate(bufnr, offsets, m)
    end
  end
  publish(bufnr, text, offsets, marks)
end

M.namespace = ns
M.diagnostic_namespace = diag_ns

-- Navigation ----------------------------------------------------------------

local function jump(forward)
  local bufnr = vim.api.nvim_get_current_buf()
  local marks = M.marks(bufnr)
  if #marks == 0 then
    vim.notify("editmarks: no marks in buffer", vim.log.levels.INFO)
    return
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local function before(m) -- mark starts before the cursor
    return m.srow < row or (m.srow == row and m.scol < col)
  end
  local function after(m)
    return m.srow > row or (m.srow == row and m.scol > col)
  end
  local target
  for i = 1, vim.v.count1 do
    local found
    if forward then
      for _, m in ipairs(marks) do
        if after(m) then
          found = m
          break
        end
      end
    else
      for j = #marks, 1, -1 do
        if before(marks[j]) then
          found = marks[j]
          break
        end
      end
    end
    if not found then
      if not vim.o.wrapscan then
        break
      end
      found = forward and marks[1] or marks[#marks]
      vim.notify(forward and "editmarks: wrapped to top" or "editmarks: wrapped to bottom", vim.log.levels.INFO)
    end
    target = found
    row, col = found.srow, found.scol
    if i == vim.v.count1 then
      break
    end
  end
  if target then
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { target.srow + 1, target.scol })
  end
end

--- Move to the first mark at or after the cursor, wrapping to the first
--- mark. Returns the mark, or nil when the buffer has none.
function M.advance()
  local marks = M.marks(0)
  if #marks == 0 then
    return nil
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  local target = marks[1]
  for _, m in ipairs(marks) do
    if m.srow > row or (m.srow == row and m.scol >= col) then
      target = m
      break
    end
  end
  vim.api.nvim_win_set_cursor(0, { target.srow + 1, target.scol })
  return target
end

--- Jump to the [count]th next mark (wraps when 'wrapscan' is set).
function M.next()
  jump(true)
end

--- Jump to the [count]th previous mark.
function M.prev()
  jump(false)
end

-- Creating marks --------------------------------------------------------------

local function delims(kind)
  return parser.delimiters(kind, M.config.create_format)
end

local function comment_prefix()
  local a = M.config.author
  if a and a ~= "" then
    return M.config.author_format:format(a)
  end
  return ""
end

-- Insert `before .. text .. after` at the cursor. Without text, enter
-- Insert mode between the delimiters.
local function insert_at_cursor(before, text, after)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local s = before .. (text or "") .. after
  vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, vim.split(s, "\n", { plain = true }))
  if text then
    vim.api.nvim_win_set_cursor(0, { row, col + #s - 1 })
  else
    vim.api.nvim_win_set_cursor(0, { row, col + #before })
    vim.cmd("startinsert")
  end
end

--- Insert an insertion mark at the cursor, with `text` or empty (then
--- Insert mode starts inside it).
function M.insert(text)
  local open, close = delims("insert")
  insert_at_cursor(open, text, close)
end

--- Insert a comment mark at the cursor.
function M.comment(text)
  local open, close = delims("comment")
  insert_at_cursor(open .. comment_prefix(), text, close)
end

local function char_len_at(line, col)
  local char = line:sub(col + 1):match("^[%z\1-\127\194-\244][\128-\191]*")
  return char and #char or 1
end

-- Wrap the region (0-based rows, byte cols, ecol exclusive) in a mark.
local function wrap(srow, scol, erow, ecol, kind, opts)
  opts = opts or {}
  local open, close, sep = delims(kind)
  local lines = vim.api.nvim_buf_get_text(0, srow, scol, erow, ecol, {})
  local selected = table.concat(lines, "\n")
  local function finish(replacement)
    if kind == "typo" then
      close = sep .. replacement .. close
    elseif kind == "comment" then
      open = open .. comment_prefix()
    end
    vim.api.nvim_buf_set_text(0, erow, ecol, erow, ecol, vim.split(close, "\n", { plain = true }))
    vim.api.nvim_buf_set_text(0, srow, scol, srow, scol, { open })
    M.refresh(0)
  end
  if kind ~= "typo" then
    return finish()
  end
  if opts.replacement then
    return finish(opts.replacement)
  end
  vim.ui.input({ prompt = "Replacement: ", default = selected }, function(input)
    if input == nil then
      return
    end
    finish(input)
  end)
end

-- Wrap a region given as (1-based row, 0-based col) marks. Charwise `to`
-- points at the first byte of the last character.
local function wrap_marks(motion, from, to, kind, opts)
  local srow, scol = from[1] - 1, from[2]
  local erow = to[1] - 1
  local line = vim.api.nvim_buf_get_lines(0, erow, erow + 1, false)[1] or ""
  local ecol
  if motion == "line" then
    scol, ecol = 0, #line
  elseif #line == 0 then
    ecol = 0
  else
    ecol = math.min(to[2], #line - 1)
    ecol = ecol + char_len_at(line, ecol)
  end
  wrap(srow, scol, erow, ecol, kind, opts)
end

local pending_kind

--- Operator wrapping a motion in a mark of `kind` ("insert", "delete",
--- "typo", "comment"). Use from an expression mapping: it returns "g@".
function M.operator(kind)
  pending_kind = kind
  vim.go.operatorfunc = "v:lua.require'editmarks'._opfunc"
  return "g@"
end

function M._opfunc(motion)
  if motion == "block" then
    vim.notify("editmarks: blockwise regions are not supported", vim.log.levels.WARN)
    return
  end
  wrap_marks(motion, vim.api.nvim_buf_get_mark(0, "["), vim.api.nvim_buf_get_mark(0, "]"), pending_kind)
end

--- Wrap the last (or current) visual selection in a mark of `kind`.
--- opts.replacement gives a typo's new text without prompting.
function M.wrap_visual(kind, opts)
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    -- Leave visual mode so '< and '> are set for this selection.
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
  else
    mode = vim.fn.visualmode()
  end
  if mode == "\22" then
    vim.notify("editmarks: blockwise selections are not supported", vim.log.levels.WARN)
    return
  end
  wrap_marks(
    mode == "V" and "line" or "char",
    vim.api.nvim_buf_get_mark(0, "<"),
    vim.api.nvim_buf_get_mark(0, ">"),
    kind,
    opts
  )
end

-- Lists -----------------------------------------------------------------------

local function qf_item(m, extra)
  return vim.tbl_extend("force", {
    lnum = m.srow + 1,
    col = m.scol + 1,
    end_lnum = m.erow + 1,
    end_col = m.ecol + 1,
    text = m.text,
  }, extra)
end

local function set_qf(items, title)
  vim.fn.setqflist({}, " ", { title = title, items = items })
  if M.config.open_quickfix and #items > 0 then
    vim.cmd("copen")
  end
  if #items == 0 then
    vim.notify("editmarks: no marks found", vim.log.levels.INFO)
  end
end

local function title_suffix(kinds)
  return (kinds and #kinds > 0) and (" [" .. table.concat(kinds, ",") .. "]") or ""
end

--- Put the marks of a buffer in the quickfix list, optionally only marks of
--- the given kinds (e.g. { "typo" }). Returns the items.
function M.list(bufnr, kinds)
  bufnr = bufnr_of(bufnr)
  local set = kind_set(kinds)
  local items = {}
  for _, m in ipairs(M.marks(bufnr)) do
    if wanted(set, m) then
      items[#items + 1] = qf_item(m, { bufnr = bufnr })
    end
  end
  set_qf(items, "Editmarks: " .. vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t") .. title_suffix(kinds))
  return items
end

local rg_patterns = {
  universal = "@@[-+~>]",
  critic = "\\{(\\+\\+|--|~~|>>|==)",
}

--- Marks in a file on disk, as quickfix items.
function M.file_items(path, kinds)
  local set = kind_set(kinds)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return {}
  end
  local text, offsets = text_of(lines)
  local items = {}
  for _, m in ipairs(scan(text)) do
    if wanted(set, m) then
      local srow, scol = to_pos(offsets, m.from)
      local erow, ecol = to_pos(offsets, m.to)
      items[#items + 1] = {
        filename = path,
        lnum = srow + 1,
        col = scol + 1,
        end_lnum = erow + 1,
        end_col = ecol + 2,
        text = parser.describe(text, m),
      }
    end
  end
  return items
end

--- Put the marks of every matching file under `dir` (default: cwd) in the
--- quickfix list. Uses ripgrep to find candidate files.
function M.list_dir(dir, kinds)
  kind_set(kinds) -- validate before running rg
  dir = vim.fs.normalize(vim.fn.fnamemodify(dir and dir ~= "" and dir or vim.fn.getcwd(), ":p"))
  if vim.fn.executable("rg") == 0 then
    vim.notify("editmarks: list-dir needs ripgrep (rg)", vim.log.levels.ERROR)
    return {}
  end
  local cmd = { "rg", "--files-with-matches", "--no-messages", "--sort", "path" }
  for _, g in ipairs(M.config.dir_globs) do
    vim.list_extend(cmd, { "--glob", g })
  end
  for _, f in ipairs(M.config.formats) do
    vim.list_extend(cmd, { "-e", rg_patterns[f] })
  end
  cmd[#cmd + 1] = dir
  local res = vim.system(cmd, { text = true }):wait()
  if res.code > 1 then
    vim.notify("editmarks: rg failed: " .. (res.stderr or ""), vim.log.levels.ERROR)
    return {}
  end
  local items = {}
  for path in (res.stdout or ""):gmatch("[^\n]+") do
    vim.list_extend(items, M.file_items(path, kinds))
  end
  set_qf(items, "Editmarks: " .. vim.fn.fnamemodify(dir, ":~") .. title_suffix(kinds))
  return items
end

-- Repeat and review -------------------------------------------------------

local repeat_action

--- Expression mapping that accepts/rejects the mark under the cursor (and
--- advances, if configured) in a way `.` repeats: it runs as an operator
--- via 'operatorfunc', so `.` replays it at the new cursor position.
function M.repeatable(action)
  repeat_action = action
  vim.go.operatorfunc = "v:lua.require'editmarks'._repeat_op"
  return "g@l"
end

function M._repeat_op()
  if M[repeat_action]() and M.config.advance then
    M.advance()
  end
end

--- Review marks one key at a time: keeps which-key's menu for the prefix
--- open (its "hydra" loop), so a / r / n / p act and the menu stays until
--- <Esc>. Needs folke/which-key.nvim v3.
function M.review()
  local ok, wk = pcall(require, "which-key")
  if not ok or not wk.show then
    vim.notify("editmarks: review needs which-key.nvim; use <prefix>a then . instead", vim.log.levels.WARN)
    return
  end
  if not M.advance() then
    vim.notify("editmarks: no marks in buffer", vim.log.levels.INFO)
    return
  end
  wk.show({ keys = M.config.prefix, loop = true })
end

-- Setup -----------------------------------------------------------------------

local function set_mappings(bufnr)
  local function map(mode, lhs, rhs, desc, opts)
    if not lhs or lhs == "" then
      return
    end
    vim.keymap.set(mode, lhs, rhs, vim.tbl_extend("force", { buffer = bufnr, silent = true, desc = desc }, opts or {}))
  end
  local p = M.config.prefix
  map("n", M.config.next_key, M.next, "Editmarks: next mark")
  map("n", M.config.prev_key, M.prev, "Editmarks: previous mark")
  map("n", p .. "a", function()
    return M.repeatable("accept")
  end, "Editmarks: accept mark (. repeats)", { expr = true })
  map("n", p .. "r", function()
    return M.repeatable("reject")
  end, "Editmarks: reject mark (. repeats)", { expr = true })
  map("n", p .. "n", M.next, "Editmarks: next mark")
  map("n", p .. "p", M.prev, "Editmarks: previous mark")
  map("n", p .. "e", M.review, "Editmarks: review (which-key loop)")
  map("x", p .. "a", ":Editmarks accept<CR>", "Editmarks: accept marks in selection")
  map("x", p .. "r", ":Editmarks reject<CR>", "Editmarks: reject marks in selection")
  map("n", p .. "A", M.accept_all, "Editmarks: accept all")
  map("n", p .. "R", M.reject_all, "Editmarks: reject all")
  map("n", p .. "l", M.list, "Editmarks: list marks (quickfix)")
  map("n", p .. "i", function()
    M.insert()
  end, "Editmarks: insert insertion at cursor")
  map("n", p .. "c", function()
    M.comment()
  end, "Editmarks: insert comment at cursor")
  map("n", p .. "d", function()
    return M.operator("delete")
  end, "Editmarks: mark deletion (operator)", { expr = true })
  map("n", p .. "t", function()
    return M.operator("typo")
  end, "Editmarks: mark typo (operator)", { expr = true })
  for key, kind in pairs({ i = "insert", d = "delete", t = "typo", c = "comment" }) do
    map("x", p .. key, function()
      M.wrap_visual(kind)
    end, "Editmarks: mark selection as " .. kind)
  end
end

--- Enable highlighting and mappings for a buffer. Called automatically for
--- the configured filetypes; call directly to attach any other buffer.
function M.attach(bufnr)
  bufnr = bufnr_of(bufnr)
  if vim.b[bufnr].editmarks then
    return
  end
  vim.b[bufnr].editmarks = true
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "InsertLeave" }, {
    group = vim.api.nvim_create_augroup("editmarks_buf_" .. bufnr, { clear = true }),
    buffer = bufnr,
    callback = function()
      M.refresh(bufnr)
    end,
  })
  M.refresh(bufnr)
  if M.config.default_mappings then
    set_mappings(bufnr)
    -- Name the prefix group in which-key, if it is installed and loaded.
    if package.loaded["which-key"] then
      pcall(require("which-key").add, { { M.config.prefix, group = "editmarks", buffer = bufnr } })
    end
  end
  if M.config.lsp then
    require("editmarks.lsp").attach(bufnr)
  end
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  vim.diagnostic.config(M.config.diagnostics.config, diag_ns)
  -- Lists are replaced, not merged.
  for _, k in ipairs({ "filetypes", "formats", "dir_globs" }) do
    if opts and opts[k] then
      M.config[k] = opts[k]
    end
  end
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      if vim.b[bufnr].editmarks then
        M.refresh(bufnr)
      elseif vim.tbl_contains(M.config.filetypes, vim.bo[bufnr].filetype) then
        M.attach(bufnr)
      end
    end
  end
end

return M
