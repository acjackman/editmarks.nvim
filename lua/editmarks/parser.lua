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

-- Marks never span a blank line. This keeps an unclosed mark from swallowing
-- the rest of the document.
local function crosses_paragraph(text, from, to)
  return text:sub(from, to):find("\n[ \t]*\n") ~= nil
end

-- Build a mark from an opening position and the start of its closing
-- delimiter, or return nil when it is not a valid mark.
local function make(text, format, kind, from, close_at, open_len, close_len, sep)
  local to = close_at + close_len - 1
  if crosses_paragraph(text, from, to) then
    return nil
  end
  local mark = { kind = kind, format = format, from = from, to = to, open_len = open_len, close_len = close_len }
  if sep then
    local s = text:find(sep, from + open_len, true)
    if not s or s + #sep > close_at then
      return nil
    end
    mark.sep, mark.sep_len = s, #sep
  end
  return mark
end

local function scan_universal(text, out)
  local i = 1
  while true do
    local s = text:find("@@", i, true)
    if not s then
      return
    end
    local next_i = s + 1
    local spec = universal[text:sub(s + 2, s + 2)]
    if spec then
      local close_at = text:find(spec.close, s + 3, true)
      local mark = close_at and make(text, "universal", spec.kind, s, close_at, 3, 3, spec.sep)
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

local function scan_critic(text, out)
  for _, spec in ipairs(critic) do
    local i = 1
    while true do
      local s = text:find(spec.open, i, true)
      if not s then
        break
      end
      local close_at = text:find(spec.close, s + 3, true)
      if not close_at then
        break
      end
      local mark = make(text, "critic", spec.kind, s, close_at, 3, 3, spec.sep)
      if mark then
        out[#out + 1] = mark
        i = mark.to + 1
      else
        i = s + 1
      end
    end
  end
end

--- All marks in `text`, sorted by position and non-overlapping.
---@param text string
---@param formats? string[] subset of { "universal", "critic" }; default universal only
function M.scan(text, formats)
  formats = formats or { "universal" }
  local marks = {}
  for _, f in ipairs(formats) do
    if f == "universal" then
      scan_universal(text, marks)
    elseif f == "critic" then
      scan_critic(text, marks)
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
