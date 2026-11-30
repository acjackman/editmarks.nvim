-- In-process language server for editmarks. It runs inside Neovim (no
-- external process): vim.lsp.start() accepts a Lua function as `cmd`, which
-- returns the RPC object the client talks to. The server offers code
-- actions to accept or reject marks, so they show up in the code-action UI
-- next to actions from other language servers.

local parser = require("editmarks.parser")

local M = {}

M.name = "editmarks"

local label = {
  insert = "insertion",
  delete = "deletion",
  comment = "comment",
  typo = "typo",
  highlight = "highlight",
}

local function short(s)
  s = s:gsub("%s*\n%s*", " ")
  if #s > 40 then
    s = s:sub(1, 37) .. "..."
  end
  return s
end

local function title(action, text, m)
  local p = parser.parts(text, m)
  local what = m.kind == "typo" and (short(p.old) .. " → " .. short(p.new)) or short(p.body)
  return ("%s %s: %s"):format(action == "accept" and "Accept" or "Reject", label[m.kind], what)
end

local function text_edit(text, m, action)
  return {
    range = {
      start = { line = m.srow, character = m.scol },
      ["end"] = { line = m.erow, character = m.ecol },
    },
    newText = parser.resolve(text, m, action),
  }
end

local function overlaps(m, range)
  local s, e = range.start, range["end"]
  local before_end = m.srow < e.line or (m.srow == e.line and m.scol <= e.character)
  local after_start = m.erow > s.line or (m.erow == s.line and m.ecol >= s.character)
  return before_end and after_start
end

local function wants(only, kind)
  if not only then
    return true
  end
  for _, k in ipairs(only) do
    if kind == k or vim.startswith(kind, k .. ".") then
      return true
    end
  end
  return false
end

--- Code actions for the marks overlapping `range`, plus accept/reject all
--- as source actions. Positions are UTF-8 byte offsets.
function M.code_actions(bufnr, range, only)
  local em = require("editmarks")
  local uri = vim.uri_from_bufnr(bufnr)
  local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
  local marks = em.marks(bufnr)
  local actions = {}
  local function add(t, kind, edits)
    actions[#actions + 1] = { title = t, kind = kind, edit = { changes = { [uri] = edits } } }
  end
  if wants(only, "quickfix") then
    for _, m in ipairs(marks) do
      if overlaps(m, range) then
        for _, action in ipairs({ "accept", "reject" }) do
          add(title(action, text, m), "quickfix", { text_edit(text, m, action) })
        end
      end
    end
  end
  if #marks > 0 and wants(only, "source") then
    for _, action in ipairs({ "accept", "reject" }) do
      local edits = {}
      for _, m in ipairs(marks) do
        edits[#edits + 1] = text_edit(text, m, action)
      end
      add(
        ("%s all editmarks (%d)"):format(action == "accept" and "Accept" or "Reject", #marks),
        "source.editmarks." .. action .. "All",
        edits
      )
    end
  end
  return actions
end

local capabilities = {
  codeActionProvider = { codeActionKinds = { "quickfix", "source" } },
  textDocumentSync = { openClose = false, change = 0 },
}

-- The RPC object handed to the client.
local function server(dispatchers)
  local closing = false
  local next_id = 0
  local handlers = {
    initialize = function()
      return { capabilities = capabilities, serverInfo = { name = M.name }, offsetEncoding = "utf-8" }
    end,
    shutdown = function()
      return vim.NIL
    end,
    ["textDocument/codeAction"] = function(params)
      local bufnr = vim.uri_to_bufnr(params.textDocument.uri)
      if not vim.api.nvim_buf_is_loaded(bufnr) then
        return {}
      end
      return M.code_actions(bufnr, params.range, params.context and params.context.only)
    end,
  }
  return {
    request = function(method, params, callback)
      next_id = next_id + 1
      local h = handlers[method]
      -- Reply asynchronously, as a real server would.
      vim.schedule(function()
        if h then
          local ok, res = pcall(h, params)
          if ok then
            callback(nil, res)
          else
            callback({ code = -32603, message = tostring(res) }, nil)
          end
        else
          callback({ code = -32601, message = "method not found: " .. method }, nil)
        end
      end)
      return true, next_id
    end,
    notify = function(method)
      if method == "exit" then
        closing = true
        dispatchers.on_exit(0, 15)
      end
      return true
    end,
    is_closing = function()
      return closing
    end,
    terminate = function()
      closing = true
    end,
  }
end

--- Attach the editmarks server to a buffer (one client is shared by all
--- buffers). Returns the client id.
function M.attach(bufnr)
  if vim.fn.has("nvim-0.10") == 0 then
    return nil
  end
  return vim.lsp.start({
    name = M.name,
    cmd = server,
    offset_encoding = "utf-8",
    root_dir = vim.fn.getcwd(),
  }, {
    bufnr = bufnr,
    reuse_client = function(client)
      return client.name == M.name
    end,
  })
end

return M
