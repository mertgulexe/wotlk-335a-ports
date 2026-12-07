-- harness/init.lua: builds a WoW 3.3.5a world inside a fresh Lua 5.1 state (lupa) and returns the
-- harness table H. Called by run_tests.py as init(harnessDir, repoDir, addonFolders, printFn).
--
-- After this, _G looks like the game's: the API stubs, `bit`, the default UI frames, and no io, os,
-- debug, require, dofile, loadfile or package. Reading an unknown global gives nil (optional addons
-- are looked up that way) and is counted in H.missingGlobals; calling one fails with an error that
-- names the missing function.
local harnessDir, repoDir, addonFolders, printFn = ...

local H = { dir = harnessDir, repo = repoDir, API = {} }
H.addonFolders = {}
if addonFolders then
    for i = 1, #addonFolders do H.addonFolders[i] = addonFolders[i] end
end

-- keep what the harness itself needs before _G is trimmed
H.debug, H.os, H.io = debug, os, io
local loadfile, tostring = loadfile, tostring

local function Module(name)
    local fn, err = loadfile(harnessDir .. "/" .. name)
    if not fn then error(err, 0) end
    return fn(H)
end

-- error messages: say what is missing instead of a bare "attempt to call ..."
function H.RewriteError(msg)
    msg = tostring(msg)
    msg = msg:gsub("attempt to call global '([^']+)' %(a nil value%)", function(n)
        return "attempt to call global '" .. n .. "' (a nil value) -- " .. n ..
            "() is not defined: a WoW API the harness does not stub (harness/wowapi.lua) or one 3.3.5a does not have"
    end, 1)
    msg = msg:gsub("attempt to call method '([^']+)' %(a nil value%)", function(n)
        return "attempt to call method '" .. n .. "' (a nil value) -- no method " .. n ..
            ": not a 3.3.5a widget method, or one the harness lacks (harness/widgets.lua)"
    end, 1)
    return msg
end

local bit = Module("bit.lua")
Module("widgets.lua")
Module("wowapi.lua")
Module("framexml.lua")
Module("loader.lua")
Module("testlib.lua")

-- install the API
for k, v in pairs(H.API) do rawset(_G, k, v) end
rawset(_G, "bit", bit)
H.CreateGameFrames()

-- the client's Lua has none of these
for _, k in ipairs({ "io", "os", "debug", "require", "dofile", "loadfile", "package", "module", "python" }) do
    rawset(_G, k, nil)
end

-- print goes to the chat frame in the game; the harness also echoes it to the runner's output
local wowPrint = H.API.print
rawset(_G, "print", function(...)
    wowPrint(...)
    if printFn then
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
        printFn(table.concat(t, " "))
    end
end)
H.Echo = function(s) if printFn then printFn(tostring(s)) end end

-- unknown globals: reads give nil (counted), new globals are recorded with the file that made them
H.missingGlobals = {}
H.newGlobals = {}
local getinfo = H.debug.getinfo
setmetatable(_G, {
    __index = function(_, k)
        if type(k) == "string" then H.missingGlobals[k] = (H.missingGlobals[k] or 0) + 1 end
        return nil
    end,
    __newindex = function(t, k, v)
        if type(k) == "string" and H.newGlobals[k] == nil then
            local info = getinfo(2, "S")
            H.newGlobals[k] = info and info.short_src or "?"
        end
        rawset(t, k, v)
    end,
})
-- named frames are globals too
H.trackFrameNames = true

H.Flush()
return H
