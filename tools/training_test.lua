-- Offline tests for the training feature: probe, trainer capture, counts, old rank alert, nearest trainer, window, map.
-- Usage: luajit training_test.lua <repo root>
local root = arg[1]

local mt = {}
local function stub() return setmetatable({}, mt) end
mt.__index = function() return function() return stub() end end
function CreateFrame() return stub() end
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

---------------------------------------------------------------------------
-- Task 1: probe
---------------------------------------------------------------------------
local T = BFA.Training
check(type(T) == "table", "BFA.Training exists")
local p = T and T.Probe() or {}
check(#p == 12, "probe lists 12 entries")
check(p[1] and p[1].name == "C_Map.SetUserWaypoint" and p[1].ok == true, "existing function reported yes")
check(p[2] and p[2].name == "UiMapPoint.CreateFromCoordinates" and p[2].ok == false, "missing UiMapPoint reported missing")
check(p[5] and p[5].name == "WorldMapFrame.AddDataProvider" and p[5].ok == false, "missing parent table reported missing")
local before = #said
local okP, errP = pcall(SlashCmdList["BAJTFIGHTASSIST"], "probe")
check(okP and #said - before == 12, "/bfa probe says one line per entry" .. (okP and "" or (": " .. tostring(errP))))

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (training)")
