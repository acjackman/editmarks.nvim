-- Pure-Lua editmark parser. No Neovim API calls, so it is easy to test and
-- reuse (the directory scan runs it over files that are not loaded).
--
-- A mark is a table:
--   kind       "insert" | "delete" | "comment" | "typo" | "highlight"
--   format     "universal" | "critic"
--   from, to   1-based inclusive byte offsets of the whole mark in the text
--   open_len   length of the opening delimiter ("@@+" → 3)
--   close_len  length of the closing delimiter ("+@@" → 3)
--   sep        typo only: offset of the separator ("|" or "~>")
--   sep_len    typo only: length of the separator

local M = {}

-- Universal (scimax) format: "@@" followed by a type character.
local universal = {
  ["+"] = { kind = "insert", close = "+@@" },
  ["-"] = { kind = "delete", close = "-@@" },
  [">"] = { kind = "comment", close = "<@@" },
  ["~"] = { kind = "typo", close = "~@@", sep = "|" },
}

-- CriticMarkup format. All delimiters are three bytes long.
local critic = {
  { kind = "insert", open = "{++", close = "++}" },
  { kind = "delete", open = "{--", close = "--}" },
  { kind = "comment", open = "{>>", close = "<<}" },
  { kind = "typo", open = "{~~", close = "~~}", sep = "~>" },
  { kind = "highlight", open = "{==", close = "==}" },
}

-- Marks never span a blank line (nor a code block, see wraps_block). This
-- keeps an unclosed mark from swallowing the rest of the document.
local function crosses_paragraph(text, from, to)
  return text:sub(from, to):find("\n[ \t]*\n") ~= nil
end

-- Code: text about marks, not marks ----------------------------------------
--
-- Marks inside code are ignored. A list of { from, to } byte ranges (1-based,
-- inclusive, sorted, merged) is built per language:
--   org       #+begin_… / #+end_… blocks, =verbatim=, ~code~
--   markdown  ``` and ~~~ fences, `code spans` (any backtick-run length)
-- Rules match brain's z/scripts/editmarks.lua pre-push check; keep them in step.

-- Code spans are matched over a whole paragraph, so they may wrap lines but
-- never cross a blank line or a block (as marks themselves).

-- Org emphasis needs a space, start of line or one of -({'" before its marker.
-- A mark's own ~ follows @ (or a letter), so @@~old|new~@@ is never ~code~.
-- Like Org's default (org-emphasis-regexp-components), it spans at most one
-- line break.
local org_pre = "[%s%-%({'\"]"
-- It closes on a marker after a non-space and before a space, the paragraph's
-- end or one of -.,:!?;'")}\[ (Org's defaults).
local org_post = "[%s%-%.,:!?;'\")}\\%[]"

-- Closer positions for marker `m` in `s` (sorted), and newline counts:
-- breaks[i] is the number of newlines in s[1..i]. Built once per marker pass
-- so many unclosed openers stay linear.
local function org_closers(s, m)
  local closers, breaks, n = {}, {}, 0
  for i = 1, #s do
    local ch = s:sub(i, i)
    if ch == "\n" then
      n = n + 1
    elseif ch == m then
      local post = s:sub(i + 1, i + 1)
      if not s:sub(i - 1, i - 1):match("%s") and (post == "" or post:match(org_post)) then
        closers[#closers + 1] = i
      end
    end
    breaks[i] = n
  end
  return closers, breaks
end

local function org_inline(para, base, out)
  local s = " " .. para -- paragraph start counts as a space
  local spans = {}
  -- =verbatim= first, blanked so a ~ inside it opens nothing.
  for _, m in ipairs({ "=", "~" }) do
    local closers, breaks = org_closers(s, m)
    local k = 1 -- closers[k] is the first closer not yet passed
    local init = 1
    while true do
      local _, _, a = s:find(org_pre .. "()" .. m .. "[^%s" .. m .. "]", init)
      if not a then
        break
      end
      while closers[k] and closers[k] < a + 2 do
        k = k + 1
      end
      local c = closers[k]
      if not c or breaks[c] - breaks[a] > 1 then
        init = a -- this opener has no close in reach; try the next
      else
        local b = c + 1
        spans[#spans + 1] = { a, b }
        -- "x", not a space: the byte after a span must not pass for org_pre.
        -- Closers stay valid: blanking keeps newlines and only touches a..c.
        s = s:sub(1, a - 1) .. s:sub(a, b - 1):gsub("[^\n]", "x") .. s:sub(b)
        init = b
      end
    end
  end
  for _, r in ipairs(spans) do
    out[#out + 1] = { base + r[1] - 2, base + r[2] - 3 }
  end
end

local function md_inline(para, base, out)
  for a, _, b in para:gmatch("()(`+).-%2()") do
    out[#out + 1] = { base + a - 1, base + b - 2 }
  end
end

local function code_ranges(text, lang)
  local org = lang == "org"
  local blocks = {} -- start of each block, for wraps_block()
  local inline = org and org_inline or md_inline
  local out = {}
  local pos, block_from = 1, nil
  local para_from, para_to -- the paragraph being gathered
  local function flush()
    if para_from then
      inline(text:sub(para_from, para_to), para_from, out)
      para_from = nil
    end
  end
  while pos <= #text + 1 do
    local nl = text:find("\n", pos, true)
    local e = nl and nl - 1 or #text
    local line = text:sub(pos, e)
    local opens, closes
    if org then
      local lower = line:lower()
      opens = not block_from and lower:match("^%s*#%+begin_")
      closes = block_from and lower:match("^%s*#%+end_")
    else
      local fence = line:match("^%s*```") or line:match("^%s*~~~")
      opens = fence and not block_from
      closes = fence and block_from
    end
    if opens then
      flush()
      block_from = pos
      blocks[#blocks + 1] = pos
    elseif closes then
      out[#out + 1] = { block_from, e }
      block_from = nil
    elseif not block_from then
      if line:match("^%s*$") then
        flush()
      else
        para_from = para_from or pos
        para_to = e
      end
    end
    if not nl then
      break
    end
    pos = nl + 1
  end
  flush()
  if block_from then
    out[#out + 1] = { block_from, #text }
  end
  table.sort(out, function(a, b)
    return a[1] < b[1]
  end)
  -- Merge overlaps (an org ~code~ may start inside =verbatim=).
  local merged = {}
  for _, r in ipairs(out) do
    local last = merged[#merged]
    if last and r[1] <= last[2] then
      last[2] = math.max(last[2], r[2])
    else
      merged[#merged + 1] = { r[1], r[2] }
    end
  end
  merged.blocks = blocks
  return merged
end

-- The end of the code range holding `pos`, or nil when `pos` is not in code.
local function code_end(ranges, pos)
  local lo, hi = 1, #ranges
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local r = ranges[mid]
    if pos < r[1] then
      hi = mid - 1
    elseif pos > r[2] then
      lo = mid + 1
    else
      return r[2]
    end
  end
end

-- The first `close` (or separator) at or after `init` that is not in code.
local function find_close(text, close, init, code)
  while true do
    local at = text:find(close, init, true)
    local skip = at and code_end(code, at)
    if not skip then
      return at
    end
    init = skip + 1
  end
end

-- Build a mark from an opening position and the start of its closing
-- delimiter, or return nil when it is not a valid mark.
-- Marks never wrap a code block: a block is discussed in a comment beside it.
local function wraps_block(code, from, to)
  for _, b in ipairs(code.blocks or {}) do
    if b > from and b < to then
      return true
    end
  end
  return false
end

local function make(text, code, format, kind, from, close_at, open_len, close_len, sep)
  local to = close_at + close_len - 1
  if crosses_paragraph(text, from, to) or wraps_block(code, from, to) then
    return nil
  end
  local mark = { kind = kind, format = format, from = from, to = to, open_len = open_len, close_len = close_len }
  if sep then
    local s = find_close(text, sep, from + open_len, code)
    if not s or s + #sep > close_at then
      return nil
    end
    mark.sep, mark.sep_len = s, #sep
  end
  return mark
end

local function scan_universal(text, out, code)
  local i = 1
  while true do
    local s = text:find("@@", i, true)
    if not s then
      return
    end
    local next_i = s + 1
    local spec = universal[text:sub(s + 2, s + 2)]
    local skip = code_end(code, s)
    if skip then
      next_i = skip + 1
    elseif spec then
      local close_at = find_close(text, spec.close, s + 3, code)
      local mark = close_at and make(text, code, "universal", spec.kind, s, close_at, 3, 3, spec.sep)
      if mark then
        out[#out + 1] = mark
        next_i = mark.to + 1
      end
    else
      -- Org inline export snippet, @@backend:value@@. Skip it whole so
      -- its closing "@@" is never read as the start of an editmark.
      local backend = text:match("^[%w%-]+:", s + 2)
      if backend then
        local e = text:find("@@", s + 2 + #backend, true)
        if e then
          next_i = e + 2
        end
      end
    end
    i = next_i
  end
end

local function scan_critic(text, out, code)
  for _, spec in ipairs(critic) do
    local i = 1
    while true do
      local s = text:find(spec.open, i, true)
      if not s then
        break
      end
      local skip = code_end(code, s)
      if skip then
        i = skip + 1
      else
        local close_at = find_close(text, spec.close, s + 3, code)
        if not close_at then
          break
        end
        local mark = make(text, code, "critic", spec.kind, s, close_at, 3, 3, spec.sep)
        if mark then
          out[#out + 1] = mark
          i = mark.to + 1
        else
          i = s + 1
        end
      end
    end
  end
end

--- All marks in `text`, sorted by position and non-overlapping.
---@param text string
--- Marks inside code (see code_ranges) are skipped.
---@param formats? string[] subset of { "universal", "critic" }; default universal only
---@param lang? "org"|"markdown" code rules to apply; none when nil
function M.scan(text, formats, lang)
  formats = formats or { "universal" }
  local code = (lang == "org" or lang == "markdown") and code_ranges(text, lang) or {}
  local marks = {}
  for _, f in ipairs(formats) do
    if f == "universal" then
      scan_universal(text, marks, code)
    elseif f == "critic" then
      scan_critic(text, marks, code)
    end
  end
  table.sort(marks, function(a, b)
    return a.from < b.from
  end)
  -- No nesting: keep the earliest mark and drop anything starting inside it.
  local result, last_to = {}, 0
  for _, m in ipairs(marks) do
    if m.from > last_to then
      result[#result + 1] = m
      last_to = m.to
    end
  end
  return result
end

--- The parts of a mark: body (between delimiters), and for typos old/new.
function M.parts(text, mark)
  local body = text:sub(mark.from + mark.open_len, mark.to - mark.close_len)
  if mark.kind ~= "typo" then
    return { body = body }
  end
  return {
    body = body,
    old = text:sub(mark.from + mark.open_len, mark.sep - 1),
    new = text:sub(mark.sep + mark.sep_len, mark.to - mark.close_len),
  }
end

--- The text a mark resolves to. action is "accept" or "reject".
function M.resolve(text, mark, action)
  local p = M.parts(text, mark)
  local accept = action == "accept"
  if mark.kind == "insert" then
    return accept and p.body or ""
  elseif mark.kind == "delete" then
    return accept and "" or p.body
  elseif mark.kind == "typo" then
    return accept and p.new or p.old
  elseif mark.kind == "highlight" then
    return p.body -- not a change: both actions keep the text
  end
  return "" -- comment: dropped either way
end

--- One-line description of a mark, for lists.
function M.describe(text, mark)
  local p = M.parts(text, mark)
  local s
  if mark.kind == "typo" then
    s = p.old .. " → " .. p.new
  else
    s = p.body
  end
  s = s:gsub("%s*\n%s*", " ")
  return mark.kind .. ": " .. s
end

--- Delimiters used to create a mark of the given kind and format.
function M.delimiters(kind, format)
  if format == "critic" then
    for _, spec in ipairs(critic) do
      if spec.kind == kind then
        return spec.open, spec.close, spec.sep
      end
    end
  end
  for c, spec in pairs(universal) do
    if spec.kind == kind then
      return "@@" .. c, spec.close, spec.sep
    end
  end
  error("editmarks: unknown kind " .. tostring(kind))
end

return M
