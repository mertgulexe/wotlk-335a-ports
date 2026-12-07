-- v2_lib.lua: helpers shared by the tests_v2*.lua files (QuestsInChains 2.0). Not a test file:
-- a test file loads it with `local L = H.LoadLib("v2_lib.lua", ns)`; it runs in that file's
-- environment, so it acts with the same click/type/slash/... as the tests.
--
-- Besides the player actions (open the window, pick in a dropdown, scroll a row into view), it has
-- the spec's rules written out a second time, independently of the addon: the rows a section
-- should show (L.ExpectedRows) and why a quest is not "Available now" (L.NotAvailableReason). The
-- tests compare the addon against them.
local ns = ...
local L = {}
local band = bit.band

-- ---------------------------------------------------------------- the window
function L.frame() return rawget(_G, "QuestsInChainsFrame") end
function L.panel() return ns.List.Panel() end

function L.openWindow()
    local f = L.frame()
    if not (f and f:IsShown()) then slash("/qic") end
    tick() -- the completed list answers on the next frame
    ok(L.frame():IsShown(), "the window is open")
end

function L.closeWindow()
    local f = L.frame()
    if not f then return end
    if f:IsShown() then slash("/qic") end
    ok(not f:IsShown(), "the window is closed")
end

local function MenuOffset()
    return FauxScrollFrame_GetOffset(rawget(_G, "QuestsInChainsMenuScroll")) or 0
end

-- the menu scrolled to its top with the mouse wheel
local function MenuTop()
    local menu = ns.List.MenuFrame()
    for _ = 1, 200 do
        local o = MenuOffset()
        if o == 0 then return end
        wheel(menu, 1)
        if MenuOffset() == o then return end
    end
end

-- the visible menu row showing `label` (the menu is scrolled with the mouse wheel to find it: down
-- from where it is, then down from the top)
function L.menuRow(label)
    local menu, rows = ns.List.MenuFrame()
    local function find()
        for _, b in ipairs(rows) do
            if b:IsVisible() and b.text:GetText() == label and b:IsEnabled() == 1 then return b end
        end
    end
    local b = find()
    if b then return b end
    for pass = 1, 2 do
        if pass == 2 then
            MenuTop()
            b = find()
            if b then return b end
        end
        for _ = 1, 300 do
            local o = MenuOffset()
            wheel(menu, -1)
            b = find()
            if b then return b end
            if MenuOffset() == o then break end
        end
    end
    fail("no menu entry '" .. tostring(label) .. "'")
end

-- the entries of the open menu, top to bottom (scrolls through it with the wheel):
-- { text =, header = true/false, level = the level column's text or nil }
function L.menuEntries()
    local menu, rows = ns.List.MenuFrame()
    MenuTop()
    local out, seen = {}, {}
    for _ = 1, 300 do
        for _, b in ipairs(rows) do
            if b:IsVisible() and b.entry and not seen[b.entry] then
                seen[b.entry] = true
                out[#out + 1] = { text = b.text:GetText(), header = b.entry.header and true or false,
                    level = b.level:IsShown() and b.level:GetText() or nil }
            end
        end
        local o = MenuOffset()
        wheel(menu, -1)
        if MenuOffset() == o then break end
    end
    return out
end

-- close an open menu with a click outside it
function L.closeMenu()
    local menu, _, catcher = ns.List.MenuFrame()
    if menu and menu:IsShown() then click(catcher) end
    ok(not (menu and menu:IsShown()), "the menu closed")
end

-- open a dropdown, pick an entry by its text
function L.pick(button, label)
    click(button)
    local menu = ns.List.MenuFrame()
    ok(menu:IsShown(), "the menu opened")
    click(L.menuRow(label))
    ok(not menu:IsShown(), "the menu closed after the pick")
end

function L.chooseCategory(cat)
    local c = ns.Category(cat)
    ok(c, "a category " .. tostring(cat))
    L.pick(L.panel().catButton, c.name)
    eq(ns.state.section.cat, cat, "category chosen in the menu")
end

-- a section through the two dropdowns (the category first, when it is another one)
function L.chooseSection(cat, key)
    if ns.state.search ~= "" then L.setSearch("") end
    if not (ns.state.section and ns.state.section.cat == cat) then L.chooseCategory(cat) end
    local e = ns.Section(cat, key)
    ok(e, "a section " .. cat .. " " .. tostring(key))
    L.pick(L.panel().sectionButton, e.name)
    eq(ns.state.section.key, key, "section chosen in the menu")
    return e
end

function L.chooseInstance(i)
    L.chooseSection("instance", i)
    eq(ns.state.instance, i, "instance chosen in the menu")
end

function L.chooseFaction(f)
    if ns.state.faction == f then return end
    L.pick(L.panel().factionButton, f == "H" and "Horde" or "Alliance")
    eq(ns.state.faction, f, "faction chosen in the menu")
end

function L.chooseSort(mode)
    if ns.db.sort == mode then return end
    local label = ({ aq = (ns.state.section and ns.state.section.cat ~= "instance") and "Default" or "AtlasQuest order", name = "Name", level = "Level" })[mode]
    L.pick(L.panel().sortButton, label)
    eq(ns.db.sort, mode, "sort chosen in the menu")
end

function L.setSearch(text)
    local box = L.panel().search
    if box:GetText() ~= "" then clearText(box) end
    if text ~= "" then typeText(box, text) end
    press(box, "ENTER")
end

-- the check boxes as a player sets them
function L.setMyClass(v)
    if (ns.db.myClassOnly and true or false) ~= v then click(L.panel().classCheck) end
    eq(ns.db.myClassOnly, v)
end
function L.setHideCompleted(v)
    if (ns.db.hideCompleted and true or false) ~= v then click(L.panel().hideCheck) end
    eq(ns.db.hideCompleted, v)
end

-- the window open with no search, the filters at their defaults, the player's faction and the
-- default sort
function L.cleanView()
    L.openWindow()
    if ns.state.search ~= "" then L.setSearch("") end
    if ns.state.section and ns.state.section.cat ~= "available" then
        L.chooseFaction(ns.playerFaction)
        L.chooseSort("aq")
    end
    L.setMyClass(true)
    L.setHideCompleted(false)
end

-- the row button that shows data row k, scrolling the list with the wheel until it is in view
function L.rowButton(k)
    local data = ns.List.Data()
    ok(data[k], "list row " .. k .. " exists")
    local panel = L.panel()
    for _ = 1, 2000 do
        for _, b in ipairs(ns.List.Rows()) do
            if b:IsVisible() and b.data == data[k] then return b end
        end
        local offset = FauxScrollFrame_GetOffset(panel.scroll) or 0
        wheel(panel.listFrame, k > offset and -1 or 1)
        ok(FauxScrollFrame_GetOffset(panel.scroll) ~= offset, "the wheel scrolls the list")
    end
    fail("row " .. k .. " never came into view")
end

-- the visible row buttons, top to bottom
function L.shownRows()
    local out = {}
    for _, b in ipairs(ns.List.Rows()) do
        if b:IsVisible() then out[#out + 1] = b end
    end
    return out
end

-- ---------------------------------------------------------------- colours
local function r3(v) return math.floor(v * 1000 + 0.5) / 1000 end
function L.rgb(fs)
    local r, g, b = fs:GetTextColor()
    return { r3(r), r3(g), r3(b) }
end
function L.color(name)
    local c = ns.QUEST_COLORS[name]
    return { r3(c[1]), r3(c[2]), r3(c[3]) }
end

-- AtlasQuest's colour rule, written out again: white when completed, blue in the quest log,
-- else by the quest's level (or required level) against the player's
function L.expectedColorName(id)
    if ns.completed[id] then return "white" end
    if ns.active[id] then return "blue" end
    local q = ns.quests[id]
    local lv = q.lv or q.rl
    if not lv then return "yellow" end
    local d = lv - ns.PlayerLevel()
    if d >= 5 then return "red" end
    if d >= 3 then return "orange" end
    if d >= -2 then return "yellow" end
    if d >= -7 then return "green" end
    return "grey"
end

-- ---------------------------------------------------------------- data
function L.sortedIDs()
    local ids = {}
    for id in pairs(ns.quests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

-- the first quest (lowest ID) that `pred` accepts
function L.findQuest(pred)
    for _, id in ipairs(L.sortedIDs()) do
        if pred(ns.quests[id], id) then return id, ns.quests[id] end
    end
end

-- the first instance whose list on `side` ("a"/"h") holds a quest with data that `pred` accepts
function L.findSlot(side, pred)
    local Q = ns.quests
    for i, inst in ipairs(ns.instances) do
        for _, s in ipairs(inst[side] or {}) do
            if s[2] and Q[s[2]] and pred(Q[s[2]], s[2]) then return i, s end
        end
    end
end

-- ---------------------------------------------------------------- the spec's rules, again
-- does the quest count under the filters ("My class/race": its class always, its race on the
-- player's own faction only) on the shown side?
function L.counts(id, side)
    local q = ns.quests[id]
    if not q then return false end
    if q.fa and q.fa ~= side then return false end
    if ns.db.myClassOnly then
        if q.cl and band(q.cl, ns.CLASS_BITS[H.player.class]) == 0 then return false end
        if q.rc and side == ns.playerFaction and band(q.rc, ns.RACE_BITS[H.player.race]) == 0 then return false end
    end
    return true
end

-- the quest IDs a zone or category section lists, in the data's order (the "Default" sort)
function L.ExpectedRows(cat, key, side)
    side = side or ns.state.faction
    local e = ns.Section(cat, key)
    local out, seen = {}, {}
    for _, id in ipairs(e.q) do
        if not seen[id] and L.counts(id, side) and not (ns.db.hideCompleted and ns.completed[id]) then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

-- the IDs of the list's quest rows (not headers or sections)
function L.rowIDs()
    local out = {}
    for _, r in ipairs(ns.List.Data()) do
        if r.id and not r.headerRow and not r.sectionRow then out[#out + 1] = r.id end
    end
    return out
end

-- the player's skill rank by name from the skill frame's lines the client lists (none under a
-- collapsed header)
local function SkillRank(name)
    local hidden = false
    for _, e in ipairs(H.skills) do
        if e.header then hidden = e.collapsed and true or false
        elseif not hidden and e.name == name then return e.rank or 1 end
    end
    return 0
end
local function Standing(name)
    local hidden = false
    for _, e in ipairs(H.factions) do
        if e.header then hidden = e.collapsed and true or false
        elseif not hidden and e.name == name then return e.value or 0 end
    end
    return nil
end

-- a collapsed header in the reputation frame: a faction the client does not list may be a known one
local function FactionsHidden()
    for _, e in ipairs(H.factions) do
        if e.header and e.collapsed then return true end
    end
    return false
end

-- the reputation of a faction the character has not met: the factions that start hostile, the Aldor
-- and the Scryers by race (Questie's QuestieReputation), neutral for the rest
local START_HOSTILE = { [87] = true, [576] = true, [910] = true, [941] = true, [970] = true, [978] = true,
    [1015] = true, [1119] = true }
function L.unmetStanding(factionId, race)
    race = race or H.player.race
    if START_HOSTILE[factionId] then return -36000 end
    if factionId == 932 then return (race == "Draenei" and 3500) or (race == "BloodElf" and -3500) or 0 end
    if factionId == 934 then return (race == "BloodElf" and 3500) or (race == "Draenei" and -3500) or 0 end
    return 0
end

-- the player's reputation for a quest's limit: the listed value, the start of an unmet faction, or
-- nil while a collapsed header may hide the faction
local function LimitStanding(r)
    local v = Standing(r[3])
    if v then return v end
    if FactionsHidden() then return nil end
    return L.unmetStanding(r[1])
end

-- why the character cannot take the quest now (nil: it can), by the spec's rules
function L.NotAvailableReason(id)
    local q = ns.quests[id]
    if not q then return "nodata" end
    if q.ev then return "event" end
    local pf = ns.playerFaction
    if q.fa and q.fa ~= pf then return "faction" end
    if q.cl and band(q.cl, ns.CLASS_BITS[H.player.class]) == 0 then return "class" end
    if q.rc and band(q.rc, ns.RACE_BITS[H.player.race]) == 0 then return "race" end
    local level = H.player.level
    local req = q.rl or q.lv
    if req and req > level then return "level" end
    if q.lv and q.lv < level - 7 then return "grey" end
    -- (rank 0: the skill itself)
    if q.sk and SkillRank(ns.PROFESSION_NAME[q.sk[1]]) < math.max(q.sk[2], 1) then return "skill" end
    if q.mr then
        local v = LimitStanding(q.mr)
        if (v and v < q.mr[2]) or (not v and q.mr[2] > 0) then return "minrep" end
    end
    if q.xr then
        local v = LimitStanding(q.xr)
        if v and v >= q.xr[2] then return "maxrep" end
    end
    local st = ns.Status(id, pf)
    if st ~= "available" then return st end
    return nil
end

-- the header a quest is listed under in "Available now": its zone; a quest of a QuestSort (zn is
-- not a zone: "Death Knight", "Cooking"; or a QuestSort's zone of the zone list, "Tournament", with
-- a negative ID) under its quest giver's zone, else the QuestSort's name
local zoneNames
function L.availableZone(q)
    if not zoneNames then
        zoneNames = {}
        for _, z in ipairs(ns.zones) do if z.id > 0 then zoneNames[z.name] = true end end
    end
    if q.zn and (q.zk or zoneNames[q.zn]) then return q.zn end
    if q.st and q.st[1] ~= "item" and q.st[3] then return q.st[3] end
    return q.zn or "Other"
end

-- the quests that are available now by L.NotAvailableReason, as a set
function L.availableSet()
    local set, n = {}, 0
    for id in pairs(ns.quests) do
        if L.NotAvailableReason(id) == nil then set[id] = true n = n + 1 end
    end
    return set, n
end

-- a quest that fails only on `reason`: L.NotAvailableReason gives it, and the quest record
-- passes `pred` (optional)
function L.onlyFailing(reason, pred)
    return L.findQuest(function(q, id)
        return L.NotAvailableReason(id) == reason and (not pred or pred(q, id))
    end)
end

-- the server's completed list now: these IDs (and QUEST_QUERY_COMPLETE as its answer)
function L.setCompleted(ids)
    H.SetCompleted(ids)
    fire("QUEST_QUERY_COMPLETE")
end

-- a level up to `n` (levels only go up: nothing happens when the player is there already)
function L.levelTo(n)
    if H.player.level < n then
        H.SetLevel(n)
        tick()
    end
end

-- ---------------------------------------------------------------- checks
-- a row button shows its data row: the name, the colour and the steps ("k/n", empty for a quest
-- alone); headers and section rows their name and count
function L.checkRow(b)
    local r = b.data
    ok(r, "a shown row has data")
    if r.headerRow then
        eq(plain(b.text:GetText()), r.title, "header row text")
        eq(L.rgb(b.text), { 1, 0.82, 0 }, "header rows are gold")
        eq(b.steps:GetText(), tostring(r.count), "the header's quest count")
    elseif r.sectionRow then
        has(plain(b.text:GetText()), ns.Section(r.cat, r.key).name, "section row text")
        eq(L.rgb(b.text), { 1, 0.82, 0 }, "section rows are gold")
        eq(b.steps:GetText(), tostring(r.count), "the section's quest count")
    elseif r.id and ns.quests[r.id] then
        local q = ns.quests[r.id]
        if not r.inst then has(plain(b.text:GetText()), q.n, "the row shows the quest's name") end
        eq(L.rgb(b.text), L.color(L.expectedColorName(r.id)), "colour of " .. r.id .. " " .. q.n)
        local step, steps = ns.Chain.Steps(r.id, ns.ChainOpts())
        if step and steps > 1 then eq(b.steps:GetText(), step .. "/" .. steps, "steps of " .. r.id)
        else eq(b.steps:GetText() or "", "", "no steps for a quest alone") end
    end
end

-- the visible rows show what List.Data() has
function L.checkVisibleRows()
    for _, b in ipairs(L.shownRows()) do L.checkRow(b) end
end

-- the graph and the details show quest `id`
function L.checkShown(id)
    eq(ns.state.root, id, "the graph shows the quest")
    local card = ns.Graph.CardOf(id)
    ok(card and card:IsVisible(), "its card is in view")
    eq(ns.Details.shown, id, "the details show it")
    eq(ns.Details.lines[1], ns.quests[id].n, "details title")
end

-- Chain.Build for every quest with these option sets: no error, the root a node, the same numbers
-- as Chain.Steps, every card inside the graph. Returns the number of builds and the slowest one.
function L.buildAll(optionSets)
    local clock = os.clock
    local built, worst, worstId = 0, 0, nil
    local W, Hh = ns.Chain.NODE_W, ns.Chain.NODE_H
    for _, id in ipairs(L.sortedIDs()) do
        for _, opts in ipairs(optionSets) do
            local t0 = clock()
            local g = ns.Chain.Build(id, opts)
            local dt = clock() - t0
            if dt > worst then worst, worstId = dt, id end
            if not (g and g.byId[id]) then fail("no graph with its root for " .. id) end
            local step, steps, count = ns.Chain.Steps(id, opts)
            if step ~= g.byId[id].step or steps ~= g.steps or count ~= g.nodeCount then
                fail("Chain.Steps and Chain.Build disagree for " .. id)
            end
            for _, n in ipairs(g.nodes) do
                if not (n.x >= 0 and n.y >= 0 and n.x + W <= g.width and n.y + Hh <= g.height) then
                    fail("a card outside the graph of " .. id)
                end
            end
            built = built + 1
        end
    end
    return built, worst, worstId
end

-- the number of LoadAddOn("QuestsInChains_Data") calls so far
function L.dataLoads()
    local n = 0
    for _, name in ipairs(H.loadAddOnCalls) do
        if name == "QuestsInChains_Data" then n = n + 1 end
    end
    return n
end

-- no globals but the addon's own
function L.checkGlobals()
    local allowed = {
        QuestsInChainsDB = true, SLASH_QUESTSINCHAINS1 = true, SLASH_QUESTSINCHAINS2 = true,
        BINDING_HEADER_QUESTSINCHAINS = true, BINDING_NAME_QUESTSINCHAINS_TOGGLE = true,
    }
    for name, src in pairs(H.newGlobals) do
        if src:find("^QuestsInChains") then
            ok(allowed[name] or name:find("^QuestsInChains"), "global " .. name .. " made by " .. src)
        end
    end
end

return L
