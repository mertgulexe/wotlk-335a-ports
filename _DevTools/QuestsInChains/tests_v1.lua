-- tests_v1.lua: smoke tests of QuestsInChains 1.3 (the copy in harness/fixtures/qic13, taken from
-- git before the 2.0 rewrite) in the WoW 3.3.5a harness. Run: python run_tests.py tests_v1.lua
--
-- The file's top level boots the game (a level 18 human warrior, the addon loaded, logged in);
-- the tests then run in order in that one game. Each test brings the window into the state it
-- needs, so they also pass one by one (run_tests.py --isolate).

local FIXTURE = H.dir .. "/fixtures/qic13"
local ns = H.Boot{
    addons = { "QuestsInChains" },
    paths = { QuestsInChains = FIXTURE },
    player = { level = 18, class = "WARRIOR", race = "Human", zone = "Westfall" },
}
local Q = ns.quests

-- ---------------------------------------------------------------- helpers
local function frame() return QuestsInChainsFrame end

local function openWindow()
    if not (frame() and frame():IsShown()) then slash("/qic") end
    tick() -- the completed list answers on the next frame
    ok(frame():IsShown(), "the window is open")
end

local function closeWindow()
    if not frame() then return end -- not created yet
    if frame():IsShown() then slash("/qic") end
    ok(not frame():IsShown(), "the window is closed")
end

local function panel() return ns.List.Panel() end

local function sideKey() return ns.state.faction == "H" and "h" or "a" end

-- the visible menu row showing `label` (the menu is scrolled with the mouse wheel to find it)
local function menuRow(label)
    local menu, rows = ns.List.MenuFrame()
    local function find()
        for _, b in ipairs(rows) do
            if b:IsVisible() and b.text:GetText() == label then return b end
        end
    end
    local b = find()
    if b then return b end
    for _ = 1, 40 do wheel(menu, 1) end -- to the top
    for _ = 1, 60 do
        b = find()
        if b then return b end
        wheel(menu, -1)
    end
    fail("no menu entry '" .. label .. "'")
end

-- open a dropdown, pick an entry by its text
local function pick(button, label)
    click(button)
    local menu = ns.List.MenuFrame()
    ok(menu:IsShown(), "the menu opened")
    click(menuRow(label))
    ok(not menu:IsShown(), "the menu closed after the pick")
end

local function chooseInstance(i)
    pick(panel().instButton, ns.instances[i].name)
    eq(ns.state.instance, i, "instance chosen in the menu")
end

local function chooseFaction(f)
    pick(panel().factionButton, f == "H" and "Horde" or "Alliance")
    eq(ns.state.faction, f, "faction chosen in the menu")
end

local function setSearch(text)
    local box = panel().search
    if box:GetText() ~= "" then clearText(box) end
    if text ~= "" then typeText(box, text) end
    press(box, "ENTER")
end

-- the row button that shows data row k, scrolling the list with the wheel until it is in view
local function rowButton(k)
    local data = ns.List.Data()
    ok(data[k], "list row " .. k .. " exists")
    for _ = 1, 200 do
        for _, b in ipairs(ns.List.Rows()) do
            if b:IsVisible() and b.data and ns.List.SameRow(b.data, data[k]) and b.data.id == data[k].id then
                return b
            end
        end
        local offset = FauxScrollFrame_GetOffset(panel().scroll) or 0
        wheel(panel().listFrame, k > offset and -1 or 1)
        ok(FauxScrollFrame_GetOffset(panel().scroll) ~= offset, "the wheel scrolls the list")
    end
    fail("row " .. k .. " never came into view")
end

local function rgb(fs)
    local r, g, b = fs:GetTextColor()
    return { math.floor(r * 1000 + 0.5) / 1000, math.floor(g * 1000 + 0.5) / 1000, math.floor(b * 1000 + 0.5) / 1000 }
end
local function color(name)
    local c = ns.QUEST_COLORS[name]
    return { math.floor(c[1] * 1000 + 0.5) / 1000, math.floor(c[2] * 1000 + 0.5) / 1000, math.floor(c[3] * 1000 + 0.5) / 1000 }
end

local function sortedIDs()
    local ids = {}
    for id in pairs(Q) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

-- the first instance whose list on `side` holds a quest with data that `pred` accepts
local function findSlot(side, pred)
    for i, inst in ipairs(ns.instances) do
        for _, s in ipairs(inst[side] or {}) do
            if s[2] and Q[s[2]] and pred(Q[s[2]], s[2]) then return i, s end
        end
    end
end

-- ---------------------------------------------------------------- loading
test("loads: data, saved variables, slash command", function()
    eq(ns.DATA_VERSION, 1)
    eq(#ns.instances, 87, "instances")
    eq(#sortedIDs(), 1392, "quests")
    ok(QuestsInChainsDB, "saved variables created at ADDON_LOADED")
    eq(QuestsInChainsDB.version, 1)
    ok(ns.db == QuestsInChainsDB, "ns.db is the saved table")
    eq(QuestsInChainsDB.myClassOnly, true)
    eq(QuestsInChainsDB.sort, "aq")
    eq(type(SlashCmdList.QUESTSINCHAINS), "function")
    eq(SLASH_QUESTSINCHAINS1, "/qic")
    ok(H.bindings.QUESTSINCHAINS_TOGGLE, "the key binding from Bindings.xml")
end)

test("saved variables from an earlier session are validated", function()
    local db = ns.ValidateDB({ version = 1, pos = { point = "TOPLEFT", relPoint = "TOPLEFT", x = 10, y = -20 },
        size = { w = 1200, h = 700 }, sort = "level", myClassOnly = false, minimap = { angle = 400, hide = true },
        lastInstance = 999 })
    eq(db.pos, { point = "TOPLEFT", relPoint = "TOPLEFT", x = 10, y = -20 })
    eq(db.size, { w = 1200, h = 700 })
    eq(db.sort, "level")
    eq(db.myClassOnly, false)
    eq(db.minimap, { angle = 40, hide = true })
    eq(db.lastInstance, nil, "an unknown instance is dropped")
    local bad = ns.ValidateDB({ pos = { point = "NOWHERE", x = 0 / 0 }, size = { w = 10, h = 10 }, sort = 5 })
    eq(bad.pos, nil)
    eq(bad.size, nil)
    eq(bad.sort, "aq")
end)

test("login: the player's faction, class and race", function()
    eq(ns.playerFaction, "A")
    eq(ns.state.faction, "A")
    eq(ns.playerClass, "WARRIOR")
    eq(ns.playerClassBit, 1)
    eq(ns.playerRaceBit, 1)
    ok(ns.loggedIn)
    ok(QuestsInChainsMinimapButton:IsVisible(), "the minimap button shows")
    local _, rel = QuestsInChainsMinimapButton:GetPoint(1)
    ok(rel == Minimap, "the minimap button sits on the minimap")
end)

-- ---------------------------------------------------------------- opening and closing
test("/qic opens the window and asks the server for completed quests", function()
    closeWindow()
    local queries = H.queries
    slash("/qic")
    ok(frame():IsShown(), "/qic shows the window")
    ok(H.queries >= queries + (ns.haveCompleted and 0 or 1), "QueryQuestsCompleted when no list came yet")
    tick()
    ok(ns.haveCompleted, "QUEST_QUERY_COMPLETE arrived")
    has(visibleText(frame()), "Quests in Chains")
    has(visibleText(panel()), "Search")
    slash("/qic")
    ok(not frame():IsShown(), "/qic again hides it")
    slash("/questchains")
    ok(frame():IsShown(), "/questchains works too")
    click(ns.UI.closeButton)
    ok(not frame():IsShown(), "the close button hides it")
    binding("QUESTSINCHAINS_TOGGLE")
    ok(frame():IsShown(), "the key binding toggles it")
    eq(escape(), "windows", "ESC closes it (UISpecialFrames)")
    ok(not frame():IsShown())
    click(QuestsInChainsMinimapButton)
    ok(frame():IsShown(), "the minimap button toggles it")
    click(QuestsInChainsMinimapButton)
    ok(not frame():IsShown())
end)

test("/qic help, unknown commands and unknown quest IDs print to chat", function()
    clearChat()
    slash("/qic help")
    has(chatText(), "/qic minimap")
    clearChat()
    slash("/qic frobnicate")
    has(chatText(), "unknown command 'frobnicate'")
    clearChat()
    slash("/qic 999999")
    has(chatText(), "Quest 999999 is not in the chain data.")
end)

test("the minimap button can be dragged around the minimap and hidden", function()
    closeWindow()
    local b = QuestsInChainsMinimapButton
    local before = ns.db.minimap.angle
    drag(b, 0, -60)
    ok(ns.db.minimap.angle ~= before, "the drag saved a new angle")
    local _, rel = b:GetPoint(1)
    ok(rel == Minimap, "still on the minimap")
    slash("/qic minimap")
    ok(not b:IsShown(), "/qic minimap hides it")
    slash("/qic minimap")
    ok(b:IsShown(), "and shows it again")
end)

-- ---------------------------------------------------------------- the instance menu
test("every instance can be chosen in the instance menu", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    local names = {}
    for i, inst in ipairs(ns.instances) do
        ok(not names[inst.name], "instance names are unique: " .. inst.name)
        names[inst.name] = i
    end
    for i, inst in ipairs(ns.instances) do
        chooseInstance(i)
        eq(panel().instButton.text:GetText(), inst.name, "the dropdown shows the instance")
        eq(ns.db.lastInstance, inst.aq, "remembered as the last instance")
        local list = inst[sideKey()] or {}
        local shown = {}
        for _, b in ipairs(ns.List.Rows()) do
            if b:IsVisible() then shown[#shown + 1] = b end
        end
        eq(#shown, math.min(#list, panel().numRows), inst.name .. ": rows shown")
        if #list == 0 then
            ok(findText(panel(), "No quests to show"), inst.name .. ": the empty list says so")
        else
            eq(plain(shown[1].text:GetText()), list[1][1] .. ". " .. list[1][3], inst.name .. ": first row")
        end
    end
    -- the menu's expansion headers
    click(panel().instButton)
    local menu = ns.List.MenuFrame()
    for _ = 1, 40 do wheel(menu, 1) end
    ok(findText(menu, "Classic"), "the menu starts with the Classic header")
    escape()
    ok(not menu:IsShown(), "ESC closes the menu")
end)

test("sorting by level orders the instance menu by level", function()
    openWindow()
    pick(panel().sortButton, "Level")
    eq(ns.db.sort, "level")
    local order = ns.List.InstanceOrder()
    for k = 2, #order do
        local a, b = ns.instances[order[k - 1]], ns.instances[order[k]]
        if a.exp == b.exp and a.kind == b.kind then
            local la = ns.List.LevelBounds(a)
            local lb = ns.List.LevelBounds(b)
            ok(la <= lb, "level order within an expansion and kind: " .. a.name .. " before " .. b.name)
        end
    end
    chooseInstance(order[1])
    pick(panel().sortButton, "AtlasQuest order")
    eq(ns.db.sort, "aq")
end)

-- ---------------------------------------------------------------- the list
test("every list row can be clicked, on both sides", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    local clicked, chains, nodata = 0, 0, 0
    for _, side in ipairs({ "A", "H" }) do
        chooseFaction(side)
        for i, inst in ipairs(ns.instances) do
            chooseInstance(i)
            local n = #ns.List.Data()
            eq(n, #(inst[sideKey()] or {}), inst.name .. " " .. side .. ": one row per AtlasQuest slot")
            for k = 1, n do
                local b = rowButton(k)
                local r = b.data
                click(b)
                clicked = clicked + 1
                ok(ns.List.SameRow(ns.state.row, r), "the clicked row is selected")
                ok(b.sel:IsShown(), "and highlighted")
                if r.id and Q[r.id] then
                    chains = chains + 1
                    eq(ns.state.root, r.id, "the graph shows the row's quest")
                    local card = ns.Graph.CardOf(r.id)
                    ok(card and card:IsVisible(), "its card is in view")
                    eq(ns.Details.shown, r.id, "the details show it")
                    eq(ns.Details.lines[1], Q[r.id].n, "details title")
                    ok(findText(ns.UI.right, Q[r.id].n), "the title is visible in the details panel")
                else
                    nodata = nodata + 1
                    eq(ns.state.root, nil)
                    ok(findText(ns.UI.mid, "No chain data for this quest"), "placeholder for a slot without data")
                    has(ns.Details.lines[2], "No chain data")
                end
            end
        end
    end
    ok(clicked > 500, "rows clicked: " .. clicked)
    ok(chains > 0 and nodata > 0)
    chooseFaction("A")
end)

test("faction, class filter and hide completed change the list", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    local i = findSlot("a", function(q) return q.cl ~= nil and bit.band(q.cl, 1) == 0 end)
    ok(i, "an instance with a quest of another class")
    chooseInstance(i)
    local total = panel().progressTotal
    click(panel().classCheck)
    eq(ns.db.myClassOnly, false, "My class/race unticked")
    ok(panel().progressTotal > total, "other classes' quests count now")
    click(panel().classCheck)
    eq(ns.db.myClassOnly, true)
    eq(panel().progressTotal, total)
    has(visibleText(panel().progress), "/ " .. total .. " completed")
    -- the Horde side of the same instance
    chooseFaction("H")
    eq(#ns.List.Data(), #(ns.instances[i].h or {}))
    chooseFaction("A")
end)

-- ---------------------------------------------------------------- the chain graph
test("Chain.Build works for every quest on both sides", function()
    local built = 0
    for _, id in ipairs(sortedIDs()) do
        for _, f in ipairs({ "A", "H" }) do
            for _, filtered in ipairs({ false, true }) do
                local opts = filtered and ns.ChainOpts(f) or { faction = f }
                local g = ns.Chain.Build(id, opts)
                ok(g, "graph of " .. id)
                ok(g.byId[id], "the root is a node")
                local step, steps, count = ns.Chain.Steps(id, opts)
                eq(step, g.byId[id].step, "step of " .. id)
                eq(steps, g.steps, "steps of " .. id)
                eq(count, g.nodeCount, "nodes of " .. id)
                for _, n in ipairs(g.nodes) do
                    ok(n.x >= 0 and n.y >= 0 and n.x + 200 <= g.width and n.y + 44 <= g.height, "card inside the graph")
                end
                built = built + 1
            end
        end
    end
    eq(built, 1392 * 4)
    eq(ns.Chain.Build(999999, {}), nil, "no graph without data")
end)

test("the graph: wheel scrolls, dragging empty space pans, a card click selects", function()
    openWindow()
    slash("/qic 8923") -- A Supernatural Device: the biggest chain
    eq(ns.state.root, 8923)
    local view = ns.Graph.Frames()
    local sx, sy = ns.Graph.GetScroll()
    wheel(view, -1)
    local sx2, sy2 = ns.Graph.GetScroll()
    ok(sy2 > sy or sy2 == 0, "the wheel scrolls down (unless already at the bottom)")
    wheel(view, 1)
    -- an empty spot of the view: dragging it pans
    local l, b, r, t = H.VisibleRect(view)
    local spot
    for y = t - 5, b + 5, -7 do
        for x = l + 5, r - 5, 7 do
            if H.FrameAt(x, y) == view then spot = { x, y } break end
        end
        if spot then break end
    end
    ok(spot, "an empty spot in the graph")
    sx, sy = ns.Graph.GetScroll()
    drag(view, 60, 40, { at = spot })
    sx2, sy2 = ns.Graph.GetScroll()
    ok(sx2 ~= sx or sy2 ~= sy, "the drag panned the graph")
    -- click another card that is in view
    local target
    for _, card in ipairs(ns.Graph.Cards()) do
        if card:IsVisible() and card.node.id ~= ns.state.selected and H.VisibleRect(card, true) then target = card break end
    end
    ok(target, "a second card in view")
    local id = target.node.id
    hover(target)
    has(tooltip(), "Quest ID: " .. id, "the card's tooltip")
    click(target)
    eq(ns.state.selected, id, "the card is selected")
    eq(ns.state.root, 8923, "the graph stays")
    eq(ns.Details.shown, id, "the details follow")
    has(ns.Graph.summaryTexts[1][1], "Completed:")
end)

-- ---------------------------------------------------------------- details
test("details of a quest: places, objectives, reputation, parents; a quest row selects", function()
    openWindow()
    local id = 2501 -- Badlands Reagent Run II: start, end, objectives, reputation and two prerequisites
    local q = Q[id]
    slash("/qic " .. id)
    eq(ns.state.root, id)
    local lines = table.concat(ns.Details.lines, "\n")
    has(lines, q.n)
    has(lines, "Quest ID: " .. id)
    has(lines, "Start: " .. q.st[2])
    has(lines, "End: " .. q.en[2])
    has(lines, "Objectives")
    has(lines, "Reputation")
    has(lines, "Requires all of:")
    has(visibleText(ns.UI.right), q.n)
    -- a prerequisite in the details: clicking it selects it in the graph
    local row
    for _, b in ipairs(ns.Details.questRows) do
        if b:IsVisible() and b.questID ~= id then row = b break end
    end
    ok(row, "a quest row in view")
    local other = row.questID
    click(row)
    eq(ns.state.selected, other)
    eq(ns.Details.shown, other)
    -- the details scroll with the wheel and keep their rows clickable
    slash("/qic " .. id)
    local _, scroll = ns.Details.Frames()
    local before = scroll:GetVerticalScroll()
    wheel(scroll, -1)
    ok(scroll:GetVerticalScroll() >= before, "the details scroll")
    for _, b in ipairs(ns.Details.questRows) do
        if b:IsShown() then
            ok(H.VisibleRect(b, true), "a shown details row has a clickable part")
        end
    end
end)

test("shift-click puts a quest link into the open chat box", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    chooseInstance(findSlot("a", function() return true end))
    H.OpenChat()
    local b = rowButton(1)
    local id = b.data.id
    H.WithShift(function() click(b) end)
    H.CloseChat()
    eq(#H.chatInserted > 0 and H.chatInserted[#H.chatInserted] or nil, ns.QuestLink(id))
end)

-- ---------------------------------------------------------------- search
test("search: typing filters, instances open, chain-only quests show, clear", function()
    openWindow()
    local box = panel().search
    setSearch("deadmines")
    local data = ns.List.Data()
    ok(data[1] and data[1].instanceRow, "the instance comes first")
    eq(ns.instances[data[1].inst].name, "Deadmines")
    ok(panel().clear:IsVisible(), "the clear button shows")
    click(rowButton(1))
    eq(box:GetText(), "", "opening the instance ends the search")
    eq(ns.instances[ns.state.instance].name, "Deadmines")
    -- a quest no AtlasQuest list has (one of a chain): its zone after the name
    setSearch("forbidden knowledge")
    local found
    for k, r in ipairs(ns.List.Data()) do if r.id == 737 then found = k end end
    ok(found, "the chain-only quest is found")
    local b = rowButton(found)
    has(plain(b.text:GetText()), "Forbidden Knowledge - Badlands")
    click(b)
    eq(ns.state.root, 737)
    -- nothing found
    setSearch("zzqqxx")
    eq(#ns.List.Data(), 0)
    ok(findText(panel(), "Nothing matches the search"))
    click(panel().clear)
    eq(box:GetText(), "")
    eq(ns.state.search, "")
    ok(#ns.List.Data() > 0, "the instance's list is back")
    -- typing one character at a time refreshes on every key
    typeText(box, "the")
    ok(#ns.List.Data() > 50, "many matches for 'the'")
    press(box, "ESCAPE")
    ok(not box:HasFocus(), "ESC leaves the search box")
    setSearch("")
end)

-- ---------------------------------------------------------------- resizing
test("the size grip resizes the window; /qic reset restores it", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    local f = frame()
    eq(math.floor(f:GetWidth() + 0.5), 1020)
    eq(math.floor(f:GetHeight() + 0.5), 560)
    local rows0 = panel().numRows
    eq(rows0, math.floor((560 - 32 - 8 - 144) / 16))
    local left, top = f:GetLeft(), f:GetTop()
    drag(ns.UI.sizeGrip, 150, -100)
    near(f:GetWidth(), 1170, 0.5, "width")
    near(f:GetHeight(), 660, 0.5, "height")
    near(f:GetLeft(), left, 0.5, "the left edge stays")
    near(f:GetTop(), top, 0.5, "the top edge stays")
    eq(ns.db.size, { w = 1170, h = 660 }, "the size is saved")
    local ph = 660 - 32 - 8
    eq(panel().numRows, math.floor((ph - 144) / 16), "more list rows")
    local vw, vh = ns.Graph.ViewSize()
    eq(vw, 470 - 4)
    eq(vh, ph - 4, "the graph is taller")
    eq(ns.Details.Width(), ns.UI.RightWidth() - 36, "the details are wider")
    -- the last list row still lies inside the panel
    local rows = ns.List.Rows()
    local last = rows[panel().numRows]
    ok(last:GetBottom() >= ns.UI.left:GetBottom() - 0.5, "the last row fits")
    -- larger than the screen is not possible (and the clamped window stays on it)
    drag(ns.UI.sizeGrip, 2000, -2000)
    ok(f:GetWidth() <= H.screen.w + 0.5 and f:GetHeight() <= H.screen.h + 0.5, "at most the screen")
    ok(f:GetLeft() >= -0.5 and f:GetBottom() >= -0.5 and f:GetRight() <= H.screen.w + 0.5 and f:GetTop() <= H.screen.h + 0.5,
        "on the screen")
    slash("/qic reset")
    near(f:GetWidth(), 1020, 0.5)
    near(f:GetHeight(), 560, 0.5)
    eq(ns.db.size, nil)
    eq(panel().numRows, rows0)
    local cx, cy = f:GetCenter()
    near(cx, H.screen.w / 2, 0.5, "centred again")
    near(cy, H.screen.h / 2, 0.5)
end)

test("the title bar moves the window and the position is saved", function()
    openWindow()
    local f = frame()
    local l, t = f:GetLeft(), f:GetTop()
    drag(ns.UI.titleBar, -50, 30, { at = { f:GetLeft() + 300, f:GetTop() - 12 } })
    near(f:GetLeft(), l - 50, 0.5)
    near(f:GetTop(), t + 30, 0.5)
    ok(ns.db.pos, "position saved")
    slash("/qic reset")
    eq(ns.db.pos, nil)
end)

-- ---------------------------------------------------------------- quest status
test("status changes refresh the list: quest log, turn-in, hide completed, level up", function()
    openWindow()
    if ns.state.search ~= "" then setSearch("") end
    -- a quest 3 levels above the player (orange at 18, yellow at 19)
    local i, s = findSlot("a", function(q, qid) return q.lv == H.player.level + 3 and not ns.completed[qid] and not q.cl and not q.rc end)
    ok(i, "an alliance quest of level " .. (H.player.level + 3))
    chooseInstance(i)
    local id = s[2]
    local function row()
        for k, r in ipairs(ns.List.Data()) do if r.id == id and r.slot == s[1] then return rowButton(k) end end
        return nil
    end
    eq(rgb(row().text), color("orange"), "orange: 3 levels above")
    local done0 = panel().progressDone
    -- accepted: blue, "In quest log"
    H.AcceptQuest(id, Q[id].n, Q[id].lv, "Westfall")
    tick()
    ok(ns.active[id], "the quest log scan found it")
    eq(rgb(row().text), color("blue"), "blue while in the quest log")
    click(row())
    eq(ns.Graph.CardOf(id).node.status, "active")
    has(table.concat(ns.Details.lines, "\n"), "Status: In quest log")
    -- turned in: the completed list is asked for 2 s later; then white and counted
    H.CompleteQuest(id)
    tick()
    advance(2.5)
    ok(ns.completed[id], "the server's list has it")
    eq(rgb(row().text), color("white"), "white when completed")
    eq(panel().progressDone, done0 + 1, "the progress bar counts it")
    has(visibleText(panel().progress), (done0 + 1) .. " / ")
    eq(ns.Graph.CardOf(id).node.status, "completed")
    -- hide completed
    local n = #ns.List.Data()
    click(panel().hideCheck)
    eq(#ns.List.Data(), n - 1, "the completed quest is hidden")
    ok(not row(), "its row is gone")
    click(panel().hideCheck)
    eq(#ns.List.Data(), n)
    -- a level up recolours the list (the event's level counts before UnitLevel catches up)
    -- (any quest whose difficulty colour changes from level L to L+1: L+3, L+5 or L-7 with the 3.3.5 ranges)
    local L = H.player.level
    local j, s2 = findSlot("a", function(q, qid)
        return q.lv and not ns.completed[qid] and not ns.active[qid] and not q.cl and not q.rc
            and (q.lv == L + 3 or q.lv == L + 5 or q.lv == L - 7)
    end)
    ok(j, "a quest whose colour changes with a level up")
    chooseInstance(j)
    id, s = s2[2], s2
    local before = color(ns.LevelColorName(Q[id].lv))
    eq(rgb(row().text), before)
    H.SetLevel(L + 1)
    tick()
    local after = color(ns.LevelColorName(Q[id].lv))
    neq(after, before, "the difficulty colour changes at level " .. (L + 1))
    eq(rgb(row().text), after, "recoloured after the level up")
end)

test("the quest log's Chain button opens the selected quest", function()
    closeWindow()
    local _, s = findSlot("a", function(q, qid) return not q.fa or q.fa == "A" end)
    local id = s[2]
    H.SetQuestLog({ { header = true, title = "Westfall" }, { title = Q[id].n, level = Q[id].lv or 1, id = id },
        { title = "Some quest without data", level = 10, id = 999990 } })
    tick()
    H.OpenQuestLog(2)
    local b = ns.QuestLogButton.logButton
    ok(b and b:IsVisible(), "the Chain button shows for a quest with data")
    eq(b:GetText(), "Chain")
    click(b)
    ok(frame():IsShown(), "the window opened")
    eq(ns.state.root, id)
    -- the window now covers the quest log: a click there would land on the window
    fails(function() click(b) end, "would hit")
    closeWindow()
    H.OpenQuestLog(3)
    ok(not b:IsShown(), "no Chain button without chain data")
    HideUIPanel(QuestLogFrame)
    H.SetQuestLog({})
    tick()
end)

test("AtlasQuest's Chain button (a stand-in AtlasQuest)", function()
    closeWindow()
    -- just enough of AtlasQuest for the integration: its page frame and the functions it hooks
    local page = CreateFrame("Frame", "AtlasQuestInsideFrame", UIParent)
    page:SetWidth(510) page:SetHeight(510)
    page:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -20)
    _G.AQButton_SetText = function() end
    _G.AQClearALL = function() end
    fire("ADDON_LOADED", "AtlasQuest")
    local b = ns.AtlasQuestButton.button
    ok(b, "the button was made once AtlasQuest loaded")
    local i, s = findSlot("a", function() return true end)
    local aq = ns.instances[i].aq
    _G.AQINSTANZ, _G.AQSHOWNQUEST, _G.Allianceorhorde = aq, s[1], 1
    _G["Inst" .. aq .. "Quest" .. s[1] .. "_QuestID"] = s[2]
    _G["Inst" .. aq .. "Quest" .. s[1] .. "ID1"] = 12345
    _G["Inst" .. aq .. "Quest" .. s[1] .. "description1"] = "Sword"
    H.items[12345] = { name = "Harness Blade", quality = 3 }
    AQButton_SetText()
    ok(b:IsVisible(), "Chain shows on the quest page")
    click(b)
    ok(frame():IsShown())
    eq(ns.state.root, s[2])
    eq(ns.state.instance, i, "AtlasQuest's instance")
    eq(ns.state.row and ns.state.row.slot, s[1], "and its slot")
    local lines = table.concat(ns.Details.lines, "\n")
    has(lines, "AtlasQuest (" .. ns.instances[i].name .. ")")
    has(lines, "Harness Blade")
    hover(ns.Details.itemRows[1])
    has(tooltip(), "Harness Blade")
    AQClearALL()
    ok(not b:IsShown(), "AQClearALL hides it")
    -- AtlasQuest goes away again (later tests run without it)
    closeWindow()
    page:Hide()
    for _, k in ipairs({ "AQButton_SetText", "AQClearALL", "AQINSTANZ", "AQSHOWNQUEST", "Allianceorhorde",
        "Inst" .. aq .. "Quest" .. s[1] .. "_QuestID", "Inst" .. aq .. "Quest" .. s[1] .. "ID1",
        "Inst" .. aq .. "Quest" .. s[1] .. "description1" }) do
        _G[k] = nil
    end
end)

test("the menu closes on a click outside it", function()
    openWindow()
    click(panel().instButton)
    local menu, _, catcher = ns.List.MenuFrame()
    ok(menu:IsShown())
    -- a click elsewhere lands on the catcher (the list behind it does not get it)
    fails(function() click(rowButton(1)) end, "would hit")
    click(catcher)
    ok(not menu:IsShown(), "the menu closed")
    ok(frame():IsShown(), "the window stays")
end)

test("/qic reset restores sorting and filters", function()
    openWindow()
    pick(panel().sortButton, "Name")
    click(panel().hideCheck)
    click(panel().classCheck)
    slash("/qic reset")
    eq(ns.db.sort, "aq")
    eq(ns.db.hideCompleted, false)
    eq(ns.db.myClassOnly, true)
    ok(panel().classCheck:GetChecked(), "the check box follows")
    ok(not panel().hideCheck:GetChecked())
    has(panel().sortButton.text:GetText(), "AtlasQuest")
end)

-- ---------------------------------------------------------------- globals
test("no globals beyond its own", function()
    local allowed = {
        QuestsInChainsDB = true, SLASH_QUESTSINCHAINS1 = true, SLASH_QUESTSINCHAINS2 = true,
        BINDING_HEADER_QUESTSINCHAINS = true, BINDING_NAME_QUESTSINCHAINS_TOGGLE = true, QuestsInChains_Toggle = true,
    }
    for name, src in pairs(H.newGlobals) do
        if src:find("^QuestsInChains") then
            ok(allowed[name] or name:find("^QuestsInChains"), "global " .. name .. " made by " .. src)
        end
    end
end)
