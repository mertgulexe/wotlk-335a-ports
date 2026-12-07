-- tests_v2_dk.lua: QuestsInChains 2.0 for a level 58 blood elf death knight in the Scarlet
-- Enclave, with saved variables of version 2 that name sections the data does not have (a zone, an
-- event) next to good ones. Run: python run_tests.py tests_v2_dk.lua

local ns = H.Boot{
    addons = { "QuestsInChains" },
    player = { level = 58, class = "DEATHKNIGHT", race = "BloodElf", zone = "Plaguelands: The Scarlet Enclave" },
    saved = { QuestsInChainsDB = { version = 2, lastSection = { cat = "class", key = "DEATHKNIGHT" },
        sectionKeys = { class = "DEATHKNIGHT", zone = 999999, event = "no_such_event", faction = 72, profession = "x" },
        sort = "name", myClassOnly = true, hideCompleted = false } },
}
local L = H.LoadLib("v2_lib.lua", ns)
local frame, panel = L.frame, L.panel
local function Q(id) return ns.quests[id] end

test("the saved variables: shapes checked at login, sections once the data loads", function()
    eq(ns.playerFaction, "H")
    eq(ns.playerClass, "DEATHKNIGHT")
    local db = QuestsInChainsDB
    eq(db.lastSection, { cat = "class", key = "DEATHKNIGHT" })
    eq(db.sectionKeys, { class = "DEATHKNIGHT", zone = 999999, event = "no_such_event", faction = 72 },
        "a profession key must be a number: dropped at login")
    eq(db.sort, "name")
    eq(L.dataLoads(), 0)
    slash("/qic")
    tick()
    ok(ns.dataLoaded)
    eq(db.sectionKeys, { class = "DEATHKNIGHT", faction = 72 }, "the zone and the event the data lacks are dropped")
    eq(ns.state.section, { cat = "class", key = "DEATHKNIGHT" }, "restored: the death knight's quests")
    eq(plain(panel().catButton.text:GetText()), "Class quests")
    eq(plain(panel().sectionButton.text:GetText()), "Death Knight")
    has(panel().sortButton.text:GetText(), "Name")
    -- the faction section is kept; the zone category falls back on the player's zone
    L.chooseCategory("faction")
    eq(ns.state.section.key, 72)
    L.chooseCategory("event")
    ok(ns.Section("event", ns.state.section.key), "an event section")
    L.chooseCategory("zone")
    -- (the Enclave has no zone section: all its quests are of the QuestSort "Death Knight")
    eq(ns.ZoneByName("Plaguelands: The Scarlet Enclave"), nil)
    eq(ns.state.section.key, ns.zones[1].id, "no section for the player's zone: the first zone")
end)

test("the death knight's quests: rows by name, colours and steps", function()
    L.cleanView()
    L.chooseSection("class", "DEATHKNIGHT")
    L.chooseSort("name")
    local want = L.ExpectedRows("class", "DEATHKNIGHT")
    ok(#want > 30, "death knight quests: " .. #want)
    local ids = L.rowIDs()
    eq(#ids, #want)
    for k = 2, #ids do
        ok(Q(ids[k - 1]).n:lower() <= Q(ids[k]).n:lower(), "by name at " .. k)
    end
    for k = 1, #ns.List.Data() do L.checkRow(L.rowButton(k)) end
    -- the starting quest's chain is long; its card and details show
    local first = L.findQuest(function(q) return q.n == "In Service Of The Lich King" end)
    ok(first, "the first death knight quest")
    slash("/qic " .. first)
    L.checkShown(first)
    eq(ns.state.section, { cat = "class", key = "DEATHKNIGHT" }, "the class section stays")
    local _, steps = ns.Chain.Steps(first, ns.ChainOpts())
    ok(steps and steps > 10, "a long chain: " .. tostring(steps))
    -- the Scarlet Enclave is not on the world map: no waypoint buttons even with TomTom
    H.InstallTomTom()
    slash("/qic " .. first)
    eq(#ns.Details.waypointRows, 0, "no waypoint for a place off the world map")
    H.RemoveTomTom()
end)

test("Available now: the Enclave first; quests of the other classes and the Alliance are not", function()
    L.cleanView()
    L.setCompleted({})
    L.chooseCategory("available")
    advance(1)
    local want, n = L.availableSet()
    local got = {}
    for _, id in ipairs(L.rowIDs()) do got[id] = true end
    for id in pairs(want) do if not got[id] then fail("missing: " .. id .. " " .. Q(id).n) end end
    for id in pairs(got) do if not want[id] then fail("listed but " .. tostring(L.NotAvailableReason(id)) .. ": " .. id) end end
    ok(n > 0)
    local data = ns.List.Data()
    eq(data[1].title, "Plaguelands: The Scarlet Enclave", "the current zone first")
    -- the death knights' quests have the QuestSort "Death Knight" as zn: listed under their quest
    -- giver's zone instead
    for _, r in ipairs(data) do
        if r.headerRow then ok(r.title ~= "Death Knight", "no header for the QuestSort") end
    end
    -- the chain moves on as quests are completed
    local first = L.findQuest(function(q) return q.n == "In Service Of The Lich King" end)
    ok(got[first], "the first quest is available")
    local nextOne
    for _, id in ipairs(ns.Chain.ChildrenOf(first) or {}) do nextOne = nextOne or id end
    L.setCompleted({ first })
    advance(1)
    local got2 = {}
    for _, id in ipairs(L.rowIDs()) do got2[id] = true end
    ok(not got2[first], "completed: gone")
    if nextOne and L.NotAvailableReason(nextOne) == nil then ok(got2[nextOne], "the next quest of the chain is available") end
    L.setCompleted({})
end)

test("Chain.Build for every quest with the death knight's filters", function()
    ok(ns.EnsureData())
    ok(#L.sortedIDs() > 8000)
    local built, worst, id = L.buildAll({ ns.ChainOpts("H"), { faction = "H" } })
    eq(built, #L.sortedIDs() * 2)
    ok(worst < 0.05, "worst chain " .. worst * 1000 .. " ms (" .. tostring(id) .. ")")
end)

test("no globals beyond its own", function()
    L.checkGlobals()
end)
