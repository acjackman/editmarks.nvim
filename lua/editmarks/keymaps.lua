-- <Plug> mappings, and the optional default keys that point at them.
-- Loaded from plugin/editmarks.lua, so keep it free of heavy requires: the
-- right-hand sides load the main module only when a key is pressed.

local M = {}

local function em()
  return require("editmarks")
end

-- { mode, name, key under the prefix, rhs, description, expr }
M.spec = {
  {
    "n",
    "accept",
    "a",
    function()
      return em().repeatable("accept")
    end,
    "accept mark (. repeats)",
    true,
  },
  {
    "n",
    "reject",
    "r",
    function()
      return em().repeatable("reject")
    end,
    "reject mark (. repeats)",
    true,
  },
  {
    "n",
    "next",
    "n",
    function()
      em().next()
    end,
    "next mark",
  },
  {
    "n",
    "prev",
    "p",
    function()
      em().prev()
    end,
    "previous mark",
  },
  {
    "n",
    "review",
    "e",
    function()
      em().review()
    end,
    "review (which-key loop)",
  },
  {
    "n",
    "accept-all",
    "A",
    function()
      em().accept_all()
    end,
    "accept all",
  },
  {
    "n",
    "reject-all",
    "R",
    function()
      em().reject_all()
    end,
    "reject all",
  },
  {
    "n",
    "list",
    "l",
    function()
      em().list()
    end,
    "list marks (quickfix)",
  },
  {
    "n",
    "insert",
    "i",
    function()
      em().insert()
    end,
    "insertion at cursor",
  },
  {
    "n",
    "comment",
    "c",
    function()
      em().comment()
    end,
    "comment at cursor",
  },
  {
    "n",
    "delete",
    "d",
    function()
      return em().operator("delete")
    end,
    "mark deletion (operator)",
    true,
  },
  {
    "n",
    "typo",
    "t",
    function()
      return em().operator("typo")
    end,
    "mark typo (operator)",
    true,
  },
  { "x", "accept", "a", ":Editmarks accept<CR>", "accept marks in selection" },
  { "x", "reject", "r", ":Editmarks reject<CR>", "reject marks in selection" },
}
for key, kind in pairs({ i = "insert", d = "delete", t = "typo", c = "comment" }) do
  table.insert(M.spec, {
    "x",
    kind,
    key,
    function()
      em().wrap_visual(kind)
    end,
    "mark selection as " .. kind,
  })
end

function M.plug(name)
  return "<Plug>(editmarks-" .. name .. ")"
end

--- Define the global <Plug>(editmarks-…) mappings.
function M.define_plugs()
  for _, s in ipairs(M.spec) do
    vim.keymap.set(s[1], M.plug(s[2]), s[4], { silent = true, expr = s[6] or false, desc = "Editmarks: " .. s[5] })
  end
end

--- Map the default keys (prefix + letter, next_key, prev_key) in a buffer.
function M.set_defaults(bufnr, config)
  local function map(mode, lhs, name, desc)
    if lhs and lhs ~= "" then
      vim.keymap.set(
        mode,
        lhs,
        M.plug(name),
        { buffer = bufnr, remap = true, silent = true, desc = "Editmarks: " .. desc }
      )
    end
  end
  for _, s in ipairs(M.spec) do
    map(s[1], config.prefix .. s[3], s[2], s[5])
  end
  map("n", config.next_key, "next", "next mark")
  map("n", config.prev_key, "prev", "previous mark")
end

return M
