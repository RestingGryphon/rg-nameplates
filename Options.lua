
local function GetRGParentCategory()
    local parentName = "RG's Simple Suite"
    if _G.RGSimpleSuiteOptionsCategory then
        return _G.RGSimpleSuiteOptionsCategory
    end
    if Settings and Settings.GetCategory then
        local ok, existing = pcall(Settings.GetCategory, parentName)
        if ok and existing then
            _G.RGSimpleSuiteOptionsCategory = existing
            return existing
        end
    end
    if Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnCategory then
        local ok, parent = pcall(Settings.RegisterVerticalLayoutCategory, parentName)
        if ok and parent then
            Settings.RegisterAddOnCategory(parent)
            _G.RGSimpleSuiteOptionsCategory = parent
            return parent
        end
    end
    return nil
end

local _, ns = ...

local FONT_PATH = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local BAR_TEXTURE = "Interface\\Buttons\\WHITE8X8"

local HEALTH_TEXT_MODES = { "PERCENT", "CURRENT", "BOTH", "NONE" }
local HEALTH_TEXT_LABELS = {
    NONE = "None",
    PERCENT = "Percent (73%)",
    CURRENT = "Current (1.4k)",
    BOTH = "Both (1.4k (73%))",
}

local optionsPanel = nil
local optionsCategoryID = nil
local refreshCallbacks = {}

--------------------------------------------------------------------------------
-- UI Widget Builders (Zero Legacy Template Dependencies)
--------------------------------------------------------------------------------
local function CreateSectionHeader(parent, text, x, y)
    local header = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    header:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    header:SetText(text)
    header:SetTextColor(1.00, 0.82, 0.00, 1)

    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1.00, 0.82, 0.00, 0.30)
    line:SetHeight(1)
    line:SetWidth(265)
    line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    return header
end

local function CreateCheckbox(parent, label, tooltipText, dbKey, x, y, onChanged)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    cb:SetSize(24, 24)

    local textFS = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    textFS:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    textFS:SetText(label)
    cb.label = textFS

    if tooltipText then
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 0.82, 0)
            GameTooltip:AddLine(tooltipText, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end

    cb:SetScript("OnClick", function(self)
        if not ns.db then
            return
        end
        ns.db[dbKey] = self:GetChecked() and true or false
        if onChanged then
            onChanged(ns.db[dbKey])
        end
    end)

    refreshCallbacks[#refreshCallbacks + 1] = function()
        if ns.db then
            cb:SetChecked(ns.db[dbKey] and true or false)
        end
    end

    return cb
end

local function FormatSliderValue(val, step)
    if step >= 1 then
        return tostring(math.floor(val + 0.5))
    end
    return string.format("%.2f", val)
end

local function CreateSlider(parent, label, dbKey, minVal, maxVal, step, x, y, width, onChanged)
    local container = CreateFrame("Frame", nil, parent)
    container:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    container:SetSize(width or 240, 38)

    local titleFS = container:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    titleFS:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
    titleFS:SetText(label)

    local valueFS = container:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    valueFS:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, 0)
    valueFS:SetTextColor(0.20, 0.84, 1.00, 1)

    local slider = CreateFrame("Slider", nil, container)
    slider:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -16)
    slider:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, -16)
    slider:SetHeight(14)
    slider:SetOrientation("HORIZONTAL")
    slider:SetMinMaxValues(minVal, maxVal)
    slider:SetValueStep(step)
    if slider.SetObeyStepOnDrag then
        slider:SetObeyStepOnDrag(true)
    end
    slider:EnableMouseWheel(true)

    -- Track background
    local track = slider:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("LEFT", slider, "LEFT", 0, 0)
    track:SetPoint("RIGHT", slider, "RIGHT", 0, 0)
    track:SetHeight(5)
    track:SetColorTexture(0.16, 0.16, 0.20, 0.95)

    local trackBorder = slider:CreateTexture(nil, "BORDER")
    trackBorder:SetPoint("TOPLEFT", track, "TOPLEFT", -1, 1)
    trackBorder:SetPoint("BOTTOMRIGHT", track, "BOTTOMRIGHT", 1, -1)
    trackBorder:SetColorTexture(0.42, 0.42, 0.48, 0.70)

    -- Thumb texture
    local thumb = slider:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(BAR_TEXTURE)
    thumb:SetSize(10, 14)
    thumb:SetVertexColor(1.00, 0.82, 0.00, 1)
    slider:SetThumbTexture(thumb)

    local updating = false

    slider:SetScript("OnValueChanged", function(_, rawValue)
        if updating or not ns.db then
            return
        end
        local snapped = math.floor((rawValue / step) + 0.5) * step
        snapped = math.max(minVal, math.min(maxVal, snapped))
        if step < 1 then
            snapped = tonumber(string.format("%.2f", snapped)) or snapped
        end
        ns.db[dbKey] = snapped
        valueFS:SetText(FormatSliderValue(snapped, step))
        if onChanged then
            onChanged(snapped)
        end
    end)

    slider:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetValue() or minVal
        local nextVal = math.max(minVal, math.min(maxVal, cur + (delta * step)))
        self:SetValue(nextVal)
    end)

    refreshCallbacks[#refreshCallbacks + 1] = function()
        if not ns.db then
            return
        end
        local val = ns.db[dbKey]
        if val == nil then
            val = minVal
        end
        updating = true
        slider:SetValue(val)
        valueFS:SetText(FormatSliderValue(val, step))
        updating = false
    end

    return slider
end

--------------------------------------------------------------------------------
-- Options Panel Construction
--------------------------------------------------------------------------------
function ns:RefreshOptionsUI()
    for i = 1, #refreshCallbacks do
        refreshCallbacks[i]()
    end
end

local function ApplyAndRefreshPlates()
    if ns.RefreshAllNameplates then
        ns:RefreshAllNameplates()
    end
end

local function ApplyCVarsAndRefreshPlates()
    ns:ApplyCVars(false)
    ApplyAndRefreshPlates()
end

local function BuildOptionsPanel()
    if optionsPanel then
        return optionsPanel
    end

    local panel = CreateFrame("Frame")
    panel.name = "RG's Simple Nameplates"

    local scrollFrame = CreateFrame("ScrollFrame", nil, panel)
    scrollFrame:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -6)
    scrollFrame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, 6)
    scrollFrame:EnableMouseWheel(true)

    local content = CreateFrame("Frame", nil, scrollFrame)
    content:SetSize(600, 660)
    scrollFrame:SetScrollChild(content)

    scrollFrame:SetScript("OnMouseWheel", function(self, delta)
        local cur = self:GetVerticalScroll()
        local maxScroll = math.max(0, content:GetHeight() - self:GetHeight())
        local nextScroll = math.max(0, math.min(maxScroll, cur - (delta * 32)))
        self:SetVerticalScroll(nextScroll)
    end)

    -- Header
    local title = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", content, "TOPLEFT", 12, -10)
    title:SetText("RG's Simple Nameplates  |cff999999v" .. ns.VERSION .. "|r")

    local subtitle = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
    subtitle:SetText(string.format(
        "High-visibility plates (client max: %d yd) & color-coded NPC role subtitles. Slash: /wnp",
        ns:GetMaxClientNameplateDistance()
    ))
    subtitle:SetTextColor(0.78, 0.82, 0.88, 1)

    ----------------------------------------------------------------------------
    -- Left Column: Visibility, NPC Subtitles & Player/Enemy Features
    ----------------------------------------------------------------------------
    local leftX = 12
    local y = -54

    CreateSectionHeader(content, "Town NPCs & Subtitles", leftX, y)
    y = y - 22

    CreateCheckbox(
        content,
        "Friendly NPC Name-Only Mode",
        "Shows friendly town NPCs as clean Name + Role Subtitle without health bars (switches to full bar if in combat or injured).",
        "friendlyNPCNameOnly",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Show NPC Role Subtitles",
        "Scans and displays color-coded NPC subtitles such as <Weaponsmith>, <Blacksmithing Trainer>, and <Flight Master>.",
        "showNPCSubtitles",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Only Show Service Subtitles",
        "Only display subtitles for service NPCs (trainers, vendors, smiths, flight masters, innkeepers, bankers, auctioneers).",
        "showSubtitlesOnlyForServices",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Show Player Guild Names",
        "Displays <Guild Name> below player names on nameplates.",
        "showPlayerGuilds",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Enable Friendly NPC Nameplates",
        "Enables Blizzard friendly NPC nameplates (CVar nameplateShowFriendlyNPCs) in towns and open world.",
        "enableFriendlyNPCPlates",
        leftX,
        y,
        ApplyCVarsAndRefreshPlates
    )
    y = y - 34

    CreateSectionHeader(content, "Range & Long-Range World Names", leftX, y)
    y = y - 22

    CreateCheckbox(
        content,
        "Maximize Nameplate Distance",
        "Sets nameplateMaxDistance to the client ceiling (20 yd Classic Era, 41 yd TBC+/Retail) and enables nameplateShowAll.",
        "maximizeDistance",
        leftX,
        y,
        ApplyCVarsAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Disable Distance Shrink & Fade",
        "Keeps nameplates full-size and crisp all the way to the edge of nameplate range.",
        "disableDistanceFade",
        leftX,
        y,
        ApplyCVarsAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Crisp Long-Range World Names (>20 yd)",
        "Enables floating 3D world-name CVars for NPCs and players beyond nameplate range with a crisp WorldTextMinSize (4-6 avoids blurry scaling).",
        "boostWorldNames",
        leftX,
        y,
        ApplyCVarsAndRefreshPlates
    )
    y = y - 34

    CreateSectionHeader(content, "Combat & Nameplate Display", leftX, y)
    y = y - 22

    CreateCheckbox(
        content,
        "Class Color Players",
        "Colors player health bars and names by class.",
        "classColorPlayers",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Show Level & Elite/Rare Tag",
        "Displays difficulty-colored unit level and elite (+), rare (R), or boss (??) tags.",
        "showLevel",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Show Cast Bar",
        "Shows enemy and NPC spell cast / channel bars below health bars.",
        "showCastBar",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 24

    CreateCheckbox(
        content,
        "Highlight Current Target",
        "Adds a bright border, target arrows (> <), scale boost, and dims non-target nameplates.",
        "targetHighlight",
        leftX,
        y,
        ApplyAndRefreshPlates
    )
    y = y - 30

    -- Health Text Mode Cycler Button
    local hpModeBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    hpModeBtn:SetPoint("TOPLEFT", content, "TOPLEFT", leftX, y)
    hpModeBtn:SetSize(230, 24)
    hpModeBtn:SetScript("OnClick", function()
        if not ns.db then
            return
        end
        local cur = ns.db.showHealthText or "PERCENT"
        local nextIndex = 1
        for i = 1, #HEALTH_TEXT_MODES do
            if HEALTH_TEXT_MODES[i] == cur then
                nextIndex = (i % #HEALTH_TEXT_MODES) + 1
                break
            end
        end
        ns.db.showHealthText = HEALTH_TEXT_MODES[nextIndex]
        ns:RefreshOptionsUI()
        ApplyAndRefreshPlates()
    end)

    refreshCallbacks[#refreshCallbacks + 1] = function()
        if ns.db then
            local mode = ns.db.showHealthText or "PERCENT"
            hpModeBtn:SetText("Health Text: " .. (HEALTH_TEXT_LABELS[mode] or mode))
        end
    end

    ----------------------------------------------------------------------------
    -- Right Column: Sizing, Typography & Alpha Sliders
    ----------------------------------------------------------------------------
    local rightX = 305
    local ry = -54

    CreateSectionHeader(content, "Size, Fonts & Scaling", rightX, ry)
    ry = ry - 24

    CreateSlider(content, "Health Bar Width", "barWidth", 80, 200, 4, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Health Bar Height", "barHeight", 6, 24, 1, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Overall Plate Scale", "plateScale", 0.70, 1.50, 0.05, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Name Font Size", "nameFontSize", 8, 20, 1, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Subtitle Font Size", "subtitleFontSize", 8, 18, 1, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Health Font Size", "healthFontSize", 8, 16, 1, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Non-Target Alpha", "nonTargetAlpha", 0.25, 1.00, 0.05, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "Target Scale Boost", "targetScaleBoost", 1.00, 1.35, 0.02, rightX, ry, 250, ApplyAndRefreshPlates)
    ry = ry - 42

    CreateSlider(content, "World Name Min Size", "worldTextMinSize", 0, 14, 1, rightX, ry, 250, ApplyCVarsAndRefreshPlates)
    ry = ry - 48

    ----------------------------------------------------------------------------
    -- Bottom Area: Role Color Legend & Action Buttons
    ----------------------------------------------------------------------------
    local bottomY = -486
    CreateSectionHeader(content, "NPC Role Subtitle Colors", leftX, bottomY)

    local legendText = content:CreateFontString(nil, "ARTWORK")
    legendText:SetFont(FONT_PATH, 11, "OUTLINE")
    legendText:SetPoint("TOPLEFT", content, "TOPLEFT", leftX, bottomY - 22)
    legendText:SetWidth(555)
    legendText:SetJustifyH("LEFT")
    legendText:SetText(
        "|cffFFD100<Trainer>|r   "
        .. "|cffFF9933<Weaponsmith / Vendor / Repair>|r   "
        .. "|cff33D6FF<Flight Master / Innkeeper / Stable>|r\n"
        .. "|cffC78BFF<Banker / Auctioneer / Guild>|r   "
        .. "|cffB8E0D2<Guard / Other NPC>|r"
    )

    -- Action Buttons
    local btnY = bottomY - 64

    local applyBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    applyBtn:SetPoint("TOPLEFT", content, "TOPLEFT", leftX, btnY)
    applyBtn:SetSize(175, 26)
    applyBtn:SetText("Test / Re-apply CVars")
    applyBtn:SetScript("OnClick", function()
        ns:ApplyCVars(true)
        ApplyAndRefreshPlates()
    end)

    local resetDefaultsBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    resetDefaultsBtn:SetPoint("LEFT", applyBtn, "RIGHT", 10, 0)
    resetDefaultsBtn:SetSize(145, 26)
    resetDefaultsBtn:SetText("Reset Defaults")
    resetDefaultsBtn:SetScript("OnClick", function()
        ns:ResetDB()
        ns:RefreshOptionsUI()
        ns:ApplyCVars(false)
        ApplyAndRefreshPlates()
        ns:Print("Settings reset to defaults.")
    end)

    local resetCVarsBtn = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    resetCVarsBtn:SetPoint("LEFT", resetDefaultsBtn, "RIGHT", 10, 0)
    resetCVarsBtn:SetSize(165, 26)
    resetCVarsBtn:SetText("Reset Blizzard CVars")
    resetCVarsBtn:SetScript("OnClick", function()
        ns:RestoreDefaultCVars(true)
    end)

    panel:SetScript("OnShow", function()
        ns:RefreshOptionsUI()
    end)

    -- Register with modern Settings API (1.15.x / 10.x-12.x) or legacy InterfaceOptions
    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local rgParent = GetRGParentCategory()
        local category = (rgParent and Settings.RegisterCanvasLayoutSubcategory) and Settings.RegisterCanvasLayoutSubcategory(rgParent, panel, "Simple Nameplates") or Settings.RegisterCanvasLayoutCategory(panel, "RG's Simple Nameplates")
        if not rgParent then
            Settings.RegisterAddOnCategory(category)
        end
        if category and category.GetID then
            optionsCategoryID = category:GetID()
        elseif category then
            optionsCategoryID = category.ID
        end
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end

    optionsPanel = panel
    return panel
end

function ns:OpenOptions()
    if InCombatLockdown and InCombatLockdown() then
        self:Print("Cannot open the Blizzard Settings panel while in combat. Try again after combat.")
        return
    end
    BuildOptionsPanel()
    if Settings and Settings.OpenToCategory and optionsCategoryID then
        pcall(Settings.OpenToCategory, optionsCategoryID)
    elseif InterfaceOptionsFrame_OpenToCategory and optionsPanel then
        InterfaceOptionsFrame_OpenToCategory(optionsPanel)
        InterfaceOptionsFrame_OpenToCategory(optionsPanel)
    else
        self:Print("Settings panel is unavailable on this client. Use '/wnp status' or '/wnp help'.")
    end
end

--------------------------------------------------------------------------------
-- Slash Commands (/wnp and /wownameplates)
--------------------------------------------------------------------------------
local function PrintStatus()
    local db = ns.db
    if not db then
        return
    end
    local clientCap = ns:GetMaxClientNameplateDistance()
    local curDist = ns:SafeGetCVar("nameplateMaxDistance") or "?"
    local curFriendlyNPC = ns:SafeGetCVar("nameplateShowFriendlyNPCs") or "?"
    local curUnitNameNPC = ns:SafeGetCVar("UnitNameNPC") or "?"
    local curWorldMin = ns:SafeGetCVar("WorldTextMinSize") or "?"
    local activePlates = ns.GetActivePlateCount and ns:GetActivePlateCount() or 0
    local cachedNPCs = ns.GetSubtitleCacheCount and ns:GetSubtitleCacheCount() or 0

    ns:Print(string.format(
        "v%s | Client cap: %d yd | nameplateMaxDistance=%s | friendlyNPC=%s | UnitNameNPC=%s | WorldTextMinSize=%s",
        ns.VERSION,
        clientCap,
        tostring(curDist),
        tostring(curFriendlyNPC),
        tostring(curUnitNameNPC),
        tostring(curWorldMin)
    ))
    ns:Print(string.format(
        "NPC Name-Only: %s | Subtitles: %s (Services-only: %s) | World Names Boost: %s | Active plates: %d | Cached NPCs: %d",
        db.friendlyNPCNameOnly and "ON" or "OFF",
        db.showNPCSubtitles and "ON" or "OFF",
        db.showSubtitlesOnlyForServices and "ON" or "OFF",
        db.boostWorldNames and "ON" or "OFF",
        activePlates,
        cachedNPCs
    ))
end

local function PrintHelp()
    ns:Print("Commands (/wnp or /wownameplates):")
    ns:Print("  /wnp  or  /wnp options  -- Open Settings panel")
    ns:Print("  /wnp npcmode            -- Toggle Friendly NPC Name-Only mode")
    ns:Print("  /wnp subtitles          -- Toggle NPC role subtitles")
    ns:Print("  /wnp services           -- Toggle service-only subtitle filter")
    ns:Print("  /wnp worldnames         -- Toggle long-range floating world-name boost")
    ns:Print("  /wnp status             -- Show active CVars and addon state")
    ns:Print("  /wnp debug              -- Inspect CVars, plate count, and target plate state")
    ns:Print("  /wnp reset              -- Reset addon settings to defaults")
    ns:Print("  /wnp reset-cvars        -- Restore Blizzard default CVars")
end

local function HandleSlashCommand(msg)
    if not ns.db then
        ns:InitDB()
    end
    local cmd = string.lower((msg or ""):match("^%s*(%S*)") or "")

    if cmd == "" or cmd == "options" or cmd == "config" then
        ns:OpenOptions()
    elseif cmd == "npcmode" then
        ns.db.friendlyNPCNameOnly = not ns.db.friendlyNPCNameOnly
        ns:RefreshOptionsUI()
        ApplyAndRefreshPlates()
        ns:Print("Friendly NPC Name-Only mode: " .. (ns.db.friendlyNPCNameOnly and "|cff33ff66ON|r" or "|cffff5555OFF|r"))
    elseif cmd == "subtitles" then
        ns.db.showNPCSubtitles = not ns.db.showNPCSubtitles
        ns:RefreshOptionsUI()
        ApplyAndRefreshPlates()
        ns:Print("NPC role subtitles: " .. (ns.db.showNPCSubtitles and "|cff33ff66ON|r" or "|cffff5555OFF|r"))
    elseif cmd == "services" then
        ns.db.showSubtitlesOnlyForServices = not ns.db.showSubtitlesOnlyForServices
        ns:RefreshOptionsUI()
        ApplyAndRefreshPlates()
        ns:Print("Service-only subtitle filter: " .. (ns.db.showSubtitlesOnlyForServices and "|cff33ff66ON|r" or "|cffff5555OFF|r"))
    elseif cmd == "worldnames" then
        ns.db.boostWorldNames = not ns.db.boostWorldNames
        ns:RefreshOptionsUI()
        ns:ApplyCVars(true)
    elseif cmd == "reset" then
        ns:ResetDB()
        ns:RefreshOptionsUI()
        ns:ApplyCVars(false)
        ApplyAndRefreshPlates()
        ns:Print("Addon settings reset to defaults.")
    elseif cmd == "reset-cvars" then
        ns:RestoreDefaultCVars(true)
    elseif cmd == "status" then
        PrintStatus()
    elseif cmd == "debug" then
        if ns.PrintDebugInfo then
            ns:PrintDebugInfo()
        end
    elseif cmd == "help" then
        PrintHelp()
    else
        ns:Print("Unknown command '" .. cmd .. "'. Type /wnp help for options.")
    end
end

function ns:InitOptions()
    BuildOptionsPanel()
    SLASH_WOWNP1 = "/wnp"
    SLASH_WOWNP2 = "/wownameplates"
    SlashCmdList["WOWNP"] = HandleSlashCommand
end
