local ADDON_NAME, ns = ...

ns.ADDON_NAME = ADDON_NAME
ns.VERSION = "0.1.2"
ns.DB_VERSION = 2
ns.lastError = nil

--------------------------------------------------------------------------------
-- Default SavedVariables Configuration
--------------------------------------------------------------------------------
ns.DEFAULTS = {
    dbVersion = 2,
    barWidth = 132,
    barHeight = 13,
    plateScale = 1.0,
    nameFontSize = 11,
    subtitleFontSize = 10,
    healthFontSize = 9,
    showDebuffs = true,
    showHealthText = "PERCENT", -- "NONE" | "PERCENT" | "CURRENT" | "BOTH"
    showLevel = true,
    classColorPlayers = true,
    showCastBar = true,
    targetHighlight = true,
    nonTargetAlpha = 0.82,
    targetScaleBoost = 1.06,
    friendlyNPCNameOnly = true,
    showNPCSubtitles = true,
    showPlayerGuilds = true,
    enableFriendlyNPCPlates = true,
    maximizeDistance = true,
    disableDistanceFade = true,
    boostWorldNames = true,
    worldTextMinSize = 5,
    showSubtitlesOnlyForServices = false,
}

--------------------------------------------------------------------------------
-- NPC Role Subtitle Color Categories
--------------------------------------------------------------------------------
ns.SUBTITLE_CATEGORIES = {
    TRAINER = {
        hex = "FFD100",
        r = 1.00,
        g = 0.82,
        b = 0.00,
        label = "Trainers",
        isService = true,
    },
    VENDOR = {
        hex = "FF9933",
        r = 1.00,
        g = 0.60,
        b = 0.20,
        label = "Smiths / Vendors / Repair",
        isService = true,
    },
    TRAVEL = {
        hex = "33D6FF",
        r = 0.20,
        g = 0.84,
        b = 1.00,
        label = "Travel / Inn / Stable",
        isService = true,
    },
    BANK = {
        hex = "C78BFF",
        r = 0.78,
        g = 0.55,
        b = 1.00,
        label = "Bank / Auction / Guild",
        isService = true,
    },
    OTHER = {
        hex = "B8E0D2",
        r = 0.72,
        g = 0.88,
        b = 0.82,
        label = "Other NPC Titles",
        isService = false,
    },
}

--------------------------------------------------------------------------------
-- Secret-Value Compatibility Helpers (WoW 12.x Midnight / _forever_ & 1.15.x)
--------------------------------------------------------------------------------
function ns:IsSecret(val)
    if issecretvalue then
        return issecretvalue(val) and true or false
    end
    return false
end

function ns:IsSecretTable(tbl)
    if issecrettable then
        return issecrettable(tbl) and true or false
    end
    return false
end

function ns:CanAccess(val)
    if issecretvalue and issecretvalue(val) then
        return false
    end
    if canaccessvalue then
        return canaccessvalue(val) and true or false
    end
    return true
end

--------------------------------------------------------------------------------
-- Utilities & Deep Merge
--------------------------------------------------------------------------------
local function DeepCopy(src)
    if type(src) ~= "table" then
        return src
    end
    local copy = {}
    for k, v in pairs(src) do
        copy[k] = DeepCopy(v)
    end
    return copy
end

local function DeepMergeDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if type(v) == "table" then
            if type(target[k]) ~= "table" then
                target[k] = DeepCopy(v)
            else
                DeepMergeDefaults(target[k], v)
            end
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

function ns:Print(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cff33d6ffRG's Simple Nameplates:|r " .. tostring(msg))
    end
end

function ns:IsClassicEra()
    return (WOW_PROJECT_ID ~= nil and WOW_PROJECT_CLASSIC ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CLASSIC)
end

function ns:GetMaxClientNameplateDistance()
    if self:IsClassicEra() then
        return 20
    end
    return 41
end

function ns:SafeRegisterEvent(frame, event)
    if not frame or not frame.RegisterEvent then
        return false
    end
    local ok = pcall(frame.RegisterEvent, frame, event)
    return ok
end

local function MigrateDB(db)
    local ver = tonumber(db.dbVersion) or 1
    if ver < 2 then
        -- Migrate aggressive v0.1.0 defaults to refined v0.1.1 defaults
        if db.worldTextMinSize == 12 then
            db.worldTextMinSize = ns.DEFAULTS.worldTextMinSize
        end
        if db.barWidth == 128 then
            db.barWidth = ns.DEFAULTS.barWidth
        end
        if db.barHeight == 12 then
            db.barHeight = ns.DEFAULTS.barHeight
        end
        if db.nameFontSize == 12 then
            db.nameFontSize = ns.DEFAULTS.nameFontSize
        end
        if db.subtitleFontSize == 11 then
            db.subtitleFontSize = ns.DEFAULTS.subtitleFontSize
        end
        if db.healthFontSize == 10 then
            db.healthFontSize = ns.DEFAULTS.healthFontSize
        end
        if db.nonTargetAlpha == 0.65 then
            db.nonTargetAlpha = ns.DEFAULTS.nonTargetAlpha
        end
        if db.targetScaleBoost == 1.12 then
            db.targetScaleBoost = ns.DEFAULTS.targetScaleBoost
        end
        db.dbVersion = ns.DB_VERSION
    end
end

function ns:InitDB()
    local isExisting = (type(WoWNameplatesDB) == "table" and next(WoWNameplatesDB) ~= nil)
    if type(WoWNameplatesDB) ~= "table" then
        WoWNameplatesDB = {}
    end
    if isExisting then
        MigrateDB(WoWNameplatesDB)
    end
    DeepMergeDefaults(WoWNameplatesDB, self.DEFAULTS)
    WoWNameplatesDB.dbVersion = self.DB_VERSION
    self.db = WoWNameplatesDB
end

function ns:ResetDB()
    if type(WoWNameplatesDB) ~= "table" then
        WoWNameplatesDB = {}
    end
    for k in pairs(WoWNameplatesDB) do
        WoWNameplatesDB[k] = nil
    end
    DeepMergeDefaults(WoWNameplatesDB, self.DEFAULTS)
    WoWNameplatesDB.dbVersion = self.DB_VERSION
    self.db = WoWNameplatesDB
end

--------------------------------------------------------------------------------
-- Safe CVar Management (Combat-Lockdown & Cross-Client Safe)
--------------------------------------------------------------------------------
local pendingCVarAction = nil

ns.MANAGED_CVARS = {
    "nameplateShowEnemies",
    "nameplateMaxDistance",
    "nameplateTargetBehindMaxDistance",
    "clampTargetNameplateToScreen",
    "nameplateShowAll",
    "nameplateMinScale",
    "nameplateMaxScale",
    "nameplateGlobalScale",
    "nameplateSelectedScale",
    "nameplateMinAlpha",
    "nameplateMaxAlpha",
    "nameplateSelectedAlpha",
    "nameplateNotSelectedAlpha",
    "nameplateMinScaleDistance",
    "nameplateMaxScaleDistance",
    "nameplateMinAlphaDistance",
    "nameplateMaxAlphaDistance",
    "nameplateOccludedAlphaMult",
    "nameplateShowFriendlyNPCs",
    "nameplateShowFriends",
    "UnitNameNPC",
    "UnitNameHostleNPC",
    "UnitNameFriendlySpecialNPCName",
    "UnitNameInteractiveNPC",
    "UnitNameEnemyPlayerName",
    "UnitNameFriendlyPlayerName",
    "WorldTextMinSize",
}

function ns:SafeSetCVar(name, value)
    if InCombatLockdown and InCombatLockdown() then
        return false
    end
    local strVal = tostring(value)
    if C_CVar and C_CVar.SetCVar then
        local ok = pcall(C_CVar.SetCVar, name, strVal)
        return ok
    elseif SetCVar then
        local ok = pcall(SetCVar, name, strVal)
        return ok
    end
    return false
end

function ns:SafeGetCVar(name)
    if C_CVar and C_CVar.GetCVar then
        local ok, val = pcall(C_CVar.GetCVar, name)
        if ok then
            return val
        end
    elseif GetCVar then
        local ok, val = pcall(GetCVar, name)
        if ok then
            return val
        end
    end
    return nil
end

function ns:SafeGetCVarDefault(name)
    if C_CVar and C_CVar.GetCVarDefault then
        local ok, val = pcall(C_CVar.GetCVarDefault, name)
        if ok then
            return val
        end
    elseif GetCVarDefault then
        local ok, val = pcall(GetCVarDefault, name)
        if ok then
            return val
        end
    end
    return nil
end

function ns:ApplyCVars(verbose)
    if not self.db then
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        pendingCVarAction = "apply"
        if verbose then
            self:Print("In combat -- CVar updates queued for when combat ends.")
        end
        return false
    end

    pendingCVarAction = nil
    local db = self.db

    -- 1. Nameplate visibility & range ceiling (20 yd Classic Era, 41 yd TBC+/Retail)
    if db.maximizeDistance then
        local maxDist = self:GetMaxClientNameplateDistance()
        self:SafeSetCVar("nameplateShowEnemies", 1)
        self:SafeSetCVar("nameplateMaxDistance", maxDist)
        self:SafeSetCVar("nameplateTargetBehindMaxDistance", 30)
        self:SafeSetCVar("clampTargetNameplateToScreen", 1)
        self:SafeSetCVar("nameplateShowAll", 1)
    end

    -- 2. Keep plate scale & alpha consistent to the edge of nameplate range
    -- (Restore distance-ramp CVars to defaults if previously modified, then lock min/max to 1)
    if db.disableDistanceFade then
        local defMinScaleDist = self:SafeGetCVarDefault("nameplateMinScaleDistance")
        local defMaxScaleDist = self:SafeGetCVarDefault("nameplateMaxScaleDistance")
        local defMinAlphaDist = self:SafeGetCVarDefault("nameplateMinAlphaDistance")
        local defMaxAlphaDist = self:SafeGetCVarDefault("nameplateMaxAlphaDistance")
        if defMinScaleDist ~= nil then
            self:SafeSetCVar("nameplateMinScaleDistance", defMinScaleDist)
        end
        if defMaxScaleDist ~= nil then
            self:SafeSetCVar("nameplateMaxScaleDistance", defMaxScaleDist)
        end
        if defMinAlphaDist ~= nil then
            self:SafeSetCVar("nameplateMinAlphaDistance", defMinAlphaDist)
        end
        if defMaxAlphaDist ~= nil then
            self:SafeSetCVar("nameplateMaxAlphaDistance", defMaxAlphaDist)
        end

        self:SafeSetCVar("nameplateMinScale", 1)
        self:SafeSetCVar("nameplateMaxScale", 1)
        self:SafeSetCVar("nameplateGlobalScale", 1)
        self:SafeSetCVar("nameplateSelectedScale", 1)
        self:SafeSetCVar("nameplateMinAlpha", 1)
        self:SafeSetCVar("nameplateMaxAlpha", 1)
        self:SafeSetCVar("nameplateSelectedAlpha", 1)
        self:SafeSetCVar("nameplateNotSelectedAlpha", 1)
        self:SafeSetCVar("nameplateOccludedAlphaMult", 0.60)
    end

    -- 3. Friendly NPC nameplates (open world / towns; instances remain Blizzard-controlled)
    if db.enableFriendlyNPCPlates then
        self:SafeSetCVar("nameplateShowFriendlyNPCs", 1)
        self:SafeSetCVar("nameplateShowFriends", 1)
        self:SafeSetCVar("nameplateShowAll", 1)
    else
        self:SafeSetCVar("nameplateShowFriendlyNPCs", 0)
    end

    -- 4. Long-range (>20 yd) floating 3D world names (crisp, non-blurry default)
    if db.boostWorldNames then
        self:SafeSetCVar("UnitNameNPC", 1)
        self:SafeSetCVar("UnitNameHostleNPC", 1)
        self:SafeSetCVar("UnitNameFriendlySpecialNPCName", 1)
        self:SafeSetCVar("UnitNameInteractiveNPC", 1)
        self:SafeSetCVar("UnitNameEnemyPlayerName", 1)
        self:SafeSetCVar("UnitNameFriendlyPlayerName", 1)
        local minSize = db.worldTextMinSize
        if minSize == nil then
            minSize = self.DEFAULTS.worldTextMinSize
        end
        self:SafeSetCVar("WorldTextMinSize", minSize)
    else
        local defaultMinSize = self:SafeGetCVarDefault("WorldTextMinSize")
        if defaultMinSize ~= nil then
            self:SafeSetCVar("WorldTextMinSize", defaultMinSize)
        end
        local defaultUnitNameNPC = self:SafeGetCVarDefault("UnitNameNPC")
        if defaultUnitNameNPC ~= nil then
            self:SafeSetCVar("UnitNameNPC", defaultUnitNameNPC)
        end
        local defaultHostileNPC = self:SafeGetCVarDefault("UnitNameHostleNPC")
        if defaultHostileNPC ~= nil then
            self:SafeSetCVar("UnitNameHostleNPC", defaultHostileNPC)
        end
    end

    if verbose then
        local activeDist = self:SafeGetCVar("nameplateMaxDistance") or "?"
        local activeEnemies = self:SafeGetCVar("nameplateShowEnemies") or "?"
        local activeMinText = self:SafeGetCVar("WorldTextMinSize") or "?"
        self:Print(string.format(
            "CVars applied (enemies=%s, range=%s yd, friendlyNPC=%s, worldTextMin=%s).",
            tostring(activeEnemies),
            tostring(activeDist),
            db.enableFriendlyNPCPlates and "ON" or "OFF",
            tostring(activeMinText)
        ))
    end
    return true
end

function ns:RestoreDefaultCVars(verbose)
    if InCombatLockdown and InCombatLockdown() then
        pendingCVarAction = "restore"
        if verbose then
            self:Print("In combat -- CVar restore queued for when combat ends.")
        end
        return false
    end

    pendingCVarAction = nil
    for i = 1, #self.MANAGED_CVARS do
        local cvarName = self.MANAGED_CVARS[i]
        local defVal = self:SafeGetCVarDefault(cvarName)
        if defVal ~= nil then
            self:SafeSetCVar(cvarName, defVal)
        end
    end

    if verbose then
        self:Print("Restored Blizzard default values for all managed nameplate & world-name CVars.")
    end
    return true
end

--------------------------------------------------------------------------------
-- NPC Subtitle Tooltip Scanner & Session Cache (1.15.x + 12.x Secret-Safe)
--------------------------------------------------------------------------------
local scanTooltip = nil
local npcSubtitleCache = {}
local npcSubtitleCacheCount = 0

local function EnsureScanTooltip()
    if scanTooltip then
        return scanTooltip
    end
    local ok, tip = pcall(CreateFrame, "GameTooltip", "WoWNameplatesScanTooltip", UIParent, "GameTooltipTemplate")
    if ok and tip then
        scanTooltip = tip
        pcall(scanTooltip.SetOwner, scanTooltip, WorldFrame, "ANCHOR_NONE")
    end
    return scanTooltip
end

local function StripColorCodes(text)
    if not ns:CanAccess(text) or type(text) ~= "string" then
        return ""
    end
    local cleaned = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    cleaned = cleaned:match("^%s*(.-)%s*$") or ""
    -- Strip surrounding angle brackets if present so formatting is consistent
    local inner = cleaned:match("^<(.+)>$")
    if inner then
        cleaned = inner:match("^%s*(.-)%s*$") or ""
    end
    return cleaned
end

local function IsNonSubtitleLine(line)
    if not ns:CanAccess(line) or type(line) ~= "string" or line == "" then
        return true
    end
    local lower = string.lower(line)

    -- Numeric or unknown-level prefix (e.g. "60 Humanoid", "?? Boss")
    if lower:find("^%d") or lower:find("^%?%?") then
        return true
    end

    -- English and localized "Level ..." prefix
    if lower:find("^level[%s:]") or lower == "level" then
        return true
    end
    if type(LEVEL) == "string" and LEVEL ~= "" then
        local locLevel = string.lower(LEVEL):gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
        if lower:find("^" .. locLevel .. "[%s:]") or lower == string.lower(LEVEL) then
            return true
        end
    end

    -- Common non-subtitle tooltip lines
    if lower == "boss"
        or lower == "corpse"
        or lower == "pvp"
        or lower == "alliance"
        or lower == "horde"
        or lower == "neutral"
        or lower == "skinnable"
        or lower == "mineable"
        or lower == "herbalism"
        or lower:find("%(boss%)")
        or lower:find("^requires ")
    then
        return true
    end

    return false
end

function ns:GetNPCIDFromGUID(guid)
    if not self:CanAccess(guid) or type(guid) ~= "string" then
        return nil, nil
    end
    local unitType, npcID = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return npcID, unitType
end

local function ReadUnitTooltipLines(unitToken)
    -- 1. Prefer modern C_TooltipInfo (10.x-12.x / _forever_) when available
    if C_TooltipInfo and C_TooltipInfo.GetUnit then
        local ok, data = pcall(C_TooltipInfo.GetUnit, unitToken)
        if ok and data and not ns:IsSecretTable(data) then
            local lines = data.lines
            if type(lines) == "table" and not ns:IsSecretTable(lines) then
                local l1 = lines[1]
                local l2 = lines[2]
                local text1 = (type(l1) == "table" and not ns:IsSecretTable(l1)) and l1.leftText or nil
                local text2 = (type(l2) == "table" and not ns:IsSecretTable(l2)) and l2.leftText or nil
                if ns:CanAccess(text1) then
                    if not ns:CanAccess(text2) then
                        text2 = nil
                    end
                    return text1, text2
                end
            end
        end
    end

    -- 2. Fallback to hidden GameTooltip scanner (Classic Era 1.15.x)
    local tip = EnsureScanTooltip()
    if not tip then
        return nil, nil
    end
    local ok = pcall(function()
        tip:SetOwner(WorldFrame, "ANCHOR_NONE")
        tip:SetUnit(unitToken)
    end)
    if not ok then
        return nil, nil
    end

    local line1FS = _G["WoWNameplatesScanTooltipTextLeft1"]
    local line2FS = _G["WoWNameplatesScanTooltipTextLeft2"]
    local text1 = line1FS and line1FS:GetText() or nil
    local text2 = line2FS and line2FS:GetText() or nil

    if not ns:CanAccess(text1) then
        return nil, nil
    end
    if not ns:CanAccess(text2) then
        text2 = nil
    end
    return text1, text2
end

function ns:GetNPCSubtitle(unitToken)
    if not self:CanAccess(unitToken) or type(unitToken) ~= "string" or not UnitExists(unitToken) then
        return nil
    end
    local isPlayer = UnitIsPlayer(unitToken)
    if self:CanAccess(isPlayer) and isPlayer then
        return nil
    end

    local guid = UnitGUID(unitToken)
    local npcID, unitType = self:GetNPCIDFromGUID(guid)
    local canCache = (npcID ~= nil and (unitType == "Creature" or unitType == "Vehicle"))

    if canCache then
        local cached = npcSubtitleCache[npcID]
        if cached ~= nil then
            if cached == false then
                return nil
            end
            return cached
        end
    end

    -- Avoid tooltip scraping during combat lockdown (cached results above still return)
    if InCombatLockdown and InCombatLockdown() then
        return nil
    end

    local line1, rawLine2 = ReadUnitTooltipLines(unitToken)
    if not self:CanAccess(line1) or type(line1) ~= "string" or line1 == "" or line1 == UNKNOWN or line1 == UNKNOWNOBJECT then
        -- Tooltip data not loaded or restricted; do not cache negative result
        return nil
    end

    local cleaned = StripColorCodes(rawLine2)

    if IsNonSubtitleLine(cleaned) then
        if canCache then
            npcSubtitleCache[npcID] = false
            npcSubtitleCacheCount = npcSubtitleCacheCount + 1
        end
        return nil
    end

    if canCache then
        npcSubtitleCache[npcID] = cleaned
        npcSubtitleCacheCount = npcSubtitleCacheCount + 1
    end
    return cleaned
end

function ns:GetSubtitleCacheCount()
    return npcSubtitleCacheCount
end

function ns:ClearSubtitleCache()
    npcSubtitleCache = {}
    npcSubtitleCacheCount = 0
end

--------------------------------------------------------------------------------
-- NPC Role Subtitle Classification
--------------------------------------------------------------------------------
local TRAVEL_PATTERNS = {
    "flight master",
    "gryphon master",
    "wind rider master",
    "hippogryph master",
    "bat handler",
    "innkeeper",
    "stable master",
}

local BANK_PATTERNS = {
    "banker",
    "auctioneer",
    "guild master",
    "tabard",
    "vault",
}

local TRAINER_EXCLUDED_MASTER_PATTERNS = {
    "battleground",
    "battlemaster",
    "quartermaster",
    "harbormaster",
    "postmaster",
    "brewmaster",
}

local VENDOR_PATTERNS = {
    "smith",
    "armorer",
    "vendor",
    "merchant",
    "goods",
    "supplies",
    "repair",
    "reagents",
    "bowyer",
    "gunsmith",
    "clothier",
    "leather",
    "fisherman",
    "butcher",
    "baker",
    "poison",
    "trade",
    "fletcher",
    "quartermaster",
    "food",
    "drink",
    "ammunition",
}

local function MatchesAny(lowerText, patterns)
    for i = 1, #patterns do
        if lowerText:find(patterns[i], 1, true) then
            return true
        end
    end
    return false
end

function ns:ClassifySubtitle(text)
    if not self:CanAccess(text) or type(text) ~= "string" or text == "" then
        return "OTHER", self.SUBTITLE_CATEGORIES.OTHER
    end

    local lower = string.lower(StripColorCodes(text))

    -- 1. Travel / Inn / Stable (checked before Trainers so Flight/Stable Master match Cyan)
    if MatchesAny(lower, TRAVEL_PATTERNS) then
        return "TRAVEL", self.SUBTITLE_CATEGORIES.TRAVEL
    end

    -- 2. Bank / Auction / Guild (checked before Trainers so Guild Master matches Light Purple)
    if MatchesAny(lower, BANK_PATTERNS) then
        return "BANK", self.SUBTITLE_CATEGORIES.BANK
    end

    -- 3. Trainers & Instructors (checked before Portal/Vendors so Portal Trainer & Blacksmithing Trainer match Gold)
    if lower:find("trainer", 1, true) or lower:find("instructor", 1, true) then
        return "TRAINER", self.SUBTITLE_CATEGORIES.TRAINER
    end
    if lower:find("master", 1, true) and not MatchesAny(lower, TRAINER_EXCLUDED_MASTER_PATTERNS) then
        return "TRAINER", self.SUBTITLE_CATEGORIES.TRAINER
    end

    -- Non-trainer portals belong to Travel
    if lower:find("portal", 1, true) then
        return "TRAVEL", self.SUBTITLE_CATEGORIES.TRAVEL
    end

    -- 4. Smiths / Vendors / Repair / Supplies
    if MatchesAny(lower, VENDOR_PATTERNS) then
        return "VENDOR", self.SUBTITLE_CATEGORIES.VENDOR
    end

    -- 5. Other NPC subtitles (guards, faction titles, quest NPCs, battlemasters)
    return "OTHER", self.SUBTITLE_CATEGORIES.OTHER
end

--------------------------------------------------------------------------------
-- Addon Lifecycle Event Driver
--------------------------------------------------------------------------------
local coreFrame = CreateFrame("Frame")
coreFrame:RegisterEvent("ADDON_LOADED")
coreFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
coreFrame:RegisterEvent("PLAYER_REGEN_ENABLED")

coreFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON_NAME then
            return
        end
        ns:InitDB()
        if ns.InitNameplates then
            ns:InitNameplates()
        end
        if ns.InitOptions then
            ns:InitOptions()
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        ns:ApplyCVars(false)
        if ns.RefreshAllNameplates then
            ns:RefreshAllNameplates()
            if C_Timer and C_Timer.After then
                C_Timer.After(0.5, function()
                    if ns.RefreshAllNameplates then
                        ns:RefreshAllNameplates()
                    end
                end)
            end
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingCVarAction == "apply" then
            ns:ApplyCVars(false)
        elseif pendingCVarAction == "restore" then
            ns:RestoreDefaultCVars(true)
        end
        if ns.RefreshAllNameplates then
            ns:RefreshAllNameplates()
        end
    end
end)
