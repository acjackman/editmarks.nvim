local em = require("editmarks")

local function set_buf(lines)
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
end

local function get_buf()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function at(row, col, f)
  vim.api.nvim_win_set_cursor(0, { row, col })
  f()
end

describe("editmarks", function()
  before_each(function()
    em.setup({})
  end)

  describe("accept at cursor", function()
    it("keeps insertion text", function()
      set_buf({ "one @@+added +@@word" })
      at(1, 7, em.accept)
      assert.are.same({ "one added word" }, get_buf())
    end)

    it("removes deletion", function()
      set_buf({ "two @@-deleted -@@word" })
      at(1, 7, em.accept)
      assert.are.same({ "two word" }, get_buf())
    end)

    it("removes comment", function()
      set_buf({ "done.@@>(Author: X) really?<@@" })
      at(1, 8, em.accept)
      assert.are.same({ "done." }, get_buf())
    end)

    it("applies typo correction", function()
      set_buf({ "the @@~brid|bird~@@ flew" })
      at(1, 7, em.accept)
      assert.are.same({ "the bird flew" }, get_buf())
    end)

    it("works with the cursor on either delimiter", function()
      set_buf({ "a @@+b+@@ c" })
      at(1, 2, em.accept)
      assert.are.same({ "a b c" }, get_buf())
      set_buf({ "a @@+b+@@ c" })
      at(1, 8, em.accept)
      assert.are.same({ "a b c" }, get_buf())
    end)

    it("finds the second mark on a line", function()
      set_buf({ "@@+first+@@ and @@-second-@@ end" })
      at(1, 19, em.accept)
      assert.are.same({ "@@+first+@@ and  end" }, get_buf())
    end)

    it("handles marks spanning lines", function()
      set_buf({ "a @@+x", "y+@@ b" })
      at(1, 3, em.accept)
      assert.are.same({ "a x", "y b" }, get_buf())
    end)

    it("handles a typo whose new text spans lines", function()
      set_buf({ "a @@~old|new", "text~@@ b" })
      at(2, 1, em.accept)
      assert.are.same({ "a new", "text b" }, get_buf())
    end)

    it("leaves the buffer alone when there is no mark", function()
      set_buf({ "plain text @@+x+@@" })
      at(1, 2, em.accept)
      assert.are.same({ "plain text @@+x+@@" }, get_buf())
    end)
  end)

  describe("reject at cursor", function()
    it("removes insertion", function()
      set_buf({ "one @@+added +@@word" })
      at(1, 7, em.reject)
      assert.are.same({ "one word" }, get_buf())
    end)

    it("keeps deletion text", function()
      set_buf({ "two @@-deleted-@@ word" })
      at(1, 7, em.reject)
      assert.are.same({ "two deleted word" }, get_buf())
    end)

    it("removes comment", function()
      set_buf({ "done.@@>note<@@" })
      at(1, 8, em.reject)
      assert.are.same({ "done." }, get_buf())
    end)

    it("keeps the original of a typo", function()
      set_buf({ "the @@~brid|bird~@@ flew" })
      at(1, 7, em.reject)
      assert.are.same({ "the brid flew" }, get_buf())
    end)

    it("handles deletions spanning lines", function()
      set_buf({ "a @@-x", "y-@@ b" })
      at(2, 0, em.reject)
      assert.are.same({ "a x", "y b" }, get_buf())
    end)
  end)

  describe("accept/reject all and ranges", function()
    local sample = {
      "1 @@+a+@@ @@-b-@@ @@>c<@@ @@~d|e~@@",
      "2 @@~f|g~@@",
      "3 @@+outside+@@",
    }

    it("accepts every mark", function()
      set_buf(sample)
      assert.are.equal(6, em.accept_all())
      assert.are.same({ "1 a   e", "2 g", "3 outside" }, get_buf())
    end)

    it("rejects every mark", function()
      set_buf(sample)
      assert.are.equal(6, em.reject_all())
      assert.are.same({ "1  b  d", "2 f", "3 " }, get_buf())
    end)

    it("resolves only marks in a line range", function()
      set_buf(sample)
      em.accept_range(2, 2)
      assert.are.same({ sample[1], "2 g", sample[3] }, get_buf())
    end)

    it("includes marks that only overlap the range", function()
      set_buf({ "a @@+x", "y+@@ b", "c" })
      em.accept_range(2, 3)
      assert.are.same({ "a x", "y b", "c" }, get_buf())
    end)

    it("is undone as one step from the command", function()
      set_buf(sample)
      vim.cmd("let &undolevels = &undolevels") -- start a fresh undo block
      vim.cmd("Editmarks accept-all")
      assert.are.same({ "1 a   e", "2 g", "3 outside" }, get_buf())
      vim.cmd("silent undo")
      assert.are.same(sample, get_buf())
    end)
  end)

  describe("parsing", function()
    local parser = require("editmarks.parser")

    local function kinds(text, formats)
      local out = {}
      for _, m in ipairs(parser.scan(text, formats)) do
        out[#out + 1] = m.kind
      end
      return out
    end

    it("recognises each mark type", function()
      assert.are.same({ "insert", "delete", "comment", "typo" }, kinds("@@+a+@@ @@-b-@@ @@>c<@@ @@~d|e~@@"))
    end)

    it("does not treat Org export snippets as marks", function()
      assert.are.same({}, kinds("@@html:<b>@@bold@@html:</b>@@"))
      assert.are.same({}, kinds("@@latex:\\textbf{x}@@ and @@ascii:-x-@@"))
    end)

    it("does not read a snippet's closing @@ as an opening", function()
      -- "@@+" right after a snippet's closing "@@" must not start a mark.
      assert.are.same({}, kinds("@@html:<i>@@+plus text+@@"))
      assert.are.same({ "insert" }, kinds("@@html:<i>@@ @@+ins+@@ @@html:</i>@@"))
    end)

    it("needs a separator for typos", function()
      assert.are.same({}, kinds("@@~no separator~@@"))
    end)

    it("does not span blank lines", function()
      assert.are.same({}, kinds("@@+a\n\nb+@@"))
      assert.are.same({ "insert" }, kinds("@@+a\nb+@@"))
    end)

    it("ignores CriticMarkup unless enabled", function()
      assert.are.same({}, kinds("{++a++} {~~b~>c~~}"))
      assert.are.same({ "insert", "typo" }, kinds("{++a++} {~~b~>c~~}", { "universal", "critic" }))
    end)

    it("describes marks for lists", function()
      local text = "@@~teh|the~@@ @@>(Author: X)\nnote<@@"
      local marks = parser.scan(text)
      assert.are.equal("typo: teh → the", parser.describe(text, marks[1]))
      assert.are.equal("comment: (Author: X) note", parser.describe(text, marks[2]))
    end)
  end)

  describe("marks inside code", function()
    local parser = require("editmarks.parser")

    local function bodies(text, lang, formats)
      local out = {}
      for _, m in ipairs(parser.scan(text, formats, lang)) do
        out[#out + 1] = parser.parts(text, m).body
      end
      return out
    end

    it("skips org blocks of any kind, case-insensitively", function()
      local text = table.concat({
        "@@+a+@@",
        "#+begin_src lua",
        "x = '@@+b+@@'",
        "#+end_src",
        "  #+BEGIN_EXAMPLE",
        "@@>c<@@",
        "  #+END_EXAMPLE",
        "#+begin_verbatim",
        "@@-d-@@",
        "#+end_verbatim",
        "@@+e+@@",
      }, "\n")
      assert.are.same({ "a", "e" }, bodies(text, "org"))
    end)

    it("skips org =verbatim= and ~code~", function()
      assert.are.same({ "z" }, bodies("use =@@>q<@@= or ~@@~a|b~@@~ @@+z+@@", "org"))
      assert.are.same({}, bodies("(=@@+a+@@=) -~@@-b-@@~ '=@@+c+@@='", "org"))
    end)

    it("does not take a mark's own ~ for org ~code~", function()
      assert.are.same({ "a|b", "c|d" }, bodies("@@~a|b~@@ and @@~c|d~@@", "org"))
      assert.are.same({ "a|b" }, bodies("x @@~a|b~@@ y~", "org"))
    end)

    it("needs space, line start or -({'\" before org emphasis", function()
      assert.are.same({ "a" }, bodies("x=@@+a+@@=", "org"))
    end)

    it("does not apply org rules to markdown or markdown rules to org", function()
      assert.are.same({ "a" }, bodies("=@@+a+@@=", "markdown"))
      assert.are.same({ "a" }, bodies("`@@+a+@@`", "org"))
    end)

    it("skips markdown fences", function()
      local text = table.concat({
        "@@+a+@@",
        "```org",
        "@@+b+@@",
        "```",
        "  ~~~",
        "@@~c|d~@@",
        "  ~~~",
        "@@+e+@@",
      }, "\n")
      assert.are.same({ "a", "e" }, bodies(text, "markdown"))
    end)

    it("skips markdown code spans of any backtick length", function()
      assert.are.same({ "z" }, bodies("`@@>q<@@` ``@@~a|b~@@ ` x`` @@+z+@@", "markdown"))
    end)

    it("follows markdown code spans across lines, not blank lines", function()
      assert.are.same({ "z" }, bodies("`a\n@@+x+@@\nb` @@+z+@@", "markdown"))
      assert.are.same({ "x", "y" }, bodies("`a\n\n@@+x+@@ @@+y+@@", "markdown"))
    end)

    it("follows org code across one line break, not two", function()
      assert.are.same({ "z" }, bodies("=a\n@@+x+@@= @@+z+@@", "org"))
      assert.are.same({ "x", "z" }, bodies("~a\nb\n@@+x+@@~ @@+z+@@", "org"))
      assert.are.same({ "x" }, bodies("=a\n\n@@+x+@@=", "org"))
    end)

    it("never closes a mark inside code", function()
      assert.are.same({}, bodies("@@+a\n```\n@@+b+@@\n```", "markdown"))
      assert.are.same({}, bodies("{++a\n```\n{++b++}\n```", "markdown", { "critic" }))
      assert.are.same({ "a `+@@` b" }, bodies("@@+a `+@@` b+@@", "markdown"))
    end)

    it("reads org =verbatim= before ~code~", function()
      assert.are.same({}, bodies("=a ~b= ~@@+x+@@~", "org"))
    end)

    it("closes org code only on a marker org would close on", function()
      -- The ~ in "@@~a" and "b~@@" is followed by a letter or @, so it does not close.
      assert.are.same({}, bodies("~@@~a|b~@@ @@+x+@@~", "org"))
      assert.are.same({ "z" }, bodies("=@@+x+@@ a=b=, @@+z+@@", "org"))
      assert.are.same({ "z" }, bodies("~a~ @@+z+@@", "org"))
    end)

    it("scans many unclosed org markers in linear time", function()
      local text = string.rep(" =x", 3000) .. " @@+z+@@"
      local start = vim.uv.hrtime()
      assert.are.same({ "z" }, bodies(text, "org"))
      assert.is_true((vim.uv.hrtime() - start) / 1e9 < 0.5)
    end)

    it("keeps the byte before org ~code~ as written after =verbatim=", function()
      assert.are.same({ "x" }, bodies("=a=~@@+x+@@~", "org"))
    end)

    it("does not split a typo on a separator inside code", function()
      local text = "@@~`a|b`|new~@@"
      local m = parser.scan(text, nil, "markdown")[1]
      assert.are.same("`a|b`", parser.parts(text, m).old)
    end)

    it("does not close a code span on a shorter backtick run", function()
      assert.are.same({ "x" }, bodies("before ``@@+x+@@`", "markdown"))
    end)

    it("keeps marks that contain code", function()
      assert.are.same({ "use `x`" }, bodies("@@+use `x`+@@", "markdown"))
      assert.are.same({ "use =x=" }, bodies("@@+use =x=+@@", "org"))
    end)

    -- A mark never wraps a code block: discuss a block in a comment beside it.
    it("does not let a mark wrap a code block", function()
      assert.are.same({}, bodies("@@-old example:\n```lua\nx = 1\n```\n-@@", "markdown"))
      assert.are.same({}, bodies("@@>(AJ) is this right?\n#+begin_src lua\nx = 1\n#+end_src\n<@@", "org"))
      assert.are.same({}, bodies("{++a\n```\nb\n```\nc++}", "markdown", { "critic" }))
      assert.are.same(
        { "(AJ) is this right?", "x" },
        bodies("@@>(AJ) is this right?<@@\n#+begin_src lua\nx = 1\n#+end_src\n@@+x+@@", "org")
      )
    end)

    it("skips CriticMarkup in code too", function()
      assert.are.same({ "b" }, bodies("`{++a++}` {++b++}", "markdown", { "critic" }))
    end)

    it("leaves code alone in buffers", function()
      em.setup({ filetypes = { "org", "markdown" } })
      local md = { "Syntax: `@@>question<@@` and `@@~old|new~@@`.", "```", "@@+x+@@", "```", "@@+real+@@" }
      set_buf(md)
      vim.bo.filetype = "markdown"
      assert.are.equal(1, #em.marks())
      assert.are.equal(1, em.accept_all())
      assert.are.same({ md[1], md[2], md[3], md[4], "real" }, get_buf())

      set_buf({ "=@@+a+@@= @@-b-@@" })
      vim.bo.filetype = "org"
      assert.are.equal(1, em.accept_all())
      assert.are.same({ "=@@+a+@@= " }, get_buf())
    end)

    it("leaves code alone in directory lists", function()
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ "`@@+a+@@` @@+b+@@" }, dir .. "/n.md")
      vim.fn.writefile({ "~@@+a+@@~ @@+b+@@" }, dir .. "/n.org")
      assert.are.equal(1, #em.file_items(dir .. "/n.md"))
      assert.are.equal(1, #em.file_items(dir .. "/n.org"))
    end)
  end)

  describe("CriticMarkup format", function()
    before_each(function()
      em.setup({ formats = { "universal", "critic" } })
    end)

    it("accepts and rejects CriticMarkup marks", function()
      set_buf({ "{++a++} {--b--} {>>c<<} {~~d~>e~~} {==f==} @@+g+@@" })
      em.accept_all()
      assert.are.same({ "a   e f g" }, get_buf())
      set_buf({ "{++a++} {--b--} {>>c<<} {~~d~>e~~} {==f==} @@+g+@@" })
      em.reject_all()
      assert.are.same({ " b  d f " }, get_buf())
    end)

    it("creates marks in CriticMarkup when configured", function()
      em.setup({ formats = { "critic" }, create_format = "critic" })
      set_buf({ "x" })
      em.insert("new")
      assert.are.same({ "{++new++}x" }, get_buf())
    end)
  end)

  describe("navigation", function()
    it("jumps to next and previous marks, wrapping around", function()
      set_buf({ "plain", "x @@-del-@@ @@>c<@@", "y @@+add+@@" })
      at(1, 0, em.next)
      assert.are.same({ 2, 2 }, vim.api.nvim_win_get_cursor(0))
      em.next()
      assert.are.same({ 2, 12 }, vim.api.nvim_win_get_cursor(0))
      em.next()
      assert.are.same({ 3, 2 }, vim.api.nvim_win_get_cursor(0))
      em.prev()
      assert.are.same({ 2, 12 }, vim.api.nvim_win_get_cursor(0))
      at(3, 2, em.next)
      assert.are.same({ 2, 2 }, vim.api.nvim_win_get_cursor(0))
      at(1, 0, em.prev)
      assert.are.same({ 3, 2 }, vim.api.nvim_win_get_cursor(0))
    end)

    it("skips export snippets", function()
      set_buf({ "@@html:<b>@@ x @@+y+@@" })
      at(1, 0, em.next)
      assert.are.same({ 1, 15 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  describe("creating marks", function()
    local function select(r1, c1, r2, c2, mode)
      vim.api.nvim_buf_set_mark(0, "<", r1, c1, {})
      vim.api.nvim_buf_set_mark(0, ">", r2, c2, {})
      -- make visualmode() report the wanted mode
      vim.cmd("normal! " .. (mode or "v") .. "\27")
      vim.api.nvim_buf_set_mark(0, "<", r1, c1, {})
      vim.api.nvim_buf_set_mark(0, ">", r2, c2, {})
    end

    it("wraps a selection as a deletion", function()
      set_buf({ "delete this word" })
      select(1, 7, 1, 10)
      em.wrap_visual("delete")
      assert.are.same({ "delete @@-this-@@ word" }, get_buf())
    end)

    it("wraps a selection as a typo with a replacement", function()
      set_buf({ "fix teh word" })
      select(1, 4, 1, 6)
      em.wrap_visual("typo", { replacement = "the" })
      assert.are.same({ "fix @@~teh|the~@@ word" }, get_buf())
    end)

    it("prompts for a typo replacement", function()
      local orig = vim.ui.input
      vim.ui.input = function(opts, cb)
        assert.are.equal("teh", opts.default)
        cb("the")
      end
      set_buf({ "fix teh word" })
      select(1, 4, 1, 6)
      em.wrap_visual("typo")
      vim.ui.input = orig
      assert.are.same({ "fix @@~teh|the~@@ word" }, get_buf())
    end)

    it("wraps a selection as a comment, with the author", function()
      em.setup({ author = "AJ" })
      set_buf({ "a note here" })
      select(1, 2, 1, 5)
      em.wrap_visual("comment")
      assert.are.same({ "a @@>(Author: AJ) note<@@ here" }, get_buf())
    end)

    it("wraps multibyte and linewise selections", function()
      set_buf({ "café au lait" })
      select(1, 0, 1, 3)
      em.wrap_visual("delete")
      assert.are.same({ "@@-café-@@ au lait" }, get_buf())
      set_buf({ "one", "two" })
      select(1, 0, 2, 0, "V")
      em.wrap_visual("delete")
      assert.are.same({ "@@-one", "two-@@" }, get_buf())
    end)

    it("wraps a motion with the operator", function()
      set_buf({ "delete this word" })
      em.operator("delete")
      vim.api.nvim_buf_set_mark(0, "[", 1, 7, {})
      vim.api.nvim_buf_set_mark(0, "]", 1, 10, {})
      em._opfunc("char")
      assert.are.same({ "delete @@-this-@@ word" }, get_buf())
    end)

    it("inserts an insertion or comment at the cursor", function()
      set_buf({ "ab" })
      at(1, 1, function()
        em.insert("X")
      end)
      assert.are.same({ "a@@+X+@@b" }, get_buf())
      set_buf({ "ab" })
      at(1, 1, function()
        em.comment("why?")
      end)
      assert.are.same({ "a@@>why?<@@b" }, get_buf())
    end)

    it("enters insert mode inside an empty insertion", function()
      set_buf({ "ab" })
      at(1, 1, function()
        em.insert()
      end)
      assert.are.same({ "a@@++@@b" }, get_buf())
      assert.are.same({ 1, 4 }, vim.api.nvim_win_get_cursor(0))
      vim.cmd("stopinsert")
    end)
  end)

  describe("highlighting", function()
    local function extmarks()
      return vim.api.nvim_buf_get_extmarks(0, em.namespace, 0, -1, { details = true })
    end

    local function groups()
      local out = {}
      for _, m in ipairs(extmarks()) do
        out[#out + 1] = m[4].hl_group
      end
      table.sort(out)
      return out
    end

    it("places extmarks for each part of each mark", function()
      set_buf({ "@@+a+@@ @@-b-@@ @@>c<@@ @@~d|e~@@" })
      em.refresh(0)
      -- 4 marks x (ignore + open + close) + 1 body each + 2 extra typo parts
      assert.are.equal(4 * 3 + 4 + 2, #extmarks())
      local g = groups()
      for _, name in ipairs({
        "EditmarkInsert",
        "EditmarkDelete",
        "EditmarkComment",
        "EditmarkTypoOld",
        "EditmarkTypoNew",
      }) do
        assert.is_true(vim.tbl_contains(g, name), name)
      end
    end)

    it("uses a priority above org.nvim and resets attributes below it", function()
      set_buf({ "@@+a+@@" })
      em.refresh(0)
      for _, m in ipairs(extmarks()) do
        if m[4].hl_group == "EditmarkIgnore" then
          assert.are.equal(199, m[4].priority)
        else
          assert.are.equal(200, m[4].priority)
        end
      end
      assert.is_true(vim.api.nvim_get_hl(0, { name = "EditmarkIgnore" }).nocombine)
      assert.is_true(vim.api.nvim_get_hl(0, { name = "EditmarkDelete" }).strikethrough)
    end)

    it("conceals delimiters only when configured", function()
      set_buf({ "@@+a+@@" })
      em.refresh(0)
      for _, m in ipairs(extmarks()) do
        assert.is_nil(m[4].conceal)
      end
      em.setup({ conceal = true })
      set_buf({ "@@+a+@@" })
      em.refresh(0)
      local concealed = 0
      for _, m in ipairs(extmarks()) do
        if m[4].conceal == "" then
          concealed = concealed + 1
        end
      end
      assert.are.equal(2, concealed)
    end)

    it("does not highlight export snippets", function()
      set_buf({ "@@html:<b>@@" })
      em.refresh(0)
      assert.are.equal(0, #extmarks())
    end)
  end)

  describe("lists", function()
    it("puts buffer marks in the quickfix list", function()
      em.setup({ open_quickfix = false })
      set_buf({ "x @@+a+@@", "@@~b|c~@@ @@html:y@@" })
      local items = em.list()
      assert.are.equal(2, #items)
      local qf = vim.fn.getqflist()
      assert.are.same({ 1, 3, "insert: a" }, { qf[1].lnum, qf[1].col, qf[1].text })
      assert.are.same({ 2, 1, "typo: b → c" }, { qf[2].lnum, qf[2].col, qf[2].text })
    end)

    it("scans a directory", function()
      if vim.fn.executable("rg") == 0 then
        pending("rg not installed")
        return
      end
      em.setup({ open_quickfix = false })
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir .. "/sub", "p")
      vim.fn.writefile({ "a @@-x-@@", "b" }, dir .. "/one.org")
      vim.fn.writefile({ "@@html:no@@", "c @@>note<@@" }, dir .. "/sub/two.org")
      vim.fn.writefile({ "@@+not org+@@" }, dir .. "/three.md")
      local items = em.list_dir(dir)
      assert.are.equal(2, #items)
      assert.are.same({ 1, 3, "delete: x" }, { items[1].lnum, items[1].col, items[1].text })
      assert.are.same({ 2, 3, "comment: note" }, { items[2].lnum, items[2].col, items[2].text })
      vim.fn.delete(dir, "rf")
    end)
  end)

  describe("diagnostics", function()
    local function diags()
      return vim.diagnostic.get(0, { namespace = em.diagnostic_namespace })
    end

    it("publishes one diagnostic per mark", function()
      set_buf({ "x @@+a+@@ @@-b-@@", "@@>(Author: X) c<@@ @@~d|e", "f~@@ @@html:no@@" })
      em.refresh(0)
      local d = diags()
      table.sort(d, function(a, b)
        return a.lnum < b.lnum or (a.lnum == b.lnum and a.col < b.col)
      end)
      assert.are.equal(4, #d)
      assert.are.same(
        { 0, 2, 0, 9, "Insertion: a", "insert" },
        { d[1].lnum, d[1].col, d[1].end_lnum, d[1].end_col, d[1].message, d[1].code }
      )
      assert.are.equal("Deletion: b", d[2].message)
      assert.are.equal("Comment: (Author: X) c", d[3].message)
      assert.are.same(
        { 1, 20, 2, 4, "Typo: d → e f" },
        { d[4].lnum, d[4].col, d[4].end_lnum, d[4].end_col, d[4].message }
      )
      assert.are.equal("editmarks", d[1].source)
      assert.are.equal(vim.diagnostic.severity.HINT, d[1].severity)
    end)

    it("updates when marks are resolved", function()
      set_buf({ "@@+a+@@ @@-b-@@" })
      em.refresh(0)
      assert.are.equal(2, #diags())
      em.accept_all()
      assert.are.equal(0, #diags())
    end)

    it("is reachable with vim.diagnostic.jump-style navigation", function()
      set_buf({ "plain", "x @@-del-@@" })
      em.refresh(0)
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      local nxt = vim.diagnostic.get_next({ namespace = em.diagnostic_namespace })
      assert.are.same({ 1, 2 }, { nxt.lnum, nxt.col })
    end)

    it("takes severity per kind", function()
      em.setup({ diagnostics = { severity = { comment = vim.diagnostic.severity.WARN } } })
      set_buf({ "@@>c<@@ @@+a+@@" })
      em.refresh(0)
      local by = {}
      for _, d in ipairs(diags()) do
        by[d.code] = d.severity
      end
      assert.are.same({ comment = vim.diagnostic.severity.WARN, insert = vim.diagnostic.severity.HINT }, by)
    end)

    it("can be disabled", function()
      em.setup({ diagnostics = { enabled = false } })
      set_buf({ "@@+a+@@" })
      em.refresh(0)
      assert.are.equal(0, #diags())
    end)

    it("does not underline or add virtual text by default", function()
      local c = vim.diagnostic.config(nil, em.diagnostic_namespace)
      assert.is_false(c.underline)
      assert.is_false(c.virtual_text)
    end)
  end)

  describe("language server", function()
    local function lsp_buf(lines)
      vim.cmd("enew!")
      vim.api.nvim_buf_set_name(0, vim.fn.tempname() .. ".org")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.bo.filetype = "org" -- attaches, starting the server
      vim.wait(1000, function()
        return #vim.lsp.get_clients({ bufnr = 0, name = "editmarks" }) > 0
      end)
    end

    local function actions(range, only)
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(0) },
        range = range,
        context = { diagnostics = {}, only = only },
      }
      local res = vim.lsp.buf_request_sync(0, "textDocument/codeAction", params, 2000)
      for _, r in pairs(res or {}) do
        return r.result or {}
      end
      return {}
    end

    local function point(line, col)
      return { start = { line = line, character = col }, ["end"] = { line = line, character = col } }
    end

    local function titles(list)
      return vim.tbl_map(function(a)
        return a.title
      end, list)
    end

    local function apply(action)
      vim.lsp.util.apply_workspace_edit(action.edit, "utf-8")
    end

    after_each(function()
      for _, c in ipairs(vim.lsp.get_clients({ name = "editmarks" })) do
        c:stop(true)
      end
    end)

    it("attaches to org buffers", function()
      lsp_buf({ "x" })
      assert.are.equal(1, #vim.lsp.get_clients({ bufnr = 0, name = "editmarks" }))
    end)

    it("offers accept/reject for the mark at the cursor", function()
      lsp_buf({ "the @@~brid|bird~@@ flew @@+x+@@" })
      local list = actions(point(0, 7), { "quickfix" })
      assert.are.same({ "Accept typo: brid → bird", "Reject typo: brid → bird" }, titles(list))
      apply(list[1])
      assert.are.same({ "the bird flew @@+x+@@" }, get_buf())
    end)

    it("handles multibyte text and multi-line marks", function()
      lsp_buf({ "café @@-gone", "away-@@ ok" })
      local list = actions(point(1, 1), { "quickfix" })
      apply(list[2]) -- reject keeps the text
      assert.are.same({ "café gone", "away ok" }, get_buf())
    end)

    it("offers accept/reject all as source actions", function()
      lsp_buf({ "@@+a+@@ @@-b-@@", "@@>c<@@ @@~d|e~@@" })
      local list = actions(point(0, 0), { "source" })
      assert.are.same({ "Accept all editmarks (4)", "Reject all editmarks (4)" }, titles(list))
      apply(list[1])
      assert.are.same({ "a ", " e" }, get_buf())
    end)

    it("offers nothing away from marks", function()
      lsp_buf({ "plain @@+x+@@" })
      assert.are.same({}, actions(point(0, 1), { "quickfix" }))
    end)

    it("can be turned off", function()
      em.setup({ lsp = false })
      lsp_buf({ "x" })
      assert.are.equal(0, #vim.lsp.get_clients({ bufnr = 0, name = "editmarks" }))
    end)
  end)

  describe("repeat with .", function()
    local function press(keys)
      vim.cmd("let &undolevels = &undolevels") -- a new undo step per key, as when typing
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
    end

    local function org_buf(lines)
      set_buf(lines)
      vim.bo.filetype = "org"
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
    end

    it("accepts the next mark each time . is pressed", function()
      org_buf({ "x @@~teh|the~@@ y @@~ect|etc~@@", "@@~adn|and~@@ z" })
      press("\\ea")
      assert.are.same({ "x @@~teh|the~@@ y @@~ect|etc~@@", "@@~adn|and~@@ z" }, get_buf()) -- cursor was not on a mark
      vim.api.nvim_win_set_cursor(0, { 1, 2 })
      press("\\ea")
      press(".")
      press(".")
      assert.are.same({ "x the y etc", "and z" }, get_buf())
    end)

    it("repeats rejects too, and undo works per step", function()
      org_buf({ "@@+a+@@ @@+b+@@ @@+c+@@" })
      press("\\er")
      press(".")
      assert.are.same({ "  @@+c+@@" }, get_buf())
      vim.cmd("silent undo")
      assert.are.same({ " @@+b+@@ @@+c+@@" }, get_buf())
    end)

    it("handles adjacent marks", function()
      org_buf({ "@@-a-@@@@-b-@@" })
      press("\\ea")
      press(".")
      assert.are.same({ "" }, get_buf())
    end)

    it("maps next/previous mark under the prefix", function()
      org_buf({ "@@+a+@@ @@+b+@@" })
      press("\\en")
      assert.are.same({ 1, 8 }, vim.api.nvim_win_get_cursor(0))
      press("\\ep")
      assert.are.same({ 1, 0 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  describe("review", function()
    it("opens which-key's loop on the prefix", function()
      local shown
      package.loaded["which-key"] = {
        show = function(opts)
          shown = opts
        end,
      }
      set_buf({ "x @@+a+@@" })
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      em.review()
      package.loaded["which-key"] = nil
      assert.are.same({ keys = "<LocalLeader>e", loop = true }, shown)
      assert.are.same({ 1, 2 }, vim.api.nvim_win_get_cursor(0)) -- moved to the first mark
    end)

    it("warns without which-key", function()
      package.loaded["which-key"] = nil
      local orig, msg = vim.notify, nil
      vim.notify = function(m)
        msg = m
      end
      set_buf({ "x @@+a+@@" })
      em.review()
      vim.notify = orig
      assert.is_truthy(msg:find("which-key", 1, true))
    end)
  end)

  describe("advance after resolving", function()
    it("moves to the next mark after accepting with the mapping", function()
      set_buf({ "@@+a+@@ x @@-b-@@" })
      vim.bo.filetype = "org"
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("\\ea", true, false, true), "x", false)
      assert.are.same({ "a x @@-b-@@" }, get_buf())
      assert.are.same({ 1, 4 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  describe("filtering by kind", function()
    local sample = { "a @@~teh|the~@@ b @@>why?<@@", "@@+new+@@ @@~ect|etc~@@" }

    it("lists only typos", function()
      em.setup({ open_quickfix = false })
      set_buf(sample)
      vim.cmd("Editmarks list typos")
      local qf = vim.fn.getqflist()
      assert.are.same(
        { "typo: teh → the", "typo: ect → etc" },
        vim.tbl_map(function(i)
          return i.text
        end, qf)
      )
      assert.is_truthy(vim.fn.getqflist({ title = 1 }).title:find("[typo]", 1, true))
    end)

    it("accepts only typos, leaving comments to work through", function()
      set_buf(sample)
      vim.cmd("Editmarks accept-all typo")
      assert.are.same({ "a the b @@>why?<@@", "@@+new+@@ etc" }, get_buf())
    end)

    it("takes several kinds and rejects unknown ones", function()
      set_buf(sample)
      assert.are.equal(3, em.reject_all({ "typo", "insertion" }))
      assert.are.same({ "a teh b @@>why?<@@", " ect" }, get_buf())
      assert.has_error(function()
        em.list(0, { "bogus" })
      end)
    end)

    it("filters a directory scan", function()
      if vim.fn.executable("rg") == 0 then
        pending("rg not installed")
        return
      end
      em.setup({ open_quickfix = false })
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile(sample, dir .. "/one.org")
      local items = em.list_dir(dir, { "comment" })
      assert.are.equal(1, #items)
      assert.are.equal("comment: why?", items[1].text)
      vim.fn.delete(dir, "rf")
    end)

    it("completes kinds after the subcommand", function()
      assert.are.same({ "typo" }, vim.fn.getcompletion("Editmarks list ty", "cmdline"))
    end)
  end)

  describe("attaching", function()
    it("attaches org buffers by filetype", function()
      set_buf({ "@@+a+@@" })
      vim.bo.filetype = "org"
      assert.is_true(vim.b.editmarks)
      assert.is_true(#vim.api.nvim_buf_get_extmarks(0, em.namespace, 0, -1, {}) > 0)
      assert.is_true(vim.fn.maparg("\\ea", "n") ~= "")
      -- no mark-only jump keys by default: ]d / [d reach the diagnostics
      assert.are.equal("", vim.fn.maparg("]e", "n"))
    end)

    it("maps jump keys when configured", function()
      em.setup({ next_key = "]e", prev_key = "[e" })
      set_buf({ "@@+a+@@" })
      vim.bo.filetype = "org"
      assert.is_true(vim.fn.maparg("]e", "n") ~= "")
    end)

    it("points the default keys at <Plug> mappings", function()
      set_buf({ "@@+a+@@" })
      vim.bo.filetype = "org"
      assert.are.equal("<Plug>(editmarks-accept)", vim.fn.maparg("\\ea", "n"))
      assert.are.equal("<Plug>(editmarks-typo)", vim.fn.maparg("\\et", "x"))
    end)

    it("defines <Plug> mappings that work without the defaults", function()
      em.setup({ default_mappings = false })
      set_buf({ "a @@+b+@@ @@-c-@@" })
      vim.bo.filetype = "org"
      assert.are.equal("", vim.fn.maparg("\\ea", "n"))
      vim.keymap.set("n", "ga", "<Plug>(editmarks-accept)", { buffer = true })
      vim.api.nvim_win_set_cursor(0, { 1, 3 })
      vim.api.nvim_feedkeys("ga", "x", false)
      assert.are.same({ "a b @@-c-@@" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
      vim.api.nvim_feedkeys(".", "x", false)
      assert.are.same({ "a b " }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    end)

    it("runs :checkhealth", function()
      set_buf({ "@@+a+@@" })
      vim.bo.filetype = "org"
      local reports = {}
      local health = vim.health
      vim.health = setmetatable({}, {
        __index = function(_, k)
          return function(msg)
            reports[#reports + 1] = k .. ": " .. msg
          end
        end,
      })
      local ok, err = pcall(require("editmarks.health").check)
      vim.health = health
      assert.is_true(ok, err)
      assert.is_true(vim.iter(reports):any(function(r)
        return r:find("^ok: .*1 mark%(s%)$") ~= nil
      end))
      assert.is_false(vim.iter(reports):any(function(r)
        return r:find("^error")
      end))
    end)

    it("respects configured filetypes", function()
      em.setup({ filetypes = { "markdown" } })
      set_buf({ "@@+a+@@" })
      vim.bo.filetype = "org"
      assert.is_nil(vim.b.editmarks)
    end)
  end)
end)
