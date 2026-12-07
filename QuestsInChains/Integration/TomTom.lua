-- Integration/TomTom.lua: TomTom waypoints for the start and end places of quests.
-- Only TomTom's public AddZWaypoint is used; without TomTom nothing here does anything.
local _, ns = ...

function ns.TomTomAvailable()
    local tt = rawget(_G, "TomTom")
    return type(tt) == "table" and type(tt.AddZWaypoint) == "function"
end

-- the world map's zones by name: [key] = { continent, zone index, map name }. The map lists the
-- zones of a continent by their localized names, sorted, so the index only exists in game; it is
-- built on first use. Keys ignore case and everything but letters, as TomTom's /way does, so
-- "Stormwind City" and "stormwind city" are one zone.
local zones
local function Key(name)
    return (name:lower():gsub("[^%a]", ""))
end

local function BuildIndex()
    local index, found = {}, false
    if type(GetMapContinents) ~= "function" or type(GetMapZones) ~= "function" then return index, false end
    -- 1 Kalimdor, 2 Eastern Kingdoms, 3 Outland, 4 Northrend
    local n = select("#", GetMapContinents())
    if n < 1 then n = 4 end
    for c = 1, n do
        local names = { GetMapZones(c) }
        for z = 1, #names do
            local name = names[z]
            if type(name) == "string" and name ~= "" then
                local k = Key(name)
                if not index[k] then
                    index[k] = { c, z, name }
                    found = true
                end
            end
        end
    end
    return index, found
end

-- the world map continent and zone index of a zone name, and the map's own name for it; nil for
-- places that are not world map zones (instances, battlegrounds, sub-zones)
function ns.MapZone(zoneName)
    if type(zoneName) ~= "string" or zoneName == "" then return nil end
    if not zones then
        local index, found = BuildIndex()
        -- an empty map (asked too early) is not remembered: the next call tries again
        if not found then return nil end
        zones = index
    end
    local e = zones[Key(zoneName)]
    if not e then return nil end
    return e[1], e[2], e[3]
end

-- a place's coordinates, when it has usable ones (x, y in 0..100, as in the data)
local function Coords(place)
    local x, y = tonumber(place[4]), tonumber(place[5])
    if not (x and y) or x <= 0 or y <= 0 or x > 100 or y > 100 then return nil end
    return x, y
end

-- can a waypoint be set for a place ({kind, name, zoneName, x, y})?
function ns.CanWaypoint(place)
    if type(place) ~= "table" or not ns.TomTomAvailable() then return false end
    if not Coords(place) then return false end
    return ns.MapZone(place[3]) ~= nil
end

-- a TomTom waypoint to a place; says in the chat what was set, or why nothing was
function ns.SetWaypoint(place, title)
    if not ns.TomTomAvailable() then
        ns.Print("waypoints need the TomTom addon (not loaded).")
        return false
    end
    if type(place) ~= "table" then return false end
    title = title or place[2] or "?"
    local x, y = Coords(place)
    if not x then
        ns.Print("no waypoint for " .. title .. ": the place has no coordinates.")
        return false
    end
    local c, z, mapName = ns.MapZone(place[3])
    if not c then
        ns.Print("no waypoint for " .. title .. ": " .. tostring(place[3] or "the zone") .. " is not on the world map.")
        return false
    end
    -- TomTom announces waypoints itself unless told to be silent; the message below replaces
    -- that, so the chat gets one line per click. Arguments (r240): c, z, x, y (0..100), desc,
    -- persistent, minimap, world, custom_callbacks, silent, crazy; nil means TomTom's own settings.
    local tt = rawget(_G, "TomTom")
    local ok, uid = pcall(tt.AddZWaypoint, tt, c, z, x, y, title, nil, nil, nil, nil, true, true)
    if not ok or not uid then
        ns.Print("TomTom could not set a waypoint in " .. mapName .. ".")
        return false
    end
    -- the arrow points to the place clicked: also when TomTom had that waypoint already (it then
    -- returns the old one without touching the arrow)
    if type(tt.SetCrazyArrow) == "function" then
        local arrow = type(tt.profile) == "table" and type(tt.profile.arrow) == "table" and tt.profile.arrow
        pcall(tt.SetCrazyArrow, tt, uid, arrow and tonumber(arrow.arrival) or 15, title)
    end
    ns.Print(string.format("Waypoint set: %s (%s %.1f, %.1f)", title, mapName, x, y))
    return true
end
