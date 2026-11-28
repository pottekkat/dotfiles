-- Window accent line with Catppuccin Mocha colors
-- local accentCanvas = nil
-- local accentHeight = 3

-- Catppuccin Mocha accent colors
-- local catppuccinColors = {
-- 	{ name = "Mauve", color = { red = 0xcb / 255, green = 0xa6 / 255, blue = 0xf7 / 255, alpha = 1.0 } },
-- 	{ name = "Blue", color = { red = 0x89 / 255, green = 0xb4 / 255, blue = 0xfa / 255, alpha = 1.0 } },
-- 	{ name = "Sapphire", color = { red = 0x74 / 255, green = 0xc7 / 255, blue = 0xec / 255, alpha = 1.0 } },
-- 	{ name = "Lavender", color = { red = 0xb4 / 255, green = 0xbe / 255, blue = 0xfe / 255, alpha = 1.0 } },
-- 	{ name = "Teal", color = { red = 0x94 / 255, green = 0xe2 / 255, blue = 0xd5 / 255, alpha = 1.0 } },
-- }

-- local currentColorIndex = 1
-- local accentColor = catppuccinColors[currentColorIndex].color

-- -- Draw accent line on focused window
-- local function drawAccentLine()
-- 	if accentCanvas then
-- 		accentCanvas:delete()
-- 		accentCanvas = nil
-- 	end

-- 	local win = hs.window.focusedWindow()
-- 	if not win then
-- 		return
-- 	end

-- 	local frame = win:frame()
-- 	local lineWidth = frame.w / 4
-- 	local lineX = frame.x + (frame.w / 2) - (lineWidth / 2)
-- 	local canvasY = frame.y - accentHeight

-- 	accentCanvas = hs.canvas.new({
-- 		x = lineX,
-- 		y = canvasY,
-- 		w = lineWidth,
-- 		h = accentHeight,
-- 	})

-- 	accentCanvas:appendElements({
-- 		type = "rectangle",
-- 		action = "fill",
-- 		fillColor = accentColor,
-- 		frame = { x = 0, y = 0, w = lineWidth, h = accentHeight },
-- 	})

-- 	accentCanvas:level(hs.canvas.windowLevels.floating)
-- 	accentCanvas:show()
-- end

-- Window filter for focus tracking
-- local windowFilter = hs.window.filter.new()
-- windowFilter:subscribe("windowFocused", drawAccentLine)

-- -- Hide accent line when window starts moving
-- windowFilter:subscribe("windowMoved", function()
-- 	if accentCanvas then
-- 		accentCanvas:delete()
-- 		accentCanvas = nil
-- 	end
-- 	-- Redraw after a short delay when move is complete
-- 	hs.timer.doAfter(0.1, drawAccentLine)
-- end)

-- windowFilter:subscribe("windowUnfocused", function()
-- 	if accentCanvas then
-- 		accentCanvas:delete()
-- 		accentCanvas = nil
-- 	end
-- end)

-- Cycle through Catppuccin colors
-- local function cycleAccentColor()
-- 	currentColorIndex = currentColorIndex + 1
-- 	if currentColorIndex > #catppuccinColors then
-- 		currentColorIndex = 1
-- 	end
-- 	accentColor = catppuccinColors[currentColorIndex].color
-- 	drawAccentLine()
-- 	hs.alert.show("Accent: " .. catppuccinColors[currentColorIndex].name)
-- end

-- Hotkeys
-- hs.hotkey.bind({ "cmd", "alt", "ctrl" }, "A", cycleAccentColor)
-- hs.hotkey.bind({ "cmd", "alt", "ctrl" }, "F", hs.hints.windowHints)

-- Command-line access: `hs -c 'return 1+1'`. Without this the `hs` binary
-- errors with "can't access Hammerspoon message port", which makes anything
-- here untestable from a shell.
require("hs.ipc")

-- Auto-reload configuration
local function reloadConfig(files)
	for _, file in pairs(files) do
		if file:sub(-4) == ".lua" then
			hs.reload()
			return
		end
	end
end

-- Watch both the config directory and wherever its files really live.
--
-- This config is stowed, so `~/.hammerspoon/init.lua` is a symlink into the
-- dotfiles repo. FSEvents reports changes against the *real* path, so a
-- watcher on `~/.hammerspoon/` alone never fires for an edit made through the
-- repo -- which is where the files now are, and so where they get edited.
-- Auto-reload would look fine and silently never happen.
--
-- Keep the plain directory watcher too: it still catches anything dropped in
-- here directly, and it is the only one that works if the config is ever
-- un-stowed back to real files.
-- Keyed by directory so the same path is never watched twice. The watcher
-- itself is userdata and rejects arbitrary fields, so the path is kept beside
-- it rather than on it.
watchers = watchers or {}
local function watch(dir)
  for _, entry in ipairs(watchers) do
    if entry.dir == dir then
      return
    end
  end
  local w = hs.pathwatcher.new(dir, reloadConfig)
  w:start()
  table.insert(watchers, { dir = dir, watcher = w })
end

local configDir = os.getenv("HOME") .. "/.hammerspoon/"
watch(configDir)

local real = hs.fs.pathToAbsolute(configDir .. "init.lua")
if real then
  local realDir = real:match("^(.*)/[^/]+$")
  if realDir and realDir .. "/" ~= configDir then
    watch(realDir .. "/")
  end
end

-- Window hints configuration
-- hs.hints.style = "vimperator"
-- hs.hints.fontSize = 13
-- hs.hints.showTitleThresh = 0

-- Caffeine Spoon
hs.loadSpoon("Caffeine")
spoon.Caffeine:start()
spoon.Caffeine:bindHotkeys({ toggle = { { "cmd", "alt", "ctrl" }, "C" } })

-- herdr agents in the menu bar (box + local), fed by a pushed JSON stream.
herdr = require("herdr")
herdr.start()

-- Reload discards the Lua state without terminating anything it started, so
-- the previous state's `hs.task` objects vanish while their processes keep
-- running -- an orphaned ssh holding a connection and polling the box once a
-- second, with nothing left to read it or stop it. Every reload left another
-- one behind. This is the only hook that runs first.
hs.shutdownCallback = function()
  if herdr and herdr.stop then
    pcall(herdr.stop)
  end
end

-- Initialize
-- drawAccentLine()
hs.alert.show("Hammerspoon loaded")

