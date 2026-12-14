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

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (spec)")
