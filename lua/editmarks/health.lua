-- :checkhealth editmarks

local M = {}

function M.check()
  local h = vim.health
  local em = require("editmarks")
  local cfg = em.config

  h.start("editmarks: requirements")
  if vim.fn.has("nvim-0.10") == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error("Neovim >= 0.10 required")
  end
  if vim.fn.executable("rg") == 1 then
    h.ok("ripgrep found")
  else
    h.warn("ripgrep not found", { ":Editmarks list-dir needs rg; everything else works without it" })
  end
  local wk_ok, wk = pcall(require, "which-key")
  if wk_ok and wk.show then
    h.ok("which-key found (review loop available)")
  else
    h.info("which-key not found: <prefix>e review is unavailable; use <prefix>a then .")
  end

  h.start("editmarks: configuration")
  h.info("filetypes: " .. table.concat(cfg.filetypes, ", "))
  local bad = vim.tbl_filter(function(f)
    return f ~= "universal" and f ~= "critic"
  end, cfg.formats)
  if #bad > 0 then
    h.error("unknown formats: " .. table.concat(bad, ", "), { 'formats takes "universal" and/or "critic"' })
  else
    h.ok("formats: " .. table.concat(cfg.formats, ", "))
  end
  if not vim.tbl_contains(cfg.formats, cfg.create_format) then
    h.warn(("create_format %q is not in formats, so new marks will not be recognised"):format(cfg.create_format))
  end
  if cfg.default_mappings then
    h.info("default mappings under " .. cfg.prefix)
  else
    h.info("default mappings off; bind <Plug>(editmarks-…) yourself")
  end

  -- :checkhealth opens its own buffer, so report every attached buffer.
  h.start("editmarks: attached buffers")
  local attached = vim.tbl_filter(function(b)
    return vim.api.nvim_buf_is_loaded(b) and vim.b[b].editmarks == true
  end, vim.api.nvim_list_bufs())
  if #attached == 0 then
    h.info("none (open a file of a configured filetype)")
  end
  for _, buf in ipairs(attached) do
    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":~:.")
    local msg = ("%s: %d mark(s)"):format(name ~= "" and name or ("buffer " .. buf), #em.marks(buf))
    if cfg.lsp and #vim.lsp.get_clients({ bufnr = buf, name = "editmarks" }) == 0 then
      h.warn(msg .. ", but the editmarks language server is not attached")
    else
      h.ok(msg)
    end
  end
end

return M
