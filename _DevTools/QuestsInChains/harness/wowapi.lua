-- harness/wowapi.lua: the game's global API (3.3.5a, enUS), backed by a configurable game state:
-- the player (level, class, race, faction, zone), the quest log, the server's completed quests,
-- items, skills, reputations, the clock, the cursor and modifier keys, chat output, the map's
-- continent and zone lists, and a fake TomTom. Lua's own globals are trimmed to what WoW has and
-- WoW's aliases (strsplit, tinsert, wipe, ...) are added.
--
-- Everything goes into H.API first; init.lua installs it into _G.
local H = ...
local API = H.API
local floor, max, min = math.floor, math.max, math.min
local rawget, rawset = rawget, rawset

local function G(name) return rawget(_G, name) end
local traceback, clock = debug.traceback, os.clock

-- ---------------------------------------------------------------- configuration and state
H.screen = { w = 1366, h = 768 }       -- UIParent at UI scale 1 on a 16:9 screen
H.cursor = { x = 683, y = 384 }
H.now = 1000.0                          -- GetTime()
H.modifiers = { shift = false, ctrl = false, alt = false }
H.config = {
    shaders = true,        -- Texture:SetDesaturated works (returns 1)
    uiScale = 1,
    combat = false,        -- InCombatLockdown()
    queryDelay = 0,        -- seconds until QUEST_QUERY_COMPLETE answers QueryQuestsCompleted (0: next tick)
    frameTime = 1 / 30,    -- the elapsed time of one H.Tick()
    locale = "enUS",
    realm = "Harness",
    cvars = {},
}
H.player = {
    name = "Tester", level = 80, class = "WARRIOR", race = "Human", faction = "Alliance", sex = 2,
    zone = "Dalaran", subzone = "", x = 0.5, y = 0.5,
}
H.questLog = {}       -- { { header = true, title =, collapsed = }, { title =, id =, level =, complete =, daily = }, ... }
H.questLogSelection = 0
H.completed = {}      -- the server's completed quests: [id] = true
H.queries = 0         -- QueryQuestsCompleted calls
H.questRewards = 0    -- GetQuestReward calls
H.items = {}          -- [itemID] = { name =, quality =, icon =, level = }
H.skills = {          -- the skill frame's lines
    { header = true, name = "Professions" },
    { header = true, name = "Secondary Skills" },
}
H.factions = {        -- the reputation frame's lines
    { header = true, name = "Alliance" },
    { name = "Stormwind", value = 3000 },
}
H.chatMessages = {}   -- DEFAULT_CHAT_FRAME:AddMessage(...) as { text =, r =, g =, b = }
H.chatOpen = false    -- is a chat edit box open (shift-click links go there)
H.chatInserted = {}   -- ChatEdit_InsertLink(...) texts
H.sounds = {}
H.warnings = {}

function H.Warn(msg)
    for _, w in ipairs(H.warnings) do if w == msg then return end end
    H.warnings[#H.warnings + 1] = msg
end

local CLASS_NAMES = {
    WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
    DEATHKNIGHT = "Death Knight", SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid",
}
local RACE_NAMES = {
    Human = "Human", Orc = "Orc", Dwarf = "Dwarf", NightElf = "Night Elf", Scourge = "Undead",
    Tauren = "Tauren", Gnome = "Gnome", Troll = "Troll", BloodElf = "Blood Elf", Draenei = "Draenei",
}
local RACE_FACTION = {
    Human = "Alliance", Dwarf = "Alliance", NightElf = "Alliance", Gnome = "Alliance", Draenei = "Alliance",
    Orc = "Horde", Scourge = "Horde", Tauren = "Horde", Troll = "Horde", BloodElf = "Horde",
}
H.CLASS_NAMES, H.RACE_NAMES, H.RACE_FACTION = CLASS_NAMES, RACE_NAMES, RACE_FACTION

-- ---------------------------------------------------------------- Lua globals as in WoW
-- WoW has no io, os, debug, require, dofile, loadfile or package; it has these aliases
local string, table, math = string, table, math
API.strlen, API.strlower, API.strupper, API.strsub = string.len, string.lower, string.upper, string.sub
API.strfind, API.strmatch, API.strrep, API.strrev = string.find, string.match, string.rep, string.reverse
API.strbyte, API.strchar, API.format, API.gsub, API.gmatch = string.byte, string.char, string.format, string.gsub, string.gmatch
API.tinsert, API.tremove, API.sort, API.getn = table.insert, table.remove, table.sort, table.getn
API.floor, API.ceil, API.abs, API.max, API.min = math.floor, math.ceil, math.abs, math.max, math.min
API.sqrt, API.exp, API.log, API.log10, API.frexp, API.ldexp = math.sqrt, math.exp, math.log, math.log10, math.frexp, math.ldexp
API.mod, API.random, API.deg, API.rad, API.PI = math.fmod, math.random, math.deg, math.rad, math.pi
-- (the global trigonometry of WoW works in degrees)
API.sin = function(d) return math.sin(math.rad(d)) end
API.cos = function(d) return math.cos(math.rad(d)) end
API.tan = function(d) return math.tan(math.rad(d)) end
API.asin = function(x) return math.deg(math.asin(x)) end
API.acos = function(x) return math.deg(math.acos(x)) end
API.atan = function(x) return math.deg(math.atan(x)) end
API.atan2 = function(y, x) return math.deg(math.atan2(y, x)) end
API.time, API.date, API.difftime = os.time, os.date, os.difftime

function API.wipe(t)
    for k in pairs(t) do t[k] = nil end
    return t
end
table.wipe = API.wipe

function API.tContains(t, v)
    for _, x in ipairs(t) do if x == v then return 1 end end
    return nil
end

-- strsplit(delimiters, text[, pieces]): every character of `delimiters` separates
function API.strsplit(delim, str, pieces)
    if type(str) ~= "string" then error("bad argument #2 to 'strsplit' (string expected)", 2) end
    local out, n, pos = {}, 0, 1
    local set = "[" .. delim:gsub("[%]%%%^%-]", "%%%0") .. "]"
    while true do
        if pieces and n == pieces - 1 then out[#out + 1] = str:sub(pos) break end
        local s, e = str:find(set, pos)
        if not s then out[#out + 1] = str:sub(pos) break end
        out[#out + 1] = str:sub(pos, s - 1)
        n = n + 1
        pos = e + 1
    end
    return unpack(out)
end
function API.strjoin(delim, ...)
    return table.concat({ ... }, delim)
end
function API.strtrim(str, chars)
    chars = chars or " \t\r\n"
    local set = "[" .. chars:gsub("[%]%%%^%-]", "%%%0") .. "]"
    return (str:gsub("^" .. set .. "+", ""):gsub(set .. "+$", ""))
end
function API.strconcat(...) return table.concat({ ... }) end
function API.tostringall(...)
    local t = { ... }
    for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
    return unpack(t, 1, select("#", ...))
end
function API.getglobal(name) return _G[name] end
function API.setglobal(name, v) _G[name] = v end
function API.debugstack(start, n1, n2) return traceback("", (start or 1) + 1) end
function API.debugprofilestart() H.profileStart = clock() end
function API.debugprofilestop() return (clock() - (H.profileStart or 0)) * 1000 end
function API.gcinfo() return collectgarbage("count") end

-- ---------------------------------------------------------------- hooks, security, errors
-- hooksecurefunc([table,] "name", hook): the original runs first, then the hook (its return values
-- are dropped); the original must exist
function API.hooksecurefunc(t, name, fn)
    if type(t) ~= "table" then t, name, fn = _G, t, name end
    local orig = rawget(t, name)
    if type(orig) ~= "function" then
        error("hooksecurefunc(): " .. tostring(name) .. " is not a function", 2)
    end
    if type(fn) ~= "function" then error("Usage: hooksecurefunc([table,] \"functionName\", hookfunc)", 2) end
    local function pass(...) return select("#", ...), { ... } end
    rawset(t, name, function(...)
        local n, r = pass(orig(...))
        fn(...)
        return unpack(r, 1, n)
    end)
end
function API.securecall(fn, ...)
    if type(fn) == "string" then fn = _G[fn] end
    return fn(...)
end
function API.issecurevariable() return nil, "harness" end
function API.issecure() return nil end
function API.InCombatLockdown() return H.config.combat and 1 or nil end
local errorHandler = function(msg) H.ReportError(H.RewriteError(traceback(tostring(msg), 2))) end
function API.geterrorhandler() return errorHandler end
function API.seterrorhandler(fn) errorHandler = fn end
function API.print(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    G("DEFAULT_CHAT_FRAME"):AddMessage(table.concat(t, " "))
end

-- ---------------------------------------------------------------- client
function API.GetTime() return H.now end
function API.GetFramerate() return 1 / H.config.frameTime end
function API.GetBuildInfo() return "3.3.5", "12340", "Jun 24 2010", 30300 end
function API.GetLocale() return H.config.locale end
function API.GetRealmName() return H.config.realm end
function API.IsLoggedIn() return H.loggedIn and 1 or nil end
function API.GetScreenWidth() return H.screen.w end
function API.GetScreenHeight() return H.screen.h end
function API.GetCursorPosition() return H.cursor.x * (H.config.uiScale or 1), H.cursor.y * (H.config.uiScale or 1) end
function API.IsShiftKeyDown() return H.modifiers.shift and 1 or nil end
function API.IsControlKeyDown() return H.modifiers.ctrl and 1 or nil end
function API.IsAltKeyDown() return H.modifiers.alt and 1 or nil end
function API.IsModifierKeyDown() return (H.modifiers.shift or H.modifiers.ctrl or H.modifiers.alt) and 1 or nil end
function API.GetMouseFocus() return H.hovered end
function API.PlaySound(name) H.sounds[#H.sounds + 1] = name end
function API.PlaySoundFile(name) H.sounds[#H.sounds + 1] = name end
function API.GetCVar(name) local v = H.config.cvars[name] return v ~= nil and tostring(v) or nil end
function API.SetCVar(name, v) H.config.cvars[name] = v end
function API.GetCVarBool(name) local v = H.config.cvars[name] return (v and v ~= "0" and v ~= 0) and 1 or nil end
function API.UpdateAddOnMemoryUsage() end
function API.GetAddOnMemoryUsage() return 0 end
function API.CreateFrame(ftype, name, parent, template)
    return H.CreateFrame(ftype, name, parent, template)
end

-- ---------------------------------------------------------------- units
local function IsPlayer(unit) return unit == "player" end
function API.UnitLevel(unit) if IsPlayer(unit) then return H.player.level end return 0 end
function API.UnitClass(unit)
    if not IsPlayer(unit) then return nil end
    return CLASS_NAMES[H.player.class], H.player.class
end
function API.UnitRace(unit)
    if not IsPlayer(unit) then return nil end
    return RACE_NAMES[H.player.race], H.player.race
end
function API.UnitFactionGroup(unit)
    if not IsPlayer(unit) then return nil end
    return H.player.faction, H.player.faction
end
function API.UnitName(unit) if IsPlayer(unit) then return H.player.name, nil end return nil end
function API.UnitSex(unit) if IsPlayer(unit) then return H.player.sex end return nil end
function API.UnitExists(unit) return IsPlayer(unit) and 1 or nil end
function API.UnitIsUnit(a, b) return (a == b) and 1 or nil end
function API.UnitAffectingCombat(unit) return (IsPlayer(unit) and H.config.combat) and 1 or nil end
function API.GetQuestGreenRange()
    -- the levels below the player that still give green quests (grey below that)
    local l = H.player.level
    if l <= 5 then return 5 end
    if l <= 39 then return 5 + floor(l / 10) - 1 end
    if l <= 59 then return floor(l / 5) end
    return 9
end

-- ---------------------------------------------------------------- zones and the map
function API.GetRealZoneText() return H.player.zone end
function API.GetZoneText() return H.player.zone end
function API.GetSubZoneText() return H.player.subzone or "" end
function API.GetMinimapZoneText() return (H.player.subzone ~= "" and H.player.subzone) or H.player.zone end

-- GetMapContinents() and GetMapZones(c) of the 3.3.5a enUS client (zones in the client's order:
-- sorted by name)
H.CONTINENTS = { "Kalimdor", "Eastern Kingdoms", "Outland", "Northrend" }
H.ZONES = {
    { "Ashenvale", "Azshara", "Azuremyst Isle", "Bloodmyst Isle", "Darkshore", "Darnassus", "Desolace", "Durotar",
        "Dustwallow Marsh", "Felwood", "Feralas", "Moonglade", "Mulgore", "Orgrimmar", "Silithus",
        "Stonetalon Mountains", "Tanaris", "Teldrassil", "The Barrens", "The Exodar", "Thousand Needles",
        "Thunder Bluff", "Un'Goro Crater", "Winterspring" },
    { "Alterac Mountains", "Arathi Highlands", "Badlands", "Blasted Lands", "Burning Steppes", "Deadwind Pass",
        "Dun Morogh", "Duskwood", "Eastern Plaguelands", "Elwynn Forest", "Eversong Woods", "Ghostlands",
        "Hillsbrad Foothills", "Ironforge", "Isle of Quel'Danas", "Loch Modan", "Redridge Mountains",
        "Searing Gorge", "Silvermoon City", "Silverpine Forest", "Stormwind City", "Stranglethorn Vale",
        "Swamp of Sorrows", "The Hinterlands", "Tirisfal Glades", "Undercity", "Western Plaguelands", "Westfall",
        "Wetlands" },
    { "Blade's Edge Mountains", "Hellfire Peninsula", "Nagrand", "Netherstorm", "Shadowmoon Valley",
        "Shattrath City", "Terokkar Forest", "Zangarmarsh" },
    { "Borean Tundra", "Crystalsong Forest", "Dalaran", "Dragonblight", "Grizzly Hills", "Howling Fjord",
        "Hrothgar's Landing", "Icecrown", "Sholazar Basin", "The Storm Peaks", "Wintergrasp", "Zul'Drak" },
}
H.mapCalls = 0
function API.GetMapContinents() H.mapCalls = H.mapCalls + 1 return unpack(H.CONTINENTS) end
function API.GetMapZones(c)
    H.mapCalls = H.mapCalls + 1
    local z = H.ZONES[tonumber(c) or 0]
    if not z then return end
    return unpack(z)
end
local function FindZone(name)
    for c, list in ipairs(H.ZONES) do
        for z, n in ipairs(list) do if n == name then return c, z end end
    end
    return nil
end
H.FindZone = FindZone
local mapC, mapZ = 0, 0
function API.SetMapToCurrentZone() mapC, mapZ = FindZone(H.player.zone) mapC, mapZ = mapC or -1, mapZ or 0 end
function API.SetMapZoom(c, z) mapC, mapZ = c or 0, z or 0 end
function API.GetCurrentMapContinent() return mapC end
function API.GetCurrentMapZone() return mapZ end
function API.GetPlayerMapPosition(unit)
    if IsPlayer(unit) then return H.player.x, H.player.y end
    return 0, 0
end

-- ---------------------------------------------------------------- quest log
-- the entries the quest log lists now: a collapsed header hides its quests
local function VisibleLog()
    local out, hide = {}, false
    for _, e in ipairs(H.questLog) do
        if e.header then
            out[#out + 1] = e
            hide = e.collapsed and true or false
        elseif not hide then
            out[#out + 1] = e
        end
    end
    return out
end
H.VisibleQuestLog = VisibleLog

function API.GetNumQuestLogEntries()
    local quests = 0
    for _, e in ipairs(H.questLog) do if not e.header then quests = quests + 1 end end
    return #VisibleLog(), quests
end
-- title, level, questTag, suggestedGroup, isHeader, isCollapsed, isComplete, isDaily, questID
function API.GetQuestLogTitle(i)
    local e = VisibleLog()[i]
    if not e then return nil end
    if e.header then return e.title, 0, nil, 0, 1, e.collapsed and 1 or nil, nil, nil, nil end
    return e.title, e.level or 1, e.tag, e.group or 0, nil, nil, e.complete, e.daily and 1 or nil, e.id
end
function API.GetQuestLink(i)
    local e = VisibleLog()[i]
    if not e or e.header then return nil end
    return string.format("|cffffff00|Hquest:%d:%d|h[%s]|h|r", e.id, e.level or 1, e.title)
end
function API.GetQuestLogSelection() return H.questLogSelection end
function API.SelectQuestLogEntry(i) H.questLogSelection = i or 0 end
function API.QuestLog_SetSelection(i) G("SelectQuestLogEntry")(i) end
function API.ExpandQuestHeader(i)
    local e = VisibleLog()[i]
    if i == 0 then for _, x in ipairs(H.questLog) do x.collapsed = nil end
    elseif e and e.header then e.collapsed = nil end
    H.Fire("QUEST_LOG_UPDATE")
end
function API.CollapseQuestHeader(i)
    local e = VisibleLog()[i]
    if i == 0 then for _, x in ipairs(H.questLog) do if x.header then x.collapsed = true end end
    elseif e and e.header then e.collapsed = true end
    H.Fire("QUEST_LOG_UPDATE")
end
function API.GetQuestReward(choice) H.questRewards = H.questRewards + 1 end

-- the server's completed list (QueryQuestsCompleted -> QUEST_QUERY_COMPLETE -> GetQuestsCompleted)
function API.QueryQuestsCompleted()
    H.queries = H.queries + 1
    H.Later(H.config.queryDelay or 0, function() H.Fire("QUEST_QUERY_COMPLETE") end)
end
function API.GetQuestsCompleted(t)
    t = t or {}
    for id in pairs(H.completed) do t[id] = true end
    return t
end

-- ---------------------------------------------------------------- items
local QUALITY = {
    [0] = { 0.62, 0.62, 0.62, "|cff9d9d9d" }, [1] = { 1, 1, 1, "|cffffffff" }, [2] = { 0.12, 1, 0, "|cff1eff00" },
    [3] = { 0, 0.44, 0.87, "|cff0070dd" }, [4] = { 0.64, 0.21, 0.93, "|cffa335ee" }, [5] = { 1, 0.5, 0, "|cffff8000" },
    [6] = { 0.9, 0.8, 0.5, "|cffe6cc80" }, [7] = { 0.9, 0.8, 0.5, "|cffe6cc80" },
}
function API.GetItemQualityColor(q)
    local c = QUALITY[q] or QUALITY[1]
    return c[1], c[2], c[3], c[4]
end
local function ItemID(x)
    if type(x) == "number" then return x end
    if type(x) == "string" then
        local id = tonumber(x:match("item:(%d+)")) or tonumber(x)
        if id then return id end
        for iid, it in pairs(H.items) do if it.name == x then return iid end end
    end
    return nil
end
-- name, link, quality, iLevel, reqLevel, class, subclass, maxStack, equipSlot, texture, vendorPrice;
-- nil for an item the client has not cached (not in H.items)
function API.GetItemInfo(x)
    local id = ItemID(x)
    local it = id and H.items[id]
    if not it then return nil end
    local q = it.quality or 1
    local link = QUALITY[q][4] .. "|Hitem:" .. id .. ":0:0:0:0:0:0:0:0|h[" .. it.name .. "]|h|r"
    return it.name, link, q, it.level or 1, it.reqLevel or 0, it.class or "Miscellaneous", it.subclass or "Junk",
        it.stack or 1, it.equipSlot or "", it.icon or ("Interface\\Icons\\INV_Misc_Item_" .. id), it.price or 0
end
function API.GetItemIcon(x)
    local id = ItemID(x)
    if not id then return nil end
    local it = H.items[id]
    return (it and it.icon) or ("Interface\\Icons\\INV_Misc_Item_" .. id)
end

-- ---------------------------------------------------------------- skills and reputation
local function VisibleLines(list)
    local out, hide = {}, false
    for _, e in ipairs(list) do
        if e.header then
            out[#out + 1] = e
            hide = e.collapsed and true or false
        elseif not hide then
            out[#out + 1] = e
        end
    end
    return out
end
function API.GetNumSkillLines() return #VisibleLines(H.skills) end
-- skillName, isHeader, isExpanded, skillRank, numTempPoints, skillModifier, skillMaxRank,
-- isAbandonable, stepCost, rankCost, minLevel, skillCostType, skillDescription
function API.GetSkillLineInfo(i)
    local e = VisibleLines(H.skills)[i]
    if not e then return nil end
    if e.header then return e.name, 1, (not e.collapsed) and 1 or nil, 0, 0, 0, 0, nil, nil, nil, 0, 0, "" end
    return e.name, nil, nil, e.rank or 1, 0, e.modifier or 0, e.max or 75, e.abandonable and 1 or nil,
        nil, nil, 0, 0, e.description or ""
end
function API.ExpandSkillHeader(i)
    local e = VisibleLines(H.skills)[i]
    if e and e.header then e.collapsed = nil H.Fire("SKILL_LINES_CHANGED") end
end
function API.CollapseSkillHeader(i)
    local e = VisibleLines(H.skills)[i]
    if e and e.header then e.collapsed = true H.Fire("SKILL_LINES_CHANGED") end
end

local STANDINGS = { -- standingID, lower bound, upper bound
    { 1, -42000, -6000 }, { 2, -6000, -3000 }, { 3, -3000, 0 }, { 4, 0, 3000 },
    { 5, 3000, 9000 }, { 6, 9000, 21000 }, { 7, 21000, 42000 }, { 8, 42000, 43000 },
}
local function Standing(v)
    for i = #STANDINGS, 1, -1 do
        if v >= STANDINGS[i][2] then return STANDINGS[i][1], STANDINGS[i][2], STANDINGS[i][3] end
    end
    return 1, -42000, -6000
end
H.Standing = Standing
function API.GetNumFactions() return #VisibleLines(H.factions) end
-- name, description, standingID, barMin, barMax, barValue, atWarWith, canToggleAtWar, isHeader,
-- isCollapsed, hasRep, isWatched, isChild
function API.GetFactionInfo(i)
    local e = VisibleLines(H.factions)[i]
    if not e then return nil end
    if e.header then
        return e.name, "", 4, 0, 3000, 0, nil, nil, 1, e.collapsed and 1 or nil, nil, nil, nil
    end
    local v = e.value or 0
    local sid, lo, hi = Standing(v)
    return e.name, e.description or "", sid, lo, hi, v, e.atWar and 1 or nil, 1, nil, nil, nil,
        e.watched and 1 or nil, e.child and 1 or nil
end
function API.ExpandFactionHeader(i)
    local e = VisibleLines(H.factions)[i]
    if e and e.header then e.collapsed = nil H.Fire("UPDATE_FACTION") end
end
function API.CollapseFactionHeader(i)
    local e = VisibleLines(H.factions)[i]
    if e and e.header then e.collapsed = true H.Fire("UPDATE_FACTION") end
end
function API.GetWatchedFactionInfo() return nil end

-- ---------------------------------------------------------------- chat
function API.ChatEdit_GetActiveWindow()
    if H.chatOpen then return G("ChatFrame1EditBox") end
    return nil
end
function API.ChatEdit_InsertLink(text)
    if not text then return false end
    if not H.chatOpen then return false end
    H.chatInserted[#H.chatInserted + 1] = text
    local eb = G("ChatFrame1EditBox")
    eb:Insert(text)
    return true
end
API.SlashCmdList = {}
API.hash_SlashCmdList = {}

-- ---------------------------------------------------------------- constants (FrameXML)
API.FACTION_STANDING_LABEL1, API.FACTION_STANDING_LABEL2 = "Hated", "Hostile"
API.FACTION_STANDING_LABEL3, API.FACTION_STANDING_LABEL4 = "Unfriendly", "Neutral"
API.FACTION_STANDING_LABEL5, API.FACTION_STANDING_LABEL6 = "Friendly", "Honored"
API.FACTION_STANDING_LABEL7, API.FACTION_STANDING_LABEL8 = "Revered", "Exalted"
API.FACTION_ALLIANCE, API.FACTION_HORDE = "Alliance", "Horde"
API.NORMAL_FONT_COLOR = { r = 1.0, g = 0.82, b = 0.0 }
API.HIGHLIGHT_FONT_COLOR = { r = 1.0, g = 1.0, b = 1.0 }
API.GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }
API.GREEN_FONT_COLOR = { r = 0.1, g = 1.0, b = 0.1 }
API.RED_FONT_COLOR = { r = 1.0, g = 0.1, b = 0.1 }
API.YELLOW_FONT_COLOR = { r = 1.0, g = 1.0, b = 0.0 }
API.NORMAL_FONT_COLOR_CODE, API.HIGHLIGHT_FONT_COLOR_CODE = "|cffffd200", "|cffffffff"
API.RED_FONT_COLOR_CODE, API.GREEN_FONT_COLOR_CODE, API.GRAY_FONT_COLOR_CODE = "|cffff2020", "|cff20ff20", "|cff808080"
API.FONT_COLOR_CODE_CLOSE = "|r"
API.ITEM_QUALITY_COLORS = {}
for q, c in pairs(QUALITY) do API.ITEM_QUALITY_COLORS[q] = { r = c[1], g = c[2], b = c[3], hex = c[4] } end
API.RAID_CLASS_COLORS = {
    HUNTER = { r = 0.67, g = 0.83, b = 0.45 }, WARLOCK = { r = 0.58, g = 0.51, b = 0.79 },
    PRIEST = { r = 1.0, g = 1.0, b = 1.0 }, PALADIN = { r = 0.96, g = 0.55, b = 0.73 },
    MAGE = { r = 0.41, g = 0.8, b = 0.94 }, ROGUE = { r = 1.0, g = 0.96, b = 0.41 },
    DRUID = { r = 1.0, g = 0.49, b = 0.04 }, SHAMAN = { r = 0.0, g = 0.44, b = 0.87 },
    WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, DEATHKNIGHT = { r = 0.77, g = 0.12, b = 0.23 },
}
API.CLASS_ICON_TCOORDS = {
    WARRIOR = { 0, 0.25, 0, 0.25 }, MAGE = { 0.25, 0.49609375, 0, 0.25 }, ROGUE = { 0.49609375, 0.7421875, 0, 0.25 },
    DRUID = { 0.7421875, 0.98828125, 0, 0.25 }, HUNTER = { 0, 0.25, 0.25, 0.5 }, SHAMAN = { 0.25, 0.49609375, 0.25, 0.5 },
    PRIEST = { 0.49609375, 0.7421875, 0.25, 0.5 }, WARLOCK = { 0.7421875, 0.98828125, 0.25, 0.5 },
    PALADIN = { 0, 0.25, 0.5, 0.75 }, DEATHKNIGHT = { 0.25, 0.49609375, 0.5, 0.75 },
}

-- ---------------------------------------------------------------- events known in 3.3.5a
-- (RegisterEvent warns about names not in this list: a typo would never fire in the game)
H.KNOWN_EVENTS = {}
for e in ([[
ADDON_LOADED VARIABLES_LOADED PLAYER_LOGIN PLAYER_LOGOUT PLAYER_ENTERING_WORLD PLAYER_LEAVING_WORLD
SPELLS_CHANGED QUEST_QUERY_COMPLETE QUEST_LOG_UPDATE QUEST_ACCEPTED QUEST_COMPLETE QUEST_DETAIL QUEST_FINISHED
QUEST_GREETING QUEST_ITEM_UPDATE QUEST_PROGRESS QUEST_WATCH_UPDATE QUEST_ACCEPT_CONFIRM UNIT_QUEST_LOG_CHANGED
PLAYER_LEVEL_UP UNIT_LEVEL PLAYER_XP_UPDATE SKILL_LINES_CHANGED UPDATE_FACTION CHAT_MSG_SKILL
CHAT_MSG_COMBAT_FACTION_CHANGE CHAT_MSG_SYSTEM ZONE_CHANGED ZONE_CHANGED_NEW_AREA ZONE_CHANGED_INDOORS
MINIMAP_ZONE_CHANGED WORLD_MAP_UPDATE PLAYER_REGEN_DISABLED PLAYER_REGEN_ENABLED PLAYER_TARGET_CHANGED
GET_ITEM_INFO_RECEIVED BAG_UPDATE PLAYER_MONEY UPDATE_MOUSEOVER_UNIT MODIFIER_STATE_CHANGED
CALENDAR_UPDATE_EVENT_LIST CALENDAR_UPDATE_EVENT LFG_UPDATE GOSSIP_SHOW GOSSIP_CLOSED UI_ERROR_MESSAGE
UI_INFO_MESSAGE CVAR_UPDATE DISPLAY_SIZE_CHANGED UI_SCALE_CHANGED PLAYER_ALIVE PLAYER_DEAD PLAYER_UNGHOST
UNIT_AURA UNIT_HEALTH UNIT_NAME_UPDATE TRADE_SKILL_SHOW TRADE_SKILL_UPDATE TRADE_SKILL_CLOSE
LEARNED_SPELL_IN_TAB ACHIEVEMENT_EARNED CRITERIA_UPDATE PLAYER_FLAGS_CHANGED
]]):gmatch("%S+") do H.KNOWN_EVENTS[e] = true end

-- ---------------------------------------------------------------- frames of the default UI
function H.CreateGameFrames()
    local UIParent = H.UIParent
    local CF = H.CreateFrame

    -- the tooltip
    local tt = CF("GameTooltip", "GameTooltip", UIParent, "GameTooltipTemplate")
    tt:Hide()
    CF("GameTooltip", "ItemRefTooltip", UIParent, "GameTooltipTemplate"):Hide()

    -- chat: DEFAULT_CHAT_FRAME records its messages; ChatFrame1EditBox takes inserted links
    local chat = CF("Frame", "ChatFrame1", UIParent)
    chat:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 32, 95)
    chat:SetWidth(430) chat:SetHeight(120)
    chat.AddMessage = function(self, text, r, g, b, id)
        H.chatMessages[#H.chatMessages + 1] = { text = tostring(text), r = r, g = g, b = b }
    end
    rawset(_G, "DEFAULT_CHAT_FRAME", chat)
    rawset(_G, "SELECTED_CHAT_FRAME", chat)
    local eb = CF("EditBox", "ChatFrame1EditBox", UIParent)
    eb:SetPoint("BOTTOMLEFT", chat, "TOPLEFT", -5, 4)
    eb:SetWidth(440) eb:SetHeight(32)
    eb:SetFontObject(G("ChatFontNormal"))
    eb:Hide()

    -- the minimap
    local mm = CF("Frame", "Minimap", UIParent)
    mm:SetWidth(140) mm:SetHeight(140)
    mm:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -17, -22)
    mm:SetFrameStrata("LOW")
    mm:EnableMouse(true)
    mm:EnableMouseWheel(true)
    rawset(_G, "MinimapCluster", mm)

    -- the quest log (closed), its Close button and the detached details window
    local ql = CF("Frame", "QuestLogFrame", UIParent)
    ql:SetWidth(682) ql:SetHeight(447)
    ql:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, -104)
    ql:EnableMouse(true)
    ql:Hide()
    local close = CF("Button", "QuestLogFrameCancelButton", ql, "UIPanelButtonTemplate")
    close:SetWidth(80) close:SetHeight(22)
    close:SetPoint("BOTTOMRIGHT", ql, "BOTTOMRIGHT", -7, 14)
    close:SetText("Close")
    close:SetScript("OnClick", function() G("HideUIPanel")(ql) end)
    local qd = CF("Frame", "QuestLogDetailFrame", UIParent)
    qd:SetWidth(350) qd:SetHeight(440)
    qd:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, -104)
    qd:EnableMouse(true)
    qd:Hide()
    local G2 = G("UISpecialFrames")
    G2[#G2 + 1] = "QuestLogFrame"
    G2[#G2 + 1] = "QuestLogDetailFrame"
end

-- ---------------------------------------------------------------- a fake TomTom
-- H.InstallTomTom() puts a TomTom global in place (and marks the addon "TomTom" as loaded);
-- every AddZWaypoint call is recorded in TomTom.calls, every new waypoint in TomTom.waypoints. As
-- TomTom r240: a waypoint with the same title and place returns the existing one without touching
-- the arrow; else the arrow points to the new one when `crazy` is true (nil: profile.arrow.autoqueue).
-- TomTom.arrow is the waypoint the arrow points to (SetCrazyArrow sets it too).
function H.InstallTomTom()
    local tt = { waypoints = {}, calls = {}, version = "harness", arrow = nil,
        profile = { arrow = { autoqueue = true, arrival = 15, enable = true } } }
    function tt:AddZWaypoint(c, z, x, y, desc, persistent, minimap, world, callbacks, silent, crazy)
        if self ~= tt then error("TomTom.AddZWaypoint called with '.' instead of ':'", 2) end
        if type(c) ~= "number" or type(z) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
            error("TomTom:AddZWaypoint(c, z, x, y, desc): numbers expected", 2)
        end
        tt.calls[#tt.calls + 1] = { c = c, z = z, x = x, y = y, desc = desc, silent = silent, crazy = crazy }
        for _, w in ipairs(tt.waypoints) do
            if w.c == c and w.z == z and w.x == x and w.y == y and w.desc == desc then return w end
        end
        local w = { c = c, z = z, x = x, y = y, desc = desc, persistent = persistent, minimap = minimap, world = world }
        tt.waypoints[#tt.waypoints + 1] = w
        if crazy == nil then crazy = tt.profile.arrow.autoqueue end
        if crazy then tt:SetCrazyArrow(w, tt.profile.arrow.arrival, desc) end
        return w
    end
    function tt:SetCrazyArrow(uid, dist, title)
        if self ~= tt then error("TomTom.SetCrazyArrow called with '.' instead of ':'", 2) end
        tt.arrow, tt.arrowDist, tt.arrowTitle = uid, dist, title
    end
    function tt:AddWaypoint(x, y, desc)
        local c, z = FindZone(H.player.zone)
        return self:AddZWaypoint(c or 0, z or 0, x, y, desc)
    end
    function tt:RemoveWaypoint(uid)
        for i = #tt.waypoints, 1, -1 do if tt.waypoints[i] == uid then table.remove(tt.waypoints, i) end end
        if tt.arrow == uid then tt.arrow = nil end
    end
    rawset(_G, "TomTom", tt)
    H.MarkLoaded("TomTom")
    return tt
end
function H.RemoveTomTom()
    rawset(_G, "TomTom", nil)
    H.MarkLoaded("TomTom", false)
end
