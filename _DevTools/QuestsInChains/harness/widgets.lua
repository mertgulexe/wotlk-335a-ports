-- harness/widgets.lua: the widget engine. CreateFrame, regions (textures, font strings), anchors and
-- a layout that resolves them to screen rectangles, shown/visible state with OnShow/OnHide, scripts,
-- events, frame strata and levels, and the widget types the addons use (Frame, Button, CheckButton,
-- EditBox, ScrollFrame, Slider, StatusBar, GameTooltip).
--
-- Coordinates are WoW's: UIParent covers (0, 0) .. (screen.w, screen.h), y grows upwards. Scale is
-- not applied to the layout (every frame is laid out at scale 1; GetEffectiveScale still reports the
-- product of the scales).
--
-- Layout events (OnSizeChanged, OnScrollRangeChanged) are deferred as in the game, where they fire in
-- the layout pass before the next frame is drawn: H.flush() runs them, and every harness action
-- (click, type, fire, tick, ...) ends with a flush.
local H = ...

local S = setmetatable({}, { __mode = "k" }) -- widget -> internal state
H.S = S

local floor, max, min = math.floor, math.max, math.min
local tinsert = table.insert
local rawset, rawget, type, pairs, ipairs, select, tostring = rawset, rawget, type, pairs, ipairs, select, tostring

local allFrames = {}    -- every frame, in creation order
H.allFrames = allFrames
local eventFrames = {}  -- [event] = { frame, ... } in registration order
local allEventFrames = {} -- frames that called RegisterAllEvents
local layoutVersion = 0 -- bumped by every change that can move or resize something
local function Touch() layoutVersion = layoutVersion + 1 end
H.TouchLayout = Touch

-- ---------------------------------------------------------------- errors in scripts
-- The game reports an error in a script handler and carries on with the code that ran the
-- handler. The harness does the same: the error (with its traceback) goes to H.errors, and the
-- next harness action (or the end of the test) raises it.
H.errors = {}
local traceback = debug.traceback
function H.ReportError(msg)
    H.errors[#H.errors + 1] = msg
end
local function Handler(err)
    return H.RewriteError(traceback(tostring(err), 2))
end
H.ErrorHandler = Handler
local function SafeCall(fn, ...)
    local n = select("#", ...)
    local args = { ... }
    local ok, err = xpcall(function() return fn(unpack(args, 1, n)) end, Handler)
    if not ok then H.ReportError(err) end
    return ok
end
H.SafeCall = SafeCall

-- ---------------------------------------------------------------- method tables
local Methods = {}  -- [objectType] = methods
local Meta = {}     -- [objectType] = metatable
local Chain = {}    -- [objectType] = { type, parent type, ... }

local function Class(name, parent)
    local m = {}
    if parent then
        for k, v in pairs(Methods[parent]) do m[k] = v end
    end
    Methods[name] = m
    Meta[name] = { __index = m, __tostring = function(self) return H.Describe(self) end }
    local chain = { name }
    if parent then for _, t in ipairs(Chain[parent]) do chain[#chain + 1] = t end end
    Chain[name] = chain
    return m
end
H.WidgetMethods = Methods

local function State(obj, what)
    local s = S[obj]
    if not s then error((what or "method") .. " called on something that is not a widget (" .. tostring(obj) .. ")", 3) end
    return s
end

function H.IsWidget(obj) return type(obj) == "table" and S[obj] ~= nil end

-- a readable name for messages: the global name, else the type, a text, and the parent
function H.Describe(obj)
    local s = S[obj]
    if not s then return tostring(obj) end
    if s.name then return s.type .. " '" .. s.name .. "'" end
    local text = s.text or (s.fontString and S[s.fontString] and S[s.fontString].text)
    local d = "<" .. s.type .. (text and text ~= "" and (" \"" .. H.Plain(text):sub(1, 40) .. "\"") or "") .. ">"
    if s.parent then d = d .. " in " .. H.Describe(s.parent) end
    return d
end

-- ---------------------------------------------------------------- text metrics
-- the plain text: colour codes, textures and hyperlinks removed (a texture counts as two characters
-- when measuring)
function H.Plain(t, textureAs)
    if t == nil then return nil end
    t = tostring(t)
    t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    t = t:gsub("|H.-|h(.-)|h", "%1")
    t = t:gsub("|T.-|t", textureAs or "")
    t = t:gsub("||", "|")
    return t
end

local function FontSize(s)
    local f = s.font
    return (f and f.size) or 12
end
local function CharW(size) return size * 0.55 end
local function LineH(size) return floor(size * 1.2 + 0.5) end
H.TEXT_METRICS = { charWidth = 0.55, lineHeight = 1.2 }

local function StringWidth(s)
    local t = H.Plain(s.text or "", "WW")
    local widest = 0
    for line in (t .. "\n"):gmatch("(.-)\n") do
        if #line > widest then widest = #line end
    end
    return widest * CharW(FontSize(s))
end

-- number of lines of a text laid out `width` wide (greedy word wrap; a word longer than a line is
-- broken, as with non-space wrap)
local function LineCount(s, width)
    local t = H.Plain(s.text or "", "WW")
    if t == "" then return 0 end
    local cw = CharW(FontSize(s))
    local perLine = (width and width > 0) and max(1, floor(width / cw + 0.001)) or nil
    local lines = 0
    for line in (t .. "\n"):gmatch("(.-)\n") do
        if not perLine or s.wordWrap == false then
            lines = lines + 1
        else
            local n, used = 1, 0
            for word in line:gmatch("%S+") do
                local len = #word
                local need = (used > 0) and (used + 1 + len) or len
                if need <= perLine then
                    used = need
                else
                    if used > 0 then n = n + 1 end
                    while len > perLine do n = n + 1 len = len - perLine end
                    used = len
                end
            end
            lines = lines + n
        end
    end
    return lines
end

-- ---------------------------------------------------------------- layout
local SIDE_X = { TOPLEFT = "L", LEFT = "L", BOTTOMLEFT = "L", TOPRIGHT = "R", RIGHT = "R", BOTTOMRIGHT = "R", TOP = "C", CENTER = "C", BOTTOM = "C" }
local SIDE_Y = { TOPLEFT = "T", TOP = "T", TOPRIGHT = "T", BOTTOMLEFT = "B", BOTTOM = "B", BOTTOMRIGHT = "B", LEFT = "C", CENTER = "C", RIGHT = "C" }
H.VALID_POINTS = SIDE_X

local Rect

local function Anchored(s, axis)
    local a, b = false, false
    local sides = axis == "x" and SIDE_X or SIDE_Y
    local lo, hi = axis == "x" and "L" or "B", axis == "x" and "R" or "T"
    for _, p in ipairs(s.points) do
        local side = sides[p.point]
        if side == lo then a = true elseif side == hi then b = true end
    end
    return a and b
end

local depth = 0
local function Compute(obj, s)
    if s.isScreen then
        return 0, 0, H.screen.w, H.screen.h
    end
    local sf = s.scrollParent
    if sf then
        local l, b, r, t = Rect(sf)
        if not l then return nil end
        local ss = S[sf]
        local w, h = s.w or 0, s.h or 0
        local x0, y0 = l - (ss.hscroll or 0), t + (ss.vscroll or 0)
        return x0, y0 - h, x0 + w, y0
    end
    local pts = s.points
    if #pts == 0 then return nil end
    depth = depth + 1
    if depth > 60 then
        depth = 0
        error("anchor loop: " .. H.Describe(obj) .. " is anchored to itself through other regions", 0)
    end
    local L, R, CX, T, B, CY
    for i = 1, #pts do
        local p = pts[i]
        local rl, rb, rr, rt = Rect(p.rel)
        if not rl then depth = depth - 1 return nil end
        local rx, ry = SIDE_X[p.relPoint], SIDE_Y[p.relPoint]
        local ax = (rx == "L" and rl) or (rx == "R" and rr) or (rl + rr) / 2
        local ay = (ry == "B" and rb) or (ry == "T" and rt) or (rb + rt) / 2
        ax, ay = ax + p.x, ay + p.y
        local sx, sy = SIDE_X[p.point], SIDE_Y[p.point]
        if sx == "L" then L = ax elseif sx == "R" then R = ax else CX = ax end
        if sy == "T" then T = ay elseif sy == "B" then B = ay else CY = ay end
    end
    depth = depth - 1
    local l, r
    if L and R then
        l, r = L, R
    else
        local w = s.w or (s.type == "FontString" and StringWidth(s)) or 0
        if L then l, r = L, L + w
        elseif R then l, r = R - w, R
        elseif CX then l, r = CX - w / 2, CX + w / 2
        else return nil end
    end
    local b, t
    if B and T then
        b, t = B, T
    else
        local h = s.h
        if not h and s.type == "FontString" then
            local width = (L and R) and (r - l) or s.w
            h = LineCount(s, width) * LineH(FontSize(s))
        end
        h = h or 0
        if T then b, t = T - h, T
        elseif B then b, t = B, B + h
        elseif CY then b, t = CY - h / 2, CY + h / 2
        else return nil end
    end
    if s.clamped then
        -- SetClampedToScreen: the client shifts the frame back onto the screen (insets are ignored)
        local W, Hs = H.screen.w, H.screen.h
        local dx, dy = 0, 0
        if r - l > W or l < 0 then dx = -l elseif r > W then dx = W - r end
        if t - b > Hs or t > Hs then dy = Hs - t elseif b < 0 then dy = -b end
        l, r, b, t = l + dx, r + dx, b + dy, t + dy
    end
    return l, b, r, t
end

-- the rectangle of a region on the screen (left, bottom, right, top), or nil when it is not
-- anchored (to something that is anchored, up to UIParent)
function Rect(obj)
    local s = S[obj]
    if s.rectV == layoutVersion then
        local c = s.rect
        if not c then return nil end
        return c[1], c[2], c[3], c[4]
    end
    local l, b, r, t = Compute(obj, s)
    s.rectV = layoutVersion
    if l then s.rect = { l, b, r, t } else s.rect = nil end
    return l, b, r, t
end
H.Rect = Rect

local function Width(obj, s)
    if s.isScreen then return H.screen.w end
    if Anchored(s, "x") then
        local l, _, r = Rect(obj)
        return l and (r - l) or 0
    end
    if s.w then return s.w end
    if s.type == "FontString" then return StringWidth(s) end
    return 0
end
local function Height(obj, s)
    if s.isScreen then return H.screen.h end
    if Anchored(s, "y") then
        local _, b, _, t = Rect(obj)
        return b and (t - b) or 0
    end
    if s.h then return s.h end
    if s.type == "FontString" then
        local width = Anchored(s, "x") and Width(obj, s) or s.w
        return LineCount(s, width) * LineH(FontSize(s))
    end
    return 0
end
H.Width = function(obj) return Width(obj, S[obj]) end
H.Height = function(obj) return Height(obj, S[obj]) end

-- ---------------------------------------------------------------- visibility, OnShow / OnHide
local function IsVisible(obj)
    local s = S[obj]
    while s do
        if not s.shown then return false end
        if s.isScreen then return true end
        local p = s.parent
        if not p then return true end
        s = S[p]
    end
    return true
end
H.IsVisible = IsVisible

local CallScript -- defined below

local function Propagate(obj, script)
    local s = S[obj]
    if s.isFrame then
        if script == "OnHide" and H.hovered == obj then
            H.hovered = nil
            CallScript(obj, "OnLeave", false)
        end
        CallScript(obj, script)
    end
    for _, c in ipairs(s.children) do
        if S[c].shown then Propagate(c, script) end
    end
end

local function SetShown(obj, v)
    local s = S[obj]
    v = v and true or false
    if s.shown == v then return end
    local was = IsVisible(obj)
    s.shown = v
    Touch()
    local now = IsVisible(obj)
    if was ~= now then Propagate(obj, now and "OnShow" or "OnHide") end
end

-- ---------------------------------------------------------------- scripts
local SCRIPTS = {
    Frame = { "OnShow", "OnHide", "OnEvent", "OnUpdate", "OnLoad", "OnSizeChanged", "OnEnter", "OnLeave",
        "OnMouseDown", "OnMouseUp", "OnMouseWheel", "OnDragStart", "OnDragStop", "OnReceiveDrag", "OnKeyDown",
        "OnKeyUp", "OnChar", "OnAttributeChanged", "OnEnable", "OnDisable" },
    Button = { "OnClick", "PreClick", "PostClick", "OnDoubleClick" },
    EditBox = { "OnTextChanged", "OnTextSet", "OnEnterPressed", "OnEscapePressed", "OnTabPressed", "OnSpacePressed",
        "OnEditFocusGained", "OnEditFocusLost", "OnCursorChanged", "OnInputLanguageChanged", "OnArrowPressed",
        "OnCharComposition" },
    ScrollFrame = { "OnHorizontalScroll", "OnVerticalScroll", "OnScrollRangeChanged" },
    Slider = { "OnValueChanged", "OnMinMaxChanged" },
    StatusBar = { "OnValueChanged", "OnMinMaxChanged" },
    GameTooltip = { "OnTooltipSetItem", "OnTooltipCleared", "OnTooltipSetUnit", "OnTooltipSetSpell",
        "OnTooltipAddMoney", "OnTooltipSetDefaultAnchor", "OnTooltipSetQuest" },
}
local function HasScriptName(s, name)
    for _, t in ipairs(Chain[s.type]) do
        for _, n in ipairs(SCRIPTS[t] or {}) do
            if n == name then return true end
        end
    end
    return false
end

function CallScript(obj, name, ...)
    local s = S[obj]
    local fn = s.scripts[name]
    if not fn then return end
    return SafeCall(fn, obj, ...)
end
H.CallScript = CallScript

-- ---------------------------------------------------------------- object creation
local seq = 0
local function New(otype, name, parent)
    seq = seq + 1
    local obj = setmetatable({}, Meta[otype])
    local s = {
        type = otype, parent = parent, seq = seq, shown = true, points = {},
        alpha = 1, scale = 1, children = {}, regions = {}, scripts = {},
    }
    S[obj] = s
    if type(name) == "string" and name ~= "" then
        if name:find("$parent", 1, true) then
            local pn = parent and S[parent] and S[parent].name or ""
            name = name:gsub("%$parent", pn)
        end
        s.name = name
        if H.trackFrameNames and H.newGlobals[name] == nil and rawget(_G, name) == nil then
            local info = H.debug.getinfo(4, "S")
            H.newGlobals[name] = (info and info.short_src or "?") .. " (frame name)"
        end
        rawset(_G, name, obj)
    end
    return obj, s
end
H.NewWidget = New

-- ---------------------------------------------------------------- UIObject / Region
local Region = Class("Region")

function Region:GetName() return State(self).name end
function Region:GetObjectType() return State(self).type end
function Region:IsObjectType(t)
    for _, x in ipairs(Chain[State(self).type]) do
        if x == t then return 1 end
    end
    return nil
end
function Region:IsProtected() return nil end
function Region:GetParent() return State(self).parent end
function Region:SetParent(p)
    local s = State(self)
    if type(p) == "string" then p = rawget(_G, p) end
    local was = IsVisible(self)
    if s.parent then
        local list = s.isFrame and S[s.parent].children or S[s.parent].regions
        for i = #list, 1, -1 do if list[i] == self then table.remove(list, i) end end
    end
    s.parent = p
    if p then
        local list = s.isFrame and S[p].children or S[p].regions
        list[#list + 1] = self
    end
    Touch()
    if s.isFrame then
        local now = IsVisible(self)
        if was ~= now then Propagate(self, now and "OnShow" or "OnHide") end
    end
end
function Region:Show() SetShown(self, true) end
function Region:Hide() SetShown(self, false) end
function Region:IsShown() return State(self).shown and 1 or nil end
function Region:IsVisible() return IsVisible(self) and 1 or nil end
function Region:SetAlpha(a) State(self).alpha = tonumber(a) or 1 end
function Region:GetAlpha() return State(self).alpha end

local function Resolve(rel, self)
    if type(rel) == "string" then
        local r = rawget(_G, rel)
        if not r then error("SetPoint: there is no region named '" .. rel .. "'", 3) end
        rel = r
    end
    if rel == nil then rel = S[self].parent or H.UIParent end
    if not S[rel] then error("SetPoint: the relative region is not a widget (" .. tostring(rel) .. ")", 3) end
    if rel == self then error("SetPoint: " .. H.Describe(self) .. " cannot be anchored to itself", 3) end
    return rel
end

function Region:SetPoint(point, a, b, c, d)
    local s = State(self)
    if type(point) ~= "string" or not SIDE_X[point:upper()] then
        error("SetPoint: invalid point '" .. tostring(point) .. "'", 2)
    end
    point = point:upper()
    local rel, relPoint, x, y
    if type(a) == "number" then
        rel, relPoint, x, y = nil, point, a, b
    elseif a == nil and b == nil then
        rel, relPoint, x, y = nil, point, 0, 0
    else
        rel = a
        if type(b) == "string" then
            relPoint, x, y = b, c, d
        elseif b == nil then
            relPoint, x, y = point, c, d
        else
            error("SetPoint: bad arguments (point, relativeTo, relativePoint, x, y expected)", 2)
        end
    end
    relPoint = tostring(relPoint):upper()
    if not SIDE_X[relPoint] then error("SetPoint: invalid relative point '" .. tostring(relPoint) .. "'", 2) end
    if (x ~= nil and type(x) ~= "number") or (y ~= nil and type(y) ~= "number") then
        error("SetPoint: offsets must be numbers", 2)
    end
    rel = Resolve(rel, self)
    local entry = { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
    for i, p in ipairs(s.points) do
        if p.point == point then s.points[i] = entry Touch() H.LayoutChanged(self) return end
    end
    s.points[#s.points + 1] = entry
    Touch()
    H.LayoutChanged(self)
end
function Region:SetAllPoints(rel)
    local s = State(self)
    rel = Resolve(rel, self)
    s.points = {
        { point = "TOPLEFT", rel = rel, relPoint = "TOPLEFT", x = 0, y = 0 },
        { point = "BOTTOMRIGHT", rel = rel, relPoint = "BOTTOMRIGHT", x = 0, y = 0 },
    }
    Touch()
    H.LayoutChanged(self)
end
function Region:ClearAllPoints()
    State(self).points = {}
    Touch()
    H.LayoutChanged(self)
end
function Region:GetNumPoints() return #State(self).points end
function Region:GetPoint(i)
    local p = State(self).points[i or 1]
    if not p then return nil end
    return p.point, p.rel, p.relPoint, p.x, p.y
end
function Region:SetWidth(w)
    local s = State(self)
    w = tonumber(w) or 0
    if s.w == w then return end
    s.w = w
    Touch()
    H.LayoutChanged(self)
end
function Region:SetHeight(h)
    local s = State(self)
    h = tonumber(h) or 0
    if s.h == h then return end
    s.h = h
    Touch()
    H.LayoutChanged(self)
end
function Region:SetSize(w, h) self:SetWidth(w) self:SetHeight(h) end
function Region:GetWidth() return Width(self, State(self)) end
function Region:GetHeight() return Height(self, State(self)) end
function Region:GetSize() return self:GetWidth(), self:GetHeight() end
function Region:GetLeft() local l = Rect(self) return l end
function Region:GetRight() local _, _, r = Rect(self) return r end
function Region:GetTop() local _, _, _, t = Rect(self) return t end
function Region:GetBottom() local _, b = Rect(self) return b end
function Region:GetCenter()
    local l, b, r, t = Rect(self)
    if not l then return nil end
    return (l + r) / 2, (b + t) / 2
end
function Region:GetRect()
    local l, b, r, t = Rect(self)
    if not l then return nil end
    return l, b, r - l, t - b
end

-- layered regions: textures and font strings
local Layered = Class("LayeredRegion", "Region")
function Layered:SetDrawLayer(layer) State(self).layer = layer end
function Layered:GetDrawLayer() return State(self).layer or "ARTWORK" end
function Layered:SetVertexColor(r, g, b, a) State(self).vertex = { r, g, b, a or 1 } end
function Layered:GetVertexColor()
    local v = State(self).vertex or { 1, 1, 1, 1 }
    return v[1], v[2], v[3], v[4]
end

-- ---------------------------------------------------------------- Texture
local Texture = Class("Texture", "LayeredRegion")
function Texture:SetTexture(a, g, b, alpha)
    local s = State(self)
    if type(a) == "number" then
        s.texture, s.color = nil, { a, g or 0, b or 0, alpha or 1 }
    else
        s.texture, s.color = a, nil
    end
    return 1
end
function Texture:GetTexture()
    local s = State(self)
    if s.color then return "Solid Texture" end
    return s.texture
end
function Texture:GetTextureColor()
    local c = State(self).color
    if c then return c[1], c[2], c[3], c[4] end
end
function Texture:SetTexCoord(...) State(self).texCoord = { ... } end
function Texture:GetTexCoord()
    local t = State(self).texCoord or { 0, 1, 0, 1 }
    return unpack(t)
end
function Texture:SetDesaturated(v)
    State(self).desaturated = v and true or false
    if H.config.shaders then return 1 end
    return nil
end
function Texture:IsDesaturated() return State(self).desaturated and 1 or nil end
function Texture:SetBlendMode(m) State(self).blend = m end
function Texture:GetBlendMode() return State(self).blend or "BLEND" end
function Texture:SetGradient(...) State(self).gradient = { ... } end
function Texture:SetGradientAlpha(...) State(self).gradient = { ... } end
function Texture:SetNonBlocking() end

-- ---------------------------------------------------------------- fonts
local Font = Class("Font")
function Font:SetFont(path, size, flags)
    local s = State(self)
    s.font = { path = path, size = size, flags = flags }
end
function Font:GetFont()
    local f = State(self).font
    if not f then return nil end
    return f.path, f.size, f.flags
end
function Font:SetTextColor(r, g, b, a) State(self).color = { r, g, b, a or 1 } end
function Font:GetTextColor()
    local c = State(self).color or { 1, 1, 1, 1 }
    return c[1], c[2], c[3], c[4]
end
function Font:SetFontObject(f)
    local src = S[f]
    local s = State(self)
    if src then
        s.font = src.font and { path = src.font.path, size = src.font.size, flags = src.font.flags }
        s.color = src.color
    end
end
function Font:GetName() return State(self).name end
function Font:GetObjectType() return "Font" end
function Font:IsObjectType(t) return (t == "Font") and 1 or nil end
function Font:SetJustifyH(j) State(self).justifyH = j end
function Font:SetJustifyV(j) State(self).justifyV = j end
function Font:GetJustifyH() return State(self).justifyH or "CENTER" end
function Font:GetJustifyV() return State(self).justifyV or "MIDDLE" end
function Font:SetShadowColor() end
function Font:SetShadowOffset() end
function Font:SetSpacing() end

function H.NewFont(name, path, size, flags, r, g, b)
    seq = seq + 1
    local obj = setmetatable({}, Meta.Font)
    S[obj] = { type = "Font", name = name, seq = seq, font = { path = path, size = size, flags = flags }, color = { r or 1, g or 1, b or 1, 1 } }
    if name then rawset(_G, name, obj) end
    return obj
end

-- ---------------------------------------------------------------- FontString
local FontString = Class("FontString", "LayeredRegion")
local function ApplyFontObject(s, f)
    local src = S[f]
    if not src then error("SetFontObject: not a font object (" .. tostring(f) .. ")", 3) end
    s.fontObject = f
    s.font = src.font and { path = src.font.path, size = src.font.size, flags = src.font.flags }
    if src.color then s.color = { src.color[1], src.color[2], src.color[3], src.color[4] } end
end
H.ApplyFontObject = ApplyFontObject
function FontString:SetFontObject(f)
    if type(f) == "string" then f = rawget(_G, f) end
    ApplyFontObject(State(self), f)
    Touch()
end
function FontString:GetFontObject() return State(self).fontObject end
function FontString:SetFont(path, size, flags)
    local s = State(self)
    s.font = { path = path, size = size, flags = flags }
    Touch()
    return 1
end
function FontString:GetFont()
    local f = State(self).font
    if not f then return nil end
    return f.path, f.size, f.flags
end
function FontString:SetText(t)
    local s = State(self)
    if not s.font then error("FontString:SetText(): Font not set (" .. H.Describe(self) .. ")", 2) end
    if t ~= nil then t = tostring(t) end
    s.text = t
    Touch()
end
function FontString:SetFormattedText(fmt, ...) self:SetText(string.format(fmt, ...)) end
function FontString:GetText() return State(self).text end
function FontString:SetTextColor(r, g, b, a) State(self).color = { r or 1, g or 1, b or 1, a or 1 } end
function FontString:GetTextColor()
    local c = State(self).color or { 1, 1, 1, 1 }
    return c[1], c[2], c[3], c[4]
end
function FontString:SetJustifyH(j) State(self).justifyH = j end
function FontString:SetJustifyV(j) State(self).justifyV = j end
function FontString:GetJustifyH() return State(self).justifyH or "CENTER" end
function FontString:GetJustifyV() return State(self).justifyV or "MIDDLE" end
function FontString:GetStringWidth() return StringWidth(State(self)) end
function FontString:SetWordWrap(v) State(self).wordWrap = v and true or false Touch() end
function FontString:CanWordWrap() return State(self).wordWrap ~= false and 1 or nil end
function FontString:SetNonSpaceWrap(v) State(self).nonSpaceWrap = v end
function FontString:SetShadowColor() end
function FontString:SetShadowOffset() end
function FontString:SetSpacing() end
function FontString:SetTextHeight(h)
    local s = State(self)
    s.font = s.font or {}
    s.font.size = h
    Touch()
end

-- ---------------------------------------------------------------- Frame
local Frame = Class("Frame", "Region")

local function AddRegion(self, kind, name, layer, inherits)
    local s = State(self)
    local obj, rs = New(kind, name, self)
    rs.layer = layer
    s.regions[#s.regions + 1] = obj
    if kind == "FontString" and inherits then
        local f = type(inherits) == "string" and rawget(_G, inherits) or inherits
        if not (f and S[f] and S[f].type == "Font") then
            error("CreateFontString: unknown font template '" .. tostring(inherits) .. "'", 3)
        end
        ApplyFontObject(rs, f)
    elseif kind == "Texture" and inherits then
        error("CreateTexture: texture templates are not supported by the harness ('" .. tostring(inherits) .. "')", 3)
    end
    Touch()
    return obj
end
function Frame:CreateTexture(name, layer, inherits) return AddRegion(self, "Texture", name, layer, inherits) end
function Frame:CreateFontString(name, layer, inherits) return AddRegion(self, "FontString", name, layer, inherits) end
function Frame:GetRegions() return unpack(State(self).regions) end
function Frame:GetChildren() return unpack(State(self).children) end
function Frame:GetNumChildren() return #State(self).children end
function Frame:GetNumRegions() return #State(self).regions end

function Frame:SetScript(name, fn)
    local s = State(self)
    if not HasScriptName(s, name) then
        error(s.type .. " " .. H.Describe(self) .. " doesn't have a \"" .. tostring(name) .. "\" script", 2)
    end
    if fn ~= nil and type(fn) ~= "function" then error("SetScript: function or nil expected", 2) end
    s.scripts[name] = fn
    if name == "OnSizeChanged" then s.lastSize = { Width(self, s), Height(self, s) } end
end
function Frame:GetScript(name)
    local s = State(self)
    if not HasScriptName(s, name) then
        error(s.type .. " " .. H.Describe(self) .. " doesn't have a \"" .. tostring(name) .. "\" script", 2)
    end
    return s.scripts[name]
end
function Frame:HasScript(name) return HasScriptName(State(self), name) and 1 or nil end
function Frame:HookScript(name, fn)
    local s = State(self)
    if not HasScriptName(s, name) then
        error(s.type .. " " .. H.Describe(self) .. " doesn't have a \"" .. tostring(name) .. "\" script", 2)
    end
    local old = s.scripts[name]
    if old then
        s.scripts[name] = function(...) old(...) return fn(...) end
    else
        s.scripts[name] = fn
    end
    if name == "OnSizeChanged" then s.lastSize = { Width(self, s), Height(self, s) } end
end

function Frame:RegisterEvent(event)
    local s = State(self)
    if type(event) ~= "string" then error("RegisterEvent: event name expected", 2) end
    if not H.KNOWN_EVENTS[event] then
        H.Warn("RegisterEvent: '" .. event .. "' is not a known 3.3.5a event (" .. H.Describe(self) .. ")")
    end
    s.events = s.events or {}
    if s.events[event] then return 1 end
    s.events[event] = true
    local list = eventFrames[event]
    if not list then list = {} eventFrames[event] = list end
    list[#list + 1] = self
    return 1
end
function Frame:UnregisterEvent(event)
    local s = State(self)
    if not (s.events and s.events[event]) then return end
    s.events[event] = nil
    local list = eventFrames[event]
    for i = #list, 1, -1 do if list[i] == self then table.remove(list, i) end end
end
function Frame:UnregisterAllEvents()
    local s = State(self)
    for e in pairs(s.events or {}) do self:UnregisterEvent(e) end
    for i = #allEventFrames, 1, -1 do if allEventFrames[i] == self then table.remove(allEventFrames, i) end end
end
function Frame:RegisterAllEvents()
    allEventFrames[#allEventFrames + 1] = self
end
function Frame:IsEventRegistered(event)
    local s = State(self)
    return (s.events and s.events[event]) and 1 or nil
end

-- dispatch an event to every frame registered for it (hidden frames too, as in the game)
function H.DispatchEvent(event, ...)
    local list = {}
    for _, f in ipairs(eventFrames[event] or {}) do list[#list + 1] = f end
    for _, f in ipairs(allEventFrames) do list[#list + 1] = f end
    for _, f in ipairs(list) do
        CallScript(f, "OnEvent", event, ...)
    end
    return #list
end

local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
H.STRATA = STRATA
function Frame:SetFrameStrata(strata)
    if not STRATA[strata] then error("SetFrameStrata: invalid strata '" .. tostring(strata) .. "'", 2) end
    State(self).strata = strata
end
function Frame:GetFrameStrata()
    local s = State(self)
    while s do
        if s.strata then return s.strata end
        s = s.parent and S[s.parent]
    end
    return "MEDIUM"
end
function Frame:SetFrameLevel(l) State(self).level = tonumber(l) or 0 end
function Frame:GetFrameLevel() return State(self).level or 0 end
function Frame:SetToplevel(v) State(self).toplevel = v and true or false end
function Frame:IsToplevel() return State(self).toplevel and 1 or nil end
function Frame:Raise() local s = State(self) s.raised = (H.raiseCount or 0) + 1 H.raiseCount = s.raised end
function Frame:Lower() State(self).raised = nil end
function Frame:SetClampedToScreen(v) State(self).clamped = v and true or false Touch() end
function Frame:IsClampedToScreen() return State(self).clamped and 1 or nil end
function Frame:SetClampRectInsets() end
function Frame:SetMovable(v) State(self).movable = v and true or false end
function Frame:IsMovable() return State(self).movable and 1 or nil end
function Frame:SetResizable(v) State(self).resizable = v and true or false end
function Frame:IsResizable() return State(self).resizable and 1 or nil end
function Frame:SetMinResize(w, h) State(self).minResize = { w, h } end
function Frame:GetMinResize() local m = State(self).minResize if m then return m[1], m[2] end return 0, 0 end
function Frame:SetMaxResize(w, h) State(self).maxResize = { w, h } end
function Frame:GetMaxResize() local m = State(self).maxResize if m then return m[1], m[2] end return 0, 0 end
function Frame:SetUserPlaced(v) State(self).userPlaced = v and true or false end
function Frame:IsUserPlaced() return State(self).userPlaced and 1 or nil end
function Frame:EnableMouse(v) State(self).mouse = v and true or false end
function Frame:IsMouseEnabled() return State(self).mouse and 1 or nil end
function Frame:EnableMouseWheel(v) State(self).wheel = v and true or false end
function Frame:IsMouseWheelEnabled() return State(self).wheel and 1 or nil end
function Frame:EnableKeyboard(v) State(self).keyboard = v and true or false end
function Frame:IsKeyboardEnabled() return State(self).keyboard and 1 or nil end
function Frame:SetHitRectInsets(l, r, t, b) State(self).insets = { l or 0, r or 0, t or 0, b or 0 } end
function Frame:GetHitRectInsets()
    local i = State(self).insets or { 0, 0, 0, 0 }
    return i[1], i[2], i[3], i[4]
end
function Frame:RegisterForDrag(...)
    local s = State(self)
    s.drag = {}
    for i = 1, select("#", ...) do s.drag[select(i, ...)] = true end
end
function Frame:SetScale(v) State(self).scale = tonumber(v) or 1 end
function Frame:GetScale() return State(self).scale end
function Frame:GetEffectiveScale()
    local s, sc = State(self), 1
    while s do
        sc = sc * (s.scale or 1)
        s = s.parent and S[s.parent]
    end
    return sc * (H.config.uiScale or 1)
end
function Frame:SetID(id) State(self).id = id end
function Frame:GetID() return State(self).id or 0 end
function Frame:SetAttribute(k, v)
    local s = State(self)
    s.attributes = s.attributes or {}
    s.attributes[k] = v
    CallScript(self, "OnAttributeChanged", k, v)
end
function Frame:GetAttribute(k) local a = State(self).attributes return a and a[k] end
function Frame:IsMouseOver()
    local l, b, r, t = Rect(self)
    if not l then return nil end
    local x, y = H.cursor.x, H.cursor.y
    return (x >= l and x <= r and y >= b and y <= t) and 1 or nil
end
function Frame:SetBackdrop(t)
    local s = State(self)
    if t ~= nil and type(t) ~= "table" then error("SetBackdrop: table or nil expected", 2) end
    s.backdrop = t
    if not t then s.backdropColor, s.backdropBorderColor = nil, nil end
end
function Frame:GetBackdrop() return State(self).backdrop end
function Frame:SetBackdropColor(r, g, b, a) State(self).backdropColor = { r, g, b, a or 1 } end
function Frame:GetBackdropColor() local c = State(self).backdropColor if c then return unpack(c) end end
function Frame:SetBackdropBorderColor(r, g, b, a) State(self).backdropBorderColor = { r, g, b, a or 1 } end
function Frame:GetBackdropBorderColor() local c = State(self).backdropBorderColor if c then return unpack(c) end end

-- moving and sizing: the harness's drag helper applies the cursor's movement (H.Drag)
function Frame:StartMoving()
    local s = State(self)
    if not s.movable then error("Frame:StartMoving(): " .. H.Describe(self) .. " is not movable", 2) end
    local l, _, _, t = Rect(self)
    H.moving = { frame = self, l = l or 0, t = t or 0, cx = H.cursor.x, cy = H.cursor.y }
end
function Frame:StartSizing(point)
    local s = State(self)
    if not s.resizable then error("Frame:StartSizing(): " .. H.Describe(self) .. " is not resizable", 2) end
    local l, b, r, t = Rect(self)
    H.sizing = {
        frame = self, point = point or "BOTTOMRIGHT", l = l or 0, b = b or 0, r = r or 0, t = t or 0,
        w = (r or 0) - (l or 0), h = (t or 0) - (b or 0), cx = H.cursor.x, cy = H.cursor.y,
    }
end
function Frame:StopMovingOrSizing()
    if H.moving and H.moving.frame == self then H.moving = nil end
    if H.sizing and H.sizing.frame == self then H.sizing = nil end
end

-- ---------------------------------------------------------------- Button
local Button = Class("Button", "Frame")
function Button:RegisterForClicks(...)
    local s = State(self)
    s.clicks = {}
    for i = 1, select("#", ...) do s.clicks[select(i, ...)] = true end
end
function Button:Enable()
    local s = State(self)
    if s.disabled then
        s.disabled = false
        if s.fontString and s.normalFont then ApplyFontObject(S[s.fontString], s.normalFont) end
        CallScript(self, "OnEnable")
    end
end
function Button:Disable()
    local s = State(self)
    if not s.disabled then
        s.disabled = true
        if s.fontString and s.disabledFont then ApplyFontObject(S[s.fontString], s.disabledFont) end
        CallScript(self, "OnDisable")
    end
end
function Button:SetEnabled(v) if v then self:Enable() else self:Disable() end end
function Button:IsEnabled() return (not State(self).disabled) and 1 or nil end
local function ButtonTexture(self, key, tex, layer)
    local s = State(self)
    if tex == nil then s[key] = nil return end
    if type(tex) == "string" then
        local t = s[key]
        if not t then
            t = self:CreateTexture(nil, layer)
            t:SetAllPoints(self)
            s[key] = t
        end
        t:SetTexture(tex)
    else
        s[key] = tex
    end
end
function Button:SetNormalTexture(t) ButtonTexture(self, "normalTex", t, "ARTWORK") end
function Button:GetNormalTexture() return State(self).normalTex end
function Button:SetPushedTexture(t) ButtonTexture(self, "pushedTex", t, "ARTWORK") end
function Button:GetPushedTexture() return State(self).pushedTex end
function Button:SetDisabledTexture(t) ButtonTexture(self, "disabledTex", t, "ARTWORK") end
function Button:GetDisabledTexture() return State(self).disabledTex end
function Button:SetHighlightTexture(t, blend)
    ButtonTexture(self, "highlightTex", t, "HIGHLIGHT")
    local tex = State(self).highlightTex
    if tex and blend then tex:SetBlendMode(blend) end
end
function Button:GetHighlightTexture() return State(self).highlightTex end
function Button:LockHighlight() State(self).highlightLocked = true end
function Button:UnlockHighlight() State(self).highlightLocked = false end
function Button:SetButtonState(st, lock) State(self).buttonState = st end
function Button:GetButtonState() return State(self).buttonState or "NORMAL" end
function Button:SetFontString(fs) State(self).fontString = fs end
function Button:GetFontString() return State(self).fontString end
local function ButtonFont(self, key, f)
    if type(f) == "string" then f = rawget(_G, f) end
    local s = State(self)
    s[key] = f
    if key == "normalFont" and s.fontString then ApplyFontObject(S[s.fontString], f) end
end
function Button:SetNormalFontObject(f) ButtonFont(self, "normalFont", f) end
function Button:SetHighlightFontObject(f) ButtonFont(self, "highlightFont", f) end
function Button:SetDisabledFontObject(f) ButtonFont(self, "disabledFont", f) end
function Button:GetNormalFontObject() return State(self).normalFont end
function Button:SetText(t)
    local s = State(self)
    if not s.fontString then
        local fs = self:CreateFontString(nil, "OVERLAY")
        fs:SetPoint("CENTER", self, "CENTER", 0, 0)
        ApplyFontObject(S[fs], s.normalFont or rawget(_G, "GameFontNormal"))
        s.fontString = fs
    end
    s.fontString:SetText(t)
end
function Button:SetFormattedText(fmt, ...) self:SetText(string.format(fmt, ...)) end
function Button:GetText()
    local fs = State(self).fontString
    return fs and fs:GetText() or nil
end
function Button:GetTextWidth()
    local fs = State(self).fontString
    return fs and fs:GetStringWidth() or 0
end
function Button:GetTextHeight()
    local fs = State(self).fontString
    return fs and fs:GetHeight() or 0
end
-- a click from code (Button:Click): no checks, as in the game
function Button:Click(button, down)
    local s = State(self)
    button = button or "LeftButton"
    if s.disabled then return end
    if s.type == "CheckButton" then s.checked = not s.checked end
    CallScript(self, "PreClick", button, down)
    CallScript(self, "OnClick", button, down)
    CallScript(self, "PostClick", button, down)
end

-- ---------------------------------------------------------------- CheckButton
local CheckButton = Class("CheckButton", "Button")
function CheckButton:SetChecked(v) State(self).checked = (v and v ~= 0) and true or false end
function CheckButton:GetChecked() return State(self).checked and 1 or nil end
function CheckButton:SetCheckedTexture(t) ButtonTexture(self, "checkedTex", t, "ARTWORK") end
function CheckButton:GetCheckedTexture() return State(self).checkedTex end
function CheckButton:SetDisabledCheckedTexture(t) ButtonTexture(self, "disabledCheckedTex", t, "ARTWORK") end

-- ---------------------------------------------------------------- EditBox
local EditBox = Class("EditBox", "Frame")
function EditBox:SetText(t, userInput)
    local s = State(self)
    t = t == nil and "" or tostring(t)
    if s.maxLetters and s.maxLetters > 0 and #t > s.maxLetters then t = t:sub(1, s.maxLetters) end
    local old = s.text or ""
    s.text = t
    s.cursor = #t
    Touch()
    if old ~= t then CallScript(self, "OnTextChanged", userInput and true or false) end
    CallScript(self, "OnTextSet")
end
function EditBox:GetText() return State(self).text or "" end
function EditBox:Insert(t)
    local s = State(self)
    self:SetText((s.text or "") .. tostring(t), true)
end
function EditBox:GetNumLetters() return #(State(self).text or "") end
function EditBox:SetMaxLetters(n) State(self).maxLetters = n end
function EditBox:GetMaxLetters() return State(self).maxLetters or 0 end
function EditBox:SetNumeric(v) State(self).numeric = v end
function EditBox:IsNumeric() return State(self).numeric and 1 or nil end
function EditBox:GetNumber() return tonumber(State(self).text or "") or 0 end
function EditBox:SetNumber(n) self:SetText(tostring(n)) end
function EditBox:SetAutoFocus(v) State(self).autoFocus = v and true or false end
function EditBox:IsAutoFocus() return State(self).autoFocus and 1 or nil end
function EditBox:SetMultiLine(v) State(self).multiLine = v end
function EditBox:IsMultiLine() return State(self).multiLine and 1 or nil end
function EditBox:SetFocus()
    if H.focus == self then return end
    local old = H.focus
    H.focus = self
    if old then CallScript(old, "OnEditFocusLost") end
    CallScript(self, "OnEditFocusGained")
end
function EditBox:ClearFocus()
    if H.focus ~= self then return end
    H.focus = nil
    CallScript(self, "OnEditFocusLost")
end
function EditBox:HasFocus() return (H.focus == self) and 1 or nil end
function EditBox:SetTextInsets(...) State(self).textInsets = { ... } end
function EditBox:GetTextInsets() return unpack(State(self).textInsets or { 0, 0, 0, 0 }) end
function EditBox:HighlightText() end
function EditBox:SetCursorPosition(p) State(self).cursor = p end
function EditBox:GetCursorPosition() return State(self).cursor or 0 end
function EditBox:AddHistoryLine() end
function EditBox:SetHistoryLines() end
function EditBox:SetFontObject(f)
    if type(f) == "string" then f = rawget(_G, f) end
    ApplyFontObject(State(self), f)
end
function EditBox:GetFontObject() return State(self).fontObject end
function EditBox:SetFont(path, size, flags) State(self).font = { path = path, size = size, flags = flags } return 1 end
function EditBox:GetFont() local f = State(self).font if f then return f.path, f.size, f.flags end end
function EditBox:SetTextColor(r, g, b, a) State(self).color = { r, g, b, a or 1 } end
function EditBox:SetJustifyH(j) State(self).justifyH = j end
function EditBox:SetJustifyV(j) State(self).justifyV = j end
function EditBox:SetShadowColor() end
function EditBox:SetShadowOffset() end
function EditBox:SetBlinkSpeed() end

-- ---------------------------------------------------------------- ScrollFrame
local ScrollFrame = Class("ScrollFrame", "Frame")
function ScrollFrame:SetScrollChild(child)
    local s = State(self)
    if s.scrollChild and S[s.scrollChild] then S[s.scrollChild].scrollParent = nil end
    s.scrollChild = child
    if child then
        local cs = S[child]
        if not cs then error("SetScrollChild: not a frame", 2) end
        cs.scrollParent = self
        if cs.parent ~= self then child:SetParent(self) end
    end
    Touch()
    H.MarkScrollRange(self)
end
function ScrollFrame:GetScrollChild() return State(self).scrollChild end
function ScrollFrame:SetVerticalScroll(v)
    local s = State(self)
    v = tonumber(v) or 0
    if s.vscroll == v then return end
    s.vscroll = v
    Touch()
    CallScript(self, "OnVerticalScroll", v)
end
function ScrollFrame:GetVerticalScroll() return State(self).vscroll or 0 end
function ScrollFrame:SetHorizontalScroll(v)
    local s = State(self)
    v = tonumber(v) or 0
    if s.hscroll == v then return end
    s.hscroll = v
    Touch()
    CallScript(self, "OnHorizontalScroll", v)
end
function ScrollFrame:GetHorizontalScroll() return State(self).hscroll or 0 end
local function Ranges(self)
    local s = S[self]
    local c = s.scrollChild
    if not c then return 0, 0 end
    local cw, ch = Width(c, S[c]), Height(c, S[c])
    local w, h = Width(self, s), Height(self, s)
    return max(0, cw - w), max(0, ch - h)
end
function ScrollFrame:GetVerticalScrollRange() local _, y = Ranges(self) return y end
function ScrollFrame:GetHorizontalScrollRange() local x = Ranges(self) return x end
function ScrollFrame:UpdateScrollChildRect()
    local s = State(self)
    local x, y = Ranges(self)
    s.lastRange = { x, y }
    s.rangeDirty = nil
    CallScript(self, "OnScrollRangeChanged", x, y)
end

-- ---------------------------------------------------------------- Slider and StatusBar
local function ValueWidget(name)
    local m = Class(name, "Frame")
    function m:SetMinMaxValues(lo, hi)
        local s = State(self)
        lo, hi = tonumber(lo) or 0, tonumber(hi) or 0
        s.min, s.max = lo, hi
        CallScript(self, "OnMinMaxChanged", lo, hi)
        local v = s.value or 0
        if v < lo then self:SetValue(lo) elseif v > hi then self:SetValue(hi) end
    end
    function m:GetMinMaxValues() local s = State(self) return s.min or 0, s.max or 0 end
    function m:SetValue(v)
        local s = State(self)
        v = tonumber(v)
        if not v then error(name .. ":SetValue(): number expected", 2) end
        local lo, hi = s.min or 0, s.max or 0
        if v < lo then v = lo end
        if v > hi then v = hi end
        if s.value == v then return end
        s.value = v
        Touch()
        CallScript(self, "OnValueChanged", v)
    end
    function m:GetValue() return State(self).value or 0 end
    function m:SetOrientation(o) State(self).orientation = o end
    function m:GetOrientation() return State(self).orientation or "HORIZONTAL" end
    return m
end
local Slider = ValueWidget("Slider")
function Slider:SetValueStep(v) State(self).step = v end
function Slider:GetValueStep() return State(self).step or 0 end
function Slider:SetThumbTexture(t)
    local s = State(self)
    if type(t) == "string" then
        local tex = s.thumb or self:CreateTexture(nil, "OVERLAY")
        tex:SetTexture(t)
        s.thumb = tex
    else
        s.thumb = t
    end
end
function Slider:GetThumbTexture() return State(self).thumb end
function Slider:Enable() State(self).disabled = false end
function Slider:Disable() State(self).disabled = true end
function Slider:IsEnabled() return (not State(self).disabled) and 1 or nil end

local StatusBar = ValueWidget("StatusBar")
function StatusBar:SetStatusBarTexture(t)
    local s = State(self)
    if type(t) == "string" then
        local tex = s.barTex or self:CreateTexture(nil, "ARTWORK")
        tex:SetTexture(t)
        s.barTex = tex
    else
        s.barTex = t
    end
end
function StatusBar:GetStatusBarTexture() return State(self).barTex end
function StatusBar:SetStatusBarColor(r, g, b, a) State(self).barColor = { r, g, b, a or 1 } end
function StatusBar:GetStatusBarColor() local c = State(self).barColor if c then return unpack(c) end end

-- ---------------------------------------------------------------- GameTooltip
local Tooltip = Class("GameTooltip", "Frame")
local function TooltipLine(self, i, side)
    local s = S[self]
    if not s.name then return nil end
    local key = s.name .. "Text" .. side .. i
    local fs = rawget(_G, key)
    if not fs then
        fs = self:CreateFontString(key, "ARTWORK", side == "Left" and "GameTooltipText" or "GameTooltipText")
    end
    return fs
end
local function AddTooltipLine(self, left, right, lc, rc, wrap)
    local s = State(self)
    s.lines = s.lines or {}
    local line = { left = left, right = right, color = lc, rightColor = rc, wrap = wrap }
    s.lines[#s.lines + 1] = line
    local n = #s.lines
    local fl = TooltipLine(self, n, "Left")
    if fl then fl:SetText(left) fl:SetTextColor(lc[1], lc[2], lc[3]) fl:Show() end
    local fr = TooltipLine(self, n, "Right")
    if fr then
        if right then fr:SetText(right) fr:SetTextColor(rc[1], rc[2], rc[3]) fr:Show() else fr:SetText("") fr:Hide() end
    end
end
function Tooltip:SetOwner(owner, anchor, x, y)
    local s = State(self)
    if not S[owner] then error("GameTooltip:SetOwner(): owner is not a frame", 2) end
    self:Hide()
    s.owner, s.anchor = owner, anchor or "ANCHOR_LEFT"
    self:ClearLines()
end
function Tooltip:GetOwner() return State(self).owner end
function Tooltip:IsOwned(f) return (State(self).owner == f and f ~= nil) and 1 or nil end
function Tooltip:SetAnchorType(a) State(self).anchor = a end
function Tooltip:GetAnchorType() return State(self).anchor end
function Tooltip:ClearLines()
    local s = State(self)
    local n = s.lines and #s.lines or 0
    s.lines = {}
    if s.name then
        for i = 1, n do
            for _, side in ipairs({ "Left", "Right" }) do
                local fs = rawget(_G, s.name .. "Text" .. side .. i)
                if fs then fs:SetText("") fs:Hide() end
            end
        end
    end
    CallScript(self, "OnTooltipCleared")
end
function Tooltip:AddLine(text, r, g, b, wrap)
    AddTooltipLine(self, text == nil and "" or tostring(text), nil, { r or 1, g or 0.82, b or 0 }, nil, wrap)
end
function Tooltip:AddDoubleLine(l, rt, lr, lg, lb, rr, rg, rb)
    AddTooltipLine(self, l == nil and "" or tostring(l), rt == nil and "" or tostring(rt),
        { lr or 1, lg or 0.82, lb or 0 }, { rr or 1, rg or 0.82, rb or 0 })
end
function Tooltip:SetText(text, r, g, b, a, wrap)
    self:ClearLines()
    AddTooltipLine(self, text == nil and "" or tostring(text), nil, { r or 1, g or 0.82, b or 0 }, nil, wrap)
end
function Tooltip:NumLines() local s = State(self) return s.lines and #s.lines or 0 end
function Tooltip:AddTexture() end
function Tooltip:SetMinimumWidth() end
function Tooltip:SetPadding() end
function Tooltip:FadeOut() self:Hide() end
function Tooltip:SetHyperlink(link)
    local s = State(self)
    s.hyperlink = link
    local kind, id = tostring(link):match("^(%a+):(%-?%d+)")
    if not kind then kind, id = tostring(link):match("|H(%a+):(%-?%d+)") end
    if kind == "item" then
        local name = GetItemInfo(tonumber(id))
        self:ClearLines()
        AddTooltipLine(self, name or ("Retrieving item information"), nil, { 1, 1, 1 }, nil)
        CallScript(self, "OnTooltipSetItem")
    else
        self:ClearLines()
        AddTooltipLine(self, tostring(link), nil, { 1, 1, 1 }, nil)
    end
end
function Tooltip:GetItem()
    local s = State(self)
    local id = s.hyperlink and tostring(s.hyperlink):match("item:(%d+)")
    if not id then return nil end
    local name, link = GetItemInfo(tonumber(id))
    return name, link
end
function Tooltip:Hide()
    local s = State(self)
    SetShown(self, false)
    s.owner = nil
end
-- the lines of a tooltip as { left =, right =, color = } (tests)
function H.TooltipLines(tt)
    local s = S[tt or rawget(_G, "GameTooltip")]
    return s.lines or {}
end

-- ---------------------------------------------------------------- CreateFrame
local FRAME_TYPES = {
    Frame = true, Button = true, CheckButton = true, EditBox = true, ScrollFrame = true,
    Slider = true, StatusBar = true, GameTooltip = true,
}
local MOUSE_BY_DEFAULT = { Button = true, CheckButton = true, EditBox = true, Slider = true }

function H.CreateFrame(ftype, name, parent, template, noTemplate)
    if type(ftype) ~= "string" then error("CreateFrame: frame type expected", 2) end
    local t = ftype
    for k in pairs(FRAME_TYPES) do if k:lower() == ftype:lower() then t = k end end
    if not FRAME_TYPES[t] then error("CreateFrame: unknown or unsupported frame type '" .. ftype .. "'", 2) end
    if type(parent) == "string" then parent = rawget(_G, parent) end
    if parent ~= nil and not S[parent] then error("CreateFrame: parent is not a frame", 2) end
    local obj, s = New(t, name, parent)
    s.isFrame = true
    if parent then
        local ps = S[parent]
        local list = ps.children
        list[#list + 1] = obj
        s.level = (ps.level or 0) + 1
    else
        s.level = 0
    end
    if MOUSE_BY_DEFAULT[t] then s.mouse = true end
    if t == "Button" or t == "CheckButton" then s.clicks = { LeftButtonUp = true } end
    if t == "GameTooltip" then s.shown = false end
    allFrames[#allFrames + 1] = obj
    Touch()
    if template and not noTemplate then H.ApplyTemplates(obj, template) end
    return obj
end

-- ---------------------------------------------------------------- deferred layout events
local scrollDirty = {}
function H.MarkScrollRange(sf)
    scrollDirty[sf] = true
end
-- a size or anchor change: scroll frames whose child or own size it may change get their range
-- checked at the next flush
function H.LayoutChanged(obj)
    local s = S[obj]
    if s.scrollParent then scrollDirty[s.scrollParent] = true end
    if s.type == "ScrollFrame" then scrollDirty[obj] = true end
    H.sizeDirty = true
end

function H.Flush()
    for _ = 1, 20 do
        local fired = false
        -- OnSizeChanged of frames whose size changed
        if H.sizeDirty then
            H.sizeDirty = false
            for _, f in ipairs(allFrames) do
                local s = S[f]
                if s.scripts.OnSizeChanged and s.lastSize then
                    local w, h = Width(f, s), Height(f, s)
                    if w ~= s.lastSize[1] or h ~= s.lastSize[2] then
                        s.lastSize = { w, h }
                        CallScript(f, "OnSizeChanged", w, h)
                        fired = true
                    end
                end
            end
        end
        -- OnScrollRangeChanged of scroll frames whose range changed (all of them are checked: a
        -- range also follows anchors far up the parent chain)
        local list = {}
        for _, f in ipairs(allFrames) do
            if S[f].type == "ScrollFrame" and S[f].scrollChild then list[#list + 1] = f end
        end
        for _, sf in ipairs(list) do
            local s = S[sf]
            local x, y = Ranges(sf)
            local last = s.lastRange
            if not last or last[1] ~= x or last[2] ~= y then
                s.lastRange = { x, y }
                CallScript(sf, "OnScrollRangeChanged", x, y)
                fired = true
            end
        end
        scrollDirty = {}
        if not fired and not H.sizeDirty then return end
    end
    H.ReportError("H.Flush: layout events did not settle after 20 rounds (OnSizeChanged/OnScrollRangeChanged loop?)")
end

-- ---------------------------------------------------------------- hit testing
-- the hit rectangle of a frame (its rectangle minus its hit rect insets)
function H.HitRect(f)
    local l, b, r, t = Rect(f)
    if not l then return nil end
    local i = S[f].insets
    if i then l, r, t, b = l + i[1], r - i[2], t - i[3], b + i[4] end
    if r <= l or t <= b then return nil end
    return l, b, r, t
end

-- the part of a region the player can see: its rectangle clipped by every scroll frame above it
-- and by the screen (nil when nothing of it is visible)
function H.VisibleRect(obj, useHitRect)
    local l, b, r, t
    if useHitRect then l, b, r, t = H.HitRect(obj) else l, b, r, t = Rect(obj) end
    if not l then return nil end
    local s = S[obj]
    local p = s.parent
    while p do
        local ps = S[p]
        if ps.type == "ScrollFrame" then
            local pl, pb, pr, pt = Rect(p)
            if not pl then return nil end
            l, b, r, t = max(l, pl), max(b, pb), min(r, pr), min(t, pt)
        end
        p = ps.parent
    end
    l, b, r, t = max(l, 0), max(b, 0), min(r, H.screen.w), min(t, H.screen.h)
    if r - l < 0.5 or t - b < 0.5 then return nil end
    return l, b, r, t
end

local function Above(a, b)
    local sa, sb = S[a], S[b]
    local fa, fb = STRATA[a:GetFrameStrata()], STRATA[b:GetFrameStrata()]
    if fa ~= fb then return fa > fb end
    local la, lb = sa.level or 0, sb.level or 0
    if la ~= lb then return la > lb end
    return sa.seq > sb.seq
end

-- the topmost visible frame under (x, y) that takes the mouse ("mouse") or the mouse wheel ("wheel")
function H.FrameAt(x, y, what)
    what = what or "mouse"
    local best
    for _, f in ipairs(allFrames) do
        local s = S[f]
        if (what == "wheel" and s.wheel) or (what == "mouse" and s.mouse) then
            if IsVisible(f) then
                local l, b, r, t = H.HitRect(f)
                if l and x >= l and x < r and y > b and y <= t then
                    if not best or Above(f, best) then best = f end
                end
            end
        end
    end
    return best
end
