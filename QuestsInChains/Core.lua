-- Core.lua: namespace, the data loading, saved variables, events, quest status, sections, the
-- "Available now" list, slash commands, key binding.
local addonName, ns = ...

ns.addonName = addonName
ns.TITLE = "Quests in Chains"
ns.DB_VERSION = 2
ns.DATA_ADDON = "QuestsInChains_Data"
local DATA_VERSION = 2 -- the data layout this code reads

local band = bit.band
local floor = math.floor
local pairs, ipairs, type, tonumber, tostring = pairs, ipairs, type, tonumber, tostring

-- ---------------------------------------------------------------- the data
-- The quest data lives in the load-on-demand addon QuestsInChains_Data (ns.EnsureData loads it the
-- first time the window or a quest is opened). Until then every table is empty, so the rest of the
-- code never has to check whether it is there.
ns.quests = {}      -- [questID] = record
ns.instances = {}   -- AtlasQuest's instances, in display order
ns.zones = {}       -- { id=, name=, cont=, lr=, q = { questIDs } }, by continent and name
ns.sections = { class = {}, profession = {}, event = {}, faction = {} }
ns.xnames = {}      -- [questID] = name, for referenced quests that are not in the data
ns.dataLoaded = false

-- the data addon's entry point: every data file hands its chunks of data to this function
function QuestsInChains_LoadData(fn)
    if type(fn) == "function" then fn(ns) end
end

-- ---------------------------------------------------------------- constants
-- Questie's classKeys (Database/QuestieDB.lua), keyed by UnitClass's file name
ns.CLASS_BITS = {
    WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32,
    SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024,
}
ns.CLASS_LIST = {
    { 1, "Warrior" }, { 2, "Paladin" }, { 4, "Hunter" }, { 8, "Rogue" }, { 16, "Priest" },
    { 32, "Death Knight" }, { 64, "Shaman" }, { 128, "Mage" }, { 256, "Warlock" }, { 1024, "Druid" },
}
-- Questie's raceKeys, keyed by UnitRace's file name
ns.RACE_BITS = {
    Human = 1, Orc = 2, Dwarf = 4, NightElf = 8, Scourge = 16, Tauren = 32, Gnome = 64, Troll = 128,
    BloodElf = 512, Draenei = 1024,
}
ns.RACE_LIST = {
    { 1, "Human" }, { 2, "Orc" }, { 4, "Dwarf" }, { 8, "Night Elf" }, { 16, "Undead" },
    { 32, "Tauren" }, { 64, "Gnome" }, { 128, "Troll" }, { 512, "Blood Elf" }, { 1024, "Draenei" },
}
ns.EXPANSIONS = { "Classic", "The Burning Crusade", "Wrath of the Lich King" }
ns.KIND_ICONS = {
    dungeon = "Interface\\LFGFrame\\LFGIcon-Dungeon",
    raid = "Interface\\LFGFrame\\LFGIcon-Raid",
    battleground = "Interface\\LFGFrame\\LFGIcon-Battleground",
}
ns.ZONE_KIND_ICONS = { d = ns.KIND_ICONS.dungeon, r = ns.KIND_ICONS.raid, b = ns.KIND_ICONS.battleground }
ns.STATUS_TEXT = {
    completed = "Completed", active = "In quest log", available = "Available", locked = "Locked",
    unavailable = "Unavailable", otherclass = "Other class", otherrace = "Other race",
}
ns.STATUS_COLOR = {
    completed = { 0.25, 0.75, 0.25 }, active = { 1, 0.82, 0 }, available = { 1, 1, 1 },
    locked = { 0.6, 0.6, 0.6 }, unavailable = { 0.85, 0.3, 0.3 }, otherclass = { 0.85, 0.3, 0.3 },
    otherrace = { 0.85, 0.3, 0.3 },
}
-- statuses of quests the player cannot do (now or any more)
ns.CANNOT = { unavailable = true, otherclass = true, otherrace = true }

-- the names of the skills (professions and Riding) that quests can require (Questie's skill line
-- IDs), for the "Requires ..." lines
ns.PROFESSION_NAME = {
    [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering", [182] = "Herbalism",
    [773] = "Inscription", [755] = "Jewelcrafting", [165] = "Leatherworking", [186] = "Mining", [393] = "Skinning",
    [197] = "Tailoring", [185] = "Cooking", [129] = "First Aid", [356] = "Fishing", [762] = "Riding",
}
ns.PROFESSION_ICON = {
    [171] = "Interface\\Icons\\Trade_Alchemy", [164] = "Interface\\Icons\\Trade_BlackSmithing",
    [333] = "Interface\\Icons\\Trade_Engraving", [202] = "Interface\\Icons\\Trade_Engineering",
    [182] = "Interface\\Icons\\Trade_Herbalism", [773] = "Interface\\Icons\\INV_Inscription_Tradeskill01",
    [755] = "Interface\\Icons\\INV_Misc_Gem_01", [165] = "Interface\\Icons\\Trade_LeatherWorking",
    [186] = "Interface\\Icons\\Trade_Mining", [393] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
    [197] = "Interface\\Icons\\Trade_Tailoring", [185] = "Interface\\Icons\\INV_Misc_Food_15",
    [129] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice", [356] = "Interface\\Icons\\Trade_Fishing",
    [762] = "Interface\\Icons\\Ability_Mount_RidingHorse",
}

-- the class icons of the scoreboard (one texture, cut by texture coordinates)
ns.CLASS_ICON_FILE = "Interface\\WorldStateFrame\\Icons-Classes"
ns.CLASS_ICON_COORDS = {
    WARRIOR = { 0, 0.25, 0, 0.25 }, MAGE = { 0.25, 0.49609375, 0, 0.25 },
    ROGUE = { 0.49609375, 0.7421875, 0, 0.25 }, DRUID = { 0.7421875, 0.98828125, 0, 0.25 },
    HUNTER = { 0, 0.25, 0.25, 0.5 }, SHAMAN = { 0.25, 0.49609375, 0.25, 0.5 },
    PRIEST = { 0.49609375, 0.7421875, 0.25, 0.5 }, WARLOCK = { 0.7421875, 0.98828125, 0.25, 0.5 },
    PALADIN = { 0, 0.25, 0.5, 0.75 }, DEATHKNIGHT = { 0.25, 0.49609375, 0.5, 0.75 },
}

-- the continents of ns.zones (zone.cont)
ns.CONTINENTS = { "Eastern Kingdoms", "Kalimdor", "Outland", "Northrend", "Other" }

-- the categories of the left list, in the order of its menu
ns.CATEGORIES = {
    { key = "available", name = "Available now", icon = "Interface\\GossipFrame\\AvailableQuestIcon" },
    { key = "instance", name = "Dungeons & raids", icon = "Interface\\LFGFrame\\LFGIcon-Dungeon" },
    { key = "zone", name = "Zones", icon = "Interface\\Icons\\INV_Misc_Map_01" },
    { key = "class", name = "Class quests", icon = "Interface\\Icons\\INV_Misc_Book_11" },
    { key = "profession", name = "Professions", icon = "Interface\\Icons\\Trade_BlackSmithing" },
    { key = "event", name = "World events", icon = "Interface\\Icons\\INV_Misc_Gift_02" },
    { key = "faction", name = "Factions", icon = "Interface\\Icons\\INV_Shirt_GuildTabard_01" },
}
local CATEGORY = {}
for _, c in ipairs(ns.CATEGORIES) do CATEGORY[c.key] = c end
function ns.Category(cat) return CATEGORY[cat] end

-- the colour of a quest's name, as AtlasQuest colours its quest list (AtlasQuestSetTextandButtons):
-- by the quest's level against the player's, blue while it is in the quest log, white once it is
-- finished (completed on the server, or ticked as finished in AtlasQuest). AtlasQuest's own options
-- apply too: "no colour check" makes every level yellow, and its quest log check can be off.
ns.QUEST_COLORS = {
    -- AtlasQuest's colours (Grau, Gruen, Gelb, Orange, Rot, Blau, WHITE)
    grey = { 0.616, 0.616, 0.616 },    -- 8 or more levels below the player
    green = { 0.118, 1, 0 },           -- 3 to 7 levels below
    yellow = { 1, 0.824, 0 },          -- up to 2 levels above or below
    orange = { 1, 0.502, 0 },          -- 3 or 4 levels above
    red = { 1, 0, 0 },                 -- 5 or more levels above
    blue = { 0, 0.439, 0.867 },        -- in the quest log
    white = { 1, 1, 1 },               -- finished
    -- the "Daily" / "Weekly" and "Requires <skill>" lines of tooltips and details
    daily = { 0.3, 0.65, 1 },
    profession = { 1, 0.55, 0.15 },
}

-- is the quest ticked as finished in AtlasQuest (in any of its AtlasQuest slots)?
local function AtlasQuestFinished(id)
    local aq = rawget(_G, "AQ")
    if type(aq) ~= "table" then return false end
    for _, s in ipairs(ns.SlotsOf(id) or {}) do
        local inst = ns.instances[s.inst]
        if inst and aq["AQFinishedQuest_Inst" .. inst.aq .. "Quest" .. s.slot .. (s.side == "H" and "_HORDE" or "")] == 1 then
            return true
        end
    end
    return false
end
ns.AtlasQuestFinished = AtlasQuestFinished

-- the level colour, with AtlasQuest's limits (the quest's level minus the player's)
function ns.LevelColorName(questLevel)
    local d = (tonumber(questLevel) or ns.PlayerLevel()) - ns.PlayerLevel()
    if d >= -2 and d <= 2 then return "yellow" end
    if d > 2 and d <= 4 then return "orange" end
    if d >= 5 then return "red" end
    if d < -7 then return "grey" end
    return "green"
end

-- the colour name of a quest: white (finished), blue (in the quest log), or its level colour
function ns.QuestCategory(id, status)
    status = status or ns.Status(id)
    if status == "completed" or AtlasQuestFinished(id) then return "white" end
    if status == "active" and not rawget(_G, "AQCheckQuestlog") then return "blue" end
    if rawget(_G, "AQNOColourCheck") then return "yellow" end
    local q = ns.quests[id]
    return ns.LevelColorName(q and (q.lv or q.rl))
end

function ns.QuestColor(id, status)
    local c = ns.QUEST_COLORS[ns.QuestCategory(id, status)]
    return c[1], c[2], c[3] -- (exactly three values: callers pass them on to SetTextColor and the like)
end
-- the colour legend (the "i" button of the list)
ns.LEGEND = {
    { "red", "5 or more levels above you" }, { "orange", "3 to 4 levels above you" }, { "yellow", "Within 2 levels of you" },
    { "green", "3 to 7 levels below you" }, { "grey", "8 or more levels below you" }, { "blue", "In your quest log" },
    { "white", "Completed" },
}
ns.FACTION_NAMES = { A = "Alliance", H = "Horde" }

-- ---------------------------------------------------------------- helpers
local CHAT_PREFIX = "|cffffd100Quests in Chains:|r "
function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage(CHAT_PREFIX .. tostring(msg))
end

function ns.ColorCode(r, g, b)
    local function c(v)
        v = floor((v or 1) * 255 + 0.5)
        if v < 0 then v = 0 elseif v > 255 then v = 255 end
        return v
    end
    return string.format("|cff%02x%02x%02x", c(r), c(g), c(b))
end

-- difficulty colour of a quest level (scaling quests, without a level, count as the player's level)
function ns.DifficultyColor(lv)
    lv = tonumber(lv) or UnitLevel("player") or 1
    local c = GetQuestDifficultyColor(lv)
    if type(c) ~= "table" then return 1, 0.82, 0 end
    return c.r, c.g, c.b
end

function ns.QuestLink(id)
    local q = ns.quests[id]
    local name = q and q.n or ("Quest " .. tostring(id))
    local level = (q and (q.lv or q.rl)) or 0
    return string.format("|cffffff00|Hquest:%d:%d|h[%s]|h|r", id, level, name)
end

-- shift-click: put a quest link into the open chat edit box; true when it was inserted
function ns.InsertQuestLink(id)
    if not ChatEdit_GetActiveWindow() then return false end
    return ChatEdit_InsertLink(ns.QuestLink(id)) and true or false
end

function ns.FactionOf(unitFaction)
    return unitFaction == "Horde" and "H" or "A"
end

-- classes and races of a quest, as text (nil when unrestricted)
function ns.ClassText(mask)
    if not mask then return nil end
    local t = {}
    for _, c in ipairs(ns.CLASS_LIST) do
        if band(mask, c[1]) ~= 0 then t[#t + 1] = c[2] end
    end
    return #t > 0 and table.concat(t, ", ") or nil
end
function ns.RaceText(mask)
    if not mask then return nil end
    local t = {}
    for _, r in ipairs(ns.RACE_LIST) do
        if band(mask, r[1]) ~= 0 then t[#t + 1] = r[2] end
    end
    return #t > 0 and table.concat(t, ", ") or nil
end

-- AtlasQuest slots of each quest: ns.SlotsOf(id) -> { { inst = index, side = "A"/"H", slot = b }, ... }
local slotIndex
function ns.SlotsOf(id)
    if not slotIndex then
        slotIndex = {}
        for i, inst in ipairs(ns.instances) do
            for _, side in ipairs({ "A", "H" }) do
                for _, s in ipairs(inst[side == "A" and "a" or "h"] or {}) do
                    local qid = s[2]
                    if qid then
                        local l = slotIndex[qid]
                        if not l then l = {} slotIndex[qid] = l end
                        l[#l + 1] = { inst = i, side = side, slot = s[1] }
                    end
                end
            end
        end
    end
    return slotIndex[id]
end

-- the first instance (display order) whose list for this side holds the quest
function ns.FirstInstanceOf(id, side)
    for _, s in ipairs(ns.SlotsOf(id) or {}) do
        if s.side == side then return s.inst, s.slot end
    end
    return nil
end

function ns.InstanceByAQ(aq)
    for i, inst in ipairs(ns.instances) do
        if inst.aq == aq then return i end
    end
    return nil
end

-- AtlasQuest's localized text Inst<N>Quest<b>[_HORDE]<suffix>, or nil
function ns.AQText(aq, slot, side, suffix)
    local v = rawget(_G, "Inst" .. aq .. "Quest" .. slot .. (side == "H" and "_HORDE" or "") .. (suffix or ""))
    if type(v) == "string" then return v end
    return nil
end
function ns.AtlasQuestLoaded()
    return type(rawget(_G, "AQButton_SetText")) == "function"
end

-- ---------------------------------------------------------------- sections
-- A section is what the list shows: an instance (key = index into ns.instances), a zone (key = its
-- area ID) or an entry of ns.sections (key = class file name, skill line ID, event slug or faction
-- ID). The indexes below are built once, the first time they are needed after the data loaded.

-- the sections of a category, in their order (nil for "available" and unknown categories)
function ns.SectionList(cat)
    if cat == "zone" then return ns.zones end
    if cat == "instance" then return ns.instances end
    return ns.sections[cat]
end

-- the key of a section entry (zones are keyed by their area ID)
function ns.SectionKey(cat, entry, index)
    if cat == "instance" then return index end
    if cat == "zone" then return entry.id end
    return entry.key
end

local sectionByKey   -- [cat][key] = entry (not instances: their key is the index)
local questSections  -- [questID] = { { cat=, key=, entry= }, ... } (zones first, then the categories)
local zoneByName     -- [zone name] = entry
local SECTION_CATS = { "zone", "class", "profession", "event", "faction" }
ns.SECTION_CATS = SECTION_CATS

local function SectionIndex()
    if sectionByKey then return end
    sectionByKey, questSections, zoneByName = {}, {}, {}
    for _, cat in ipairs(SECTION_CATS) do
        local byKey = {}
        sectionByKey[cat] = byKey
        for _, e in ipairs(ns.SectionList(cat) or {}) do
            local key = ns.SectionKey(cat, e)
            if key ~= nil then
                byKey[key] = e
                if cat == "zone" and e.name then zoneByName[e.name] = e end
                local seen = {}
                for _, id in ipairs(e.q or {}) do
                    if not seen[id] then
                        seen[id] = true
                        local l = questSections[id]
                        if not l then l = {} questSections[id] = l end
                        l[#l + 1] = { cat = cat, key = key, entry = e }
                    end
                end
            end
        end
    end
end

-- the entry of a section (an instance, a zone or an entry of ns.sections), or nil
function ns.Section(cat, key)
    if key == nil then return nil end
    if cat == "instance" then return ns.instances[key] end
    SectionIndex()
    local byKey = sectionByKey[cat]
    return byKey and byKey[key] or nil
end

function ns.ZoneByName(name)
    if not name then return nil end
    SectionIndex()
    return zoneByName[name]
end

-- the zone and category sections that list a quest: { { cat=, key=, entry= }, ... } (do not modify)
local NONE = {}
function ns.SectionsOf(id)
    SectionIndex()
    return questSections[id] or NONE
end

-- is the quest in that section's list?
function ns.SectionHas(cat, key, id)
    if cat == "instance" then
        for _, s in ipairs(ns.SlotsOf(id) or NONE) do
            if s.inst == key then return true end
        end
        return false
    end
    for _, s in ipairs(ns.SectionsOf(id)) do
        if s.cat == cat and s.key == key then return true end
    end
    return false
end

-- the world event of a quest (its entry of ns.sections.event), or nil
function ns.EventOf(id)
    for _, s in ipairs(ns.SectionsOf(id)) do
        if s.cat == "event" then return s.entry end
    end
    return nil
end

-- the icon of a section: texture, texture coordinates (nil: the whole texture)
function ns.SectionIcon(cat, entry)
    if cat == "instance" then return entry and ns.KIND_ICONS[entry.kind] end
    if cat == "class" and entry and ns.CLASS_ICON_COORDS[entry.key] then
        return ns.CLASS_ICON_FILE, ns.CLASS_ICON_COORDS[entry.key]
    end
    if cat == "profession" and entry and ns.PROFESSION_ICON[entry.key] then return ns.PROFESSION_ICON[entry.key] end
    local c = CATEGORY[cat]
    return c and c.icon
end

local function ResetIndexes()
    slotIndex = nil
    sectionByKey, questSections, zoneByName = nil, nil, nil
end

-- ---------------------------------------------------------------- timers (a private OnUpdate frame)
local timerFrame = CreateFrame("Frame")
timerFrame:Hide()
local timers = {}
function ns.After(delay, fn, key)
    if key then
        for i = #timers, 1, -1 do
            if timers[i].key == key then table.remove(timers, i) end
        end
    end
    timers[#timers + 1] = { at = GetTime() + delay, fn = fn, key = key }
    timerFrame:Show()
end
function ns.Cancel(key)
    for i = #timers, 1, -1 do
        if timers[i].key == key then table.remove(timers, i) end
    end
    if #timers == 0 then timerFrame:Hide() end
end
function ns.Pending(key)
    for _, t in ipairs(timers) do
        if t.key == key then return true end
    end
    return false
end
timerFrame:SetScript("OnUpdate", function(self)
    local now = GetTime()
    local due
    for i = #timers, 1, -1 do
        if timers[i].at <= now then
            due = due or {}
            table.insert(due, 1, timers[i])
            table.remove(timers, i)
        end
    end
    if #timers == 0 then self:Hide() end
    if due then
        for _, t in ipairs(due) do t.fn() end
    end
end)

-- ---------------------------------------------------------------- saved variables
local DEFAULT_ANGLE = 200
ns.MIN_W, ns.MIN_H = 1020, 560 -- the window's default and smallest size
local VALID_POINTS = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}
local function finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- a section key of the right type: zones, professions and factions are numbers, classes and events
-- strings; instances are saved as lastInstance and "available" has none
local KEY_TYPE = { zone = "number", profession = "number", faction = "number", class = "string", event = "string" }
local function ValidKey(cat, key)
    if cat == "instance" or cat == "available" then return true end
    local t = KEY_TYPE[cat]
    if t == "number" then return finite(key) end
    return type(key) == t and key ~= "" and #key <= 64
end

-- every field is checked; anything of a wrong type or out of range gets its default
function ns.ValidateDB(db)
    if type(db) ~= "table" then db = {} end
    local out = { version = ns.DB_VERSION }
    local p = db.pos
    if type(p) == "table" and VALID_POINTS[p.point] and VALID_POINTS[p.relPoint] and finite(p.x) and finite(p.y)
        and p.x > -10000 and p.x < 10000 and p.y > -10000 and p.y < 10000 then
        out.pos = { point = p.point, relPoint = p.relPoint, x = p.x, y = p.y }
    end
    local mm = type(db.minimap) == "table" and db.minimap or {}
    out.minimap = { angle = DEFAULT_ANGLE, hide = false }
    if finite(mm.angle) then out.minimap.angle = mm.angle % 360 end
    if type(mm.hide) == "boolean" then out.minimap.hide = mm.hide end
    if type(db.myClassOnly) == "boolean" then out.myClassOnly = db.myClassOnly else out.myClassOnly = true end
    if type(db.hideCompleted) == "boolean" then out.hideCompleted = db.hideCompleted else out.hideCompleted = false end
    -- the last section shown. The data is not loaded yet, so only the shapes are checked here; whether
    -- the instance, zone or section still exists is checked once it loads (ns.ValidateSections).
    -- Version 1 knew only instances (lastInstance, AtlasQuest's instance number): it means the
    -- instance category, which is also the default.
    if type(db.lastInstance) == "number" and db.lastInstance >= 1 and db.lastInstance == floor(db.lastInstance) then
        out.lastInstance = db.lastInstance
    end
    local ls = db.lastSection
    if (db.version or 1) >= 2 and type(ls) == "table" and CATEGORY[ls.cat] and ValidKey(ls.cat, ls.key) then
        out.lastSection = { cat = ls.cat, key = (ls.cat ~= "instance" and ls.cat ~= "available") and ls.key or nil }
    else
        out.lastSection = { cat = "instance" }
    end
    -- the last section of each category (a category opens on it again)
    out.sectionKeys = {}
    if type(db.sectionKeys) == "table" then
        for _, cat in ipairs(SECTION_CATS) do
            local k = db.sectionKeys[cat]
            if k ~= nil and ValidKey(cat, k) then out.sectionKeys[cat] = k end
        end
    end
    -- list order: AtlasQuest's (aq; "Default" outside the instances: the data's chain order), by name or by level
    out.sort = (db.sort == "name" or db.sort == "level") and db.sort or "aq"
    -- window size (the right panel and the height grow; the minimum is the default size)
    local s = db.size
    if type(s) == "table" and finite(s.w) and finite(s.h) and s.w >= ns.MIN_W and s.h >= ns.MIN_H and s.w <= 4000 and s.h <= 3000 then
        out.size = { w = math.floor(s.w + 0.5), h = math.floor(s.h + 0.5) }
    end
    return out
end

-- ---------------------------------------------------------------- state
ns.completed = {}       -- [questID] = true, from the server
ns.haveCompleted = false
ns.active = {}          -- [questID] = true, from the quest log
ns.statusVersion = 0
ns.state = {
    faction = "A",      -- the faction shown (the player's at login; not saved)
    section = nil,      -- the list's section { cat = category key, key = section key } (nil until the data loads)
    instance = nil,     -- index into ns.instances while the section is an instance (nil otherwise)
    search = "",
    row = nil,          -- selected list row { inst=, side=, slot=, id=, title= }
    root = nil,         -- quest the graph is built for
    selected = nil,     -- selected card
}
ns.db = ns.ValidateDB(nil)

local listeners = {}
function ns.On(event, fn)
    listeners[event] = listeners[event] or {}
    table.insert(listeners[event], fn)
end
function ns.Fire(event, ...)
    for _, fn in ipairs(listeners[event] or {}) do fn(...) end
end

-- UnitLevel can still report the old level while PLAYER_LEVEL_UP is handled; the event's level
-- counts until UnitLevel catches up (levels only go up)
local levelUp
function ns.PlayerLevel()
    local l = UnitLevel("player") or 1
    if levelUp and levelUp > l then return levelUp end
    return l
end

-- ---------------------------------------------------------------- the shown section
-- the section a category opens on: the one shown last, else the player's own (class, current zone),
-- else the first
function ns.DefaultSectionKey(cat)
    if cat == "available" then return nil end
    if cat == "instance" then
        local i = ns.db.lastInstance and ns.InstanceByAQ(ns.db.lastInstance)
        return i or (ns.instances[1] and 1) or nil
    end
    local saved = ns.db.sectionKeys and ns.db.sectionKeys[cat]
    if saved ~= nil and ns.Section(cat, saved) then return saved end
    if cat == "class" and ns.playerClass and ns.Section(cat, ns.playerClass) then return ns.playerClass end
    if cat == "zone" then
        local z = ns.ZoneByName(GetRealZoneText and GetRealZoneText())
        if z then return z.id end
    end
    local first = (ns.SectionList(cat) or NONE)[1]
    return first and ns.SectionKey(cat, first) or nil
end

-- show a section: sets ns.state.section (and ns.state.instance for an instance) and remembers it.
-- A missing or unknown key opens the category's default section.
function ns.ApplySection(cat, key)
    if not CATEGORY[cat] then cat = "instance" end
    local st = ns.state
    if not ns.dataLoaded then
        -- nothing can be checked (or remembered) yet
        st.section = { cat = cat, key = key }
        st.instance = nil
        return
    end
    if cat == "available" then
        key = nil
    elseif not ns.Section(cat, key) then
        key = ns.DefaultSectionKey(cat)
    end
    st.section = { cat = cat, key = key }
    st.instance = (cat == "instance") and key or nil
    local db = ns.db
    db.lastSection = { cat = cat, key = (cat ~= "instance") and key or nil }
    if cat == "instance" then
        if key then db.lastInstance = ns.instances[key].aq end
    elseif key ~= nil then
        db.sectionKeys[cat] = key
    end
end

-- after the data loaded: drop the saved sections that do not exist (any more)
function ns.ValidateSections()
    local db = ns.db
    if db.lastInstance and not ns.InstanceByAQ(db.lastInstance) then db.lastInstance = nil end
    for cat, k in pairs(db.sectionKeys) do
        if not ns.Section(cat, k) then db.sectionKeys[cat] = nil end
    end
    local ls = db.lastSection
    if ls.cat ~= "instance" and ls.cat ~= "available" and not ns.Section(ls.cat, ls.key) then
        db.lastSection = { cat = "instance" }
    end
end

-- the saved section (or the default) as the shown one
function ns.RestoreSection()
    local ls = ns.db.lastSection
    ns.ApplySection(ls.cat, ls.cat ~= "instance" and ls.key or nil)
end

-- ---------------------------------------------------------------- quest status
local function FactionVisible(id, faction)
    local q = ns.quests[id]
    return q ~= nil and (q.fa == nil or q.fa == faction)
end
ns.FactionVisible = FactionVisible

local function AnyIn(list, a, b)
    if list then
        for _, x in ipairs(list) do
            if a[x] or (b and b[x]) then return true end
        end
    end
    return false
end

-- completed, active, otherclass, otherrace, unavailable, available or locked (checked in this order).
-- The rules follow Questie's IsDoable (Database/QuestieDB.lua):
-- - unavailable: an exclusive quest (ex, xo), the next quest in the chain (nx) or the target of a
--   breadcrumb (bf) is completed or in the quest log;
-- - with a preQuestSingle list (one), one of its quests must be completed and pre is not checked;
-- - otherwise every pre quest must be completed, or (unless the entry was negative, ps) one of the
--   quests it excludes;
-- - lead and bc parents never block, and only faction-visible parents count, so a faction that
--   cannot do a parent is not locked by it.
-- The race is only checked for the player's own faction (rc lists races of one faction).
function ns.Status(id, faction)
    local completed, active = ns.completed, ns.active
    if completed[id] then return "completed" end
    if active[id] then return "active" end
    local q = ns.quests[id]
    if not q then return "locked" end
    faction = faction or ns.state.faction
    local cb, rb = ns.playerClassBit, ns.playerRaceBit
    if q.cl and cb and band(q.cl, cb) == 0 then return "otherclass" end
    if q.rc and rb and faction == ns.playerFaction and band(q.rc, rb) == 0 then return "otherrace" end
    if AnyIn(q.ex, completed, active) or AnyIn(q.xo, completed, active)
        or AnyIn(q.nx, completed, active) or AnyIn(q.bf, completed, active) then
        return "unavailable"
    end
    if q.one then
        local any = false
        for _, p in ipairs(q.one) do
            if FactionVisible(p, faction) then
                if completed[p] then return "available" end
                any = true
            end
        end
        return any and "locked" or "available"
    end
    if q.pre then
        local strict
        if q.ps then
            strict = {}
            for _, p in ipairs(q.ps) do strict[p] = true end
        end
        local Q = ns.quests
        for _, p in ipairs(q.pre) do
            if FactionVisible(p, faction) and not completed[p] then
                local pq = Q[p]
                if (strict and strict[p]) or not (AnyIn(pq.ex, completed) or AnyIn(pq.xo, completed)) then
                    return "locked"
                end
            end
        end
    end
    return "available"
end

function ns.ClassBitFilter()
    if ns.db.myClassOnly then return ns.playerClassBit end
    return nil
end
-- the race filter only applies to the player's own faction
function ns.RaceBitFilter(faction)
    if ns.db.myClassOnly and (faction or ns.state.faction) == ns.playerFaction then return ns.playerRaceBit end
    return nil
end
function ns.ChainOpts(faction)
    faction = faction or ns.state.faction
    return {
        faction = faction,
        classBit = ns.ClassBitFilter(),
        raceBit = ns.RaceBitFilter(faction),
        status = function(id) return ns.Status(id, faction) end,
    }
end
-- the filters of the graph as one key (for caches)
function ns.FilterKey(faction)
    faction = faction or ns.state.faction
    return faction .. ":" .. tostring(ns.ClassBitFilter() or 0) .. ":" .. tostring(ns.RaceBitFilter(faction) or 0)
end
-- does a quest count for the character under the current filters (the list's progress bar)? Its
-- class and race, while "My class/race" is on
function ns.Counts(id, faction)
    local q = ns.quests[id]
    if not q then return false end
    faction = faction or ns.state.faction
    if q.fa and q.fa ~= faction then return false end
    local cb, rb = ns.ClassBitFilter(), ns.RaceBitFilter(faction)
    if cb and q.cl and band(q.cl, cb) == 0 then return false end
    if rb and q.rc and band(q.rc, rb) == 0 then return false end
    return true
end

-- ---------------------------------------------------------------- Available now
-- The quests the character can take right now. Skills and reputations are read from the client
-- when first needed and again after SKILL_LINES_CHANGED / UPDATE_FACTION.
local skillRanks    -- [skill name] = rank
local standings     -- [faction name] = reputation value (barValue)
local standingsHidden -- a collapsed header of the reputation frame hides factions from the client's list
local availVersion = 0

-- the player's rank in a skill line (Questie's skill line ID), 0 without it. Skills under a collapsed
-- header of the skill frame are not listed by the client: they count as missing.
function ns.PlayerSkillRank(skillId)
    if not skillRanks then
        skillRanks = {}
        for i = 1, tonumber((GetNumSkillLines())) or 0 do
            local name, isHeader, _, rank = GetSkillLineInfo(i)
            if name and not isHeader then skillRanks[name] = tonumber(rank) or 0 end
        end
    end
    local name = ns.PROFESSION_NAME[skillId]
    return name and skillRanks[name] or 0
end

-- the player's reputation with a faction (by name), nil when the client does not list it (not met
-- yet, or under a collapsed header). The headers are not expanded: that would change the player's
-- reputation frame and fire UPDATE_FACTION again.
function ns.PlayerStanding(factionName)
    if not standings then
        standings, standingsHidden = {}, false
        for i = 1, tonumber((GetNumFactions())) or 0 do
            local name, _, _, _, _, barValue, _, _, isHeader, isCollapsed, hasRep = GetFactionInfo(i)
            if name then
                if isHeader and isCollapsed then standingsHidden = true end
                if not isHeader or hasRep then standings[name] = tonumber(barValue) or 0 end
            end
        end
    end
    return factionName and standings[factionName]
end

-- the reputation of a faction the character has not met (the client lists only met factions), as
-- the server starts it and Questie counts it (QuestieReputation): hostile for the factions that start
-- below neutral, the Aldor and the Scryers by race (draenei are friendly with the Aldor and hostile
-- with the Scryers, blood elves the other way round), neutral (0) for the rest
local BELOW_NEUTRAL = {
    [87] = true, [576] = true, [910] = true, [941] = true, -- Bloodsail, Timbermaw, Brood of Nozdormu, Mag'har
    [970] = true, [978] = true, [1015] = true, [1119] = true, -- Sporeggar, Kurenai, Netherwing, Sons of Hodir
}
local ALDOR, SCRYERS = 932, 934
local function UnmetStanding(factionId)
    if BELOW_NEUTRAL[factionId] then return -36000 end
    local race = ns.playerRace
    if factionId == ALDOR or factionId == SCRYERS then
        local friend = (race == "Draenei" and ALDOR) or (race == "BloodElf" and SCRYERS)
        if friend then return friend == factionId and 3500 or -3500 end
    end
    return 0
end
ns.UnmetStanding = UnmetStanding

-- the player's reputation for a quest's limit { factionId, value, name }: the client's value, else
-- the starting value of an unmet faction. nil when that cannot be known: a collapsed header of the
-- reputation frame may hide the faction.
local function LimitStanding(r)
    local v = ns.PlayerStanding(r[3])
    if v then return v end
    if standingsHidden then return nil end
    return UnmetStanding(r[1])
end

-- the reputation limits of a quest: mr = { factionId, value, name } at least, xr below
local function RepOK(q)
    local mr, xr = q.mr, q.xr
    if mr then
        local v = LimitStanding(mr)
        if v then
            if v < mr[2] then return false end
        elseif mr[2] > 0 then
            return false -- (a hidden faction: it may be the player's, but neutral at best when it is not)
        end
    end
    if xr then
        local v = LimitStanding(xr)
        if v and v >= xr[2] then return false end
    end
    return true
end

-- can the character take the quest now? Its own faction (not the browsed one), class and race (not
-- the "My class/race" box), level (not above the player's, not grey), skill and reputation; world
-- event quests are left out (the event may not be on)
function ns.IsAvailableNow(id)
    local q = ns.quests[id]
    if not q or q.ev then return false end
    local pf = ns.playerFaction
    if not pf or (q.fa and q.fa ~= pf) then return false end
    local level = ns.PlayerLevel()
    local req = q.rl or q.lv
    if req and req > level then return false end
    if q.lv and q.lv < level - 7 then return false end
    -- (rank 0: the skill itself; a known skill has rank 1 or more)
    if q.sk and ns.PlayerSkillRank(q.sk[1]) < math.max(q.sk[2] or 0, 1) then return false end
    if (q.mr or q.xr) and not RepOK(q) then return false end
    return ns.Status(id, pf) == "available"
end

-- the zone a quest of "Available now" is listed under: its zone `zn`. Quests of a QuestSort (class,
-- profession and event quests: zn is "Death Knight", "Cooking", ...; the QuestSorts of the zone list,
-- "Tournament", have a negative ID) go under the zone of their quest giver instead, so that the death
-- knights' quests show in the Scarlet Enclave and its header comes first there; without a quest
-- giver's zone they keep the QuestSort's name.
function ns.AvailableZone(q)
    local zn = q.zn
    local z = zn and not q.zk and ns.ZoneByName(zn)
    if zn and (q.zk or (z and z.id > 0)) then return zn end
    local st = q.st
    if st and st[1] ~= "item" and st[3] then return st[3] end
    return zn or "Other"
end

-- the rows of the "Available now" list: per zone a header row { headerRow = true, title = zone,
-- count = n }, then its quests { id=, title=, label=, display=, side= }. The player's current zone
-- comes first, then the zones by their lowest quest level; in a zone by level, then name. Cached
-- until the status, the level, a skill, a reputation or the zone changes. (Do not modify the rows.)
local availCache, availKey, availCount = nil, nil, 0
function ns.AvailableNow()
    local here = GetRealZoneText and GetRealZoneText() or ""
    local key = ns.statusVersion .. ":" .. ns.PlayerLevel() .. ":" .. availVersion .. ":" .. tostring(ns.playerFaction) .. ":" .. here
    if availCache and availKey == key then return availCache, availCount end
    local byZone, zones, n = {}, {}, 0
    for id, q in pairs(ns.quests) do
        if ns.IsAvailableNow(id) then
            local zn = ns.AvailableZone(q)
            local z = byZone[zn]
            if not z then
                z = { name = zn, low = 999, q = {} }
                byZone[zn] = z
                zones[#zones + 1] = z
            end
            local lv = q.lv or q.rl or 0
            if lv < z.low then z.low = lv end
            z.q[#z.q + 1] = id
            n = n + 1
        end
    end
    table.sort(zones, function(a, b)
        local ha, hb = a.name == here, b.name == here
        if ha ~= hb then return ha end
        if a.low ~= b.low then return a.low < b.low end
        return a.name < b.name
    end)
    local Q, side = ns.quests, ns.playerFaction
    local rows = {}
    for _, z in ipairs(zones) do
        table.sort(z.q, function(a, b)
            local qa, qb = Q[a], Q[b]
            local la, lb = qa.lv or qa.rl or 0, qb.lv or qb.rl or 0
            if la ~= lb then return la < lb end
            if qa.n ~= qb.n then return (qa.n or "") < (qb.n or "") end
            return a < b
        end)
        rows[#rows + 1] = { headerRow = true, title = z.name, label = z.name, count = #z.q }
        for _, id in ipairs(z.q) do
            local name = Q[id].n or ("Quest " .. id)
            rows[#rows + 1] = { id = id, title = name, label = name, display = name, side = side }
        end
    end
    availCache, availKey, availCount = rows, key, n
    return rows, n
end

-- skills, reputations or the zone changed: the list is computed again when next shown
-- (UPDATE_FACTION comes after every reputation gain: one update per burst)
local function AvailableChanged(what)
    if what == "skill" then skillRanks = nil
    elseif what == "faction" then standings = nil end
    availVersion = availVersion + 1
    ns.After(0.5, function() ns.Fire("AVAILABLE") end, "available")
end

local function StatusChanged()
    ns.statusVersion = ns.statusVersion + 1
    ns.Fire("STATUS")
end
ns.StatusChanged = StatusChanged

-- quest log -> ns.active. GetQuestLogTitle lists no quests under a collapsed header, so the quests
-- last seen under each expanded header are remembered and stay active while that header is
-- collapsed. A quest turned in from a collapsed header leaves the memory once the server's
-- completed list has it (until then it shows as completed anyway: completed is checked first).
-- The client keeps a header collapsed over a /reload or a new login, so the memory is saved with
-- the character (QuestsInChainsCharDB.headerQuests).
local headerQuests = {} -- [header title] = { [questID] = true }

-- the character's saved variables: every entry of a wrong shape is dropped
function ns.ValidateCharDB(db)
    if type(db) ~= "table" then db = {} end
    local out = { headerQuests = {} }
    if type(db.headerQuests) == "table" then
        for title, set in pairs(db.headerQuests) do
            if type(title) == "string" and type(set) == "table" then
                local ids = {}
                for id, v in pairs(set) do
                    if v == true and finite(id) and id > 0 and id == floor(id) then ids[id] = true end
                end
                out.headerQuests[title] = ids
            end
        end
    end
    return out
end
local function QuestIDOf(index)
    local title, _, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(index)
    if not title or isHeader then return nil end
    questID = tonumber(questID)
    if not questID then
        local link = GetQuestLink(index)
        questID = link and tonumber(link:match("|Hquest:(%d+):"))
    end
    return questID
end
ns.QuestIDOfLogIndex = QuestIDOf

function ns.ScanQuestLog()
    local numEntries = tonumber((GetNumQuestLogEntries())) or 0
    local found = {}
    local headers, listed = {}, {} -- [title] = isCollapsed; [title] = quests listed under it now
    local header
    for i = 1, numEntries do
        local title, _, _, _, isHeader, isCollapsed = GetQuestLogTitle(i)
        if title then
            if isHeader then
                header = title
                headers[title] = isCollapsed and true or false
                if not isCollapsed then listed[title] = listed[title] or {} end
            else
                local id = QuestIDOf(i)
                if id then
                    found[id] = true
                    if header and listed[header] then listed[header][id] = true end
                end
            end
        end
    end
    for title, set in pairs(listed) do headerQuests[title] = set end
    for title in pairs(headerQuests) do
        if headers[title] == nil then headerQuests[title] = nil end -- the header is gone
    end
    for title, collapsed in pairs(headers) do
        local set = collapsed and headerQuests[title]
        if set then
            for id in pairs(set) do
                if ns.completed[id] then set[id] = nil else found[id] = true end
            end
        end
    end
    local changed = false
    for id in pairs(found) do
        if not ns.active[id] then changed = true break end
    end
    if not changed then
        for id in pairs(ns.active) do
            if not found[id] then changed = true break end
        end
    end
    if changed then
        ns.active = found
        StatusChanged()
    end
    return changed
end

-- the server's completed list
local QUERY_GUARD = 10 -- seconds: one query of ours at a time while no answer came
local lastQuery
local function Query()
    local now = GetTime()
    if lastQuery and now - lastQuery < QUERY_GUARD then return end
    lastQuery = now
    QueryQuestsCompleted()
end
-- (a) the window opens and no list has arrived yet this session
function ns.QueryIfNeeded()
    if not ns.haveCompleted then Query() end
end
-- (b) 2 seconds after a turn-in, unless a list arrived in between
local REWARD_DELAY = 2
hooksecurefunc("GetQuestReward", function()
    ns.After(REWARD_DELAY, function()
        lastQuery = nil
        Query()
    end, "rewardQuery")
end)

local function OnQuestQueryComplete()
    ns.Cancel("rewardQuery")
    lastQuery = nil
    local t = GetQuestsCompleted()
    if type(t) ~= "table" then return end
    local changed = not ns.haveCompleted
    if not changed then
        for id in pairs(t) do
            if not ns.completed[id] then changed = true break end
        end
    end
    if not changed then
        for id in pairs(ns.completed) do
            if not t[id] then changed = true break end
        end
    end
    local copy = {}
    for id, v in pairs(t) do
        if v then copy[id] = true end
    end
    ns.completed = copy
    ns.haveCompleted = true
    if changed then StatusChanged() end
end

-- ---------------------------------------------------------------- loading the data
-- the data arrived: complete what a data file left out, start the indexes afresh and validate
-- the saved sections against it
local function DataLoaded()
    if ns.dataLoaded then return end
    ns.dataLoaded = true
    ns.quests = ns.quests or {}
    ns.instances = ns.instances or {}
    ns.zones = ns.zones or {}
    ns.xnames = ns.xnames or {}
    ns.sections = ns.sections or {}
    for _, cat in ipairs(SECTION_CATS) do
        if cat ~= "zone" and type(ns.sections[cat]) ~= "table" then ns.sections[cat] = {} end
    end
    if ns.DATA_VERSION ~= DATA_VERSION then
        ns.Print("the quest data (" .. ns.DATA_ADDON .. ") is of another version: update both folders.")
    end
    ResetIndexes()
    availCache = nil
    if ns.Chain and ns.Chain.Reset then ns.Chain.Reset() end
    ns.ValidateSections()
    ns.RestoreSection()
    ns.Fire("DATA")
end

-- load QuestsInChains_Data if it is not there yet; true when the data is there. Every call comes
-- from the player (the window, /qic, a Chain button), so a failure is told every time, at most once
-- per TELL_AGAIN seconds (one click asks more than once). A disabled or missing addon is not tried
-- again this session.
local dataFailure, failedAt, toldAt
local TELL_AGAIN = 3
local function TellFailure()
    local now = GetTime()
    if toldAt and now - toldAt < TELL_AGAIN then return end
    toldAt = now
    ns.Print("could not load " .. ns.DATA_ADDON .. " (" .. tostring(dataFailure) .. "). Enable it in the AddOns list.")
end
function ns.EnsureData()
    if ns.dataLoaded then return true end
    if dataFailure == "DISABLED" or dataFailure == "MISSING" then
        TellFailure()
        return false
    end
    -- (once per frame: opening the window asks twice, ns.Toggle and the window's OnShow)
    if dataFailure and failedAt == GetTime() then return false end
    failedAt = GetTime()
    local loaded, reason = LoadAddOn(ns.DATA_ADDON)
    if not loaded then
        dataFailure = reason or "UNKNOWN"
        TellFailure()
        return false
    end
    DataLoaded()
    return true
end

-- does the data have the quest? Before it loads every number may be one (the chain buttons of
-- AtlasQuest and the quest log show without loading 5 MB of data). Once the data addon turned out
-- disabled or missing none is: the buttons would only print the same error again.
function ns.HasQuest(id)
    if not ns.dataLoaded then
        return type(id) == "number" and dataFailure ~= "DISABLED" and dataFailure ~= "MISSING"
    end
    return ns.quests[id] ~= nil
end

-- ---------------------------------------------------------------- events
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_QUERY_COMPLETE")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("UNIT_LEVEL")
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterEvent("UPDATE_FACTION")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == addonName then
            QuestsInChainsDB = ns.ValidateDB(QuestsInChainsDB)
            ns.db = QuestsInChainsDB
            QuestsInChainsCharDB = ns.ValidateCharDB(QuestsInChainsCharDB)
            headerQuests = QuestsInChainsCharDB.headerQuests
            if ns.dataLoaded then
                -- (the data came first: validate the new saved variables against it)
                ns.ValidateSections()
                ns.RestoreSection()
            end
            ns.Fire("DB")
        elseif arg1 == ns.DATA_ADDON then
            -- loaded by LoadAddOn: ours, or someone else's
            DataLoaded()
        end
    elseif event == "SKILL_LINES_CHANGED" then
        AvailableChanged("skill")
    elseif event == "UPDATE_FACTION" then
        AvailableChanged("faction")
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        AvailableChanged("zone")
    elseif event == "PLAYER_LOGIN" then
        ns.playerFaction = ns.FactionOf(UnitFactionGroup("player"))
        ns.state.faction = ns.playerFaction
        local _, classFile = UnitClass("player")
        ns.playerClass = classFile
        ns.playerClassBit = ns.CLASS_BITS[classFile]
        local _, raceFile = UnitRace("player")
        ns.playerRace = raceFile
        ns.playerRaceBit = ns.RACE_BITS[raceFile]
        ns.loggedIn = true
        ns.ScanQuestLog()
        ns.Fire("LOGIN")
    elseif event == "QUEST_QUERY_COMPLETE" then
        OnQuestQueryComplete()
    elseif event == "QUEST_LOG_UPDATE" then
        -- the event comes in bursts: scan once, on the next frame
        if ns.loggedIn and not ns.Pending("scanLog") then ns.After(0, ns.ScanQuestLog, "scanLog") end
    elseif event == "PLAYER_LEVEL_UP" or (event == "UNIT_LEVEL" and arg1 == "player") then
        if event == "PLAYER_LEVEL_UP" then levelUp = tonumber(arg1) end
        ns.After(0, function() ns.Fire("LEVEL") end, "levelUp")
    end
end)

-- ---------------------------------------------------------------- slash command and key binding
local HELP = {
    "/qic - show or hide the window",
    "/qic <quest ID> - show that quest's chain",
    "/qic available - show the quests you can take now",
    "/qic minimap - show or hide the minimap button",
    "/qic reset - reset the window position, size, category, sorting and filters",
    "/qic help - this list",
}

-- the window shows: the data loads first (a failure leaves an empty window that says so)
function ns.Toggle()
    if not (ns.UI and ns.UI.Toggle) then return end
    if not (ns.UI.IsShown and ns.UI.IsShown()) then ns.EnsureData() end
    ns.UI.Toggle()
end

function ns.OpenQuest(id, ctx)
    if not ns.EnsureData() then return false end
    if not ns.quests[id] then
        ns.Print("Quest " .. tostring(id) .. " is not in the chain data.")
        return false
    end
    if ns.UI and ns.UI.OpenQuest then ns.UI.OpenQuest(id, ctx) end
    return true
end

-- open the window on the "Available now" list
function ns.OpenAvailable()
    ns.EnsureData()
    if ns.UI and ns.UI.OpenSection then
        ns.UI.Show()
        ns.UI.OpenSection("available")
    end
end

local function Slash(msg)
    msg = (msg or ""):match("^%s*(.-)%s*$")
    local cmd = msg:lower()
    if cmd == "" then
        ns.Toggle()
    elseif cmd == "help" or cmd == "?" then
        ns.Print("commands:")
        for _, l in ipairs(HELP) do DEFAULT_CHAT_FRAME:AddMessage("  " .. l) end
    elseif cmd == "available" or cmd == "avail" then
        ns.OpenAvailable()
    elseif cmd == "minimap" then
        ns.db.minimap.hide = not ns.db.minimap.hide
        ns.Fire("MINIMAP")
        ns.Print(ns.db.minimap.hide and "minimap button hidden (/qic minimap shows it again)." or "minimap button shown.")
    elseif cmd == "reset" then
        ns.db.pos = nil
        ns.db.size = nil
        ns.db.myClassOnly = true
        ns.db.hideCompleted = false
        ns.db.sort = "aq"
        -- the category: the instances again (the last instance stays)
        ns.db.lastSection = { cat = "instance" }
        if ns.dataLoaded then ns.ApplySection("instance") end
        ns.Fire("RESET")
        ns.Print("window position, size, category, sorting and filters reset.")
    else
        local id = tonumber(cmd) or tonumber(msg:match("|Hquest:(%d+)"))
        if id then
            ns.OpenQuest(id)
        else
            ns.Print("unknown command '" .. msg .. "'. /qic help lists the commands.")
        end
    end
end
ns.Slash = Slash

SLASH_QUESTSINCHAINS1 = "/qic"
SLASH_QUESTSINCHAINS2 = "/questchains"
SlashCmdList.QUESTSINCHAINS = Slash

BINDING_HEADER_QUESTSINCHAINS = "Quests in Chains"
BINDING_NAME_QUESTSINCHAINS_TOGGLE = "Toggle Quests in Chains"
function QuestsInChains_Toggle()
    ns.Toggle()
end
