if vim.g.loaded_editmarks then
  return
end
vim.g.loaded_editmarks = true

local group = vim.api.nvim_create_augroup("editmarks", { clear = true })

local function set_default_hl()
  local hl = vim.api.nvim_set_hl
  hl(0, "EditmarkInsert", { default = true, fg = "#73c991", ctermfg = 2 })
  hl(0, "EditmarkDelete", { default = true, fg = "#f14c4c", ctermfg = 1, strikethrough = true })
  hl(0, "EditmarkComment", { default = true, fg = "#e5c07b", ctermfg = 3, italic = true })
  hl(0, "EditmarkTypo", { default = true, fg = "#f0a050", ctermfg = 208 })
  hl(0, "EditmarkTypoOld", { default = true, fg = "#f0a050", ctermfg = 208, strikethrough = true })
  hl(0, "EditmarkTypoNew", { default = true, link = "EditmarkTypo" })
  hl(0, "EditmarkHighlight", { default = true, link = "DiffText" })
  -- Attribute reset: clears styling picked up from highlights underneath a
  -- mark. Not a colour, so nothing to link.
  hl(0, "EditmarkIgnore", { default = true, nocombine = true })
end
set_default_hl()
vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = set_default_hl })

require("editmarks.keymaps").define_plugs()

vim.api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function(ev)
    local em = require("editmarks")
    if vim.tbl_contains(em.config.filetypes, ev.match) then
      em.attach(ev.buf)
    end
  end,
})

-- Split arguments after the subcommand into mark kinds and the rest.
local function kinds_and_rest(em, opts)
  local kinds, other = {}, {}
  for _, a in ipairs(vim.list_slice(opts.fargs, 2)) do
    if em.kind(a) then
      kinds[#kinds + 1] = em.kind(a)
    else
      other[#other + 1] = a
    end
  end
  return kinds, (#other > 0 and table.concat(other, " ") or nil)
end

local function rest(opts)
  local args = vim.list_slice(opts.fargs, 2)
  return #args > 0 and table.concat(args, " ") or nil
end

local subcommands = {
  accept = function(em, opts)
    if opts.range > 0 then
      em.accept_range(opts.line1, opts.line2, (kinds_and_rest(em, opts)))
    else
      em.accept()
    end
  end,
  reject = function(em, opts)
    if opts.range > 0 then
      em.reject_range(opts.line1, opts.line2, (kinds_and_rest(em, opts)))
    else
      em.reject()
    end
  end,
  ["accept-all"] = function(em, opts)
    em.accept_all((kinds_and_rest(em, opts)))
  end,
  ["reject-all"] = function(em, opts)
    em.reject_all((kinds_and_rest(em, opts)))
  end,
  next = function(em)
    em.next()
  end,
  prev = function(em)
    em.prev()
  end,
  list = function(em, opts)
    em.list(0, (kinds_and_rest(em, opts)))
  end,
  review = function(em)
    em.review()
  end,
  ["list-dir"] = function(em, opts)
    local kinds, dir = kinds_and_rest(em, opts)
    em.list_dir(dir, kinds)
  end,
  -- With a range (from Visual mode) these wrap the last selection;
  -- otherwise insert/comment go at the cursor.
  insert = function(em, opts)
    if opts.range > 0 then
      em.wrap_visual("insert")
    else
      em.insert(rest(opts))
    end
  end,
  comment = function(em, opts)
    if opts.range > 0 then
      em.wrap_visual("comment")
    else
      em.comment(rest(opts))
    end
  end,
  delete = function(em)
    em.wrap_visual("delete")
  end,
  typo = function(em, opts)
    em.wrap_visual("typo", { replacement = rest(opts) })
  end,
}

vim.api.nvim_create_user_command("Editmarks", function(opts)
  local f = subcommands[opts.fargs[1]]
  if not f then
    vim.notify("editmarks: unknown subcommand " .. tostring(opts.fargs[1]), vim.log.levels.ERROR)
    return
  end
  f(require("editmarks"), opts)
end, {
  nargs = "+",
  range = true,
  complete = function(arglead, cmdline)
    local function matching(names)
      return vim.tbl_filter(function(n)
        return n:find(arglead, 1, true) == 1
      end, names)
    end
    local sub = cmdline:match("^%S*Editmarks%s+(%S+)%s")
    if not sub then
      local names = vim.tbl_keys(subcommands)
      table.sort(names)
      return matching(names)
    end
    local kinds = matching({ "typo", "comment", "insert", "delete" })
    if sub == "list-dir" then
      return vim.list_extend(kinds, vim.fn.getcompletion(arglead, "dir"))
    end
    if sub == "list" or sub == "accept-all" or sub == "reject-all" or sub == "accept" or sub == "reject" then
      return kinds
    end
    return {}
  end,
})
