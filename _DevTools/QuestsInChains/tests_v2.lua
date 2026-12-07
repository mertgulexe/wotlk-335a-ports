-- tests_v2.lua: QuestsInChains 2.0 end to end, with the real QuestsInChains_Data, in the WoW 3.3.5a
-- harness. Run: python run_tests.py tests_v2.lua
--
-- The file's top level boots the game: a level 18 human warrior in Westfall (Alliance), first
-- login (no saved variables), QuestsInChains loaded and QuestsInChains_Data not. The tests then
-- run in order in that one game; each brings the window into the state it needs, so they also
-- pass one by one (run_tests.py --isolate). Levels only go up, so tests that need a quest of some
-- level look for one relative to the player's level.
--
-- The second half runs the 1.3 smoke tests (tests_v1.lua) on 2.0's "Dungeons & raids": the
-- instances must behave as they did. tests_v2_horde.lua, tests_v2_dk.lua and tests_v2_nodata.lua
-- log in other characters (and one without the data addon).

local ns = H.Boot{
    addons = { "QuestsInChains" },
    player = { level = 18, class = "WARRIOR", race = "Human", zone = "Westfall" },
}
local L = H.LoadLib("v2_lib.lua", ns)
local frame, panel = L.frame, L.panel
local dataEvents = 0
ns.On("DATA", function() dataEvents = dataEvents + 1 end)
local perf = {} -- measurements, printed by the "performance" test

local DEFAULT_SKILLS = { { header = true, name = "Professions" }, { header = true, name = "Secondary Skills" } }
local DEFAULT_FACTIONS = { { header = true, name = "Alliance" }, { name = "Stormwind", value = 3000 } }

local function Q(id) return ns.quests[id] end
local function inRows(id)
    for _, x in ipairs(L.rowIDs()) do if x == id then return true end end
    return false
end
local function westfall() return ns.ZoneByName("Westfall") end

-- ---------------------------------------------------------------- loading on demand
test("login: nothing loads the data until it is needed", function()
    ok(ns.loggedIn)
    eq(ns.playerFaction, "A")
    eq(ns.playerClass, "WARRIOR")
    eq(ns.state.faction, "A")
    eq(ns.dataLoaded, false, "the data is not loaded at login")
    local rec = H.addons.QuestsInChains_Data
    ok(not (rec and rec.loaded), "QuestsInChains_Data is not loaded")
    eq(L.dataLoads(), 0, "nothing asked for it")
    eq(next(ns.quests), nil, "no quests yet")
    eq(#ns.instances, 0)
    eq(#ns.zones, 0)
    eq(#ns.sections.class, 0)
    ok(QuestsInChainsDB, "saved variables created at ADDON_LOADED")
    eq(QuestsInChainsDB.version, 2)
    eq(QuestsInChainsDB.lastSection, { cat = "instance" }, "the default category: the instances")
    ok(ns.HasQuest(12345), "before the data loads every quest ID may be in it")
    ok(not ns.HasQuest(nil))
    ok(not ns.HasQuest("12"))
    ok(QuestsInChainsMinimapButton:IsVisible(), "the minimap button shows")
    -- the game goes on: events, time, the minimap button's tooltip, slash commands that need no data
    fire("QUEST_LOG_UPDATE")
    fire("SKILL_LINES_CHANGED")
    fire("UPDATE_FACTION")
    H.SetZone("Westfall")
    advance(2)
    hover(QuestsInChainsMinimapButton)
    leave()
    slash("/qic help")
    slash("/qic minimap")
    slash("/qic minimap")
    -- the quest log's Chain button shows before the data loads (every quest may have data)
    H.SetQuestLog({ { header = true, title = "Westfall" }, { title = "The People's Militia", level = 12, id = 12 },
        { title = "Not a real quest", level = 10, id = 999990 } })
    tick()
    H.OpenQuestLog(2)
    local b = ns.QuestLogButton.logButton
    ok(b:IsVisible(), "Chain shows in the quest log")
    H.OpenQuestLog(3)
    ok(b:IsVisible(), "also for a quest the data may not have")
    HideUIPanel(QuestLogFrame)
    H.SetQuestLog({})
    tick()
    eq(ns.dataLoaded, false, "still not loaded")
    eq(L.dataLoads(), 0)
end)

test("/qic opens the window and loads the data exactly once", function()
    local before = L.dataLoads()
    if not ns.dataLoaded then
        L.closeWindow()
        collectgarbage("collect")
        local m0 = collectgarbage("count")
        local t0 = os.clock()
        slash("/qic")
        perf.open = os.clock() - t0
        collectgarbage("collect")
        perf.openMem = collectgarbage("count") - m0
        eq(L.dataLoads(), before + 1, "one LoadAddOn")
        eq(dataEvents, 1, "one DATA event")
        -- nothing saved: the instances, the first one
        eq(ns.state.section.cat, "instance")
        eq(ns.state.instance, 1)
        eq(plain(panel().catButton.text:GetText()), "Dungeons & raids")
        eq(plain(panel().sectionButton.text:GetText()), ns.instances[1].name)
    else
        L.openWindow()
    end
    before = L.dataLoads()
    ok(frame():IsShown(), "/qic shows the window")
    ok(ns.dataLoaded)
    eq(ns.DATA_VERSION, 2)
    local n = 0
    for _ in pairs(ns.quests) do n = n + 1 end
    ok(n > 8000, "all quests: " .. n)
    eq(#ns.instances, 87)
    ok(#ns.zones > 90, "zones: " .. #ns.zones)
    eq(#ns.sections.class, 10)
    ok(#ns.sections.profession >= 14)
    ok(#ns.sections.event >= 12)
    ok(#ns.sections.faction >= 50)
    tick()
    has(visibleText(frame()), "Quests in Chains")
    has(visibleText(panel()), "Search")
    -- every other way in: none loads it again
    slash("/qic")
    slash("/qic")
    slash("/qic 12")
    slash("/qic available")
    binding("QUESTSINCHAINS_TOGGLE")
    click(QuestsInChainsMinimapButton)
    ok(ns.OpenQuest(12))
    ok(ns.EnsureData())
    eq(L.dataLoads(), before, "no second LoadAddOn")
    local loaded = 0
    for _, name in ipairs(H.loadOrder) do if name == "QuestsInChains_Data" then loaded = loaded + 1 end end
    eq(loaded, 1, "the data addon ran once")
    eq(dataEvents, 1, "and DATA came once")
    L.closeWindow()
end)

test("the data: references resolve, sections are sound, instances and 1.3's quests are unchanged", function()
    ok(ns.EnsureData())
    local QQ = ns.quests
    local REFS = { "pre", "one", "lead", "bc", "ex", "nx", "bf", "ps" }
    local KINDS = { npc = true, obj = true, item = true }
    for id, q in pairs(QQ) do
        if type(q.n) ~= "string" or q.n == "" then fail("quest " .. id .. " has no name") end
        for _, f in ipairs(REFS) do
            for _, x in ipairs(q[f] or {}) do
                if not QQ[x] then fail(id .. "." .. f .. " names " .. x .. ", not in the data") end
            end
        end
        for _, x in ipairs(q.xo or {}) do
            if QQ[x] then fail(id .. ".xo names " .. x .. ", which is in the data (ex)") end
        end
        for _, f in ipairs({ "mr", "xr" }) do
            local r = q[f]
            if r and not (type(r[1]) == "number" and type(r[2]) == "number" and type(r[3]) == "string") then
                fail(id .. "." .. f .. " is not { factionId, value, name }")
            end
        end
        for _, f in ipairs({ "st", "en" }) do
            local p = q[f]
            if p and not (KINDS[p[1]] and type(p[2]) == "string") then fail(id .. "." .. f .. " is not a place") end
        end
        if q.ev and not ns.EventOf(id) then fail("event quest " .. id .. " is in no event section") end
    end
    -- sections: keys unique, lists not empty and in the data, level ranges "lo-hi" or "lo"
    for _, cat in ipairs(ns.SECTION_CATS) do
        local keys = {}
        for _, e in ipairs(ns.SectionList(cat)) do
            local key = ns.SectionKey(cat, e)
            ok(key ~= nil and not keys[key], cat .. ": a unique key for " .. tostring(e.name))
            keys[key] = true
            ok(type(e.name) == "string" and e.name ~= "", cat .. " " .. tostring(key) .. " has a name")
            ok(#e.q > 0, cat .. " " .. e.name .. " lists quests")
            for _, id in ipairs(e.q) do
                if not QQ[id] then fail(cat .. " " .. e.name .. " lists " .. id .. ", not in the data") end
                if cat == "event" and not QQ[id].ev then fail("event " .. e.name .. " lists " .. id .. " without ev") end
            end
            if e.lr then like(e.lr, "^%d+%-?%d*$", cat .. " " .. e.name .. " level range") end
            eq(ns.Section(cat, key), e, "ns.Section finds " .. e.name)
        end
    end
    -- zones: by continent, then by name
    for i, z in ipairs(ns.zones) do
        ok(z.cont >= 1 and z.cont <= #ns.CONTINENTS, z.name .. ": a continent")
        local p = ns.zones[i - 1]
        if p then ok(p.cont < z.cont or (p.cont == z.cont and p.name < z.name), "zone order at " .. z.name) end
    end
    -- classes in ns.CLASS_LIST's order, keyed by the class file name
    local order = {}
    for f, b in pairs(ns.CLASS_BITS) do order[#order + 1] = { b, f } end
    table.sort(order, function(a, b) return a[1] < b[1] end)
    for i, e in ipairs(ns.sections.class) do eq(e.key, order[i][2], "class section " .. i) end
    -- the instances and the 1.3 quests: as in 1.3's Data.lua (only xo -> ex for exclusive quests
    -- that are in the data now, and the new fields)
    local old = {}
    local fn = assert(loadstring(H.ReadFile(H.dir .. "/fixtures/qic13/Data.lua")))
    fn("QuestsInChains", old)
    eq(#old.instances, #ns.instances)
    for i, inst in ipairs(old.instances) do eq(ns.instances[i], inst, "instance " .. inst.name) end
    local NEW = { mr = true, xr = true, ev = true }
    local count = 0
    for id, oq in pairs(old.quests) do
        count = count + 1
        local nq = QQ[id]
        ok(nq, "1.3's quest " .. id .. " is in the data")
        for k, v in pairs(oq) do
            if k == "xo" then
                for _, x in ipairs(v) do
                    local found = false
                    for _, y in ipairs(nq.ex or {}) do if y == x then found = true end end
                    for _, y in ipairs(nq.xo or {}) do if y == x then found = true end end
                    ok(found, id .. ": exclusive quest " .. x .. " still listed")
                end
            elseif (k == "st" or k == "en") and v[3] == "Deeprun Tram" then
                -- (1.3 had the Blackrock Mountain NPCs that Questie's AzerothCore fixes put there)
                eq(nq[k][2], v[2], id .. "." .. k .. ": the same NPC")
                ok(nq[k][3] ~= "Deeprun Tram", id .. "." .. k .. ": out of the Deeprun Tram")
            elseif not (k == "ex" and oq.xo) then
                eq(nq[k], v, id .. "." .. k)
            end
        end
        for k in pairs(nq) do
            if oq[k] == nil and not NEW[k] and not (k == "ex" and oq.xo) then fail(id .. " has a new field " .. k) end
        end
    end
    eq(count, 1392)
    -- every quest is in a list (an instance's, a zone's or a section's), so the list can show it
    local listed = {}
    for _, inst in ipairs(ns.instances) do
        for _, side in ipairs({ "a", "h" }) do
            for _, s in ipairs(inst[side] or {}) do if s[2] then listed[s[2]] = true end end
        end
    end
    for _, cat in ipairs(ns.SECTION_CATS) do
        for _, e in ipairs(ns.SectionList(cat)) do
            for _, id in ipairs(e.q) do listed[id] = true end
        end
    end
    for id in pairs(QQ) do
        if not listed[id] then fail("quest " .. id .. " " .. QQ[id].n .. " is in no list") end
    end
    -- the QuestSorts no class, profession or event section has are zones (negative IDs), and the
    -- rest is under "Other quests"
    local tournament = ns.ZoneByName("Tournament")
    ok(tournament and tournament.id < 0 and tournament.cont == 4, "the Argent Tournament: a zone of Northrend")
    ok(ns.SectionHas("zone", tournament.id, 14108), "Get Kraken! is in it")
    ok(ns.SectionHas("zone", ns.ZoneByName("Other quests").id, 24819), "A Change of Heart: under Other quests")
    -- the Blackrock Mountain NPCs are not in the Deeprun Tram (only Monty and Nipsy's quests are)
    for id, q in pairs(QQ) do
        for _, f in ipairs({ "st", "en" }) do
            if q[f] and q[f][3] == "Deeprun Tram" and id ~= 6661 and id ~= 6662 then
                fail(id .. "." .. f .. ": " .. q[f][2] .. " in the Deeprun Tram")
            end
        end
    end
    eq(Q(7487).st, { "npc", "Lothos Riftwaker", "Burning Steppes", 26.4, 24.4 }, "Lothos at the mountain's portal")
    eq(Q(8961).st, { "npc", "Bodley", "Blackrock Mountain" }, "Bodley: inside the mountain, no coordinates")
    -- class sections: class quests only, not the quests closed to one class
    for _, e in ipairs(ns.sections.class) do
        for _, id in ipairs(e.q) do
            local cl = QQ[id].cl
            if cl then
                local n = 0
                for _, c in ipairs(ns.CLASS_LIST) do if bit.band(cl, c[1]) ~= 0 then n = n + 1 end end
                if n > 3 then fail(e.name .. " lists " .. id .. " " .. QQ[id].n .. " of " .. n .. " classes") end
            end
        end
    end
    ok(not ns.SectionHas("class", "WARRIOR", 13682), "Threat From Above is no warrior quest")
    -- level ranges: a long chain counts once (Westfall's level 44 Sweet Amber chain)
    eq(westfall().lr, "10-19")
end)

-- ---------------------------------------------------------------- categories and sections
test("every category opens, and every section of its menu", function()
    L.cleanView()
    click(panel().catButton)
    local entries = L.menuEntries()
    L.closeMenu()
    eq(#entries, #ns.CATEGORIES, "the category menu")
    for i, c in ipairs(ns.CATEGORIES) do eq(entries[i].text, c.name) end
    local shownSections = 0
    for _, c in ipairs(ns.CATEGORIES) do
        L.chooseCategory(c.key)
        eq(plain(panel().catButton.text:GetText()), c.name, "the category button")
        local sb = panel().sectionButton
        if c.key == "available" then
            ok(sb:IsEnabled() ~= 1, "no sections in Available now")
            has(plain(sb.text:GetText()), "Your character, level " .. H.player.level)
        else
            ok(sb:IsEnabled() == 1)
            click(sb)
            local list = L.menuEntries()
            L.closeMenu()
            local names, headers = {}, {}
            for _, e in ipairs(list) do
                if e.header then headers[#headers + 1] = e.text else names[#names + 1] = e.text end
            end
            local sections = ns.SectionList(c.key)
            eq(#names, #sections, c.name .. ": one menu entry per section")
            if c.key == "instance" then
                eq(headers, { "Classic", "The Burning Crusade", "Wrath of the Lich King" }, "expansion headers")
            elseif c.key == "zone" then
                local want = {}
                for _, z in ipairs(ns.zones) do
                    if want[#want] ~= ns.CONTINENTS[z.cont] then want[#want + 1] = ns.CONTINENTS[z.cont] end
                end
                eq(headers, want, "continent headers")
            else
                eq(#headers, 0)
                for i, e in ipairs(sections) do eq(names[i], e.name, c.name .. " menu order") end
            end
            for i, e in ipairs(sections) do
                local key = ns.SectionKey(c.key, e, i)
                L.pick(sb, e.name)
                eq(ns.state.section, { cat = c.key, key = key }, "picked " .. e.name)
                eq(ns.state.instance, c.key == "instance" and key or nil)
                eq(plain(sb.text:GetText()), e.name, "the section button shows " .. e.name)
                eq(sb.level:GetText(), ns.List.LevelText(e), "and its level range")
                local data = ns.List.Data()
                if c.key == "instance" then
                    eq(#data, #(e.a or {}), e.name .. ": one row per AtlasQuest slot")
                    eq(ns.db.lastInstance, e.aq)
                else
                    eq(L.rowIDs(), L.ExpectedRows(c.key, key), e.name .. ": the section's quests")
                    eq(ns.db.sectionKeys[c.key], key, "remembered")
                    eq(ns.db.lastSection, { cat = c.key, key = key })
                end
                eq(#L.shownRows(), math.min(#data, panel().numRows), e.name .. ": rows shown")
                if #data == 0 then ok(findText(panel(), "No quests to show"), e.name .. ": the empty list says so") end
                L.checkVisibleRows()
                shownSections = shownSections + 1
            end
        end
    end
    ok(shownSections > 290, "sections shown: " .. shownSections)
    -- a category opens on its last section again
    local z = westfall()
    L.chooseSection("zone", z.id)
    L.chooseCategory("class")
    L.chooseCategory("zone")
    eq(ns.state.section.key, z.id, "back on Westfall")
end)

test("zone rows: names, level colours, steps; completed white, in the quest log blue", function()
    L.cleanView()
    L.setCompleted({})
    local z = westfall()
    L.chooseSection("zone", z.id)
    local ids = L.rowIDs()
    eq(ids, L.ExpectedRows("zone", z.id))
    ok(#ids > 20, "Westfall has its quests")
    local colours = {}
    for k = 1, #ns.List.Data() do
        local b = L.rowButton(k)
        L.checkRow(b)
        colours[L.expectedColorName(b.data.id)] = true
    end
    local n = 0
    for _ in pairs(colours) do n = n + 1 end
    ok(n >= 3, "Westfall's quests have several level colours at level " .. H.player.level)
    -- completed: white; in the quest log: blue
    local done, active = ids[1], ids[2]
    L.setCompleted({ done })
    H.AcceptQuest(active, Q(active).n, Q(active).lv, "Westfall")
    tick()
    ok(ns.completed[done] and ns.active[active])
    for k, r in ipairs(ns.List.Data()) do
        if r.id == done then eq(L.rgb(L.rowButton(k).text), L.color("white"), "completed: white") end
        if r.id == active then eq(L.rgb(L.rowButton(k).text), L.color("blue"), "in the quest log: blue") end
    end
    L.setCompleted({})
    H.SetQuestLog({})
    tick()
end)

test("clicking zone rows, cards and the details' quest rows", function()
    L.cleanView()
    local z = westfall()
    L.chooseSection("zone", z.id)
    local n = #ns.List.Data()
    for k = 1, n do
        local b = L.rowButton(k)
        local r = b.data
        click(b)
        ok(ns.List.SameRow(ns.state.row, r), "the clicked row is selected")
        ok(b.sel:IsShown(), "and highlighted")
        L.checkShown(r.id)
        ok(findText(ns.UI.right, Q(r.id).n), "the title is visible in the details panel")
    end
    -- the longest chain of the zone: click another card, then a quest of the details
    local best, size = nil, 0
    for _, id in ipairs(L.rowIDs()) do
        local _, _, count = ns.Chain.Steps(id, ns.ChainOpts())
        if count > size then best, size = id, count end
    end
    ok(size >= 3, "a chain of three or more quests")
    for k, r in ipairs(ns.List.Data()) do if r.id == best then click(L.rowButton(k)) break end end
    local target
    for _, card in ipairs(ns.Graph.Cards()) do
        if card:IsVisible() and card.node.id ~= ns.state.selected and H.VisibleRect(card, true) then target = card break end
    end
    ok(target, "a second card in view")
    local id = target.node.id
    hover(target)
    has(tooltip(), "Quest ID: " .. id)
    click(target)
    eq(ns.state.selected, id, "the card is selected")
    eq(ns.state.root, best, "the graph stays")
    eq(ns.Details.shown, id)
    local row
    for _, b in ipairs(ns.Details.questRows) do
        if b:IsVisible() and b.questID ~= id and H.VisibleRect(b, true) then row = b break end
    end
    ok(row, "a quest row in the details")
    local other = row.questID
    click(row)
    eq(ns.Details.shown, other, "the details' quest row selects its quest")
    eq(ns.state.selected, other)
end)

-- ---------------------------------------------------------------- search
test("search: quests of all the data, and sections (instances, zones, categories) that open", function()
    L.cleanView()
    local box = panel().search
    -- a zone
    L.setSearch("westfall")
    local z = westfall()
    local data = ns.List.Data()
    ok(data[1] and data[1].sectionRow, "a section row first")
    eq({ data[1].cat, data[1].key }, { "zone", z.id }, "the zone Westfall")
    local b = L.rowButton(1)
    has(plain(b.text:GetText()), "Westfall")
    has(plain(b.text:GetText()), z.lr, "its level range")
    eq(b.steps:GetText(), tostring(ns.List.SectionCount("zone", z.id, z, "A")), "its number of quests")
    L.checkRow(b)
    hover(b)
    has(tooltip(), "Westfall")
    has(tooltip(), "Eastern Kingdoms")
    leave()
    local quests = 0
    for _, r in ipairs(data) do
        if r.id then
            quests = quests + 1
            has(Q(r.id).n:lower(), "westfall", "a quest row matches")
        end
    end
    ok(quests > 0, "and quests named after it")
    click(b)
    eq(ns.state.section, { cat = "zone", key = z.id }, "the section row opens the zone")
    eq(box:GetText(), "", "and ends the search")
    eq(L.rowIDs(), L.ExpectedRows("zone", z.id))
    -- an instance (as in 1.3: first)
    L.setSearch("deadmines")
    data = ns.List.Data()
    ok(data[1].sectionRow and data[1].cat == "instance", "the instance first")
    eq(ns.instances[data[1].key].name, "Deadmines")
    click(L.rowButton(1))
    eq(ns.state.section.cat, "instance")
    eq(ns.instances[ns.state.instance].name, "Deadmines")
    -- "stormwind": the city (a zone) before the faction; the faction's row opens it
    L.setSearch("stormwind")
    local cats = {}
    for k, r in ipairs(ns.List.Data()) do
        if r.sectionRow then cats[#cats + 1] = r.cat .. ":" .. ns.Section(r.cat, r.key).name end
    end
    has(cats, "zone:Stormwind City")
    has(cats, "faction:Stormwind")
    local zi, fi
    for i, c in ipairs(cats) do
        if c == "zone:Stormwind City" then zi = i end
        if c == "faction:Stormwind" then fi = i end
    end
    ok(zi < fi, "zones come before factions")
    for k, r in ipairs(ns.List.Data()) do
        if r.sectionRow and r.cat == "faction" then click(L.rowButton(k)) break end
    end
    eq(ns.state.section, { cat = "faction", key = 72 })
    eq(L.rowIDs(), L.ExpectedRows("faction", 72))
    -- a world event, a class, a profession
    for _, t in ipairs({ { "lunar fest", "event", "lunar_festival" }, { "warrior", "class", "WARRIOR" },
        { "alchemy", "profession", 171 } }) do
        L.setSearch(t[1])
        local k0
        for k, r in ipairs(ns.List.Data()) do
            if r.sectionRow and r.cat == t[2] and r.key == t[3] then k0 = k break end
        end
        ok(k0, "a section row for '" .. t[1] .. "'")
        L.checkRow(L.rowButton(k0))
        click(L.rowButton(k0))
        eq(ns.state.section, { cat = t[2], key = t[3] }, t[1] .. " opens its section")
    end
    -- a Northrend quest (no instance lists it): found by name, with its zone; a click shows it
    local fjord = ns.ZoneByName("Howling Fjord")
    local id
    for _, x in ipairs(fjord.q) do
        if Q(x).fa == "A" and not ns.SlotsOf(x) then id = x break end
    end
    ok(id, "an Alliance quest of the Howling Fjord")
    L.setSearch(Q(id).n:lower())
    local k1
    for k, r in ipairs(ns.List.Data()) do if r.id == id then k1 = k end end
    ok(k1, "found")
    b = L.rowButton(k1)
    has(plain(b.text:GetText()), Q(id).n .. " - Howling Fjord")
    click(b)
    L.checkShown(id)
    -- a Horde quest is not found on the Alliance side, but on the Horde's
    local hid
    for _, x in ipairs(L.sortedIDs()) do
        local q = Q(x)
        if q.fa == "H" and #q.n > 12 then
            local needle, clash = q.n:lower(), false
            for y, o in pairs(ns.quests) do
                if o.fa ~= "H" and o.n:lower():find(needle, 1, true) then clash = true break end
            end
            if not clash then hid = x break end
        end
    end
    ok(hid, "a Horde quest with a name of its own")
    L.setSearch(Q(hid).n:lower())
    ok(not inRows(hid), "not on the Alliance side")
    L.chooseFaction("H")
    ok(inRows(hid), "on the Horde side")
    L.chooseFaction("A")
    -- nothing found; the clear button
    L.setSearch("zzqqxx")
    eq(#ns.List.Data(), 0)
    ok(findText(panel(), "Nothing matches the search"))
    ok(panel().clear:IsVisible())
    click(panel().clear)
    eq(box:GetText(), "")
    eq(ns.state.search, "")
    ok(#ns.List.Data() > 0, "the section's list is back")
end)

-- ---------------------------------------------------------------- progress, filters, sorting
test("progress bar, My class/race and Hide completed", function()
    L.cleanView()
    L.setCompleted({})
    local z = westfall()
    L.chooseSection("zone", z.id)
    local ids = L.ExpectedRows("zone", z.id)
    eq(panel().progressTotal, #ids)
    eq(panel().progressDone, 0)
    has(visibleText(panel().progress), "0 / " .. #ids .. " completed")
    L.setCompleted({ ids[1], ids[2], 999999 })
    eq(panel().progressDone, 2, "two of the zone's quests completed")
    has(visibleText(panel().progress), "2 / " .. #ids .. " completed")
    -- Hide completed
    L.setHideCompleted(true)
    eq(#L.rowIDs(), #ids - 2, "completed quests hidden")
    ok(not inRows(ids[1]))
    eq(panel().progressTotal, #ids, "the progress bar still counts them")
    L.setHideCompleted(false)
    eq(#L.rowIDs(), #ids)
    -- the smallest zone with Alliance quests: all completed and hidden, the empty list says why
    local small
    for _, e in ipairs(ns.zones) do
        local rows = L.ExpectedRows("zone", e.id, "A")
        if #rows > 0 and (not small or #rows < #small.rows) then small = { e = e, rows = rows } end
    end
    L.chooseSection("zone", small.e.id)
    L.setCompleted(small.rows)
    L.setHideCompleted(true)
    eq(#ns.List.Data(), 0)
    ok(findText(panel(), "No quests to show (completed ones are hidden)"))
    L.setHideCompleted(false)
    L.setCompleted({})
    -- My class/race: the warrior's class section, then the paladin's
    L.chooseSection("class", "WARRIOR")
    local war = L.ExpectedRows("class", "WARRIOR")
    ok(#war > 10)
    eq(L.rowIDs(), war)
    eq(panel().progressTotal, #war)
    L.chooseSection("class", "PALADIN")
    local palWar = L.ExpectedRows("class", "PALADIN")
    eq(L.rowIDs(), palWar, "only the paladin quests a warrior can take too (multi-class quests)")
    for _, id in ipairs(palWar) do ok(bit.band(Q(id).cl, ns.CLASS_BITS.WARRIOR) ~= 0, id .. " is also a warrior quest") end
    has(visibleText(panel().progress), "0 / " .. #palWar .. " completed")
    L.setMyClass(false)
    local pal = L.ExpectedRows("class", "PALADIN")
    ok(#pal > #palWar + 10)
    eq(L.rowIDs(), pal, "with My class/race off: every Alliance paladin quest")
    eq(panel().progressTotal, #pal)
    L.setMyClass(true)
    -- a race: a zone with quests of other Alliance races
    local zr, qr
    for _, e in ipairs(ns.zones) do
        for _, id in ipairs(e.q) do
            local q = Q(id)
            if q.fa ~= "H" and q.rc and bit.band(q.rc, ns.RACE_BITS.Human) == 0 and not q.cl then zr, qr = e, id break end
        end
        if zr then break end
    end
    ok(zr, "a quest of another race")
    L.chooseSection("zone", zr.id)
    ok(not inRows(qr), "another race's quest is hidden")
    L.setMyClass(false)
    ok(inRows(qr), "and shown without My class/race")
    L.setMyClass(true)
    -- on the Horde side the race filter does not apply (races of one faction)
    L.chooseFaction("H")
    eq(L.rowIDs(), L.ExpectedRows("zone", zr.id, "H"))
    L.chooseFaction("A")
end)

test("sorting: Default (the chain order), Name, Level; the zone menu by level", function()
    L.cleanView()
    local z = westfall()
    L.chooseSection("zone", z.id)
    has(panel().sortButton.text:GetText(), "Default")
    click(panel().sortButton)
    local entries = L.menuEntries()
    L.closeMenu()
    eq({ entries[1].text, entries[2].text, entries[3].text }, { "Default", "Name", "Level" })
    local default = L.ExpectedRows("zone", z.id)
    eq(L.rowIDs(), default, "Default: the data's chain order")
    local pos = {}
    for i, id in ipairs(default) do pos[id] = i end
    L.chooseSort("name")
    has(panel().sortButton.text:GetText(), "Name")
    local ids = L.rowIDs()
    eq(#ids, #default)
    for k = 2, #ids do
        local a, b = Q(ids[k - 1]).n:lower(), Q(ids[k]).n:lower()
        ok(a < b or (a == b and pos[ids[k - 1]] < pos[ids[k]]), "by name at " .. k)
    end
    L.chooseSort("level")
    ids = L.rowIDs()
    for k = 2, #ids do
        local a, b = Q(ids[k - 1]), Q(ids[k])
        local la, lb = a.lv or a.rl or 999, b.lv or b.rl or 999
        ok(la < lb or (la == lb and ((a.rl or 999) < (b.rl or 999) or ((a.rl or 999) == (b.rl or 999) and a.n:lower() <= b.n:lower()))),
            "by level at " .. k)
    end
    -- the zone menu by level within each continent
    click(panel().sectionButton)
    L.closeMenu()
    local order = {}
    for _, e in ipairs(ns.zones) do order[#order + 1] = e end
    click(panel().sectionButton)
    local list = L.menuEntries()
    L.closeMenu()
    local last, lastCont = nil, nil
    for _, e in ipairs(list) do
        if e.header then last = nil
        else
            local zz
            for _, x in ipairs(ns.zones) do if x.name == e.text then zz = x end end
            local lo = ns.List.LevelBounds(zz)
            if last then ok(last <= lo, "zones by level: " .. e.text) end
            last = lo
        end
    end
    -- the instances: "AtlasQuest order"
    L.chooseSort("aq")
    L.chooseCategory("instance")
    has(panel().sortButton.text:GetText(), "AtlasQuest")
    click(panel().sortButton)
    entries = L.menuEntries()
    L.closeMenu()
    eq(entries[1].text, "AtlasQuest order")
end)

-- ---------------------------------------------------------------- saved variables
test("saved variables: version 1 migrates, bad values are dropped, sections are checked against the data", function()
    ok(ns.EnsureData())
    local v1 = ns.ValidateDB({ version = 1, lastInstance = 5, sort = "level", myClassOnly = false, hideCompleted = true,
        size = { w = 1200, h = 700 }, minimap = { angle = 10, hide = false } })
    eq(v1.version, 2)
    eq(v1.lastInstance, 5)
    eq(v1.lastSection, { cat = "instance" }, "1.x knew only instances")
    eq(v1.sectionKeys, {})
    eq(v1.sort, "level")
    eq(v1.myClassOnly, false)
    eq(v1.hideCompleted, true)
    eq(v1.size, { w = 1200, h = 700 })
    eq(ns.ValidateDB({ version = 1, lastSection = { cat = "zone", key = 40 } }).lastSection, { cat = "instance" })
    local good = { version = 2, lastSection = { cat = "zone", key = 40 },
        sectionKeys = { zone = 40, class = "MAGE", event = "brewfest", faction = 72, profession = 171 } }
    local v2 = ns.ValidateDB(good)
    eq(v2.lastSection, good.lastSection)
    eq(v2.sectionKeys, good.sectionKeys)
    eq(ns.ValidateDB({ version = 2, lastSection = { cat = "available", key = 3 } }).lastSection, { cat = "available" })
    -- the QuestSorts' zones (negative IDs) and "Other quests" (0) are zones like the others
    for _, key in ipairs({ -241, 0 }) do
        eq(ns.ValidateDB({ version = 2, lastSection = { cat = "zone", key = key }, sectionKeys = { zone = key } }).lastSection,
            { cat = "zone", key = key })
        ok(ns.Section("zone", key), "zone " .. key)
    end
    for _, bad in ipairs({ { cat = "zone", key = "40" }, { cat = "nope" }, { cat = "class", key = 5 }, { cat = "event", key = "" },
        { cat = "faction", key = 0 / 0 }, "zone", { key = 40 } }) do
        eq(ns.ValidateDB({ version = 2, lastSection = bad }).lastSection, { cat = "instance" }, "a bad last section")
    end
    eq(ns.ValidateDB({ version = 2, sectionKeys = { zone = "x", class = 3, event = "", faction = 1 / 0, bogus = 1 } }).sectionKeys, {})
    eq(ns.ValidateDB({ version = 2, sectionKeys = "x" }).sectionKeys, {})
    eq(ns.ValidateDB({ version = 2, lastInstance = 2.5 }).lastInstance, nil)
    -- after the data loaded: sections that do not exist are dropped
    local keep = H.DeepCopy(ns.db)
    ns.db.sectionKeys = { zone = 999999, class = "WARRIOR", event = "no_such_event", faction = 72 }
    ns.db.lastSection = { cat = "zone", key = 999999 }
    ns.db.lastInstance = 999
    ns.ValidateSections()
    eq(ns.db.sectionKeys, { class = "WARRIOR", faction = 72 })
    eq(ns.db.lastSection, { cat = "instance" })
    eq(ns.db.lastInstance, nil)
    for k in pairs(ns.db) do ns.db[k] = nil end
    for k, v in pairs(keep) do ns.db[k] = v end
    -- what a /reload gives back: the last section
    L.cleanView()
    L.chooseSection("event", "brewfest")
    local saved = H.Logout()
    eq(saved.QuestsInChainsDB.lastSection, { cat = "event", key = "brewfest" })
    eq(saved.QuestsInChainsDB.sectionKeys.event, "brewfest")
    eq(ns.ValidateDB(saved.QuestsInChainsDB).lastSection, { cat = "event", key = "brewfest" })
end)

test("a search while on Available now: its results can be sorted and shown for either faction", function()
    L.cleanView()
    L.chooseCategory("zone")
    L.chooseSort("level")
    L.chooseCategory("available")
    local p = panel()
    ok(p.factionButton:IsEnabled() ~= 1 and p.sortButton:IsEnabled() ~= 1, "Available now: faction and sort are off")
    L.setSearch("defias")
    eq(ns.state.section.cat, "available", "the category stays")
    ok(#L.rowIDs() > 0, "search results")
    eq(p.factionButton:IsEnabled(), 1, "the search's faction can be changed")
    eq(p.sortButton:IsEnabled(), 1, "and its sort")
    has(p.sortButton.text:GetText(), "Level")
    hover(p.sortButton)
    hasnt(tooltip(), "Available now has its own order")
    leave()
    -- the search for the Horde
    L.chooseFaction("H")
    for _, r in ipairs(ns.List.Data()) do
        if r.id and Q(r.id).fa == "A" then fail("an Alliance quest in the Horde's search: " .. r.id) end
    end
    L.chooseSort("name")
    -- the search ends: "Available now" again, the player's faction, faction and sort off
    L.setSearch("")
    eq(ns.state.faction, ns.playerFaction, "Available now is the player's faction again")
    ok(p.factionButton:IsEnabled() ~= 1 and p.sortButton:IsEnabled() ~= 1)
    has(p.sortButton.text:GetText(), "Zone")
    eq(plain(p.factionButton.text:GetText()), "Alliance")
    local want = L.availableSet()
    for _, id in ipairs(L.rowIDs()) do ok(want[id], "available: " .. id) end
    L.chooseCategory("zone")
    L.chooseSort("aq")
end)

test("/qic <quest of the other faction> from Available now leaves it (Available now is the player's faction)", function()
    L.cleanView()
    L.chooseCategory("available")
    -- a Horde quest: its section, on the Horde side
    slash("/qic 7866")
    eq(ns.state.root, 7866)
    eq(ns.state.faction, "H", "the quest's faction")
    ok(ns.state.section.cat ~= "available", "not Available now with the Horde")
    eq(panel().factionButton:IsEnabled(), 1, "the faction can be changed")
    -- a quest that no section lists (as AtlasQuest-only quests of the other side): the instances
    L.chooseCategory("available")
    local real = ns.UI.SectionForQuest
    ns.UI.SectionForQuest = function() return nil end
    local ok2, err = pcall(slash, "/qic 7866")
    ns.UI.SectionForQuest = real
    if not ok2 then error(err, 0) end
    eq(ns.state.section.cat, "instance", "no section: the instances")
    eq(ns.state.faction, "H")
    eq(ns.state.root, 7866, "the quest's chain shows")
    eq(plain(panel().factionButton.text:GetText()), "Horde")
    eq(panel().factionButton:IsEnabled(), 1)
    -- a quest of the player's own faction keeps Available now when no section lists it
    L.chooseCategory("available")
    local own = L.findQuest(function(q) return q.fa == "A" end)
    ns.UI.SectionForQuest = function() return nil end
    ok2, err = pcall(slash, "/qic " .. own)
    ns.UI.SectionForQuest = real
    if not ok2 then error(err, 0) end
    eq(ns.state.section.cat, "available")
    eq(ns.state.faction, "A")
    L.chooseCategory("zone")
end)

test("a collapsed quest log header: its quests stay in the log, and the memory is saved with the character", function()
    L.cleanView()
    L.setCompleted({})
    local a, b = 64, 65 -- (two Westfall quests)
    H.SetQuestLog({ { header = true, title = "Westfall" }, { title = Q(a).n, level = Q(a).lv, id = a },
        { header = true, title = "Elwynn Forest" }, { title = Q(b).n, level = Q(b).lv, id = b } })
    tick()
    ok(ns.active[a] and ns.active[b])
    CollapseQuestHeader(1)
    tick()
    ok(ns.active[a], "a quest under a collapsed header stays in the log")
    eq(ns.Status(a), "active")
    eq(QuestsInChainsCharDB.headerQuests.Westfall, { [a] = true }, "remembered with the character")
    local saved = H.Logout()
    eq(saved.QuestsInChainsCharDB.headerQuests.Westfall, { [a] = true }, "what a /reload gives back")
    eq(ns.ValidateCharDB(saved.QuestsInChainsCharDB).headerQuests.Westfall, { [a] = true })
    -- the shapes are checked
    eq(ns.ValidateCharDB(nil), { headerQuests = {} })
    eq(ns.ValidateCharDB({ headerQuests = { X = "y", [3] = { [1] = true }, Y = { [1.5] = true, a = true, [7] = 1, [8] = true } } }),
        { headerQuests = { Y = { [8] = true } } })
    ExpandQuestHeader(0)
    H.SetQuestLog({})
    tick()
    eq(QuestsInChainsCharDB.headerQuests, {}, "headers gone: nothing remembered")
end)

-- ---------------------------------------------------------------- slash commands
test("/qic available, /qic <id>, /qic <link>, /qic reset, help", function()
    L.cleanView()
    clearChat()
    slash("/qic help")
    has(chatText(), "/qic available")
    has(chatText(), "/qic reset")
    L.closeWindow()
    slash("/qic available")
    ok(frame():IsShown(), "/qic available opens the window")
    eq(ns.state.section.cat, "available")
    L.chooseCategory("zone")
    slash("/qic avail")
    eq(ns.state.section.cat, "available", "and switches to it")
    -- a zone quest opens its zone
    local z = westfall()
    local id
    for _, x in ipairs(L.ExpectedRows("zone", z.id, "A")) do
        if not ns.SlotsOf(x) then id = x break end
    end
    slash("/qic " .. id)
    eq(ns.state.section, { cat = "zone", key = z.id }, "the quest's zone")
    L.checkShown(id)
    ok(ns.state.row and ns.state.row.id == id, "its row is selected")
    -- from a class section that lists the quest, the class section stays
    L.chooseSection("class", "WARRIOR")
    local wid
    for _, x in ipairs(L.ExpectedRows("class", "WARRIOR")) do
        if not ns.SlotsOf(x) then wid = x break end
    end
    slash("/qic " .. wid)
    eq(ns.state.section, { cat = "class", key = "WARRIOR" }, "the class section stays")
    eq(ns.state.row and ns.state.row.id, wid)
    -- a quest of an instance's AtlasQuest list opens the instance
    local _, s = L.findSlot("a", function(q) return not q.fa or q.fa == "A" end)
    slash("/qic " .. s[2])
    eq(ns.state.section.cat, "instance")
    eq(ns.state.instance, (ns.FirstInstanceOf(s[2], "A")))
    -- a quest link (shift-click into the chat line)
    slash("/qic " .. ns.QuestLink(id))
    eq(ns.state.root, id)
    -- unknown
    clearChat()
    slash("/qic 999999")
    has(chatText(), "Quest 999999 is not in the chain data.")
    clearChat()
    slash("/qic frobnicate")
    has(chatText(), "unknown command 'frobnicate'")
    -- reset: the instances, sorting and filters
    L.chooseSection("zone", z.id)
    L.chooseSort("name")
    L.setMyClass(false)
    L.setHideCompleted(true)
    slash("/qic reset")
    eq(ns.state.section.cat, "instance", "back to the instances")
    eq(ns.db.lastSection, { cat = "instance" })
    eq(ns.db.sort, "aq")
    eq(ns.db.myClassOnly, true)
    eq(ns.db.hideCompleted, false)
    ok(panel().classCheck:GetChecked(), "the check boxes follow")
    ok(not panel().hideCheck:GetChecked())
    has(panel().sortButton.text:GetText(), "AtlasQuest")
    eq(plain(panel().catButton.text:GetText()), "Dungeons & raids")
    eq(plain(panel().sectionButton.text:GetText()), ns.instances[ns.state.instance].name)
end)

-- ---------------------------------------------------------------- integrations
test("the quest log's Chain button after the data loaded: only for quests in the data", function()
    ok(ns.EnsureData())
    L.closeWindow()
    H.SetQuestLog({ { header = true, title = "Westfall" }, { title = Q(12).n, level = 12, id = 12 },
        { title = "Not a real quest", level = 10, id = 999990 } })
    tick()
    local b = ns.QuestLogButton.logButton
    H.OpenQuestLog(3)
    ok(not b:IsShown(), "no Chain button for a quest the data does not have")
    H.OpenQuestLog(2)
    ok(b:IsVisible(), "Chain for a quest of the data")
    eq(b:GetText(), "Chain")
    click(b)
    ok(frame():IsShown(), "the window opened")
    eq(ns.state.root, 12)
    eq(ns.state.section, { cat = "zone", key = westfall().id }, "on the quest's zone")
    fails(function() click(b) end, "would hit") -- (the window covers the quest log)
    L.closeWindow()
    HideUIPanel(QuestLogFrame)
    H.SetQuestLog({})
    tick()
end)

test("TomTom: waypoint buttons only with TomTom and a zone of the world map; AddZWaypoint gets c, z, x, y", function()
    L.cleanView()
    if ns.TomTomAvailable() then H.RemoveTomTom() end
    local function mappable(p) return p and p[4] and p[5] and H.FindZone(p[3]) end
    local id, q = L.findQuest(function(q) return q.fa ~= "H" and mappable(q.st) and mappable(q.en) end)
    ok(id, "a quest with both places on the world map")
    local calls = H.mapCalls
    slash("/qic " .. id)
    eq(#ns.Details.waypointRows, 0, "no TomTom: no waypoint buttons")
    eq(H.mapCalls, calls, "and no map lookups")
    local tt = H.InstallTomTom()
    slash("/qic " .. id)
    eq(#ns.Details.waypointRows, 2, "a button for the start and one for the end")
    local wb = ns.Details.waypointRows[1]
    ok(wb:IsVisible() and H.VisibleRect(wb, true), "the start's button can be clicked")
    eq(wb:GetText(), "Waypoint")
    hover(wb)
    has(tooltip(), q.st[2])
    has(tooltip(), q.st[3])
    leave()
    clearChat()
    click(wb)
    local w = tt.calls[#tt.calls]
    local c, z = H.FindZone(q.st[3])
    eq({ w.c, w.z, w.x, w.y }, { c, z, q.st[4], q.st[5] }, "AddZWaypoint(c, z, x, y)")
    eq(w.desc, q.st[2] .. " (" .. q.n .. ")")
    has(chatText(), string.format("Waypoint set: %s (%s) (%s %.1f, %.1f)", q.st[2], q.n, q.st[3], q.st[4], q.st[5]))
    eq(w.crazy, true, "with the arrow")
    eq(tt.arrow and tt.arrow.desc, w.desc, "the arrow points to it")
    click(ns.Details.waypointRows[2])
    w = tt.calls[#tt.calls]
    c, z = H.FindZone(q.en[3])
    eq({ w.c, w.z, w.x, w.y }, { c, z, q.en[4], q.en[5] }, "the end's waypoint")
    -- the arrow follows the clicks, also to a waypoint TomTom has already (it returns that one and
    -- leaves the arrow alone), and also when TomTom's arrow does not follow new waypoints
    local startW = tt.calls[#tt.calls - 1]
    local nStart = #tt.waypoints
    click(ns.Details.waypointRows[1])
    eq(#tt.waypoints, nStart, "the start's waypoint exists already: TomTom returns it")
    eq(tt.arrow and tt.arrow.desc, startW.desc, "the arrow points to the start again")
    has(chatText(), "Waypoint set: " .. startW.desc)
    tt.profile.arrow.autoqueue = false
    click(ns.Details.waypointRows[2])
    eq(tt.arrow and tt.arrow.desc, w.desc, "the arrow points to the end, autoqueue off")
    tt.profile.arrow.autoqueue = true
    -- every continent of the map: the continent and zone indexes of the client
    for cont = 1, 4 do
        local cid, cq = L.findQuest(function(q2) return q2.fa ~= "H" and mappable(q2.st) and H.FindZone(q2.st[3]) == cont end)
        ok(cid, "a quest starting on continent " .. cont)
        slash("/qic " .. cid)
        click(ns.Details.waypointRows[1])
        w = tt.calls[#tt.calls]
        local cc, zz = H.FindZone(cq.st[3])
        eq({ w.c, w.z, w.x, w.y }, { cc, zz, cq.st[4], cq.st[5] }, "continent " .. cont)
    end
    -- an end in an instance (not on the world map): only the start gets a button
    local iid = L.findQuest(function(q2) return q2.fa ~= "H" and mappable(q2.st) and q2.en and q2.en[4] and not H.FindZone(q2.en[3]) end)
    ok(iid, "a quest ending somewhere off the world map")
    slash("/qic " .. iid)
    eq(#ns.Details.waypointRows, 1)
    eq(ns.Details.waypointRows[1].place, Q(iid).st)
    -- a start without coordinates (an item): only the end
    local nid = L.findQuest(function(q2) return q2.fa ~= "H" and q2.st and not q2.st[4] and mappable(q2.en) end)
    ok(nid, "a quest started by an item")
    slash("/qic " .. nid)
    eq(#ns.Details.waypointRows, 1)
    eq(ns.Details.waypointRows[1].place, Q(nid).en)
    -- zone names match regardless of case and punctuation
    eq({ ns.MapZone("stormwind city") }, { 2, 21, "Stormwind City" })
    eq(ns.MapZone("Deadmines"), nil)
    -- TomTom gone again: no buttons; SetWaypoint says why
    H.RemoveTomTom()
    slash("/qic " .. id)
    eq(#ns.Details.waypointRows, 0)
    clearChat()
    ok(not ns.SetWaypoint(q.st, "x"))
    has(chatText(), "TomTom")
end)

test("details: breadcrumb, required and maximum reputation, world event", function()
    L.cleanView()
    local STANDING = { { 42000, "Exalted" }, { 21000, "Revered" }, { 9000, "Honored" }, { 3000, "Friendly" },
        { 0, "Neutral" }, { -3000, "Unfriendly" }, { -6000, "Hostile" }, { -42000, "Hated" } }
    local function standing(v)
        for _, s in ipairs(STANDING) do if v >= s[1] then return s[2] end end
        return "Hated"
    end
    -- a breadcrumb into a quest of the data
    local id, q = L.findQuest(function(q) return q.fa ~= "H" and q.bf and #q.bf == 1 end)
    slash("/qic " .. id)
    local lines = table.concat(ns.Details.lines, "\n")
    has(lines, "Breadcrumb: optional, leads to")
    has(lines, "- " .. Q(q.bf[1]).n)
    local after = lines:sub((lines:find("Breadcrumb", 1, true)))
    local leads = lines:find("Leads to:", 1, true)
    if leads then hasnt(lines:sub(leads), "- " .. Q(q.bf[1]).n .. "\n", "not again under Leads to") end
    local row
    for _, b in ipairs(ns.Details.questRows) do if b.questID == q.bf[1] then row = b end end
    ok(row and row:IsVisible(), "the breadcrumb's target is a quest row")
    click(row)
    eq(ns.Details.shown, q.bf[1], "a click selects it")
    local STARTS = { [0] = true, [3000] = true, [9000] = true, [21000] = true, [42000] = true }
    -- required reputation (a standing's start)
    id, q = L.findQuest(function(q) return q.mr and q.mr[2] > 0 and STARTS[q.mr[2]] end)
    slash("/qic " .. id)
    has(table.concat(ns.Details.lines, "\n"), "Requires " .. q.mr[3] .. ": " .. standing(q.mr[2]))
    -- maximum reputation (a standing's start)
    id, q = L.findQuest(function(q) return q.xr and not q.mr and STARTS[q.xr[2]] end)
    slash("/qic " .. id)
    has(table.concat(ns.Details.lines, "\n"), "Not available at " .. q.xr[3] .. " " .. standing(q.xr[2]) .. " or above")
    -- the limits as the game has them: at least the minimum, below the maximum. A maximum one below
    -- a standing (8999) names that standing (Honored); a limit inside a standing gives the points
    local function details(qid)
        slash("/qic " .. qid)
        return table.concat(ns.Details.lines, "\n")
    end
    local lines9221 = details(9221) -- Friend of the Dawn: Friendly only
    has(lines9221, "Requires Argent Dawn: Friendly\n")
    has(lines9221, "Not available at Argent Dawn Honored or above")
    has(details(9784), "Not available at Cenarion Expedition Honored or above")
    has(details(9122), "Not available at Argent Dawn Exalted or above")
    has(details(7881), "Not available at Darkmoon Faire Neutral 500/3000 or above")
    has(details(7939), "Requires Darkmoon Faire: Friendly 2000/6000")
    local RR = ns.Details.RepRequirement
    eq(RR({ 1, 2999, "F" }, true), "Not available at F Friendly or above")
    eq(RR({ 1, 3000, "F" }, true), "Not available at F Friendly or above")
    eq(RR({ 1, 41999, "F" }, true), "Not available at F Exalted or above")
    eq(RR({ 1, -1, "F" }, true), "Not available at F Neutral or above")
    eq(RR({ 1, 1, "F" }, true), "Not available at F Neutral 1/3000 or above")
    eq(RR({ 1, 0, "F" }), "Requires F: Neutral")
    eq(RR({ 1, 21000, "F" }), "Requires F: Revered")
    eq(RR({ 1, 42500, "F" }), "Requires F: Exalted 500/1000")
    eq(RR({ 1, -3500, "F" }), "Requires F: Hostile 2500/3000")
    -- a world event quest
    id, q = L.findQuest(function(q) return q.ev and q.fa ~= "H" end)
    slash("/qic " .. id)
    has(table.concat(ns.Details.lines, "\n"), "World event: " .. ns.EventOf(id).name)
    has(visibleText(ns.UI.right), "World event: " .. ns.EventOf(id).name)
end)

-- ---------------------------------------------------------------- 1.3's instance behaviour on 2.0
test("instances: every instance can be chosen; the rows are AtlasQuest's, as in 1.3", function()
    L.cleanView()
    L.chooseCategory("instance")
    local names = {}
    for i, inst in ipairs(ns.instances) do
        ok(not names[inst.name], "instance names are unique: " .. inst.name)
        names[inst.name] = i
    end
    for i, inst in ipairs(ns.instances) do
        L.chooseInstance(i)
        eq(panel().instButton.text:GetText(), inst.name, "the dropdown shows the instance")
        eq(ns.db.lastInstance, inst.aq, "remembered as the last instance")
        local list = inst.a or {}
        local shown = L.shownRows()
        eq(#shown, math.min(#list, panel().numRows), inst.name .. ": rows shown")
        if #list == 0 then
            ok(findText(panel(), "No quests to show"), inst.name .. ": the empty list says so")
        else
            eq(plain(shown[1].text:GetText()), list[1][1] .. ". " .. list[1][3], inst.name .. ": first row")
            for k, b in ipairs(shown) do
                eq(b.data.slot, list[k][1])
                eq(b.data.id or nil, list[k][2] or nil)
            end
        end
    end
    click(panel().instButton)
    local menu = ns.List.MenuFrame()
    for _ = 1, 40 do wheel(menu, 1) end
    ok(findText(menu, "Classic"), "the menu starts with the Classic header")
    L.closeMenu()
end)

test("instances: sorting by level orders the instance menu by level", function()
    L.cleanView()
    L.chooseCategory("instance")
    L.chooseSort("level")
    local order = ns.List.InstanceOrder()
    for k = 2, #order do
        local a, b = ns.instances[order[k - 1]], ns.instances[order[k]]
        if a.exp == b.exp and a.kind == b.kind then
            ok(ns.List.LevelBounds(a) <= ns.List.LevelBounds(b), "level order: " .. a.name .. " before " .. b.name)
        end
    end
    L.chooseInstance(order[1])
    L.chooseSort("aq")
end)

test("instances: every list row can be clicked, on both sides", function()
    L.cleanView()
    L.chooseCategory("instance")
    local clicked, chains, nodata = 0, 0, 0
    for _, side in ipairs({ "A", "H" }) do
        L.chooseFaction(side)
        local sk = side == "H" and "h" or "a"
        for i, inst in ipairs(ns.instances) do
            L.chooseInstance(i)
            local n = #ns.List.Data()
            eq(n, #(inst[sk] or {}), inst.name .. " " .. side .. ": one row per AtlasQuest slot")
            for k = 1, n do
                local b = L.rowButton(k)
                local r = b.data
                click(b)
                clicked = clicked + 1
                ok(ns.List.SameRow(ns.state.row, r), "the clicked row is selected")
                ok(b.sel:IsShown(), "and highlighted")
                if r.id and Q(r.id) then
                    chains = chains + 1
                    L.checkShown(r.id)
                    ok(findText(ns.UI.right, Q(r.id).n), "the title is visible in the details panel")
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
    L.chooseFaction("A")
end)

test("instances: faction and class filter change the list", function()
    L.cleanView()
    local i = L.findSlot("a", function(q) return q.cl ~= nil and bit.band(q.cl, 1) == 0 end)
    ok(i, "an instance with a quest of another class")
    L.chooseInstance(i)
    local total = panel().progressTotal
    L.setMyClass(false)
    ok(panel().progressTotal > total, "other classes' quests count now")
    L.setMyClass(true)
    eq(panel().progressTotal, total)
    has(visibleText(panel().progress), "/ " .. total .. " completed")
    L.chooseFaction("H")
    eq(#ns.List.Data(), #(ns.instances[i].h or {}))
    L.chooseFaction("A")
end)

test("instances: search shows the instance first; quests outside AtlasQuest show their zone", function()
    L.cleanView()
    local box = panel().search
    L.setSearch("deadmines")
    local data = ns.List.Data()
    ok(data[1] and data[1].sectionRow and data[1].cat == "instance", "the instance comes first")
    eq(ns.instances[data[1].key].name, "Deadmines")
    ok(panel().clear:IsVisible(), "the clear button shows")
    click(L.rowButton(1))
    eq(box:GetText(), "", "opening the instance ends the search")
    eq(ns.instances[ns.state.instance].name, "Deadmines")
    L.setSearch("forbidden knowledge")
    local found
    for k, r in ipairs(ns.List.Data()) do if r.id == 737 then found = k end end
    ok(found, "the chain-only quest is found")
    local b = L.rowButton(found)
    has(plain(b.text:GetText()), "Forbidden Knowledge - Badlands")
    click(b)
    eq(ns.state.root, 737)
    L.setSearch("zzqqxx")
    eq(#ns.List.Data(), 0)
    click(panel().clear)
    eq(ns.state.search, "")
    ok(#ns.List.Data() > 0, "the instance's list is back")
    typeText(box, "the")
    ok(#ns.List.Data() > 50, "many matches for 'the'")
    press(box, "ESCAPE")
    ok(not box:HasFocus(), "ESC leaves the search box")
    L.setSearch("")
end)

test("instances: status changes refresh the list (quest log, turn-in, hide completed, level up)", function()
    L.cleanView()
    L.setCompleted({})
    local lvl = H.player.level
    local i, s = L.findSlot("a", function(q, qid) return q.lv == lvl + 3 and not ns.completed[qid] and not q.cl and not q.rc end)
    ok(i, "an alliance quest of level " .. (lvl + 3))
    L.chooseInstance(i)
    local id = s[2]
    local function row()
        for k, r in ipairs(ns.List.Data()) do if r.id == id and r.slot == s[1] then return L.rowButton(k) end end
        return nil
    end
    eq(L.rgb(row().text), L.color("orange"), "orange: 3 levels above")
    local done0 = panel().progressDone
    H.AcceptQuest(id, Q(id).n, Q(id).lv, "Westfall")
    tick()
    ok(ns.active[id], "the quest log scan found it")
    eq(L.rgb(row().text), L.color("blue"), "blue while in the quest log")
    click(row())
    eq(ns.Graph.CardOf(id).node.status, "active")
    has(table.concat(ns.Details.lines, "\n"), "Status: In quest log")
    H.CompleteQuest(id)
    tick()
    advance(2.5)
    ok(ns.completed[id], "the server's list has it")
    eq(L.rgb(row().text), L.color("white"), "white when completed")
    eq(panel().progressDone, done0 + 1, "the progress bar counts it")
    eq(ns.Graph.CardOf(id).node.status, "completed")
    local n = #ns.List.Data()
    L.setHideCompleted(true)
    eq(#ns.List.Data(), n - 1, "the completed quest is hidden")
    ok(not row(), "its row is gone")
    L.setHideCompleted(false)
    eq(#ns.List.Data(), n)
    local j, s2 = L.findSlot("a", function(q, qid)
        return q.lv and not ns.completed[qid] and not ns.active[qid] and not q.cl and not q.rc
            and (q.lv == lvl + 3 or q.lv == lvl + 5 or q.lv == lvl - 7)
    end)
    ok(j, "a quest whose colour changes with a level up")
    L.chooseInstance(j)
    id, s = s2[2], s2
    local before = L.color(ns.LevelColorName(Q(id).lv))
    eq(L.rgb(row().text), before)
    H.SetLevel(lvl + 1)
    tick()
    local after = L.color(ns.LevelColorName(Q(id).lv))
    neq(after, before, "the difficulty colour changes at level " .. (lvl + 1))
    eq(L.rgb(row().text), after, "recoloured after the level up")
    L.setCompleted({})
end)

test("instances: shift-click puts a quest link into the open chat box", function()
    L.cleanView()
    L.chooseInstance((L.findSlot("a", function() return true end)))
    H.OpenChat()
    local b = L.rowButton(1)
    local id = b.data.id
    H.WithShift(function() click(b) end)
    H.CloseChat()
    eq(#H.chatInserted > 0 and H.chatInserted[#H.chatInserted] or nil, ns.QuestLink(id))
end)

test("instances: the graph scrolls and pans; details of a quest", function()
    L.cleanView()
    slash("/qic 8923") -- A Supernatural Device: the biggest chain of 1.3
    eq(ns.state.root, 8923)
    local view = ns.Graph.Frames()
    local sx, sy = ns.Graph.GetScroll()
    wheel(view, -1)
    local sx2, sy2 = ns.Graph.GetScroll()
    ok(sy2 > sy or sy2 == 0, "the wheel scrolls down (unless already at the bottom)")
    wheel(view, 1)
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
    has(ns.Graph.summaryTexts[1][1], "Completed:")
    -- 2501 Badlands Reagent Run II: start, end, objectives, reputation and two prerequisites
    local id = 2501
    local q = Q(id)
    slash("/qic " .. id)
    local lines = table.concat(ns.Details.lines, "\n")
    for _, s in ipairs({ q.n, "Quest ID: " .. id, "Start: " .. q.st[2], "End: " .. q.en[2], "Objectives", "Reputation", "Requires all of:" }) do
        has(lines, s)
    end
    local _, scroll = ns.Details.Frames()
    local before = scroll:GetVerticalScroll()
    wheel(scroll, -1)
    ok(scroll:GetVerticalScroll() >= before, "the details scroll")
    for _, bb in ipairs(ns.Details.questRows) do
        if bb:IsShown() then ok(H.VisibleRect(bb, true), "a shown details row has a clickable part") end
    end
end)

test("instances: AtlasQuest's Chain button (a stand-in AtlasQuest), and none for quests not in the data", function()
    L.closeWindow()
    ok(ns.EnsureData())
    local page = CreateFrame("Frame", "AtlasQuestInsideFrame", UIParent)
    page:SetWidth(510) page:SetHeight(510)
    page:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -20)
    _G.AQButton_SetText = function() end
    _G.AQClearALL = function() end
    fire("ADDON_LOADED", "AtlasQuest")
    local b = ns.AtlasQuestButton.button
    ok(b, "the button was made once AtlasQuest loaded")
    local i, s = L.findSlot("a", function() return true end)
    local aq = ns.instances[i].aq
    local base = "Inst" .. aq .. "Quest" .. s[1]
    _G.AQINSTANZ, _G.AQSHOWNQUEST, _G.Allianceorhorde = aq, s[1], 1
    _G[base .. "_QuestID"] = 999990
    AQButton_SetText()
    ok(not b:IsShown(), "no Chain for a quest the data does not have")
    _G[base .. "_QuestID"] = s[2]
    _G[base .. "ID1"] = 12345
    _G[base .. "description1"] = "Sword"
    H.items[12345] = { name = "Harness Blade", quality = 3 }
    AQButton_SetText()
    ok(b:IsVisible(), "Chain shows on the quest page")
    click(b)
    ok(frame():IsShown())
    eq(ns.state.root, s[2])
    eq(ns.state.section, { cat = "instance", key = i }, "AtlasQuest's instance")
    eq(ns.state.row and ns.state.row.slot, s[1], "and its slot")
    local lines = table.concat(ns.Details.lines, "\n")
    has(lines, "AtlasQuest (" .. ns.instances[i].name .. ")")
    has(lines, "Harness Blade")
    hover(ns.Details.itemRows[1])
    has(tooltip(), "Harness Blade")
    AQClearALL()
    ok(not b:IsShown(), "AQClearALL hides it")
    L.closeWindow()
    page:Hide()
    for _, k in ipairs({ "AQButton_SetText", "AQClearALL", "AQINSTANZ", "AQSHOWNQUEST", "Allianceorhorde",
        base .. "_QuestID", base .. "ID1", base .. "description1" }) do
        _G[k] = nil
    end
end)

test("instances: the menu closes on a click outside it", function()
    L.cleanView()
    L.chooseCategory("instance")
    click(panel().instButton)
    local menu, _, catcher = ns.List.MenuFrame()
    ok(menu:IsShown())
    fails(function() click(L.rowButton(1)) end, "would hit")
    click(catcher)
    ok(not menu:IsShown(), "the menu closed")
    ok(frame():IsShown(), "the window stays")
end)

test("ESC with a menu open closes the menu, not the window; the game menu's CloseMenus too", function()
    L.cleanView()
    local menu
    for _, b in ipairs({ panel().catButton, panel().sectionButton, panel().factionButton, panel().sortButton }) do
        click(b)
        menu = ns.List.MenuFrame() -- (made on first use)
        ok(menu:IsShown(), "the menu opened")
        eq(escape(), "editbox", "ESC goes to the menu's own (invisible) edit box first")
        ok(not menu:IsShown(), "ESC closes the menu")
        ok(frame():IsShown(), "and only the menu")
        eq(H.focus, nil, "the menu let go of the keyboard")
    end
    -- the search box had the focus: the menu takes it, and gives it back to no one
    local box = panel().search
    box:SetFocus()
    click(panel().catButton)
    ok(not box:HasFocus(), "the menu has the keyboard")
    eq(escape(), "editbox")
    ok(not menu:IsShown())
    ok(frame():IsShown())
    -- ENTER closes it too; a click into another edit box takes the focus and closes it
    click(panel().catButton)
    press(H.focus, "ENTER")
    ok(not menu:IsShown(), "ENTER closes the menu")
    click(panel().catButton)
    box:SetFocus()
    ok(not menu:IsShown(), "another edit box took the keyboard: the menu closed")
    box:ClearFocus()
    -- the game menu (or anything else) calling CloseMenus closes it as before
    click(panel().catButton)
    CloseMenus()
    tick()
    ok(not menu:IsShown(), "CloseMenus closes it")
    eq(H.focus, nil)
    -- no menu: ESC closes the window
    eq(escape(), "windows", "ESC without a menu closes the window")
    ok(not frame():IsShown())
end)

-- ---------------------------------------------------------------- Available now
test("Available now: every rule of the spec, grouped by zone with the current zone first", function()
    L.cleanView()
    L.setCompleted({})
    H.SetQuestLog({})
    H.SetSkills(DEFAULT_SKILLS)
    H.SetFactions(DEFAULT_FACTIONS)
    H.SetZone("Westfall")
    L.chooseCategory("available")
    local p = panel()
    local sb = p.sectionButton
    ok(sb:IsEnabled() ~= 1, "the section button is off")
    ok(p.factionButton:IsEnabled() ~= 1 and p.sortButton:IsEnabled() ~= 1, "faction and sort are off")
    has(p.sortButton.text:GetText(), "Zone")
    local lastHeaders
    -- the list against the spec's rules, and its grouping
    local function check()
        advance(1) -- (skills, reputations and the zone are read again after a short delay)
        has(plain(sb.text:GetText()), "Your character, level " .. H.player.level)
        local want, n = L.availableSet()
        local got = {}
        for _, id in ipairs(L.rowIDs()) do
            if got[id] then fail("listed twice: " .. id) end
            got[id] = true
        end
        for id in pairs(want) do if not got[id] then fail("missing: " .. id .. " " .. Q(id).n) end end
        for id in pairs(got) do
            if not want[id] then fail("listed but " .. tostring(L.NotAvailableReason(id)) .. ": " .. id .. " " .. Q(id).n) end
        end
        local headers, cur, seen = {}, nil, {}
        for i, r in ipairs(ns.List.Data()) do
            if r.headerRow then
                if seen[r.title] then fail("two headers for " .. r.title) end
                seen[r.title] = true
                cur = { title = r.title, count = r.count, ids = {}, low = 999 }
                headers[#headers + 1] = cur
            else
                ok(cur, "a header before the first quest")
                if L.availableZone(Q(r.id)) ~= cur.title then fail(r.id .. " is under " .. cur.title) end
                cur.ids[#cur.ids + 1] = r.id
                local lv = Q(r.id).lv or Q(r.id).rl or 0
                if lv < cur.low then cur.low = lv end
            end
        end
        for _, h in ipairs(headers) do
            eq(h.count, #h.ids, h.title .. ": the header's count")
            for k = 2, #h.ids do
                local a, b = Q(h.ids[k - 1]), Q(h.ids[k])
                local la, lb = a.lv or a.rl or 0, b.lv or b.rl or 0
                ok(la < lb or (la == lb and a.n <= b.n), h.title .. ": by level, then name")
            end
        end
        local here = H.player.zone
        local first = 1
        if seen[here] then
            eq(headers[1].title, here, "the current zone first")
            first = 2
        end
        for k = first + 1, #headers do
            ok(headers[k - 1].low <= headers[k].low, "zones by their lowest level: " .. headers[k].title)
        end
        has(visibleText(p.progress), n == 1 and "1 quest available" or (n .. " quests available"))
        lastHeaders = headers
        return want, n
    end
    local _, n0 = check()
    ok(n0 > 20, "quests available at level " .. H.player.level .. ": " .. n0)
    L.checkVisibleRows()
    -- a header is not a quest: a click does nothing
    local hb = L.rowButton(1)
    ok(hb.data.headerRow)
    local row0 = ns.state.row
    click(hb)
    eq(ns.state.row, row0, "a header row cannot be selected")
    local qb = L.rowButton(2)
    click(qb)
    L.checkShown(qb.data.id)
    -- My class/race and Hide completed do not change it
    L.setMyClass(false)
    check()
    L.setMyClass(true)
    L.setHideCompleted(true)
    check()
    L.setHideCompleted(false)
    -- each rule with a quest that fails only on it
    for _, reason in ipairs({ "grey", "class", "race", "faction", "event" }) do
        local id = L.onlyFailing(reason)
        ok(id, "a quest that is not available only because of: " .. reason)
        ok(not ns.IsAvailableNow(id), reason .. ": not available (" .. id .. ")")
        ok(not inRows(id))
    end
    local edge = L.findQuest(function(q, id) return q.lv == H.player.level - 7 and L.NotAvailableReason(id) == nil end)
    if edge then ok(inRows(edge), "seven levels below is not grey yet") end
    -- the browsed faction does not matter: the player's own
    L.chooseCategory("zone")
    L.chooseFaction("H")
    L.chooseCategory("available")
    eq(ns.state.faction, "A", "Available now shows the player's faction")
    check()
    -- a profession: missing, too low, enough, and under a collapsed header (not listed by the client)
    local sid, sq = L.onlyFailing("skill", function(q) return q.sk[2] > 1 end)
    ok(sid, "a quest that needs a profession rank")
    local prof = ns.PROFESSION_NAME[sq.sk[1]]
    ok(not inRows(sid), "without " .. prof)
    H.SetSkills({ { header = true, name = "Professions" }, { name = prof, rank = sq.sk[2] - 1, max = 300 },
        { header = true, name = "Secondary Skills" } })
    check()
    ok(not inRows(sid), prof .. " below " .. sq.sk[2])
    H.SetSkills({ { header = true, name = "Professions" }, { name = prof, rank = sq.sk[2], max = 300 },
        { header = true, name = "Secondary Skills" } })
    check()
    ok(inRows(sid), prof .. " at " .. sq.sk[2] .. ": " .. sq.n)
    H.SetSkills({ { header = true, name = "Professions", collapsed = true }, { name = prof, rank = 300, max = 300 } })
    check()
    ok(not inRows(sid), "a skill under a collapsed header is unknown")
    H.SetSkills(DEFAULT_SKILLS)
    -- cached until something changes
    local t1 = ns.AvailableNow()
    ok(rawequal(ns.AvailableNow(), t1), "the same rows while nothing changes")
    fire("SKILL_LINES_CHANGED")
    ok(not rawequal(ns.AvailableNow(), t1), "computed again after a skill change")
    -- a maximum reputation: below it is fine, at it not; a faction not met yet has its starting
    -- value; under a collapsed header (it may be a known one) it is not held against the quest
    local xid, xq = L.findQuest(function(q, id)
        local why = L.NotAvailableReason(id)
        return q.xr and not q.mr and (why == nil or why == "maxrep")
    end)
    ok(xid, "a quest with a maximum reputation, available but for it")
    H.SetFactions({ { header = true, name = "Other" }, { name = xq.xr[3], value = xq.xr[2] - 1 } })
    check()
    ok(inRows(xid), "listed just below it")
    H.SetFactions({ { header = true, name = "Other" }, { name = xq.xr[3], value = xq.xr[2] } })
    check()
    ok(not inRows(xid), "not at " .. xq.xr[2] .. " with " .. xq.xr[3])
    H.SetFactions(DEFAULT_FACTIONS)
    check()
    eq(inRows(xid), L.unmetStanding(xq.xr[1]) < xq.xr[2], "unmet: the faction's starting value")
    H.SetFactions({ { header = true, name = "Alliance", collapsed = true }, { name = xq.xr[3], value = 42000 } })
    check()
    ok(inRows(xid), "a collapsed header may hide the faction: the maximum is not checked")
    H.SetFactions(DEFAULT_FACTIONS)
    -- a completed prerequisite unlocks a quest
    local uid, pid
    for _, id in ipairs(L.sortedIDs()) do
        local q = Q(id)
        local parents = q.one or q.pre
        if L.NotAvailableReason(id) == "locked" and parents and #parents == 1 and not (q.one and q.pre)
            and L.NotAvailableReason(parents[1]) == nil and not q.ex and not q.nx and not q.bf then
            uid, pid = id, parents[1]
            break
        end
    end
    ok(uid, "a quest locked behind one quest that is available")
    ok(inRows(pid) and not inRows(uid))
    L.setCompleted({ pid })
    check()
    ok(inRows(uid), Q(uid).n .. " unlocked by " .. Q(pid).n)
    ok(not inRows(pid), "the completed quest is gone")
    -- in the quest log: not available any more
    H.AcceptQuest(uid, Q(uid).n, Q(uid).lv, "Quests")
    tick()
    check()
    ok(not inRows(uid), "a quest in the quest log is not offered")
    H.SetQuestLog({})
    tick()
    L.setCompleted({})
    -- another zone becomes the current one: it comes first
    check()
    local other
    for k = 2, #lastHeaders do
        if lastHeaders[k].title ~= "Other" and lastHeaders[k].title ~= H.player.zone then other = lastHeaders[k].title break end
    end
    ok(other, "a second zone")
    H.SetZone(other)
    check()
    eq(lastHeaders[1].title, other, "the new current zone first")
    H.SetZone("Westfall")
    check()
    -- too low a level: available after the level up
    -- (rl is the level to take it, lv the quest's level: a quest that would be grey at the new level
    -- does not count)
    local lid = L.onlyFailing("level", function(q, id)
        return (q.rl or q.lv) == H.player.level + 1 and (not q.lv or q.lv >= H.player.level + 1 - 7)
            and ns.Status(id, ns.playerFaction) == "available" and not q.sk and not q.mr
    end)
    ok(lid, "a quest of the next level")
    ok(not inRows(lid))
    L.levelTo(H.player.level + 1)
    check()
    ok(inRows(lid), "available after the level up (" .. tostring(L.NotAvailableReason(lid)) .. ")")
    -- a minimum reputation (the first ones come at level 25)
    L.levelTo(math.max(H.player.level, 26))
    local mid, mq = L.findQuest(function(q, id) return q.mr and q.mr[2] > 0 and L.NotAvailableReason(id) == "minrep" end)
    ok(mid, "a quest that needs a reputation")
    check()
    ok(not inRows(mid), "not while " .. mq.mr[3] .. " is unknown")
    H.SetFactions({ { header = true, name = "Alliance" }, { name = mq.mr[3], value = mq.mr[2] - 1 } })
    check()
    ok(not inRows(mid), "not below " .. mq.mr[2])
    H.SetFactions({ { header = true, name = "Alliance" }, { name = mq.mr[3], value = mq.mr[2] } })
    check()
    ok(inRows(mid), "at " .. mq.mr[2] .. " with " .. mq.mr[3])
    H.SetFactions({ { header = true, name = "Alliance", collapsed = true }, { name = mq.mr[3], value = 42000 } })
    check()
    ok(not inRows(mid), "a faction under a collapsed header is unknown")
    H.SetFactions(DEFAULT_FACTIONS)
    check()
end)

-- ---------------------------------------------------------------- chains of all the data
test("Chain.Build for every quest: both factions, with and without the character's filters", function()
    ok(ns.EnsureData())
    local t0 = os.clock()
    local built, worst, worstId = L.buildAll({ { faction = "A" }, { faction = "H" }, ns.ChainOpts("A"), ns.ChainOpts("H") })
    local n = #L.sortedIDs()
    eq(built, n * 4)
    perf.buildAll, perf.worstBuild, perf.worstBuildId = os.clock() - t0, worst, worstId
    eq(ns.Chain.Build(999999, {}), nil, "no graph without data")
end)

-- ---------------------------------------------------------------- the window
test("the size grip resizes the window; /qic reset restores it", function()
    L.cleanView()
    local f = frame()
    slash("/qic reset")
    eq(math.floor(f:GetWidth() + 0.5), 1020)
    eq(math.floor(f:GetHeight() + 0.5), 560)
    local rows0 = panel().numRows
    eq(rows0, math.floor((560 - 32 - 8 - 172) / 16))
    local left, top = f:GetLeft(), f:GetTop()
    drag(ns.UI.sizeGrip, 150, -100)
    near(f:GetWidth(), 1170, 0.5, "width")
    near(f:GetHeight(), 660, 0.5, "height")
    near(f:GetLeft(), left, 0.5, "the left edge stays")
    near(f:GetTop(), top, 0.5, "the top edge stays")
    eq(ns.db.size, { w = 1170, h = 660 }, "the size is saved")
    local ph = 660 - 32 - 8
    eq(panel().numRows, math.floor((ph - 172) / 16), "more list rows")
    local vw, vh = ns.Graph.ViewSize()
    eq(vw, 470 - 4)
    eq(vh, ph - 4, "the graph is taller")
    eq(ns.Details.Width(), ns.UI.RightWidth() - 36, "the details are wider")
    local rows = ns.List.Rows()
    ok(rows[panel().numRows]:GetBottom() >= ns.UI.left:GetBottom() - 0.5, "the last row fits")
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
    L.cleanView()
    local f = frame()
    local l, t = f:GetLeft(), f:GetTop()
    drag(ns.UI.titleBar, -50, 30, { at = { f:GetLeft() + 300, f:GetTop() - 12 } })
    near(f:GetLeft(), l - 50, 0.5)
    near(f:GetTop(), t + 30, 0.5)
    ok(ns.db.pos, "position saved")
    slash("/qic reset")
    eq(ns.db.pos, nil)
end)

-- ---------------------------------------------------------------- performance (lupa, not the client)
test("performance: data load, memory, Available now, Chain.Build, search keystrokes, list refresh", function()
    local clock = os.clock
    -- the data files alone, into a table of their own: time and Lua memory
    local rec = H.AddonInfo("QuestsInChains_Data")
    local fake = { quests = {}, instances = {}, zones = {}, xnames = {}, sections = { class = {}, profession = {}, event = {}, faction = {} } }
    local env = setmetatable({ QuestsInChains_LoadData = function(fn) fn(fake) end }, { __index = _G })
    local chunks = {}
    for i, file in ipairs(rec.files) do
        chunks[i] = assert(loadstring(H.ReadFile(rec.dir .. "/" .. file), "@" .. file))
        setfenv(chunks[i], env)
    end
    collectgarbage("collect")
    local m0 = collectgarbage("count")
    local t0 = clock()
    for _, fn in ipairs(chunks) do fn("QuestsInChains_Data", {}) end
    local tRun = clock() - t0
    chunks = nil
    collectgarbage("collect")
    local mem = collectgarbage("count") - m0
    fake = nil
    -- compiling too (what the client does per file)
    t0 = clock()
    for _, file in ipairs(rec.files) do assert(loadstring(H.ReadFile(rec.dir .. "/" .. file), "@" .. file)) end
    local tCompile = clock() - t0
    ok(tRun + tCompile < 1.5, "the data loads in well under a second or two")
    ok(mem < 40 * 1024, "the data takes less than 40 MB")
    -- Available now, computed afresh
    L.cleanView()
    L.chooseCategory("available")
    local worstAvail = 0
    for _ = 1, 5 do
        fire("SKILL_LINES_CHANGED")
        t0 = clock()
        ns.AvailableNow()
        worstAvail = math.max(worstAvail, clock() - t0)
    end
    -- the biggest sections: a cold list refresh (steps not cached)
    local worstRefresh, worstName = 0, nil
    local big = {}
    for _, cat in ipairs(ns.SECTION_CATS) do
        for _, e in ipairs(ns.SectionList(cat)) do big[#big + 1] = { cat = cat, e = e } end
    end
    table.sort(big, function(a, b) return #a.e.q > #b.e.q end)
    for k = 1, 5 do
        local s = big[k]
        L.chooseSection(s.cat, ns.SectionKey(s.cat, s.e))
        for _, mode in ipairs({ "aq", "name", "level" }) do
            ns.db.sort = mode
            ns.List.ClearCache()
            t0 = clock()
            ns.List.Refresh()
            local dt = clock() - t0
            if dt > worstRefresh then worstRefresh, worstName = dt, s.e.name .. " (" .. #s.e.q .. " quests, " .. mode .. ")" end
        end
    end
    ns.db.sort = "aq"
    ns.List.Refresh()
    -- search: one keystroke at a time over all quests
    local box = panel().search
    clearText(box)
    local worstKey, worstText = 0, nil
    for _, text in ipairs({ "the", "a", "e", "of the", "zzz" }) do
        clearText(box)
        local typed = ""
        for c in text:gmatch(".") do
            typed = typed .. c
            t0 = clock()
            typeText(box, c)
            local dt = clock() - t0
            if dt > worstKey then worstKey, worstText = dt, typed .. " (" .. #ns.List.Data() .. " rows)" end
        end
    end
    L.setSearch("")
    -- the slowest chain (all chains were built in the test before; else a run of its own)
    if not perf.worstBuild then
        local _, worst, id = L.buildAll({ ns.ChainOpts("A"), ns.ChainOpts("H") })
        perf.worstBuild, perf.worstBuildId = worst, id
    end
    print(string.format("PERF data: run %.0f ms + compile %.0f ms, %.1f MB of Lua memory", tRun * 1000, tCompile * 1000, mem / 1024))
    if perf.open then print(string.format("PERF first /qic (data + window): %.0f ms, %.1f MB", perf.open * 1000, perf.openMem / 1024)) end
    print(string.format("PERF Available now (all %d quests): %.1f ms", #L.sortedIDs(), worstAvail * 1000))
    print(string.format("PERF list refresh, worst: %.1f ms (%s)", worstRefresh * 1000, tostring(worstName)))
    print(string.format("PERF search keystroke, worst: %.1f ms ('%s')", worstKey * 1000, tostring(worstText)))
    print(string.format("PERF Chain.Build, worst: %.1f ms (quest %s)%s", perf.worstBuild * 1000, tostring(perf.worstBuildId),
        perf.buildAll and string.format("; all quests x 4: %.1f s", perf.buildAll) or ""))
    ok(worstAvail < 0.1, "Available now under 100 ms")
    ok(worstRefresh < 0.05, "a list refresh under 50 ms")
    ok(worstKey < 0.1, "a search keystroke under 100 ms")
    ok(perf.worstBuild < 0.05, "a chain under 50 ms")
end)

test("no globals beyond its own", function()
    L.checkGlobals()
end)
