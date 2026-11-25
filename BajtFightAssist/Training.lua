-- Bajt's Fight Assist: training logic without frames. Reads the class trainer, counts ranks to train and old ranks on
-- the action bars, alerts on an old rank cast and finds the nearest trainer. See docs/plan-trainer-ranks.md.
local ADDON, BFA = ...
local T = {}
BFA.Training = T

-- Client functions the feature depends on, reported by /bfa probe.
local PROBES = {
    "C_Map.SetUserWaypoint", "UiMapPoint.CreateFromCoordinates", "C_SuperTrack.SetSuperTrackedUserWaypoint",
    "C_Map.GetWorldPosFromMapPos", "WorldMapFrame.AddDataProvider", "GetTrainerServiceInfo",
    "GetTrainerServiceLevelReq", "GameTooltip.SetTrainerService", "GetActionInfo", "GetMacroSpell", "IsPlayerSpell",
    "IsTradeskillTrainer",
}

-- Resolve a dotted global name without erroring on a missing parent.
local function Resolve(name)
    local v = _G
    for part in name:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        local ok, nxt = pcall(function() return v[part] end)
        if not ok then return nil end
        v = nxt
    end
    return v
end

function T.Probe()
    local out = {}
    for _, name in ipairs(PROBES) do
        out[#out + 1] = { name = name, ok = type(Resolve(name)) == "function" }
    end
    return out
end

local function Log(text) BFA:Log("Train", text) end

---------------------------------------------------------------------------
-- Rank table
---------------------------------------------------------------------------
-- First integer in the rank text, so localized texts ("Rang 3") work too.
function T.ParseRank(text)
    if type(text) ~= "string" then return nil end
    return tonumber(text:match("%d+"))
end

-- rows: { name, rankText, level, cost, spell } -> { [name] = { {rank, spell, level, cost}, ... } sorted by rank }
function T.BuildFamilies(rows)
    local families = {}
    for _, row in ipairs(rows) do
        local list = families[row.name] or {}
        families[row.name] = list
        list[#list + 1] = { rank = T.ParseRank(row.rankText) or 1, spell = row.spell, level = row.level, cost = row.cost }
    end
    for _, list in pairs(families) do table.sort(list, function(a, b) return a.rank < b.rank end) end
    return families
end

local FILTERS = { "available", "unavailable", "used" }
local scanTip
local reading = false

local function SpellFromTooltip(i)
    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "BajtFightAssistScanTip", UIParent, "GameTooltipTemplate")
    end
    scanTip:SetOwner(UIParent, "ANCHOR_NONE")
    scanTip:SetTrainerService(i)
    local _, id = scanTip:GetSpell()
    return type(id) == "number" and id or nil
end

-- Every service of the open trainer, all filters on, the player's filters restored afterwards.
-- nil for a profession trainer, an empty list, a failed read or a call made while a read is running.
function T.ReadTrainer()
    if reading then return nil end
    if IsTradeskillTrainer and IsTradeskillTrainer() then
        Log("trainer ignored: profession trainer")
        return nil
    end
    reading = true
    local saved = {}
    for _, f in ipairs(FILTERS) do saved[f] = GetTrainerServiceTypeFilter(f) end
    local ok, rows = pcall(function()
        for _, f in ipairs(FILTERS) do SetTrainerServiceTypeFilter(f, 1) end
        local out = {}
        for i = 1, GetNumTrainerServices() do
            local name, rankText, kind = GetTrainerServiceInfo(i)
            if name and kind ~= "header" then
                local cost = GetTrainerServiceCost and GetTrainerServiceCost(i) or nil
                out[#out + 1] = { name = name, rankText = rankText, level = GetTrainerServiceLevelReq(i),
                    cost = cost, spell = SpellFromTooltip(i) }
            end
        end
        return out
    end)
    for _, f in ipairs(FILTERS) do pcall(SetTrainerServiceTypeFilter, f, saved[f]) end
    reading = false
    if not ok then
        Log("trainer read failed: " .. tostring(rows))
        return nil
    end
    if #rows == 0 then
        Log("trainer ignored: no services")
        return nil
    end
    return rows
end

-- Where the player stands now (next to the trainer during a capture).
local function PlayerPosition()
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return map end
    local x, y = pos:GetXY()
    return map, x, y
end

-- NPC ID is the sixth field of a creature GUID: Creature-0-<server>-<instance>-<zone>-<npcID>-<spawn>.
local function NpcID(guid)
    if type(guid) ~= "string" then return nil end
    local i = 0
    for part in guid:gmatch("[^%-]+") do
        i = i + 1
        if i == 6 then return tonumber(part) end
    end
    return nil
end

function T.Capture(class)
    local rows = T.ReadTrainer()
    if not rows then return false end
    local families = T.BuildFamilies(rows)
    local withId = 0
    for _, r in ipairs(rows) do if r.spell then withId = withId + 1 end end
    BFA.db.training[class] = { captured = time(), coreVersion = BFA.version, families = families }
    local npc = NpcID(UnitGUID("npc"))
    local name = UnitName("npc")
    local okPos, map, x, y = pcall(PlayerPosition)
    if not okPos then map, x, y = nil, nil, nil end
    if npc then
        BFA.db.trainers[class] = BFA.db.trainers[class] or {}
        BFA.db.trainers[class][npc] = { npc = npc, name = name, faction = UnitFactionGroup("player"), mapID = map,
            x = x, y = y, confirmed = true, seen = time() }
    end
    Log(string.format("capture %s: %d rows, %d with spell id, trainer %s (%s) map %s %s,%s", class, #rows, withId,
        tostring(name), tostring(npc), tostring(map), tostring(x), tostring(y)))
    for _, r in ipairs(rows) do
        Log(string.format("  %s | %s | level %s | cost %s | spell %s", r.name, tostring(r.rankText), tostring(r.level),
            tostring(r.cost), tostring(r.spell)))
    end
    return true
end

-- The training table a module registered for this class, if any.
local function ModuleTraining(class)
    for _, name in ipairs(BFA.moduleOrder) do
        local tr = BFA.modules[name].training
        if type(tr) == "table" and tr.class == class then return tr end
    end
    return nil
end
T.ModuleTraining = ModuleTraining

function T.Families(class)
    local c = BFA.db.training[class]
    if c and c.families then return c.families end
    local tr = ModuleTraining(class)
    return tr and tr.ranks or nil
end
