# editmarks.nvim

Plain-text suggestions and track changes for Neovim, using the
[scimax editmarks](https://kitchingroup.cheme.cmu.edu/scimax_vscode/20-editmarks.html)
markup. Built for Org files edited with
[org.nvim](https://github.com/xheisenbugx/org.nvim), but works in any
filetype you enable.

```org
The quick @@+brown+@@ fox @@-very-@@ jumps @@>(Author: AJ) check this<@@ over the @@~lazzy|lazy~@@ dog.
```

Features:

- Highlights marks with extmarks at a priority above org.nvim's own
  highlighting (insertions green, deletions red and struck through,
  comments yellow and italic, typos orange with the old text struck).
  Optional concealment of the delimiters.
- Accept or reject the mark under the cursor, every mark in a range or
  Visual selection, or every mark in the buffer. Undo works as usual.
- Publishes marks as `vim.diagnostic` entries (source `editmarks`), so
  `]d` / `[d`, `vim.diagnostic.setqflist()`, Trouble, pickers and the
  statusline treat them alongside diagnostics from any LSP or linter you
  attach to the buffer (a grammar or spelling LSP, say).
- Runs a small in-process language server (no external binary) offering
  accept/reject as code actions, so they appear in `vim.lsp.buf.code_action()`
  / `<leader>ca` next to actions from other servers.
- Wrap a selection (or a motion) as a deletion, typo, comment or insertion;
  insert an insertion or comment at the cursor.
- List the marks of a buffer, or of every Org file under a directory, in the
  quickfix list.

Requires Neovim ≥ 0.10. `:Editmarks list-dir` needs
[ripgrep](https://github.com/BurntSushi/ripgrep). `:checkhealth editmarks`
checks the setup; `:h editmarks` has the full documentation.

## Syntax

The "universal" scimax format:

| Mark       | Syntax              | Accept        | Reject        |
| ---------- | ------------------- | ------------- | ------------- |
| Insertion  | `@@+text+@@`        | keeps `text`  | removes it    |
| Deletion   | `@@-text-@@`        | removes it    | keeps `text`  |
| Comment    | `@@>comment<@@`     | removes it    | removes it    |
| Typo       | `@@~old\|new~@@`    | `new`         | `old`         |

- Marks do not nest, and may span lines but not blank lines.
- Put authors inside comments by convention: `@@>(Author: X) note<@@`. Set
  `author` in the config and new comments get that prefix.
- Org inline export snippets, `@@backend:value@@` (e.g. `@@html:<b>@@`), are
  never read as editmarks.
- Marks inside code are text about marks, not marks, and are ignored. Org:
  `#+begin_…`/`#+end_…` blocks, `=verbatim=`, `~code~`. Markdown: ` ``` ` and
  `~~~` fences, `` `code spans` ``. Inline code may wrap lines within a
  paragraph (Org: one line break at most). Marks may contain inline code
  but never wrap a code block; discuss a block in a comment beside it. A mark's own `~` (`@@~old|new~@@`) is never
  read as Org `~code~`.

### CriticMarkup

The scimax CriticMarkup format can be turned on with
`formats = { "universal", "critic" }`:

```
{++insertion++}  {--deletion--}  {>>comment<<}  {~~old~>new~~}  {==highlight==}
```

It is off by default because in Org its `{~~…~~}`, `{==…==}` and `{++…++}`
collide with `~code~`, `=verbatim=` and `+strike+` emphasis; that is why
the universal format uses `@@`.

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "acjackman/editmarks.nvim",
  ft = "org",
  cmd = "Editmarks",
  opts = {},
}
```

## Keymaps

Every action is a `<Plug>` mapping. With `default_mappings = true` (the
default), attached buffers also get buffer-local keys under `<prefix>`
(`<LocalLeader>e`) pointing at them; org.nvim maps nothing there.

| Key         | Mode | `<Plug>` mapping               | Action                              |
| ----------- | ---- | ------------------------------ | ----------------------------------- |
| `<prefix>a` | n, x | `<Plug>(editmarks-accept)`     | Accept mark (`.` repeats) / selection |
| `<prefix>r` | n, x | `<Plug>(editmarks-reject)`     | Reject mark (`.` repeats) / selection |
| `<prefix>n` | n    | `<Plug>(editmarks-next)`       | Next mark                           |
| `<prefix>p` | n    | `<Plug>(editmarks-prev)`       | Previous mark                       |
| `<prefix>e` | n    | `<Plug>(editmarks-review)`     | Review: which-key loop over the prefix |
| `<prefix>A` | n    | `<Plug>(editmarks-accept-all)` | Accept all marks in the buffer      |
| `<prefix>R` | n    | `<Plug>(editmarks-reject-all)` | Reject all marks in the buffer      |
| `<prefix>i` | n, x | `<Plug>(editmarks-insert)`     | Insertion at cursor / wrap          |
| `<prefix>c` | n, x | `<Plug>(editmarks-comment)`    | Comment at cursor / wrap            |
| `<prefix>d` | n, x | `<Plug>(editmarks-delete)`     | Deletion: operator (`<prefix>diw`) / wrap |
| `<prefix>t` | n, x | `<Plug>(editmarks-typo)`       | Typo: operator / wrap; prompts for new text |
| `<prefix>l` | n    | `<Plug>(editmarks-list)`       | List marks in the quickfix list     |

To pick your own keys, turn the defaults off and bind the `<Plug>` mappings
in your lazy.nvim spec, so they show in `:Lazy` and which-key:

```lua
{
  "acjackman/editmarks.nvim",
  ft = "org",
  cmd = "Editmarks",
  opts = { default_mappings = false },
  keys = {
    { "<localleader>ea", "<Plug>(editmarks-accept)", ft = "org", desc = "Accept mark" },
    { "<localleader>er", "<Plug>(editmarks-reject)", ft = "org", desc = "Reject mark" },
    { "<localleader>en", "<Plug>(editmarks-next)", ft = "org", desc = "Next mark" },
    { "<localleader>ee", "<Plug>(editmarks-review)", ft = "org", desc = "Review marks" },
  },
}
```

which-key users can label the group in their which-key spec:
`{ "<localleader>e", group = "editmarks" }`.

There are no mark-only jump keys by default: marks are diagnostics, so use
your diagnostic navigation (`]d` / `[d` in Neovim ≥ 0.11 and LazyVim). Set
`next_key = "]e"`, `prev_key = "[e"` (or any keys) for jumps that skip other
diagnostics.

## Code actions (language server)

In attached buffers editmarks starts a language server named `editmarks`
that lives inside Neovim: `vim.lsp.start()` takes a Lua function as `cmd`,
so there is no process to install (the same approach none-ls uses). It
offers:

- `quickfix` actions for each mark under the cursor or selection:
  `Accept typo: ect → etc`, `Reject typo: ect → etc`, …
- `source` actions for the whole buffer: `Accept all editmarks (N)`,
  `Reject all editmarks (N)` (LazyVim: `<leader>cA`).

Edits go through the normal LSP workspace-edit path, so undo works as
usual. Set `lsp = false` to skip it; the `\e…` keys and `:Editmarks` do
the same things without it.

## Diagnostics

Each mark becomes one diagnostic covering the whole mark:

```
Typo: propriatary → proprietary        [editmarks]
Comment: (Author: X) check this        [editmarks]
```

`code` is the mark kind (`insert`, `delete`, `comment`, `typo`), severity
is `HINT` by default, and the namespace is
`require("editmarks").diagnostic_namespace`. Marks are already highlighted
inline, so that namespace is configured with signs but without underline or
virtual text; change it with `diagnostics.config`. Filter by source to see
only marks, e.g.
`vim.diagnostic.setqflist({ namespace = require("editmarks").diagnostic_namespace })`.

`<prefix>a` / `<prefix>r` move to the next mark afterwards
(`advance = true`), and `.` repeats them: press `<prefix>a` once, then `.`
for each further mark you want to accept, `<prefix>n` to skip one. Each
step is its own undo.

### Review (which-key loop)

`<prefix>e` (or `:Editmarks review`) moves to the next mark and opens
[which-key](https://github.com/folke/which-key.nvim)'s menu for the prefix
in loop mode ("hydra"): the menu stays open, so `a`, `r`, `n`, `p` act on
mark after mark until `<Esc>`. Needs which-key v3 (LazyVim ships it). The
loop opens on `prefix`, so with your own keys set `prefix` to their common
prefix.

## Commands

`:Editmarks {subcommand}`:

| Subcommand          | Action                                                   |
| ------------------- | -------------------------------------------------------- |
| `accept` / `reject` | Mark under cursor; with a range, every mark in it        |
| `accept-all [kinds]`| Accept every mark in the buffer (of `kinds`)             |
| `reject-all [kinds]`| Reject every mark in the buffer (of `kinds`)             |
| `next` / `prev`     | Jump to the next / previous mark (skipping other diags)  |
| `insert [text]`     | Insertion at the cursor; with a range, wrap selection    |
| `comment [text]`    | Comment at the cursor; with a range, wrap selection      |
| `delete`            | Wrap the last Visual selection as a deletion             |
| `typo [new]`        | Wrap the last Visual selection as a typo                 |
| `review`            | which-key loop over the prefix (see above)               |
| `list [kinds]`      | Marks of the current buffer → quickfix                   |
| `list-dir [kinds] [dir]` | Marks of every `*.org` file under `dir` (cwd) → quickfix |

`kinds` are any of `typo`, `comment`, `insert`, `delete` (plurals and
`insertion` / `deletion` work too); without them every kind is included.
`accept` / `reject` with a range take them as well. A typical pass:

```vim
:Editmarks list typos        " look the typos over in the quickfix list
:Editmarks accept-all typos  " take them all
:Editmarks list comments     " then work through the comments, :cnext / :cprev
```

## Configuration

Defaults:

```lua
require("editmarks").setup({
  filetypes = { "org" },
  formats = { "universal" },        -- add "critic" for CriticMarkup
  create_format = "universal",      -- format of marks you create
  highlight = true,
  conceal = false,                  -- hide delimiters when conceallevel > 0
  priority = 200,                   -- extmark priority (org.nvim uses ≤ 150)
  default_mappings = true,
  prefix = "<LocalLeader>e",       -- default keys; review loop prefix
  next_key = false,                 -- e.g. "]e" for mark-only jumps
  advance = true,                   -- <prefix>a/r move to the next mark
  prev_key = false,
  lsp = true,                       -- in-process server with code actions
  diagnostics = {
    enabled = true,
    severity = vim.diagnostic.severity.HINT, -- or { comment = WARN, ... } by kind
    -- vim.diagnostic.config() for the editmarks namespace only
    config = { underline = false, virtual_text = false, signs = true, severity_sort = true },
  },
  author = nil,                     -- e.g. "AJ"
  author_format = "(Author: %s) ",  -- prefix for new comments when author is set
  open_quickfix = true,
  dir_globs = { "*.org" },          -- files searched by list-dir
})
```

Lua API: `accept()`, `reject()`, `accept_range(l1, l2)`,
`reject_range(l1, l2)`, `accept_all()`, `reject_all()`, `next()`, `prev()`,
`insert(text?)`, `comment(text?)`, `operator(kind)` (expression mapping,
returns `g@`), `repeatable(action)` (expression mapping, returns `g@l`),
`review()`, `wrap_visual(kind, { replacement? })`, `list(bufnr?)`,
`list_dir(dir?)`, `marks(bufnr?)`, `attach(bufnr?)`, `refresh(bufnr?)`.
`kind` is `insert`, `delete`, `typo` or `comment`.

Highlight groups (all `default`, so colourschemes and `nvim_set_hl` override
them): `EditmarkInsert`, `EditmarkDelete`, `EditmarkComment`,
`EditmarkTypo` (delimiters and separator), `EditmarkTypoOld`,
`EditmarkTypoNew`, `EditmarkHighlight` (CriticMarkup only). `EditmarkIgnore`
carries no colour: it is `nocombine`, and sits just below the coloured
highlights so attributes from underneath (such as Org strikethrough) do not
leak into a mark.

## Tests

```
make test
```

Runs the [plenary.nvim](https://github.com/nvim-lua/plenary.nvim) busted
specs headlessly. Set `PLENARY_DIR` to an existing plenary checkout to skip
cloning it.

## Credit

Started as a fork of
[criticmarkup.nvim](https://github.com/wilenius/criticmarkup.nvim) by Heikki
Wilenius (MIT), itself generated from Ellison Leão's
[nvim-plugin-template](https://github.com/ellisonleao/nvim-plugin-template)
(MIT; the `Copyright (c) 2023 Ellison` line in [LICENSE](LICENSE) comes from
it). That history is kept in this repository.

The editmarks syntax comes from John Kitchin's
[scimax](https://github.com/jkitchin/scimax), as documented for
[scimax for VS Code](https://kitchingroup.cheme.cmu.edu/scimax_vscode/20-editmarks.html).
No scimax code is included.

editmarks.nvim is MIT licensed; see [LICENSE](LICENSE).
