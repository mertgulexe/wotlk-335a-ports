-- tests_v2_draenei.lua: QuestsInChains 2.0 for a level 62 draenei paladin in Shattrath City after a
-- /reload: a quest log header collapsed before it (the client keeps it collapsed) and the
-- character's saved memory of its quests. The reputations of factions the character has not met
-- (the draenei start friendly with the Aldor and hostile with the Scryers), the one-time world
-- events (the AQ War Effort, the Scourge Invasion) and the quests nobody can take. Run:
-- python run_tests.py tests_v2_draenei.lua

local FACTIONS = { { header = true, name = "Alliance" }, { name = "Exodar", value = 3000 },
    { header = true, name = "The Burning Crusade" }, { name = "Honor Hold", value = 3000 } }
local ns = H.Boot{
    addons = { "QuestsInChains" },
    player = { level = 62, class = "PALADIN", race = "Draenei", zone = "Shattrath City" },
    saved = { QuestsInChainsCharDB = { headerQuests = { Zangarmarsh = { [9747] = true }, ["Gone"] = { [1] = true },
        [5] = { [2] = true }, Bad = "x" } } },
    questLog = { { header = true, title = "Zangarmarsh", collapsed = true }, { title = "The Umbrafen Tribe", level = 62, id = 9747 } },
    factions = FACTIONS,
}
local L = H.LoadLib("v2_lib.lua", ns)
local frame, panel = L.frame, L.panel
local function Q(id) return ns.quests[id] end
local function inRows(id)
    for _, x in ipairs(L.rowIDs()) do if x == id then return true end end
    return false
end

-- Available now against the spec's rules (v2_lib's), every quest
local function checkAvailable()
    advance(1)
    local want = L.availableSet()
    local got = {}
    for _, id in ipairs(L.rowIDs()) do got[id] = true end
    for id in pairs(want) do if not got[id] then fail("missing: " .. id .. " " .. Q(id).n) end end
    for id in pairs(got) do
        if not want[id] then fail("listed but " .. tostring(L.NotAvailableReason(id)) .. ": " .. id .. " " .. Q(id).n) end
    end
end

test("after a /reload: a quest under a header the client kept collapsed is still in the quest log", function()
    eq(ns.playerFaction, "A")
    eq(ns.playerRace, "Draenei")
    ok(ns.active[9747], "remembered from before the /reload: in the quest log")
    eq(ns.Status(9747), "active")
    eq(QuestsInChainsCharDB.headerQuests, { Zangarmarsh = { [9747] = true } },
        "checked at login; a header the log does not have any more is forgotten")
    L.openWindow()
    L.chooseCategory("available")
    checkAvailable()
    ok(not inRows(9747), "not offered: it is in the quest log")
    -- the header opens and closes again: still there
    ExpandQuestHeader(1)
    tick()
    ok(ns.active[9747])
    CollapseQuestHeader(1)
    tick()
    ok(ns.active[9747])
    -- turned in: the server's list has it, the memory lets it go
    L.setCompleted({ 9747 })
    H.SetQuestLog({ { header = true, title = "Zangarmarsh", collapsed = true } })
    tick()
    eq(ns.Status(9747), "completed")
    eq(QuestsInChainsCharDB.headerQuests.Zangarmarsh, {})
    H.SetQuestLog({})
    L.setCompleted({})
    tick()
end)

test("reputations of factions not met yet: their starting values (race, below neutral)", function()
    L.openWindow()
    H.SetFactions(FACTIONS)
    L.chooseCategory("available")
    checkAvailable()
    -- the draenei start at Friendly (3500) with the Aldor, Hostile (-3500) with the Scryers
    eq(ns.UnmetStanding(932), 3500)
    eq(ns.UnmetStanding(934), -3500)
    eq(L.NotAvailableReason(10412), "minrep", "Firewing Signets needs the Scryers at Neutral")
    ok(not ns.IsAvailableNow(10412) and not inRows(10412))
    eq(L.NotAvailableReason(10017), "maxrep", "Strained Supplies: only below Neutral with the Aldor")
    ok(not ns.IsAvailableNow(10017) and not inRows(10017))
    -- factions that start below neutral (Sporeggar, the Brood of Nozdormu)
    eq(ns.UnmetStanding(970), -36000)
    ok(not ns.IsAvailableNow(9919) and not inRows(9919), "Sporeggar needs Sporeggar at Neutral")
    ok(not ns.IsAvailableNow(8747), "The Path of the Protector needs the Brood at Neutral")
    -- met, at Neutral: Sporeggar is offered (when nothing else stands in the way)
    H.SetFactions({ { header = true, name = "The Burning Crusade" }, { name = "Sporeggar", value = 0 } })
    checkAvailable()
    eq(inRows(9919), L.NotAvailableReason(9919) == nil)
    eq(L.NotAvailableReason(9919) ~= "minrep", true, "Sporeggar at Neutral is enough")
    -- a collapsed header may hide a known faction: a minimum of Neutral is not held against the quest
    H.SetFactions({ { header = true, name = "Alliance" }, { name = "Exodar", value = 3000 },
        { header = true, name = "The Burning Crusade", collapsed = true }, { name = "Sporeggar", value = 5000 } })
    checkAvailable()
    ok(L.NotAvailableReason(9919) ~= "minrep", "Sporeggar under a collapsed header")
    eq(inRows(9919), L.NotAvailableReason(9919) == nil)
    ok(L.NotAvailableReason(10412) ~= "minrep", "nor the Scryers' Neutral")
    -- other races (the starting values only; ns.playerRace is the client's)
    local race = ns.playerRace
    ns.playerRace = "BloodElf"
    eq({ ns.UnmetStanding(932), ns.UnmetStanding(934) }, { -3500, 3500 })
    ns.playerRace = "Human"
    eq({ ns.UnmetStanding(932), ns.UnmetStanding(934), ns.UnmetStanding(72) }, { 0, 0, 0 })
    H.SetFactions(FACTIONS)
    fire("UPDATE_FACTION")
    ok(not ns.IsAvailableNow(10017), "a human at Neutral with the Aldor: Strained Supplies is not offered")
    ok(not ns.IsAvailableNow(10024), "nor Voren'thal's Visions (Scryers)")
    ns.playerRace = race
    eq(L.unmetStanding(932, "Human"), 0)
    H.SetFactions(FACTIONS)
    checkAvailable()
end)

test("the AQ War Effort and the Scourge Invasion are world events; quests nobody can take are not in the data", function()
    L.openWindow()
    L.chooseCategory("available")
    checkAvailable()
    local events = {
        [8795] = "Ahn'Qiraj War Effort", [8796] = "Ahn'Qiraj War Effort", [8811] = "Ahn'Qiraj War Effort",
        [9154] = "Scourge Invasion", [9292] = "Scourge Invasion", [9247] = "Scourge Invasion",
        [12775] = "Scourge Invasion", [12774] = "Scourge Invasion", -- (the follow-up only it leads to)
        [11976] = "Midsummer", -- Ice Shards, with Ahune
    }
    for id, name in pairs(events) do
        ok(Q(id) and Q(id).ev, id .. " is a world event quest")
        eq(ns.EventOf(id) and ns.EventOf(id).name, name, id .. "'s event")
        ok(not ns.IsAvailableNow(id), id .. " is not offered")
        ok(not inRows(id))
    end
    for _, e in ipairs(ns.sections.event) do
        ok(e.name ~= "Seasonal", "no event called Seasonal")
    end
    -- the dungeon finder's and the world event dungeons' tracking quests, the tournament's markers,
    -- the test quest, removed and broken quests
    for _, id in ipairs({ 24788, 24789, 24790, 24791, 24881, 24896, 24922, 24923, 25482, 25483, 25484,
        13686, 13687, 13700, 13701, 14200, 13997, 25306, 10383, 13299, 11558 }) do
        eq(Q(id), nil, id .. " is not in the data")
    end
    eq(ns.ZoneByName("Designer Island"), nil)
end)

test("level 80: the daily dungeon quests without a quest giver are offered, the internal ones are gone", function()
    L.openWindow()
    L.levelTo(80)
    H.SetZone("Dalaran")
    L.chooseCategory("available")
    checkAvailable()
    ok(inRows(13245), "Proof of Demise: Ingvar the Plunderer (no quest giver in the data, a real daily)")
    -- the Argent Tournament's quests (a zone of the zone list, of a QuestSort): under their quest
    -- giver's zone (Icecrown), as the other QuestSorts' quests
    local tournament, header = 0, nil
    for _, r in ipairs(ns.List.Data()) do
        if r.headerRow then header = r.title end
        if r.id and Q(r.id).n:find("Random", 1, true) then fail("a dungeon finder tracking quest: " .. r.id) end
        local st = r.id and Q(r.id).st
        if r.id and Q(r.id).zn == "Tournament" and st and st[1] ~= "item" and st[3] then
            tournament = tournament + 1
            eq(header, st[3], r.id .. " under its quest giver's zone")
        end
    end
    ok(tournament > 0, "Argent Tournament quests are offered: " .. tournament)
end)

test("Chain.Build with the paladin's filters", function()
    ok(ns.EnsureData())
    local built, worst, id = L.buildAll({ ns.ChainOpts("A") })
    eq(built, #L.sortedIDs())
    ok(worst < 0.05, "worst chain " .. worst * 1000 .. " ms (" .. tostring(id) .. ")")
end)

test("no globals beyond its own", function()
    L.checkGlobals()
end)
