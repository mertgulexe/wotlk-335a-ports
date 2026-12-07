-- harness/framexml.lua: the parts of Blizzard's FrameXML (3.3.5a, build 12340) the addons use:
-- UIParent and the other always-there frames, fonts, the templates (UIPanelButtonTemplate,
-- UIPanelCloseButton, UICheckButtonTemplate, InputBoxTemplate, UIPanelScrollFrameTemplate,
-- FauxScrollFrameTemplate, GameTooltipTemplate) and the Lua functions behind them, ported from
-- UIPanelTemplates.lua / UIParent.lua so that scrolling behaves as in the game.
local H = ...
local S = H.S
local floor = math.floor
local rawset, rawget = rawset, rawget

local function G(name) return rawget(_G, name) end
local function def(name, v) rawset(_G, name, v) end

-- ---------------------------------------------------------------- fonts (Fonts.xml / FontStyles.xml)
local FRIZ, ARIAL = "Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF"
local NORMAL, HIGHLIGHT, DISABLE = { 1, 0.82, 0 }, { 1, 1, 1 }, { 0.5, 0.5, 0.5 }
local FONTS = {
    { "GameFontNormal", FRIZ, 12, NORMAL }, { "GameFontHighlight", FRIZ, 12, HIGHLIGHT },
    { "GameFontDisable", FRIZ, 12, DISABLE }, { "GameFontGreen", FRIZ, 12, { 0.1, 1, 0.1 } },
    { "GameFontRed", FRIZ, 12, { 1, 0.1, 0.1 } }, { "GameFontBlack", FRIZ, 12, { 0, 0, 0 } },
    { "GameFontWhite", FRIZ, 12, HIGHLIGHT },
    { "GameFontNormalSmall", FRIZ, 10, NORMAL }, { "GameFontHighlightSmall", FRIZ, 10, HIGHLIGHT },
    { "GameFontDisableSmall", FRIZ, 10, DISABLE }, { "GameFontDarkGraySmall", FRIZ, 10, { 0.35, 0.35, 0.35 } },
    { "GameFontGreenSmall", FRIZ, 10, { 0.1, 1, 0.1 } }, { "GameFontRedSmall", FRIZ, 10, { 1, 0.1, 0.1 } },
    { "GameFontHighlightSmallLeft", FRIZ, 10, HIGHLIGHT },
    { "GameFontNormalLarge", FRIZ, 16, NORMAL }, { "GameFontHighlightLarge", FRIZ, 16, HIGHLIGHT },
    { "GameFontDisableLarge", FRIZ, 16, DISABLE }, { "GameFontGreenLarge", FRIZ, 16, { 0.1, 1, 0.1 } },
    { "GameFontRedLarge", FRIZ, 16, { 1, 0.1, 0.1 } },
    { "GameFontNormalHuge", FRIZ, 20, NORMAL }, { "GameFontHighlightHuge", FRIZ, 20, HIGHLIGHT },
    { "NumberFontNormal", ARIAL, 14, HIGHLIGHT }, { "NumberFontNormalSmall", ARIAL, 12, HIGHLIGHT },
    { "NumberFontNormalLarge", ARIAL, 16, HIGHLIGHT },
    { "ChatFontNormal", ARIAL, 14, HIGHLIGHT }, { "ChatFontSmall", ARIAL, 12, HIGHLIGHT },
    { "GameTooltipText", FRIZ, 12, HIGHLIGHT }, { "GameTooltipTextSmall", FRIZ, 10, HIGHLIGHT },
    { "GameTooltipHeaderText", FRIZ, 14, HIGHLIGHT },
    { "SystemFont_Small", FRIZ, 10, HIGHLIGHT }, { "SystemFont_Med1", FRIZ, 12, HIGHLIGHT },
    { "SystemFont_Large", FRIZ, 16, HIGHLIGHT }, { "SystemFont_Huge1", FRIZ, 20, HIGHLIGHT },
    { "QuestFont", FRIZ, 13, { 0, 0, 0 } }, { "QuestTitleFont", FRIZ, 18, { 0, 0, 0 } },
    { "QuestFontNormalSmall", FRIZ, 12, NORMAL },
}
for _, f in ipairs(FONTS) do H.NewFont(f[1], f[2], f[3], nil, f[4][1], f[4][2], f[4][3]) end
def("STANDARD_TEXT_FONT", FRIZ)
def("UNIT_NAME_FONT", FRIZ)
def("DAMAGE_TEXT_FONT", FRIZ)
def("NAMEPLATE_FONT", ARIAL)

function H.API.CreateFont(name)
    local f = H.NewFont(name, nil, nil, nil)
    S[f].font = nil
    return f
end

-- ---------------------------------------------------------------- always-there frames
local UIParent = H.CreateFrame("Frame", "UIParent", nil)
S[UIParent].isScreen = true
S[UIParent].level = 0
H.UIParent = UIParent
local WorldFrame = H.CreateFrame("Frame", "WorldFrame", nil)
S[WorldFrame].isScreen = true

-- ---------------------------------------------------------------- templates
-- template name -> function(frame) building its children and scripts (OnLoad last, as in XML)
local TEMPLATES = {}
H.TEMPLATES = TEMPLATES

local function NameOf(f) return S[f].name end
local function Child(f, ftype, suffix, template)
    local n = NameOf(f)
    return H.CreateFrame(ftype, n and (n .. suffix) or nil, f, template)
end
local function Tex(f, suffix, layer, path)
    local n = NameOf(f)
    local t = f:CreateTexture(n and (n .. suffix) or nil, layer)
    if path then t:SetTexture(path) end
    return t
end
local function Requires(f, ftype, template)
    if not f:IsObjectType(ftype) then
        error(template .. " needs a " .. ftype .. ", not a " .. f:GetObjectType(), 4)
    end
end

function H.ApplyTemplates(f, list)
    for name in tostring(list):gmatch("[^,%s]+") do
        local t = TEMPLATES[name]
        if not t then
            error("CreateFrame: the template '" .. name .. "' is not provided by the harness (add it to harness/framexml.lua if it exists in 3.3.5a)", 3)
        end
        t(f, name)
    end
end

TEMPLATES.UIPanelButtonTemplate = function(f, tname)
    Requires(f, "Button", tname)
    -- (no size: the 3.3.5 template has none, every caller sets its own)
    Tex(f, "Left", "BACKGROUND", "Interface\\Buttons\\UI-Panel-Button-Up")
    Tex(f, "Middle", "BACKGROUND", "Interface\\Buttons\\UI-Panel-Button-Up")
    Tex(f, "Right", "BACKGROUND", "Interface\\Buttons\\UI-Panel-Button-Up")
    local n = NameOf(f)
    local fs = f:CreateFontString(n and (n .. "Text") or nil, "OVERLAY")
    fs:SetPoint("CENTER", f, "CENTER", 0, 0)
    f:SetFontString(fs)
    f:SetNormalFontObject(G("GameFontNormal"))
    f:SetHighlightFontObject(G("GameFontHighlight"))
    f:SetDisabledFontObject(G("GameFontDisable"))
    f:SetHighlightTexture("Interface\\Buttons\\UI-Panel-Button-Highlight", "ADD")
end
TEMPLATES.UIPanelButtonTemplate2 = TEMPLATES.UIPanelButtonTemplate

TEMPLATES.UIPanelCloseButton = function(f, tname)
    Requires(f, "Button", tname)
    f:SetWidth(32) f:SetHeight(32)
    f:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up")
    f:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down")
    f:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", "ADD")
    f:SetScript("OnClick", function(self) G("HideParentPanel")(self) end)
end

TEMPLATES.UICheckButtonTemplate = function(f, tname)
    Requires(f, "CheckButton", tname)
    f:SetWidth(32) f:SetHeight(32)
    local n = NameOf(f)
    local fs = f:CreateFontString(n and (n .. "Text") or nil, "ARTWORK", "GameFontNormalSmall")
    fs:SetPoint("LEFT", f, "RIGHT", -2, 0)
    f:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
    f:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
    f:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
    f:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
    f:SetDisabledCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check-Disabled")
end
TEMPLATES.OptionsCheckButtonTemplate = TEMPLATES.UICheckButtonTemplate

TEMPLATES.InputBoxTemplate = function(f, tname)
    Requires(f, "EditBox", tname)
    Tex(f, "Left", "BACKGROUND", "Interface\\Common\\Common-Input-Border")
    Tex(f, "Right", "BACKGROUND", "Interface\\Common\\Common-Input-Border")
    Tex(f, "Middle", "BACKGROUND", "Interface\\Common\\Common-Input-Border")
    f:SetFontObject(G("ChatFontNormal"))
    f:SetScript("OnEscapePressed", function(self) G("EditBox_ClearFocus")(self) end)
    f:SetScript("OnEditFocusLost", function(self) G("EditBox_ClearHighlight")(self) end)
    f:SetScript("OnEditFocusGained", function(self) G("EditBox_HighlightText")(self) end)
end

TEMPLATES.UIPanelScrollUpButtonTemplate = function(f, tname)
    Requires(f, "Button", tname)
    f:SetWidth(16) f:SetHeight(16)
    f:SetNormalTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Up")
    f:SetPushedTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Down")
    f:SetDisabledTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Disabled")
    f:SetHighlightTexture("Interface\\Buttons\\UI-ScrollBar-ScrollUpButton-Highlight", "ADD")
end
TEMPLATES.UIPanelScrollDownButtonTemplate = function(f, tname)
    Requires(f, "Button", tname)
    f:SetWidth(16) f:SetHeight(16)
    f:SetNormalTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
    f:SetPushedTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Down")
    f:SetDisabledTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Disabled")
    f:SetHighlightTexture("Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Highlight", "ADD")
end

TEMPLATES.UIPanelScrollBarTemplate = function(f, tname)
    Requires(f, "Slider", tname)
    f:SetWidth(16)
    local up = Child(f, "Button", "ScrollUpButton", "UIPanelScrollUpButtonTemplate")
    up:SetPoint("BOTTOM", f, "TOP", 0, 0)
    up:SetScript("OnClick", function(self)
        local parent = self:GetParent()
        local scrollStep = self:GetParent().scrollStep or (parent:GetHeight() / 2)
        parent:SetValue(parent:GetValue() - scrollStep)
        G("PlaySound")("UChatScrollButton")
    end)
    local down = Child(f, "Button", "ScrollDownButton", "UIPanelScrollDownButtonTemplate")
    down:SetPoint("TOP", f, "BOTTOM", 0, 0)
    down:SetScript("OnClick", function(self)
        local parent = self:GetParent()
        local scrollStep = self:GetParent().scrollStep or (parent:GetHeight() / 2)
        parent:SetValue(parent:GetValue() + scrollStep)
        G("PlaySound")("UChatScrollButton")
    end)
    local thumb = Tex(f, "ThumbTexture", "OVERLAY", "Interface\\Buttons\\UI-ScrollBar-Knob")
    thumb:SetWidth(16) thumb:SetHeight(24)
    f:SetThumbTexture(thumb)
    f:SetScript("OnValueChanged", function(self, value)
        self:GetParent():SetVerticalScroll(value)
    end)
end

local function ScrollFrameParts(f, tname)
    Requires(f, "ScrollFrame", tname)
    if not NameOf(f) then
        -- the template's children are $parentScrollBar etc. and its OnLoad looks them up by name
        error(tname .. " needs a named ScrollFrame (ScrollFrame_OnLoad finds its scroll bar by name)", 4)
    end
    local bar = Child(f, "Slider", "ScrollBar", "UIPanelScrollBarTemplate")
    bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, -16)
    bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 16)
    f:EnableMouseWheel(true)
    f:SetScript("OnScrollRangeChanged", function(self, xrange, yrange) G("ScrollFrame_OnScrollRangeChanged")(self, xrange, yrange) end)
    f:SetScript("OnVerticalScroll", function(self, offset) G("ScrollFrame_OnVerticalScroll")(self, offset) end)
    f:SetScript("OnMouseWheel", function(self, delta) G("ScrollFrameTemplate_OnMouseWheel")(self, delta) end)
end

TEMPLATES.UIPanelScrollFrameTemplate = function(f, tname)
    ScrollFrameParts(f, tname)
    G("ScrollFrame_OnLoad")(f)
end

TEMPLATES.FauxScrollFrameTemplate = function(f, tname)
    ScrollFrameParts(f, tname)
    local child = Child(f, "Frame", "ScrollChildFrame")
    child:SetWidth(300) child:SetHeight(334)
    f:SetScrollChild(child)
    G("ScrollFrame_OnLoad")(f)
end

TEMPLATES.GameTooltipTemplate = function(f, tname)
    Requires(f, "GameTooltip", tname)
    f:SetFrameStrata("TOOLTIP")
    f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 16, insets = { left = 5, right = 5, top = 5, bottom = 5 } })
end

-- ---------------------------------------------------------------- UIPanelTemplates.lua (3.3.5a)
local API = H.API

function API.ScrollFrame_OnLoad(self)
    G(self:GetName() .. "ScrollBarScrollDownButton"):Disable()
    G(self:GetName() .. "ScrollBarScrollUpButton"):Disable()

    local scrollbar = G(self:GetName() .. "ScrollBar")
    scrollbar:SetMinMaxValues(0, 0)
    scrollbar:SetValue(0)
    self.offset = 0

    if self.scrollBarHideable then
        G(self:GetName() .. "ScrollBar"):Hide()
        G(scrollbar:GetName() .. "ScrollDownButton"):Hide()
        G(scrollbar:GetName() .. "ScrollUpButton"):Hide()
    else
        G(scrollbar:GetName() .. "ScrollDownButton"):Disable()
        G(scrollbar:GetName() .. "ScrollUpButton"):Disable()
        G(scrollbar:GetName() .. "ScrollDownButton"):Show()
        G(scrollbar:GetName() .. "ScrollUpButton"):Show()
    end
    if self.noScrollThumb then
        G(scrollbar:GetName() .. "ThumbTexture"):Hide()
    end
end

function API.ScrollFrameTemplate_OnMouseWheel(self, value, scrollBar)
    scrollBar = scrollBar or G(self:GetName() .. "ScrollBar")
    if value > 0 then
        scrollBar:SetValue(scrollBar:GetValue() - (scrollBar:GetHeight() / 2))
    else
        scrollBar:SetValue(scrollBar:GetValue() + (scrollBar:GetHeight() / 2))
    end
end

function API.ScrollFrame_OnScrollRangeChanged(self, xrange, yrange)
    local scrollbar = G(self:GetName() .. "ScrollBar")
    if not yrange then
        yrange = self:GetVerticalScrollRange()
    end
    local value = scrollbar:GetValue()
    if value > yrange then
        value = yrange
    end
    scrollbar:SetMinMaxValues(0, yrange)
    scrollbar:SetValue(value)
    if floor(yrange) == 0 then
        if self.scrollBarHideable then
            G(self:GetName() .. "ScrollBar"):Hide()
            G(scrollbar:GetName() .. "ScrollDownButton"):Hide()
            G(scrollbar:GetName() .. "ScrollUpButton"):Hide()
            G(scrollbar:GetName() .. "ThumbTexture"):Hide()
        else
            G(scrollbar:GetName() .. "ScrollDownButton"):Disable()
            G(scrollbar:GetName() .. "ScrollUpButton"):Disable()
            G(scrollbar:GetName() .. "ScrollDownButton"):Show()
            G(scrollbar:GetName() .. "ScrollUpButton"):Show()
            G(scrollbar:GetName() .. "ThumbTexture"):Show()
        end
    else
        G(scrollbar:GetName() .. "ScrollDownButton"):Show()
        G(scrollbar:GetName() .. "ScrollUpButton"):Show()
        G(self:GetName() .. "ScrollBar"):Show()
        G(scrollbar:GetName() .. "ScrollDownButton"):Enable()
        G(scrollbar:GetName() .. "ThumbTexture"):Show()
    end
end

function API.ScrollFrame_OnVerticalScroll(self, offset)
    local scrollbar = G(self:GetName() .. "ScrollBar")
    scrollbar:SetValue(offset)
    local min, max = scrollbar:GetMinMaxValues()
    if offset == 0 then
        G(scrollbar:GetName() .. "ScrollUpButton"):Disable()
    else
        G(scrollbar:GetName() .. "ScrollUpButton"):Enable()
    end
    if (scrollbar:GetValue() - max) == 0 then
        G(scrollbar:GetName() .. "ScrollDownButton"):Disable()
    else
        G(scrollbar:GetName() .. "ScrollDownButton"):Enable()
    end
end

function API.FauxScrollFrame_Update(frame, numItems, numToDisplay, valueStep, button, smallWidth, bigWidth, highlightFrame, smallHighlightWidth, bigHighlightWidth, alwaysShowScrollBar)
    local frameName = frame:GetName()
    local scrollBar = G(frameName .. "ScrollBar")
    local showScrollBar
    if numItems > numToDisplay or alwaysShowScrollBar then
        frame:Show()
        showScrollBar = 1
    else
        scrollBar:SetValue(0)
        frame:Hide()
    end
    if frame:IsShown() then
        local scrollChildFrame = G(frameName .. "ScrollChildFrame")
        local scrollUpButton = G(frameName .. "ScrollBarScrollUpButton")
        local scrollDownButton = G(frameName .. "ScrollBarScrollDownButton")
        local scrollFrameHeight = 0
        local scrollChildHeight = 0

        if numItems > 0 then
            scrollFrameHeight = (numItems - numToDisplay) * valueStep
            scrollChildHeight = numItems * valueStep
            if scrollFrameHeight < 0 then
                scrollFrameHeight = 0
            end
            scrollChildFrame:Show()
        else
            scrollChildFrame:Hide()
        end
        local maxRange = (numItems - numToDisplay) * valueStep
        if maxRange < 0 then
            maxRange = 0
        end
        scrollBar:SetMinMaxValues(0, maxRange)
        scrollBar:SetValueStep(valueStep)
        scrollChildFrame:SetHeight(scrollChildHeight)

        -- Arrow button handling
        if scrollBar:GetValue() == 0 then
            scrollUpButton:Disable()
        else
            scrollUpButton:Enable()
        end
        if (scrollBar:GetValue() - scrollFrameHeight) == 0 then
            scrollDownButton:Disable()
        else
            scrollDownButton:Enable()
        end

        -- Shrink because scrollbar is shown
        if highlightFrame then
            highlightFrame:SetWidth(smallHighlightWidth)
        end
        if button then
            for i = 1, numToDisplay do
                G(button .. i):SetWidth(smallWidth)
            end
        end
    else
        -- Widen because scrollbar is hidden
        if highlightFrame then
            highlightFrame:SetWidth(bigHighlightWidth)
        end
        if button then
            for i = 1, numToDisplay do
                G(button .. i):SetWidth(bigWidth)
            end
        end
    end
    return showScrollBar
end

function API.FauxScrollFrame_OnVerticalScroll(self, value, itemHeight, updateFunction)
    local scrollbar = G(self:GetName() .. "ScrollBar")
    scrollbar:SetValue(value)
    self.offset = floor((value / itemHeight) + 0.5)
    if updateFunction then
        updateFunction(self)
    end
end

function API.FauxScrollFrame_GetOffset(frame)
    return frame.offset
end

function API.FauxScrollFrame_SetOffset(frame, offset)
    frame.offset = offset
end

function API.HideParentPanel(self)
    G("HideUIPanel")(self:GetParent())
end

function API.EditBox_ClearFocus(self) self:ClearFocus() end
function API.EditBox_HighlightText(self) self:HighlightText() end
function API.EditBox_ClearHighlight(self) self:HighlightText(0, 0) end

-- ---------------------------------------------------------------- UIParent.lua (the parts used)
API.UISpecialFrames = {}
API.UIMenus = {}

function API.ShowUIPanel(f) if f then f:Show() end end
function API.HideUIPanel(f) if f then f:Hide() end end
function API.ToggleFrame(f) if f:IsShown() then f:Hide() else f:Show() end end

-- closes Blizzard's own menus (UIMenus and dropdown lists); true when one was open
function API.CloseMenus()
    local closed = false
    for _, name in ipairs(G("UIMenus")) do
        local f = G(name)
        if f and f:IsShown() then f:Hide() closed = true end
    end
    return closed
end

function API.CloseSpecialWindows()
    local found
    for _, name in ipairs(G("UISpecialFrames")) do
        local f = G(name)
        if f and f:IsShown() then
            f:Hide()
            found = 1
        end
    end
    return found
end

function API.CloseAllWindows(ignoreCenter)
    return G("CloseSpecialWindows")()
end

-- QuestDifficultyColors and GetQuestDifficultyColor (UIParent.lua)
API.QuestDifficultyColors = {
    impossible = { r = 1.00, g = 0.10, b = 0.10, font = "QuestDifficulty_Impossible" },
    verydifficult = { r = 1.00, g = 0.50, b = 0.25, font = "QuestDifficulty_VeryDifficult" },
    difficult = { r = 1.00, g = 0.82, b = 0.00, font = "QuestDifficulty_Difficult" },
    standard = { r = 0.25, g = 0.75, b = 0.25, font = "QuestDifficulty_Standard" },
    trivial = { r = 0.50, g = 0.50, b = 0.50, font = "QuestDifficulty_Trivial" },
    header = { r = 0.70, g = 0.70, b = 0.70, font = "QuestDifficulty_Header" },
}
function API.GetQuestDifficultyColor(level)
    local levelDiff = level - G("UnitLevel")("player")
    local color
    local colors = G("QuestDifficultyColors")
    if levelDiff >= 5 then
        color = colors["impossible"]
    elseif levelDiff >= 3 then
        color = colors["verydifficult"]
    elseif levelDiff >= -2 then
        color = colors["difficult"]
    elseif -levelDiff <= G("GetQuestGreenRange")() then
        color = colors["standard"]
    else
        color = colors["trivial"]
    end
    return color
end
