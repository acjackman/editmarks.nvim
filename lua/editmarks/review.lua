-- Review mode: step through a buffer's marks with single keys. While it is
-- active, buffer-local Normal-mode maps resolve the mark at the cursor and
-- move on (a accept, r reject, s skip, p back, q/<Esc> quit). Your own maps
-- on those keys are restored when it ends.

local M = {}

local state = {} -- bufnr -> { saved = { [lhs] = maparg dict | false } }

local function em()
  return require("editmarks")
end

local function echo(msg)
  vim.api.nvim_echo({ { msg } }, false, {})
end

local function position(mark)
  local marks = em().marks(0)
  for i, m in ipairs(marks) do
    if m.from == mark.from then
      return i, #marks
    end
  end
  return 1, #marks
end

local function show(mark)
  local k = em().config.review_keys
  local i, n = position(mark)
  echo(
    ("[%d/%d] %s   %s accept  %s reject  %s skip  %s back  %s quit"):format(
      i,
      n,
      mark.text,
      k.accept,
      k.reject,
      k.skip,
      k.prev,
      k.quit
    )
  )
end

--- Move to the next mark and show it; end review when none are left.
local function step()
  local mark = em().advance()
  if not mark then
    M.stop()
    echo("editmarks: review done, no marks left")
    return
  end
  show(mark)
end

local function resolve(action)
  return function()
    if not em()[action]() then
      return
    end
    step()
  end
end

local function skip(forward)
  return function()
    if forward then
      -- step off the current mark so advance() finds the next one
      local row, col = unpack(vim.api.nvim_win_get_cursor(0))
      vim.api.nvim_win_set_cursor(0, { row, col + 1 })
    else
      em().prev()
    end
    local mark = em().advance()
    if mark then
      show(mark)
    end
  end
end

--- True while review mode is active in `bufnr` (default: current).
function M.active(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  return state[bufnr] ~= nil
end

--- Start reviewing the current buffer from the cursor.
function M.start()
  local bufnr = vim.api.nvim_get_current_buf()
  if #em().marks(bufnr) == 0 then
    vim.notify("editmarks: no marks in buffer", vim.log.levels.INFO)
    return
  end
  if not state[bufnr] then
    local k = em().config.review_keys
    local maps = {
      [k.accept] = { resolve("accept"), "accept and go to next" },
      [k.reject] = { resolve("reject"), "reject and go to next" },
      [k.skip] = { skip(true), "skip to next" },
      [k.prev] = { skip(false), "back to previous" },
      [k.quit] = { M.stop, "quit review" },
      ["<Esc>"] = { M.stop, "quit review" },
    }
    local saved = {}
    for lhs, spec in pairs(maps) do
      local old = vim.fn.maparg(lhs, "n", false, true)
      saved[lhs] = (old.buffer == 1) and old or false
      vim.keymap.set(
        "n",
        lhs,
        spec[1],
        { buffer = bufnr, nowait = true, silent = true, desc = "Editmarks review: " .. spec[2] }
      )
    end
    state[bufnr] = { saved = saved }
    vim.api.nvim_create_autocmd("BufLeave", {
      group = vim.api.nvim_create_augroup("editmarks_review_" .. bufnr, { clear = true }),
      buffer = bufnr,
      once = true,
      callback = function()
        M.stop(bufnr)
      end,
    })
  end
  local mark = em().advance()
  vim.cmd("normal! m'")
  show(mark)
end

--- End review mode and restore the keys it took over.
function M.stop(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  local s = state[bufnr]
  if not s then
    return
  end
  state[bufnr] = nil
  pcall(vim.api.nvim_del_augroup_by_name, "editmarks_review_" .. bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  for lhs, old in pairs(s.saved) do
    pcall(vim.keymap.del, "n", lhs, { buffer = bufnr })
    if old then
      vim.api.nvim_buf_call(bufnr, function()
        vim.fn.mapset("n", false, old)
      end)
    end
  end
  echo("")
end

return M
