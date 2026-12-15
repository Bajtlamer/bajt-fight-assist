-- Offline tests for the Core mana economy: casts left, finish hint (wand or melee), LOW MANA text.
-- Usage: luajit mana_test.lua <repo root>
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

SECRET = setmetatable({}, {
    __add = function() error("attempt to perform arithmetic on a secret number value") end,
    __sub = function() error("attempt to perform arithmetic on a secret number value") end,
    __mul = function() error("attempt to perform arithmetic on a secret number value") end,
    __div = function() error("attempt to perform arithmetic on a secret number value") end,
    __lt = function() error("attempt to compare a secret number value") end,
    __le = function() error("attempt to compare a secret number value") end,
})
function issecretvalue(v) return v == SECRET end

local SPELLS = { [585] = "Smite", [591] = "Smite", [8092] = "Mind Blast", [8102] = "Mind Blast", [5019] = "Shoot",
    [6603] = "Attack" }
function GetSpellInfo(id) local n = SPELLS[id] if not n then return nil end return n, nil, "icon" .. id end
KNOWN = {}
function IsPlayerSpell(id) return KNOWN[id] or false end
COST = {}
function GetSpellPowerCost(id) return COST[id] end

W = { mana = 1000, manaMax = 1000, combat = true, health = 100, healthMax = 100, inv = {} }
UNIT = { player = false, attack = true }
function UnitPower() return W.mana end
function UnitPowerMax() return W.manaMax end
function UnitHealth() return W.health end
function UnitHealthMax() return W.healthMax end
function UnitIsPlayer() return UNIT.player end
function UnitCanAttack() return UNIT.attack end
function UnitAffectingCombat() return W.combat end
function InCombatLockdown() return W.combat end
function GetInventoryItemID(_, slot) return W.inv[slot] and 5240 or nil end
function GetInventoryItemTexture(_, slot) return W.inv[slot] and "wandicon" or nil end
function GetItemInfoInstant(id)
    if id ~= 5240 then return nil end
    if W.inv[18] == "wand" then return 5240, "Weapon", "Wands", "INVTYPE_RANGEDRIGHT", "wandicon", 2, 19 end
    return 5240, "Weapon", "Bows", "INVTYPE_RANGED", "bowicon", 2, 2
end

local fails = 0
local function check(cond, text)
    print((cond and "PASS " or "FAIL ") .. text)
    if not cond then fails = fails + 1 end
end

local BFA = {}
local function load(path, ...) return assert(loadfile(path))(...) end
for _, f in ipairs({ "Log", "Core", "Range", "Spec", "Mana", "Settings" }) do
    load(root .. "/BajtFightAssist/" .. f .. ".lua", "BajtFightAssist", BFA)
end
BFA.OnEvent("ADDON_LOADED", "BajtFightAssist")
local M = BFA.Mana

local def = { spells = { [3] = { 8092, 8102 }, default = { 585, 591 } }, wand = true }
BFA:RegisterModule("Caster", { apiVersion = 1, mana = def, indicators = {} })
local byKey, ind = {}, {}
local function count(key)
    local n = 0
    for _, e in ipairs(BFA.indicators) do if e.module .. "." .. e.def.id == key then n = n + 1 end end
    return n
end
for _, e in ipairs(BFA.indicators) do
    byKey[e.module .. "." .. e.def.id] = e.def
    if e.module == "Caster" then ind[e.def.id] = e.def.Update end
end

---------------------------------------------------------------------------
-- Task 1: cost, casts left, finish hint, registration
---------------------------------------------------------------------------
check(BFA.db.lowManaFloat == true and BFA.db.lowManaPct == 20 and BFA.db.finishPct == 20, "defaults")
COST[585] = { { type = 0, cost = 25 } }; COST[591] = { { type = 0, cost = 40 } }
check(M.Cost(591) == 40, "mana entry from GetSpellPowerCost")
COST[777] = { { type = 3, cost = 30 }, { name = "MANA", cost = 12 } }
check(M.Cost(777) == 12, "the mana entry is picked among others")
GetSpellPowerCost = nil; C_Spell = { GetSpellPowerCost = function(id) return COST[id] end }
check(M.Cost(591) == 40, "mana entry from C_Spell.GetSpellPowerCost")
COST[5019] = {}; check(M.Cost(5019) == nil, "no mana cost: nil")
COST[99] = { { type = 0, cost = SECRET } }; check(M.Cost(99) == nil, "secret cost: nil")
C_Spell.GetSpellPowerCost = function() error("broken") end
check(M.Cost(591) == nil, "erroring cost API: nil")
C_Spell.GetSpellPowerCost = function(id) return COST[id] end

KNOWN[585], KNOWN[591] = true, true; BFA.spec = { tab = nil }
check(M.CountedSpell(def) == 591, "no cast yet: highest learned rank of the default")
BFA.spec = { tab = 3 }; KNOWN[8092] = true; COST[8092] = { { type = 0, cost = 50 } }
check(M.CountedSpell(def) == 8092, "spec default for Shadow")
M.OnCast(5019); check(M.CountedSpell(def) == 8092, "a cast without mana cost is not counted")
M.OnCast(585); check(M.CountedSpell(def) == 585, "last cast with mana cost wins")
W.combat = false; COST[1243] = { { type = 0, cost = 60 } }; KNOWN[1243] = true
M.OnCast(1243); check(M.CountedSpell(def) == 585, "a buff cast out of combat is not counted")
W.combat = true
BFA.spec = { tab = 2 }; check(M.CountedSpell(def) == 591, "talent tree changed: the remembered spell is dropped")
BFA.spec = { tab = 3 }; M.OnCast(585); KNOWN[585] = false
check(M.CountedSpell(def) == 8092, "remembered spell no longer learned: dropped"); KNOWN[585] = true
M.OnCast(585)

W.mana, W.manaMax = 460, 1000
local s, _, text, tip = ind.mana("target")
check(s == "ok" and text == "18" and tip == "Mana 46 %: 18 casts of Smite", "casts left text and tooltip")
W.mana = 50; s, _, text = ind.mana("target"); check(s == "bad" and text == "2", "under 15 %: bad")
W.mana = 280; check(ind.mana("target") == "warn", "under 30 %: warn")
COST[585] = { { type = 0, cost = 400 } }; W.mana = 900
s, _, text = ind.mana("target"); check(s == "warn" and text == "2", "fewer than 3 casts: warn")
W.mana = 300; s, _, text = ind.mana("target"); check(s == "bad" and text == "0", "0 casts: bad")
COST[585] = { { type = 1, cost = 1 } }; COST[585][1].type = 0; W.mana = 900
_, _, text = ind.mana("target"); check(text == "99+", "capped at 99+")
COST[585] = nil; M.Reset(); BFA.spec = { tab = nil }; KNOWN[591] = nil
_, _, text = ind.mana("target"); check(text == "90%", "cost unknown: percent as before")
W.mana, W.combat = 1000, false; check(ind.mana("target") == nil, "full out of combat: hidden")
W.combat = true; check(ind.mana("target") ~= nil, "full in combat: shown")
W.mana = SECRET; check(ind.mana("target") == nil, "secret mana: hidden")
W.mana, W.manaMax = 0, 0; check(ind.mana("target") == nil, "no mana pool: hidden")
W.manaMax = 1000

-- finish hint
W.mana = 800; UNIT.player = false; W.health, W.healthMax = 14, 100; W.inv[18] = "wand"
s, _, text, tip = ind.finish("target")
check(s == "ok" and text == "WAND" and tip:find("Target at 14 %%") ~= nil, "low target: WAND")
W.inv[18] = "bow"; _, _, text = ind.finish("target"); check(text == "MELEE", "bow in the ranged slot: MELEE")
W.inv[18] = nil; _, _, text = ind.finish("target"); check(text == "MELEE", "no wand: MELEE")
W.inv[18] = "wand"; def.wand = false; _, _, text = ind.finish("target"); check(text == "MELEE", "class without wands: MELEE")
def.wand = true
W.health = 60; check(ind.finish("target") == nil, "healthy target, mana fine: hidden")
W.health = 20; check(ind.finish("target") == nil, "exactly at the threshold: not below")
W.health = 60; W.mana = 150; _, _, _, tip = ind.finish("target"); check(tip:find("Mana at 15 %%") ~= nil, "low mana: hint")
UNIT.player = true; check(ind.finish("target") == nil, "player target: hidden")
UNIT.player = false; W.mana = 800; W.health = SECRET; check(ind.finish("target") == nil, "secret target health: hidden")
W.mana = 150; check(ind.finish("target") ~= nil, "secret target health, low mana: still the hint")
W.mana = 800; W.health, W.healthMax = 1, 1; check(ind.finish("target") == nil, "1/1 health is 100 %")
W.healthMax = 0; check(ind.finish("target") == nil, "max 0: hidden")
W.health, W.healthMax = 10, 100

-- registration
check(byKey["Caster.mana"] and byKey["Caster.mana"].targets == "any" and byKey["Caster.mana"].onPlate
    and byKey["Caster.finish"] and byKey["Caster.finish"].targets == nil, "indicators appended under the module's name")
BFA:RegisterModule("Own", { apiVersion = 1, mana = { spells = { default = { 585 } } },
    indicators = { { id = "mana", Update = function() return "ok" end } } })
check(count("Own.mana") == 1 and count("Own.finish") == 1, "own mana indicator wins, finish still added")
local logged = false
for _, l in ipairs(BFA.db.logLines or {}) do if l:find("module Own has its own mana indicator") then logged = true end end
check(logged, "Core logs the module's own indicator")
BFA:RegisterModule("Plain", { apiVersion = 1, indicators = {} })
check(count("Plain.mana") == 0 and count("Plain.finish") == 0, "module without mana gets nothing")

---------------------------------------------------------------------------
-- Task 2: LOW MANA floating text, settings commands
---------------------------------------------------------------------------
local floats = {}
BFA.UI = { FloatText = function(t, c, d) floats[#floats + 1] = t; floatColor, floatTime = c, d return true end }
W.manaMax = 1000
W.combat = false; W.mana = 100; M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 0, "never out of combat")
W.combat = true; M.OnEvent("PLAYER_REGEN_DISABLED")
check(floats[1] == "LOW MANA" and floatColor == BFA.COLORS.warn and floatTime == 2, "fires at the pull when already low")
M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 1, "once per fight")
M.OnEvent("UNIT_POWER_UPDATE", "target"); check(#floats == 1, "other units ignored")
M.OnEvent("PLAYER_REGEN_ENABLED"); M.OnEvent("PLAYER_REGEN_DISABLED"); check(#floats == 2, "again in the next fight")
M.OnEvent("PLAYER_REGEN_ENABLED"); W.mana = 200; M.OnEvent("PLAYER_REGEN_DISABLED"); check(#floats == 2, "exactly 20 %: not below")
W.mana = 190; BFA.db.lowManaFloat = false; M.OnEvent("UNIT_POWER_FREQUENT", "player"); check(#floats == 2, "switched off: silent")
BFA.db.lowManaFloat = true; W.mana = SECRET; M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 2, "secret mana: silent")
W.mana = 190
BFA.UI.FloatText = function() return false end
M.OnEvent("UNIT_POWER_UPDATE", "player")
BFA.UI.FloatText = function(t) floats[#floats + 1] = t return true end
M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 3, "a throttled text is tried again")
M.OnEvent("PLAYER_REGEN_ENABLED")
local saved = BFA.modules; BFA.modules = {}
check(M.CheckLow() == false, "no module with mana: silent")
BFA.modules = saved
BFA.db.enabled = false; check(M.CheckLow() == false, "addon disabled: silent"); BFA.db.enabled = true
KNOWN[591] = true; M.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 591); check(M.CountedSpell(def) == 591, "cast event remembers the spell")
SlashCmdList.BAJTFIGHTASSIST("lowmana 30"); check(BFA.db.lowManaPct == 30, "/bfa lowmana 30")
SlashCmdList.BAJTFIGHTASSIST("lowmana 80"); check(BFA.db.lowManaPct == 30, "out of range: unchanged")
SlashCmdList.BAJTFIGHTASSIST("lowmana off"); check(BFA.db.lowManaFloat == false, "/bfa lowmana off")
SlashCmdList.BAJTFIGHTASSIST("lowmana on"); check(BFA.db.lowManaFloat == true, "/bfa lowmana on")
SlashCmdList.BAJTFIGHTASSIST("finish 25"); check(BFA.db.finishPct == 25, "/bfa finish 25")
SlashCmdList.BAJTFIGHTASSIST("finish 3"); check(BFA.db.finishPct == 25, "/bfa finish out of range: unchanged")

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (mana)")
