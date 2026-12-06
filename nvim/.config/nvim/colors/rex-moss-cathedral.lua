-- Rex "Moss Cathedral": the Rex app's dark theme, as an nvim colorscheme.
--
-- Colors come from Rex.app's SuperDesignTokens themes.json (id "moss-cathedral").
-- mini.base16 (from mini.nvim, already a plugin here) turns the 16 base colors
-- into a full colorscheme, including treesitter, LSP, diagnostics, gitsigns,
-- telescope, which-key, neo-tree, blink.cmp and mini.* highlight groups.
--
-- Use it with `:colorscheme rex-moss-cathedral`.

local ok, base16 = pcall(require, 'mini.base16')
if not ok then
  vim.notify('rex-moss-cathedral needs mini.nvim (mini.base16)', vim.log.levels.ERROR)
  return
end

vim.cmd 'highlight clear'
vim.o.background = 'dark'

local p = {
  bg = '#141b14', -- terminal pane background
  bg_alt = '#1f2720', -- raised surface: cursorline, statusline, floats
  selection = '#27402a',
  comment = '#667164', -- text-tertiary
  fg_dim = '#828f80', -- text-secondary
  fg = '#c6d5c2', -- text
  fg_bright = '#e4eee1',
  red = '#d4756b',
  orange = '#d9966a', -- between red and yellow; Rex has no orange slot
  yellow = '#cdb35e',
  mint = '#89d0b8',
  teal = '#6bb8a0',
  blue = '#6d9cba',
  accent = '#8fd48f', -- Rex accent green
  purple = '#a488bd',
}

base16.setup {
  palette = {
    base00 = p.bg,
    base01 = p.bg_alt,
    base02 = p.selection,
    base03 = p.comment,
    base04 = p.fg_dim,
    base05 = p.fg,
    base06 = p.fg_bright,
    base07 = p.fg_bright,
    base08 = p.red, -- variables, errors, diff delete
    base09 = p.orange, -- numbers, constants
    base0A = p.yellow, -- types, search
    base0B = p.mint, -- strings, diff add
    base0C = p.teal, -- escapes, regex
    base0D = p.blue, -- functions
    base0E = p.accent, -- keywords
    base0F = p.purple, -- delimiters, deprecated
  },
  use_cterm = true,
}

-- Terminal buffers (:terminal) use the exact Rex ANSI palette.
local ansi = {
  '#1a261b', '#d4756b', '#74bd74', '#cdb35e', '#6d9cba', '#a488bd', '#6bb8a0', '#aabca6',
  '#52654f', '#e39187', '#92d492', '#e0ca7e', '#8ab6d1', '#bba4d2', '#89d0b8', '#e4eee1',
}
for i, c in ipairs(ansi) do
  vim.g['terminal_color_' .. (i - 1)] = c
end

-- A few accents base16 leaves neutral.
local hl = function(group, spec) vim.api.nvim_set_hl(0, group, spec) end
hl('CursorLineNr', { fg = p.accent, bold = true })
hl('FloatBorder', { fg = p.fg_dim, bg = p.bg_alt })
hl('WinSeparator', { fg = '#2e382e' })
hl('Visual', { bg = p.selection })
hl('MatchParen', { fg = p.accent, bold = true, underline = true })
-- base16 gives PmenuSel the same bg as Pmenu, so the selected item is invisible.
hl('PmenuSel', { fg = p.fg_bright, bg = p.selection, bold = true })
hl('PmenuThumb', { bg = p.fg_dim })
-- base16 draws telescope borders in base0F (purple); keep them on-theme.
hl('TelescopeBorder', { fg = p.fg_dim })
hl('TelescopePromptBorder', { fg = p.fg_dim })
hl('TelescopeTitle', { fg = p.accent, bold = true })
hl('TelescopeSelection', { fg = p.fg_bright, bg = p.selection })
hl('TelescopeMatching', { fg = p.accent, bold = true })
-- base16 paints the statusline mode badges blue/teal/etc., which reads as
-- catppuccin. Use Rex's greens for the common modes, warm tones for the rest.
local mode = function(group, color) hl(group, { fg = p.bg, bg = color, bold = true }) end
mode('MiniStatuslineModeNormal', p.accent)
mode('MiniStatuslineModeInsert', p.mint)
mode('MiniStatuslineModeVisual', p.yellow)
mode('MiniStatuslineModeReplace', p.red)
mode('MiniStatuslineModeCommand', p.orange)
mode('MiniStatuslineModeOther', p.teal)

-- base16 maps warnings to base0E, which is the keyword green here, so a
-- warning looked like a keyword. Warnings are yellow, as in Rex.
hl('DiagnosticWarn', { fg = p.yellow })
hl('DiagnosticFloatingWarn', { fg = p.yellow, bg = p.bg_alt })
hl('DiagnosticSignWarn', { fg = p.yellow })
hl('DiagnosticUnderlineWarn', { undercurl = true, sp = p.yellow })
hl('WarningMsg', { fg = p.yellow })
-- Signs sit on the plain background, not on a raised strip.
hl('DiagnosticSignError', { fg = p.red })
hl('DiagnosticSignHint', { fg = p.blue })
hl('DiagnosticSignInfo', { fg = p.teal })
hl('DiagnosticSignOk', { fg = p.mint })
-- Errors undercurled, inline diagnostics italic and quiet.
hl('DiagnosticUnderlineError', { undercurl = true, sp = p.red })
for name, color in pairs { Error = p.red, Warn = p.yellow, Info = p.teal, Hint = p.blue, Ok = p.mint } do
  hl('DiagnosticVirtualText' .. name, { fg = color, italic = true })
end
hl('LspInlayHint', { fg = p.comment, bg = p.bg_alt, italic = true })

-- Plugins base16 doesn't know about.
hl('CopilotSuggestion', { fg = p.comment, italic = true })
hl('TreesitterContext', { bg = p.bg_alt })
hl('TreesitterContextLineNumber', { fg = p.accent, bg = p.bg_alt })
hl('TreesitterContextBottom', { underline = true, sp = '#2e382e' })
hl('BlinkCmpMenuBorder', { link = 'FloatBorder' })
hl('BlinkCmpDocBorder', { link = 'FloatBorder' })
hl('BlinkCmpSignatureHelpBorder', { link = 'FloatBorder' })
hl('BlinkCmpLabelMatch', { fg = p.accent, bold = true })
hl('FidgetTitle', { fg = p.accent, bold = true })
hl('FidgetTask', { fg = p.comment })

-- Headings and the file tree in the accent green rather than blue.
hl('Title', { fg = p.accent, bold = true })
hl('Directory', { fg = p.teal })
hl('NeoTreeRootName', { fg = p.accent, bold = true })

vim.g.colors_name = 'rex-moss-cathedral'
