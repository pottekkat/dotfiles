-- herdr agents in the menu bar.
--
-- Reads `herdr-agent-stream` over SSH: one complete JSON snapshot per line,
-- pushed when agent state actually changes and on a 15s heartbeat. The stream
-- does its own deduping, so anything arriving here is worth drawing.
--
-- Nothing polls. The 15s heartbeat doubles as the liveness check -- if two
-- heartbeats are missed the connection is treated as dead and rebuilt with
-- backoff, which is what makes this survive laptop sleep.
--
-- The menu bar title uses one family of circles varying only in fill, drawn in
-- the same font AppKit gives every other status item, so it sits on the shared
-- baseline. Menu rows use the AppKit status dots, which are the native
-- vocabulary in a dropdown and track the system accent and dark mode for free.

local M = {}

--------------------------------------------------------------------------------
-- Configuration
--------------------------------------------------------------------------------

local SSH = "/usr/bin/ssh"
local REMOTE_SCRIPT = ".local/bin/herdr-agent-stream"
local LOCAL_SCRIPT = os.getenv("HOME") .. "/.local/bin/herdr-agent-stream"

-- Sources render top to bottom in the dropdown. `ssh` nil means run locally.
local SOURCES = {
  { key = "box", label = "box", ssh = "box", session = "box" },
  { key = "local", label = "this Mac", ssh = nil, session = "default" },
}

local HEARTBEAT = 15 -- must match the stream script
local STALE_AFTER = HEARTBEAT * 2 + 5 -- two missed beats plus slack
local BACKOFF_MIN, BACKOFF_MAX = 2, 60

-- The supervisor tick. Deliberately much shorter than HEARTBEAT: detecting a
-- missed heartbeat still takes STALE_AFTER, but noticing that a source is dead
-- with no retry scheduled should be quick, and that check is two comparisons.
local SUPERVISE = 5

-- Swap is the number that actually predicts a wedged box. This one has died
-- twice by filling swap while MemAvailable still looked survivable, so warn on
-- swap first and memory second.
local SWAP_WARN_PCT = 50
local MEM_WARN_MB = 600

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local bar -- hs.menubar
local sources = {} -- key -> { agents, box, workspaces, connected, lastLine, task, backoff, buf, err }
local prevStatus = {} -- "sourcekey/pane" -> last seen status, for notifications
local watchdog -- hs.timer
local waker -- hs.caffeinate.watcher

-- Forward declaration. Declared up here rather than beside its definition
-- because the menu builder retries a dead source on open, and that runs long
-- before the stream section is reached.
local startStream

-- One family of circles, varying only in fill, read as a gauge and -- more
-- importantly -- share vertical metrics. Mixed glyphs do not: ✳ (herdr's own
-- idle marker) is an asterisk form, and asterisks are drawn raised toward the
-- cap height rather than centred, so it visibly floats above its neighbours in
-- a menu bar row. ▲ has the opposite problem, sitting on the baseline. The
-- Geometric Shapes block is centred on the math axis, which is where AppKit
-- centres a template image, so these land on the same line as every other item
-- up there.
local STATUS = {
  blocked = { glyph = "●", color = "systemRedColor", image = "NSStatusUnavailable", label = "needs input", rank = 0 },
  working = { glyph = "◐", color = "systemYellowColor", image = "NSStatusPartiallyAvailable", label = "working", rank = 1 },
  done = { glyph = "◎", color = "systemGreenColor", image = "NSStatusAvailable", label = "done", rank = 2 },
  idle = { glyph = "○", color = "secondaryLabelColor", image = "NSStatusNone", label = "idle", rank = 3 },
  unknown = { glyph = "·", color = "tertiaryLabelColor", image = "NSStatusNone", label = "unknown", rank = 4 },
}

local function meta(status)
  return STATUS[status] or STATUS.unknown
end

local function sysColor(name)
  return { list = "System", name = name }
end

--------------------------------------------------------------------------------
-- Formatting helpers
--------------------------------------------------------------------------------

local function humanDuration(seconds)
  if not seconds then
    return "?"
  end
  local d = math.floor(seconds / 86400)
  local h = math.floor((seconds % 86400) / 3600)
  local m = math.floor((seconds % 3600) / 60)
  if d > 0 then
    return string.format("%dd %dh", d, h)
  elseif h > 0 then
    return string.format("%dh %dm", h, m)
  end
  return string.format("%dm", m)
end

-- Long worktree paths are all prefix. The last two segments are the part that
-- identifies the checkout, and that is what fits in a menu.
local function shortPath(p)
  if not p or p == "" then
    return ""
  end
  p = p:gsub("^" .. (os.getenv("HOME") or "/nonexistent"), "~")
  local parts = {}
  for seg in p:gmatch("[^/]+") do
    parts[#parts + 1] = seg
  end
  if #parts <= 2 then
    return p
  end
  return ".../" .. parts[#parts - 1] .. "/" .. parts[#parts]
end

-- An unnamed agent inherits its Claude-generated terminal title, which runs to
-- a full sentence. Left unbounded those rows set the width of the whole menu.
local function clip(s, n)
  s = s or "?"
  -- Measured in characters, not bytes, so a multi-byte glyph never gets cut in
  -- half and turned into mojibake.
  if utf8 and utf8.len and (utf8.len(s) or 0) > n then
    return s:sub(1, utf8.offset(s, n - 1) - 1) .. "…"
  elseif #s > n then
    return s:sub(1, n - 1) .. "…"
  end
  return s
end

local function counts(agents)
  local c = { working = 0, blocked = 0, done = 0, idle = 0, unknown = 0 }
  for _, a in ipairs(agents or {}) do
    local k = STATUS[a.status] and a.status or "unknown"
    c[k] = c[k] + 1
  end
  return c
end

--------------------------------------------------------------------------------
-- Menu bar title
--------------------------------------------------------------------------------

local function title()
  local total = { working = 0, blocked = 0, done = 0, idle = 0, unknown = 0 }
  local anyConnected, anyConfigured = false, false

  for _, src in ipairs(SOURCES) do
    local s = sources[src.key]
    if s then
      anyConfigured = true
      if s.connected then
        anyConnected = true
        local c = counts(s.agents)
        for k, v in pairs(c) do
          total[k] = total[k] + v
        end
      end
    end
  end

  -- The menu bar is monochrome by convention -- every other item up there is a
  -- white template glyph, and a yellow blob breaks the row. The status colors
  -- live in the dropdown, where AppKit uses them natively. Here the glyph
  -- alone carries the meaning, in labelColor so it inverts correctly on a
  -- light menu bar.
  -- AppKit draws an NSStatusItem's title in NSFont.menuBarFont, which is the
  -- system UI font at 13pt -- exposed here as defaultFonts.menuBar. Naming a
  -- concrete face like SFPro-Regular instead looks identical but carries
  -- different metrics, and the item then sits a pixel or two off the baseline
  -- its neighbours share. Ask for the same font AppKit uses and the alignment
  -- comes out right by construction.
  local t = hs.styledtext.new("")
  local function add(str)
    t = t .. hs.styledtext.new(str, {
      color = sysColor("labelColor"),
      font = hs.styledtext.defaultFonts.menuBar,
    })
  end

  if not anyConfigured or not anyConnected then
    -- Dimmed hollow circle: present but not reporting. Deliberately not an
    -- error glyph -- a sleeping laptop is the common case, not a fault.
    add("◌")
    return t
  end

  -- Ordered by urgency, and zero-count groups are omitted so the common
  -- all-idle case stays a single quiet glyph instead of a row of zeroes.
  local shown = false
  for _, k in ipairs({ "blocked", "working", "done" }) do
    if total[k] > 0 then
      local m = meta(k)
      add((shown and "  " or "") .. m.glyph .. tostring(total[k]))
      shown = true
    end
  end
  -- idle and unknown last, and only when non-zero, so the counts always sum to
  -- the number of agents in the dropdown.
  for _, k in ipairs({ "idle", "unknown" }) do
    if total[k] > 0 then
      local m = meta(k)
      add((shown and "  " or "") .. m.glyph .. tostring(total[k]))
      shown = true
    end
  end
  if not shown then
    add("○0")
  end
  return t
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

local function run(args, done)
  local t = hs.task.new(SSH, function(code, out, err)
    if done then
      done(code, out, err)
    end
  end, args)
  if t then
    t:start()
  end
  return t
end

local function focusAgent(src, agent)
  if not src.ssh then
    hs.execute(string.format("herdr --session %s agent focus %s", src.session, agent.pane), true)
  else
    run({ src.ssh, string.format("herdr --session %s agent focus %s", src.session, agent.pane) })
  end
  -- Focusing a pane is only half the intent: the terminal showing that session
  -- still has to come forward.
  local term = hs.application.find("Ghostty") or hs.application.find("kitty")
  if term then
    term:activate()
  end
end

local function copy(text)
  hs.pasteboard.setContents(text)
  hs.alert.show("copied", 0.5)
end

--------------------------------------------------------------------------------
-- Menu
--------------------------------------------------------------------------------

local function agentRows(src, s)
  local rows = {}
  local byWorkspace, order = {}, {}
  for _, a in ipairs(s.agents or {}) do
    local w = a.workspace or "?"
    if not byWorkspace[w] then
      byWorkspace[w] = {}
      order[#order + 1] = w
    end
    table.insert(byWorkspace[w], a)
  end

  for _, w in ipairs(order) do
    local label = (s.workspaces and s.workspaces[w]) or w
    -- Only annotate when the workspace has a real name; otherwise "w2 (w2)".
    local heading = (label ~= w) and string.format("%s  ·  %s", label, w) or w
    rows[#rows + 1] = { title = hs.styledtext.new(heading, {
      color = sysColor("tertiaryLabelColor"),
      font = { name = "SFPro-Semibold", size = 11 },
    }), disabled = true }

    for _, a in ipairs(byWorkspace[w]) do
      local m = meta(a.status)
      local name = hs.styledtext.new("  " .. clip(a.name or a.pane, 38), {
        color = sysColor("labelColor"),
        font = { name = "SFPro-Regular", size = 13 },
      })
      local tail = hs.styledtext.new(string.format("   %s · %s", m.label, shortPath(a.cwd)), {
        color = sysColor("secondaryLabelColor"),
        font = { name = "SFPro-Regular", size = 11 },
      })
      rows[#rows + 1] = {
        title = name .. tail,
        image = hs.image.imageFromName(m.image),
        fn = function(mods)
          if mods and (mods.alt or mods.cmd) then
            copy(a.cwd or a.pane or "")
          else
            focusAgent(src, a)
          end
        end,
      }
    end
  end

  if #rows == 0 then
    rows[#rows + 1] = { title = "  no agents", disabled = true }
  end
  return rows
end

local function vitalRows(s)
  local b = s.box or {}
  local rows = {}
  if not b.mem_total_mb then
    return rows
  end

  local memUsed = b.mem_total_mb - (b.mem_avail_mb or 0)
  local swapPct = (b.swap_total_mb or 0) > 0 and math.floor(100 * (b.swap_used_mb or 0) / b.swap_total_mb) or 0
  local memLow = (b.mem_avail_mb or 0) < MEM_WARN_MB
  -- See the stream script: macOS swaps by design, so only Linux swap is a
  -- symptom worth colouring.
  local swapHigh = not b.darwin and swapPct >= SWAP_WARN_PCT
  local loadHigh = (b.load1 or 0) > (b.cpus or 1) * 2

  -- One line, not four. With two sources the menu already runs past the bottom
  -- of the screen and macOS starts scrolling it, which buries the actions --
  -- and vitals are a glance, not a table, so they do not deserve four rows.
  --
  -- A warning is red text, nothing more. NSCaution is a full-colour yellow
  -- triangle at menu-icon size: it shouts, it is the only saturated thing in
  -- the panel, and being the only row with an image it also indents differently
  -- from its neighbours. Colour alone reads instantly and costs no layout.
  local function part(text, warn)
    return hs.styledtext.new(text, {
      color = sysColor(warn and "systemRedColor" or "tertiaryLabelColor"),
      font = { name = "Menlo-Regular", size = 11 },
    })
  end

  local line = part("  ")
    .. part(string.format("mem %.1f/%.0fG", memUsed / 1024, b.mem_total_mb / 1024), memLow)
  if (b.swap_total_mb or 0) > 0 then
    line = line .. part("  ") .. part(string.format("swap %d%%", swapPct), swapHigh)
  end
  line = line
    .. part("  ")
    .. part(string.format("load %.2f/%d", b.load1 or 0, b.cpus or 1), loadHigh)
    .. part("  ")
    .. part("up " .. humanDuration(b.uptime_s))

  rows[#rows + 1] = { title = line, disabled = true }
  return rows
end

local lastKick = 0

local function buildMenu()
  local menu = {}

  -- Opening the menu is the moment you care whether this is current, and after
  -- a long outage the backoff has stretched to a full minute -- so a source you
  -- have just fixed at the terminal still reads "disconnected" for up to 60s.
  -- Treat the click as intent and retry immediately. Throttled, because AppKit
  -- can rebuild the menu more than once per open.
  local now = os.time()
  if now - lastKick > 5 then
    for _, src in ipairs(SOURCES) do
      local s = sources[src.key]
      if s and not s.connected and not (s.task and s.task:isRunning()) then
        lastKick = now
        s.backoff = BACKOFF_MIN
        startStream(src)
      end
    end
  end

  for i, src in ipairs(SOURCES) do
    local s = sources[src.key]
    if s and (s.connected or s.everConnected) then
      if i > 1 and #menu > 0 then
        menu[#menu + 1] = { title = "-" }
      end

      local c = counts(s.agents)
      local summary
      if s.connected then
        local bits = {}
        for _, k in ipairs({ "blocked", "working", "done", "idle", "unknown" }) do
          if c[k] > 0 then
            bits[#bits + 1] = string.format("%s%d", meta(k).glyph, c[k])
          end
        end
        summary = #bits > 0 and table.concat(bits, "  ") or "no agents"
      else
        summary = "disconnected"
      end

      menu[#menu + 1] = {
        title = hs.styledtext.new(src.label, { font = { name = "SFPro-Bold", size = 13 }, color = sysColor("labelColor") })
          .. hs.styledtext.new("   " .. summary, {
            font = { name = "SFPro-Regular", size = 11 },
            color = sysColor(s.connected and "secondaryLabelColor" or "systemRedColor"),
          }),
        disabled = true,
      }

      if s.connected then
        for _, r in ipairs(agentRows(src, s)) do
          menu[#menu + 1] = r
        end
        local v = vitalRows(s)
        if #v > 0 then
          menu[#menu + 1] = { title = "-" }
          for _, r in ipairs(v) do
            menu[#menu + 1] = r
          end
        end
      elseif s.err then
        menu[#menu + 1] = { title = "  " .. tostring(s.err):sub(1, 80), disabled = true }
      end
    end
  end

  if #menu == 0 then
    menu[#menu + 1] = { title = "connecting…", disabled = true }
  end

  menu[#menu + 1] = { title = "-" }
  menu[#menu + 1] = { title = "Attach to box (boxherdr)", fn = function()
    hs.task.new("/usr/bin/open", nil, { "-na", "Ghostty", "--args", "-e", os.getenv("HOME") .. "/.local/bin/boxherdr" }):start()
  end }
  menu[#menu + 1] = { title = "Reconnect all", fn = function()
    M.restart()
  end }
  return menu
end

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------

local lastTitle -- plain string of what the menu bar currently shows

-- Called on every snapshot, so roughly four times a minute per source even
-- when nothing is happening. `setMenu` takes the builder function rather than
-- a table, so the rows are only built when the menu is actually opened -- the
-- expensive half of this costs nothing until a click. The title is the only
-- part drawn eagerly, and redrawing an unchanged one is a wasted AppKit
-- layout, so compare first.
local function render()
  if not bar then
    return
  end
  local t = title()
  local plain = t:getString()
  if plain ~= lastTitle then
    bar:setTitle(t)
    lastTitle = plain
  end
  bar:setMenu(buildMenu)
end

--------------------------------------------------------------------------------
-- Notifications
--------------------------------------------------------------------------------

-- A burst cap. Reconnecting after a long sleep compares a fresh snapshot
-- against states remembered from before the gap, so a dozen agents can appear
-- to transition at once. Notification Center would stack a dozen banners for
-- one event, which is worse than useless -- past a few, the count is the
-- information.
local NOTIFY_MAX = 3

-- Both finite. `withdrawAfter = 0` means "stay until dismissed", which sounds
-- right for an agent that is genuinely waiting on you -- but the menu bar
-- already carries that state permanently, so the banner is only ever the
-- announcement. Leaving it up just makes a chore out of clearing them.
local NOTIFY_HOLD_BLOCKED = 30
local NOTIFY_HOLD_DONE = 15

-- The AppKit NSStatus* dots are 16pt images. Notification Center scales its
-- contentImage up to roughly 64pt, so those arrive visibly soft. Drawing the
-- circle into a canvas at the size it will actually be shown produces the
-- vector-crisp edge instead -- and at 4x for the Retina backing store, so it
-- stays sharp on the internal display too.
local dotCache = {}
local function dotImage(colorName)
  if dotCache[colorName] then
    return dotCache[colorName]
  end
  local px = 256
  local c = hs.canvas.new({ x = 0, y = 0, w = px, h = px })
  c[1] = {
    type = "circle",
    action = "fill",
    fillColor = sysColor(colorName),
    center = { x = px / 2, y = px / 2 },
    radius = px * 0.36,
  }
  local img = c:imageFromCanvas()
  c:delete()
  dotCache[colorName] = img
  return img
end

local function notifyTransitions(src, agents)
  -- Rebuilt from this snapshot rather than mutated in place. Panes come and go
  -- all day; keeping the old table would accumulate an entry per pane ever
  -- seen, and a recycled pane id would then fire a transition that never
  -- happened.
  local seen = {}
  local sent, suppressed = 0, 0

  for _, a in ipairs(agents or {}) do
    local id = src.key .. "/" .. (a.pane or a.name or "?")
    local was = prevStatus[id]
    seen[id] = a.status
    if was and was ~= a.status and (a.status == "blocked" or (a.status == "done" and was == "working")) then
      sent = sent + 1
      if sent > NOTIFY_MAX then
        suppressed = suppressed + 1
      end
    end
  end

  sent = 0
  for _, a in ipairs(agents or {}) do
    local id = src.key .. "/" .. (a.pane or a.name or "?")
    local was = prevStatus[id]
    if was and was ~= a.status and sent < NOTIFY_MAX then
      -- Only the two transitions that want a human: something is waiting on
      -- you, or something finished. working/idle churn is noise.
      -- The banner's app icon is always Hammerspoon's and cannot be changed.
      -- contentImage is the one slot we own, so it carries a status dot -- red
      -- for waiting, green for finished -- which tells the two kinds of banner
      -- apart from across the room, before any text is read.
      -- Clicking the banner does what you meant by looking at it: jump to that
      -- pane and bring the terminal forward, exactly like clicking its row in
      -- the dropdown. `a` is captured per iteration, so each banner carries its
      -- own agent rather than whichever one the loop ended on.
      local agent = a
      local function banner(subtitle, hold)
        sent = sent + 1
        local n = hs.notify.new(function(note)
          focusAgent(src, agent)
          note:withdraw()
        end, {
          title = "herdr · " .. clip(a.name or a.pane, 40),
          subTitle = subtitle,
          informativeText = shortPath(a.cwd),
          withdrawAfter = hold,
          -- Without this the banner is a plain alert with no affordance; the
          -- action button is what tells you it is clickable at all.
          hasActionButton = true,
          actionButtonTitle = "Go",
        })
        local img = dotImage(meta(a.status).color)
        if img then
          n:contentImage(img)
        end
        n:send()
      end

      if a.status == "blocked" then
        banner(src.label .. " needs input", NOTIFY_HOLD_BLOCKED)
      elseif a.status == "done" and was == "working" then
        banner(src.label .. " finished", NOTIFY_HOLD_DONE)
      end
    end
  end

  if suppressed > 0 then
    hs.notify.new({
      title = "herdr · " .. src.label,
      subTitle = string.format("%d more agents changed", suppressed),
      withdrawAfter = 20,
    }):send()
  end

  prevStatus = prevStatus or {}
  for id in pairs(prevStatus) do
    -- Drop only this source's stale ids; the other source's entries live in the
    -- same table and are not in `seen`.
    if id:sub(1, #src.key + 1) == src.key .. "/" and not seen[id] then
      prevStatus[id] = nil
    end
  end
  for id, st in pairs(seen) do
    prevStatus[id] = st
  end
end

--------------------------------------------------------------------------------
-- Stream plumbing
--------------------------------------------------------------------------------

local function handleLine(src, line)
  if line == "" then
    return
  end
  local ok, snap = pcall(hs.json.decode, line)
  if not ok or type(snap) ~= "table" then
    return
  end
  local s = sources[src.key]
  if snap.t == "snap" then
    s.agents = snap.agents or {}
    s.box = snap.box or {}
    s.workspaces = snap.workspaces or {}
    s.connected = true
    s.everConnected = true
    s.err = nil
    s.lastLine = os.time()
    s.backoff = BACKOFF_MIN
    notifyTransitions(src, s.agents)
    render()
  elseif snap.t == "error" or snap.t == "fatal" then
    s.err = snap.msg
    render()
  end
end

startStream = function(src)
  local s = sources[src.key]
  if s.task and s.task:isRunning() then
    return
  end
  s.buf = ""

  local launch, args
  if src.ssh then
    launch = SSH
    args = {
      "-o", "BatchMode=yes",
      "-o", "ServerAliveInterval=10",
      "-o", "ServerAliveCountMax=3",
      "-o", "ConnectTimeout=10",
      src.ssh,
      REMOTE_SCRIPT .. " " .. src.session,
    }
  else
    -- No local herdr socket means no local session. Not an error, just absent.
    local f = io.open(LOCAL_SCRIPT, "r")
    if not f then
      s.absent = true
      return
    end
    f:close()
    s.absent = false
    launch = LOCAL_SCRIPT
    args = { src.session }
  end

  s.task = hs.task.new(launch, function(code, _, err)
    s.connected = false
    if code ~= 0 and err and err ~= "" then
      s.err = err:gsub("%s+$", ""):sub(1, 200)
    end
    render()
    -- Backoff, doubling per failure. A sleeping laptop produces a burst of
    -- these, and hammering ssh on wake is how you end up rate limited.
    local wait = s.backoff or BACKOFF_MIN
    s.backoff = math.min(wait * 2, BACKOFF_MAX)
    -- Flagged so the supervisor can tell "dead, retry already scheduled" from
    -- "dead, nobody is coming". Without the flag it cannot, and it would
    -- either double-start streams or leave them dead to avoid that.
    s.retrying = true
    hs.timer.doAfter(wait, function()
      s.retrying = false
      startStream(src)
    end)
  end, function(_, stdout, stderr)
    if stderr and stderr ~= "" then
      s.err = stderr:gsub("%s+$", ""):sub(1, 200)
    end
    if stdout and stdout ~= "" then
      s.buf = s.buf .. stdout
      -- A snapshot is a few KB. Anything past this is not our protocol -- a
      -- login banner, a shell spewing, a wedged remote -- and concatenating it
      -- forever is how a menu bar item quietly eats a gigabyte. Drop it.
      if #s.buf > 1024 * 1024 then
        s.buf = ""
      end
      -- hs.task hands over arbitrary chunks, not lines, so a snapshot can
      -- arrive split across two callbacks. Buffer until a newline.
      while true do
        local nl = s.buf:find("\n")
        if not nl then
          break
        end
        local line = s.buf:sub(1, nl - 1)
        s.buf = s.buf:sub(nl + 1)
        handleLine(src, line)
      end
    end
    return true
  end, args)

  if s.task then
    s.task:start()
  end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

function M.start()
  M.stop()
  for _, src in ipairs(SOURCES) do
    sources[src.key] = { agents = {}, box = {}, workspaces = {}, connected = false, backoff = BACKOFF_MIN, buf = "" }
  end

  bar = hs.menubar.new()
  render()

  for _, src in ipairs(SOURCES) do
    startStream(src)
  end

  -- The stream can stay open while delivering nothing -- a half-dead SSH link
  -- after sleep looks exactly like a quiet box. Missing heartbeats is the only
  -- reliable signal, so check for them rather than trusting the task state.
  watchdog = hs.timer.doEvery(SUPERVISE, function()
    local now = os.time()
    for _, src in ipairs(SOURCES) do
      local s = sources[src.key]
      if s and not s.absent then
        -- 1. A half-open link looks exactly like a quiet box: the task is still
        -- running and delivering nothing. Missed heartbeats are the only
        -- reliable signal, so check for them rather than trusting task state.
        if s.connected and s.lastLine and now - s.lastLine > STALE_AFTER then
          s.connected = false
          s.err = "no heartbeat"
          if s.task then
            s.task:terminate()
          end
          render()
        end

        -- 2. Dead with nobody coming. The exit callback used to be the only
        -- thing that ever scheduled a retry, so anything that swallowed it --
        -- a terminate() that never reaps, a config reload landing between the
        -- exit and its callback, a task that was never started because the
        -- script was briefly missing -- left the source dead until a human
        -- clicked Reconnect. That was the "needs reconnecting again" bug.
        -- Supervise the invariant instead of trusting one code path to hold
        -- it: not connected, no task running, no retry pending means start.
        if not s.connected and not s.retrying and not (s.task and s.task:isRunning()) then
          startStream(src)
        end
      end
    end
  end)

  -- Sleep is the other half of the same bug. On wake the SSH socket is
  -- half-open, and waiting for STALE_AFTER and then a grown backoff can leave
  -- the menu bar stale for over a minute -- long enough to look broken and be
  -- clicked. The OS knows the moment it happens, so take the hint and rebuild
  -- immediately with the backoff reset.
  waker = hs.caffeinate.watcher.new(function(event)
    local w = hs.caffeinate.watcher
    if event == w.systemDidWake or event == w.screensDidUnlock or event == w.sessionDidBecomeActive then
      M.restart()
    end
  end)
  waker:start()

  return M
end

function M.stop()
  if watchdog then
    watchdog:stop()
    watchdog = nil
  end
  if waker then
    waker:stop()
    waker = nil
  end
  for _, s in pairs(sources) do
    if s.task then
      s.task:terminate()
    end
  end
  sources = {}
  if bar then
    bar:delete()
    bar = nil
  end
  return M
end

function M.restart()
  for _, src in ipairs(SOURCES) do
    local s = sources[src.key]
    if s then
      s.backoff = BACKOFF_MIN
      if s.task then
        s.task:terminate()
      end
      startStream(src)
    end
  end
  return M
end

-- Exposed for testing from `hs -c`.
function M._state()
  local out = {}
  for k, s in pairs(sources) do
    out[k] = { connected = s.connected, agents = #(s.agents or {}), err = s.err, box = s.box }
  end
  return out
end

-- Raw table, so a test can age `lastLine` and drive the watchdog without
-- waiting for a real half-open SSH link.
function M._raw()
  return sources
end

-- The notification memory, so a test can prove it is pruned rather than
-- growing an entry for every pane ever seen.
function M._prevStatus()
  return prevStatus
end

-- The menubar item itself, so a test can popupMenu() it and screenshot the
-- dropdown rather than trusting that the row tables would have rendered.
function M._bar()
  return bar
end

M._handleLine = handleLine
M._title = title
M._buildMenu = buildMenu
M._sources = SOURCES

return M
