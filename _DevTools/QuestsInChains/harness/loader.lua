-- harness/loader.lua: addons as the client loads them. A TOC is parsed (## fields, the file list,
-- backslash paths), each file runs with the varargs (addonName, ns) - one ns table per addon - and
-- its saved variables are put in place before ADDON_LOADED fires. LoadAddOn/IsAddOnLoaded and the
-- other AddOn functions work on the same registry; the login events, the event queue, the frame
-- clock (OnUpdate) and the key bindings of Bindings.xml are here too.
local H = ...
local API = H.API
local S = H.S
local rawget, rawset = rawget, rawset
local io_open = io.open

H.addonDirs = H.addonDirs or {}   -- [name] = folder (overrides <repo>/<name>)
H.addons = {}                     -- [name] = record (parsed TOC, state)
H.loadOrder = {}                  -- names in the order they were loaded
H.saved = {}                      -- [saved variable name] = value given to the next load
H.disabled = {}                   -- [name] = true: the AddOns list has it unticked
H.bindings = {}                   -- [binding name] = { body =, header =, addon = }
H.loadAddOnCalls = {}             -- LoadAddOn(name) calls, in order

-- ---------------------------------------------------------------- files
function H.ReadFile(path)
    local f = io_open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function Exists(path)
    local f = io_open(path, "rb")
    if f then f:close() return true end
    return false
end

-- a short chunk name for tracebacks: AddonName/File.lua (with the folder when it is not the
-- addon's usual one, e.g. a fixture copy)
local function ChunkName(rec, file)
    local default = H.repo .. "/" .. rec.name
    if rec.dir == default then return rec.name .. "/" .. file end
    local folder = rec.dir:match("([^/\\]+)$") or rec.dir
    return rec.name .. "[" .. folder .. "]/" .. file
end

function H.AddonDir(name)
    return H.addonDirs[name] or (H.repo .. "/" .. name)
end

-- ---------------------------------------------------------------- TOC
local function ParseTOC(name)
    local dir = H.AddonDir(name)
    local src = H.ReadFile(dir .. "/" .. name .. ".toc")
    if not src then return nil end
    src = src:gsub("^\239\187\191", "")
    local rec = { name = name, dir = dir, meta = {}, metaLower = {}, files = {}, deps = {}, optDeps = {} }
    for line in src:gmatch("[^\r\n]+") do
        local k, v = line:match("^##%s*([^:]-)%s*:%s*(.-)%s*$")
        if k then
            rec.meta[k] = v
            rec.metaLower[k:lower()] = v
        elseif not line:match("^%s*#") then
            local f = line:match("^%s*(.-)%s*$")
            if f ~= "" then rec.files[#rec.files + 1] = (f:gsub("\\", "/")) end
        end
    end
    local function list(v, out)
        for n in (v or ""):gmatch("[^,%s]+") do out[#out + 1] = n end
    end
    for k, v in pairs(rec.metaLower) do
        if k == "dependencies" or k == "requireddeps" or (k:sub(1, 3) == "dep" and k ~= "dependencies") then
            list(v, rec.deps)
        elseif k == "optionaldeps" then
            list(v, rec.optDeps)
        end
    end
    rec.lod = rec.metaLower["loadondemand"] == "1"
    rec.interface = tonumber(rec.metaLower["interface"])
    rec.savedVariables, rec.savedVariablesPerCharacter = {}, {}
    list(rec.metaLower["savedvariables"], rec.savedVariables)
    list(rec.metaLower["savedvariablespercharacter"], rec.savedVariablesPerCharacter)
    return rec
end

-- the parsed record of an addon, or nil when its folder or TOC is missing
function H.AddonInfo(name)
    local rec = H.addons[name]
    if rec then return rec end
    rec = ParseTOC(name)
    if rec then H.addons[name] = rec end
    return rec
end

-- ---------------------------------------------------------------- running files
local function RunLua(rec, file)
    local path = rec.dir .. "/" .. file
    local src = H.ReadFile(path)
    if not src then
        H.ReportError(rec.name .. ": the TOC lists " .. file .. " but there is no such file (" .. path .. ")")
        return
    end
    src = src:gsub("^\239\187\191", "")
    local fn, err = loadstring(src, "@" .. ChunkName(rec, file))
    if not fn then
        H.ReportError(H.RewriteError(err))
        return
    end
    H.SafeCall(fn, rec.name, rec.ns)
end

-- XML: only <Script file=""/> and <Include file=""/> (frames defined in XML are not supported)
local function RunXML(rec, file)
    local path = rec.dir .. "/" .. file
    local src = H.ReadFile(path)
    if not src then
        H.ReportError(rec.name .. ": the TOC lists " .. file .. " but there is no such file")
        return
    end
    local base = file:match("^(.*/)") or ""
    src = src:gsub("<!%-%-.-%-%->", "")
    for tag, attrs in src:gmatch("<(%a+)(.-)/?>") do
        if tag == "Script" or tag == "Include" then
            local f = attrs:match('file%s*=%s*"([^"]+)"')
            if f then
                f = base .. f:gsub("\\", "/")
                if f:lower():match("%.xml$") then RunXML(rec, f) else RunLua(rec, f) end
            elseif tag == "Script" then
                H.ReportError(rec.name .. "/" .. file .. ": inline <Script> is not supported by the harness")
            end
        elseif tag ~= "Ui" and tag ~= "?xml" then
            H.ReportError(rec.name .. "/" .. file .. ": <" .. tag .. "> in XML is not supported by the harness (only Script and Include)")
            return
        end
    end
end

local function ParseBindings(rec)
    local src = H.ReadFile(rec.dir .. "/Bindings.xml")
    if not src then return end
    for attrs, body in src:gmatch("<Binding%s(.-)>(.-)</Binding>") do
        local name = attrs:match('name%s*=%s*"([^"]+)"')
        if name then
            H.bindings[name] = { body = body, header = attrs:match('header%s*=%s*"([^"]+)"'), addon = rec.name }
        end
    end
end

local function DeepCopy(v, seen)
    if type(v) ~= "table" then return v end
    seen = seen or {}
    if seen[v] then return seen[v] end
    local t = {}
    seen[v] = t
    for k, x in pairs(v) do t[DeepCopy(k, seen)] = DeepCopy(x, seen) end
    return t
end
H.DeepCopy = DeepCopy

local function Load(rec)
    rec.ns = rec.ns or {}
    rec.loading = true
    for _, f in ipairs(rec.files) do
        if f:lower():match("%.xml$") then RunXML(rec, f) else RunLua(rec, f) end
    end
    ParseBindings(rec)
    -- the saved variables: the stored value replaces whatever the files left in the global; with
    -- nothing stored the global keeps the files' value (nil unless they set one)
    for _, list in ipairs({ rec.savedVariables, rec.savedVariablesPerCharacter }) do
        for _, v in ipairs(list) do
            if H.saved[v] ~= nil then rawset(_G, v, DeepCopy(H.saved[v])) end
        end
    end
    rec.loading = nil
    rec.loaded = true
    H.loadOrder[#H.loadOrder + 1] = rec.name
    H.Fire("ADDON_LOADED", rec.name)
end

-- why an addon cannot load now (nil when it can), as LoadAddOn's reasons
local function Blocked(rec, name, seen)
    if not rec then return "MISSING" end
    if H.disabled[name] then return "DISABLED" end
    if rec.interface and rec.interface ~= 30300 and not H.loadOutOfDate then return "INTERFACE_VERSION" end
    seen = seen or {}
    seen[name] = true
    for _, d in ipairs(rec.deps) do
        if not seen[d] then
            local dr = H.AddonInfo(d)
            if not (dr and dr.loaded) then
                local why = Blocked(dr, d, seen)
                if why then return "DEP_" .. why end
            end
        end
    end
    return nil
end

-- load an addon the way the client does at startup (its required dependencies first);
-- true, or nil and the reason
function H.LoadAddon(name)
    local rec = H.AddonInfo(name)
    if rec and rec.loaded then return true end
    local why = Blocked(rec, name)
    if why then return nil, why end
    for _, d in ipairs(rec.deps) do
        local ok, r = H.LoadAddon(d)
        if not ok then return nil, "DEP_" .. r end
    end
    for _, d in ipairs(rec.optDeps) do
        local dr = H.AddonInfo(d)
        if dr and not dr.loaded and H.bootList and H.bootList[d] then H.LoadAddon(d) end
    end
    Load(rec)
    return true
end

-- the ns table of a loaded addon
function H.NS(name) local rec = H.addons[name] return rec and rec.ns end

-- marks an addon loaded without running anything (fakes such as TomTom)
function H.MarkLoaded(name, v)
    local rec = H.addons[name] or { name = name, dir = H.AddonDir(name), meta = { Title = name }, metaLower = {}, files = {}, deps = {}, optDeps = {}, savedVariables = {}, savedVariablesPerCharacter = {}, fake = true }
    H.addons[name] = rec
    rec.loaded = (v ~= false)
end

-- ---------------------------------------------------------------- the AddOn API
local function NameOf(x)
    if type(x) == "number" then return H.addonFolders[x] end
    return x
end

function API.LoadAddOn(x)
    local name = NameOf(x)
    H.loadAddOnCalls[#H.loadAddOnCalls + 1] = name
    if type(name) ~= "string" then return nil, "MISSING" end
    local rec = H.AddonInfo(name)
    if rec and rec.loaded then return 1 end
    local why = Blocked(rec, name)
    if why then return nil, why end
    if not rec.lod then return nil, "NOT_DEMAND_LOADED" end
    for _, d in ipairs(rec.deps) do
        local dr = H.AddonInfo(d)
        if not dr.loaded then
            if not dr.lod then return nil, "DEP_NOT_DEMAND_LOADED" end
            local ok, r = API.LoadAddOn(d)
            if not ok then return nil, "DEP_" .. tostring(r) end
        end
    end
    Load(rec)
    return 1
end

function API.IsAddOnLoaded(x)
    local rec = H.addons[NameOf(x)]
    return (rec and rec.loaded) and 1 or nil
end
function API.IsAddOnLoadOnDemand(x)
    local rec = H.AddonInfo(NameOf(x))
    return (rec and rec.lod) and 1 or nil
end
function API.GetNumAddOns() return #H.addonFolders end
-- name, title, notes, enabled, loadable, reason, security
function API.GetAddOnInfo(x)
    local name = NameOf(x)
    local rec = name and H.AddonInfo(name)
    if not rec then return name, nil, nil, nil, nil, "MISSING", nil end
    local why = Blocked(rec, name)
    return name, rec.meta.Title or name, rec.meta.Notes, (not H.disabled[name]) and 1 or nil,
        (why == nil) and 1 or nil, why, "INSECURE"
end
function API.GetAddOnMetadata(x, field)
    local rec = H.AddonInfo(NameOf(x))
    if not rec then return nil end
    return rec.metaLower[tostring(field):lower()]
end
function API.GetAddOnDependencies(x)
    local rec = H.AddonInfo(NameOf(x))
    if not rec then return end
    return unpack(rec.deps)
end
function API.EnableAddOn(x) H.disabled[NameOf(x)] = nil end
function API.DisableAddOn(x) H.disabled[NameOf(x)] = true end
function API.EnableAllAddOns() H.disabled = {} end

-- ---------------------------------------------------------------- events, the clock and frames
function H.Fire(event, ...)
    return H.DispatchEvent(event, ...)
end

H.later = {}
-- run fn at the first tick `delay` seconds from now (0: the next tick)
function H.Later(delay, fn)
    H.later[#H.later + 1] = { at = H.now + (delay or 0), fn = fn, seq = #H.later }
end

-- one frame: the clock moves on, due callbacks run, then the OnUpdate scripts of the visible frames
-- and the layout events
function H.Tick(elapsed)
    elapsed = elapsed or H.config.frameTime
    H.now = H.now + elapsed
    local due, keep = {}, {}
    for _, l in ipairs(H.later) do
        if l.at <= H.now then due[#due + 1] = l else keep[#keep + 1] = l end
    end
    H.later = keep
    for _, l in ipairs(due) do H.SafeCall(l.fn) end
    local list = {}
    for _, f in ipairs(H.allFrames) do
        if S[f].scripts.OnUpdate then list[#list + 1] = f end
    end
    for _, f in ipairs(list) do
        if S[f].scripts.OnUpdate and H.IsVisible(f) then H.CallScript(f, "OnUpdate", elapsed) end
    end
    H.Flush()
end

-- `seconds` of frames
function H.Advance(seconds)
    local step = H.config.frameTime
    local left = seconds or step
    while left > 1e-9 do
        local e = math.min(step, left)
        H.Tick(e)
        left = left - e
    end
end

-- ---------------------------------------------------------------- login, logout, saved variables
function H.Login()
    H.loggedIn = true
    H.Fire("VARIABLES_LOADED")
    H.Fire("PLAYER_LOGIN")
    H.Fire("PLAYER_ENTERING_WORLD")
    H.Fire("QUEST_LOG_UPDATE")
    H.Fire("UPDATE_FACTION")
    H.Fire("SKILL_LINES_CHANGED")
    H.Tick()
end

-- PLAYER_LOGOUT, then the saved variables of every loaded addon are stored in H.saved (what a
-- /reload would give the addons back)
function H.Logout()
    H.Fire("PLAYER_LOGOUT")
    for _, name in ipairs(H.loadOrder) do
        local rec = H.addons[name]
        for _, list in ipairs({ rec.savedVariables, rec.savedVariablesPerCharacter }) do
            for _, v in ipairs(list) do H.saved[v] = DeepCopy(rawget(_G, v)) end
        end
    end
    return H.saved
end

-- ---------------------------------------------------------------- key bindings
function H.RunBinding(name, keystate)
    local b = H.bindings[name]
    if not b then error("no key binding named '" .. tostring(name) .. "' (Bindings.xml of a loaded addon)", 2) end
    local fn, err = loadstring("local keystate = ...\n" .. b.body, "@" .. b.addon .. "/Bindings.xml")
    if not fn then error(err, 2) end
    H.SafeCall(fn, keystate or "down")
end

-- ---------------------------------------------------------------- boot
-- H.Boot{
--   addons = { "QuestsInChains" },              -- loaded in this order (required deps first)
--   paths = { QuestsInChains = "<folder>" },    -- where an addon's folder is (default <repo>/<name>)
--   saved = { QuestsInChainsDB = {...} },       -- saved variables (nil: first login)
--   player = { level =, class =, race =, faction =, zone = },
--   completed = { id, ... }, questLog = { ... }, items = { [id] = {...} },
--   skills = { ... }, factions = { ... }, disabled = { "Name", ... }, tomtom = true,
--   login = false,                              -- stop before PLAYER_LOGIN
-- } -> the ns of the first addon
function H.Boot(opts)
    opts = opts or {}
    for name, dir in pairs(opts.paths or {}) do H.addonDirs[name] = (dir:gsub("\\", "/")) end
    if opts.player then H.SetPlayer(opts.player) end
    for k, v in pairs(opts.saved or {}) do H.saved[k] = v end
    for _, n in ipairs(opts.disabled or {}) do H.disabled[n] = true end
    if opts.completed then H.SetCompleted(opts.completed) end
    if opts.questLog then H.questLog = opts.questLog end
    for id, it in pairs(opts.items or {}) do H.items[id] = it end
    if opts.skills then H.skills = opts.skills end
    if opts.factions then H.factions = opts.factions end
    if opts.tomtom then H.InstallTomTom() end
    H.bootList = {}
    for _, n in ipairs(opts.addons or {}) do H.bootList[n] = true end
    for _, n in ipairs(opts.addons or {}) do
        local ok, why = H.LoadAddon(n)
        if not ok then error("H.Boot: " .. n .. " cannot load: " .. tostring(why), 2) end
    end
    H.Flush()
    H.CheckErrors()
    if opts.login ~= false then
        H.Login()
        H.CheckErrors()
    end
    return opts.addons and opts.addons[1] and H.NS(opts.addons[1])
end
