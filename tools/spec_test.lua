-- Offline tests for spec detection (talent points, signature spells, override) and indicator filtering.
-- Usage: luajit spec_test.lua <repo root>
local root = arg[1]

local mt = {}
local function stub() return setmetatable({}, mt) end
mt.__index = function() return function() return stub() end end
function CreateFrame() return stub() end
UIParent = stub()
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function() end }
wipe = function(t) for k in pairs(t) do t[k] = nil end end
date = os.date
GetTime = function() return 1000 end
function GetRealmName() return "Realm" end
function UnitName() return "Tester" end
function GetSpellInfo() return nil end
KNOWN = {}
function IsPlayerSpell(id) return KNOWN[id] or false end
InCombat = false
function InCombatLockdown() return InCombat end

-- Talent data: TALENTS.layout "classic" (name, icon, points) or "modern" (id, name, description, icon, points).
TALENTS = { layout = "classic", { "Discipline", 5 }, { "Holy", 0 }, { "Shadow", 31 } }
function GetNumTalentTabs() return #TALENTS end
local function TabInfo(i)
    local t = TALENTS[i]
    if TALENTS.layout == "modern" then return 100 + i, t[1], "desc", "icon", t[2] end
    return t[1], "icon", t[2], "bg"
end
GetTalentTabInfo = TabInfo

local fails = 0
local function check(cond, text)
    print((cond and "PASS " or "FAIL ") .. text)
    if not cond then fails = fails + 1 end
end

local BFA = {}
local function load(path, ...) return assert(loadfile(path))(...) end
for _, f in ipairs({ "Log", "Core", "Range", "UI", "Driver", "Loader", "Spec", "Settings" }) do
    load(root .. "/BajtFightAssist/" .. f .. ".lua", "BajtFightAssist", BFA)
end
BFA.OnEvent("ADDON_LOADED", "BajtFightAssist")
local S = BFA.Spec

---------------------------------------------------------------------------
-- Task 1: spec logic
---------------------------------------------------------------------------
check(S.Leading(S.ReadPoints()) == 3, "classic layout: Shadow leads 5/0/31")
TALENTS.layout = "modern"
check(S.Leading(S.ReadPoints()) == 3, "modern layout: points from the 5th return")
TALENTS.layout = "classic"
check(S.Leading({ 0, 0, 0 }) == nil, "no points: no spec")
check(S.Leading({ 4, 0, 0 }) == nil, "under 5 points: no spec")
check(S.Leading({ 20, 20, 0 }) == nil, "tie: no spec")
check(S.Leading({ 5, 0, 0 }) == 1, "5 points and a clear lead: spec")

S.Refresh()
check(BFA.spec.tab == 3 and BFA.spec.source == "talents" and BFA.spec.name == "Shadow", "talents decide, tab name from the client")
check(S.Describe() == "Shadow (5/0/31, talents)", "describe a spec from talents")
TALENTS = { layout = "classic", { "Discipline", 2 }, { "Holy", 0 }, { "Shadow", 0 } }
S.Refresh()
check(BFA.spec.tab == nil and S.Describe() == "none yet (2/0/0)", "describe a character without a leading tree")

GetTalentTabInfo = nil
BFA.modules.Test = { specSpells = { [2] = { 20711 } }, specNames = { "A", "B", "C" } }
BFA.moduleOrder[#BFA.moduleOrder + 1] = "Test"
KNOWN[20711] = true
S.Refresh()
check(BFA.spec.tab == 2 and BFA.spec.source == "spells" and BFA.spec.name == "B", "missing talent API: signature spells decide")
S.SetOverride(1)
S.Refresh()
check(BFA.spec.tab == 1 and BFA.spec.source == "override", "override wins")
check(BFA.db.specOverride[S.CharKey()] == 1 and S.CharKey() == "Realm-Tester", "override stored per character")
check(S.Matches(nil) and S.Matches({ 1, 2 }) and not S.Matches({ 3 }), "Matches by tab")
S.SetOverride(nil)
KNOWN[20711] = nil
S.Refresh()
check(BFA.spec.tab == nil and S.Matches({ 3 }), "no spec: tagged indicators show")
check(S.Describe() == "unknown (no talent data)", "describe without data")
GetTalentTabInfo = function() error("talent api broken") end
check(S.ReadPoints() == nil, "erroring talent API reads as missing")
GetTalentTabInfo = TabInfo

---------------------------------------------------------------------------
-- Task 2: events and /bfa spec
---------------------------------------------------------------------------
TALENTS = { layout = "classic", { "Discipline", 0 }, { "Holy", 0 }, { "Shadow", 31 } }
S.Refresh()
InCombat = true
TALENTS = { layout = "classic", { "D", 0 }, { "H", 31 }, { "S", 0 } }
S.OnEvent("CHARACTER_POINTS_CHANGED")
check(BFA.spec.tab == 3, "no recompute during combat")
InCombat = false
S.OnEvent("PLAYER_REGEN_ENABLED")
check(BFA.spec.tab == 2, "recompute after combat when talents changed meanwhile")
S.OnEvent("PLAYER_TALENT_UPDATE")
check(BFA.spec.tab == 2, "talent event out of combat recomputes")
SlashCmdList.BAJTFIGHTASSIST("spec 3")
check(BFA.spec.tab == 3 and BFA.db.specOverride[S.CharKey()] == 3, "/bfa spec 3 sets the override")
SlashCmdList.BAJTFIGHTASSIST("spec auto")
check(BFA.spec.tab == 2 and BFA.db.specOverride[S.CharKey()] == nil, "/bfa spec auto returns to talents")
SlashCmdList.BAJTFIGHTASSIST("spec 9")
check(BFA.spec.tab == 2, "/bfa spec with an unknown tab changes nothing")
local said = {}
DEFAULT_CHAT_FRAME.AddMessage = function(_, m) said[#said + 1] = m end
SlashCmdList.BAJTFIGHTASSIST("modules")
local specLine = false
for _, m in ipairs(said) do if m:find("Spec: B %(0/31/0, talents%)") then specLine = true end end
check(specLine, "/bfa modules shows the spec")

---------------------------------------------------------------------------
-- Task 3: target kind, indicator filtering, friendly row placement
---------------------------------------------------------------------------
local D = BFA.Driver
UNIT = { exists = true, dead = false, attack = false, assist = true, player = true, controlled = false }
function UnitExists() return UNIT.exists end
function UnitIsDeadOrGhost() return UNIT.dead end
function UnitCanAttack() return UNIT.attack end
function UnitCanAssist() return UNIT.assist end
function UnitIsPlayer() return UNIT.player end
function UnitPlayerControlled() return UNIT.controlled end
function UnitFactionGroup() return "Alliance" end
function UnitRace() return "Human", "Human" end
function IsInInstance() return false, "none" end
TargetFrame = setmetatable({ IsShown = function() return true end }, mt)

check(D.TargetKind("target") == "friendly", "friendly player")
UNIT.player = false
check(D.TargetKind("target") == nil, "friendly NPC: no row")
UNIT.controlled = true
check(D.TargetKind("target") == "friendly", "friendly pet")
UNIT.dead = true
check(D.TargetKind("target") == nil, "dead friend: no row")
UNIT = { exists = true, dead = false, attack = true, assist = false, player = false, controlled = false }
check(D.TargetKind("target") == "hostile", "attackable NPC is hostile")
UNIT.exists = false
check(D.TargetKind("target") == nil, "no target: no row")

local hostileDef, friendDef, anyDef = { id = "h" }, { id = "f", targets = "friendly" }, { id = "a", targets = "any" }
check(D.Shows(hostileDef, "hostile") and not D.Shows(hostileDef, "friendly"), "untagged = hostile only (Hunter, Rogue unchanged)")
check(D.Shows(friendDef, "friendly") and not D.Shows(friendDef, "hostile"), "friendly only")
check(D.Shows(anyDef, "hostile") and D.Shows(anyDef, "friendly"), "any")
BFA.spec = { tab = 3 }
local okS, why = D.Shows({ id = "r", targets = "any", specs = { 1, 2 } }, "friendly")
check(not okS and why == "spec", "hidden by spec with the reason")
local okK, whyK = D.Shows(hostileDef, "friendly")
check(not okK and whyK == "target kind", "hidden by target kind with the reason")

-- Driver run: targeting yourself shows the friendly and "any" indicators, never the hostile ones.
local shown, shownFriendly
BFA.UI.ShowIndicators = function(items, friendly) shown, shownFriendly = items, friendly end
BFA.UI.HideIndicators = function() shown = nil end
BFA.indicators = {
    { module = "Hunter", def = { id = "ammo", Update = function() return "ok", "i", "H" end } },
    { module = "Priest", def = { id = "renew", targets = "friendly", Update = function() return "warn", "i", "R", "tip", true end } },
    { module = "Priest", def = { id = "fire", targets = "any", Update = function() return "ok", "i", "F" end } },
}
BFA.spec = { tab = nil }
UNIT = { exists = true, dead = false, attack = false, assist = true, player = true, controlled = false }
D.UpdateIndicators()
local texts = {}
for _, it in ipairs(shown or {}) do texts[#texts + 1] = it.text end
check(table.concat(texts, ",") == "R,F" and shownFriendly == true, "self target: friendly and any indicators, no Hunter ammo")
check(shown[1].missing == true and not shown[2].missing, "the missing mark is passed to the row")
UNIT = { exists = true, dead = false, attack = true, assist = false, player = false, controlled = false }
D.UpdateIndicators()
texts = {}
for _, it in ipairs(shown or {}) do texts[#texts + 1] = it.text end
check(table.concat(texts, ",") == "H,F" and not shownFriendly, "hostile target: hostile and any indicators")
UNIT = { exists = true, dead = false, attack = false, assist = true, player = false, controlled = false }
D.UpdateIndicators()
check(shown == nil, "friendly NPC: row hidden")

-- A countdown changing every second is not logged each second; a state change is.
local left = 13
local savedIndicators = BFA.indicators
BFA.indicators = { { module = "Priest", def = { id = "swp", Update = function() return left > 5 and "ok" or "yellow", "i", tostring(left) end } } }
UNIT = { exists = true, dead = false, attack = true, assist = false, player = false, controlled = false }
local function indLines()
    local n = 0
    for _, l in ipairs(BFA.db.logLines) do if l:find("IND swp") then n = n + 1 end end
    return n
end
D.UpdateIndicators(); left = 12; D.UpdateIndicators(); left = 11; D.UpdateIndicators()
check(indLines() == 1, "countdown seconds: one log line")
left = 5; D.UpdateIndicators()
check(indLines() == 2, "state change: logged")
BFA.indicators = savedIndicators

-- Debug shows why an indicator is hidden
said = {}
UNIT = { exists = true, dead = false, attack = false, assist = true, player = true, controlled = false }
SlashCmdList.BAJTFIGHTASSIST("debug")
local hiddenKind = false
for _, m in ipairs(said) do if m:find("Hunter.ammo: hidden %(target kind%)") then hiddenKind = true end end
check(hiddenKind, "/bfa debug says an indicator is hidden by target kind")

-- Real UI: a friendly row goes by the target frame even in nameplate-only mode
BFA.UI = nil
load(root .. "/BajtFightAssist/UI.lua", "BajtFightAssist", BFA)
BFA.db.anchor = "nameplate"
BFA.UI.ShowIndicators({ { state = "ok", icon = "x" } }, true)
local lines = BFA.db.logLines
local ring, txt, desat, dot = BFA.UI.Look({ state = "warn", missing = true })
check(ring == BFA.COLORS.bad and txt == BFA.COLORS.bad and desat == true and dot == true, "missing: red ring, grey icon, small red dot")
ring, txt, desat, dot = BFA.UI.Look({ state = "ok" })
check(ring == BFA.COLORS.ok and desat == false and dot == false, "applied: state colour, full colour icon, no dot")
check(lines[#lines]:find("main=target frame") ~= nil, "friendly row by the target frame in nameplate mode")

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (spec)")
