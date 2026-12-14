-- Offline tests for the Priest module with mocked client APIs.
-- Usage: luajit priest_test.lua <repo root>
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
NOW = 1000
GetTime = function() return NOW end
function GetRealmName() return "Realm" end

-- Secret values: any arithmetic or comparison raises an error, like the client does during combat.
SECRET = setmetatable({}, {
    __add = function() error("attempt to perform arithmetic on a secret number value") end,
    __sub = function() error("attempt to perform arithmetic on a secret number value") end,
    __mul = function() error("attempt to perform arithmetic on a secret number value") end,
    __div = function() error("attempt to perform arithmetic on a secret number value") end,
    __lt = function() error("attempt to compare a secret number value") end,
    __le = function() error("attempt to compare a secret number value") end,
})
function issecretvalue(v) return v == SECRET end

-- World ------------------------------------------------------------------------
-- W.buffs: auras on you; W.targetBuffs / W.debuffs: buffs and debuffs on the target.
local SPELLS = {
    [589] = "Shadow Word: Pain", [10894] = "Shadow Word: Pain", [15286] = "Vampiric Embrace", [139] = "Renew",
    [17] = "Power Word: Shield", [6788] = "Weakened Soul", [588] = "Inner Fire", [1243] = "Power Word: Fortitude",
    [21562] = "Prayer of Fortitude", [15473] = "Shadowform", [8092] = "Mind Blast", [8122] = "Psychic Scream",
    [14751] = "Inner Focus", [585] = "Smite", [5019] = "Shoot",
}
W, UNIT, GUID = nil, nil, "G1"
local mod
function reset()
    NOW, GUID = 1000, "G1"
    if mod then mod.ResetTracking() end
    W = { known = {}, buffs = {}, targetBuffs = {}, debuffs = {}, aurasHidden = false, form = 0, mana = 1000,
          manaMax = 1000, combat = false, cd = {}, inRange = 1, usable = true, interact3 = true }
    UNIT = { attack = true, assist = false, player = false }
end
reset()
function UnitGUID() return GUID end
function UnitName() return "Tester" end
function UnitExists() return true end
function UnitIsDeadOrGhost() return false end
function UnitCanAttack() return UNIT.attack end
function UnitCanAssist() return UNIT.assist end
function UnitIsPlayer() return UNIT.player end
function UnitAffectingCombat() return W.combat end
function InCombatLockdown() return W.combat end
function IsPlayerSpell(id) return W.known[id] or false end
function GetSpellInfo(id) local n = SPELLS[id] if not n then return nil end return n, nil, "icon" .. id end
local function aura(list, i)
    if W.aurasHidden then error("Auras cannot be accessed when secret while tainted") end
    local a = list[i]
    if not a then return nil end
    return a.name, a.icon or "auraicon", a.charges or 0, "magic", a.duration or 0, a.expires or 0, a.source
end
function UnitBuff(unit, i) return aura(unit == "player" and W.buffs or W.targetBuffs, i) end
function UnitDebuff(_, i) return aura(W.debuffs, i) end
function GetShapeshiftForm() return W.form end
function UnitPower() return W.mana end
function UnitPowerMax() return W.manaMax end
function GetSpellCooldown(id)
    local c = W.cd[id]
    if c == SECRET then return SECRET, SECRET end
    if not c then return 0, 0 end
    return c[1], c[2]
end
function IsSpellInRange() return W.inRange end
function IsUsableSpell() return W.usable, false end
function CheckInteractDistance(_, index) if index == 3 then return W.interact3 end return true end

-- Load -----------------------------------------------------------------------------
local BFA = {}
local function load(path, ...) return assert(loadfile(path))(...) end
for _, f in ipairs({ "Log", "Core", "Range", "Spec" }) do load(root .. "/BajtFightAssist/" .. f .. ".lua", "BajtFightAssist", BFA) end
BFA.OnEvent("ADDON_LOADED", "BajtFightAssist")
load(root .. "/BajtFightAssist_Priest/Priest.lua", "BajtFightAssist_Priest", {})
mod = BFA.modules.Priest
byId = {}
for _, e in ipairs(BFA.indicators) do byId[e.def.id] = e.def.Update end
defs = {}
for _, e in ipairs(BFA.indicators) do defs[e.def.id] = e.def end

local fails = 0
function check(cond, text)
    print((cond and "PASS " or "FAIL ") .. text)
    if not cond then fails = fails + 1 end
end

---------------------------------------------------------------------------
-- Task 4: registration, probes, trainers, spec data
---------------------------------------------------------------------------
check(mod ~= nil, "Priest module registered")
local tr = mod.training
local seedOk, factions = tr and tr.class == "PRIEST" and #tr.trainers > 0, {}
for _, e in ipairs(tr and tr.trainers or {}) do
    factions[e.faction] = true
    seedOk = seedOk and type(e.npc) == "number" and type(e.name) == "string" and type(e.mapID) == "number"
        and e.x > 0 and e.x < 1 and e.y > 0 and e.y < 1 and not e.confirmed
end
check(seedOk and factions.Alliance and factions.Horde, "training seed list: both factions, valid unconfirmed entries")
local primary, secondary = {}, {}
for _, p in ipairs(mod.ranged) do
    if p.primary then primary[p.id] = p.fmax else secondary[p.id] = p.fmax end
end
check(primary[585] == 30 and primary[8092] == 30 and primary[589] == 30 and primary[5019] == 30,
    "Smite, Mind Blast, SW:P, Shoot are 30 yd primaries")
check(secondary[15407] == 20, "Mind Flay is a 20 yd secondary probe")
check(mod.specSpells[3][1] == 15473 and mod.specSpells[1][1] == 10060 and mod.specSpells[2][1] == 20711,
    "signature spells: Power Infusion, Spirit of Redemption, Shadowform")
check(mod.specNames[1] == "Discipline" and mod.specNames[2] == "Holy" and mod.specNames[3] == "Shadow", "spec names")
check(mod.db.swpDuration == 18 and mod.db.renewDuration == 15 and mod.db.weakenedDuration == 15, "tracked durations")

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (priest)")
