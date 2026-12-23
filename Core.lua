local ADDON_NAME, ns = ...

ns.ADDON_NAME = ADDON_NAME
ns.VERSION = "0.1.0"

--------------------------------------------------------------------------------
-- Default SavedVariables Configuration
--------------------------------------------------------------------------------
ns.DEFAULTS = {
    barWidth = 128,
    barHeight = 12,
    plateScale = 1.0,
    nameFontSize = 12,
    subtitleFontSize = 11,
    healthFontSize = 10,
    showHealthText = "PERCENT", -- "NONE" | "PERCENT" | "CURRENT" | "BOTH"
    showLevel = true,
    classColorPlayers = true,
    showCastBar = true,
    targetHighlight = true,
    nonTargetAlpha = 0.65,
    targetScaleBoost = 1.12,
    friendlyNPCNameOnly = true,
    showNPCSubtitles = true,
    showPlayerGuilds = true,
    enableFriendlyNPCPlates = true,
    maximizeDistance = true,
    disableDistanceFade = true,
    boostWorldNames = true,
    worldTextMinSize = 12,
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
        DEFAULT_CHAT_FRAME:AddMessage("|cff33d6ffWoW Nameplates:|r " .. tostring(msg))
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

function ns:InitDB()
    if type(WoWNameplatesDB) ~= "table" then
        WoWNameplatesDB = {}
    end
    DeepMergeDefaults(WoWNameplatesDB, self.DEFAULTS)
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
    self.db = WoWNameplatesDB
end

--------------------------------------------------------------------------------
-- Safe CVar Management (Combat-Lockdown & Cross-Client Safe)
--------------------------------------------------------------------------------
local pendingCVarAction = nil

ns.MANAGED_CVARS = {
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
        self:SafeSetCVar("nameplateMaxDistance", maxDist)
        self:SafeSetCVar("nameplateTargetBehindMaxDistance", 30)
        self:SafeSetCVar("clampTargetNameplateToScreen", 1)
        self:SafeSetCVar("nameplateShowAll", 1)
    end

    -- 2. Eliminate distance shrink & distance fade so plates stay crisp to range edge
    if db.disableDistanceFade then
        self:SafeSetCVar("nameplateMinScale", 1)
        self:SafeSetCVar("nameplateMaxScale", 1)
        self:SafeSetCVar("nameplateGlobalScale", 1)
        self:SafeSetCVar("nameplateSelectedScale", 1)
        self:SafeSetCVar("nameplateMinAlpha", 1)
        self:SafeSetCVar("nameplateMaxAlpha", 1)
        self:SafeSetCVar("nameplateSelectedAlpha", 1)
        self:SafeSetCVar("nameplateNotSelectedAlpha", 1)
        self:SafeSetCVar("nameplateMinScaleDistance", 0)
        self:SafeSetCVar("nameplateMaxScaleDistance", 40)
        self:SafeSetCVar("nameplateMinAlphaDistance", 0)
        self:SafeSetCVar("nameplateMaxAlphaDistance", 40)
        self:SafeSetCVar("nameplateOccludedAlphaMult", 0.55)
    end

    -- 3. Friendly NPC nameplates (open world / towns; instances remain Blizzard-controlled)
    if db.enableFriendlyNPCPlates then
        self:SafeSetCVar("nameplateShowFriendlyNPCs", 1)
        self:SafeSetCVar("nameplateShowFriends", 1)
        self:SafeSetCVar("nameplateShowAll", 1)
    else
        self:SafeSetCVar("nameplateShowFriendlyNPCs", 0)
    end

    -- 4. Long-range (>20 yd) floating 3D world-name legibility
    if db.boostWorldNames then
        self:SafeSetCVar("UnitNameNPC", 1)
        self:SafeSetCVar("UnitNameFriendlySpecialNPCName", 1)
        self:SafeSetCVar("UnitNameInteractiveNPC", 1)
        self:SafeSetCVar("UnitNameEnemyPlayerName", 1)
        self:SafeSetCVar("UnitNameFriendlyPlayerName", 1)
        self:SafeSetCVar("WorldTextMinSize", db.worldTextMinSize or 12)
    else
        local defaultMinSize = self:SafeGetCVarDefault("WorldTextMinSize")
        if defaultMinSize then
            self:SafeSetCVar("WorldTextMinSize", defaultMinSize)
        end
        local defaultUnitNameNPC = self:SafeGetCVarDefault("UnitNameNPC")
        if defaultUnitNameNPC then
            self:SafeSetCVar("UnitNameNPC", defaultUnitNameNPC)
        end
    end

    if verbose then
        local activeDist = self:SafeGetCVar("nameplateMaxDistance") or "?"
        local activeMinText = self:SafeGetCVar("WorldTextMinSize") or "?"
        self:Print(string.format(
            "CVars applied (range=%s yd, friendlyNPC=%s, worldTextMin=%s).",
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
-- NPC Subtitle Tooltip Scanner & Session Cache
--------------------------------------------------------------------------------
local scanTooltip = nil
local npcSubtitleCache = {}
local npcSubtitleCacheCount = 0

local function EnsureScanTooltip()
    if scanTooltip then
        return scanTooltip
    end
    scanTooltip = CreateFrame("GameTooltip", "WoWNameplatesScanTooltip", UIParent, "GameTooltipTemplate")
    scanTooltip:SetOwner(WorldFrame, "ANCHOR_NONE")
    return scanTooltip
end

local function StripColorCodes(text)
    if type(text) ~= "string" then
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
    if not line or line == "" then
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
    if type(guid) ~= "string" then
        return nil, nil
    end
    local unitType, npcID = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return npcID, unitType
end

function ns:GetNPCSubtitle(unitToken)
    if not unitToken or not UnitExists(unitToken) or UnitIsPlayer(unitToken) then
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

    local tip = EnsureScanTooltip()
    tip:ClearLines()
    tip:SetOwner(WorldFrame, "ANCHOR_NONE")
    tip:SetUnit(unitToken)

    local line1FS = _G["WoWNameplatesScanTooltipTextLeft1"]
    local line1 = line1FS and line1FS:GetText()
    if not line1 or line1 == "" or line1 == UNKNOWN or line1 == UNKNOWNOBJECT then
        -- Tooltip data not loaded yet; do not cache negative result
        return nil
    end

    local line2FS = _G["WoWNameplatesScanTooltipTextLeft2"]
    local rawLine2 = line2FS and line2FS:GetText()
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
    if type(text) ~= "string" or text == "" then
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
