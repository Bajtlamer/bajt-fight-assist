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
    "IsTradeskillTrainer", "GetNumTalentTabs", "GetTalentTabInfo", "GetSpellPowerCost",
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
-- Ranks come from the rank text when every row of the family has one (Classic). WoW Forever has no rank text: the
-- ranks are then numbered in order of learn level (spell IDs do not follow rank order, Sap 6770 before 2070).
function T.Renumber(list)
    for i, e in ipairs(list) do e.order = e.order or i end
    table.sort(list, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
        return a.order < b.order
    end)
    for i, e in ipairs(list) do e.rank, e.order = i, nil end
end

function T.BuildFamilies(rows)
    local families, textual = {}, {}
    for i, row in ipairs(rows) do
        local list = families[row.name] or {}
        families[row.name] = list
        local rank = T.ParseRank(row.rankText)
        if textual[row.name] == nil then textual[row.name] = true end
        if not rank then textual[row.name] = false end
        list[#list + 1] = { rank = rank or 1, spell = row.spell, level = row.level, cost = row.cost, order = i }
    end
    for name, list in pairs(families) do
        if textual[name] then
            table.sort(list, function(a, b) return a.rank < b.rank end)
            for _, e in ipairs(list) do e.order = nil end
        else
            T.Renumber(list)
        end
    end
    return families
end

local TYPES = { used = true, available = true, unavailable = true, header = true }

-- One trainer row in either format. Classic: name, rankText, type, isExpanded.
-- WoW Forever (retail style): name, type, icon, level; header expansion is not reported (nil).
local function Row(i)
    local a, b, c, d = GetTrainerServiceInfo(i)
    if TYPES[b] then return a, nil, b, nil end
    return a, b, c, d
end

local function LearnLevel(id)
    local fn = (C_Spell and C_Spell.GetSpellLevelLearned) or GetSpellLevelLearned
    if not fn or not id then return nil end
    local ok, lvl = pcall(fn, id)
    return ok and type(lvl) == "number" and lvl > 0 and lvl or nil
end
T.LearnLevel = LearnLevel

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

-- Every service of the open trainer, all filters on and all headers expanded; the player's filters and collapsed
-- headers are restored afterwards. nil for a profession trainer, a weapon master (no ranked spells), an empty list,
-- a failed read or a call made while a read is running.
function T.ReadTrainer()
    if reading then return nil, "busy" end
    if IsTradeskillTrainer and IsTradeskillTrainer() then
        Log("trainer ignored: profession trainer")
        return nil, "profession"
    end
    reading = true
    local saved, collapsed, expanded = {}, {}, false
    local ok, rows = pcall(function()
        -- WoW Forever wants booleans here ("Missing on/off parameter" for 1); 1/nil from older clients is converted.
        for _, f in ipairs(FILTERS) do
            local v = GetTrainerServiceTypeFilter(f)
            saved[f] = (v == true or v == 1)
        end
        local before = GetNumTrainerServices()
        for _, f in ipairs(FILTERS) do SetTrainerServiceTypeFilter(f, true) end
        Log(string.format("trainer services: %s before filters, %s after", tostring(before),
            tostring(GetNumTrainerServices())))
        local any = false
        for i = 1, GetNumTrainerServices() do
            local name, _, kind, isExpanded = Row(i)
            if kind == "header" and isExpanded == false then collapsed[name] = true any = true end
        end
        if any then
            if not ExpandTrainerSkillLine then error("collapsed header and no ExpandTrainerSkillLine") end
            ExpandTrainerSkillLine(0)
            expanded = true
        end
        local out = {}
        for i = 1, GetNumTrainerServices() do
            local name, rankText, kind = Row(i)
            if name and kind ~= "header" then
                local level = GetTrainerServiceLevelReq(i)
                local spell = SpellFromTooltip(i)
                -- Learned rows report level 0 in WoW Forever: ask the spell when it is learned.
                if level == 0 or level == nil then level = LearnLevel(spell) or level end
                if type(level) == "number" then
                    local cost = GetTrainerServiceCost and GetTrainerServiceCost(i) or nil
                    -- WoW Forever leaves the row's rank text empty; the spell's own subtext carries it.
                    if not T.ParseRank(rankText) and spell and GetSpellSubtext then
                        local okSub, sub = pcall(GetSpellSubtext, spell)
                        if okSub and T.ParseRank(sub) then rankText = sub end
                    end
                    out[#out + 1] = { name = name, rankText = rankText, level = level, cost = cost, spell = spell,
                        kind = kind }
                else
                    Log("trainer row without level skipped: " .. tostring(name) .. " " .. tostring(rankText))
                end
            end
        end
        return out
    end)
    if expanded and CollapseTrainerSkillLine then
        pcall(function()
            for i = GetNumTrainerServices(), 1, -1 do
                local name, _, kind = Row(i)
                if kind == "header" and collapsed[name] then CollapseTrainerSkillLine(i) end
            end
        end)
    end
    for _, f in ipairs(FILTERS) do
        if saved[f] ~= nil then pcall(SetTrainerServiceTypeFilter, f, saved[f]) end
    end
    reading = false
    if not ok then
        Log("trainer read failed: " .. tostring(rows))
        return nil, "failed"
    end
    if #rows == 0 then
        Log("trainer list empty")
        return nil, "empty"
    end
    -- A class trainer teaches several ranks of a spell; a weapon master (same window) lists every name once.
    local ranked, seen = false, {}
    for _, r in ipairs(rows) do
        if seen[r.name] or (T.ParseRank(r.rankText) or 0) >= 2 then ranked = true end
        seen[r.name] = true
    end
    if not ranked then
        Log("trainer ignored: no ranked spells (weapon master or similar)")
        for _, r in ipairs(rows) do
            Log(string.format("  row %s | rank '%s' | type %s | level %s | spell %s", tostring(r.name),
                tostring(r.rankText or ""), tostring(r.kind), tostring(r.level), tostring(r.spell)))
        end
        return nil, "unranked"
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
    local rows, reason = T.ReadTrainer()
    if not rows then return false, reason end
    local families = T.BuildFamilies(rows)
    local withId = 0
    for _, r in ipairs(rows) do if r.spell then withId = withId + 1 end end
    BFA.db.training[class] = { captured = time(), coreVersion = BFA.version, families = families }
    local npc = NpcID(UnitGUID("npc"))
    local name = UnitName("npc")
    local okPos, map, x, y = pcall(PlayerPosition)
    if not okPos then map, x, y = nil, nil, nil end
    -- The highest learn level in this trainer's list: Find trainer skips trainers that cannot teach a waiting rank.
    local teachesTo = 0
    for _, r in ipairs(rows) do if r.level > teachesTo then teachesTo = r.level end end
    if npc and map and x and y then
        BFA.db.trainers[class] = BFA.db.trainers[class] or {}
        BFA.db.trainers[class][npc] = { npc = npc, name = name, faction = UnitFactionGroup("player"), mapID = map,
            x = x, y = y, confirmed = true, seen = time(), teachesTo = teachesTo }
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

-- Spellbook entries { name, sub, id } through the modern (C_SpellBook) or the Classic API.
local function SpellbookEntries()
    local out = {}
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
            if info then
                for i = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                    local item = C_SpellBook.GetSpellBookItemInfo(i, bank)
                    if item and item.name then
                        out[#out + 1] = { name = item.name, sub = item.subName, id = item.spellID or item.actionID }
                    end
                end
            end
        end
    elseif GetNumSpellTabs then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, count = GetSpellTabInfo(tab)
            for i = offset + 1, offset + count do
                local name, sub = GetSpellBookItemName(i, "spell")
                if name then
                    local _, id = GetSpellBookItemInfo(i, "spell")
                    out[#out + 1] = { name = name, sub = sub, id = id }
                end
            end
        end
    end
    return out
end

-- Complete the families from the spellbook: fill missing spell IDs by rank text (Classic), and add ranks the trainer
-- does not teach, such as the rank 1 a character starts with (Sinister Strike 1752), renumbering by learn level.
local function FillFromSpellbook(families)
    for _, sb in ipairs(SpellbookEntries()) do
        local list = families[sb.name]
        if list and type(sb.id) == "number" then
            local present = false
            for _, e in ipairs(list) do if e.spell == sb.id then present = true end end
            if not present then
                local rank = T.ParseRank(sb.sub)
                local filled = false
                if rank then
                    for _, e in ipairs(list) do
                        if e.rank == rank and not e.spell then
                            e.spell, filled = sb.id, true
                            Log(string.format("spell id from spellbook: %s %d = %d", sb.name, rank, sb.id))
                        end
                    end
                end
                if not filled then
                    list[#list + 1] = { rank = rank or 0, spell = sb.id, level = LearnLevel(sb.id) or 0, cost = 0 }
                    if rank then
                        table.sort(list, function(a, b) return a.rank < b.rank end)
                    else
                        T.Renumber(list)
                    end
                    Log(string.format("rank from spellbook: %s spell %d", sb.name, sb.id))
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
    local info = (C_Spell and C_Spell.GetSpellInfo) or GetSpellInfo
    return info and info(family) ~= nil or false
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

-- level: the new level from PLAYER_LEVEL_UP (UnitLevel may still return the old one); default UnitLevel.
local lastSummary
function T.Recompute(newLevel)
    if UnitAffectingCombat("player") then
        T.dirty = true
        return nil
    end
    local class = select(2, UnitClass("player"))
    local families = T.Families(class)
    if not families then
        T.result = nil
        return nil
    end
    local ok, err = pcall(FillFromSpellbook, families)
    if not ok then Log("spellbook fill failed: " .. tostring(err)) end
    local level = math.max(UnitLevel("player") or 1, newLevel or 0)
    local result = { class = class, level = level, trainable = {}, stale = {}, nextRanks = {}, cost = 0 }
    local byspell, knownRank, nextAll, trainableRank = {}, {}, {}, {}
    for family, list in pairs(families) do
        -- Highest learned rank. Lower ranks count as learned too: a rank replaced by a higher one is no longer
        -- reported by IsPlayerSpell (WoW Forever).
        local top = 0
        for _, e in ipairs(list) do
            if e.spell then byspell[e.spell] = { family = family, rank = e.rank } end
            if Known(e) and e.rank > top then top = e.rank end
        end
        for i, e in ipairs(list) do
            local reachable
            if top > 0 then reachable = (e.rank == top + 1) else reachable = PrevKnown(family, list, i) end
            if e.rank > top and reachable and e.level <= level then
                result.trainable[#result.trainable + 1] = { family = family, rank = e.rank, level = e.level, cost = e.cost }
                result.cost = result.cost + (e.cost or 0)
                if not trainableRank[family] or e.rank > trainableRank[family] then trainableRank[family] = e.rank end
            end
        end
        knownRank[family] = top
        -- Next ranks: only families with a learned rank or whose first rank is trainable now.
        local first = list[1]
        if first and (top > 0 or (first.level <= level and PrevKnown(family, list, 1))) then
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
    T.trainableRank = trainableRank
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
    local summary = string.format("recompute level %d: %d to train, %d old on bars, cost %d", level, #result.trainable,
        #result.stale, result.cost)
    if summary ~= lastSummary then
        lastSummary = summary
        Log(summary)
    end
    return result
end

---------------------------------------------------------------------------
-- Rank alert: at most one floating text per fight, whatever the spell. An old rank cast says so; a cast of a spell
-- whose next rank waits at the trainer says that.
---------------------------------------------------------------------------
local unreadableLogged = false
local ALERT_TIME = 4 -- seconds the rank alert stays on screen

function T.OnCast(spellID)
    -- Addon switched off: no alert, no chat line, nothing logged.
    if not BFA.db.enabled then return nil end
    if (issecretvalue and issecretvalue(spellID)) or type(spellID) ~= "number" then
        if not unreadableLogged then
            unreadableLogged = true
            Log("cast spell id unreadable (" .. type(spellID) .. ")")
        end
        return nil
    end
    local b = T.byspell and T.byspell[spellID]
    local top = b and T.knownRank and T.knownRank[b.family]
    if not b or not top or T.IsIgnored(b.family) then return nil end
    local text, line, chat
    if b.rank < top then
        text = string.format("OLD RANK: %s %d (you know %d)", b.family, b.rank, top)
        chat = string.format("Old rank cast: %s Rank %d, you know Rank %d. Put the new rank on your action bar.", b.family,
            b.rank, top)
        line = string.format("old rank cast %s %d/%d", b.family, b.rank, top)
    else
        local new = T.trainableRank and T.trainableRank[b.family]
        if not new then return nil end
        text = string.format("NEW RANK: %s %d at the trainer", b.family, new)
        chat = string.format("New rank waiting at the trainer: %s Rank %d. /bfa train", b.family, new)
        line = string.format("new rank waiting %s %d (cast %d)", b.family, new, b.rank)
    end
    local shown = false
    if not T.alerted and BFA.db.oldRankFloat and BFA.UI and BFA.UI.FloatText then
        shown = BFA.UI.FloatText(text, BFA.COLORS.warn, ALERT_TIME) == true
    end
    Log(string.format("%s combat=%s shown=%s", line, tostring(UnitAffectingCombat("player") and true or false),
        tostring(shown)))
    if not shown then return nil end
    T.alerted = true
    -- The same text in chat, so it can be read after the float is gone.
    BFA:Say(chat)
    return text
end

function T.OnCombatStart()
    T.alerted = false
    unreadableLogged = false
end

function T.OnCombatEnd(newLevel)
    T.alerted = false
    unreadableLogged = false
    if T.dirty then T.Recompute(newLevel) end
end

---------------------------------------------------------------------------
-- Trainers and the nearest one
---------------------------------------------------------------------------
function T.Def() return ModuleTraining(select(2, UnitClass("player"))) end

local droppedLogged = {}

-- Seed list merged with the visited trainers (stored entry wins), player's faction only, maps the client knows.
function T.Trainers()
    local def = T.Def()
    if not def then return {} end
    local stored = BFA.db.trainers[def.class] or {}
    local faction = UnitFactionGroup("player")
    local out, seen = {}, {}
    local function Add(e)
        if e.faction ~= faction then return end
        if C_Map and C_Map.GetMapInfo and not C_Map.GetMapInfo(e.mapID) then
            if not droppedLogged[e.npc] then
                droppedLogged[e.npc] = true
                Log(string.format("trainer %s map %s unknown, not shown", tostring(e.name), tostring(e.mapID)))
            end
            return
        end
        out[#out + 1] = e
    end
    local function Complete(e) return e and e.mapID and e.x and e.y and e end
    for _, e in ipairs(def.trainers or {}) do
        seen[e.npc] = true
        Add(Complete(stored[e.npc]) or e)
    end
    local extra = {}
    for npc, e in pairs(stored) do if not seen[npc] and Complete(e) then extra[#extra + 1] = e end end
    table.sort(extra, function(a, b) return a.npc < b.npc end)
    for _, e in ipairs(extra) do Add(e) end
    return out
end

local function WorldPos(mapID, x, y)
    local cont, pos = C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))
    if not cont or not pos then return nil end
    local wx, wy = pos:GetXY()
    return cont, wx, wy
end

-- Fallback when distances cannot be compared: the trainer confirmed last, else the first in the list.
local function Fallback(list)
    local best
    for _, e in ipairs(list) do
        if e.confirmed and (not best or (e.seen or 0) > (best.seen or 0)) then best = e end
    end
    return best or list[1]
end

-- The learn level a trainer must reach to teach every rank waiting now, nil when nothing waits.
function T.NeedLevel()
    local need
    for _, e in ipairs(T.result and T.result.trainable or {}) do
        if not need or e.level > need then need = e.level end
    end
    return need
end

-- Trainers able to teach the waiting ranks: those whose list is unknown (never visited) count as able. When none is
-- able, all of them are returned.
function T.Eligible(list, need)
    if not need then return list end
    local out = {}
    for _, e in ipairs(list) do
        if not e.teachesTo or e.teachesTo >= need then out[#out + 1] = e end
    end
    if #out == 0 then return list end
    return out
end

-- Returns trainer, yards, where: "here" (same continent), "map" (same map, no world positions),
-- "other" (no comparable trainer, picked by the fallback rule), "unknown" (player position unknown).
-- Only trainers able to teach the ranks waiting now take part (T.Eligible).
function T.Nearest()
    local list = T.Eligible(T.Trainers(), T.NeedLevel())
    if #list == 0 then return nil, nil, "unknown" end
    local map = C_Map.GetBestMapForUnit("player")
    local pos = map and C_Map.GetPlayerMapPosition(map, "player")
    if not pos then return nil, nil, "unknown" end
    local px, py = pos:GetXY()
    if C_Map.GetWorldPosFromMapPos and CreateVector2D then
        local pc, wx, wy = WorldPos(map, px, py)
        local best, bestD
        if pc then
            for _, e in ipairs(list) do
                local c, ex, ey = WorldPos(e.mapID, e.x, e.y)
                if c == pc then
                    local d = math.sqrt((ex - wx) ^ 2 + (ey - wy) ^ 2)
                    if not bestD or d < bestD then best, bestD = e, d end
                end
            end
        end
        if best then return best, bestD, "here" end
    else
        local best, bestD
        for _, e in ipairs(list) do
            if e.mapID == map then
                local d = (e.x - px) ^ 2 + (e.y - py) ^ 2
                if not bestD or d < bestD then best, bestD = e, d end
            end
        end
        if best then return best, nil, "map" end
    end
    return Fallback(list), nil, "other"
end
