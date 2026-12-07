-- UI/ListPanel.lua: the left panel. Search box, category and section dropdowns, faction and sort
-- dropdowns, filters, progress bar and the quest list.
local _, ns = ...

local List = {}
ns.List = List

local ROW_H = 16
local MENU_ROW_H = 16
local MENU_ROWS = 18
local PANEL_W = 230
local LIST_TOP = 172
local SCROLLBAR_W = 24
local ROW_W = PANEL_W - SCROLLBAR_W
local LEVEL_W = 40 -- the level column in front of section names

local DARK_BACKDROP = {
    bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local panel
local rows = {}       -- row buttons
local data = {}       -- rows of the current list
local stepCache = {}  -- [filterKey][questID] = { step, steps }
local countCache = {} -- [cat][key][side] = quests of a section on that side (search's section rows)
local lowerNames, nameOrder -- the search's index: [questID] = lower-case name; all IDs by name

local NODATA_COLOR = { 0.5, 0.5, 0.5 }
local SORT_NAMES = { aq = "AtlasQuest order", name = "Name", level = "Level" }
local SORT_SHORT = { aq = "AtlasQuest", name = "Name", level = "Level" } -- (the button is narrow)
local CAT_ORDER = {}
for i, c in ipairs(ns.CATEGORIES) do CAT_ORDER[c.key] = i end
local EMPTY = {}

local function CurrentCat()
    local sec = ns.state.section
    return sec and sec.cat
end

-- the name of a sort mode: "aq" is AtlasQuest's order in the instances, the data's chain order
-- ("Default") everywhere else
local function SortName(mode, short)
    if mode == "aq" and CurrentCat() ~= "instance" then return "Default" end
    return (short and SORT_SHORT or SORT_NAMES)[mode] or mode
end

-- ---------------------------------------------------------------- helpers
local function SideKey(side) return side == "H" and "h" or "a" end

local function Label(inst, side, slot, title)
    if ns.AtlasQuestLoaded() then
        local t = ns.AQText(inst.aq, slot, side)
        if t then return t end
    end
    return slot .. ". " .. title
end

-- the level range of an instance, coloured by the player's level against its top
local function LevelText(inst)
    if not inst.lr then return "" end
    local hi = tonumber(inst.lr:match("(%d+)%+?$")) or tonumber(inst.lr:match("^(%d+)"))
    local r, g, b = ns.DifficultyColor(hi)
    return ns.ColorCode(r, g, b) .. inst.lr .. "|r"
end
List.LevelText = LevelText

function List.ClearCache()
    stepCache = {}
end

-- the data loaded (or was swapped): the indexes start afresh
function List.DataChanged()
    stepCache, countCache = {}, {}
    lowerNames, nameOrder = nil, nil
end

-- the search's index, built once: lower-case names, and every quest ID in the order of its name
local function SearchIndex()
    if not nameOrder then
        lowerNames, nameOrder = {}, {}
        for id, q in pairs(ns.quests) do
            if q.n then
                lowerNames[id] = string.lower(q.n)
                nameOrder[#nameOrder + 1] = id
            end
        end
        local L = lowerNames
        table.sort(nameOrder, function(a, b)
            local na, nb = L[a], L[b]
            if na ~= nb then return na < nb end
            return a < b
        end)
    end
    return lowerNames, nameOrder
end

-- step and number of steps of a quest under the current filters (cached)
function List.Steps(id)
    local key = ns.FilterKey()
    local c = stepCache[key]
    if not c then c = {} stepCache[key] = c end
    local v = c[id]
    if v == nil then
        local step, steps = ns.Chain.Steps(id, ns.ChainOpts())
        v = step and { step, steps } or false
        c[id] = v
    end
    if not v then return nil end
    return v[1], v[2]
end

-- is a search on? (its text without the spaces around it)
function List.Searching()
    return ((ns.state.search or ""):match("^%s*(.-)%s*$")) ~= ""
end

local function Matches(text, needle)
    return type(text) == "string" and string.find(string.lower(text), needle, 1, true) ~= nil
end

-- is a quest's row shown? ("Hide completed")
local function RowShown(id)
    if not id then return true end
    if ns.db.hideCompleted and ns.completed[id] then return false end
    return true
end

-- the lowest and highest level of an instance's range ("16-22", "80+", "70"); 999 without one
local function LevelBounds(inst)
    local lr = inst.lr or ""
    local lo, hi = lr:match("^(%d+)%-(%d+)$")
    if lo then return tonumber(lo), tonumber(hi) end
    local one = tonumber(lr:match("^(%d+)"))
    if one then return one, one end
    return 999, 999
end
List.LevelBounds = LevelBounds

-- the instances in the order of the sort mode: by expansion and kind (dungeons, raids,
-- battlegrounds), then by name, or by level ("level": the range's lowest level, then its highest)
local KIND_ORDER = { dungeon = 1, raid = 2, battleground = 3 }
function List.InstanceOrder()
    local order = {}
    for i in ipairs(ns.instances) do order[#order + 1] = i end
    if ns.db.sort == "level" then
        table.sort(order, function(a, b)
            local A, B = ns.instances[a], ns.instances[b]
            if A.exp ~= B.exp then return A.exp < B.exp end
            local ka, kb = KIND_ORDER[A.kind] or 9, KIND_ORDER[B.kind] or 9
            if ka ~= kb then return ka < kb end
            local la, ha = LevelBounds(A)
            local lb, hb = LevelBounds(B)
            if la ~= lb then return la < lb end
            if ha ~= hb then return ha < hb end
            return a < b -- (the data's order: by name)
        end)
    end
    return order
end

-- quest rows by name or level; section rows (a search's section matches) stay first, by category,
-- the instances in the order of List.InstanceOrder
local function SortRows(out)
    local mode = ns.db.sort
    local secs, quests = {}, {}
    for _, r in ipairs(out) do
        if r.sectionRow then secs[#secs + 1] = r else quests[#quests + 1] = r end
    end
    if #secs > 1 then
        local pos = {}
        for k, i in ipairs(List.InstanceOrder()) do pos[i] = k end
        for i, r in ipairs(secs) do r.order = i end
        table.sort(secs, function(a, b)
            local ca, cb = CAT_ORDER[a.cat] or 99, CAT_ORDER[b.cat] or 99
            if ca ~= cb then return ca < cb end
            if a.cat == "instance" then return pos[a.key] < pos[b.key] end
            return a.order < b.order
        end)
    end
    if mode == "name" or mode == "level" then
        -- (the lower-case names once per row, not once per comparison: a search can list thousands)
        local lower = SearchIndex()
        local Q = ns.quests
        for i, r in ipairs(quests) do
            r.order = i
            local q = r.id and Q[r.id]
            r.lname = (q and r.title == q.n and lower[r.id]) or string.lower(r.title or "")
        end
        table.sort(quests, function(a, b)
            if mode == "level" then
                local qa, qb = a.id and Q[a.id], b.id and Q[b.id]
                local la, lb = qa and (qa.lv or qa.rl) or 999, qb and (qb.lv or qb.rl) or 999
                if la ~= lb then return la < lb end
                local ra, rb = qa and qa.rl or 999, qb and qb.rl or 999
                if ra ~= rb then return ra < rb end
            end
            local na, nb = a.lname, b.lname
            if na ~= nb then return na < nb end
            return a.order < b.order
        end)
    end
    for _, r in ipairs(quests) do secs[#secs + 1] = r end
    return secs
end

-- the quests of a section on a side (a search's section rows)
local function SectionCount(cat, key, entry, side)
    local byCat = countCache[cat]
    if not byCat then byCat = {} countCache[cat] = byCat end
    local byKey = byCat[key]
    if not byKey then byKey = {} byCat[key] = byKey end
    local n = byKey[side]
    if not n then
        n = 0
        if cat == "instance" then
            for _ in ipairs(entry[SideKey(side)] or EMPTY) do n = n + 1 end
        else
            local Q = ns.quests
            for _, id in ipairs(entry.q or EMPTY) do
                local q = Q[id]
                if q and (q.fa == nil or q.fa == side) then n = n + 1 end
            end
        end
        byKey[side] = n
    end
    return n
end
List.SectionCount = SectionCount

-- a search's section rows: the instances, zones and sections whose name matches
local function AddSectionMatches(out, needle, side)
    for i, inst in ipairs(ns.instances) do
        if Matches(inst.name, needle) then
            out[#out + 1] = {
                sectionRow = true, cat = "instance", key = i, side = side, title = inst.name, label = inst.name,
                count = SectionCount("instance", i, inst, side),
            }
        end
    end
    for _, cat in ipairs(ns.SECTION_CATS) do
        for _, e in ipairs(ns.SectionList(cat) or EMPTY) do
            local key = ns.SectionKey(cat, e)
            if key ~= nil and Matches(e.name, needle) then
                out[#out + 1] = {
                    sectionRow = true, cat = cat, key = key, side = side, title = e.name, label = e.name,
                    count = SectionCount(cat, key, e, side),
                }
            end
        end
    end
end

-- the rows of the current list: the selected section, or the search matches of all the data. A
-- search shows the sections whose name matches (a click opens the section), then every AtlasQuest
-- row of the shown side whose quest matches, then the other quests (of the shown side) whose name
-- matches. "Available now" has rows of its own, in its own order.
local function BuildData()
    local out = {}
    local st = ns.state
    local side = st.faction
    local needle = (st.search or ""):match("^%s*(.-)%s*$"):lower()
    local function Add(i, inst, s, search)
        local id = s[2]
        if not RowShown(id) then return end
        local label = Label(inst, side, s[1], s[3])
        out[#out + 1] = {
            inst = i, side = side, slot = s[1], id = id or false, title = s[3], label = label,
            display = search and (label .. " |cff888888- " .. inst.name .. "|r") or label,
        }
    end
    if needle ~= "" then
        AddSectionMatches(out, needle, side)
        local lower, order = SearchIndex()
        local find = string.find
        local listed = {}
        for i, inst in ipairs(ns.instances) do
            for _, s in ipairs(inst[SideKey(side)] or EMPTY) do
                local id = s[2]
                if id then listed[id] = true end
                local label = Label(inst, side, s[1], s[3])
                local plain = label:gsub("^%d+%.%s*", "")
                if Matches(s[3], needle) or Matches(plain, needle) or (id and lower[id] and find(lower[id], needle, 1, true)) then
                    Add(i, inst, s, true)
                end
            end
        end
        -- quests that AtlasQuest does not list on this side, by name
        local Q = ns.quests
        for _, id in ipairs(order) do
            if not listed[id] and find(lower[id], needle, 1, true) then
                local q = Q[id]
                if (q.fa == nil or q.fa == side) and RowShown(id) then
                    out[#out + 1] = {
                        side = side, id = id, title = q.n, label = q.n, chainOnly = true,
                        display = q.n .. (q.zn and (" |cff888888- " .. q.zn .. "|r") or ""),
                    }
                end
            end
        end
        return SortRows(out)
    end
    local sec = st.section
    local cat = sec and sec.cat
    if cat == "available" then
        return (ns.AvailableNow())
    elseif cat == "instance" then
        local inst = st.instance and ns.instances[st.instance]
        if inst then
            for _, s in ipairs(inst[SideKey(side)] or EMPTY) do Add(st.instance, inst, s, false) end
        end
    elseif cat then
        -- a zone or a category section: its quests of the shown side, under the filters
        local entry = ns.Section(cat, sec.key)
        local Q, seen = ns.quests, {}
        for _, id in ipairs(entry and entry.q or EMPTY) do
            local q = Q[id]
            if q and not seen[id] and ns.Counts(id, side) and RowShown(id) then
                seen[id] = true
                out[#out + 1] = { id = id, side = side, title = q.n, label = q.n, display = q.n }
            end
        end
    end
    return SortRows(out)
end

-- the same row: the same AtlasQuest slot, the same section (a search's section rows), or the same
-- quest for rows outside AtlasQuest's lists (zones, categories, "Available now", a search's quests)
local function SameRow(a, b)
    if not (a and b) then return false end
    if a.headerRow or b.headerRow then return false end
    if a.sectionRow or b.sectionRow then
        return (a.sectionRow and b.sectionRow and a.cat == b.cat and a.key == b.key) and true or false
    end
    if not (a.inst and b.inst) then return not a.inst and not b.inst and a.id == b.id end
    return a.inst == b.inst and a.side == b.side and a.slot == b.slot
end
List.SameRow = SameRow

-- the row of quest `id` in the current list (the given slot first), or nil
function List.FindRow(id, slot)
    local list = BuildData()
    local first
    for _, r in ipairs(list) do
        if r.id == id then
            if slot == nil or r.slot == slot then return r end
            first = first or r
        end
    end
    return first
end

-- ---------------------------------------------------------------- popup menu (instances, faction, sort)
local menu, catcher, menuScroll
local menuRows = {}
local menuEntries, menuPick, menuSelected, menuBuild = {}, nil, nil, nil
local menuLevels = false -- the entries have a level column

-- offset of a FauxScrollFrame after FauxScrollFrame_Update, clamped to the current item count
-- (FauxScrollFrame_Update may reset the scroll bar, and SetMinMaxValues clamps it silently)
local function ClampedOffset(scroll, count, shown)
    local offset = FauxScrollFrame_GetOffset(scroll) or 0
    local maxOffset = math.max(0, count - shown)
    if offset > maxOffset then offset = maxOffset end
    if offset < 0 then offset = 0 end
    FauxScrollFrame_SetOffset(scroll, offset)
    return offset
end

local function MenuUpdate()
    FauxScrollFrame_Update(menuScroll, #menuEntries, MENU_ROWS, MENU_ROW_H)
    local offset = ClampedOffset(menuScroll, #menuEntries, MENU_ROWS)
    for i = 1, MENU_ROWS do
        local b = menuRows[i]
        local e = menuEntries[offset + i]
        if e and i <= #menuEntries then
            b.entry = e
            b.text:ClearAllPoints()
            b.text:SetPoint("RIGHT", b, "RIGHT", -2, 0)
            if e.header then
                b.text:SetText(e.text)
                b.text:SetTextColor(1, 0.82, 0)
                b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
                b.icon:Hide()
                b.level:Hide()
                b:Disable()
                b.check:Hide()
            else
                local x = 12
                if menuLevels then
                    b.level:SetText(e.level or "")
                    b.level:Show()
                    x = x + LEVEL_W
                else
                    b.level:Hide()
                end
                if e.icon then
                    b.icon:ClearAllPoints()
                    b.icon:SetPoint("LEFT", b, "LEFT", x, 0)
                    b.icon:SetTexture(e.icon)
                    if e.coords then b.icon:SetTexCoord(e.coords[1], e.coords[2], e.coords[3], e.coords[4]) else b.icon:SetTexCoord(0, 1, 0, 1) end
                    b.icon:Show()
                    x = x + 18
                else
                    b.icon:Hide()
                end
                b.text:SetPoint("LEFT", b, "LEFT", x, 0)
                b.text:SetText(e.text)
                b.text:SetTextColor(1, 1, 1)
                b:Enable()
                local checked
                if e.checked ~= nil then checked = e.checked else checked = (e.value == menuSelected) end
                if checked then b.check:Show() else b.check:Hide() end
            end
            b:Show()
        else
            b.entry = nil
            b:Hide()
        end
    end
end

local function CreateMenu()
    local parent = ns.UI.frame
    catcher = CreateFrame("Button", nil, parent)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetAllPoints(UIParent)
    catcher:EnableMouse(true)
    catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    catcher:SetScript("OnClick", function() List.CloseMenu() end)
    catcher:Hide()

    menu = CreateFrame("Frame", "QuestsInChainsMenu", parent)
    menu:SetFrameStrata("DIALOG")
    menu:SetFrameLevel(catcher:GetFrameLevel() + 5)
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:EnableMouseWheel(true)
    menu:SetBackdrop(DARK_BACKDROP)
    menu:SetBackdropColor(0.05, 0.05, 0.05, 0.96)
    menu:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    menu:Hide()
    menu:SetScript("OnHide", function()
        catcher:Hide()
        menu.keys:ClearFocus()
    end)
    menu:SetScript("OnMouseWheel", function(self, delta)
        local bar = _G[menuScroll:GetName() .. "ScrollBar"]
        bar:SetValue(bar:GetValue() - delta * MENU_ROW_H * 3)
    end)
    -- ESC closes the menu and only the menu. The game's ESC (ToggleGameMenu) calls CloseMenus and,
    -- when that closed none of Blizzard's menus, CloseAllWindows, which would close the window as
    -- well: the post-hook on CloseMenus (see below) cannot stop that, and an entry in Blizzard's
    -- UIMenus table would taint every caller of CloseMenus. A focused edit box gets ESC before
    -- ToggleGameMenu runs, so while the menu is open an invisible edit box of its own has the
    -- keyboard focus (as with any focused edit box, key bindings wait until the menu closes). It
    -- loses the focus when the menu closes, or to another edit box (which closes the menu).
    local keys = CreateFrame("EditBox", nil, menu)
    menu.keys = keys
    keys:SetAutoFocus(false)
    keys:SetFontObject(GameFontHighlightSmall)
    keys:SetWidth(1)
    keys:SetHeight(1)
    keys:SetPoint("TOPLEFT", menu, "TOPLEFT", 0, 0)
    keys:SetAlpha(0)
    keys:EnableMouse(false)
    keys:SetScript("OnEscapePressed", function() List.CloseMenu() end)
    keys:SetScript("OnEnterPressed", function() List.CloseMenu() end)
    keys:SetScript("OnEditFocusLost", function() if menu:IsShown() then List.CloseMenu() end end)
    keys:SetScript("OnTextChanged", function(self) if self:GetText() ~= "" then self:SetText("") end end)

    menuScroll = CreateFrame("ScrollFrame", "QuestsInChainsMenuScroll", menu, "FauxScrollFrameTemplate")
    menuScroll:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4)
    menuScroll:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", -26, 4)
    menuScroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, MENU_ROW_H, MenuUpdate)
    end)
    for i = 1, MENU_ROWS do
        local b = CreateFrame("Button", nil, menu)
        b:SetHeight(MENU_ROW_H)
        b:SetPoint("TOPLEFT", menu, "TOPLEFT", 6, -4 - (i - 1) * MENU_ROW_H)
        b:SetPoint("RIGHT", menu, "RIGHT", -28, 0)
        b:SetFrameLevel(menu:GetFrameLevel() + 3)
        b:RegisterForClicks("LeftButtonUp")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetWidth(14)
        b.icon:SetHeight(14)
        b.icon:SetPoint("LEFT", b, "LEFT", 12, 0)
        b.check = b:CreateTexture(nil, "OVERLAY")
        b.check:SetWidth(10)
        b.check:SetHeight(10)
        b.check:SetPoint("LEFT", b, "LEFT", 0, 0)
        b.check:SetTexture("Interface\\Buttons\\WHITE8X8")
        b.check:SetVertexColor(1, 0.82, 0, 1)
        b.level = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.level:SetPoint("LEFT", b, "LEFT", 12, 0)
        b.level:SetWidth(LEVEL_W - 4)
        b.level:SetHeight(MENU_ROW_H)
        b.level:SetJustifyH("LEFT")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("LEFT", b, "LEFT", 30, 0)
        b.text:SetPoint("RIGHT", b, "RIGHT", -2, 0)
        b.text:SetHeight(MENU_ROW_H)
        b.text:SetJustifyH("LEFT")
        b:SetScript("OnClick", function(self)
            local e = self.entry
            if not e or e.header then return end
            local pick = menuPick
            if menuBuild then
                -- a menu of check boxes: it stays open and shows the new state
                if pick then pick(e.value) end
                if menu:IsShown() and menuBuild then
                    menuEntries = menuBuild()
                    MenuUpdate()
                end
                return
            end
            List.CloseMenu()
            if pick then pick(e.value) end
        end)
        b:SetScript("OnEnter", function(self)
            local e = self.entry
            if not (e and e.tooltip) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            for i, line in ipairs(e.tooltip) do
                if i == 1 then GameTooltip:AddLine(line) else GameTooltip:AddLine(line, 0.8, 0.8, 0.8, true) end
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        menuRows[i] = b
    end
end

-- entries: a list, or (for a menu of check boxes that stays open) a function that builds it
function List.OpenMenu(anchor, entries, pick, selected)
    if not menu then CreateMenu() end
    if type(entries) == "function" then
        menuBuild = entries
        entries = entries()
    else
        menuBuild = nil
    end
    menuEntries, menuPick, menuSelected = entries, pick, selected
    menuLevels = false
    for _, e in ipairs(entries) do if e.level then menuLevels = true end end
    local n = math.min(#entries, MENU_ROWS)
    menu:SetWidth(anchor:GetWidth())
    menu:SetHeight(n * MENU_ROW_H + 8)
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    catcher:Show()
    menu:Show()
    menu.keys:SetFocus()
    -- the selected entry in view
    local bar = _G[menuScroll:GetName() .. "ScrollBar"]
    local target = 0
    for i, e in ipairs(entries) do
        if not e.header and e.value == selected then target = i break end
    end
    local maxOffset = math.max(0, #entries - MENU_ROWS)
    local offset = math.max(0, math.min(maxOffset, target - math.floor(MENU_ROWS / 2)))
    FauxScrollFrame_Update(menuScroll, #entries, MENU_ROWS, MENU_ROW_H)
    bar:SetValue(offset * MENU_ROW_H)
    FauxScrollFrame_SetOffset(menuScroll, offset)
    MenuUpdate()
end

function List.CloseMenu()
    if menu then menu.keys:ClearFocus() end
    if menu and menu:IsShown() then menu:Hide() end
    if catcher then catcher:Hide() end
    menuBuild = nil
end
hooksecurefunc("CloseMenus", List.CloseMenu)

function List.MenuFrame() return menu, menuRows, catcher end

local function InstanceTooltip(inst)
    local t = { inst.name }
    if inst.lr then t[#t + 1] = "Levels " .. inst.lr end
    if inst.ml then t[#t + 1] = "Minimum level to enter: " .. inst.ml end
    return t
end

-- the instance menu, in the order of the sort mode (List.InstanceOrder), under expansion headers
local function InstanceEntries()
    local entries, lastExp = {}, nil
    for _, i in ipairs(List.InstanceOrder()) do
        local inst = ns.instances[i]
        if inst.exp ~= lastExp then
            entries[#entries + 1] = { header = true, text = ns.EXPANSIONS[inst.exp] or ("Expansion " .. tostring(inst.exp)) }
            lastExp = inst.exp
        end
        entries[#entries + 1] = {
            text = inst.name, value = i, icon = ns.KIND_ICONS[inst.kind], level = LevelText(inst),
            tooltip = InstanceTooltip(inst),
        }
    end
    return entries
end

local function SectionTooltip(cat, e)
    local t = { e.name }
    if e.lr then t[#t + 1] = "Levels " .. e.lr end
    if cat == "zone" and ns.CONTINENTS[e.cont] then t[#t + 1] = ns.CONTINENTS[e.cont] end
    t[#t + 1] = #(e.q or EMPTY) .. " quests"
    return t
end

-- the zone menu: under continent headers, by name (or by level with the "Level" sort)
local function ZoneEntries()
    local order = {}
    for i in ipairs(ns.zones) do order[#order + 1] = i end
    local Z = ns.zones
    table.sort(order, function(a, b)
        local A, B = Z[a], Z[b]
        local ca, cb = A.cont or 9, B.cont or 9
        if ca ~= cb then return ca < cb end
        if ns.db.sort == "level" then
            local la, ha = LevelBounds(A)
            local lb, hb = LevelBounds(B)
            if la ~= lb then return la < lb end
            if ha ~= hb then return ha < hb end
        end
        return a < b -- (the data's order: by name)
    end)
    local entries, lastCont = {}, nil
    for _, i in ipairs(order) do
        local z = Z[i]
        if z.cont ~= lastCont then
            entries[#entries + 1] = { header = true, text = ns.CONTINENTS[z.cont] or ns.CONTINENTS[#ns.CONTINENTS] }
            lastCont = z.cont
        end
        entries[#entries + 1] = {
            text = z.name, value = z.id, icon = ns.SectionIcon("zone", z), level = LevelText(z),
            tooltip = SectionTooltip("zone", z),
        }
    end
    return entries
end

-- the menu of a category's sections
local function SectionEntries(cat)
    if cat == "instance" then return InstanceEntries() end
    if cat == "zone" then return ZoneEntries() end
    local entries = {}
    for _, e in ipairs(ns.SectionList(cat) or EMPTY) do
        local icon, coords = ns.SectionIcon(cat, e)
        entries[#entries + 1] = {
            text = e.name, value = ns.SectionKey(cat, e), icon = icon, coords = coords, level = LevelText(e),
            tooltip = SectionTooltip(cat, e),
        }
    end
    return entries
end

local CATEGORY_TIPS = {
    available = "The quests your character can take now, by zone: your faction, class and race, your level, skills and reputation.",
    instance = "The quests AtlasQuest lists for each dungeon, raid and battleground.",
    zone = "Every quest of a zone or city, chain by chain.",
    class = "The quests of each class.",
    profession = "The quests of each profession (and of riding).",
    event = "The quests of the world events.",
    faction = "The quests that give reputation with a faction.",
}

local function CategoryEntries()
    local entries = {}
    for _, c in ipairs(ns.CATEGORIES) do
        entries[#entries + 1] = { text = c.name, value = c.key, icon = c.icon, tooltip = { c.name, CATEGORY_TIPS[c.key] } }
    end
    return entries
end

-- ---------------------------------------------------------------- dropdown buttons
local function CreateDropdown(parent, y, x0, x1)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(24)
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 or 0, y)
    if x1 then b:SetPoint("TOPRIGHT", parent, "TOPLEFT", x1, y) else b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, y) end
    b:SetBackdrop(DARK_BACKDROP)
    b:SetBackdropColor(0.08, 0.08, 0.08, 0.9)
    b:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
    b:RegisterForClicks("LeftButtonUp")
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetWidth(14)
    b.icon:SetHeight(14)
    b.icon:SetPoint("LEFT", b, "LEFT", 6, 0)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", b, "LEFT", 24, 0)
    b.text:SetPoint("RIGHT", b, "RIGHT", -20, 0)
    b.text:SetHeight(14)
    b.text:SetJustifyH("LEFT")
    b.arrow = b:CreateTexture(nil, "OVERLAY")
    b.arrow:SetWidth(16)
    b.arrow:SetHeight(16)
    b.arrow:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    b.arrow:SetTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    b.arrow:SetTexCoord(0.25, 0.75, 0.25, 0.75)
    return b
end

local function SimpleTooltip(frame, title, text)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(title)
        GameTooltip:AddLine(text, 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- ---------------------------------------------------------------- list rows
local function RowTooltip(self)
    local r = self.data
    if not r then return end
    if r.headerRow then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local inst = r.inst and ns.instances[r.inst]
    if r.sectionRow then
        local e = ns.Section(r.cat, r.key)
        if not e then GameTooltip:Hide() return end
        local lines
        if r.cat == "instance" then lines = InstanceTooltip(e) else lines = SectionTooltip(r.cat, e) table.remove(lines) end
        for i, line in ipairs(lines) do
            if i == 1 then GameTooltip:AddLine(line, 1, 0.82, 0) else GameTooltip:AddLine(line, 0.8, 0.8, 0.8) end
        end
        if r.cat == "instance" then
            GameTooltip:AddLine(r.count .. " quests listed by AtlasQuest", 0.8, 0.8, 0.8)
        else
            local c = ns.Category(r.cat)
            GameTooltip:AddLine(r.count .. " quests (" .. (ns.FACTION_NAMES[r.side] or "") .. ")", 0.8, 0.8, 0.8)
            if c then GameTooltip:AddLine(c.name, 0.6, 0.6, 0.6) end
        end
        GameTooltip:AddLine("Click to show its quests", 0.5, 0.8, 1)
        GameTooltip:Show()
        return
    end
    if not (r.id and ns.quests[r.id]) then
        GameTooltip:AddLine(r.label, 0.7, 0.7, 0.7)
        GameTooltip:AddLine("No chain data: this quest is not in the quest database", 1, 0.3, 0.3, true)
        if inst then GameTooltip:AddLine("Instance: " .. inst.name, 0.8, 0.8, 0.8) end
        GameTooltip:Show()
        return
    end
    local q = ns.quests[r.id]
    local st = ns.Status(r.id)
    GameTooltip:AddLine(q.n, ns.QuestColor(r.id, st))
    local lv = q.lv and tostring(q.lv) or "scaling"
    GameTooltip:AddLine("Level " .. lv .. (q.rl and (" (requires " .. q.rl .. ")") or ""), ns.DifficultyColor(q.lv))
    local c = ns.STATUS_COLOR[st]
    GameTooltip:AddLine("Status: " .. ns.STATUS_TEXT[st], c[1], c[2], c[3])
    if q.dy or q.wk then GameTooltip:AddLine(q.wk and "Weekly" or "Daily", ns.QUEST_COLORS.daily[1], ns.QUEST_COLORS.daily[2], ns.QUEST_COLORS.daily[3]) end
    if q.sk then
        local pc = ns.QUEST_COLORS.profession
        GameTooltip:AddLine("Requires " .. (ns.PROFESSION_NAME[q.sk[1]] or ("skill " .. q.sk[1])) .. (q.sk[2] > 0 and (" (" .. q.sk[2] .. ")") or ""), pc[1], pc[2], pc[3])
    end
    if q.zn then GameTooltip:AddLine("Zone: " .. q.zn, 0.4, 0.8, 0.4) end
    local step, steps = List.Steps(r.id)
    if step and steps > 1 then GameTooltip:AddLine("Step " .. step .. " of " .. steps, 0.8, 0.8, 0.8) end
    if inst then GameTooltip:AddLine("Instance: " .. inst.name, 0.8, 0.8, 0.8) end
    GameTooltip:AddLine("Quest ID: " .. r.id, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function CreateRow(parent, i)
    local b = CreateFrame("Button", nil, parent)
    b:SetWidth(ROW_W)
    b:SetHeight(ROW_H)
    b:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * ROW_H)
    b:RegisterForClicks("LeftButtonUp")
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b.sel = b:CreateTexture(nil, "BACKGROUND")
    b.sel:SetAllPoints(b)
    b.sel:SetTexture(1, 0.82, 0, 0.18)
    b.sel:Hide()
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.text:SetWidth(ROW_W - 4 - 40)
    b.text:SetHeight(ROW_H)
    b.text:SetJustifyH("LEFT")
    b.steps = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.steps:SetPoint("RIGHT", b, "RIGHT", -2, 0)
    b.steps:SetWidth(38)
    b.steps:SetHeight(ROW_H)
    b.steps:SetJustifyH("RIGHT")
    b:SetScript("OnClick", function(self)
        local r = self.data
        if not r then return end
        if r.headerRow then return end
        if r.sectionRow then ns.UI.OpenSection(r.cat, r.key) return end
        if IsShiftKeyDown() and r.id and ns.quests[r.id] and ns.InsertQuestLink(r.id) then return end
        ns.UI.SelectRow(r)
    end)
    b:SetScript("OnEnter", RowTooltip)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function RowColor(r)
    if r.sectionRow or r.headerRow then return 1, 0.82, 0 end
    if not (r.id and ns.quests[r.id]) then return NODATA_COLOR[1], NODATA_COLOR[2], NODATA_COLOR[3] end
    local cr, cg, cb = ns.QuestColor(r.id)
    return cr, cg, cb
end
List.RowColor = RowColor

-- an inline texture for a font string (with texture coordinates: a cut of a 256 x 256 texture)
local function IconString(icon, coords)
    if not icon then return "" end
    if coords then
        return string.format("|T%s:14:14:0:0:256:256:%d:%d:%d:%d|t ", icon,
            math.floor(coords[1] * 256 + 0.5), math.floor(coords[2] * 256 + 0.5),
            math.floor(coords[3] * 256 + 0.5), math.floor(coords[4] * 256 + 0.5))
    end
    return "|T" .. icon .. ":14:14|t "
end

local EMPTY_SECTION = {
    instance = "Choose an instance above", zone = "Choose a zone above", class = "Choose a class above",
    profession = "Choose a profession above", event = "Choose a world event above", faction = "Choose a faction above",
}

-- the text of an empty list
local function EmptyText()
    local st = ns.state
    local needle = (st.search or ""):match("^%s*(.-)%s*$")
    if needle ~= "" then return "Nothing matches the search" end
    if not ns.dataLoaded then return "The quest data (" .. ns.DATA_ADDON .. ") is not loaded" end
    local sec = st.section
    if not sec then return "Choose a category above" end
    if sec.cat == "available" then return "No quests to take right now" end
    if sec.cat == "instance" and not st.instance then return EMPTY_SECTION.instance end
    if sec.cat ~= "instance" and not ns.Section(sec.cat, sec.key) then
        if not (ns.SectionList(sec.cat) or EMPTY)[1] then return "No sections in the quest data" end
        return EMPTY_SECTION[sec.cat] or "Choose a section above"
    end
    if ns.db.hideCompleted then return "No quests to show (completed ones are hidden)" end
    return "No quests to show"
end

local function UpdateRows()
    FauxScrollFrame_Update(panel.scroll, #data, panel.numRows, ROW_H)
    local offset = ClampedOffset(panel.scroll, #data, panel.numRows)
    local sel = ns.state.row
    for i = 1, #rows do
        local b = rows[i]
        local r = i <= panel.numRows and data[offset + i]
        if r then
            b.data = r
            if r.sectionRow then
                -- a section of a search: its icon, level range and name; on the right, its quest count
                local e = ns.Section(r.cat, r.key) or EMPTY
                b.text:SetText(IconString(ns.SectionIcon(r.cat, e)) .. (e.lr and (LevelText(e) .. " ") or "") .. (e.name or r.title))
                b.text:SetTextColor(RowColor(r))
                b.steps:SetText(tostring(r.count))
            elseif r.headerRow then
                -- a zone of "Available now": its name; on the right, its number of quests
                b.text:SetText(r.title)
                b.text:SetTextColor(RowColor(r))
                b.steps:SetText(tostring(r.count or ""))
            else
                b.text:SetText(r.display or r.label)
                b.text:SetTextColor(RowColor(r))
                local step, steps
                if r.id and ns.quests[r.id] then step, steps = List.Steps(r.id) end
                if step and steps > 1 then b.steps:SetText(step .. "/" .. steps) else b.steps:SetText("") end
            end
            b.steps:SetTextColor(0.6, 0.6, 0.6)
            if SameRow(r, sel) then b.sel:Show() else b.sel:Hide() end
            b:Show()
        else
            b.data = nil
            b:Hide()
        end
    end
    if panel.empty then
        if #data == 0 then
            panel.empty:SetText(EmptyText())
            panel.empty:Show()
        else
            panel.empty:Hide()
        end
    end
end

function List.ScrollToRow(r)
    if not (panel and r) then return end
    for i, d in ipairs(data) do
        if SameRow(d, r) then
            local offset = FauxScrollFrame_GetOffset(panel.scroll) or 0
            if i <= offset or i > offset + panel.numRows then
                local maxOffset = math.max(0, #data - panel.numRows)
                local new = math.max(0, math.min(maxOffset, i - math.floor(panel.numRows / 2)))
                local bar = _G[panel.scroll:GetName() .. "ScrollBar"]
                FauxScrollFrame_Update(panel.scroll, #data, panel.numRows, ROW_H)
                bar:SetValue(new * ROW_H)
                FauxScrollFrame_SetOffset(panel.scroll, new)
                UpdateRows()
            end
            return
        end
    end
end

-- ---------------------------------------------------------------- progress
-- the section's distinct quests on the shown side that count for the character (ns.Counts: its
-- class and race while "My class/race" is on); "Available now": how many there are
local function UpdateProgress()
    local bar = panel.progress
    local st = ns.state
    local sec = st.section
    local function Text(text, done, total)
        bar:SetMinMaxValues(0, math.max(total, 1))
        bar:SetValue(done)
        bar.text:SetText(text)
        panel.progressDone, panel.progressTotal = done, total
    end
    if sec and sec.cat == "available" then
        local _, n = ns.AvailableNow()
        Text(n == 1 and "1 quest available" or (n .. " quests available"), 0, 0)
        return
    end
    local ids
    if sec and sec.cat == "instance" then
        local inst = st.instance and ns.instances[st.instance]
        if not inst then Text("No instance", 0, 0) return end
        ids = {}
        for _, s in ipairs(inst[SideKey(st.faction)] or EMPTY) do
            if s[2] then ids[#ids + 1] = s[2] end
        end
    else
        local e = sec and ns.Section(sec.cat, sec.key)
        if not e then Text(ns.dataLoaded and "No section" or "No data", 0, 0) return end
        ids = e.q or EMPTY
    end
    local seen, total, done = {}, 0, 0
    for _, id in ipairs(ids) do
        if not seen[id] and ns.Counts(id, st.faction) then
            seen[id] = true
            total = total + 1
            if ns.completed[id] then done = done + 1 end
        end
    end
    Text(done .. " / " .. total .. " completed", done, total)
end

-- ---------------------------------------------------------------- controls
local function SetButtonIcon(b, icon, coords)
    if icon then
        b.icon:SetTexture(icon)
        if coords then b.icon:SetTexCoord(coords[1], coords[2], coords[3], coords[4]) else b.icon:SetTexCoord(0, 1, 0, 1) end
        b.icon:Show()
    else
        b.icon:Hide()
    end
end

-- a dropdown that does nothing in this category: greyed out
local function SetButtonEnabled(b, on)
    if on then
        b:Enable()
        b.text:SetTextColor(1, 1, 1)
        b.icon:SetDesaturated(false)
        b.arrow:Show()
    else
        b:Disable()
        b.text:SetTextColor(0.5, 0.5, 0.5)
        b.icon:SetDesaturated(true)
        b.arrow:Hide()
    end
end

function List.SyncControls()
    if not panel then return end
    local st = ns.state
    local sec = st.section
    local cat = sec and sec.cat
    local c = cat and ns.Category(cat)
    panel.catButton.text:SetText(c and c.name or "Choose a category")
    SetButtonIcon(panel.catButton, c and c.icon)
    local sb = panel.sectionButton
    local available = cat == "available"
    -- a search lists all the data, by the sort and the faction, also while "Available now" is the
    -- category: then those two can be changed
    local availList = available and not List.Searching()
    sb.level:SetText("")
    if available then
        sb.text:SetText("Your character, level " .. ns.PlayerLevel())
        SetButtonIcon(sb, ns.playerClass and ns.CLASS_ICON_FILE or c.icon, ns.playerClass and ns.CLASS_ICON_COORDS[ns.playerClass])
    else
        local e = cat and ns.Section(cat, sec.key)
        if e then
            sb.text:SetText(e.name)
            sb.level:SetText(LevelText(e))
            SetButtonIcon(sb, ns.SectionIcon(cat, e))
        else
            sb.text:SetText(cat and EMPTY_SECTION[cat] and EMPTY_SECTION[cat]:gsub(" above$", "") or "Choose a section")
            SetButtonIcon(sb, nil)
        end
    end
    SetButtonEnabled(sb, not available and cat ~= nil)
    panel.factionButton.text:SetText(ns.FACTION_NAMES[st.faction] or "")
    panel.factionButton.icon:SetTexture(st.faction == "H" and "Interface\\TargetingFrame\\UI-PVP-Horde" or "Interface\\TargetingFrame\\UI-PVP-Alliance")
    panel.factionButton.icon:SetTexCoord(0.05, 0.6, 0.05, 0.6)
    SetButtonEnabled(panel.factionButton, not availList)
    panel.sortButton.text:SetText(availList and "Sort: Zone" or ("Sort: " .. SortName(ns.db.sort, true)))
    SetButtonEnabled(panel.sortButton, not availList)
    panel.classCheck:SetChecked(ns.db.myClassOnly)
    panel.hideCheck:SetChecked(ns.db.hideCompleted)
    local text = panel.search:GetText() or ""
    if text ~= (st.search or "") then
        panel.syncing = true
        panel.search:SetText(st.search or "")
        panel.syncing = false
    end
    if (st.search or "") ~= "" then panel.clear:Show() else panel.clear:Hide() end
end

-- rebuild the list; resetScroll scrolls it back to the top
function List.Refresh(resetScroll)
    if not panel then return end
    -- a search on "Available now" may have changed the faction: once it ends, the list is the
    -- player's own faction's again
    local sec, st = ns.state.section, ns.state
    if sec and sec.cat == "available" and ns.playerFaction and st.faction ~= ns.playerFaction and not List.Searching() then
        st.faction = ns.playerFaction
        List.ClearCache()
        if st.root then ns.UI.ShowChain(st.root, st.selected, true) end
    end
    data = BuildData()
    if resetScroll then
        local bar = _G[panel.scroll:GetName() .. "ScrollBar"]
        bar:SetValue(0)
        FauxScrollFrame_SetOffset(panel.scroll, 0)
    end
    List.SyncControls()
    UpdateRows()
    UpdateProgress()
end

-- the panel's height changed (the window was resized): as many rows as fit
function List.SetHeight(panelHeight)
    if not panel then return end
    local n = math.max(1, math.floor((panelHeight - LIST_TOP) / ROW_H))
    panel.numRows = n
    for i = #rows + 1, n do
        rows[i] = CreateRow(panel.listFrame, i)
        rows[i]:SetFrameLevel(panel.scroll:GetFrameLevel() + 2)
    end
    panel.scroll:ClearAllPoints()
    panel.scroll:SetPoint("TOPLEFT", panel.listFrame, "TOPLEFT", 0, 0)
    panel.scroll:SetPoint("BOTTOMRIGHT", panel.listFrame, "TOPLEFT", ROW_W, -n * ROW_H)
    UpdateRows()
end

function List.Data() return data end
function List.Rows() return rows end
function List.Panel() return panel end

-- the colour legend, in the tooltip of the "?" button
local function LegendTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Quest colours")
    for _, l in ipairs(ns.LEGEND) do
        local c = ns.QUEST_COLORS[l[1]]
        GameTooltip:AddLine(l[2], c[1], c[2], c[3])
    end
    GameTooltip:AddLine("As in AtlasQuest: by the quest's level against yours.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
end

function List.Create(parent)
    panel = parent
    -- the default section: the last used one (Core restores it when the data loads)
    if not ns.state.section and ns.dataLoaded then ns.RestoreSection() end

    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, 0)
    label:SetText("Search")
    panel.searchLabel = label

    local legend = CreateFrame("Button", nil, parent)
    panel.legend = legend
    legend:SetWidth(14)
    legend:SetHeight(14)
    legend:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, 2)
    legend:SetNormalTexture("Interface\\FriendsFrame\\InformationIcon")
    legend:SetScript("OnEnter", LegendTooltip)
    legend:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local search = CreateFrame("EditBox", "QuestsInChainsSearchBox", parent, "InputBoxTemplate")
    panel.search = search
    search:SetAutoFocus(false)
    search:SetHeight(20)
    search:SetPoint("TOPLEFT", parent, "TOPLEFT", 6, -13)
    search:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -13)
    search:SetTextInsets(16, 18, 0, 0)
    search:SetMaxLetters(60)
    local icon = search:CreateTexture(nil, "OVERLAY")
    icon:SetWidth(14)
    icon:SetHeight(14)
    icon:SetPoint("LEFT", search, "LEFT", 0, -1)
    icon:SetTexture("Interface\\Common\\UI-SearchBox-Icon")
    icon:SetVertexColor(0.7, 0.7, 0.7)
    search:SetScript("OnTextChanged", function(self)
        if panel.syncing then return end
        local text = self:GetText() or ""
        if text == (ns.state.search or "") then return end
        ns.state.search = text
        List.Refresh(true)
    end)
    search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    local clear = CreateFrame("Button", nil, search)
    panel.clear = clear
    clear:SetWidth(16)
    clear:SetHeight(16)
    clear:SetPoint("RIGHT", search, "RIGHT", -2, 0)
    clear:SetNormalTexture("Interface\\FriendsFrame\\ClearBroadcastIcon")
    clear:GetNormalTexture():SetAlpha(0.6)
    clear:SetHighlightTexture("Interface\\FriendsFrame\\ClearBroadcastIcon", "ADD")
    clear:RegisterForClicks("LeftButtonUp")
    clear:SetScript("OnClick", function()
        ns.state.search = ""
        panel.syncing = true
        search:SetText("")
        panel.syncing = false
        search:ClearFocus()
        List.Refresh(true)
    end)
    clear:Hide()

    -- the category: "Available now", the instances, the zones and the other sections
    local catButton = CreateDropdown(parent, -38)
    panel.catButton = catButton
    catButton:SetScript("OnClick", function(self)
        List.OpenMenu(self, CategoryEntries(), function(cat)
            if (ns.state.search or "") ~= "" then ns.state.search = "" end
            local same = CurrentCat() == cat
            ns.UI.SetCategory(cat)
            if same then List.Refresh(true) end -- (the search ended)
        end, CurrentCat())
    end)
    catButton:SetScript("OnEnter", function(self)
        local c = ns.Category(CurrentCat())
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(c and c.name or "Category")
        if c then GameTooltip:AddLine(CATEGORY_TIPS[c.key], 0.8, 0.8, 0.8, true) end
        GameTooltip:Show()
    end)
    catButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- the section (instance, zone, class, ...): its level range in front of its name
    local sectionButton = CreateDropdown(parent, -66)
    panel.sectionButton = sectionButton
    panel.instButton = sectionButton -- (its 1.x name)
    sectionButton.level = sectionButton:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sectionButton.level:SetPoint("LEFT", sectionButton, "LEFT", 24, 0)
    sectionButton.level:SetWidth(LEVEL_W - 4)
    sectionButton.level:SetHeight(14)
    sectionButton.level:SetJustifyH("LEFT")
    sectionButton.text:ClearAllPoints()
    sectionButton.text:SetPoint("LEFT", sectionButton, "LEFT", 24 + LEVEL_W, 0)
    sectionButton.text:SetPoint("RIGHT", sectionButton, "RIGHT", -20, 0)
    sectionButton:SetScript("OnClick", function(self)
        local sec = ns.state.section
        if not sec or sec.cat == "available" then return end
        local cat = sec.cat
        List.OpenMenu(self, SectionEntries(cat), function(key)
            if (ns.state.search or "") ~= "" then ns.state.search = "" end
            ns.UI.SetSection(cat, key)
        end, sec.key)
    end)
    sectionButton:SetScript("OnEnter", function(self)
        local sec = ns.state.section
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if sec and sec.cat == "available" then
            GameTooltip:AddLine("Available now")
            GameTooltip:AddLine("The quests your character can take now: your faction, class and race, not above your level and not grey, your skills and reputations. World event quests are not listed.", 0.8, 0.8, 0.8, true)
        elseif sec and sec.cat == "instance" then
            local inst = ns.state.instance and ns.instances[ns.state.instance]
            GameTooltip:AddLine(inst and inst.name or "Instance")
            if inst and inst.lr then GameTooltip:AddLine("Levels " .. inst.lr, 0.8, 0.8, 0.8) end
            if inst and inst.ml then GameTooltip:AddLine("Minimum level to enter: " .. inst.ml, 0.8, 0.8, 0.8) end
            GameTooltip:AddLine("The quests AtlasQuest lists for this instance.", 0.8, 0.8, 0.8, true)
        else
            local e = sec and ns.Section(sec.cat, sec.key)
            if e then
                for i, line in ipairs(SectionTooltip(sec.cat, e)) do
                    if i == 1 then GameTooltip:AddLine(line) else GameTooltip:AddLine(line, 0.8, 0.8, 0.8) end
                end
            else
                GameTooltip:AddLine("Section")
            end
        end
        GameTooltip:Show()
    end)
    sectionButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- the faction (left) and the sort order (right, wider for its text)
    local split = 95
    local factionButton = CreateDropdown(parent, -94, 0, split)
    panel.factionButton = factionButton
    factionButton:SetScript("OnClick", function(self)
        List.OpenMenu(self, {
            { text = "Alliance", value = "A", icon = "Interface\\TargetingFrame\\UI-PVP-Alliance" },
            { text = "Horde", value = "H", icon = "Interface\\TargetingFrame\\UI-PVP-Horde" },
        }, function(f) ns.UI.SetFaction(f) end, ns.state.faction)
    end)
    local sortButton = CreateDropdown(parent, -94, split + 4)
    panel.sortButton = sortButton
    sortButton.icon:Hide()
    sortButton.text:ClearAllPoints()
    sortButton.text:SetPoint("LEFT", sortButton, "LEFT", 8, 0)
    sortButton.text:SetPoint("RIGHT", sortButton, "RIGHT", -20, 0)
    sortButton:SetScript("OnClick", function(self)
        List.OpenMenu(self, {
            { text = SortName("aq"), value = "aq" }, { text = SORT_NAMES.name, value = "name" }, { text = SORT_NAMES.level, value = "level" },
        }, function(v) ns.UI.SetSort(v) end, ns.db.sort)
    end)
    sortButton:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Sort")
        if CurrentCat() == "available" and not List.Searching() then
            GameTooltip:AddLine("Available now has its own order: your zone first, then the zones from the lowest level up; in a zone by level.", 0.8, 0.8, 0.8, true)
        else
            GameTooltip:AddLine("The order of the quests (AtlasQuest's in the instances, the chains' order (Default) elsewhere, by name or by level) and of the instance and zone menus (by level: from the lowest level up).", 0.8, 0.8, 0.8, true)
        end
        GameTooltip:Show()
    end)
    sortButton:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local classCheck = CreateFrame("CheckButton", "QuestsInChainsMyClassCheck", parent, "UICheckButtonTemplate")
    panel.classCheck = classCheck
    classCheck:SetWidth(24)
    classCheck:SetHeight(24)
    classCheck:SetPoint("TOPLEFT", parent, "TOPLEFT", -2, -121)
    _G[classCheck:GetName() .. "Text"]:SetText("My class/race")
    classCheck:SetHitRectInsets(0, -80, 0, 0)
    classCheck:SetScript("OnClick", function(self) ns.UI.SetMyClassOnly(self:GetChecked() and true or false) end)
    SimpleTooltip(classCheck, "My class/race", "Hide the quests of other classes in the chain, and on your own faction's side the quests of other races. The progress bar then counts only your character's quests.")

    local hideCheck = CreateFrame("CheckButton", "QuestsInChainsHideCompletedCheck", parent, "UICheckButtonTemplate")
    panel.hideCheck = hideCheck
    hideCheck:SetWidth(24)
    hideCheck:SetHeight(24)
    hideCheck:SetPoint("TOPLEFT", parent, "TOPLEFT", 112, -121)
    _G[hideCheck:GetName() .. "Text"]:SetText("Hide completed")
    hideCheck:SetHitRectInsets(0, -90, 0, 0)
    hideCheck:SetScript("OnClick", function(self) ns.UI.SetHideCompleted(self:GetChecked() and true or false) end)
    SimpleTooltip(hideCheck, "Hide completed", "Leave the completed quests out of the list.")

    local progress = CreateFrame("StatusBar", nil, parent)
    panel.progress = progress
    progress:SetHeight(14)
    progress:SetPoint("TOPLEFT", parent, "TOPLEFT", 2, -150)
    progress:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -2, -150)
    progress:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    progress:SetStatusBarColor(0.25, 0.6, 0.25)
    progress:SetMinMaxValues(0, 1)
    progress:SetValue(0)
    local pbg = progress:CreateTexture(nil, "BACKGROUND")
    pbg:SetAllPoints(progress)
    pbg:SetTexture(0, 0, 0, 0.5)
    progress.text = progress:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    progress.text:SetPoint("CENTER", progress, "CENTER", 0, 0)

    -- the list: rows over a FauxScrollFrame (the rows are not its children: it hides itself
    -- when everything fits)
    local listFrame = CreateFrame("Frame", nil, parent)
    panel.listFrame = listFrame
    listFrame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -LIST_TOP)
    listFrame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    listFrame:EnableMouseWheel(true)
    local scroll = CreateFrame("ScrollFrame", "QuestsInChainsListScroll", listFrame, "FauxScrollFrameTemplate")
    panel.scroll = scroll
    scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, UpdateRows)
    end)
    listFrame:SetScript("OnMouseWheel", function(self, delta)
        if not scroll:IsShown() then return end
        local bar = _G[scroll:GetName() .. "ScrollBar"]
        bar:SetValue(bar:GetValue() - delta * ROW_H * 3)
    end)
    panel.empty = listFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.empty:SetPoint("TOP", listFrame, "TOP", -SCROLLBAR_W / 2, -20)
    panel.empty:Hide()
    List.SetHeight(ns.UI.panelHeight or 524)

    List.SyncControls()
end
