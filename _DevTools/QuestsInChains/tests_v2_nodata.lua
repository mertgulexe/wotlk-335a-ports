-- tests_v2_nodata.lua: QuestsInChains 2.0 with its data addon disabled in the AddOns list. The
-- window opens empty and says why, the error is printed once, LoadAddOn is asked once, and nothing
-- errors. Run: python run_tests.py tests_v2_nodata.lua

local ns = H.Boot{
    addons = { "QuestsInChains" },
    player = { level = 40, class = "MAGE", race = "Gnome", zone = "Stranglethorn Vale" },
    disabled = { "QuestsInChains_Data" },
}
local L = H.LoadLib("v2_lib.lua", ns)
local frame, panel = L.frame, L.panel
local ERROR = "could not load QuestsInChains_Data"

local function errorsPrinted()
    local n, from = 0, 1
    local text = chatText()
    while true do
        local s, e = text:find(ERROR, from, true)
        if not s then return n end
        n, from = n + 1, e + 1
    end
end

test("the quest log's Chain button: one click finds the data disabled, then it goes", function()
    clearChat()
    H.SetQuestLog({ { header = true, title = "Stranglethorn Vale" }, { title = "Some quest", level = 40, id = 12 } })
    tick()
    H.OpenQuestLog(2)
    local b = ns.QuestLogButton.logButton
    ok(b:IsVisible(), "before the first try every quest may have data")
    click(b)
    eq(L.dataLoads(), 1)
    eq(errorsPrinted(), 1, "the error is printed")
    has(chatText(), "DISABLED")
    has(chatText(), "Enable it in the AddOns list")
    ok(not b:IsShown(), "the button goes: no quest is known now")
    ok(not ns.HasQuest(12))
    H.OpenQuestLog(2)
    ok(not b:IsShown())
    HideUIPanel(QuestLogFrame)
    H.SetQuestLog({})
    tick()
end)

test("the window opens empty and says why; LoadAddOn is asked once, the error told on each try (at most every 3 s)", function()
    clearChat()
    L.closeWindow()
    local calls = L.dataLoads()
    slash("/qic")
    tick()
    ok(frame():IsShown(), "the window opens")
    ok(not ns.dataLoaded)
    eq(#ns.List.Data(), 0)
    ok(findText(panel(), "The quest data (QuestsInChains_Data) is not loaded"), "the empty list says why")
    -- everything else that wants the data
    slash("/qic")
    slash("/qic")
    slash("/qic available")
    eq(ns.state.section.cat, "available")
    eq(#ns.List.Data(), 0)
    ok(findText(panel(), "The quest data (QuestsInChains_Data) is not loaded"))
    slash("/qic 12")
    slash("/qic 999999")
    slash("/qic reset")
    binding("QUESTSINCHAINS_TOGGLE")
    binding("QUESTSINCHAINS_TOGGLE")
    click(QuestsInChainsMinimapButton)
    click(QuestsInChainsMinimapButton)
    ok(not ns.OpenQuest(12))
    ok(not ns.EnsureData())
    if calls == 0 then
        eq(L.dataLoads(), 1, "LoadAddOn asked once")
        eq(errorsPrinted(), 1, "the error printed once for all those tries at one moment")
    else
        eq(L.dataLoads(), calls, "not asked again")
        ok(errorsPrinted() <= 1, "not printed more than once at one moment")
    end
    hasnt(chatText(), "is not in the chain data", "no claim about a quest the data might have")
    advance(5)
    ok(not ns.EnsureData())
    eq(L.dataLoads(), math.max(calls, 1), "LoadAddOn not asked again later")
    -- a later try says it again: /qic, /qic <id>, /qic available, the key binding, the minimap button
    local loads = L.dataLoads()
    local tries = {
        function() L.closeWindow() slash("/qic") end,
        function() slash("/qic 12") end,
        function() slash("/qic available") end,
        function() L.closeWindow() binding("QUESTSINCHAINS_TOGGLE") end,
        function() L.closeWindow() click(QuestsInChainsMinimapButton) end,
    }
    for i, try in ipairs(tries) do
        advance(3.5)
        clearChat()
        try()
        eq(errorsPrinted(), 1, "try " .. i .. ": the error again")
        has(chatText(), "Enable it in the AddOns list")
        clearChat()
        slash("/qic 12")
        eq(errorsPrinted(), 0, "try " .. i .. ": not again right after it")
    end
    eq(L.dataLoads(), loads, "LoadAddOn not asked again (the addon is disabled)")
    L.closeWindow()
    advance(3.5)
    clearChat()
    L.openWindow()
    L.closeWindow()
    eq(errorsPrinted(), 1, "closing the window says nothing")
end)

test("the menus, search, sort and filters work on an empty window", function()
    L.cleanView()
    click(panel().catButton)
    local entries = L.menuEntries()
    L.closeMenu()
    eq(#entries, #ns.CATEGORIES)
    for _, c in ipairs(ns.CATEGORIES) do
        L.chooseCategory(c.key)
        eq(#ns.List.Data(), 0, c.name .. ": empty")
        local sb = panel().sectionButton
        if sb:IsEnabled() == 1 then
            click(sb)
            local menu = ns.List.MenuFrame()
            if menu:IsShown() then L.closeMenu() end
        end
    end
    L.chooseCategory("instance")
    L.setSearch("the")
    eq(#ns.List.Data(), 0)
    L.setSearch("")
    L.setMyClass(false)
    L.setHideCompleted(true)
    L.setMyClass(true)
    L.setHideCompleted(false)
    click(panel().factionButton)
    L.closeMenu()
    click(panel().sortButton)
    L.closeMenu()
    fire("QUEST_LOG_UPDATE")
    fire("SKILL_LINES_CHANGED")
    fire("UPDATE_FACTION")
    H.SetLevel(41)
    tick()
    advance(1)
    ok(frame():IsShown())
end)

test("enabling the addon later does not retry this session (a /reload loads it)", function()
    ok(ns.EnsureData() == false)
    local calls = L.dataLoads()
    EnableAddOn("QuestsInChains_Data")
    L.closeWindow()
    slash("/qic")
    ok(not ns.EnsureData())
    eq(L.dataLoads(), calls, "no new LoadAddOn")
    ok(not ns.dataLoaded)
    L.closeWindow()
end)

test("no globals beyond its own", function()
    L.checkGlobals()
end)
