-- <c-hjkl> moves between nvim splits and, once there is no split left that way,
-- out into the surrounding multiplexer.
--
-- vim-tmux-navigator only covers the tmux half of that. With $TMUX unset it
-- falls back to a plain wincmd and stops dead at the edge. Rex blocks set
-- $REX_BLOCK, and ~/.config/rex/init.lua passes ctrl+hjkl through to nvim, so at
-- the edge this runs `rex focus` to move to the neighbouring block.

local directions = {
  h = { wincmd = 'h', tmux = 'TmuxNavigateLeft', rex = 'left' },
  j = { wincmd = 'j', tmux = 'TmuxNavigateDown', rex = 'down' },
  k = { wincmd = 'k', tmux = 'TmuxNavigateUp', rex = 'up' },
  l = { wincmd = 'l', tmux = 'TmuxNavigateRight', rex = 'right' },
}

local function navigate(key)
  local dir = directions[key]

  return function()
    if vim.env.TMUX then
      vim.cmd(dir.tmux)
      return
    end

    -- wincmd is silent when there is nothing that way, so compare the window
    -- before and after to find out whether we are at the edge.
    local before = vim.api.nvim_get_current_win()
    vim.cmd.wincmd(dir.wincmd)
    if vim.api.nvim_get_current_win() ~= before then
      return
    end

    if vim.env.REX_BLOCK then
      vim.system { 'rex', 'focus', dir.rex }
    end
  end
end

return {
  'christoomey/vim-tmux-navigator',
  -- Without this the plugin defines its own <c-hjkl> mappings on load, and
  -- since lazy loads it *from* the first keypress, those land on top of the
  -- ones below before the key is replayed. Only the commands are wanted here.
  init = function()
    vim.g.tmux_navigator_no_mappings = 1
  end,
  cmd = {
    'TmuxNavigateLeft',
    'TmuxNavigateDown',
    'TmuxNavigateUp',
    'TmuxNavigateRight',
    'TmuxNavigatePrevious',
    'TmuxNavigatorProcessList',
  },
  keys = {
    { '<c-h>', navigate 'h', desc = 'Go to the left window or pane' },
    { '<c-j>', navigate 'j', desc = 'Go to the lower window or pane' },
    { '<c-k>', navigate 'k', desc = 'Go to the upper window or pane' },
    { '<c-l>', navigate 'l', desc = 'Go to the right window or pane' },
    { '<c-\\>', '<cmd><C-U>TmuxNavigatePrevious<cr>' },
  },
}
