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

---------------------------------------------------------------------------
-- Counts
---------------------------------------------------------------------------
local NEXT_RANKS = 5
local MAX_SLOT = 180

function T.CharKey() return tostring(GetRealmName()) .. "-" .. tostring(UnitName("player")) end

local function IgnoreTable(create)
    local all = BFA.db.training.ignore
    if not all and create then all = {} BFA.db.training.ignore = all end
    local mine = all and all[T.CharKey()]
    if not mine and create then mine = {} all[T.CharKey()] = mine end
    return mine
end

function T.IsIgnored(family)
    local t = IgnoreTable(false)
    return t and t[family] == true or false
end

function T.SetIgnored(family, on)
    IgnoreTable(true)[family] = on and true or nil
    Log("keep low rank " .. family .. " = " .. tostring(on and true or false))
end

-- Fill missing spell IDs from the spellbook by name and rank text.
local function FillFromSpellbook(families)
    local missing = false
    for _, list in pairs(families) do
        for _, e in ipairs(list) do if not e.spell then missing = true end end
    end
    if not missing or not GetNumSpellTabs then return end
    for tab = 1, GetNumSpellTabs() do
        local _, _, offset, count = GetSpellTabInfo(tab)
        for i = offset + 1, offset + count do
            local name, sub = GetSpellBookItemName(i, "spell")
            local list = name and families[name]
            if list then
                local rank = T.ParseRank(sub) or 1
                for _, e in ipairs(list) do
                    if e.rank == rank and not e.spell then
                        local _, id = GetSpellBookItemInfo(i, "spell")
                        if type(id) == "number" then
                            e.spell = id
                            Log(string.format("spell id from spellbook: %s %d = %d", name, rank, id))
                        end
                    end
                end
            end
        end
    end
end

local function Known(e) return e.spell ~= nil and IsPlayerSpell(e.spell) == true end

-- Is the rank below entry i known? When the table has no entry for it (talent spells: the trainer lists only rank 2
-- and up), the player must know some rank of the spell by name.
local function PrevKnown(family, list, i)
    local e = list[i]
    if e.rank <= 1 then return true end
    local prev = list[i - 1]
    if prev and prev.rank == e.rank - 1 then return Known(prev) end
    return GetSpellInfo and GetSpellInfo(family) ~= nil or false
end

-- Spell IDs on the action bars, through macros when GetMacroSpell exists.
local function BarSpells()
    local out = {}
    for slot = 1, MAX_SLOT do
        if HasAction(slot) then
            local kind, id = GetActionInfo(slot)
            if kind == "macro" then
                id = GetMacroSpell and GetMacroSpell(id) or nil
            elseif kind ~= "spell" then
                id = nil
            end
            if type(id) == "number" then out[#out + 1] = id end
        end
    end
    return out
end

local function ByLevelName(a, b)
    if a.level ~= b.level then return a.level < b.level end
    return a.family < b.family
end

function T.Recompute()
    if UnitAffectingCombat("player") then
        T.dirty = true
        return nil
    end
    local class = select(2, UnitClass("player"))
    local families = T.Families(class)
    if not families then return nil end
    local ok, err = pcall(FillFromSpellbook, families)
    if not ok then Log("spellbook fill failed: " .. tostring(err)) end
    local level = UnitLevel("player")
    local result = { class = class, level = level, trainable = {}, stale = {}, nextRanks = {}, cost = 0 }
    local byspell, knownRank, nextAll = {}, {}, {}
    for family, list in pairs(families) do
        local top = 0
        for i, e in ipairs(list) do
            if e.spell then byspell[e.spell] = { family = family, rank = e.rank } end
            if Known(e) then top = e.rank end
            local prevKnown = PrevKnown(family, list, i)
            if not Known(e) and prevKnown and e.level <= level then
                result.trainable[#result.trainable + 1] = { family = family, rank = e.rank, level = e.level, cost = e.cost }
                result.cost = result.cost + (e.cost or 0)
            end
        end
        knownRank[family] = top
        -- Next ranks: only families whose rank 1 is known or trainable now.
        local first = list[1]
        if first and (Known(first) or (first.level <= level and PrevKnown(family, list, 1))) then
            for _, e in ipairs(list) do
                if e.level > level then nextAll[#nextAll + 1] = { family = family, rank = e.rank, level = e.level } end
            end
        end
    end
    table.sort(result.trainable, ByLevelName)
    table.sort(nextAll, ByLevelName)
    for i = 1, math.min(NEXT_RANKS, #nextAll) do result.nextRanks[i] = nextAll[i] end
    T.byspell = byspell
    T.knownRank = knownRank
    local okBar, spells = pcall(BarSpells)
    if not okBar then
        Log("action bar scan failed: " .. tostring(spells))
        spells = {}
    end
    local lowest = {}
    for _, id in ipairs(spells) do
        local b = byspell[id]
        if b and b.rank < (knownRank[b.family] or 0) and not T.IsIgnored(b.family) then
            if not lowest[b.family] or b.rank < lowest[b.family] then lowest[b.family] = b.rank end
        end
    end
    for family, rank in pairs(lowest) do
        result.stale[#result.stale + 1] = { family = family, barRank = rank, knownRank = knownRank[family] }
    end
    table.sort(result.stale, function(a, b) return a.family < b.family end)
    T.dirty = false
    T.result = result
    Log(string.format("recompute level %d: %d to train, %d old on bars, cost %d", level, #result.trainable,
        #result.stale, result.cost))
    return result
end

---------------------------------------------------------------------------
-- Old rank alert: at most one floating text per fight, whatever the spell
---------------------------------------------------------------------------
local unreadableLogged = false

function T.OnCast(spellID)
    if (issecretvalue and issecretvalue(spellID)) or type(spellID) ~= "number" then
        if not unreadableLogged then
            unreadableLogged = true
            Log("cast spell id unreadable (" .. type(spellID) .. ")")
        end
        return nil
    end
    local b = T.byspell and T.byspell[spellID]
    local top = b and T.knownRank and T.knownRank[b.family]
    if not b or not top or b.rank >= top or T.IsIgnored(b.family) then return nil end
    local show = not T.alerted and BFA.db.oldRankFloat
    Log(string.format("old rank cast %s %d/%d combat=%s shown=%s", b.family, b.rank, top,
        tostring(UnitAffectingCombat("player") and true or false), tostring(show and true or false)))
    if not show then return nil end
    T.alerted = true
    local text = string.format("OLD RANK: %s %d (you know %d)", b.family, b.rank, top)
    if BFA.UI and BFA.UI.FloatText then BFA.UI.FloatText(text, BFA.COLORS.warn) end
    return text
end

function T.OnCombatStart()
    T.alerted = false
    unreadableLogged = false
end

function T.OnCombatEnd()
    T.alerted = false
    unreadableLogged = false
    if T.dirty then T.Recompute() end
end
