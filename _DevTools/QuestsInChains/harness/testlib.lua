-- harness/testlib.lua: what a test file sees. Interaction helpers that act like a player (click,
-- type, wheel, hover, drag, slash commands, ESC, key bindings), helpers that read the screen
-- (visibleText, findText, findButton, tooltip, chat), game-state helpers (level, zone, quests),
-- assertions, and the test registry the runner uses.
--
-- A test file runs in its own environment: its globals do not leak into the addons' _G, and it
-- reads everything of _G through it.
local H = ...
local S = H.S
local rawget = rawget
local floor = math.floor
local traceback = debug.traceback
local clock = os.clock
local builtinType = type

-- ---------------------------------------------------------------- errors
-- a failure the harness detects (an error in a script handler, a click that cannot happen): the
-- message already carries the traceback that matters
local function Fail(msg, level)
    error({ harness = true, msg = msg }, (level or 1) + 1)
end
H.Fail = Fail

-- raise the first error reported by a script handler since the last check
function H.CheckErrors()
    local errs = H.errors
    if #errs == 0 then return end
    H.errors = {}
    local msg = errs[1]
    if #errs > 1 then msg = msg .. "\n(and " .. (#errs - 1) .. " more error(s) in script handlers)" end
    error({ harness = true, msg = "error in a script handler or addon file:\n" .. msg }, 0)
end

-- the end of a player action: layout events, then any error it caused
local function Done()
    H.Flush()
    H.CheckErrors()
end
H.Done = Done

local function Widget(obj, what)
    if not H.IsWidget(obj) then Fail(what .. ": expected a widget, got " .. tostring(obj), 3) end
    return S[obj]
end

-- ---------------------------------------------------------------- mouse
-- the frame the mouse is over gets OnEnter (and the previous one OnLeave)
function H.Hover(f)
    Widget(f, "hover")
    if not H.IsVisible(f) then Fail("hover: " .. H.Describe(f) .. " is not visible", 2) end
    local l, b, r, t = H.VisibleRect(f, true)
    if l then H.cursor.x, H.cursor.y = (l + r) / 2, (b + t) / 2 end
    if H.hovered ~= f then
        local old = H.hovered
        H.hovered = f
        if old then H.CallScript(old, "OnLeave", true) end
        H.CallScript(f, "OnEnter", true)
    end
    Done()
end

function H.Leave()
    local old = H.hovered
    H.hovered = nil
    if old then H.CallScript(old, "OnLeave", true) end
    Done()
end

local function IsButton(s) return s.type == "Button" or s.type == "CheckButton" end

-- a player's click: the button must be visible, have a visible part that is not clipped away
-- by a scroll frame, and be the topmost mouse-enabled frame at that point (else the click would
-- land elsewhere); then OnEnter, OnMouseDown, OnMouseUp, and for buttons registered for the click
-- PreClick / OnClick / PostClick (a CheckButton toggles first). opts.force skips the checks.
function H.Click(f, button, opts)
    if builtinType(button) == "table" then opts, button = button, nil end
    opts = opts or {}
    button = button or "LeftButton"
    local s = Widget(f, "click")
    if not H.IsVisible(f) then Fail("click: " .. H.Describe(f) .. " is not visible", 2) end
    if not opts.force then
        local l, b, r, t = H.VisibleRect(f, true)
        if not l then
            Fail("click: " .. H.Describe(f) .. " has no visible part to click (no size, off screen, clipped by a scroll frame or hit rect insets)", 2)
        end
        local cx, cy = (l + r) / 2, (b + t) / 2
        local top = H.FrameAt(cx, cy, "mouse")
        if top ~= f then
            Fail("click: the mouse over " .. H.Describe(f) .. " would hit " .. (top and H.Describe(top) or "nothing (it does not take the mouse)") .. " instead", 2)
        end
        H.cursor.x, H.cursor.y = cx, cy
    end
    if IsButton(s) and s.disabled then
        if opts.allowDisabled then return end
        Fail("click: " .. H.Describe(f) .. " is disabled", 2)
    end
    if H.hovered ~= f then
        local old = H.hovered
        H.hovered = f
        if old then H.CallScript(old, "OnLeave", true) end
        H.CallScript(f, "OnEnter", true)
    end
    H.CallScript(f, "OnMouseDown", button)
    H.CallScript(f, "OnMouseUp", button)
    if IsButton(s) and s.clicks and (s.clicks[button .. "Up"] or s.clicks.AnyUp) then
        if s.type == "CheckButton" then s.checked = not s.checked end
        H.CallScript(f, "PreClick", button, false)
        H.CallScript(f, "OnClick", button, false)
        H.CallScript(f, "PostClick", button, false)
    end
    Done()
end

-- the mouse wheel over a frame: the topmost wheel-enabled frame under its visible centre gets it
-- (delta 1 = up, -1 = down); returns that frame
function H.Wheel(f, delta, opts)
    opts = opts or {}
    Widget(f, "wheel")
    if not H.IsVisible(f) then Fail("wheel: " .. H.Describe(f) .. " is not visible", 2) end
    local l, b, r, t = H.VisibleRect(f)
    if not l then Fail("wheel: " .. H.Describe(f) .. " has no visible part", 2) end
    local cx, cy = (l + r) / 2, (b + t) / 2
    H.cursor.x, H.cursor.y = cx, cy
    local target = H.FrameAt(cx, cy, "wheel")
    if not target then Fail("wheel: no frame takes the mouse wheel over " .. H.Describe(f), 2) end
    H.CallScript(target, "OnMouseWheel", delta or -1)
    Done()
    return target
end

-- press the left button on a frame, move the mouse by (dx, dy) screen units (y up) in `steps`
-- frames, release: OnMouseDown, OnDragStart (when registered for drag), StartMoving/StartSizing
-- follow the cursor, OnUpdate runs each frame, OnDragStop, OnMouseUp
function H.Drag(f, dx, dy, opts)
    opts = opts or {}
    local s = Widget(f, "drag")
    if not H.IsVisible(f) then Fail("drag: " .. H.Describe(f) .. " is not visible", 2) end
    local l, b, r, t = H.VisibleRect(f, true)
    if not l then Fail("drag: " .. H.Describe(f) .. " has no visible part", 2) end
    local x0, y0 = (l + r) / 2, (b + t) / 2
    if opts.at then x0, y0 = opts.at[1], opts.at[2] end -- (a screen point on the frame, e.g. empty space)
    if not opts.force then
        local top = H.FrameAt(x0, y0, "mouse")
        if top ~= f then Fail("drag: the mouse over " .. H.Describe(f) .. " would hit " .. (top and H.Describe(top) or "nothing") .. " instead", 2) end
    end
    H.cursor.x, H.cursor.y = x0, y0
    if H.hovered ~= f then
        local old = H.hovered
        H.hovered = f
        if old then H.CallScript(old, "OnLeave", true) end
        H.CallScript(f, "OnEnter", true)
    end
    H.CallScript(f, "OnMouseDown", "LeftButton")
    local dragging = s.drag and (s.drag.LeftButton or s.drag.LeftButtonDown or s.drag.LeftButtonUp)
    local steps = opts.steps or 5
    -- (OnDragStart at the press point, so StartMoving/StartSizing see the whole movement)
    if dragging then H.CallScript(f, "OnDragStart", "LeftButton") H.CheckErrors() end
    for i = 1, steps do
        H.cursor.x, H.cursor.y = x0 + dx * i / steps, y0 + dy * i / steps
        H.ApplyCursorMove()
        H.Tick()
        H.CheckErrors()
    end
    if dragging then H.CallScript(f, "OnDragStop") end
    H.CallScript(f, "OnMouseUp", "LeftButton")
    Done()
end

-- StartMoving / StartSizing follow the cursor (the corner opposite the sizing point stays put)
function H.ApplyCursorMove()
    local m = H.moving
    if m and m.frame then
        local f = m.frame
        if not m.l then
            local l, _, _, t = H.Rect(f)
            m.l, m.t, m.cx, m.cy = l or 0, t or 0, H.cursor.x, H.cursor.y
        end
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", H.UIParent, "BOTTOMLEFT", m.l + H.cursor.x - m.cx, m.t + H.cursor.y - m.cy)
    end
    local z = H.sizing
    if z and z.frame then
        local f = z.frame
        if not z.w then
            local l, b, r, t = H.Rect(f)
            z.l, z.b, z.r, z.t = l or 0, b or 0, r or 0, t or 0
            z.w, z.h, z.cx, z.cy = (r or 0) - (l or 0), (t or 0) - (b or 0), H.cursor.x, H.cursor.y
        end
        local dx, dy = H.cursor.x - z.cx, H.cursor.y - z.cy
        local p = z.point
        local w, h = z.w, z.h
        if p:find("RIGHT") then w = w + dx elseif p:find("LEFT") then w = w - dx end
        if p:find("BOTTOM") then h = h - dy elseif p:find("TOP") then h = h + dy end
        local minW, minH = f:GetMinResize()
        local maxW, maxH = f:GetMaxResize()
        if w < minW then w = minW end
        if h < minH then h = minH end
        if maxW > 0 and w > maxW then w = maxW end
        if maxH > 0 and h > maxH then h = maxH end
        f:ClearAllPoints()
        local fx = p:find("LEFT") and "RIGHT" or "LEFT"
        local fy = p:find("TOP") and "BOTTOM" or "TOP"
        f:SetPoint(fy .. fx, H.UIParent, "BOTTOMLEFT", fx == "LEFT" and z.l or z.r, fy == "TOP" and z.t or z.b)
        f:SetWidth(w)
        f:SetHeight(h)
    end
end

-- ---------------------------------------------------------------- keyboard
-- type text into an edit box, one character at a time (OnTextChanged with userInput = true, then
-- OnChar); the box gets the focus first
function H.Type(eb, text, opts)
    opts = opts or {}
    local s = Widget(eb, "type")
    if s.type ~= "EditBox" then Fail("type: " .. H.Describe(eb) .. " is not an EditBox", 2) end
    if not H.IsVisible(eb) then Fail("type: " .. H.Describe(eb) .. " is not visible", 2) end
    if H.focus ~= eb then eb:SetFocus() end
    for c in tostring(text):gmatch(".") do
        local cur = s.text or ""
        if s.maxLetters and s.maxLetters > 0 and #cur >= s.maxLetters then break end
        eb:SetText(cur .. c, true)
        H.CallScript(eb, "OnChar", c)
        H.CheckErrors()
    end
    Done()
end

-- a key in the focused edit box (or the given one): ENTER, ESCAPE, TAB, SPACE, BACKSPACE
function H.Press(eb, key)
    if builtinType(eb) == "string" then eb, key = H.focus, eb end
    if not eb then Fail("press: no edit box has the focus", 2) end
    local s = Widget(eb, "press")
    key = key:upper()
    if key == "ENTER" then H.CallScript(eb, "OnEnterPressed")
    elseif key == "ESCAPE" then H.CallScript(eb, "OnEscapePressed")
    elseif key == "TAB" then H.CallScript(eb, "OnTabPressed")
    elseif key == "SPACE" then H.CallScript(eb, "OnSpacePressed")
    elseif key == "BACKSPACE" then
        local cur = s.text or ""
        if #cur > 0 then eb:SetText(cur:sub(1, -2), true) end
    else
        Fail("press: unknown key '" .. key .. "'", 2)
    end
    Done()
end

-- select all and delete
function H.ClearText(eb)
    Widget(eb, "clearText")
    if H.focus ~= eb then eb:SetFocus() end
    eb:SetText("", true)
    Done()
end

function H.SetShift(v) H.modifiers.shift = v and true or false end
function H.WithShift(fn, ...)
    local old = H.modifiers.shift
    H.modifiers.shift = true
    local ok, err = pcall(fn, ...)
    H.modifiers.shift = old
    if not ok then error(err, 0) end
end

-- ---------------------------------------------------------------- slash commands, ESC, bindings
-- run a chat line "/cmd args" through SlashCmdList as the chat edit box does
function H.Slash(line)
    local cmd, rest = tostring(line):match("^(/%S+)%s*(.-)%s*$")
    if not cmd then Fail("slash: '" .. tostring(line) .. "' is not a slash command", 2) end
    cmd = cmd:lower()
    for key, fn in pairs(rawget(_G, "SlashCmdList")) do
        local i = 1
        while true do
            local v = rawget(_G, "SLASH_" .. key .. i)
            if not v then break end
            if tostring(v):lower() == cmd then
                H.SafeCall(fn, rest, rawget(_G, "ChatFrame1EditBox"))
                Done()
                return key
            end
            i = i + 1
        end
    end
    Fail("slash: unknown command " .. cmd .. " (no SLASH_<KEY><n> global names it)", 2)
end

-- the ESC key: the focused edit box first; else as ToggleGameMenu: CloseMenus(), and only when that
-- closed nothing, CloseAllWindows(). Returns "editbox", "menus", "windows" or nil.
function H.Escape()
    if H.focus then
        H.CallScript(H.focus, "OnEscapePressed")
        Done()
        return "editbox"
    end
    local what
    if rawget(_G, "CloseMenus")() then
        what = "menus"
    elseif rawget(_G, "CloseAllWindows")() then
        what = "windows"
    end
    Done()
    return what
end

function H.Binding(name, keystate)
    H.RunBinding(name, keystate)
    Done()
end

-- ---------------------------------------------------------------- events and time
function H.FireEvent(event, ...)
    H.Fire(event, ...)
    Done()
end
function H.TickAction(elapsed) H.Tick(elapsed) H.CheckErrors() end
function H.AdvanceAction(seconds) H.Advance(seconds) H.CheckErrors() end

-- ---------------------------------------------------------------- reading the screen
local function Descendants(f, out, includeHidden)
    local s = S[f]
    for _, r in ipairs(s.regions) do out[#out + 1] = r end
    for _, c in ipairs(s.children) do
        out[#out + 1] = c
        Descendants(c, out, includeHidden)
    end
    return out
end
H.Descendants = function(f) return Descendants(f, {}) end

local function ReadingOrder(list)
    table.sort(list, function(a, b)
        if a.top ~= b.top then return a.top > b.top end
        if a.left ~= b.left then return a.left < b.left end
        return a.seq < b.seq
    end)
    return list
end

-- the texts a player sees in a frame: font strings (and edit box texts) that are visible, not
-- empty and not clipped away by a scroll frame, in reading order (top to bottom, left to right).
-- Each entry: { text = plain text, raw = text with codes, region = font string or edit box }.
-- opts.all: also the clipped ones (still only shown ones)
function H.Texts(f, opts)
    opts = opts or {}
    f = f or H.UIParent
    Widget(f, "texts")
    local out = {}
    local list = Descendants(f, {})
    if S[f].type == "FontString" or S[f].type == "EditBox" then list = { f } end
    for _, r in ipairs(list) do
        local s = S[r]
        if (s.type == "FontString" or s.type == "EditBox") and s.text and s.text ~= "" and H.IsVisible(r) then
            local l, b, rr, t
            if opts.all then l, b, rr, t = H.Rect(r) else l, b, rr, t = H.VisibleRect(r) end
            if l or opts.all then
                out[#out + 1] = { text = H.Plain(s.text), raw = s.text, region = r, top = floor((t or 0) + 0.5), left = floor((l or 0) + 0.5), seq = s.seq }
            end
        end
    end
    return ReadingOrder(out)
end

function H.VisibleText(f, opts)
    local t = {}
    for _, e in ipairs(H.Texts(f, opts)) do t[#t + 1] = e.text end
    return table.concat(t, "\n")
end

-- the first visible text in `f` that contains `needle` (plain; opts.pattern: a Lua pattern)
function H.FindText(f, needle, opts)
    opts = opts or {}
    for _, e in ipairs(H.Texts(f, opts)) do
        if e.text:find(needle, 1, not opts.pattern) then return e.region, e.text end
    end
    return nil
end

-- the text shown on a button: its own text and the texts of its font strings
function H.ButtonText(b)
    local parts = {}
    for _, e in ipairs(H.Texts(b, { all = true })) do parts[#parts + 1] = e.text end
    return table.concat(parts, " ")
end

-- the first visible button in `f` (reading order) whose text contains `needle`
function H.FindButton(f, needle, opts)
    opts = opts or {}
    local found = {}
    for _, r in ipairs(Descendants(f or H.UIParent, {})) do
        local s = S[r]
        if (s.type == "Button" or s.type == "CheckButton") and H.IsVisible(r) then
            local l, b, rr, t = H.VisibleRect(r)
            if l then
                local text = H.ButtonText(r)
                if text:find(needle, 1, not opts.pattern) then
                    found[#found + 1] = { region = r, top = floor(t + 0.5), left = floor(l + 0.5), seq = s.seq }
                end
            end
        end
    end
    ReadingOrder(found)
    return found[1] and found[1].region or nil
end

-- the visible buttons of a frame in reading order
function H.Buttons(f)
    local found = {}
    for _, r in ipairs(Descendants(f or H.UIParent, {})) do
        local s = S[r]
        if (s.type == "Button" or s.type == "CheckButton") and H.IsVisible(r) then
            local l, b, rr, t = H.VisibleRect(r)
            if l then found[#found + 1] = { region = r, top = floor(t + 0.5), left = floor(l + 0.5), seq = s.seq } end
        end
    end
    ReadingOrder(found)
    local out = {}
    for i, e in ipairs(found) do out[i] = e.region end
    return out
end

-- the tooltip's lines as plain text ("left" or "left | right"); nil when it is hidden
function H.TooltipText(tt)
    tt = tt or rawget(_G, "GameTooltip")
    if not tt:IsShown() then return nil end
    local t = {}
    for _, l in ipairs(H.TooltipLines(tt)) do
        t[#t + 1] = H.Plain(l.left) .. ((l.right and l.right ~= "") and (" | " .. H.Plain(l.right)) or "")
    end
    return table.concat(t, "\n")
end

-- the chat frame's messages as plain text (since the last H.ClearChat)
function H.Chat()
    local t = {}
    for _, m in ipairs(H.chatMessages) do t[#t + 1] = H.Plain(m.text) end
    return t
end
function H.ChatText() return table.concat(H.Chat(), "\n") end
function H.ClearChat() H.chatMessages = {} end
function H.OpenChat() H.chatOpen = true rawget(_G, "ChatFrame1EditBox"):Show() end
function H.CloseChat() H.chatOpen = false rawget(_G, "ChatFrame1EditBox"):Hide() end

-- ---------------------------------------------------------------- game state
function H.SetPlayer(t)
    for k, v in pairs(t) do H.player[k] = v end
    if t.race and not t.faction then H.player.faction = H.RACE_FACTION[t.race] or H.player.faction end
    if t.class and not H.CLASS_NAMES[t.class] then error("SetPlayer: unknown class file name '" .. tostring(t.class) .. "'", 2) end
    if t.race and not H.RACE_NAMES[t.race] then error("SetPlayer: unknown race file name '" .. tostring(t.race) .. "'", 2) end
end

-- a level up as the client reports it: PLAYER_LEVEL_UP while UnitLevel still has the old level,
-- then UNIT_LEVEL with the new one
function H.SetLevel(n)
    H.Fire("PLAYER_LEVEL_UP", n, 0, 0, 0, 0, 0, 0, 0, 0)
    H.player.level = n
    H.Fire("UNIT_LEVEL", "player")
    Done()
end

function H.SetZone(zone, subzone)
    H.player.zone, H.player.subzone = zone, subzone or ""
    H.Fire("ZONE_CHANGED_NEW_AREA")
    Done()
end

-- the server's completed quests (a list of IDs or a set); no event (the addon asks for it)
function H.SetCompleted(ids)
    local set = {}
    for k, v in pairs(ids or {}) do
        if builtinType(k) == "number" and v == true then set[k] = true
        elseif builtinType(v) == "number" then set[v] = true end
    end
    H.completed = set
end

function H.SetQuestLog(entries)
    H.questLog = entries or {}
    H.Fire("QUEST_LOG_UPDATE")
    Done()
end

-- accept a quest: it goes into the quest log under the header `header` (default "Quests")
function H.AcceptQuest(id, title, level, header)
    header = header or "Quests"
    local at
    for i, e in ipairs(H.questLog) do
        if e.header and e.title == header then at = i end
    end
    local entry = { id = id, title = title or ("Quest " .. id), level = level or 1 }
    if not at then
        H.questLog[#H.questLog + 1] = { header = true, title = header }
        H.questLog[#H.questLog + 1] = entry
    else
        local j = at + 1
        while H.questLog[j] and not H.questLog[j].header do j = j + 1 end
        table.insert(H.questLog, j, entry)
    end
    H.Fire("QUEST_ACCEPTED", #H.questLog)
    H.Fire("QUEST_LOG_UPDATE")
    Done()
end

-- turn a quest in: GetQuestReward runs (the addons' hooks see it), the quest leaves the quest log
-- and the server's completed list has it
function H.CompleteQuest(id)
    rawget(_G, "GetQuestReward")(1)
    for i = #H.questLog, 1, -1 do
        if H.questLog[i].id == id then table.remove(H.questLog, i) end
    end
    H.completed[id] = true
    H.Fire("QUEST_LOG_UPDATE")
    Done()
end

function H.SetSkills(list) H.skills = list H.Fire("SKILL_LINES_CHANGED") Done() end
function H.SetFactions(list) H.factions = list H.Fire("UPDATE_FACTION") Done() end

-- the quest log opens (QuestLog_OnShow selects the current or the first quest)
function H.OpenQuestLog(index)
    local f = rawget(_G, "QuestLogFrame")
    rawget(_G, "ShowUIPanel")(f)
    if not index then
        index = H.questLogSelection
        if not index or index <= 0 then
            for i, e in ipairs(H.VisibleQuestLog()) do
                if not e.header then index = i break end
            end
        end
    end
    rawget(_G, "QuestLog_SetSelection")(index or 0)
    Done()
end

-- ---------------------------------------------------------------- assertions
local function Show(v)
    if builtinType(v) == "string" then return string.format("%q", v) end
    if builtinType(v) == "table" and not H.IsWidget(v) then
        local parts, n = {}, 0
        for k, x in pairs(v) do
            n = n + 1
            if n > 12 then parts[#parts + 1] = "..." break end
            parts[#parts + 1] = tostring(k) .. "=" .. (builtinType(x) == "table" and "{...}" or tostring(x))
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return tostring(v)
end
H.Show = Show

local function DeepEq(a, b, seen)
    if a == b then return true end
    if builtinType(a) ~= "table" or builtinType(b) ~= "table" then return false end
    if H.IsWidget(a) or H.IsWidget(b) then return false end
    seen = seen or {}
    if seen[a] == b then return true end
    seen[a] = b
    for k, v in pairs(a) do if not DeepEq(v, b[k], seen) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local A = {}
function A.ok(v, msg)
    if not v then error((msg or "expected a true value") .. " (got " .. Show(v) .. ")", 2) end
    return v
end
function A.eq(actual, expected, msg)
    if not DeepEq(actual, expected) then
        error((msg and (msg .. ": ") or "") .. "expected " .. Show(expected) .. ", got " .. Show(actual), 2)
    end
    return actual
end
function A.neq(actual, unexpected, msg)
    if DeepEq(actual, unexpected) then
        error((msg and (msg .. ": ") or "") .. "did not expect " .. Show(unexpected), 2)
    end
    return actual
end
function A.near(actual, expected, eps, msg)
    eps = eps or 0.5
    if builtinType(actual) ~= "number" or math.abs(actual - expected) > eps then
        error((msg and (msg .. ": ") or "") .. "expected " .. tostring(expected) .. " (+-" .. eps .. "), got " .. Show(actual), 2)
    end
    return actual
end
-- has(text, needle) (plain substring) or has(list, value)
function A.has(container, needle, msg)
    local found = false
    if builtinType(container) == "string" then
        found = container:find(tostring(needle), 1, true) ~= nil
    elseif builtinType(container) == "table" then
        for _, v in pairs(container) do if DeepEq(v, needle) then found = true break end end
    end
    if not found then
        local shown = builtinType(container) == "string" and Show(container:sub(1, 600)) or Show(container)
        error((msg and (msg .. ": ") or "") .. "expected " .. shown .. " to contain " .. Show(needle), 2)
    end
    return container
end
function A.hasnt(container, needle, msg)
    local found = false
    if builtinType(container) == "string" then
        found = container:find(tostring(needle), 1, true) ~= nil
    elseif builtinType(container) == "table" then
        for _, v in pairs(container) do if DeepEq(v, needle) then found = true break end end
    end
    if found then
        error((msg and (msg .. ": ") or "") .. "did not expect " .. Show(needle) .. " in " ..
            (builtinType(container) == "string" and Show(container:sub(1, 600)) or Show(container)), 2)
    end
    return container
end
function A.like(s, pattern, msg)
    if builtinType(s) ~= "string" or not s:find(pattern) then
        error((msg and (msg .. ": ") or "") .. "expected " .. Show(s) .. " to match " .. Show(pattern), 2)
    end
    return s
end
-- fails(fn, [pattern]): fn must raise an error (matching the pattern); returns the message
function A.fails(fn, pattern, msg)
    local ok, err = pcall(fn)
    if ok then error((msg and (msg .. ": ") or "") .. "expected an error", 2) end
    if builtinType(err) == "table" and err.msg then err = err.msg end
    err = tostring(err)
    if pattern and not err:find(pattern) then
        error((msg and (msg .. ": ") or "") .. "expected an error matching " .. Show(pattern) .. ", got " .. Show(err), 2)
    end
    return err
end
function A.fail(msg) error(msg or "failed", 2) end
H.Assert = A

-- ---------------------------------------------------------------- the test environment
H.tests = {}

local helpers = {
    H = H, Harness = H,
    test = function(name, fn)
        if builtinType(name) ~= "string" or builtinType(fn) ~= "function" then error("test(name, function) expected", 2) end
        H.tests[#H.tests + 1] = { name = name, fn = fn }
    end,
    click = H.Click, hover = H.Hover, leave = H.Leave, wheel = H.Wheel, drag = H.Drag,
    typeText = H.Type, press = H.Press, clearText = H.ClearText,
    fire = H.FireEvent, tick = H.TickAction, advance = H.AdvanceAction, flush = H.Done,
    slash = H.Slash, escape = H.Escape, binding = H.Binding,
    visibleText = H.VisibleText, texts = H.Texts, findText = H.FindText, findButton = H.FindButton,
    buttons = H.Buttons, buttonText = H.ButtonText, plain = H.Plain,
    tooltip = H.TooltipText, chat = H.Chat, chatText = H.ChatText, clearChat = H.ClearChat,
    describe = H.Describe,
    debug = debug, os = os, io = io,
}
for k, v in pairs(A) do helpers[k] = v end
-- type(x) is Lua's; type(editBox, "text") types into the edit box
helpers.type = function(a, b, ...)
    if b ~= nil and H.IsWidget(a) then return H.Type(a, b, ...) end
    return builtinType(a)
end
H.helpers = helpers

function H.NewTestEnv()
    return setmetatable({}, {
        __index = function(_, k)
            local v = helpers[k]
            if v ~= nil then return v end
            return _G[k]
        end,
    })
end

-- ---------------------------------------------------------------- running tests
local testFile = "?"

-- the error and its traceback; harness failures keep their own text plus where the test was
local function TestHandler(err)
    if builtinType(err) == "table" and err.harness then
        local tb = traceback("", 2)
        local lines = {}
        for line in tb:gmatch("[^\n]+") do
            if line:find(testFile, 1, true) then
                lines[#lines + 1] = line
            else
                for lib in pairs(H.libFiles) do
                    if line:find(lib, 1, true) then lines[#lines + 1] = line break end
                end
            end
        end
        return err.msg .. (#lines > 0 and ("\n  test:" .. "\n" .. table.concat(lines, "\n")) or "")
    end
    return H.RewriteError(traceback(tostring(err), 2))
end

-- a helper file shared by several test files (not a test file itself, so not tests_*.lua): it
-- runs in the test file's environment with the given arguments and returns what it returns. Its
-- lines show in the tracebacks of failed tests, like the test file's own.
H.libFiles = {}
function H.LoadLib(name, ...)
    local dir = H.testDir or (H.dir .. "/..")
    local src = H.ReadFile(dir .. "/" .. name)
    if not src then error("H.LoadLib: cannot read " .. dir .. "/" .. name, 2) end
    local fn, err = loadstring((src:gsub("^\239\187\191", "")), "@" .. name)
    if not fn then error(err, 0) end
    setfenv(fn, H.testEnv)
    H.libFiles[name] = true
    return fn(...)
end

function H.LoadTestFile(path, name)
    testFile = name or path:match("([^/\\]+)$") or path
    H.testDir = path:match("^(.*)[/\\]") or "."
    H.libFiles = {}
    local src = H.ReadFile(path)
    if not src then return false, "cannot read " .. path end
    src = src:gsub("^\239\187\191", "")
    local fn, err = loadstring(src, "@" .. testFile)
    if not fn then return false, err end
    H.testEnv = H.NewTestEnv()
    setfenv(fn, H.testEnv)
    H.tests = {}
    local ok, e = xpcall(fn, TestHandler)
    if ok then
        local ok2, e2 = xpcall(H.CheckErrors, TestHandler)
        if not ok2 then return false, e2 end
    end
    return ok, e
end

function H.TestNames()
    local t = {}
    for i, x in ipairs(H.tests) do t[i] = x.name end
    return t
end

-- run test i: ok, message, seconds, warnings (text)
function H.RunTest(i)
    local t = H.tests[i]
    local t0 = clock()
    H.warnings = {}
    local ok, err = xpcall(t.fn, TestHandler)
    if ok then ok, err = xpcall(H.CheckErrors, TestHandler) end
    H.errors = {}
    -- keys and the chat box are not left pressed/open for the next test
    H.modifiers.shift, H.modifiers.ctrl, H.modifiers.alt = false, false, false
    local warn = #H.warnings > 0 and table.concat(H.warnings, "\n") or nil
    return ok, err, clock() - t0, warn
end
