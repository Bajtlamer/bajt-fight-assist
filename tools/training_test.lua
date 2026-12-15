-- Offline tests for the training feature: probe, trainer capture, counts, old rank alert, nearest trainer, window, map.
-- Usage: luajit training_test.lua <repo root>
local root = arg[1]

local mt = {}
local function stub() return setmetatable({}, mt) end
mt.__index = function() return function() return stub() end end
-- Frames record their events; an event unknown to WoW Forever raises like the real client.
local registered = {}
local UNKNOWN_EVENTS = { LEARNED_SPELL_IN_TAB = true }
function CreateFrame()
    local f = stub()
    f.RegisterEvent = function(_, e)
        if UNKNOWN_EVENTS[e] then error('Attempt to register unknown event "' .. e .. '"') end
        registered[e] = true
    end
    return f
end
UIParent = stub()
Minimap = setmetatable({ GetWidth = function() return 140 end, GetCenter = function() return 50, 50 end,
    GetEffectiveScale = function() return 1 end }, mt)
UISpecialFrames = {}
SlashCmdList = {}
local said = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) said[#said + 1] = msg end }
wipe = function(t) for k in pairs(t) do t[k] = nil end end
date = os.date
GetTime = function() return 1000 end
function GetCursorPosition() return 100, 100 end
function IsPlayerSpell() return false end
function GetSpellInfo() return nil end
function UnitClass() return "Rogue", "ROGUE" end
function UnitLevel() return 26 end
function UnitAffectingCombat() return false end
C_Map = { SetUserWaypoint = function() end }

local fails = 0
local function check(cond, text)
    print((cond and "PASS " or "FAIL ") .. text)
    if not cond then fails = fails + 1 end
end

local BFA = {}
local function load(path, ...) return assert(loadfile(path))(...) end
BajtFightAssistDB = {}
-- Core files in TOC order
for line in io.lines(root .. "/BajtFightAssist/BajtFightAssist.toc") do
    local file = line:match("^([%w_]+)%.lua$")
    if file then load(root .. "/BajtFightAssist/" .. file .. ".lua", "BajtFightAssist", BFA) end
end
BFA.OnEvent("ADDON_LOADED", "BajtFightAssist")
local db = BFA.db
local function logged(text)
    local n = 0
    for _, line in ipairs(db.logLines or {}) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

---------------------------------------------------------------------------
-- Event registration survives events the client does not know
---------------------------------------------------------------------------
check(registered.UNIT_SPELLCAST_SUCCEEDED and registered.TRAINER_SHOW and registered.UPDATE_MACROS
    and registered.ACTIONBAR_SLOT_CHANGED, "all known training events registered despite an unknown one")

---------------------------------------------------------------------------
-- Task 1: probe
---------------------------------------------------------------------------
local T = BFA.Training
check(type(T) == "table", "BFA.Training exists")
local p = T and T.Probe() or {}
check(#p == 15, "probe lists 15 entries (training, talent and spell cost functions)")
check(p[1] and p[1].name == "C_Map.SetUserWaypoint" and p[1].ok == true, "existing function reported yes")
check(p[2] and p[2].name == "UiMapPoint.CreateFromCoordinates" and p[2].ok == false, "missing UiMapPoint reported missing")
check(p[5] and p[5].name == "WorldMapFrame.AddDataProvider" and p[5].ok == false, "missing parent table reported missing")
local before = #said
local okP, errP = pcall(SlashCmdList["BAJTFIGHTASSIST"], "probe")
check(okP and #said - before == 15, "/bfa probe says one line per entry" .. (okP and "" or (": " .. tostring(errP))))

---------------------------------------------------------------------------
-- Task 2: reading the trainer
---------------------------------------------------------------------------
time = os.time
check(T.ParseRank and T.ParseRank("Rank 3") == 3 and T.ParseRank("Rang 12") == 12 and T.ParseRank("") == nil
    and T.ParseRank(nil) == nil, "rank parsing")
local fam = T.BuildFamilies and T.BuildFamilies({
    { name = "Sinister Strike", rankText = "Rank 2", level = 6, cost = 100, spell = 1757 },
    { name = "Sinister Strike", rankText = "Rank 1", level = 1, cost = 10, spell = 1752 },
    { name = "Sprint", rankText = "", level = 10, cost = 300, spell = 2983 } }) or {}
check(fam["Sinister Strike"] and fam["Sinister Strike"][1].rank == 1 and fam["Sinister Strike"][2].spell == 1757,
    "ranks sorted")
check(fam["Sprint"] and fam["Sprint"][1].rank == 1, "rankless row is rank 1")

-- Stubbed trainer window
local filters
local services
local tradeskill = false
local failRow = nil
local onFilter = nil
local function resetTrainer()
    filters = { available = true, unavailable = false, used = false }
    services = {
        { name = "Combat", type = "header" },
        { name = "Sinister Strike", rank = "Rank 2", type = "used", level = 6, cost = 100, spell = 1757 },
        { name = "Sinister Strike", rank = "Rank 1", type = "used", level = 1, cost = 10, spell = 1752 },
        { name = "Sprint", rank = "", type = "unavailable", level = 10, cost = 300, spell = 2983 },
    }
    tradeskill, failRow, onFilter = false, nil, nil
end
resetTrainer()
function GetTrainerServiceTypeFilter(t) return filters[t] end
-- WoW Forever wants a boolean: 1 or nil raise "Missing on/off parameter".
function SetTrainerServiceTypeFilter(t, v)
    if type(v) ~= "boolean" then error("Missing on/off parameter in SetTrainerServiceTypeFilter") end
    filters[t] = v
    if onFilter then onFilter() end
end
-- Rows under a collapsed header are not visible, like the real trainer window.
local function Visible()
    local out, hidden = {}, false
    for _, s in ipairs(services) do
        if s.type == "header" then
            hidden = s.expanded == false
            out[#out + 1] = s
        elseif not hidden then
            out[#out + 1] = s
        end
    end
    return out
end
function GetNumTrainerServices() return #Visible() end
local forever = false -- WoW Forever row format: name, type, icon, level (no rank text)
function GetTrainerServiceInfo(i)
    if i == failRow then error("trainer read failed") end
    local s = Visible()[i]
    if forever then return s.name, s.type, 136189, s.level end
    return s.name, s.rank, s.type, s.expanded ~= false
end
function GetTrainerServiceLevelReq(i) return Visible()[i].level end
function GetTrainerServiceCost(i) return Visible()[i].cost end
function ExpandTrainerSkillLine(i)
    if i == 0 then for _, s in ipairs(services) do if s.type == "header" then s.expanded = true end end
    else Visible()[i].expanded = true end
end
function CollapseTrainerSkillLine(i)
    if i == 0 then for _, s in ipairs(services) do if s.type == "header" then s.expanded = false end end
    else Visible()[i].expanded = false end
end
function IsTradeskillTrainer() return tradeskill end
function UnitGUID() return "Creature-0-1-2-3-918-0000" end
function UnitName(unit) if unit == "npc" then return "Osborne" end return "Bajt" end
function UnitFactionGroup() return "Alliance" end
C_Map.GetBestMapForUnit = function() return 1453 end
C_Map.GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.6 end } end
local tipIndex
local baseCreateFrame = CreateFrame
function CreateFrame(kind, ...)
    if kind == "GameTooltip" then
        return setmetatable({
            SetOwner = function() end, ClearLines = function() end,
            SetTrainerService = function(_, i) tipIndex = i end,
            GetSpell = function() local s = Visible()[tipIndex] return s.name, s.spell end,
        }, mt)
    end
    return baseCreateFrame(kind, ...)
end

check(T.Capture and T.Capture("ROGUE") == true, "capture succeeds")
local fams = db.training and db.training.ROGUE and db.training.ROGUE.families or {}
check(fams["Sinister Strike"] and #fams["Sinister Strike"] == 2 and fams["Sprint"] ~= nil and fams["Combat"] == nil,
    "capture stores families without headers")
check(filters.available == true and filters.unavailable == false and filters.used == false, "player filters restored")
local tr = db.trainers and db.trainers.ROGUE and db.trainers.ROGUE[918]
check(tr and tr.confirmed and tr.mapID == 1453 and tr.x == 0.5 and tr.y == 0.6 and tr.name == "Osborne"
    and tr.faction == "Alliance", "trainer location confirmed")
check(tr and tr.teachesTo == 10, "trainer remembers the highest learn level it teaches")
check(T.Families and T.Families("ROGUE") == db.training.ROGUE.families, "captured families returned")

local captured = db.training.ROGUE.captured
resetTrainer(); failRow = 3
check(T.Capture("ROGUE") == false and filters.unavailable == false and filters.used == false, "filters restored after an error")
resetTrainer(); tradeskill = true
check(T.Capture("ROGUE") == false, "profession trainer ignored")
resetTrainer(); services = {}
check(T.Capture("ROGUE") == false and db.training.ROGUE.captured == captured, "empty trainer ignored")
resetTrainer()
local nested
onFilter = function() if nested == nil then nested = T.Capture("ROGUE") end end
check(T.Capture("ROGUE") == true and nested == false, "nested capture refused, outer succeeds")
resetTrainer()
services[2].spell = "x"
T.Capture("ROGUE")
check(db.training.ROGUE.families["Sinister Strike"][2].spell == nil, "non-number spell id stored as nil")

-- Review fixes: a weapon master opens the same window but has no ranked spells
resetTrainer()
local beforeWM = db.training.ROGUE
db.trainers.ROGUE = {}
services = { { name = "Weapons", type = "header" }, { name = "Swords", rank = "", type = "available", level = 1, cost = 1000 },
    { name = "Daggers", rank = "", type = "used", level = 1, cost = 1000 } }
check(T.Capture("ROGUE") == false and db.training.ROGUE == beforeWM and next(db.trainers.ROGUE) == nil,
    "weapon master: rank table and trainer list untouched")
check(logged("row Swords | rank '' | type available | level 1 | spell nil") == 1, "rejected list: raw rows logged")

-- WoW Forever: no rank text on the trainer row; the spell's own subtext has it
resetTrainer()
db.training.ROGUE = nil
services[2].rank, services[3].rank = "", nil
local subtexts = { [1757] = "Rank 2", [1752] = "Rank 1" }
function GetSpellSubtext(id) return subtexts[id] end
check(T.Capture("ROGUE") == true and db.training.ROGUE.families["Sinister Strike"][2].rank == 2,
    "rank from the spell subtext when the row has none")
GetSpellSubtext = nil

-- WoW Forever trainer rows (from the in-game log): type instead of rank text, level 0 on learned rows
resetTrainer()
db.training.ROGUE = nil
forever = true
services = {
    { name = "Combat", type = "header" },
    { name = "Sinister Strike", type = "used", level = 0, spell = 1758 },
    { name = "Sinister Strike", type = "used", level = 0, spell = 1757 },
    { name = "Sap", type = "used", level = 0, spell = 6770 },
    { name = "Sprint", type = "used", level = 0, spell = 2983 },
    { name = "Sinister Strike", type = "unavailable", level = 22, spell = 1759 },
    { name = "Sap", type = "unavailable", level = 28, spell = 2070 },
}
local learnedAt = { [1752] = 1, [1757] = 6, [1758] = 14, [6770] = 10, [2983] = 10 }
GetSpellLevelLearned = function(id) return learnedAt[id] end
check(T.Capture("ROGUE") == true, "Forever rows captured")
local ff = db.training.ROGUE.families
check(ff["Combat"] == nil and ff["Sinister Strike"] and #ff["Sinister Strike"] == 3, "Forever: header skipped, families built")
check(ff["Sinister Strike"][1].spell == 1757 and ff["Sinister Strike"][1].level == 6 and ff["Sinister Strike"][2].spell == 1758
    and ff["Sinister Strike"][3].rank == 3, "Forever: ranks ordered by learn level")
check(ff["Sap"][1].spell == 6770 and ff["Sap"][2].spell == 2070 and ff["Sap"][2].rank == 2,
    "Forever: rank order by level, not by spell id")
-- weapon master in Forever format: every name once
resetTrainer()
local keepTable = db.training.ROGUE
services = { { name = "Swords", type = "available", level = 1, spell = 201 }, { name = "Daggers", type = "used", level = 0, spell = 1180 } }
check(T.Capture("ROGUE") == false and db.training.ROGUE == keepTable, "Forever: weapon master rejected")
forever = false
GetSpellLevelLearned = nil
resetTrainer()
db.training.ROGUE = keepTable

-- Collapsed header: expanded for the read, collapsed again afterwards
resetTrainer()
services = {
    { name = "Combat", type = "header", expanded = true },
    { name = "Sinister Strike", rank = "Rank 2", type = "used", level = 6, cost = 100, spell = 1757 },
    { name = "Subtlety", type = "header", expanded = false },
    { name = "Sap", rank = "Rank 2", type = "unavailable", level = 28, cost = 900, spell = 2070 },
}
check(T.Capture("ROGUE") == true and db.training.ROGUE.families["Sap"] ~= nil, "rows under a collapsed header are read")
check(services[3].expanded == false and services[1].expanded == true, "collapsed header collapsed again")
local saveExpand = ExpandTrainerSkillLine
ExpandTrainerSkillLine = nil
services[3].expanded = false
local beforeCollapsed = db.training.ROGUE
check(T.Capture("ROGUE") == false and db.training.ROGUE == beforeCollapsed, "collapsed header without expand function: no capture")
ExpandTrainerSkillLine = saveExpand

-- Trainer position unknown: the rank table is read, the trainer is not stored
resetTrainer()
db.trainers.ROGUE = {}
local savePos = C_Map.GetPlayerMapPosition
C_Map.GetPlayerMapPosition = function() return nil end
check(T.Capture("ROGUE") == true and db.trainers.ROGUE[918] == nil, "trainer without a position not stored")
C_Map.GetPlayerMapPosition = savePos

-- A row without a required level is skipped
resetTrainer()
services[3].level = nil
check(T.Capture("ROGUE") == true and #db.training.ROGUE.families["Sinister Strike"] == 1, "row without a level skipped")
resetTrainer(); T.Capture("ROGUE")

---------------------------------------------------------------------------
-- Task 3: counts
---------------------------------------------------------------------------
local SS = { 1752, 1757, 1758, 1759, 1760 }
local function setFamilies()
    db.training.ROGUE = { captured = 1, families = {
        ["Sinister Strike"] = {
            { rank = 1, spell = SS[1], level = 1, cost = 10 }, { rank = 2, spell = SS[2], level = 6, cost = 100 },
            { rank = 3, spell = SS[3], level = 14, cost = 900 }, { rank = 4, spell = SS[4], level = 22, cost = 2900 },
            { rank = 5, spell = SS[5], level = 30, cost = 5000 } },
        -- A talent spell: the trainer lists only rank 2 and up.
        ["Hemorrhage"] = { { rank = 2, spell = 17347, level = 46, cost = 7000 } },
    } }
end
local known = {}
function IsPlayerSpell(id) return known[id] or false end
local level = 26
function UnitLevel() return level end
local inCombat = false
function UnitAffectingCombat() return inCombat end
local bars = {}
function HasAction(slot) return bars[slot] ~= nil end
function GetActionInfo(slot) local b = bars[slot] if b then return b[1], b[2] end end
local macros = { [7] = SS[1] }
function GetMacroSpell(index) return macros[index] end
function GetRealmName() return "Realm" end
function GetNumSpellTabs() return 0 end
local function has(list, family)
    for _, e in ipairs(list) do if e.family == family then return true end end
    return false
end

setFamilies()
known = { [SS[1]] = true, [SS[2]] = true, [SS[3]] = true }
local r = T.Recompute and T.Recompute() or { trainable = {}, stale = {}, nextRanks = {} }
check(#r.trainable == 1 and r.trainable[1].family == "Sinister Strike" and r.trainable[1].rank == 4, "rank 4 trainable")
check(r.cost == 2900, "cost summed")
check(r.nextRanks[1] and r.nextRanks[1].family == "Sinister Strike" and r.nextRanks[1].rank == 5 and r.nextRanks[1].level == 30,
    "next rank listed")
check(not has(r.nextRanks, "Hemorrhage"), "next ranks skip a family whose rank 1 is out of reach")
check(T.byspell and T.byspell[SS[2]] and T.byspell[SS[2]].family == "Sinister Strike" and T.byspell[SS[2]].rank == 2,
    "spell index built")
level = 46
check(not has(T.Recompute().trainable, "Hemorrhage"), "talent rank 2 not trainable without rank 1")
function GetSpellInfo(name) if name == "Hemorrhage" then return "Hemorrhage", nil, "icon", 0, 0, 0, 16511 end end
check(has(T.Recompute().trainable, "Hemorrhage"), "rank 2 trainable once the talent (rank 1) is known")
function GetSpellInfo() return nil end
level = 26

bars = { [1] = { "spell", SS[2] }, [2] = { "macro", 7 }, [3] = { "macro", 8 }, [4] = { "item", 5 }, [180] = { "spell", SS[3] } }
local s = T.Recompute().stale
check(#s == 1 and s[1].family == "Sinister Strike" and s[1].barRank == 1 and s[1].knownRank == 3,
    "one stale entry, lowest bar rank, macros counted")
T.SetIgnored("Sinister Strike", true)
check(T.IsIgnored("Sinister Strike") and db.training.ignore["Realm-Bajt"]["Sinister Strike"] == true, "ignore stored per character")
check(#T.Recompute().stale == 0, "ignored family never stale")
check(#T.Recompute().trainable == 1, "ignored family still trainable")
T.SetIgnored("Sinister Strike", false)
local saveMacro = GetMacroSpell
GetMacroSpell = nil
local okNoMacro, rNoMacro = pcall(T.Recompute)
check(okNoMacro and rNoMacro and #rNoMacro.stale == 1 and rNoMacro.stale[1].barRank == 2,
    "missing GetMacroSpell: spell buttons only, no error")
GetMacroSpell = saveMacro
bars = {}

-- Spell IDs missing from the capture are filled from the spellbook
setFamilies()
db.training.ROGUE.families["Sinister Strike"][3].spell = nil
function GetNumSpellTabs() return 1 end
function GetSpellTabInfo() return "General", "tex", 0, 2 end
function GetSpellBookItemName(i) if i == 1 then return "Sinister Strike", "Rank 3" end return "Stealth", "" end
function GetSpellBookItemInfo(i) if i == 1 then return "SPELL", SS[3] end return "SPELL", 1784 end
T.Recompute()
check(db.training.ROGUE.families["Sinister Strike"][3].spell == SS[3], "id filled from spellbook")
function GetNumSpellTabs() return 0 end

-- Innate rank 1 (not on the trainer list) added from the modern spellbook API, ranks renumbered
db.training.ROGUE = { captured = 1, families = { ["Sinister Strike"] = {
    { rank = 1, spell = SS[2], level = 6 }, { rank = 2, spell = SS[3], level = 14 }, { rank = 3, spell = SS[4], level = 22 } } } }
GetNumSpellTabs = nil
C_SpellBook = {
    GetNumSpellBookSkillLines = function() return 1 end,
    GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = 2 } end,
    GetSpellBookItemInfo = function(i)
        if i == 1 then return { name = "Sinister Strike", spellID = SS[1] } end
        return { name = "Stealth", spellID = 1784 }
    end,
}
GetSpellLevelLearned = function(id) if id == SS[1] then return 1 end end
T.Recompute()
local ssf = db.training.ROGUE.families["Sinister Strike"]
check(#ssf == 4 and ssf[1].spell == SS[1] and ssf[1].rank == 1 and ssf[4].spell == SS[4] and ssf[4].rank == 4,
    "innate rank 1 added from the spellbook, ranks renumbered")
T.Recompute()
check(#db.training.ROGUE.families["Sinister Strike"] == 4, "spellbook rank added only once")
C_SpellBook = nil
GetSpellLevelLearned = nil
function GetNumSpellTabs() return 0 end
setFamilies()

-- WoW Forever: a rank replaced by a higher one is no longer reported by IsPlayerSpell (in-game log, level 17)
db.training.ROGUE = { captured = 1, families = {
    ["Sinister Strike"] = { { rank = 1, spell = 1757, level = 6 }, { rank = 2, spell = 1758, level = 14 },
        { rank = 3, spell = 1759, level = 22 } },
    ["Backstab"] = { { rank = 1, spell = 53, level = 4 }, { rank = 2, spell = 2589, level = 12 }, { rank = 3, spell = 2590, level = 20 } },
    ["Eviscerate"] = { { rank = 1, spell = 6760, level = 8 }, { rank = 2, spell = 6761, level = 16 } },
} }
level, known = 17, { [1758] = true, [2589] = true, [6760] = true }
local rs = T.Recompute()
check(#rs.trainable == 1 and rs.trainable[1].family == "Eviscerate" and rs.trainable[1].rank == 2,
    "replaced lower ranks count as learned, not as ranks to train")
level = 22
local rs2 = T.Recompute()
check(#rs2.trainable == 3, "every rank above the learned one is trainable once the level allows")
level, known = 26, { [SS[1]] = true, [SS[2]] = true, [SS[3]] = true }
setFamilies()

inCombat = true
T.dirty = false
check(T.Recompute() == nil and T.dirty == true, "no recompute in combat")
inCombat = false

level, known = 1, { [SS[1]] = true }
local r1 = T.Recompute()
check(r1 and #r1.trainable == 0 and #r1.stale == 0, "level 1: zero")
db.training.ROGUE = nil
check(T.Recompute() == nil, "no rank table: no result")
setFamilies()
level, known = 26, { [SS[1]] = true, [SS[2]] = true, [SS[3]] = true }
T.Recompute()

---------------------------------------------------------------------------
-- Task 4: old rank floating text
---------------------------------------------------------------------------
local now = 1000
GetTime = function() now = now + 5 return now end -- past the rank alert hold (4 s)
local SECRET = {}
function issecretvalue(v) return v == SECRET end
local function floats(text)
    local n = 0
    for _, line in ipairs(db.logLines or {}) do
        if line:find("FLOAT " .. text, 1, true) then n = n + 1 end
    end
    return n
end
setFamilies()
db.training.ROGUE.families["Eviscerate"] = { { rank = 1, spell = 2098, level = 1 }, { rank = 2, spell = 6760, level = 8 },
    { rank = 3, spell = 6761, level = 16 } }
db.training.ROGUE.families["Gouge"] = { { rank = 1, spell = 1776, level = 6 }, { rank = 2, spell = 1777, level = 18 } }
level = 30
known = { [SS[1]] = true, [SS[2]] = true, [SS[3]] = true, [SS[4]] = true, [SS[5]] = true, [2098] = true, [6760] = true,
    [6761] = true, [1776] = true, [1777] = true }
T.Recompute()
check(db.oldRankFloat == true, "old rank alert on by default")
db.enabled = false
local floatsOff, saidOff = floats("OLD RANK"), #said
check(T.OnCast(SS[4]) == nil and floats("OLD RANK") == floatsOff and #said == saidOff and T.alerted ~= true,
    "addon switched off: no rank alert and no chat line")
db.enabled = true
check(T.OnCast and T.OnCast(SS[4]) == "OLD RANK: Sinister Strike 4 (you know 5)", "alert text")
check(floats("OLD RANK: Sinister Strike 4") == 1, "alert shown as floating text")
check(T.OnCast(6760) == nil and logged("old rank cast Eviscerate 2/3") == 1, "second alert in the same fight suppressed, logged")
T.OnCombatEnd()
check(T.OnCast(SS[4]) ~= nil, "alert again after the fight")
T.OnCombatStart()
check(T.OnCast(SS[4]) ~= nil, "a new fight starts a new period")
T.OnCombatEnd()
check(T.OnCast(SS[5]) == nil, "highest rank never alerts when nothing waits at the trainer")
check(T.OnCast(999999) == nil, "unknown spell never alerts")
T.SetIgnored("Sinister Strike", true); T.OnCombatEnd()
check(T.OnCast(SS[4]) == nil, "ignored family silent")
T.SetIgnored("Sinister Strike", false)
check(T.OnCast(SECRET) == nil and T.OnCast(SECRET) == nil and logged("cast spell id unreadable") == 1,
    "secret id silent, logged once per fight")
db.oldRankFloat = false; T.OnCombatEnd()
local beforeGouge = floats("OLD RANK: Gouge")
check(T.OnCast(1776) == nil and floats("OLD RANK: Gouge") == beforeGouge, "setting off: nothing shown")
db.floatingText = false; db.oldRankFloat = true; T.OnCombatEnd()
check(T.OnCast(1776) == "OLD RANK: Gouge 1 (you know 2)" and floats("OLD RANK: Gouge 1") == 1,
    "independent of the range floating text setting")
db.floatingText = true
-- New rank waiting at the trainer: casting the known top rank says so, once per fight shared with the old rank alert
known[1777] = nil; T.Recompute(); T.OnCombatEnd()
check(T.OnCast(1776) == "NEW RANK: Gouge 2 at the trainer" and floats("NEW RANK: Gouge 2") == 1, "new rank alert text")
check(T.OnCast(SS[4]) == nil and logged("old rank cast Sinister Strike 4/5") > 0, "one alert per fight across both kinds")
T.OnCombatEnd()
check(T.OnCast(SS[5]) == nil and T.OnCast(2098) ~= nil, "top rank without a waiting rank silent, old rank alerts")
T.OnCombatEnd(); T.SetIgnored("Gouge", true)
check(T.OnCast(1776) == nil, "ignored family: no new rank alert")
T.SetIgnored("Gouge", false); known[1777] = true; T.Recompute(); T.OnCombatEnd()
inCombat = true; T.dirty = true; T.Recompute(); inCombat = false
T.OnCombatEnd()
check(T.dirty == false, "combat end runs the postponed recompute")
local okOR = pcall(SlashCmdList["BAJTFIGHTASSIST"], "oldrank off")
check(okOR and db.oldRankFloat == false, "/bfa oldrank off")
SlashCmdList["BAJTFIGHTASSIST"]("oldrank on")
check(db.oldRankFloat == true, "/bfa oldrank on")

---------------------------------------------------------------------------
-- Task 5: trainers and nearest
---------------------------------------------------------------------------
-- World: maps on continent 0 (Stormwind 1453, Elwynn 1429) and 1 (Darnassus 1457, Orgrimmar 1454); 1414 is
-- continent 2 without trainers. World position = map origin + x * 1000 yd.
local WORLD = { [1453] = { 0, 0, 0, "Stormwind City" }, [1429] = { 0, 1000, 0, "Elwynn Forest" },
    [1457] = { 1, 0, 0, "Darnassus" }, [1454] = { 1, 5000, 0, "Orgrimmar" }, [1414] = { 2, 0, 0, "Kalimdor Isle" } }
function CreateVector2D(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
C_Map.GetWorldPosFromMapPos = function(mapID, v)
    local w = WORLD[mapID]
    if not w then return nil end
    return w[1], CreateVector2D(w[2] + v.x * 1000, w[3] + v.y * 1000)
end
C_Map.GetMapInfo = function(mapID) local w = WORLD[mapID] return w and { name = w[4] } or nil end
local player = { map = 1429, x = 0.5, y = 0.5 }
C_Map.GetBestMapForUnit = function() return player.map end
C_Map.GetPlayerMapPosition = function()
    if not player.x then return nil end
    return CreateVector2D(player.x, player.y)
end
local A1 = { npc = 1, name = "A1", faction = "Alliance", mapID = 1453, x = 0.5, y = 0.5 }   -- 1000 yd from player
local A2 = { npc = 2, name = "A2", faction = "Alliance", mapID = 1429, x = 0.6, y = 0.5 }   -- 100 yd from player
local A3 = { npc = 3, name = "A3", faction = "Alliance", mapID = 1457, x = 0.5, y = 0.5 }
local AX = { npc = 4, name = "AX", faction = "Alliance", mapID = 9999, x = 0.5, y = 0.5 }   -- map unknown to the client
local H1 = { npc = 5, name = "H1", faction = "Horde", mapID = 1454, x = 0.5, y = 0.5 }
BFA:RegisterModule("TrainingTest", { apiVersion = 1, training = { class = "ROGUE", trainers = { A1, A2, A3, AX, H1 } } })
db.trainers.ROGUE = {}
check(T.Def and T.Def() and T.Def().class == "ROGUE", "module training table found")
local list = T.Trainers and T.Trainers() or {}
check(#list == 3 and list[1].npc == 1 and list[3].npc == 3, "faction filter, unknown map dropped, seed order kept")
check(logged("trainer AX map 9999 unknown") == 1, "unknown map logged")
T.Trainers()
check(logged("trainer AX map 9999 unknown") == 1, "unknown map logged once")
local t, yd, where = T.Nearest()
check(t and t.npc == 2 and math.floor(yd + 0.5) == 100 and where == "here", "nearest on the continent")
db.trainers.ROGUE[2] = { npc = 2, name = "A2 real", faction = "Alliance", mapID = 1429, x = 0.9, y = 0.5, confirmed = true, seen = 5 }
local merged = T.Trainers()
check(merged[2].name == "A2 real" and merged[2].confirmed, "stored trainer overrides the seed entry")
db.trainers.ROGUE[77] = { npc = 77, name = "New", faction = "Alliance", mapID = 1453, x = 0.1, y = 0.1, confirmed = true, seen = 1 }
check(T.Trainers()[4].npc == 77, "stored-only trainer appended")
db.trainers.ROGUE[2] = { npc = 2, name = "A2 broken", faction = "Alliance", mapID = 1429, confirmed = true, seen = 6 }
check(T.Trainers()[2].name == "A2", "stored trainer without a position: seed entry used")
db.trainers.ROGUE[2] = nil
player.map = 1414
db.trainers.ROGUE[3] = { npc = 3, name = "A3", faction = "Alliance", mapID = 1457, x = 0.5, y = 0.5, confirmed = true, seen = 9 }
local t2, yd2, w2 = T.Nearest()
check(t2 and t2.npc == 3 and yd2 == nil and w2 == "other", "other continent: last confirmed")
db.trainers.ROGUE = {}
local t3 = T.Nearest()
check(t3 and t3.npc == 1, "other continent: first seed entry")
player.map, player.x = 1429, nil
check(select(3, T.Nearest()) == "unknown" and T.Nearest() == nil, "position unknown handled")
player.x = 0.5
local saveWorld = C_Map.GetWorldPosFromMapPos
C_Map.GetWorldPosFromMapPos = nil
local t4, yd4, w4 = T.Nearest()
check(w4 == "map" and t4 and t4.npc == 2 and yd4 == nil, "same map fallback")
player.map = 1414
check(select(3, T.Nearest()) == "other", "no world positions, no trainer on this map: other")
C_Map.GetWorldPosFromMapPos = saveWorld
player.map = 1429
db.trainers.ROGUE = {}

---------------------------------------------------------------------------
-- Task 6: window, reminders, minimap number, events
---------------------------------------------------------------------------
local U = BFA.TrainingUI
check(type(U) == "table", "BFA.TrainingUI exists")
U = U or {}
local function setReminderFixture()
    db.training.ROGUE = { captured = os.time(), families = {
        ["Gouge"] = { { rank = 1, spell = 1776, level = 6, cost = 10 }, { rank = 2, spell = 1777, level = 20, cost = 60 } },
        ["Kick"] = { { rank = 1, spell = 1766, level = 12, cost = 10 }, { rank = 2, spell = 1767, level = 20, cost = 80 } },
        ["Eviscerate"] = { { rank = 1, spell = 2098, level = 1, cost = 0 }, { rank = 2, spell = 6760, level = 8, cost = 10 } },
    } }
    known = { [1776] = true, [1766] = true, [2098] = true, [6760] = true }
    bars = { [1] = { "spell", 2098 } }
    level = 26
end
setReminderFixture()
local okUp = pcall(function() U.Update() end)
check(okUp and BFA.Minimap.count == 3, "minimap count is ranks to train plus old ranks")
local saidLogin = #said
check(U.Remind and U.Remind("login") == table.concat({
    "2 new ranks to train, total 1s 40c:",
    "    |cffffd100Gouge|r  Rank 2  (level 20)  60c",
    "    |cffffd100Kick|r  Rank 2  (level 20)  80c",
    "1 old rank on your action bars:",
    "    |cffffd100Eviscerate|r  bar has Rank 1, you know Rank 2",
    "Details and Find trainer: /bfa train" }, "\n"), "login reminder as a table")
check(#said == saidLogin + 6 and said[saidLogin + 1]:find("^|cff66ccffBajtFightAssist:|r 2 new ranks to train") ~= nil
    and said[saidLogin + 2] == "    |cffffd100Gouge|r  Rank 2  (level 20)  60c", "one chat line per row, prefix on the first")
check(U.Remind("login") == nil, "only once per login")
level = 27; U.Update()
check(U.Remind("level") ~= nil and U.Remind("level") == nil, "once per level")
known[1777], known[1767] = true, true; bars = {}
level = 28; U.Update()
check(U.Remind("level") == nil and BFA.Minimap.count == 0, "no line and no number when counts are zero")
bars = { [1] = { "spell", 1776 } }; level = 29; U.Update()
check(U.Remind("level") == "1 old rank on your action bars:\n    |cffffd100Gouge|r  bar has Rank 1, you know Rank 2\n"
    .. "Details and Find trainer: /bfa train", "zero parts left out")
-- Long lists show the first eight and count the rest
setReminderFixture(); bars = {}
for i = 1, 8 do
    db.training.ROGUE.families["Spell" .. i] = { { rank = 1, spell = 9000 + i, level = 1 }, { rank = 2, spell = 9100 + i, level = 2 } }
    known[9000 + i] = true
end
level = 30; U.Update()
local long = U.Remind("level") or ""
check(long:find("^10 new ranks to train") ~= nil and long:find("Spell8", 1, true) ~= nil
    and long:find("Gouge", 1, true) == nil and long:find("\n    and 2 more, see /bfa train\n", 1, true) ~= nil,
    "list capped at eight rows")
bars = {}
db.training.ROGUE = nil
U.ResetReminders()
U.Update()
check(U.Remind("login") == nil and BFA.Minimap.count == nil and T.result == nil, "nothing before the first capture")
local okW, errW = pcall(function() U.Toggle() U.Refresh() U.Toggle() end)
check(okW, "window builds and toggles before the first capture" .. (okW and "" or (": " .. tostring(errW))))
setReminderFixture(); U.Update()
local okW2, errW2 = pcall(function() U.Toggle() U.Refresh() U.Toggle() end)
check(okW2, "window builds and toggles with lists" .. (okW2 and "" or (": " .. tostring(errW2))))
local okT, errT = pcall(SlashCmdList["BAJTFIGHTASSIST"], "train")
check(okT, "/bfa train" .. (okT and "" or (": " .. tostring(errT))))
SlashCmdList["BAJTFIGHTASSIST"]("train")

-- Events
T.OnCombatEnd()
U.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "target", "guid", 2098)
check(T.alerted ~= true, "cast by another unit ignored")
known[1777] = true; U.Update()
U.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 1776)
check(T.alerted == true, "player cast reaches the old rank alert")
U.OnEvent("PLAYER_REGEN_ENABLED")
check(T.alerted == false, "combat end clears the alert")
U.OnEvent("PLAYER_REGEN_DISABLED")
resetTrainer()
db.training.ROGUE = nil
U.OnEvent("TRAINER_SHOW")
check(db.training.ROGUE and db.training.ROGUE.families["Sinister Strike"] ~= nil, "trainer show captures the rank table")
U.OnEvent("TRAINER_CLOSED")

-- WoW Forever: the list is empty when the window opens and fills a moment later
local timers = {}
C_Timer = { After = function(sec, fn) timers[#timers + 1] = { sec = sec, fn = fn } end }
local function runTimers()
    local list = timers
    timers = {}
    for _, t in ipairs(list) do t.fn() end
end
resetTrainer()
local fullList = services
services = {}
db.training.ROGUE = nil
U.OnEvent("TRAINER_SHOW")
check(db.training.ROGUE == nil and #timers == 1, "empty list: retry scheduled")
check(logged("trainer services: 0 before filters, 0 after") >= 1, "service counts logged")
services = fullList
runTimers()
check(db.training.ROGUE and db.training.ROGUE.families["Sinister Strike"] ~= nil and #timers == 0, "retry reads the filled list")
U.OnEvent("TRAINER_CLOSED")
-- still empty: at most 3 retries, none after the window closed
services = {}
db.training.ROGUE = nil
U.OnEvent("TRAINER_SHOW")
runTimers(); runTimers(); runTimers(); runTimers()
check(db.training.ROGUE == nil and #timers == 0 and logged("trainer list still empty after 3 retries") == 1, "retries limited")
U.OnEvent("TRAINER_SHOW")
U.OnEvent("TRAINER_CLOSED")
services = fullList
runTimers()
check(db.training.ROGUE == nil, "no retry after the window closed")
C_Timer = nil
resetTrainer()
setReminderFixture()
inCombat = true; U.OnEvent("PLAYER_LEVEL_UP"); inCombat = false
check(T.dirty == true, "level up in combat postpones the recompute")
U.OnEvent("PLAYER_REGEN_ENABLED")
check(T.dirty == false and BFA.Minimap.count == 3, "combat end recomputes and updates the minimap number")

-- Review fixes: level up in combat reminds after the fight, for the new level
setReminderFixture(); known[1777] = nil; U.Update()
U.ResetReminders(); U.Remind("login")
local function sayCount()
    local n = 0
    for _, m in ipairs(said) do if m:find("BajtFightAssist:", 1, true) then n = n + 1 end end
    return n
end
local saidBefore = sayCount()
inCombat = true; U.OnEvent("PLAYER_LEVEL_UP", 27); inCombat = false
check(sayCount() == saidBefore, "no reminder during combat")
U.OnEvent("PLAYER_REGEN_ENABLED")
check(sayCount() == saidBefore + 1 and T.result.level == 27, "reminder after the fight for the new level")
U.OnEvent("PLAYER_REGEN_ENABLED")
check(sayCount() == saidBefore + 1, "reminder not repeated")
-- UnitLevel still returns the old level while PLAYER_LEVEL_UP is handled
level = 27
U.OnEvent("PLAYER_LEVEL_UP", 28)
check(T.result.level == 28 and sayCount() == saidBefore + 2, "level up uses the event's new level")
level = 28

-- Review fixes: an alert swallowed by the floating text throttle does not count as shown
local frozen = now + 10 -- after any earlier rank alert hold
GetTime = function() return frozen end
T.OnCombatEnd()
BFA.UI.FloatText("IN RANGE", BFA.COLORS.ok)
check(T.OnCast(2098) == nil and T.alerted ~= true, "throttled alert not marked as shown")
frozen = frozen + 1
check(T.OnCast(2098) ~= nil and T.alerted == true, "next old rank cast shows it")
-- The rank alert stays 4 s and is not replaced by a range float meanwhile; it is also said in chat
local saidAlert = #said
frozen = frozen + 10; T.OnCombatEnd()
check(T.OnCast(2098) ~= nil, "rank alert shown")
check(said[#said] and said[#said]:find("Old rank cast: Eviscerate Rank 1, you know Rank 2", 1, true) ~= nil
    and #said == saidAlert + 1, "rank alert said in chat once")
frozen = frozen + 2
check(BFA.UI.FloatText("IN RANGE", BFA.COLORS.ok) == false, "range float does not replace the rank alert")
frozen = frozen + 3
check(BFA.UI.FloatText("IN RANGE", BFA.COLORS.ok) == true, "range float again after the alert")
check(T.OnCast(2098) == nil and #said == saidAlert + 1, "no second chat line in the same fight")
GetTime = function() now = now + 5 return now end -- past the rank alert hold (4 s)
now = frozen

-- Review fixes: recompute logs only when the result changes
local recomputeLines = logged("recompute level")
T.Recompute(); T.Recompute()
check(logged("recompute level") <= recomputeLines + 1, "unchanged recompute not logged again")

---------------------------------------------------------------------------
-- Task 7: world map pins and waypoint
---------------------------------------------------------------------------
local P = BFA.TrainerMap
check(type(P) == "table", "BFA.TrainerMap exists")
P = P or { Go = function() return "" end, Setup = function() end }
db.trainers.ROGUE = {}
player.map, player.x, player.y = 1453, 0.5, 0.5
local wp, tracked
C_Map.SetUserWaypoint = function(point) wp = point end
C_Map.CanSetUserWaypointOnMap = function() return true end
UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { uiMapID = mapID, x = x, y = y } end }
C_SuperTrack = { SetSuperTrackedUserWaypoint = function(on) tracked = on end }
MapCanvasDataProviderMixin = {}
MapCanvasPinMixin = {}
function CreateFromMixins(...)
    local out = {}
    for _, m in ipairs({ ... }) do for k, v in pairs(m) do out[k] = v end end
    return out
end
local provider
WorldMapFrame = { AddDataProvider = function(_, p) provider = p end }
-- WoW Forever has no MapCanvasPinTemplate: the icons are our own frames on the map canvas, no template needed
C_XMLUtil = { GetTemplateInfo = function() return nil end }
P.Setup()
check(provider ~= nil and P.providerAdded == true, "data provider added without any pin template")
check(P.Go() == "Marked on the world map: A1, Stormwind City (not confirmed yet)" and wp == nil and tracked == nil,
    "no game waypoint: its pin would cover the trainer icon")
-- An old waypoint on a trainer (set by earlier versions) is cleared; the player's own waypoint elsewhere is kept
local cleared = 0
C_Map.HasUserWaypoint = function() return true end
C_Map.ClearUserWaypoint = function() cleared = cleared + 1 end
C_Map.GetUserWaypoint = function() return { uiMapID = 1453, position = { x = 0.5, y = 0.5 } } end
P.Go()
check(cleared == 1, "old trainer waypoint cleared")
C_Map.GetUserWaypoint = function() return { uiMapID = 1453, position = { x = 0.2, y = 0.3 } } end
P.Go()
check(cleared == 1, "player's own waypoint kept")
C_Map.HasUserWaypoint, C_Map.GetUserWaypoint, C_Map.ClearUserWaypoint = nil, nil, nil
-- Find trainer opens the world map on the trainer's zone, not during combat
local mapShown, mapID, panel = false, nil, 0
WorldMapFrame.IsShown = function() return mapShown end
WorldMapFrame.SetMapID = function(_, id) mapID = id end
ShowUIPanel = function() panel = panel + 1; mapShown = true end
P.Go()
check(panel == 1 and mapID == 1453 and P.target == 1, "map opened on the trainer's zone, trainer marked")
P.Go()
check(panel == 1, "map already open: not opened again")
mapShown, mapID = false, nil
InCombatLockdown = function() return true end
P.Go()
check(panel == 1 and mapID == nil, "no map during combat")
InCombatLockdown = function() return false end
-- Only trainers able to teach the waiting ranks: a closer trainer whose list ends below the needed level is skipped
T.result = { trainable = { { family = "Gouge", rank = 3, level = 32 } } }
db.trainers.ROGUE[1] = { npc = 1, name = "A1", faction = "Alliance", mapID = 1453, x = 0.5, y = 0.5, teachesTo = 20 }
db.trainers.ROGUE[2] = { npc = 2, name = "A2", faction = "Alliance", mapID = 1453, x = 0.9, y = 0.9, teachesTo = 60 }
check(T.NeedLevel() == 32 and T.Nearest().npc == 2, "nearest trainer that teaches the waiting ranks")
db.trainers.ROGUE[2].teachesTo = 30
check(T.Nearest().npc == 3, "a trainer never visited counts as able")
db.trainers.ROGUE[3] = { npc = 3, name = "A3", faction = "Alliance", mapID = 1457, x = 0.5, y = 0.5, teachesTo = 30 }
check(T.Nearest().npc == 1, "no trainer able: nearest of all")
T.result = { trainable = {} }
check(T.NeedLevel() == nil and T.Nearest().npc == 1, "nothing waiting: nearest of all")
db.trainers.ROGUE = {}
mapShown = false
local savedProvider = provider
WorldMapFrame = nil
P.providerAdded = false
check(P.Go() == "A1, Stormwind City (not confirmed yet)", "name and zone only")
player.x = nil
check(P.Go() == "Your position is unknown here. See /bfa train for the list.", "position unknown")
player.x = 0.5

-- Data provider: own frames on the canvas, only for trainers on the shown map, reused on refresh
local created = {}
local saveCF = CreateFrame
function CreateFrame(kind, name, parent, ...)
    if kind == "Button" and parent and parent.isCanvas then
        local f = { scripts = {}, shown = true, kind = kind, parent = parent }
        f.SetPoint = function(self, point, rel, relPoint, x, y) self.point = { point, rel, relPoint, x, y } end
        f.ClearAllPoints = function() end
        f.SetSize = function() end
        f.SetScale = function(self, v) self.scale = v end
        f.SetFrameStrata = function() end
        f.SetFrameLevel = function() end
        f.CreateTexture = function()
            local tex = stub()
            tex.Show = function(self) self.shown = true end
            tex.Hide = function(self) self.shown = false end
            return tex
        end
        f.SetScript = function(self, n, fn) self.scripts[n] = fn end
        f.Show = function(self) self.shown = true end
        f.Hide = function(self) self.shown = false end
        created[#created + 1] = f
        return f
    end
    return saveCF(kind, name, parent, ...)
end
local canvas = { isCanvas = true, GetSize = function() return 1000, 800 end, GetFrameLevel = function() return 5 end }
local fakeMap = {
    GetMapID = function() return 1453 end,
    GetCanvas = function() return canvas end,
    GetCanvasScale = function() return 2 end,
}
savedProvider.GetMap = function() return fakeMap end
savedProvider:RefreshAllData()
check(#created == 1 and created[1].trainer.npc == 1 and created[1].shown, "one icon on the shown map")
-- The icon has scale 1/zoom, so its offsets are in its own units: canvas position x * width * zoom (0.5 * 1000 * 2).
check(created[1].point and created[1].point[1] == "CENTER" and created[1].point[2] == canvas and created[1].point[4] == 1000
    and created[1].point[5] == -800, "icon placed at the trainer position on the canvas")
check(created[1].scale == 0.5, "icon keeps its size when the map is zoomed")
check(created[1].scripts.OnEnter ~= nil, "icon has a tooltip")
P.target = nil; savedProvider:RefreshAllData()
check(created[1].ring and created[1].ring.shown == false, "no red ring on other trainers")
P.target = 1; savedProvider:RefreshAllData()
check(created[1].ring.shown == true, "red ring around the picked trainer's icon")
check(created[1].scripts.OnUpdate ~= nil, "ring blinks while shown")
created[1].ring.Pulse(nil, 0.6)
local low = created[1].ring.alpha
created[1].ring.Pulse(nil, 0.6)
check(low and low < 0.5 and created[1].ring.alpha > 0.95, "blink swings the ring's alpha")
P.target = nil; savedProvider:RefreshAllData()
check(created[1].scripts.OnUpdate == nil, "no blinking work when the ring is hidden")
P.target = nil
check(logged("map icons: 1 on map 1453") == 1, "icon count logged")
fakeMap.GetMapID = function() return 1429 end
savedProvider:RefreshAllData()
check(#created == 1 and created[1].trainer.npc == 2 and created[1].point[4] == 1200, "frames reused on another map")
fakeMap.GetMapID = function() return 1414 end
savedProvider:RefreshAllData()
check(#created == 1 and created[1].shown == false, "no trainer on the map: icons hidden")
CreateFrame = saveCF
local tocText = io.open(root .. "/BajtFightAssist/BajtFightAssist.toc"):read("*a")
check(not tocText:find("TrainerMap.xml", 1, true), "no XML pin template in the TOC")

-- Fight elements hide while the world map is open (they are HIGH strata and showed through the map)
local root = BFA.UI.root
local rootShown = true
root.Hide = function() rootShown = false end
root.Show = function() rootShown = true end
root.IsShown = function() return rootShown end
local hooks = {}
WorldMapFrame = { HookScript = function(_, name, fn) hooks[name] = fn end, IsShown = function() return false end }
BFA.UI.HookWorldMap()
check(hooks.OnShow and hooks.OnHide and rootShown, "world map hooked, elements shown while the map is closed")
hooks.OnShow()
check(rootShown == false, "map open: badges, rows and floating text hidden")
check(BFA.UI.FloatText("NEW RANK: Kick 2 at the trainer", BFA.COLORS.warn) == false, "no floating text behind the map")
hooks.OnHide()
check(rootShown == true, "map closed: elements back")
WorldMapFrame = nil

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (training)")
