-- Rex config: tmux-style ctrl+b prefix on top of Rex's Cmd defaults.
-- Docs: https://www.superlogical.com/rex/docs/customize/config.md
--
-- The server reads this file, so every host (the Mac and the box) needs its
-- own copy. Stow the dotfiles on each one. After editing, run
-- `rex config reload`, then `rex keymap` to see what each key does.
--
-- Rex names: session = session, window = tab, block = pane.

local P = 'ctrl+b>'

-- Claude Code uses ctrl+b too: press it twice to send one.
rex.bind(P .. 'ctrl+b', 'pane.send_key', { key = 'ctrl+b' })

-- Windows (tmux windows)
rex.bind(P .. 'c', 'client.tab.new')
rex.bind(P .. 'n', 'client.tab.next')
rex.bind(P .. 'p', 'client.tab.previous')
rex.bind(P .. ',', 'client.tab.rename')
rex.bind(P .. 'shift+7', 'client.tab.close') -- &
for i = 1, 9 do
  rex.bind(P .. i, 'client.tab.goto', { index = i })
end

-- Splits, opened in the current directory like the tmux binds were.
rex.bind(P .. 'shift+5', 'pane.split', { direction = 'right' }) -- %
rex.bind(P .. 'v', 'pane.split', { direction = 'right' })
rex.bind(P .. "shift+'", 'pane.split', { direction = 'down' }) -- "
rex.bind(P .. '-', 'pane.split', { direction = 'down' })

-- Panes
rex.bind(P .. 'h', 'pane.focus', { direction = 'left' })
rex.bind(P .. 'j', 'pane.focus', { direction = 'down' })
rex.bind(P .. 'k', 'pane.focus', { direction = 'up' })
rex.bind(P .. 'l', 'pane.focus', { direction = 'right' })
rex.bind(P .. ';', 'client.navigate.back') -- last pane, across tabs and sessions
rex.bind(P .. 'o', 'pane.focus_next')
rex.bind(P .. 'z', 'pane.zoom')
rex.bind(P .. 'x', 'pane.close')
rex.bind(P .. '=', 'pane.balance')
rex.bind(P .. 'shift+1', 'pane.move_to_new_tab') -- !
rex.bind(P .. 'g', 'pane.new_floating') -- the old tmux popup
rex.bind(P .. '[', 'pane.copy_mode.enter')

-- Sessions (tmux sessions)
rex.bind(P .. 's', 'session.switch')
rex.bind(P .. 'w', 'session.switch')
rex.bind(P .. 'shift+4', 'session.rename') -- $
rex.bind(P .. 'shift+9', 'session.previous') -- (
rex.bind(P .. 'shift+0', 'session.next') -- )
rex.bind(P .. 'shift+[', 'session.previous') -- {
rex.bind(P .. 'shift+]', 'session.next') -- }
rex.bind(P .. 'shift+s', 'session.new')

-- Agents: the Activity sidebar lists every program that reports its status.
rex.bind(P .. 'a', 'client.sidebar.activity.toggle')
rex.bind(P .. 'shift+a', 'pane.view_activity')

-- Resize mode: ctrl+b r, then hjkl (shift for bigger steps), escape to leave.
rex.mode('resize', { exclusive = true })
rex.bind(P .. 'r', 'client.mode.enter', { name = 'resize' })
for key, dir in pairs { h = 'left', j = 'down', k = 'up', l = 'right' } do
  rex.bind('resize/' .. key, 'pane.resize', { direction = dir })
  rex.bind('resize/shift+' .. key, 'pane.resize', { direction = dir, amount = 15 })
end
rex.bind('resize/=', 'pane.balance')
rex.bind('resize/escape', 'client.mode.exit')
rex.bind('resize/enter', 'client.mode.exit')

-- ctrl+hjkl without the prefix: move between panes, and between nvim splits.
--
-- When nvim is in the foreground the key goes to nvim. Its ctrl+hjkl maps
-- (lua/custom/plugins/vim-tmux-navigator.lua) run `rex focus` once nvim has no
-- split left in that direction. Anywhere else this moves focus. When there's
-- no pane in that direction the key passes through, so ctrl+l still clears
-- the screen.
local TERMINAL = 'com.superlogical.terminal'
local VIMS = { nvim = true, vim = true, vi = true, view = true }

local function navigate(dir)
  return function(ctx)
    if ctx.block_id then
      local proc = rex.block.call(TERMINAL, 'process', { block_id = ctx.block_id })
      local fg = proc and proc.foreground
      if fg and (VIMS[fg.argv0] or VIMS[fg.name]) then
        return false
      end
    end
    local before = rex.session.view {}
    local after = rex.session.focus_direction { direction = dir }
    if not (before and after) or after.revision == before.revision then
      return false
    end
    return true
  end
end

rex.bind('ctrl+h', navigate 'left')
rex.bind('ctrl+j', navigate 'down')
rex.bind('ctrl+k', navigate 'up')
rex.bind('ctrl+l', navigate 'right')

-- Machine-specific additions (the box's loop resume rules, etc.) go in
-- ~/.config/rex/local.lua on that machine, outside the dotfiles.
local ok, err = pcall(dofile, os.getenv('HOME') .. '/.config/rex/local.lua')
if not ok and not tostring(err):lower():match('no such file') then error(err) end
