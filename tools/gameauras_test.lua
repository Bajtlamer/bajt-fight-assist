-- Offline tests for hiding the game's own aura icons on nameplates.
-- Usage: luajit gameauras_test.lua <repo root>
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
function IsPlayerSpell() return false end
function InCombatLockdown() return false end

-- hooksecurefunc on a frame method: run the original, then the hook.
function hooksecurefunc(obj, method, fn)
    local orig = obj[method]
    obj[method] = function(...) orig(...) fn(...) end
end

local function AuraFrame()
    local f = { alpha = 1 }
    function f.SetAlpha(self, a) self.alpha = a end
    return f
end
PLATES = {}
local function Plate(unit, key)
    local p = { namePlateUnitToken = unit, UnitFrame = { unit = unit } }
    p.UnitFrame[key or "BuffFrame"] = AuraFrame()
    PLATES[unit] = p
    return p
end
C_NamePlate = {
    GetNamePlateForUnit = function(u) return PLATES[u] end,
    GetNamePlates = function() local out = {} for _, p in pairs(PLATES) do out[#out + 1] = p end return out end,
}

local fails = 0
local function check(cond, text)
    print((cond and "PASS " or "FAIL ") .. text)
    if not cond then fails = fails + 1 end
end

local BFA = {}
local function load(path, ...) return assert(loadfile(path))(...) end
for _, f in ipairs({ "Log", "Core", "Range", "Spec", "GameAuras", "Settings" }) do
    load(root .. "/BajtFightAssist/" .. f .. ".lua", "BajtFightAssist", BFA)
end
BFA.OnEvent("ADDON_LOADED", "BajtFightAssist")
local G = BFA.GameAuras

check(BFA.db.hideGameAuras == nil and G.Wanted() == false, "no module asks: the game's icons stay")
local p1 = Plate("nameplate1")
G.OnEvent("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(p1.UnitFrame.BuffFrame.alpha == 1, "not wanted: plate untouched")

BFA:RegisterModule("Caster", { apiVersion = 1, hideGameAuras = true, indicators = {} })
check(G.Wanted() == true, "a module asks: hidden by default")
G.OnEvent("NAME_PLATE_UNIT_ADDED", "nameplate1")
check(p1.UnitFrame.BuffFrame.alpha == 0, "new plate: the game's aura icons hidden")
p1.UnitFrame.BuffFrame:SetAlpha(1)
check(p1.UnitFrame.BuffFrame.alpha == 0, "the game showing them again: hidden again")
local p2 = Plate("nameplate2", "AurasFrame")
G.OnEvent("NAME_PLATE_UNIT_ADDED", "nameplate2")
check(p2.UnitFrame.AurasFrame.alpha == 0, "newer clients: AurasFrame hidden too")
G.OnEvent("NAME_PLATE_UNIT_ADDED", "nameplate9")
check(true, "a unit without a plate: no error")

SlashCmdList.BAJTFIGHTASSIST("plateicons show")
check(BFA.db.hideGameAuras == false and p1.UnitFrame.BuffFrame.alpha == 1 and p2.UnitFrame.AurasFrame.alpha == 1,
    "/bfa plateicons show: the player's choice wins, all plates restored")
p1.UnitFrame.BuffFrame:SetAlpha(1)
check(p1.UnitFrame.BuffFrame.alpha == 1, "shown: the hook leaves them alone")
SlashCmdList.BAJTFIGHTASSIST("plateicons hide")
check(BFA.db.hideGameAuras == true and p1.UnitFrame.BuffFrame.alpha == 0, "/bfa plateicons hide")
SlashCmdList.BAJTFIGHTASSIST("plateicons auto")
check(BFA.db.hideGameAuras == nil and G.Wanted() == true, "/bfa plateicons auto: back to the class module's choice")

local broken = { namePlateUnitToken = "nameplate3", UnitFrame = { BuffFrame = { SetAlpha = function() error("forbidden") end } } }
PLATES.nameplate3 = broken
local ok = pcall(G.OnEvent, "NAME_PLATE_UNIT_ADDED", "nameplate3")
check(ok, "a plate the client forbids: no error")

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (game auras)")
