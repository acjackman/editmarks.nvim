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
[ripgrep](https://github.com/BurntSushi/ripgrep).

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
  dir = "~/dev/jackman/editmarks.nvim", -- local checkout
  ft = "org",
  cmd = "Editmarks",
  opts = {},
}
```

## Keymaps

Buffer-local, in attached buffers. `<prefix>` is `<LocalLeader>e` by default
(the second letter follows scimax's `C-c e …` bindings).

| Mapping              | Mode | Action                                        |
| -------------------- | ---- | --------------------------------------------- |
| `<prefix>e`          | n    | Review mode: one key per mark (see below)     |
| `<prefix>a`          | n, x | Accept mark under cursor / marks in selection |
| `<prefix>r`          | n, x | Reject mark under cursor / marks in selection |
| `<prefix>A`          | n    | Accept all marks in the buffer                |
| `<prefix>R`          | n    | Reject all marks in the buffer                |
| `<prefix>i`          | n, x | Insertion at cursor (Insert mode) / wrap      |
| `<prefix>c`          | n, x | Comment at cursor (Insert mode) / wrap        |
| `<prefix>d`          | n, x | Deletion: operator (`<prefix>diw`) / wrap     |
| `<prefix>t`          | n, x | Typo: operator / wrap; prompts for new text   |
| `<prefix>l`          | n    | List marks in the quickfix list               |

There are no mark-only jump keys by default: marks are diagnostics, so use
your diagnostic navigation (`]d` / `[d` in Neovim ≥ 0.11 and LazyVim). Set
`next_key = "]e"`, `prev_key = "[e"` (or any keys) for jumps that skip other
diagnostics. org.nvim maps nothing under `<LocalLeader>e`. Set
`default_mappings = false` to map the Lua API yourself.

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

With `advance = true` (default), `<prefix>a` / `<prefix>r` on a mark move
to the next mark afterwards, so repeating `<prefix>a` walks the buffer.

### Review mode

`<prefix>e` (or `:Editmarks review`) jumps to the next mark and, until you
quit, takes over a few Normal-mode keys in that buffer:

| Key            | Action                          |
| -------------- | ------------------------------- |
| `a`            | accept, go to next mark         |
| `r`            | reject, go to next mark         |
| `s`            | skip to next mark               |
| `p`            | back to previous mark           |
| `q` / `<Esc>`  | quit                            |

The command line shows `[2/5] typo: teh → the` and the keys. Review ends
by itself when no marks are left or you leave the buffer, and your own maps
on those keys come back. `u` undoes as usual. Change the keys with
`review_keys`.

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
| `review`            | Start review mode                                        |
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
  prefix = "<LocalLeader>e",
  next_key = false,                 -- e.g. "]e" for mark-only jumps
  advance = true,                   -- <prefix>a/r move to the next mark
  review_keys = { accept = "a", reject = "r", skip = "s", prev = "p", quit = "q" },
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
returns `g@`), `wrap_visual(kind, { replacement? })`, `list(bufnr?)`,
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

Based on [criticmarkup.nvim](https://github.com/wilenius/criticmarkup.nvim)
by Ellison (wilenius), MIT licensed; its history is kept in this repository.
The editmarks syntax comes from John Kitchin's
[scimax](https://github.com/jkitchin/scimax). MIT licensed; see
[LICENSE](LICENSE).
