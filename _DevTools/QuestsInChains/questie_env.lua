-- questie_env.lua: the stubs gen_data.py needs to run Questie-335's own database code in plain Lua 5.1.
--
-- Questie builds its WotLK database in QuestieInit (loadFullDatabase): it loads the DB strings, then
-- QuestieCorrections:Initialize() applies the classic/TBC/WotLK fixes, the AzerothCore compatibility
-- corrections (QuestieCompat.Is335) and builds the blacklist (QuestieCorrections.hiddenQuests).
-- gen_data.py loads the same files in Questie's TOC order on top of this file and calls the same
-- functions, so the data is exactly what Questie sees in game. Only the WoW API is faked here.

-- WoW's bit library (Lua 5.1 has none); values are 32-bit unsigned
local function tobits(fn)
    return function(a, b)
        a, b = (a or 0) % 4294967296, (b or 0) % 4294967296
        local r, p = 0, 1
        for _ = 1, 32 do
            local x, y = a % 2, b % 2
            if fn(x, y) then r = r + p end
            a, b, p = (a - x) / 2, (b - y) / 2, p * 2
        end
        return r
    end
end
bit = {
    band = tobits(function(x, y) return x == 1 and y == 1 end),
    bor = tobits(function(x, y) return x == 1 or y == 1 end),
    bxor = tobits(function(x, y) return x ~= y end),
    bnot = function(a) return 4294967295 - (a % 4294967296) end,
    lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
    rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
}

-- a do-nothing value for every WoW API the loaded files touch at load time (frames, events,
-- hooks, UI globals): callable, indexable, and every call or field gives the stub again
local Stub
local stubMeta = {}
stubMeta.__index = function() return Stub end
stubMeta.__call = function() return Stub end
Stub = setmetatable({}, stubMeta)
QIC_STUB = Stub

local known = {
    GetBuildInfo = function() return "3.3.5", "12340", "Jun 24 2010", 30300 end,
    GetLocale = function() return "enUS" end,
    GetAddOnMetadata = function(_, field)
        if field == "X-WOW_PROJECT_ID" then return "11" end
        if field == "Version" then return "9.9.4-335" end
        return nil
    end,
    UnitFactionGroup = function() return QIC_FACTION or "Alliance", QIC_FACTION or "Alliance" end,
    UnitClass = function() return "Warrior", "WARRIOR", 1 end,
    UnitRace = function() return "Human", "Human", 1 end,
    UnitLevel = function() return 80 end,
    WOW_PROJECT_ID = 11,
    WOW_PROJECT_CLASSIC = 2,
    WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 5,
    WOW_PROJECT_WRATH_CLASSIC = 11,
    date = os.date,
    time = os.time,
    strsplit = function(sep, s)
        local out = {}
        for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
        return unpack(out)
    end,
    strlower = string.lower, strupper = string.upper, strfind = string.find, strsub = string.sub,
    format = string.format, tinsert = table.insert, tremove = table.remove, wipe = function(t)
        for k in pairs(t) do t[k] = nil end
        return t
    end,
}
for k, v in pairs(known) do _G[k] = v end

-- unknown globals read as the stub (the loaded files only keep references at load time)
setmetatable(_G, { __index = function() return Stub end })

-- QuestieLoader's module registry (Modules/Libs/QuestieLoader.lua without its load timing)
local modules = {}
QuestieLoader = {}
function QuestieLoader:CreateModule(name)
    if not modules[name] then modules[name] = { private = {} } end
    return modules[name]
end
QuestieLoader.ImportModule = QuestieLoader.CreateModule
function QuestieLoader:StampLoadBoundary() end
QIC_MODULES = modules

-- the Questie addon object: a WotLK (3.3.5) client
Questie = {
    IsWotlk = true, IsTBC = false, IsClassic = false, IsSoD = false, IsEra = false, IsHardcore = false,
    IsAnniversary = false, IsAnniversaryHardcore = false, IsCata = false, IsMoP = false,
    db = {
        -- the last Isle of Quel'Danas phase: a 3.3.5 server runs the finished island
        profile = { isleOfQuelDanasPhase = 9 },
        global = {}, char = { complete = {}, hidden = {} },
    },
}
function Questie.Debug() end
function Questie:Debug() end
function Questie.Warning(...) QIC_WARNINGS = (QIC_WARNINGS or 0) + 1 end
function Questie.Error(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    error(table.concat(parts, " "))
end
function Questie:Print() end
