local _, ns = ...

local BAR_TEXTURE = "Interface\\TargetingFrame\\UI-StatusBar"
local FLAT_TEXTURE = "Interface\\Buttons\\WHITE8X8"
local FONT_PATH = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local RAID_ICON_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"

-- Weak tables avoid mutating Blizzard's protected plate / plate.UnitFrame with custom keys
local plateOverlays = setmetatable({}, { __mode = "k" })
local suppressedUnitFrames = setmetatable({}, { __mode = "k" })
local hookedUnitFrames = setmetatable({}, { __mode = "k" })
local unitToPlate = {}
local suppressingAlpha = false
local compactVisibleHooked = false

local VALID_GUID_TYPES = {
    Creature = true,
    Player = true,
    Pet = true,
    Vehicle = true,
}

-- Forward declarations for lifecycle helpers shared across hooks & frame scripts
local IsValidNameplateUnit
local ReleasePlateOverlay

local function GetSoftInteractPlate()
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return nil
    end
    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, "softinteract")
    if ok then
        return plate
    end
    return nil
end

--------------------------------------------------------------------------------
-- Formatting & Color Helpers (1.15.x + 12.x Secret-Value Safe)
--------------------------------------------------------------------------------
local function FormatShortNumber(value)
    if not value then
        return "0"
    end
    if value >= 1000000 then
        return string.format("%.1fm", value / 1000000)
    elseif value >= 1000 then
        return string.format("%.1fk", value / 1000)
    end
    return tostring(math.floor(value + 0.5))
end

local function GetLevelColor(level)
    if not level or level < 0 then
        return 1.00, 0.25, 0.25
    end
    if GetCreatureDifficultyColor then
        local c = GetCreatureDifficultyColor(level)
        if c then
            return c.r, c.g, c.b
        end
    end
    if GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(level)
        if c then
            return c.r, c.g, c.b
        end
    end
    return 1.00, 0.82, 0.00
end

local function GetUnitBarColor(unit, db)
    if UnitIsTapDenied then
        local tapped = UnitIsTapDenied(unit)
        if ns:CanAccess(tapped) and tapped then
            return 0.48, 0.48, 0.52
        end
    end

    local isPlayer = UnitIsPlayer(unit)
    if ns:CanAccess(isPlayer) and isPlayer then
        if db.classColorPlayers then
            local _, classToken = UnitClass(unit)
            if ns:CanAccess(classToken) and classToken then
                local classColors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
                local c = classColors and classColors[classToken]
                if c then
                    return c.r, c.g, c.b
                end
            end
        end
        local isFriend = UnitIsFriend("player", unit)
        if ns:CanAccess(isFriend) and isFriend then
            return 0.22, 0.78, 0.36
        end
        return 0.84, 0.20, 0.20
    end

    local reaction = UnitReaction(unit, "player")
    if ns:CanAccess(reaction) and reaction then
        if reaction <= 3 then
            return 0.84, 0.20, 0.20 -- Hostile / Unfriendly
        elseif reaction == 4 then
            return 0.92, 0.78, 0.18 -- Neutral
        else
            return 0.22, 0.78, 0.36 -- Friendly NPC
        end
    end

    local canAttack = UnitCanAttack("player", unit)
    if ns:CanAccess(canAttack) and canAttack then
        return 0.84, 0.20, 0.20
    end
    return 0.22, 0.78, 0.36
end

local function IsFriendlyTownNPC(unit)
    if not unit or not UnitExists(unit) then
        return false
    end
    local isPlayer = UnitIsPlayer(unit)
    if not ns:CanAccess(isPlayer) or isPlayer then
        return false
    end
    local canAttack = UnitCanAttack("player", unit)
    if not ns:CanAccess(canAttack) or canAttack then
        return false
    end
    local reaction = UnitReaction(unit, "player")
    if ns:CanAccess(reaction) and reaction then
        return reaction >= 5
    end
    local isFriend = UnitIsFriend("player", unit)
    return (ns:CanAccess(isFriend) and isFriend) and true or false
end

local function ShouldUseNameOnlyMode(unit, db)
    if not db.friendlyNPCNameOnly then
        return false
    end
    if not IsFriendlyTownNPC(unit) then
        return false
    end
    -- Switch friendly NPCs (e.g., guards or escorts) to full health bar during combat or when injured
    local inCombat = UnitAffectingCombat(unit)
    if ns:CanAccess(inCombat) and inCombat then
        return false
    end
    local curHP = UnitHealth(unit)
    local maxHP = UnitHealthMax(unit)
    if ns:CanAccess(curHP) and ns:CanAccess(maxHP) and curHP and maxHP and maxHP > 0 and curHP < maxHP then
        return false
    end
    return true
end

local function ApplyVerticalGloss(tex, topAlpha, bottomAlpha)
    tex:SetTexture(FLAT_TEXTURE)
    if CreateColor and tex.SetGradient then
        local ok = pcall(
            tex.SetGradient,
            tex,
            "VERTICAL",
            CreateColor(1, 1, 1, bottomAlpha),
            CreateColor(1, 1, 1, topAlpha)
        )
        if ok then
            return
        end
    end
    tex:SetColorTexture(1, 1, 1, (topAlpha + bottomAlpha) * 0.5)
end

local function ApplyVerticalShadow(tex, topAlpha, bottomAlpha)
    tex:SetTexture(FLAT_TEXTURE)
    if CreateColor and tex.SetGradient then
        local ok = pcall(
            tex.SetGradient,
            tex,
            "VERTICAL",
            CreateColor(0, 0, 0, bottomAlpha),
            CreateColor(0, 0, 0, topAlpha)
        )
        if ok then
            return
        end
    end
    tex:SetColorTexture(0, 0, 0, (topAlpha + bottomAlpha) * 0.5)
end

--------------------------------------------------------------------------------
-- Pixel-Crisp Edge-Texture Border Builder (No BackdropTemplate Required)
--------------------------------------------------------------------------------
local function CreateBorder(parent, thickness, offset, r, g, b, a, layer, subLevel)
    local border = {}
    local drawLayer = layer or "BORDER"
    local drawSub = subLevel or 0
    local inner = offset or 0
    local outer = inner + thickness

    local top = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    top:SetColorTexture(r, g, b, a)
    top:SetPoint("TOPLEFT", parent, "TOPLEFT", -outer, outer)
    top:SetPoint("TOPRIGHT", parent, "TOPRIGHT", outer, outer)
    top:SetHeight(thickness)

    local bottom = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    bottom:SetColorTexture(r, g, b, a)
    bottom:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -outer, -outer)
    bottom:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", outer, -outer)
    bottom:SetHeight(thickness)

    local left = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    left:SetColorTexture(r, g, b, a)
    left:SetPoint("TOPLEFT", parent, "TOPLEFT", -outer, inner)
    left:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -outer, -inner)
    left:SetWidth(thickness)

    local right = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    right:SetColorTexture(r, g, b, a)
    right:SetPoint("TOPRIGHT", parent, "TOPRIGHT", outer, inner)
    right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", outer, -inner)
    right:SetWidth(thickness)

    border.top = top
    border.bottom = bottom
    border.left = left
    border.right = right

    function border:SetShown(shown)
        top:SetShown(shown)
        bottom:SetShown(shown)
        left:SetShown(shown)
        right:SetShown(shown)
    end

    function border:SetColor(cr, cg, cb, ca)
        top:SetColorTexture(cr, cg, cb, ca)
        bottom:SetColorTexture(cr, cg, cb, ca)
        left:SetColorTexture(cr, cg, cb, ca)
        right:SetColorTexture(cr, cg, cb, ca)
    end

    return border
end

--------------------------------------------------------------------------------
-- Unit & Plate Validation (Reject GameObjects, Soft-Interact Crates, Corpses, PRD)
--------------------------------------------------------------------------------
IsValidNameplateUnit = function(unitToken, plate)
    if not ns:CanAccess(unitToken) or type(unitToken) ~= "string" then
        return false
    end
    -- Only accept real nameplate unit tokens (never "softinteract", "player", "target", etc.)
    if not unitToken:match("^nameplate%d+$") then
        return false
    end
    -- GameObjects (quest crates, herbs, chests, mailboxes) fail UnitExists
    if not UnitExists(unitToken) then
        return false
    end
    -- Verify the plate still belongs to this unitToken
    if plate and C_NamePlate and C_NamePlate.GetNamePlateForUnit then
        local currentPlate = C_NamePlate.GetNamePlateForUnit(unitToken)
        if currentPlate ~= plate then
            return false
        end
    end
    -- Never replace Blizzard's Personal Resource Display
    local isSelf = UnitIsUnit(unitToken, "player")
    if ns:CanAccess(isSelf) and isSelf then
        return false
    end
    -- Reject GameObjects on client builds where UnitIsGameObject exists
    if UnitIsGameObject then
        local isGO = UnitIsGameObject(unitToken)
        if ns:CanAccess(isGO) and isGO then
            return false
        end
    end
    -- Reject non-unit GUID types (GameObject, Item, Corpse, Vignette, Widget, etc.)
    -- Note: if GUID is a 12.x Secret Value, allow it so live combat units are never hidden.
    local guid = UnitGUID(unitToken)
    if ns:CanAccess(guid) and type(guid) == "string" then
        local guidType = guid:match("^(%a+)%-")
        if guidType and not VALID_GUID_TYPES[guidType] then
            return false
        end
    end
    -- Reject dead/lootable corpses (e.g., soft-interact lootable mob corpses)
    if UnitIsDead then
        local isDead = UnitIsDead(unitToken)
        if ns:CanAccess(isDead) and isDead then
            local isFeign = UnitIsFeignDeath and UnitIsFeignDeath(unitToken)
            if not (ns:CanAccess(isFeign) and isFeign) then
                return false
            end
        end
    end
    -- Reject 0-maxHP non-unit/object/widget frames when maxHP is accessible (non-secret)
    local maxHP = UnitHealthMax(unitToken)
    if ns:CanAccess(maxHP) and (type(maxHP) ~= "number" or maxHP <= 0) then
        return false
    end
    -- Reject non-unit objects that have no reaction, cannot be attacked, and are not friendly
    local reaction = UnitReaction(unitToken, "player")
    local canAttack = UnitCanAttack("player", unitToken)
    local isFriend = UnitIsFriend("player", unitToken)
    if ns:CanAccess(reaction) and ns:CanAccess(canAttack) and ns:CanAccess(isFriend) then
        if reaction == nil and not canAttack and not isFriend then
            return false
        end
    end
    -- If this plate is the soft-interact target and it's a friendly NPC while friendly NPC
    -- nameplates are disabled, let Blizzard's SoftTargetFrame render cleanly without a bar.
    local isSoftInteract = false
    if UnitIsUnit then
        local okEq, softEq = pcall(UnitIsUnit, unitToken, "softinteract")
        if okEq and ns:CanAccess(softEq) and softEq then
            isSoftInteract = true
        end
    end
    if not isSoftInteract and plate then
        local softPlate = GetSoftInteractPlate()
        if softPlate and softPlate == plate then
            isSoftInteract = true
        end
    end
    if isSoftInteract then
        local isPlayer = UnitIsPlayer(unitToken)
        local isPlayerClean = (ns:CanAccess(isPlayer) and isPlayer) and true or false
        if not isPlayerClean and IsFriendlyTownNPC(unitToken) then
            local showFriendlyNPCs = ns:SafeGetCVar("nameplateShowFriendlyNPCs")
            local showFriends = ns:SafeGetCVar("nameplateShowFriends")
            if showFriendlyNPCs == "0" or showFriends == "0" then
                return false
            end
        end
    end

    return true
end

--------------------------------------------------------------------------------
-- Combat-Safe Blizzard UnitFrame Suppression
--------------------------------------------------------------------------------
local function ShouldKeepUnitFrameSuppressed(uf)
    if not uf or not suppressedUnitFrames[uf] or uf:IsForbidden() then
        return false
    end
    local parentPlate = uf.GetParent and uf:GetParent() or nil
    if parentPlate and not parentPlate:IsForbidden() then
        local overlay = plateOverlays[parentPlate]
        if not overlay or not overlay:IsShown() or not overlay.unit or not IsValidNameplateUnit(overlay.unit, parentPlate) then
            ReleasePlateOverlay(parentPlate, overlay and overlay.unit)
            return false
        end
    end
    return true
end

local function EnsureCompactVisibleHook()
    if compactVisibleHooked then
        return
    end
    if type(CompactUnitFrame_UpdateVisible) == "function" then
        compactVisibleHooked = true
        hooksecurefunc("CompactUnitFrame_UpdateVisible", function(frame)
            if ShouldKeepUnitFrameSuppressed(frame) then
                suppressingAlpha = true
                frame:SetAlpha(0)
                suppressingAlpha = false
            end
        end)
    end
end

local function SuppressBlizzardUnitFrame(plate, suppress)
    if not plate or plate:IsForbidden() then
        return
    end
    local uf = plate.UnitFrame
    if not uf or uf:IsForbidden() then
        return
    end

    EnsureCompactVisibleHook()

    if not hookedUnitFrames[uf] then
        hookedUnitFrames[uf] = true
        hooksecurefunc(uf, "SetAlpha", function(self, alpha)
            if suppressingAlpha then
                return
            end
            if not suppressedUnitFrames[self] or self:IsForbidden() then
                return
            end
            if not ns:CanAccess(alpha) or alpha ~= 0 then
                if ShouldKeepUnitFrameSuppressed(self) then
                    suppressingAlpha = true
                    self:SetAlpha(0)
                    suppressingAlpha = false
                end
            end
        end)
        hooksecurefunc(uf, "Show", function(self)
            if ShouldKeepUnitFrameSuppressed(self) then
                suppressingAlpha = true
                self:SetAlpha(0)
                suppressingAlpha = false
            end
        end)
    end

    if suppress then
        suppressedUnitFrames[uf] = true
        suppressingAlpha = true
        uf:SetAlpha(0)
        suppressingAlpha = false
    else
        suppressedUnitFrames[uf] = nil
        suppressingAlpha = true
        uf:SetAlpha(1)
        suppressingAlpha = false
    end
end

--------------------------------------------------------------------------------
-- Custom Overlay Frame Construction (Non-Protected & Click-Through)
--------------------------------------------------------------------------------
local function CastBarOnUpdate(castBar)
    if not castBar.casting and not castBar.channeling then
        castBar:Hide()
        return
    end

    local nowMS = GetTime() * 1000
    local startMS = castBar.startTimeMS or 0
    local endMS = castBar.endTimeMS or 0

    if nowMS >= endMS or endMS <= startMS then
        castBar.casting = false
        castBar.channeling = false
        castBar:SetScript("OnUpdate", nil)
        castBar:Hide()
        return
    end

    local duration = (endMS - startMS) / 1000
    local remaining = (endMS - nowMS) / 1000
    if castBar.channeling then
        castBar:SetValue(remaining)
    else
        castBar:SetValue(duration - remaining)
    end
    castBar.timeText:SetText(string.format("%.1f", math.max(0, remaining)))
end

local function StopCastBar(overlay)
    local cb = overlay.castBar
    if not cb then
        return
    end
    cb.casting = false
    cb.channeling = false
    cb.startTimeMS = nil
    cb.endTimeMS = nil
    cb:SetScript("OnUpdate", nil)
    if cb.spellText then
        cb.spellText:SetText("")
    end
    if cb.timeText then
        cb.timeText:SetText("")
    end
    cb:Hide()
end

local function ResetOverlayVisuals(overlay)
    if not overlay then
        return
    end
    overlay.isNameOnly = false
    StopCastBar(overlay)
    if overlay.auraContainer then overlay.auraContainer:Hide() end

    if overlay.nameText then
        overlay.nameText:SetText("")
    end
    if overlay.levelText then
        overlay.levelText:SetText("")
        overlay.levelText:Hide()
    end
    if overlay.subtitleText then
        overlay.subtitleText:SetText("")
        overlay.subtitleText:Hide()
    end
    if overlay.questText then
        overlay.questText:SetText("")
        overlay.questText:Hide()
    end
    if overlay.healthText then
        overlay.healthText:SetText("")
        overlay.healthText:Hide()
    end
    if overlay.healthBar then
        overlay.healthBar:SetMinMaxValues(0, 1)
        overlay.healthBar:SetValue(0)
        overlay.healthBar:Hide()
    end
    if overlay.targetBorder then
        overlay.targetBorder:SetShown(false)
    end
    if overlay.targetArrowLeft then
        overlay.targetArrowLeft:Hide()
    end
    if overlay.targetArrowRight then
        overlay.targetArrowRight:Hide()
    end
    if overlay.raidIcon then
        overlay.raidIcon:Hide()
    end
    overlay:SetAlpha(1)
    overlay:SetScale(1)
    if overlay.baseFrameLevel then
        overlay:SetFrameLevel(overlay.baseFrameLevel)
    end
end

ReleasePlateOverlay = function(plate, expectedUnit)
    if expectedUnit and (not plate or unitToPlate[expectedUnit] == plate) then
        unitToPlate[expectedUnit] = nil
    end

    if not plate or plate:IsForbidden() then
        return
    end

    -- Always restore Blizzard's UnitFrame (and SoftTargetFrame) before hiding overlay
    SuppressBlizzardUnitFrame(plate, false)

    local overlay = plateOverlays[plate]
    if overlay and overlay.unit and unitToPlate[overlay.unit] == plate then
        unitToPlate[overlay.unit] = nil
    end
    for u, p in pairs(unitToPlate) do
        if p == plate then
            unitToPlate[u] = nil
        end
    end

    if not overlay then
        return
    end

    overlay.unit = nil
    if overlay.releasing then
        return
    end
    overlay.releasing = true
    ResetOverlayVisuals(overlay)
    overlay:Hide()
    overlay.releasing = false
end

local function EnsureAuraContainerLoaded()
    if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.LoadAddOn then
        local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, "Blizzard_AuraContainer")
        if not (ok and loaded) then
            pcall(C_AddOns.LoadAddOn, "Blizzard_AuraContainer")
        end
    end
end

local auraDurationFormatter = nil
local function GetAuraDurationFormatter()
    if auraDurationFormatter ~= nil then return auraDurationFormatter end
    if C_StringUtil and C_StringUtil.CreateNumericRuleFormatter and Enum and Enum.NumericRuleFormatRounding then
        local ok, fmt = pcall(C_StringUtil.CreateNumericRuleFormatter)
        if ok and fmt and fmt.SetBreakpoints then
            local okB = pcall(fmt.SetBreakpoints, fmt, {
                { threshold = 0, format = "%d", step = 1, rounding = Enum.NumericRuleFormatRounding.Up },
                { threshold = 60, format = ">60", step = 60, rounding = Enum.NumericRuleFormatRounding.Down },
            })
            if okB then
                auraDurationFormatter = fmt
                return fmt
            end
        end
    end
    auraDurationFormatter = false
    return false
end

local function InitPlateDebuffButton(button)
    button:SetSize(20, 20)
    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(button)
    bg:SetTexture("Interface\\BUTTONS\\WHITE8X8")
    bg:SetVertexColor(0.85, 0.22, 0.22, 0.95)
    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", button, "TOPLEFT", 1, -1)
    icon:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -1, 1)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    pcall(button.SetIcon, button, icon)
    local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cd:SetAllPoints(icon)
    cd:SetReverse(true)
    local durFmt = GetAuraDurationFormatter()
    if durFmt and button.SetDurationText then
        cd:SetHideCountdownNumbers(true)
        pcall(button.SetDurationCooldown, button, cd)
        local dt = cd:CreateFontString(nil, "OVERLAY")
        dt:SetFont(FONT_PATH, 9, "OUTLINE")
        dt:SetPoint("CENTER", button, "CENTER", 0, 0)
        dt:SetTextColor(1, 1, 1, 1)
        pcall(button.SetDurationText, button, dt, { textFormatter = durFmt })
    else
        cd:SetHideCountdownNumbers(false)
        if cd.GetRegions then
            local r = cd:GetRegions()
            if r and r.SetFont then pcall(r.SetFont, r, FONT_PATH, 9, "OUTLINE") end
        end
        pcall(button.SetDurationCooldown, button, cd)
    end
    local count = button:CreateFontString(nil, "OVERLAY")
    count:SetFont(FONT_PATH, 9, "OUTLINE")
    count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 1)
    count:SetTextColor(1, 1, 1, 1)
    if button.SetApplicationCount then
        pcall(button.SetApplicationCount, button, count, {})
    end
end

local function CreateOverlayAuraContainer(overlay, hb)
    EnsureAuraContainerLoaded()
    local okC, container = pcall(CreateFrame, "AuraContainer", nil, overlay, "CustomAuraContainerTemplate")
    if not okC or not container then
        return nil
    end
    container:SetPoint("BOTTOMLEFT", hb, "TOPLEFT", 0, 16)
    container:SetSize(1, 1)
    container:SetFrameLevel((overlay:GetFrameLevel() or 1) + 4)
    if container.AddAuraGroup then
        pcall(container.AddAuraGroup, container, "debuffs", "HARMFUL|PLAYER", {
            maxFrameCount = 8,
            initializeFrame = InitPlateDebuffButton,
        })
    end
    container:Hide()
    return container
end


local function CreateOverlay(plate)
    local overlay = CreateFrame("Frame", nil, plate)
    overlay:EnableMouse(false)
    if overlay.SetIgnoreParentAlpha then
        overlay:SetIgnoreParentAlpha(false)
    end
    overlay:SetPoint("CENTER", plate, "CENTER", 0, 0)
    overlay:SetSize(156, 50)
    overlay:SetAlpha(1)
    overlay:Hide()

    -- Health Bar
    local hb = CreateFrame("StatusBar", nil, overlay)
    hb:EnableMouse(false)
    hb:SetStatusBarTexture(BAR_TEXTURE)
    hb:SetPoint("CENTER", overlay, "CENTER", 0, 0)
    hb:SetSize(132, 13)
    hb:SetMinMaxValues(0, 1)
    hb:SetValue(1)
    overlay.auraContainer = CreateOverlayAuraContainer(overlay, hb)

    local hbBg = hb:CreateTexture(nil, "BACKGROUND")
    hbBg:SetAllPoints(hb)
    hbBg:SetColorTexture(0.08, 0.08, 0.10, 0.85)

    -- Subtle top gloss highlight + bottom shadow for clean modern depth
    local hbGloss = hb:CreateTexture(nil, "ARTWORK", nil, 1)
    hbGloss:SetPoint("TOPLEFT", hb, "TOPLEFT", 0, 0)
    hbGloss:SetPoint("TOPRIGHT", hb, "TOPRIGHT", 0, 0)
    hbGloss:SetHeight(6)
    ApplyVerticalGloss(hbGloss, 0.16, 0.02)

    local hbShadow = hb:CreateTexture(nil, "ARTWORK", nil, 1)
    hbShadow:SetPoint("BOTTOMLEFT", hb, "BOTTOMLEFT", 0, 0)
    hbShadow:SetPoint("BOTTOMRIGHT", hb, "BOTTOMRIGHT", 0, 0)
    hbShadow:SetHeight(3)
    ApplyVerticalShadow(hbShadow, 0.0, 0.24)

    -- Crisp 1px solid black outer border
    hb.border = CreateBorder(hb, 1, 0, 0.00, 0.00, 0.00, 0.96, "OVERLAY", 1)

    -- Crisp 1px bright warm-white/gold outer target glow (outside the 1px black hairline)
    local targetBorder = CreateBorder(hb, 1, 1, 1.00, 0.95, 0.72, 0.95, "OVERLAY", 2)
    targetBorder:SetShown(false)

    -- Health Text
    local healthText = hb:CreateFontString(nil, "OVERLAY")
    healthText:SetFont(FONT_PATH, 9, "OUTLINE")
    healthText:SetPoint("CENTER", hb, "CENTER", 0, 0)
    healthText:SetTextColor(0.97, 0.97, 0.98, 1)
    healthText:SetShadowOffset(1, -1)
    healthText:SetShadowColor(0, 0, 0, 0.85)

    -- Unit Name Text (separate from levelText so secret UnitName strings render cleanly)
    local nameText = overlay:CreateFontString(nil, "OVERLAY")
    nameText:SetFont(FONT_PATH, 11, "OUTLINE")
    nameText:SetJustifyH("CENTER")
    nameText:SetWordWrap(false)
    nameText:SetShadowOffset(1, -1)
    nameText:SetShadowColor(0, 0, 0, 0.90)

    -- Compact Difficulty-Colored Level + Elite/Rare Tag
    local levelText = overlay:CreateFontString(nil, "OVERLAY")
    levelText:SetFont(FONT_PATH, 10, "OUTLINE")
    levelText:SetJustifyH("RIGHT")
    levelText:SetWordWrap(false)
    levelText:SetShadowOffset(1, -1)
    levelText:SetShadowColor(0, 0, 0, 0.90)
    levelText:Hide()

    -- Subtitle / Role / Guild Text
    local subtitleText = overlay:CreateFontString(nil, "OVERLAY")
    subtitleText:SetFont(FONT_PATH, 10, "OUTLINE")
    subtitleText:SetJustifyH("CENTER")
    subtitleText:SetWordWrap(false)
    subtitleText:SetShadowOffset(1, -1)
    subtitleText:SetShadowColor(0, 0, 0, 0.90)
    subtitleText:Hide()

    -- Crisp Target Chevrons (>  <)
    local targetArrowLeft = overlay:CreateFontString(nil, "OVERLAY")
    targetArrowLeft:SetFont(FONT_PATH, 12, "OUTLINE")
    targetArrowLeft:SetText(">")
    targetArrowLeft:SetTextColor(1.00, 0.88, 0.32, 1)
    targetArrowLeft:SetShadowOffset(1, -1)
    targetArrowLeft:SetShadowColor(0, 0, 0, 0.90)
    targetArrowLeft:Hide()

    local targetArrowRight = overlay:CreateFontString(nil, "OVERLAY")
    targetArrowRight:SetFont(FONT_PATH, 12, "OUTLINE")
    targetArrowRight:SetText("<")
    targetArrowRight:SetTextColor(1.00, 0.88, 0.32, 1)
    targetArrowRight:SetShadowOffset(1, -1)
    targetArrowRight:SetShadowColor(0, 0, 0, 0.90)
    targetArrowRight:Hide()

    -- Raid Target Icon
    local raidIcon = overlay:CreateTexture(nil, "OVERLAY")
    raidIcon:SetSize(16, 16)
    raidIcon:SetTexture(RAID_ICON_TEXTURE)
    raidIcon:Hide()

    -- Cast Bar (neatly tucked 2px below the health bar)
    local cb = CreateFrame("StatusBar", nil, overlay)
    cb:EnableMouse(false)
    cb:SetStatusBarTexture(BAR_TEXTURE)
    cb:SetSize(132, 10)
    cb:SetMinMaxValues(0, 1)
    cb:SetValue(0)
    cb:Hide()

    local cbBg = cb:CreateTexture(nil, "BACKGROUND")
    cbBg:SetAllPoints(cb)
    cbBg:SetColorTexture(0.08, 0.08, 0.10, 0.88)

    local cbGloss = cb:CreateTexture(nil, "ARTWORK", nil, 1)
    cbGloss:SetPoint("TOPLEFT", cb, "TOPLEFT", 0, 0)
    cbGloss:SetPoint("TOPRIGHT", cb, "TOPRIGHT", 0, 0)
    cbGloss:SetHeight(4)
    ApplyVerticalGloss(cbGloss, 0.14, 0.02)

    cb.border = CreateBorder(cb, 1, 0, 0.00, 0.00, 0.00, 0.96, "OVERLAY", 1)

    local iconFrame = CreateFrame("Frame", nil, cb)
    iconFrame:EnableMouse(false)
    iconFrame:SetSize(12, 12)
    iconFrame:SetPoint("RIGHT", cb, "LEFT", -2, 0)
    iconFrame.border = CreateBorder(iconFrame, 1, 0, 0.00, 0.00, 0.00, 0.96, "OVERLAY", 1)

    local cbIcon = iconFrame:CreateTexture(nil, "ARTWORK")
    cbIcon:SetAllPoints(iconFrame)
    cbIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local cbSpellText = cb:CreateFontString(nil, "OVERLAY")
    cbSpellText:SetFont(FONT_PATH, 9, "OUTLINE")
    cbSpellText:SetPoint("LEFT", cb, "LEFT", 3, 0)
    cbSpellText:SetPoint("RIGHT", cb, "RIGHT", -28, 0)
    cbSpellText:SetJustifyH("LEFT")
    cbSpellText:SetWordWrap(false)
    cbSpellText:SetTextColor(0.98, 0.98, 0.98, 1)
    cbSpellText:SetShadowOffset(1, -1)
    cbSpellText:SetShadowColor(0, 0, 0, 0.85)

    local cbTimeText = cb:CreateFontString(nil, "OVERLAY")
    cbTimeText:SetFont(FONT_PATH, 9, "OUTLINE")
    cbTimeText:SetPoint("RIGHT", cb, "RIGHT", -3, 0)
    cbTimeText:SetJustifyH("RIGHT")
    cbTimeText:SetTextColor(0.98, 0.98, 0.98, 1)
    cbTimeText:SetShadowOffset(1, -1)
    cbTimeText:SetShadowColor(0, 0, 0, 0.85)

    cb.iconFrame = iconFrame
    cb.icon = cbIcon
    cb.spellText = cbSpellText
    cb.timeText = cbTimeText

    overlay.healthBar = hb
    overlay.healthGloss = hbGloss
    overlay.healthShadow = hbShadow
    overlay.targetBorder = targetBorder
    overlay.healthText = healthText
    overlay.nameText = nameText
    overlay.levelText = levelText
    local questText = overlay:CreateFontString(nil, "OVERLAY")
    questText:SetFont(FONT_PATH, 10, "OUTLINE")
    questText:SetJustifyH("LEFT")
    questText:SetWordWrap(false)
    questText:SetShadowOffset(1, -1)
    questText:SetShadowColor(0, 0, 0, 0.90)
    questText:SetTextColor(1.00, 0.86, 0.25, 1)
    questText:Hide()
    overlay.questText = questText
    overlay.subtitleText = subtitleText
    overlay.targetArrowLeft = targetArrowLeft
    overlay.targetArrowRight = targetArrowRight
    overlay.raidIcon = raidIcon
    overlay.castBar = cb
    overlay.baseFrameLevel = (plate:GetFrameLevel() or 1) + 8
    overlay:SetFrameLevel(overlay.baseFrameLevel)

    -- Lifecycle guards: if Blizzard hides or re-shows a pooled NamePlate without a valid unit
    -- (e.g., recycling a mob plate for a soft-interact GameObject crate), immediately wipe & hide.
    overlay:SetScript("OnHide", function(self)
        if self.releasing or plate:IsForbidden() then
            return
        end
        if not plate:IsShown() then
            if not self.unit or not IsValidNameplateUnit(self.unit, plate) then
                ReleasePlateOverlay(plate, self.unit)
            end
        end
    end)

    overlay:SetScript("OnShow", function(self)
        if self.releasing or self.updating or plate:IsForbidden() then
            return
        end
        if not self.unit or not IsValidNameplateUnit(self.unit, plate) then
            ReleasePlateOverlay(plate, self.unit)
        end
    end)

    -- Store exclusively in our weak table; never write custom keys onto Blizzard's plate frame
    plateOverlays[plate] = overlay
    return overlay
end

--------------------------------------------------------------------------------
-- Overlay Update Functions (1.15.x + 12.x Secret-Value Safe)
--------------------------------------------------------------------------------
local function SetSecretHealthText(healthText, unit, curHP, mode)
    if mode == "CURRENT" then
        if AbbreviateNumbers then
            local ok, abbr = pcall(AbbreviateNumbers, curHP)
            if ok and abbr ~= nil then
                healthText:SetText(abbr)
                healthText:Show()
                return
            end
        end
        local ok = pcall(healthText.SetFormattedText, healthText, "%s", curHP)
        if ok then
            healthText:Show()
        else
            healthText:SetText("")
            healthText:Hide()
        end
        return
    end

    -- PERCENT or BOTH using Blizzard's 12.x secret-safe UnitHealthPercent + CurveConstants.ScaleTo100
    local pctVal = nil
    if UnitHealthPercent then
        if CurveConstants and CurveConstants.ScaleTo100 then
            local ok, v = pcall(UnitHealthPercent, unit, true, CurveConstants.ScaleTo100)
            if ok and v ~= nil then
                pctVal = v
            else
                ok, v = pcall(UnitHealthPercent, unit, false, CurveConstants.ScaleTo100)
                if ok and v ~= nil then
                    pctVal = v
                end
            end
        else
            local ok, v = pcall(UnitHealthPercent, unit)
            if ok and v ~= nil then
                pctVal = v
            end
        end
    end

    if mode == "BOTH" and pctVal ~= nil and AbbreviateNumbers then
        local okAbbr, abbr = pcall(AbbreviateNumbers, curHP)
        if okAbbr and abbr ~= nil then
            local okFmt = pcall(healthText.SetFormattedText, healthText, "%s (%.0f%%)", abbr, pctVal)
            if okFmt then
                healthText:Show()
                return
            end
        end
    end

    if pctVal ~= nil then
        local okFmt = pcall(healthText.SetFormattedText, healthText, "%.0f%%", pctVal)
        if okFmt then
            healthText:Show()
            return
        end
    end

    healthText:SetText("")
    healthText:Hide()
end

local function UpdateHealth(overlay, unit, db)
    local curHP = UnitHealth(unit)
    local maxHP = UnitHealthMax(unit)
    local hb = overlay.healthBar

    local isSecretHP = (not ns:CanAccess(curHP)) or (not ns:CanAccess(maxHP))
    if isSecretHP then
        -- StatusBar natively accepts secret values in WoW 12.0+
        hb:SetMinMaxValues(0, maxHP)
        hb:SetValue(curHP)
    else
        curHP = curHP or 0
        maxHP = (maxHP and maxHP > 0) and maxHP or 1
        hb:SetMinMaxValues(0, maxHP)
        hb:SetValue(curHP)
    end

    local r, g, b = GetUnitBarColor(unit, db)
    hb:SetStatusBarColor(r, g, b, 1)

    local mode = db.showHealthText or "PERCENT"
    if mode == "NONE" then
        overlay.healthText:SetText("")
        overlay.healthText:Hide()
        return
    end

    if isSecretHP then
        SetSecretHealthText(overlay.healthText, unit, curHP, mode)
    else
        local pct = math.floor((curHP / maxHP) * 100 + 0.5)
        if mode == "PERCENT" then
            overlay.healthText:SetText(pct .. "%")
        elseif mode == "CURRENT" then
            overlay.healthText:SetText(FormatShortNumber(curHP))
        elseif mode == "BOTH" then
            overlay.healthText:SetText(string.format("%s (%d%%)", FormatShortNumber(curHP), pct))
        else
            overlay.healthText:SetText(pct .. "%")
        end
        overlay.healthText:Show()
    end
end

local function UpdateRaidIcon(overlay, unit)
    local index = GetRaidTargetIndex and GetRaidTargetIndex(unit)
    if ns:CanAccess(index) and type(index) == "number" and index >= 1 and index <= 8 then
        if SetRaidTargetIconTexture then
            SetRaidTargetIconTexture(overlay.raidIcon, index)
        else
            local col = (index - 1) % 4
            local row = math.floor((index - 1) / 4)
            overlay.raidIcon:SetTexCoord(col * 0.25, (col + 1) * 0.25, row * 0.25, (row + 1) * 0.25)
        end
        overlay.raidIcon:Show()
    else
        overlay.raidIcon:Hide()
    end
end

local function UpdateCastBar(overlay, unit, db)
    local cb = overlay.castBar
    if not db.showCastBar or not unit or not UnitExists(unit) then
        StopCastBar(overlay)
        return
    end

    local name, texture, startTimeMS, endTimeMS, notInterruptible
    local isChannel = false

    if UnitCastingInfo then
        local cName, _, cTex, cStart, cEnd, _, _, cNotInt = UnitCastingInfo(unit)
        if ns:IsSecret(cName) or cName ~= nil then
            name, texture, startTimeMS, endTimeMS, notInterruptible = cName, cTex, cStart, cEnd, cNotInt
        end
    end
    if not ns:IsSecret(name) and name == nil and UnitChannelInfo then
        local chName, _, chTex, chStart, chEnd, _, chNotInt = UnitChannelInfo(unit)
        if ns:IsSecret(chName) or chName ~= nil then
            name, texture, startTimeMS, endTimeMS, notInterruptible = chName, chTex, chStart, chEnd, chNotInt
            isChannel = true
        end
    end

    if not ns:IsSecret(name) and name == nil then
        StopCastBar(overlay)
        return
    end

    -- Bar color: amber (interruptible), azure (channel), muted crimson-gray (non-interruptible)
    if ns:CanAccess(notInterruptible) and notInterruptible then
        cb:SetStatusBarColor(0.68, 0.34, 0.36, 1)
    elseif isChannel then
        cb:SetStatusBarColor(0.26, 0.72, 0.96, 1)
    else
        cb:SetStatusBarColor(0.96, 0.70, 0.14, 1)
    end

    -- Icon (SetTexture accepts secret texture IDs in 12.x; avoid boolean test if secret)
    if ns:IsSecret(texture) or texture ~= nil then
        cb.icon:SetTexture(texture)
        cb.iconFrame:Show()
    else
        cb.iconFrame:Hide()
    end

    -- Spell name (FontString:SetText accepts secret strings natively)
    cb.spellText:SetText(name)

    -- Timing: exact OnUpdate when start/end are accessible; native duration object fallback if secret
    if ns:CanAccess(startTimeMS) and ns:CanAccess(endTimeMS)
        and type(startTimeMS) == "number" and type(endTimeMS) == "number"
        and endTimeMS > startTimeMS
    then
        local duration = (endTimeMS - startTimeMS) / 1000
        cb.casting = not isChannel
        cb.channeling = isChannel
        cb.startTimeMS = startTimeMS
        cb.endTimeMS = endTimeMS

        cb:SetMinMaxValues(0, duration)
        CastBarOnUpdate(cb)
        cb:SetScript("OnUpdate", CastBarOnUpdate)
        cb:Show()
    else
        cb.casting = false
        cb.channeling = false
        cb:SetScript("OnUpdate", nil)
        cb.timeText:SetText("")

        local durationObj = nil
        if isChannel and UnitChannelDuration then
            local ok, d = pcall(UnitChannelDuration, unit)
            if ok then
                durationObj = d
            end
        elseif (not isChannel) and UnitCastingDuration then
            local ok, d = pcall(UnitCastingDuration, unit)
            if ok then
                durationObj = d
            end
        end

        if durationObj and cb.SetTimerDuration then
            local ok = pcall(cb.SetTimerDuration, cb, durationObj)
            if ok then
                cb:Show()
                return
            end
        end

        -- Fallback: show static cast bar with spell name if timing is fully secret
        cb:SetMinMaxValues(0, 1)
        cb:SetValue(1)
        cb:Show()
    end
end

local function UpdateTargetState(overlay, unit, db)
    local hasTarget = UnitExists("target")
    local isTarget = false
    if hasTarget then
        local eq = UnitIsUnit(unit, "target")
        if ns:CanAccess(eq) and eq then
            isTarget = true
        end
    end
    local baseScale = db.plateScale or 1.0

    if isTarget then
        overlay:SetAlpha(1.0)
        if db.targetHighlight then
            local boost = db.targetScaleBoost or 1.06
            overlay:SetScale(baseScale * boost)
            overlay.targetBorder:SetShown(not overlay.isNameOnly)
            overlay.targetArrowLeft:Show()
            overlay.targetArrowRight:Show()
            overlay:SetFrameLevel((overlay.baseFrameLevel or 10) + 18)
        else
            overlay:SetScale(baseScale)
            overlay.targetBorder:SetShown(false)
            overlay.targetArrowLeft:Hide()
            overlay.targetArrowRight:Hide()
            overlay:SetFrameLevel(overlay.baseFrameLevel or 10)
        end
    else
        overlay:SetScale(baseScale)
        overlay.targetBorder:SetShown(false)
        overlay.targetArrowLeft:Hide()
        overlay.targetArrowRight:Hide()
        overlay:SetFrameLevel(overlay.baseFrameLevel or 10)

        if hasTarget and db.targetHighlight then
            overlay:SetAlpha(db.nonTargetAlpha or 0.82)
        else
            overlay:SetAlpha(1.0)
        end
    end
end

local function ResolveSubtitle(unit, db)
    local isPlayer = UnitIsPlayer(unit)
    if ns:CanAccess(isPlayer) and isPlayer then
        if not db.showPlayerGuilds then
            return nil, nil
        end
        local guildName = GetGuildInfo and GetGuildInfo(unit)
        if ns:CanAccess(guildName) and type(guildName) == "string" and guildName ~= "" then
            return "<" .. guildName .. ">", { r = 0.72, g = 0.78, b = 0.86 }
        end
        return nil, nil
    end

    if not db.showNPCSubtitles then
        return nil, nil
    end

    local subtitle = ns:GetNPCSubtitle(unit)
    if not ns:CanAccess(subtitle) or type(subtitle) ~= "string" or subtitle == "" then
        return nil, nil
    end

    local _, catInfo = ns:ClassifySubtitle(subtitle)
    if db.showSubtitlesOnlyForServices and not catInfo.isService then
        return nil, nil
    end
    return "<" .. subtitle .. ">", catInfo
end

local function UpdateLevelTag(overlay, unit, db, isNameOnly)
    if not db.showLevel or isNameOnly then
        overlay.levelText:SetText("")
        overlay.levelText:Hide()
        return false
    end

    local level = UnitLevel(unit)
    local classification = UnitClassification and UnitClassification(unit) or "normal"
    if not ns:CanAccess(level) then
        overlay.levelText:SetText("")
        overlay.levelText:Hide()
        return false
    end
    if not ns:CanAccess(classification) then
        classification = "normal"
    end

    level = level or -1
    local levelTag
    local lr, lg, lb = GetLevelColor(level)

    if classification == "worldboss" or level < 0 then
        levelTag = "??"
        lr, lg, lb = 1.00, 0.25, 0.25
    else
        levelTag = tostring(level)
        if classification == "elite" then
            levelTag = levelTag .. "+"
        elseif classification == "rareelite" then
            levelTag = levelTag .. "R+"
        elseif classification == "rare" then
            levelTag = levelTag .. "R"
        end
    end

    local nameSize = db.nameFontSize or 11
    overlay.levelText:SetFont(FONT_PATH, math.max(9, nameSize - 1), "OUTLINE")
    overlay.levelText:SetText(levelTag)
    overlay.levelText:SetTextColor(lr, lg, lb, 1)
    overlay.levelText:Show()
    return true
end

local questAPIRegistered = false
local function ResolveQuestProgress(unit)
    local api = _G.WoWQuestsAPI
    if type(api) ~= "table" or type(api.GetUnitQuestText) ~= "function" then
        return nil
    end
    if not questAPIRegistered and type(api.RegisterCallback) == "function" then
        questAPIRegistered = true
        pcall(api.RegisterCallback, function()
            if ns.RefreshAllNameplates then
                ns:RefreshAllNameplates()
            end
        end)
    end
    local ok, text = pcall(api.GetUnitQuestText, unit)
    if ok and ns:CanAccess(text) and type(text) == "string" and text ~= "" then
        return text
    end
    return nil
end

local function UpdateNameAndLayout(overlay, unit, db)
    local isNameOnly = ShouldUseNameOnlyMode(unit, db)
    overlay.isNameOnly = isNameOnly

    local barWidth = db.barWidth or 132
    local barHeight = db.barHeight or 13
    local castHeight = math.max(9, math.floor(barHeight * 0.80))
    local nameSize = db.nameFontSize or 11
    local subSize = db.subtitleFontSize or 10
    local hpSize = db.healthFontSize or 9

    overlay:SetSize(barWidth + 24, barHeight + 38)
    overlay.healthBar:SetSize(barWidth, barHeight)
    overlay.healthGloss:SetHeight(math.max(2, math.floor(barHeight * 0.45)))
    overlay.healthShadow:SetHeight(math.max(2, math.floor(barHeight * 0.25)))
    overlay.healthText:SetFont(FONT_PATH, hpSize, "OUTLINE")

    overlay.castBar:SetSize(barWidth, castHeight)
    overlay.castBar.iconFrame:SetSize(castHeight + 2, castHeight + 2)
    overlay.castBar.spellText:SetFont(FONT_PATH, math.max(8, hpSize), "OUTLINE")
    overlay.castBar.timeText:SetFont(FONT_PATH, math.max(8, hpSize), "OUTLINE")

    local rawName = UnitName(unit)
    local isPlayer = UnitIsPlayer(unit)
    local isPlayerClean = (ns:CanAccess(isPlayer) and isPlayer) and true or false
    local isTarget = false
    if UnitExists("target") then
        local eq = UnitIsUnit(unit, "target")
        if ns:CanAccess(eq) and eq then
            isTarget = true
        end
    end

    -- Resolve subtitle (NPC role or player guild)
    local subtitleDisplay, subColor = ResolveSubtitle(unit, db)
    local hasSubtitle = (subtitleDisplay ~= nil and subColor ~= nil)

    -- Anchor & style based on Name-Only vs Full Nameplate mode
    overlay.nameText:ClearAllPoints()
    overlay.levelText:ClearAllPoints()
    overlay.subtitleText:ClearAllPoints()
    overlay.targetArrowLeft:ClearAllPoints()
    overlay.targetArrowRight:ClearAllPoints()
    overlay.raidIcon:ClearAllPoints()
    overlay.castBar:ClearAllPoints()

    if isNameOnly then
        overlay.healthBar:Hide()
        overlay.levelText:Hide()
        overlay.nameText:SetFont(FONT_PATH, nameSize + 1, "OUTLINE")
        overlay.nameText:SetWidth(0)
        if ns:IsSecret(rawName) or rawName ~= nil then
            overlay.nameText:SetText(rawName)
        else
            overlay.nameText:SetText("")
        end
        if isTarget then
            overlay.nameText:SetTextColor(1.00, 1.00, 1.00, 1)
        else
            overlay.nameText:SetTextColor(0.46, 0.95, 0.54, 1)
        end

        if hasSubtitle then
            overlay.nameText:SetPoint("BOTTOM", overlay, "CENTER", 0, 1)
            overlay.subtitleText:SetFont(FONT_PATH, subSize, "OUTLINE")
            overlay.subtitleText:SetWidth(0)
            overlay.subtitleText:SetText(subtitleDisplay)
            overlay.subtitleText:SetTextColor(subColor.r, subColor.g, subColor.b, 1)
            overlay.subtitleText:SetPoint("TOP", overlay.nameText, "BOTTOM", 0, -2)
            overlay.subtitleText:Show()

            overlay.castBar:SetPoint("TOP", overlay.subtitleText, "BOTTOM", 0, -4)
        else
            overlay.nameText:SetPoint("CENTER", overlay, "CENTER", 0, 0)
            overlay.subtitleText:Hide()
            overlay.castBar:SetPoint("TOP", overlay.nameText, "BOTTOM", 0, -4)
        end

        if overlay.questText then
            overlay.questText:SetText("")
            overlay.questText:Hide()
        end
        overlay.targetArrowLeft:SetPoint("RIGHT", overlay.nameText, "LEFT", -4, 0)
        overlay.targetArrowRight:SetPoint("LEFT", overlay.nameText, "RIGHT", 4, 0)
        overlay.raidIcon:SetPoint("BOTTOM", overlay.nameText, "TOP", 0, 3)
        if overlay.auraContainer then overlay.auraContainer:Hide() end
    else
        overlay.healthBar:Show()
        if overlay.auraContainer then
            if db.showDebuffs ~= false and unit then
                if overlay.auraContainer.SetUnit then pcall(overlay.auraContainer.SetUnit, overlay.auraContainer, unit) end
                overlay.auraContainer:Show()
            else
                overlay.auraContainer:Hide()
            end
        end
        overlay.nameText:SetFont(FONT_PATH, nameSize, "OUTLINE")
        overlay.nameText:SetWidth(0)
        if ns:IsSecret(rawName) or rawName ~= nil then
            overlay.nameText:SetText(rawName)
        else
            overlay.nameText:SetText("")
        end

        if isPlayerClean and db.classColorPlayers then
            local nr, ng, nb = GetUnitBarColor(unit, db)
            overlay.nameText:SetTextColor(nr, ng, nb, 1)
        else
            overlay.nameText:SetTextColor(0.98, 0.98, 0.98, 1)
        end

        local hasLevel = UpdateLevelTag(overlay, unit, db, false)
        local nameOffsetX = hasLevel and 6 or 0

        if hasSubtitle then
            overlay.subtitleText:SetFont(FONT_PATH, subSize, "OUTLINE")
            overlay.subtitleText:SetWidth(0)
            overlay.subtitleText:SetText(subtitleDisplay)
            overlay.subtitleText:SetTextColor(subColor.r, subColor.g, subColor.b, 1)
            overlay.subtitleText:SetPoint("BOTTOM", overlay.healthBar, "TOP", 0, 3)
            overlay.subtitleText:Show()
            overlay.nameText:SetPoint("BOTTOM", overlay.subtitleText, "TOP", nameOffsetX, 1)
        else
            overlay.subtitleText:Hide()
            overlay.nameText:SetPoint("BOTTOM", overlay.healthBar, "TOP", nameOffsetX, 4)
        end

        if hasLevel then
            overlay.levelText:SetPoint("RIGHT", overlay.nameText, "LEFT", -4, 0)
        end

        if overlay.questText then
            overlay.questText:ClearAllPoints()
            local qProg = (not isPlayerClean) and ResolveQuestProgress(unit) or nil
            if qProg then
                overlay.questText:SetFont(FONT_PATH, math.max(9, nameSize - 1), "OUTLINE")
                overlay.questText:SetText(qProg)
                overlay.questText:SetPoint("LEFT", overlay.nameText, "RIGHT", 5, 0)
                overlay.questText:Show()
            else
                overlay.questText:SetText("")
                overlay.questText:Hide()
            end
        end
        overlay.targetArrowLeft:SetPoint("RIGHT", overlay.healthBar, "LEFT", -5, 0)
        overlay.targetArrowRight:SetPoint("LEFT", overlay.healthBar, "RIGHT", 5, 0)
        overlay.raidIcon:SetPoint("BOTTOM", overlay.nameText, "TOP", 0, 3)
        overlay.castBar:SetPoint("TOP", overlay.healthBar, "BOTTOM", 0, -2)
    end
end

local function UpdateOverlay(overlay, unit, plate)
    local db = ns.db
    if not db or not overlay or not IsValidNameplateUnit(unit, plate) then
        return false
    end
    UpdateNameAndLayout(overlay, unit, db)
    if not overlay.isNameOnly then
        UpdateHealth(overlay, unit, db)
    end
    UpdateRaidIcon(overlay, unit)
    UpdateCastBar(overlay, unit, db)
    UpdateTargetState(overlay, unit, db)
    return true
end

local function SafeUpdateOverlay(plate, overlay, unitToken)
    if not plate or plate:IsForbidden() or not overlay then
        return false
    end
    if not IsValidNameplateUnit(unitToken, plate) then
        ReleasePlateOverlay(plate, unitToken)
        return false
    end

    local ok, updated = pcall(UpdateOverlay, overlay, unitToken, plate)
    if ok and updated == true then
        if overlay.SetIgnoreParentAlpha then
            overlay:SetIgnoreParentAlpha(false)
        end
        overlay.updating = true
        overlay:Show()
        overlay.updating = false
        SuppressBlizzardUnitFrame(plate, true)
        return true
    else
        if not ok then
            ns.lastError = tostring(updated)
        end
        -- Safety net: never leave stale mob visuals shown or Blizzard's UnitFrame hidden
        ReleasePlateOverlay(plate, unitToken)
        return false
    end
end

local function ScheduleSubtitleRetry(plate, unitToken)
    if not C_Timer or not C_Timer.After then
        return
    end
    C_Timer.After(0.25, function()
        if not plate or plate:IsForbidden() then
            return
        end
        local overlay = plateOverlays[plate]
        if not overlay or overlay.unit ~= unitToken then
            return
        end
        if not IsValidNameplateUnit(unitToken, plate) then
            ReleasePlateOverlay(plate, unitToken)
            return
        end
        local isPlayer = UnitIsPlayer(unitToken)
        if ns:CanAccess(isPlayer) and isPlayer then
            return
        end
        SafeUpdateOverlay(plate, overlay, unitToken)
    end)
end

--------------------------------------------------------------------------------
-- Plate Lifecycle Handlers
--------------------------------------------------------------------------------
local function OnNamePlateCreated(plate)
    if not plate or plate:IsForbidden() then
        return
    end
    if not plateOverlays[plate] then
        CreateOverlay(plate)
    end
end

local function OnNamePlateUnitAdded(unitToken)
    if not ns:CanAccess(unitToken) or type(unitToken) ~= "string" then
        return
    end
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return
    end

    local plate = C_NamePlate.GetNamePlateForUnit(unitToken)
    local prevPlate = unitToPlate[unitToken]
    if prevPlate and prevPlate ~= plate then
        unitToPlate[unitToken] = nil
        if not prevPlate:IsForbidden() then
            ReleasePlateOverlay(prevPlate, unitToken)
        end
    end

    if not plate or plate:IsForbidden() then
        unitToPlate[unitToken] = nil
        return
    end

    -- Reject GameObjects (quest crates/pickups), dead corpses, soft-interact-only plates, PRD
    if not IsValidNameplateUnit(unitToken, plate) then
        ReleasePlateOverlay(plate, unitToken)
        return
    end

    local overlay = plateOverlays[plate] or CreateOverlay(plate)

    -- If this pooled plate previously belonged to another unit, detach and wipe stale visuals first
    if overlay.unit and overlay.unit ~= unitToken then
        if unitToPlate[overlay.unit] == plate then
            unitToPlate[overlay.unit] = nil
        end
        ResetOverlayVisuals(overlay)
    end

    unitToPlate[unitToken] = plate
    overlay.unit = unitToken

    -- Update & show our overlay BEFORE suppressing Blizzard's UnitFrame
    local ok = SafeUpdateOverlay(plate, overlay, unitToken)
    if not ok then
        return
    end

    -- If an NPC's tooltip wasn't ready on the first frame, retry once shortly after
    local isPlayer = UnitIsPlayer(unitToken)
    if (not ns:CanAccess(isPlayer) or not isPlayer) and ns.db and ns.db.showNPCSubtitles then
        if not overlay.subtitleText:IsShown() then
            ScheduleSubtitleRetry(plate, unitToken)
        end
    end
end

local function OnNamePlateUnitRemoved(unitToken)
    if not ns:CanAccess(unitToken) or type(unitToken) ~= "string" then
        return
    end
    local plate = unitToPlate[unitToken]
    if not plate and C_NamePlate and C_NamePlate.GetNamePlateForUnit then
        plate = C_NamePlate.GetNamePlateForUnit(unitToken)
    end
    unitToPlate[unitToken] = nil

    if not plate or plate:IsForbidden() then
        return
    end

    -- Guard against a late REMOVED event if Blizzard already reassigned this plate to a new valid unit
    local overlay = plateOverlays[plate]
    if overlay and overlay.unit and overlay.unit ~= unitToken and IsValidNameplateUnit(overlay.unit, plate) then
        return
    end

    ReleasePlateOverlay(plate, unitToken)
end

local function GetPlateAndOverlayForUnit(unitToken)
    if not ns:CanAccess(unitToken) or type(unitToken) ~= "string" then
        return nil, nil
    end
    local plate = unitToPlate[unitToken]
    if not plate or plate:IsForbidden() then
        return nil, nil
    end
    local overlay = plateOverlays[plate]
    if not overlay or overlay.unit ~= unitToken then
        return nil, nil
    end
    return plate, overlay
end

local function ResolvePlateUnitToken(plate)
    if not plate or plate:IsForbidden() then
        return nil
    end
    if IsValidNameplateUnit(plate.namePlateUnitToken, plate) then
        return plate.namePlateUnitToken
    end
    local uf = plate.UnitFrame
    if uf and not uf:IsForbidden() then
        if IsValidNameplateUnit(uf.unit, plate) then
            return uf.unit
        end
        if IsValidNameplateUnit(uf.displayedUnit, plate) then
            return uf.displayedUnit
        end
    end
    return nil
end

local function PruneStaleTrackedPlates(livePlates)
    local stale = {}
    for unitToken, plate in pairs(unitToPlate) do
        if not plate or plate:IsForbidden()
            or (livePlates and not livePlates[plate])
            or not IsValidNameplateUnit(unitToken, plate)
        then
            stale[#stale + 1] = { unit = unitToken, plate = plate }
        end
    end
    for i = 1, #stale do
        local entry = stale[i]
        unitToPlate[entry.unit] = nil
        if entry.plate and not entry.plate:IsForbidden() then
            ReleasePlateOverlay(entry.plate, entry.unit)
        end
    end
end

local function HandleSoftInteractChanged()
    local softPlate = GetSoftInteractPlate()
    if softPlate and not softPlate:IsForbidden() then
        local unitToken = ResolvePlateUnitToken(softPlate)
        if not unitToken then
            ReleasePlateOverlay(softPlate)
        else
            local overlay = plateOverlays[softPlate]
            if not overlay or overlay.unit ~= unitToken or not overlay:IsShown() then
                OnNamePlateUnitAdded(unitToken)
            end
        end
    end

    PruneStaleTrackedPlates(nil)
end

--------------------------------------------------------------------------------
-- Public Refresh, Status & Debug API
--------------------------------------------------------------------------------
function ns:RefreshAllNameplates()
    if not self.db then
        return
    end

    local livePlates = nil
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates, false)
        if not ok or type(plates) ~= "table" then
            ok, plates = pcall(C_NamePlate.GetNamePlates)
        end
        if ok and type(plates) == "table" then
            livePlates = {}
            for i = 1, #plates do
                local plate = plates[i]
                if plate and not plate:IsForbidden() then
                    livePlates[plate] = true
                end
            end
        end
    end

    -- 1. Release any tracked plates that are no longer live or no longer valid units
    PruneStaleTrackedPlates(livePlates)

    -- 2. Reconcile every live Blizzard plate (attach valid units; release non-unit/soft-interact plates)
    if livePlates then
        for plate in pairs(livePlates) do
            local unitToken = ResolvePlateUnitToken(plate)
            if unitToken then
                local existingOverlay = plateOverlays[plate]
                if unitToPlate[unitToken] == plate and existingOverlay and existingOverlay.unit == unitToken then
                    SafeUpdateOverlay(plate, existingOverlay, unitToken)
                else
                    OnNamePlateUnitAdded(unitToken)
                end
            else
                ReleasePlateOverlay(plate)
            end
        end
    else
        for unitToken, plate in pairs(unitToPlate) do
            if plate and not plate:IsForbidden() and IsValidNameplateUnit(unitToken, plate) then
                local overlay = plateOverlays[plate] or CreateOverlay(plate)
                overlay.unit = unitToken
                SafeUpdateOverlay(plate, overlay, unitToken)
            end
        end
    end
end

function ns:GetActivePlateCount()
    local count = 0
    for _ in pairs(unitToPlate) do
        count = count + 1
    end
    return count
end

function ns:PrintDebugInfo()
    local version, build, _, tocVer = "?", "?", "?", "?"
    if GetBuildInfo then
        version, build, _, tocVer = GetBuildInfo()
    end
    local hasSecrets = (issecretvalue ~= nil) and "YES" or "NO"

    self:Print(string.format(
        "DEBUG | v%s | Client %s (%s, toc=%s) | WOW_PROJECT_ID=%s | SecretAPI=%s",
        tostring(self.VERSION),
        tostring(version),
        tostring(build),
        tostring(tocVer),
        tostring(WOW_PROJECT_ID),
        hasSecrets
    ))

    local cvars = {
        "nameplateShowEnemies",
        "nameplateShowFriends",
        "nameplateShowFriendlyNPCs",
        "nameplateShowAll",
        "nameplateMaxDistance",
        "nameplateMinAlpha",
        "nameplateMaxAlpha",
        "WorldTextMinSize",
        "UnitNameNPC",
        "UnitNameHostleNPC",
    }
    local cvarParts = {}
    for i = 1, #cvars do
        local name = cvars[i]
        cvarParts[i] = name .. "=" .. tostring(self:SafeGetCVar(name))
    end
    self:Print("CVars (1/2): " .. table.concat(cvarParts, ", ", 1, 5))
    self:Print("CVars (2/2): " .. table.concat(cvarParts, ", ", 6, #cvarParts))

    local blizzCount = 0
    local shownOverlayCount = 0
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates, false)
        if not ok or type(plates) ~= "table" then
            ok, plates = pcall(C_NamePlate.GetNamePlates)
        end
        if ok and type(plates) == "table" then
            blizzCount = #plates
            for i = 1, #plates do
                local p = plates[i]
                if p and not p:IsForbidden() then
                    local ov = plateOverlays[p]
                    if ov and ov:IsShown() then
                        shownOverlayCount = shownOverlayCount + 1
                    end
                end
            end
        end
    end
    self:Print(string.format(
        "Plates: C_NamePlate=%d | tracked=%d | shownOverlays=%d | cachedNPCs=%d | lastError=%s",
        blizzCount,
        self:GetActivePlateCount(),
        shownOverlayCount,
        self.GetSubtitleCacheCount and self:GetSubtitleCacheCount() or 0,
        tostring(self.lastError or "none")
    ))

    -- Soft-Target Interact plate diagnostics
    local softPlate = GetSoftInteractPlate()
    local softExists = UnitExists("softinteract") and true or false
    if not softPlate then
        self:Print(string.format("SoftInteract: plate=none | UnitExists=%s", tostring(softExists)))
    elseif softPlate:IsForbidden() then
        self:Print(string.format("SoftInteract: plate=FORBIDDEN | UnitExists=%s", tostring(softExists)))
    else
        local sName = UnitName("softinteract")
        local sGUID = UnitGUID("softinteract")
        local sNameLabel = self:IsSecret(sName) and "<SECRET>" or tostring(sName)
        local sGUIDType = "nil"
        if self:IsSecret(sGUID) then
            sGUIDType = "<SECRET>"
        elseif type(sGUID) == "string" then
            sGUIDType = sGUID:match("^(%a+)%-") or sGUID
        end
        local sResolved = ResolvePlateUnitToken(softPlate)
        local sOverlay = plateOverlays[softPlate]
        local sUF = softPlate.UnitFrame
        local sSuppressed = (sUF and suppressedUnitFrames[sUF]) and true or false
        local sUFAlpha = (sUF and not sUF:IsForbidden() and sUF.GetAlpha) and (sUF:GetAlpha() or -1) or -1
        self:Print(string.format(
            "SoftInteract: plate=YES | exists=%s | name=%s | guidType=%s | validUnit=%s | overlayShown=%s | ufSuppressed=%s | ufAlpha=%.2f",
            tostring(softExists),
            sNameLabel,
            tostring(sGUIDType),
            tostring(sResolved),
            tostring(sOverlay and sOverlay:IsShown() or false),
            tostring(sSuppressed),
            sUFAlpha
        ))
    end

    if not UnitExists("target") then
        self:Print("Target: none (target a mob within 20 yd and re-run /wnp debug to inspect its plate).")
        return
    end

    local targetPlate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("target")
    local tName = UnitName("target")
    local tHP = UnitHealth("target")
    local tGUID = UnitGUID("target")
    local tReact = UnitReaction("target", "player")
    local nameLabel = self:IsSecret(tName) and "<SECRET>" or tostring(tName)
    self:Print(string.format(
        "Target Unit: name=%s | reaction=%s | secret(name=%s, hp=%s, guid=%s)",
        nameLabel,
        self:IsSecret(tReact) and "<SECRET>" or tostring(tReact),
        tostring(self:IsSecret(tName)),
        tostring(self:IsSecret(tHP)),
        tostring(self:IsSecret(tGUID))
    ))

    if not targetPlate then
        self:Print("Target Plate: nil (target may be >20 yd away, off-screen, or enemy/friendly plates disabled).")
        return
    end

    if targetPlate:IsForbidden() then
        self:Print("Target Plate: FORBIDDEN frame (instance friendly plate protection).")
        return
    end

    local pw, ph = targetPlate:GetSize()
    local uf = targetPlate.UnitFrame
    local ufInfo = "nil"
    if uf and not uf:IsForbidden() then
        ufInfo = string.format("shown=%s alpha=%.2f", tostring(uf:IsShown()), uf:GetAlpha() or -1)
    elseif uf then
        ufInfo = "FORBIDDEN"
    end

    self:Print(string.format(
        "Target Plate: shown=%s alpha=%.2f scale=%.2f size=%.0fx%.0f | BlizzUF(%s)",
        tostring(targetPlate:IsShown()),
        targetPlate:GetAlpha() or -1,
        targetPlate:GetScale() or -1,
        pw or 0,
        ph or 0,
        ufInfo
    ))

    local overlay = plateOverlays[targetPlate]
    if not overlay then
        self:Print("Target Overlay: nil (NOT ATTACHED!)")
    else
        local ow, oh = overlay:GetSize()
        self:Print(string.format(
            "Target Overlay: shown=%s alpha=%.2f scale=%.2f size=%.0fx%.0f | nameOnly=%s hbShown=%s unit=%s",
            tostring(overlay:IsShown()),
            overlay:GetAlpha() or -1,
            overlay:GetScale() or -1,
            ow or 0,
            oh or 0,
            tostring(overlay.isNameOnly),
            tostring(overlay.healthBar and overlay.healthBar:IsShown()),
            tostring(overlay.unit)
        ))
    end
end

--------------------------------------------------------------------------------
-- Event Registration & Dispatcher
--------------------------------------------------------------------------------
local plateFrame = nil

function ns:InitNameplates()
    if plateFrame then
        return
    end

    EnsureCompactVisibleHook()
    plateFrame = CreateFrame("Frame")

    local coreEvents = {
        "NAME_PLATE_CREATED",
        "NAME_PLATE_UNIT_ADDED",
        "NAME_PLATE_UNIT_REMOVED",
        "UNIT_HEALTH",
        "UNIT_MAXHEALTH",
        "UNIT_NAME_UPDATE",
        "UNIT_FACTION",
        "UNIT_FLAGS",
        "UNIT_LEVEL",
        "UNIT_CLASSIFICATION_CHANGED",
        "PLAYER_TARGET_CHANGED",
        "RAID_TARGET_UPDATE",
        "UNIT_SPELLCAST_START",
        "UNIT_SPELLCAST_STOP",
        "UNIT_SPELLCAST_FAILED",
        "UNIT_SPELLCAST_INTERRUPTED",
        "UNIT_SPELLCAST_DELAYED",
        "UNIT_SPELLCAST_CHANNEL_START",
        "UNIT_SPELLCAST_CHANNEL_STOP",
        "UNIT_SPELLCAST_CHANNEL_UPDATE",
    }

    for i = 1, #coreEvents do
        self:SafeRegisterEvent(plateFrame, coreEvents[i])
    end

    -- Optional / client-specific events guarded via pcall
    self:SafeRegisterEvent(plateFrame, "UNIT_HEALTH_FREQUENT")
    self:SafeRegisterEvent(plateFrame, "UNIT_SPELLCAST_INTERRUPTIBLE")
    self:SafeRegisterEvent(plateFrame, "UNIT_SPELLCAST_NOT_INTERRUPTIBLE")
    self:SafeRegisterEvent(plateFrame, "PLAYER_SOFT_INTERACT_CHANGED")

    plateFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "NAME_PLATE_CREATED" then
            OnNamePlateCreated(arg1)
        elseif event == "NAME_PLATE_UNIT_ADDED" then
            OnNamePlateUnitAdded(arg1)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            OnNamePlateUnitRemoved(arg1)
        elseif event == "PLAYER_SOFT_INTERACT_CHANGED" then
            HandleSoftInteractChanged()
        elseif event == "UNIT_HEALTH" or event == "UNIT_HEALTH_FREQUENT" or event == "UNIT_MAXHEALTH" then
            local plate, overlay = GetPlateAndOverlayForUnit(arg1)
            if plate and overlay and ns.db then
                if not IsValidNameplateUnit(arg1, plate) then
                    ReleasePlateOverlay(plate, arg1)
                else
                    -- Re-evaluate Name-Only mode in case a friendly NPC took damage or healed to full
                    local wasNameOnly = overlay.isNameOnly
                    local shouldBeNameOnly = ShouldUseNameOnlyMode(arg1, ns.db)
                    if wasNameOnly ~= shouldBeNameOnly then
                        SafeUpdateOverlay(plate, overlay, arg1)
                    elseif not overlay.isNameOnly then
                        local ok, err = pcall(UpdateHealth, overlay, arg1, ns.db)
                        if not ok then
                            ns.lastError = tostring(err)
                        end
                    end
                end
            end
        elseif event == "UNIT_NAME_UPDATE"
            or event == "UNIT_FACTION"
            or event == "UNIT_FLAGS"
            or event == "UNIT_LEVEL"
            or event == "UNIT_CLASSIFICATION_CHANGED"
        then
            local plate, overlay = GetPlateAndOverlayForUnit(arg1)
            if plate and overlay then
                SafeUpdateOverlay(plate, overlay, arg1)
            end
        elseif event == "PLAYER_TARGET_CHANGED" then
            if not ns.db then
                return
            end
            PruneStaleTrackedPlates(nil)
            for unitToken, plate in pairs(unitToPlate) do
                if plate and not plate:IsForbidden() and IsValidNameplateUnit(unitToken, plate) then
                    local overlay = plateOverlays[plate]
                    if overlay then
                        if overlay.isNameOnly then
                            SafeUpdateOverlay(plate, overlay, unitToken)
                        else
                            local ok, err = pcall(UpdateTargetState, overlay, unitToken, ns.db)
                            if not ok then
                                ns.lastError = tostring(err)
                            end
                        end
                    end
                end
            end
        elseif event == "RAID_TARGET_UPDATE" then
            PruneStaleTrackedPlates(nil)
            for unitToken, plate in pairs(unitToPlate) do
                if plate and not plate:IsForbidden() and IsValidNameplateUnit(unitToken, plate) then
                    local overlay = plateOverlays[plate]
                    if overlay then
                        pcall(UpdateRaidIcon, overlay, unitToken)
                    end
                end
            end
        elseif event == "UNIT_SPELLCAST_START"
            or event == "UNIT_SPELLCAST_DELAYED"
            or event == "UNIT_SPELLCAST_CHANNEL_START"
            or event == "UNIT_SPELLCAST_CHANNEL_UPDATE"
            or event == "UNIT_SPELLCAST_INTERRUPTIBLE"
            or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE"
            or event == "UNIT_SPELLCAST_STOP"
            or event == "UNIT_SPELLCAST_FAILED"
            or event == "UNIT_SPELLCAST_INTERRUPTED"
            or event == "UNIT_SPELLCAST_CHANNEL_STOP"
        then
            local plate, overlay = GetPlateAndOverlayForUnit(arg1)
            if plate and overlay and ns.db then
                if not IsValidNameplateUnit(arg1, plate) then
                    ReleasePlateOverlay(plate, arg1)
                else
                    local ok, err = pcall(UpdateCastBar, overlay, arg1, ns.db)
                    if not ok then
                        ns.lastError = tostring(err)
                    end
                end
            end
        end
    end)
end
