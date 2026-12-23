local _, ns = ...

local BAR_TEXTURE = "Interface\\Buttons\\WHITE8X8"
local FONT_PATH = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local RAID_ICON_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"

-- Weak tables avoid mutating Blizzard's protected plate.UnitFrame with custom keys
local plateOverlays = setmetatable({}, { __mode = "k" })
local suppressedUnitFrames = setmetatable({}, { __mode = "k" })
local hookedUnitFrames = setmetatable({}, { __mode = "k" })
local unitToPlate = {}
local suppressingAlpha = false

--------------------------------------------------------------------------------
-- Formatting & Color Helpers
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

local function ColorToHex(r, g, b)
    local cr = math.max(0, math.min(255, math.floor((r or 1) * 255 + 0.5)))
    local cg = math.max(0, math.min(255, math.floor((g or 1) * 255 + 0.5)))
    local cb = math.max(0, math.min(255, math.floor((b or 1) * 255 + 0.5)))
    return string.format("%02x%02x%02x", cr, cg, cb)
end

local function GetLevelColor(level)
    if not level or level < 0 then
        return 1.00, 0.20, 0.20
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
    if UnitIsTapDenied and UnitIsTapDenied(unit) then
        return 0.52, 0.52, 0.55
    end

    if UnitIsPlayer(unit) then
        if db.classColorPlayers then
            local _, classToken = UnitClass(unit)
            local classColors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
            local c = classToken and classColors and classColors[classToken]
            if c then
                return c.r, c.g, c.b
            end
        end
        if UnitIsFriend("player", unit) then
            return 0.24, 0.78, 0.34
        end
        return 0.88, 0.18, 0.18
    end

    local reaction = UnitReaction(unit, "player")
    if reaction then
        if reaction <= 3 then
            return 0.86, 0.18, 0.18 -- Hostile / Unfriendly
        elseif reaction == 4 then
            return 0.95, 0.80, 0.15 -- Neutral
        else
            return 0.22, 0.82, 0.32 -- Friendly NPC
        end
    end

    if UnitCanAttack("player", unit) then
        return 0.86, 0.18, 0.18
    end
    return 0.22, 0.82, 0.32
end

local function IsFriendlyTownNPC(unit)
    if not unit or not UnitExists(unit) then
        return false
    end
    if UnitIsPlayer(unit) then
        return false
    end
    if UnitCanAttack("player", unit) then
        return false
    end
    local reaction = UnitReaction(unit, "player")
    if reaction and reaction >= 5 then
        return true
    end
    return UnitIsFriend("player", unit) and true or false
end

local function ShouldUseNameOnlyMode(unit, db)
    if not db.friendlyNPCNameOnly then
        return false
    end
    if not IsFriendlyTownNPC(unit) then
        return false
    end
    -- Switch friendly NPCs (e.g., guards or escorts) to full health bar during combat or when injured
    if UnitAffectingCombat(unit) then
        return false
    end
    local maxHP = UnitHealthMax(unit) or 0
    local curHP = UnitHealth(unit) or 0
    if maxHP > 0 and curHP < maxHP then
        return false
    end
    return true
end

--------------------------------------------------------------------------------
-- Pixel-Crisp 1px Border Builder (No BackdropTemplate Required)
--------------------------------------------------------------------------------
local function CreateBorder(parent, thickness, r, g, b, a, layer, subLevel)
    local border = {}
    local drawLayer = layer or "BORDER"
    local drawSub = subLevel or 0

    local top = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    top:SetColorTexture(r, g, b, a)
    top:SetPoint("TOPLEFT", parent, "TOPLEFT", -thickness, thickness)
    top:SetPoint("TOPRIGHT", parent, "TOPRIGHT", thickness, thickness)
    top:SetHeight(thickness)

    local bottom = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    bottom:SetColorTexture(r, g, b, a)
    bottom:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -thickness, -thickness)
    bottom:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", thickness, -thickness)
    bottom:SetHeight(thickness)

    local left = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    left:SetColorTexture(r, g, b, a)
    left:SetPoint("TOPLEFT", parent, "TOPLEFT", -thickness, 0)
    left:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -thickness, 0)
    left:SetWidth(thickness)

    local right = parent:CreateTexture(nil, drawLayer, nil, drawSub)
    right:SetColorTexture(r, g, b, a)
    right:SetPoint("TOPRIGHT", parent, "TOPRIGHT", thickness, 0)
    right:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", thickness, 0)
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
-- Combat-Safe Blizzard UnitFrame Suppression
--------------------------------------------------------------------------------
local function SuppressBlizzardUnitFrame(plate, suppress)
    if not plate or plate:IsForbidden() then
        return
    end
    local uf = plate.UnitFrame
    if not uf or uf:IsForbidden() then
        return
    end

    if not hookedUnitFrames[uf] then
        hookedUnitFrames[uf] = true
        hooksecurefunc(uf, "SetAlpha", function(self, alpha)
            if suppressingAlpha then
                return
            end
            if suppressedUnitFrames[self] and alpha ~= 0 and not self:IsForbidden() then
                suppressingAlpha = true
                self:SetAlpha(0)
                suppressingAlpha = false
            end
        end)
        hooksecurefunc(uf, "Show", function(self)
            if suppressedUnitFrames[self] and not self:IsForbidden() then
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
    cb:Hide()
end

local function CreateOverlay(plate)
    local overlay = CreateFrame("Frame", nil, plate)
    overlay:EnableMouse(false)
    overlay:SetPoint("CENTER", plate, "CENTER", 0, 0)
    overlay:SetSize(140, 48)
    overlay:Hide()

    -- Health Bar
    local hb = CreateFrame("StatusBar", nil, overlay)
    hb:EnableMouse(false)
    hb:SetStatusBarTexture(BAR_TEXTURE)
    hb:SetPoint("CENTER", overlay, "CENTER", 0, 0)
    hb:SetSize(128, 12)
    hb:SetMinMaxValues(0, 1)
    hb:SetValue(1)

    local hbBg = hb:CreateTexture(nil, "BACKGROUND")
    hbBg:SetAllPoints(hb)
    hbBg:SetColorTexture(0.06, 0.06, 0.08, 0.88)

    local hbSheen = hb:CreateTexture(nil, "ARTWORK", nil, 1)
    hbSheen:SetPoint("TOPLEFT", hb, "TOPLEFT", 0, 0)
    hbSheen:SetPoint("TOPRIGHT", hb, "TOPRIGHT", 0, 0)
    hbSheen:SetHeight(5)
    hbSheen:SetColorTexture(1, 1, 1, 0.11)

    hb.border = CreateBorder(hb, 1, 0, 0, 0, 0.95, "OVERLAY", 1)

    -- Target Highlight Border (2px outside health bar)
    local targetBorder = CreateBorder(hb, 2, 1.00, 0.92, 0.35, 0.95, "OVERLAY", 2)
    targetBorder:SetShown(false)

    -- Health Text
    local healthText = hb:CreateFontString(nil, "OVERLAY")
    healthText:SetFont(FONT_PATH, 10, "OUTLINE")
    healthText:SetPoint("CENTER", hb, "CENTER", 0, 0)
    healthText:SetTextColor(1, 1, 1, 1)
    healthText:SetShadowOffset(1, -1)
    healthText:SetShadowColor(0, 0, 0, 0.9)

    -- Name Text
    local nameText = overlay:CreateFontString(nil, "OVERLAY")
    nameText:SetFont(FONT_PATH, 12, "OUTLINE")
    nameText:SetJustifyH("CENTER")
    nameText:SetWordWrap(false)
    nameText:SetShadowOffset(1, -1)
    nameText:SetShadowColor(0, 0, 0, 0.95)

    -- Subtitle / Role / Guild Text
    local subtitleText = overlay:CreateFontString(nil, "OVERLAY")
    subtitleText:SetFont(FONT_PATH, 11, "OUTLINE")
    subtitleText:SetJustifyH("CENTER")
    subtitleText:SetWordWrap(false)
    subtitleText:SetShadowOffset(1, -1)
    subtitleText:SetShadowColor(0, 0, 0, 0.95)
    subtitleText:Hide()

    -- Subtle Target Arrows (>  <)
    local targetArrowLeft = overlay:CreateFontString(nil, "OVERLAY")
    targetArrowLeft:SetFont(FONT_PATH, 13, "OUTLINE")
    targetArrowLeft:SetText(">")
    targetArrowLeft:SetTextColor(1.00, 0.85, 0.15, 1)
    targetArrowLeft:Hide()

    local targetArrowRight = overlay:CreateFontString(nil, "OVERLAY")
    targetArrowRight:SetFont(FONT_PATH, 13, "OUTLINE")
    targetArrowRight:SetText("<")
    targetArrowRight:SetTextColor(1.00, 0.85, 0.15, 1)
    targetArrowRight:Hide()

    -- Raid Target Icon
    local raidIcon = overlay:CreateTexture(nil, "OVERLAY")
    raidIcon:SetSize(16, 16)
    raidIcon:SetTexture(RAID_ICON_TEXTURE)
    raidIcon:Hide()

    -- Cast Bar
    local cb = CreateFrame("StatusBar", nil, overlay)
    cb:EnableMouse(false)
    cb:SetStatusBarTexture(BAR_TEXTURE)
    cb:SetSize(128, 10)
    cb:SetMinMaxValues(0, 1)
    cb:SetValue(0)
    cb:Hide()

    local cbBg = cb:CreateTexture(nil, "BACKGROUND")
    cbBg:SetAllPoints(cb)
    cbBg:SetColorTexture(0.05, 0.05, 0.07, 0.90)

    cb.border = CreateBorder(cb, 1, 0, 0, 0, 0.95, "OVERLAY", 1)

    local iconFrame = CreateFrame("Frame", nil, cb)
    iconFrame:EnableMouse(false)
    iconFrame:SetSize(12, 12)
    iconFrame:SetPoint("RIGHT", cb, "LEFT", -3, 0)
    iconFrame.border = CreateBorder(iconFrame, 1, 0, 0, 0, 0.95, "OVERLAY", 1)

    local cbIcon = iconFrame:CreateTexture(nil, "ARTWORK")
    cbIcon:SetAllPoints(iconFrame)
    cbIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local cbSpellText = cb:CreateFontString(nil, "OVERLAY")
    cbSpellText:SetFont(FONT_PATH, 9, "OUTLINE")
    cbSpellText:SetPoint("LEFT", cb, "LEFT", 3, 0)
    cbSpellText:SetPoint("RIGHT", cb, "RIGHT", -28, 0)
    cbSpellText:SetJustifyH("LEFT")
    cbSpellText:SetWordWrap(false)
    cbSpellText:SetTextColor(1, 1, 1, 1)

    local cbTimeText = cb:CreateFontString(nil, "OVERLAY")
    cbTimeText:SetFont(FONT_PATH, 9, "OUTLINE")
    cbTimeText:SetPoint("RIGHT", cb, "RIGHT", -3, 0)
    cbTimeText:SetJustifyH("RIGHT")
    cbTimeText:SetTextColor(1, 1, 1, 1)

    cb.iconFrame = iconFrame
    cb.icon = cbIcon
    cb.spellText = cbSpellText
    cb.timeText = cbTimeText

    overlay.healthBar = hb
    overlay.healthSheen = hbSheen
    overlay.targetBorder = targetBorder
    overlay.healthText = healthText
    overlay.nameText = nameText
    overlay.subtitleText = subtitleText
    overlay.targetArrowLeft = targetArrowLeft
    overlay.targetArrowRight = targetArrowRight
    overlay.raidIcon = raidIcon
    overlay.castBar = cb
    overlay.baseFrameLevel = overlay:GetFrameLevel()

    plateOverlays[plate] = overlay
    if not plate:IsForbidden() then
        plate.WoWNameplatesFrame = overlay
    end
    return overlay
end

--------------------------------------------------------------------------------
-- Overlay Update Functions
--------------------------------------------------------------------------------
local function UpdateHealth(overlay, unit, db)
    local curHP = UnitHealth(unit) or 0
    local maxHP = UnitHealthMax(unit) or 1
    if maxHP <= 0 then
        maxHP = 1
    end

    local hb = overlay.healthBar
    hb:SetMinMaxValues(0, maxHP)
    hb:SetValue(curHP)

    local r, g, b = GetUnitBarColor(unit, db)
    hb:SetStatusBarColor(r, g, b, 1)

    local mode = db.showHealthText or "PERCENT"
    if mode == "NONE" then
        overlay.healthText:SetText("")
        overlay.healthText:Hide()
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
    if index and index >= 1 and index <= 8 then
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

    local name, _, texture, startTimeMS, endTimeMS, _, _, notInterruptible
    local isChannel = false

    if UnitCastingInfo then
        name, _, texture, startTimeMS, endTimeMS, _, _, notInterruptible = UnitCastingInfo(unit)
    end
    if not name and UnitChannelInfo then
        name, _, texture, startTimeMS, endTimeMS, _, notInterruptible = UnitChannelInfo(unit)
        if name then
            isChannel = true
        end
    end

    if not name or not startTimeMS or not endTimeMS or endTimeMS <= startTimeMS then
        StopCastBar(overlay)
        return
    end

    local duration = (endTimeMS - startTimeMS) / 1000
    cb.casting = not isChannel
    cb.channeling = isChannel
    cb.startTimeMS = startTimeMS
    cb.endTimeMS = endTimeMS

    cb:SetMinMaxValues(0, duration)
    if notInterruptible then
        cb:SetStatusBarColor(0.62, 0.62, 0.68, 1)
    elseif isChannel then
        cb:SetStatusBarColor(0.22, 0.70, 0.96, 1)
    else
        cb:SetStatusBarColor(0.96, 0.72, 0.14, 1)
    end

    if texture then
        cb.icon:SetTexture(texture)
        cb.iconFrame:Show()
    else
        cb.iconFrame:Hide()
    end

    cb.spellText:SetText(name)
    CastBarOnUpdate(cb)
    cb:SetScript("OnUpdate", CastBarOnUpdate)
    cb:Show()
end

local function UpdateTargetState(overlay, unit, db)
    local hasTarget = UnitExists("target")
    local isTarget = hasTarget and UnitIsUnit(unit, "target")
    local baseScale = db.plateScale or 1.0

    if isTarget then
        overlay:SetAlpha(1.0)
        if db.targetHighlight then
            local boost = db.targetScaleBoost or 1.12
            overlay:SetScale(baseScale * boost)
            overlay.targetBorder:SetShown(not overlay.isNameOnly)
            overlay.targetArrowLeft:Show()
            overlay.targetArrowRight:Show()
            overlay:SetFrameLevel((overlay.baseFrameLevel or 1) + 12)
        else
            overlay:SetScale(baseScale)
            overlay.targetBorder:SetShown(false)
            overlay.targetArrowLeft:Hide()
            overlay.targetArrowRight:Hide()
            overlay:SetFrameLevel(overlay.baseFrameLevel or 1)
        end
    else
        overlay:SetScale(baseScale)
        overlay.targetBorder:SetShown(false)
        overlay.targetArrowLeft:Hide()
        overlay.targetArrowRight:Hide()
        overlay:SetFrameLevel(overlay.baseFrameLevel or 1)

        if hasTarget and db.targetHighlight then
            overlay:SetAlpha(db.nonTargetAlpha or 0.65)
        else
            overlay:SetAlpha(1.0)
        end
    end
end

local function ResolveSubtitle(unit, db)
    if UnitIsPlayer(unit) then
        if not db.showPlayerGuilds then
            return nil, nil
        end
        local guildName = GetGuildInfo and GetGuildInfo(unit)
        if guildName and guildName ~= "" then
            return "<" .. guildName .. ">", { r = 0.72, g = 0.78, b = 0.86 }
        end
        return nil, nil
    end

    if not db.showNPCSubtitles then
        return nil, nil
    end

    local subtitle = ns:GetNPCSubtitle(unit)
    if not subtitle or subtitle == "" then
        return nil, nil
    end

    local _, catInfo = ns:ClassifySubtitle(subtitle)
    if db.showSubtitlesOnlyForServices and not catInfo.isService then
        return nil, nil
    end
    return "<" .. subtitle .. ">", catInfo
end

local function UpdateNameAndLayout(overlay, unit, db)
    local isNameOnly = ShouldUseNameOnlyMode(unit, db)
    overlay.isNameOnly = isNameOnly

    local barWidth = db.barWidth or 128
    local barHeight = db.barHeight or 12
    local castHeight = math.max(9, math.floor(barHeight * 0.85))
    local nameSize = db.nameFontSize or 12
    local subSize = db.subtitleFontSize or 11
    local hpSize = db.healthFontSize or 10

    overlay:SetSize(barWidth + 24, barHeight + 38)
    overlay.healthBar:SetSize(barWidth, barHeight)
    overlay.healthSheen:SetHeight(math.max(2, math.floor(barHeight * 0.4)))
    overlay.healthText:SetFont(FONT_PATH, hpSize, "OUTLINE")

    overlay.castBar:SetSize(barWidth, castHeight)
    overlay.castBar.iconFrame:SetSize(castHeight + 2, castHeight + 2)
    overlay.castBar.spellText:SetFont(FONT_PATH, math.max(8, hpSize - 1), "OUTLINE")
    overlay.castBar.timeText:SetFont(FONT_PATH, math.max(8, hpSize - 1), "OUTLINE")

    local rawName = UnitName(unit) or ""
    local isPlayer = UnitIsPlayer(unit)
    local isTarget = UnitExists("target") and UnitIsUnit(unit, "target")

    -- Build display name (with level + classification prefix in Full Mode)
    local displayName = rawName
    if db.showLevel and not isNameOnly then
        local level = UnitLevel(unit) or -1
        local classification = UnitClassification and UnitClassification(unit) or "normal"
        local levelTag
        local lr, lg, lb = GetLevelColor(level)

        if classification == "worldboss" or level < 0 then
            levelTag = "??"
            lr, lg, lb = 1.00, 0.20, 0.20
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

        displayName = string.format("|cff%s%s|r %s", ColorToHex(lr, lg, lb), levelTag, rawName)
    end

    -- Resolve subtitle (NPC role or player guild)
    local subtitleDisplay, subColor = ResolveSubtitle(unit, db)
    local hasSubtitle = (subtitleDisplay ~= nil and subColor ~= nil)

    -- Anchor & style based on Name-Only vs Full Nameplate mode
    overlay.nameText:ClearAllPoints()
    overlay.subtitleText:ClearAllPoints()
    overlay.targetArrowLeft:ClearAllPoints()
    overlay.targetArrowRight:ClearAllPoints()
    overlay.raidIcon:ClearAllPoints()
    overlay.castBar:ClearAllPoints()

    if isNameOnly then
        overlay.healthBar:Hide()
        overlay.nameText:SetFont(FONT_PATH, nameSize + 1, "OUTLINE")
        overlay.nameText:SetWidth(0)
        overlay.nameText:SetText(displayName)
        if isTarget then
            overlay.nameText:SetTextColor(1.00, 1.00, 1.00, 1)
        else
            overlay.nameText:SetTextColor(0.42, 0.96, 0.50, 1)
        end

        if hasSubtitle then
            overlay.nameText:SetPoint("BOTTOM", overlay, "CENTER", 0, 1)
            overlay.subtitleText:SetFont(FONT_PATH, subSize + 1, "OUTLINE")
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

        overlay.targetArrowLeft:SetPoint("RIGHT", overlay.nameText, "LEFT", -4, 0)
        overlay.targetArrowRight:SetPoint("LEFT", overlay.nameText, "RIGHT", 4, 0)
        overlay.raidIcon:SetPoint("BOTTOM", overlay.nameText, "TOP", 0, 3)
    else
        overlay.healthBar:Show()
        overlay.nameText:SetFont(FONT_PATH, nameSize, "OUTLINE")
        overlay.nameText:SetWidth(0)
        overlay.nameText:SetText(displayName)

        if isPlayer and db.classColorPlayers then
            local nr, ng, nb = GetUnitBarColor(unit, db)
            overlay.nameText:SetTextColor(nr, ng, nb, 1)
        else
            overlay.nameText:SetTextColor(1.00, 1.00, 1.00, 1)
        end

        if hasSubtitle then
            overlay.subtitleText:SetFont(FONT_PATH, subSize, "OUTLINE")
            overlay.subtitleText:SetWidth(0)
            overlay.subtitleText:SetText(subtitleDisplay)
            overlay.subtitleText:SetTextColor(subColor.r, subColor.g, subColor.b, 1)
            overlay.subtitleText:SetPoint("BOTTOM", overlay.healthBar, "TOP", 0, 2)
            overlay.subtitleText:Show()
            overlay.nameText:SetPoint("BOTTOM", overlay.subtitleText, "TOP", 0, 1)
        else
            overlay.subtitleText:Hide()
            overlay.nameText:SetPoint("BOTTOM", overlay.healthBar, "TOP", 0, 3)
        end

        overlay.targetArrowLeft:SetPoint("RIGHT", overlay.healthBar, "LEFT", -5, 0)
        overlay.targetArrowRight:SetPoint("LEFT", overlay.healthBar, "RIGHT", 5, 0)
        overlay.raidIcon:SetPoint("BOTTOM", overlay.nameText, "TOP", 0, 2)
        overlay.castBar:SetPoint("TOP", overlay.healthBar, "BOTTOM", 0, -3)
    end
end

local function UpdateOverlay(overlay, unit)
    local db = ns.db
    if not db or not overlay or not unit or not UnitExists(unit) then
        return
    end
    UpdateNameAndLayout(overlay, unit, db)
    if not overlay.isNameOnly then
        UpdateHealth(overlay, unit, db)
    end
    UpdateRaidIcon(overlay, unit)
    UpdateCastBar(overlay, unit, db)
    UpdateTargetState(overlay, unit, db)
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
        if not UnitExists(unitToken) or UnitIsPlayer(unitToken) then
            return
        end
        UpdateOverlay(overlay, unitToken)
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
    if not unitToken or not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return
    end
    local plate = C_NamePlate.GetNamePlateForUnit(unitToken)
    if not plate or plate:IsForbidden() then
        return
    end

    local overlay = plateOverlays[plate] or CreateOverlay(plate)
    SuppressBlizzardUnitFrame(plate, true)

    unitToPlate[unitToken] = plate
    overlay.unit = unitToken

    UpdateOverlay(overlay, unitToken)
    overlay:Show()

    -- If an NPC's tooltip wasn't ready on the first frame, retry once shortly after
    if not UnitIsPlayer(unitToken) and ns.db and ns.db.showNPCSubtitles then
        if not overlay.subtitleText:IsShown() then
            ScheduleSubtitleRetry(plate, unitToken)
        end
    end
end

local function OnNamePlateUnitRemoved(unitToken)
    if not unitToken then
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

    SuppressBlizzardUnitFrame(plate, false)
    local overlay = plateOverlays[plate]
    if overlay then
        overlay.unit = nil
        StopCastBar(overlay)
        overlay:Hide()
    end
end

local function GetOverlayForUnit(unitToken)
    if not unitToken then
        return nil
    end
    local plate = unitToPlate[unitToken]
    if not plate or plate:IsForbidden() then
        return nil
    end
    return plateOverlays[plate]
end

--------------------------------------------------------------------------------
-- Public Refresh & Status API
--------------------------------------------------------------------------------
function ns:RefreshAllNameplates()
    if not self.db then
        return
    end

    -- Refresh any currently mounted plates from Blizzard's list as well (covers /reload)
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates, false)
        if ok and type(plates) == "table" then
            for i = 1, #plates do
                local plate = plates[i]
                if plate and not plate:IsForbidden() then
                    local unitToken = plate.namePlateUnitToken
                    if unitToken and UnitExists(unitToken) then
                        if not unitToPlate[unitToken] then
                            OnNamePlateUnitAdded(unitToken)
                        end
                    end
                end
            end
        end
    end

    for unitToken, plate in pairs(unitToPlate) do
        if plate and not plate:IsForbidden() and UnitExists(unitToken) then
            local overlay = plateOverlays[plate]
            if overlay then
                SuppressBlizzardUnitFrame(plate, true)
                UpdateOverlay(overlay, unitToken)
                overlay:Show()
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

--------------------------------------------------------------------------------
-- Event Registration & Dispatcher
--------------------------------------------------------------------------------
local plateFrame = nil

function ns:InitNameplates()
    if plateFrame then
        return
    end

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

    plateFrame:SetScript("OnEvent", function(_, event, arg1)
        if event == "NAME_PLATE_CREATED" then
            OnNamePlateCreated(arg1)
        elseif event == "NAME_PLATE_UNIT_ADDED" then
            OnNamePlateUnitAdded(arg1)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            OnNamePlateUnitRemoved(arg1)
        elseif event == "UNIT_HEALTH" or event == "UNIT_HEALTH_FREQUENT" or event == "UNIT_MAXHEALTH" then
            local overlay = GetOverlayForUnit(arg1)
            if overlay and ns.db then
                -- Re-evaluate Name-Only mode in case a friendly NPC took damage or healed to full
                local wasNameOnly = overlay.isNameOnly
                local shouldBeNameOnly = ShouldUseNameOnlyMode(arg1, ns.db)
                if wasNameOnly ~= shouldBeNameOnly then
                    UpdateOverlay(overlay, arg1)
                elseif not overlay.isNameOnly then
                    UpdateHealth(overlay, arg1, ns.db)
                end
            end
        elseif event == "UNIT_NAME_UPDATE"
            or event == "UNIT_FACTION"
            or event == "UNIT_FLAGS"
            or event == "UNIT_LEVEL"
            or event == "UNIT_CLASSIFICATION_CHANGED"
        then
            local overlay = GetOverlayForUnit(arg1)
            if overlay then
                UpdateOverlay(overlay, arg1)
            end
        elseif event == "PLAYER_TARGET_CHANGED" then
            if not ns.db then
                return
            end
            for unitToken, plate in pairs(unitToPlate) do
                if plate and not plate:IsForbidden() and UnitExists(unitToken) then
                    local overlay = plateOverlays[plate]
                    if overlay then
                        if overlay.isNameOnly then
                            UpdateNameAndLayout(overlay, unitToken, ns.db)
                        end
                        UpdateTargetState(overlay, unitToken, ns.db)
                    end
                end
            end
        elseif event == "RAID_TARGET_UPDATE" then
            for unitToken, plate in pairs(unitToPlate) do
                if plate and not plate:IsForbidden() and UnitExists(unitToken) then
                    local overlay = plateOverlays[plate]
                    if overlay then
                        UpdateRaidIcon(overlay, unitToken)
                    end
                end
            end
        elseif event == "UNIT_SPELLCAST_START"
            or event == "UNIT_SPELLCAST_DELAYED"
            or event == "UNIT_SPELLCAST_CHANNEL_START"
            or event == "UNIT_SPELLCAST_CHANNEL_UPDATE"
            or event == "UNIT_SPELLCAST_INTERRUPTIBLE"
            or event == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE"
        then
            local overlay = GetOverlayForUnit(arg1)
            if overlay and ns.db then
                UpdateCastBar(overlay, arg1, ns.db)
            end
        elseif event == "UNIT_SPELLCAST_STOP"
            or event == "UNIT_SPELLCAST_FAILED"
            or event == "UNIT_SPELLCAST_INTERRUPTED"
            or event == "UNIT_SPELLCAST_CHANNEL_STOP"
        then
            local overlay = GetOverlayForUnit(arg1)
            if overlay and ns.db then
                -- Re-check active cast/channel in case a previous cast stop fired right after a new cast started
                UpdateCastBar(overlay, arg1, ns.db)
            end
        end
    end)
end
