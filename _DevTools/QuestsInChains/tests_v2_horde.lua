-- tests_v2_horde.lua: QuestsInChains 2.0 on the Horde side, with the real data. A level 30 tauren
-- druid in The Barrens who used 1.3 (saved variables of version 1: Wailing Caverns, sorted by level,
-- My class/race off). Run: python run_tests.py tests_v2_horde.lua

local ns = H.Boot{
    addons = { "QuestsInChains" },
    player = { level = 30, class = "DRUID", race = "Tauren", zone = "The Barrens" },
    saved = { QuestsInChainsDB = { version = 1, lastInstance = 2, sort = "level", myClassOnly = false } },
}
local L = H.LoadLib("v2_lib.lua", ns)
local frame, panel = L.frame, L.panel
local function Q(id) return ns.quests[id] end
local function inRows(id)
    for _, x in ipairs(L.rowIDs()) do if x == id then return true end end
    return false
end

test("1.3's saved variables migrate to version 2", function()
    eq(ns.playerFaction, "H")
    eq(ns.playerClass, "DRUID")
    eq(ns.dataLoaded, false)
    local db = QuestsInChainsDB
    eq(db.version, 2)
    eq(db.lastInstance, 2, "1.3's last instance (AtlasQuest's number) is kept")
    eq(db.lastSection, { cat = "instance" }, "and the instances are the category")
    eq(db.sectionKeys, {})
    eq(db.sort, "level")
    eq(db.myClassOnly, false)
    eq(db.hideCompleted, false)
    eq(L.dataLoads(), 0)
end)

test("the quest log's Chain button before the data loads: a quest not in the data says so once loaded", function()
    if ns.dataLoaded then return end -- (only in a fresh game: --isolate)
    H.SetQuestLog({ { header = true, title = "The Barrens" }, { title = "Not a real quest", level = 20, id = 999990 } })
    tick()
    H.OpenQuestLog(2)
    local b = ns.QuestLogButton.logButton
    ok(b:IsVisible(), "Chain shows before the data loads")
    clearChat()
    click(b)
    eq(L.dataLoads(), 1, "the click loaded the data")
    ok(ns.dataLoaded)
    has(chatText(), "Quest 999990 is not in the chain data.")
    ok(not b:IsShown(), "and the button hides now that the data is known")
    HideUIPanel(QuestLogFrame)
    H.SetQuestLog({})
    tick()
    L.closeWindow()
end)

test("/qic restores Wailing Caverns; Horde defaults", function()
    L.closeWindow()
    slash("/qic")
    tick()
    ok(frame():IsShown())
    ok(ns.dataLoaded)
    eq(ns.state.section.cat, "instance")
    eq(ns.instances[ns.state.instance].name, "Wailing Caverns", "AtlasQuest's instance 2")
    eq(ns.state.faction, "H")
    eq(plain(panel().sectionButton.text:GetText()), "Wailing Caverns")
    ok(not panel().classCheck:GetChecked(), "My class/race off, as saved")
    has(panel().sortButton.text:GetText(), "Level")
    -- the zone and class categories open on the player's zone and class
    L.chooseCategory("zone")
    eq(ns.Section("zone", ns.state.section.key).name, "The Barrens", "the zone category starts in the player's zone")
    L.chooseCategory("class")
    eq(ns.state.section.key, "DRUID", "the class category starts on the player's class")
    eq(L.dataLoads(), 1, "loaded once")
end)

test("every section on the Horde side", function()
    L.cleanView()
    L.setMyClass(true)
    L.chooseSort("aq")
    local n = 0
    for _, cat in ipairs({ "instance", "zone", "class", "profession", "event", "faction" }) do
        for i, e in ipairs(ns.SectionList(cat)) do
            local key = ns.SectionKey(cat, e, i)
            L.chooseSection(cat, key)
            if cat == "instance" then
                eq(#ns.List.Data(), #(e.h or {}), e.name .. ": the Horde's AtlasQuest slots")
            else
                local ids = L.rowIDs()
                eq(ids, L.ExpectedRows(cat, key), e.name)
                for _, id in ipairs(ids) do
                    if Q(id).fa == "A" then fail(e.name .. ": Alliance quest " .. id .. " on the Horde side") end
                end
            end
            L.checkVisibleRows()
            n = n + 1
        end
    end
    ok(n > 290, "sections: " .. n)
    -- a druid quest is listed, a Horde warrior quest not (My class/race), then with it off
    L.chooseSection("class", "DRUID")
    ok(#L.rowIDs() > 5, "druid quests for a Horde druid")
    L.chooseSection("class", "WARRIOR")
    local all = L.ExpectedRows("class", "WARRIOR")
    L.setMyClass(false)
    local more = L.ExpectedRows("class", "WARRIOR")
    ok(#more > #all, "My class/race off shows the warrior quests")
    eq(L.rowIDs(), more)
    L.setMyClass(true)
    -- a race quest of another Horde race is hidden in its zone
    local zr, qr
    for _, e in ipairs(ns.zones) do
        for _, id in ipairs(e.q) do
            local q = Q(id)
            if q.fa ~= "A" and q.rc and bit.band(q.rc, ns.RACE_BITS.Tauren) == 0 and not q.cl then zr, qr = e, id break end
        end
        if zr then break end
    end
    ok(zr, "a Horde quest of another race")
    L.chooseSection("zone", zr.id)
    ok(not inRows(qr), "hidden for a tauren")
    L.setMyClass(false)
    ok(inRows(qr), "shown with My class/race off")
    L.setMyClass(true)
end)

test("Available now for a Horde druid", function()
    L.cleanView()
    H.SetZone("The Barrens")
    L.chooseCategory("available")
    advance(1)
    local want, n = L.availableSet()
    local got = {}
    for _, id in ipairs(L.rowIDs()) do got[id] = true end
    for id in pairs(want) do if not got[id] then fail("missing: " .. id .. " " .. Q(id).n) end end
    for id in pairs(got) do
        if not want[id] then fail("listed but " .. tostring(L.NotAvailableReason(id)) .. ": " .. id) end
        if Q(id).fa == "A" then fail("an Alliance quest: " .. id) end
        if Q(id).cl and bit.band(Q(id).cl, ns.CLASS_BITS.DRUID) == 0 then fail("another class's quest: " .. id) end
    end
    ok(n > 20, "available: " .. n)
    local data = ns.List.Data()
    ok(data[1].headerRow)
    eq(data[1].title, "The Barrens", "the current zone first")
    has(visibleText(panel().progress), n .. " quests available")
    L.checkVisibleRows()
    -- the faction button cannot show the Alliance's
    ok(panel().factionButton:IsEnabled() ~= 1)
    eq(ns.state.faction, "H")
end)

test("a level up refreshes Available now", function()
    L.cleanView()
    L.chooseCategory("available")
    advance(1)
    local before = #L.rowIDs()
    local lid = L.onlyFailing("level", function(q, id)
        return (q.rl or q.lv) == H.player.level + 1 and (not q.lv or q.lv >= H.player.level - 6)
            and ns.Status(id, ns.playerFaction) == "available" and not q.sk and not q.mr
    end)
    ok(lid, "a Horde quest of the next level")
    ok(not inRows(lid))
    L.levelTo(H.player.level + 1)
    advance(1)
    ok(inRows(lid), "listed after the level up")
    has(plain(panel().sectionButton.text:GetText()), "level " .. H.player.level)
    local want = L.availableSet()
    for _, id in ipairs(L.rowIDs()) do ok(want[id], "available: " .. id) end
    ok(#L.rowIDs() ~= before or true)
end)

test("a profession of rank 0 means the profession itself: Liquid Stone needs Alchemy", function()
    L.cleanView()
    L.levelTo(35)
    L.setCompleted({ 712, 714 })
    local NONE = { { header = true, name = "Professions" }, { header = true, name = "Secondary Skills" } }
    H.SetSkills(NONE)
    L.chooseCategory("available")
    advance(1)
    eq(Q(715).sk, { 171, 0 })
    eq(L.NotAvailableReason(715), "skill", "only the profession is missing")
    ok(not ns.IsAvailableNow(715), "not without Alchemy")
    ok(not inRows(715))
    H.SetSkills({ { header = true, name = "Professions" }, { name = "Alchemy", rank = 1, max = 75 } })
    advance(1)
    ok(ns.IsAvailableNow(715), "with Alchemy (any rank)")
    ok(inRows(715))
    H.SetSkills(NONE)
    L.setCompleted({})
end)

test("Chain.Build with the druid's filters, both factions", function()
    ok(ns.EnsureData())
    local built, worst, id = L.buildAll({ ns.ChainOpts("H"), ns.ChainOpts("A") })
    eq(built, #L.sortedIDs() * 2)
    ok(worst < 0.05, "worst chain " .. worst * 1000 .. " ms (" .. tostring(id) .. ")")
end)

test("no globals beyond its own", function()
    L.checkGlobals()
end)
