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
    NOW, GUID, GUIDS = 1000, "G1", nil
    if mod then mod.ResetTracking() end
    W = { known = {}, buffs = {}, targetBuffs = {}, debuffs = {}, aurasHidden = false, form = 0, mana = 1000,
          manaMax = 1000, combat = false, cd = {}, inRange = 1, usable = true, interact3 = true }
    UNIT = { attack = true, assist = false, player = false }
end
reset()
-- GUIDS[unit] overrides the shared GUID for one unit (target and player differ).
GUIDS = nil
function UnitGUID(u) if GUIDS and GUIDS[u] ~= nil then return GUIDS[u] end return GUID end
function UnitIsUnit(a, b) return a == b end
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
for _, f in ipairs({ "Log", "Core", "Range", "Spec", "Mana" }) do load(root .. "/BajtFightAssist/" .. f .. ".lua", "BajtFightAssist", BFA) end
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
check(mod.hideGameAuras == true, "Priest asks Core to hide the game's own debuff icons on nameplates")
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

---------------------------------------------------------------------------
-- Task 5: target tracking indicators (SW:P, Vampiric Embrace, Renew, Shield)
---------------------------------------------------------------------------
local function cast(id) mod.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", id) end
check(defs.swp.targets == nil and defs.swp.onPlate, "SW:P: hostile, on the nameplate")
check(defs.ve.specs[1] == 3 and defs.renew.targets == "friendly" and defs.renew.specs[1] == 1 and defs.renew.specs[2] == 2
    and defs.shield.targets == "friendly", "tags: VE Shadow, Renew Discipline and Holy friendly, Shield friendly")

reset()
check(byId.swp("target") == nil, "SW:P not learned: hidden")
W.known[589] = true
W.debuffs = { { name = "Shadow Word: Pain", duration = 18, expires = NOW + 12, source = "player" } }
local s, _, text, tip = byId.swp("target")
check(s == "ok" and text == "12", "SW:P on target: seconds left")
W.debuffs = { { name = "Shadow Word: Pain", duration = 24, expires = NOW + 20, source = "player" } }
byId.swp("target")
check(mod.db.swpDuration == 24, "the real duration is learned (Improved Shadow Word: Pain)")
mod.db.swpDuration = 18
W.debuffs = { { name = "Shadow Word: Pain", duration = SECRET, expires = NOW + 20, source = "player" } }
byId.swp("target")
check(mod.db.swpDuration == 18, "a secret duration teaches nothing")
W.debuffs = { { name = "Shadow Word: Pain", duration = 18, expires = NOW + 12, source = "party1" } }
check(byId.swp("target") == "warn", "another priest's SW:P does not count")
W.debuffs = {}
check(byId.swp("target") == "warn", "SW:P missing")
check(select(5, byId.swp("target")) == true, "SW:P missing is marked missing (grey icon, red ring, red dot)")
W.debuffs = { { name = "Shadow Word: Pain", duration = 18, expires = NOW + 12, source = "player" } }
check(select(5, byId.swp("target")) == nil, "SW:P on the target is not marked missing")
W.debuffs = {}
W.aurasHidden = true
cast(589)
s, _, text, tip = byId.swp("target")
check(s == "ok" and text == "18" and tip:find("tracked") ~= nil, "SW:P tracked from cast: counts down from the duration")
NOW = NOW + 5
s, _, text = byId.swp("target")
check(text == "13", "tracked SW:P: 13 seconds left after 5 s")
NOW = NOW + 7
s, _, text = byId.swp("target")
check(s == "ok" and text == "6", "6 seconds left: still green")
NOW = NOW + 1
s, _, text = byId.swp("target")
check(s == "yellow" and text == "5", "under 6 seconds: yellow")
NOW = NOW + 3
s, _, text = byId.swp("target")
check(s == "warn" and text == "2", "under 3 seconds: orange, recast")
NOW = NOW + 3
s, _, _, tip = byId.swp("target")
check(s == "warn" and tip:find("tracked") ~= nil, "tracked SW:P expires after 18 s")
check(select(5, byId.swp("target")) == true, "tracked SW:P gone: marked missing")
GUID = "G2"
check(byId.swp("target") == nil, "hidden auras, never seen this target: unknown")

reset()
W.known[589] = true
GUID = nil
cast(589)
check(next(mod.Tracked()) == nil, "no GUID: nothing recorded")
GUID = SECRET
cast(589)
check(next(mod.Tracked()) == nil, "secret GUID: nothing recorded")

reset()
W.known[15286] = true
W.debuffs = { { name = "Vampiric Embrace", duration = 60, expires = NOW + 50 } }
s, _, text = byId.ve("target")
check(s == "ok" and text == "50", "Vampiric Embrace on target")
W.debuffs = { { name = "Vampiric Embrace", duration = 70, expires = NOW + 65 } }
s, _, text = byId.ve("target")
check(text == "1:05", "a minute or more: m:ss")
W.debuffs = { { name = "Vampiric Embrace", duration = 60, expires = NOW + 21 } }
check(byId.ve("target") == "ok", "VE 21 of 60 s: green (over a third)")
W.debuffs = { { name = "Vampiric Embrace", duration = 60, expires = NOW + 19 } }
check(byId.ve("target") == "yellow", "VE 19 of 60 s: yellow (under a third)")
W.debuffs = { { name = "Vampiric Embrace", duration = 60, expires = NOW + 8 } }
check(byId.ve("target") == "warn", "VE 8 of 60 s: orange (under 15 %)")

reset()
UNIT = { attack = false, assist = true, player = true }
W.known[139], W.known[17] = true, true
W.targetBuffs = { { name = "Renew", duration = 15, expires = NOW + 9 } }
s, _, text = byId.renew("target")
check(s == "ok" and text == "9", "Renew on the friend with time left")
W.targetBuffs = { { name = "Renew", duration = 15, expires = NOW + 4 } }
check(byId.renew("target") == "yellow", "readable Renew with 4 seconds left: yellow")
W.targetBuffs = {}
check(byId.renew("target") == "warn", "Renew missing on the friend")
check(select(5, byId.renew("target")) == true, "Renew missing: marked missing")
check(byId.shield("target") == nil, "no shield and no Weakened Soul: hidden")
W.debuffs = { { name = "Weakened Soul", duration = 15, expires = NOW + 7 } }
s, _, text, tip = byId.shield("target")
check(s == "bad" and text == "7" and tip:find("cannot shield") ~= nil, "Weakened Soul: cannot shield, seconds left")
W.debuffs = {}
W.targetBuffs = { { name = "Power Word: Shield", duration = 30, expires = NOW + 20 } }
check(byId.shield("target") == "ok", "shield on the friend")

reset()
UNIT = { attack = false, assist = true, player = true }
W.known[17] = true
W.aurasHidden = true
cast(17)
s, _, text, tip = byId.shield("target")
check(s == "bad" and text == "15" and tip:find("tracked") ~= nil, "own shield cast: Weakened Soul tracked 15 s")
NOW = NOW + 16
check(byId.shield("target") == "ok", "Weakened Soul over, shield still tracked")
NOW = NOW + 15
check(byId.shield("target") == nil, "shield and Weakened Soul gone after 30 s")
UNIT = { attack = true, assist = false, player = false }
W.known[139] = true
check(byId.renew("target") == nil and byId.shield("target") == nil, "friendly indicators silent on hostile units (older Core)")

---------------------------------------------------------------------------
-- Task 6: self buffs, mana, Fortitude on the target
---------------------------------------------------------------------------
check(defs.innerFire.targets == "any" and defs.fortitude.targets == "any" and defs.shadowform.specs[1] == 3
    and defs.mana.targets == "any" and defs.mana.onPlate and defs.friendFort.targets == "friendly", "self and friend tags")

reset()
check(byId.innerFire("target") == nil, "Inner Fire not learned: hidden")
W.known[588] = true
W.buffs = { { name = "Inner Fire", charges = 17 } }
s, _, text = byId.innerFire("target")
check(s == "ok" and text == "17", "Inner Fire with charges")
W.aurasHidden = true
s, _, text, tip = byId.innerFire("target")
check(s == "ok" and text == nil and tip:find("tracked") ~= nil, "hidden auras: tracked, no charge count")
mod.OnEvent("PLAYER_DEAD")
check(byId.innerFire("target") == nil, "death resets to unknown")
cast(588)
check(byId.innerFire("target") == "ok", "Inner Fire cast in combat: tracked ok")
W.aurasHidden = false
W.buffs = {}
s, _, text = byId.innerFire("target")
check(s == "warn" and text == "!", "Inner Fire missing")
check(select(5, byId.innerFire("target")) == true, "Inner Fire missing: marked missing")

reset()
W.known[1243] = true
check(byId.fortitude("target") == "warn", "Fortitude missing on you")
check(select(5, byId.fortitude("target")) == true, "Fortitude missing: marked missing")
W.buffs = { { name = "Power Word: Fortitude" } }
check(byId.fortitude("target") == nil, "Fortitude present: hidden")
W.buffs = { { name = "Prayer of Fortitude" } }
check(byId.fortitude("target") == nil, "Prayer of Fortitude counts on you")
W.buffs = {}
byId.fortitude("target")
W.aurasHidden = true
s, _, _, tip = byId.fortitude("target")
check(s == "warn" and tip:find("tracked") ~= nil, "hidden auras: last seen missing, tracked")
cast(1243) -- target is hostile: the client casts it on you
check(byId.fortitude("target") == nil, "Fortitude cast on yourself in combat: tracked present")

reset()
check(byId.shadowform("target") == nil, "Shadowform not learned: hidden")
W.known[15473] = true
W.form = 1
check(byId.shadowform("target") == nil, "Shadowform on (form index): hidden")
W.form = 0
check(byId.shadowform("target") == "warn", "Shadowform off: warn")
check(select(5, byId.shadowform("target")) == true, "Shadowform off: marked missing")
W.form = SECRET
check(byId.shadowform("target") == nil, "secret form: unknown")

check(mod.mana and mod.mana.wand == true and mod.mana.spells[3][1] == 8092 and mod.mana.spells[1][1] == 2061
    and mod.mana.spells[2][1] == 2061 and mod.mana.spells.default[1] == 585, "Priest mana spells")
check(defs.mana ~= nil and defs.mana.targets == "any" and defs.mana.title == "Mana and casts left" and defs.finish ~= nil,
    "Core mana and finish indicators on the Priest")
reset()
W.mana, W.manaMax = 280, 1000
s, _, text = byId.mana("target")
check(s == "warn" and text == "28%", "mana under 30 %")
W.mana = 140
check(byId.mana("target") == "bad", "mana under 15 %")
W.mana = 600
s, _, text = byId.mana("target")
check(s == "ok" and text == "60%", "mana 60 %: ok")
W.mana, W.combat = 1000, false
check(byId.mana("target") == nil, "full mana out of combat: hidden")
W.combat = true
check(byId.mana("target") == "ok", "full mana in combat: shown")
W.mana = SECRET
check(byId.mana("target") == nil, "secret mana: hidden")
W.mana, W.manaMax = 0, 0
check(byId.mana("target") == nil, "no mana pool: hidden")

reset()
UNIT = { attack = false, assist = true, player = true }
W.known[1243] = true
W.targetBuffs = { { name = "Prayer of Fortitude" } }
check(byId.friendFort("target") == nil, "Prayer of Fortitude counts on the friend")
W.targetBuffs = {}
check(byId.friendFort("target") == "warn", "friend missing Fortitude")
check(select(5, byId.friendFort("target")) == true, "friend Fortitude missing: marked missing")
W.combat = true
check(byId.friendFort("target") == nil, "target Fortitude only out of combat")
W.combat = false
UNIT = { attack = true, assist = false, player = false }
check(byId.friendFort("target") == nil, "Fortitude on target: silent on hostile units")

---------------------------------------------------------------------------
-- Task 7: readiness (Mind Blast, Psychic Scream, Inner Focus)
---------------------------------------------------------------------------
check(defs.mindBlast.targets == nil and defs.scream.targets == nil and defs.innerFocus.targets == "any"
    and defs.innerFocus.specs[1] == 1, "readiness tags")

reset()
check(byId.mindBlast("target") == nil, "Mind Blast not learned: hidden")
W.known[8092] = true
check(byId.mindBlast("target") == "ok", "Mind Blast ready, usable, in range")
W.cd[8092] = { NOW, 8 }
check(byId.mindBlast("target") == nil, "Mind Blast on cooldown: hidden")
W.cd[8092] = { NOW, 1.5 }
check(byId.mindBlast("target") == "ok", "global cooldown counts as ready")
W.cd[8092] = nil
W.inRange = 0
check(byId.mindBlast("target") == nil, "target out of range: hidden")
W.inRange = 1
W.usable = false
check(byId.mindBlast("target") == nil, "not usable (no mana): hidden")
W.usable = true
W.cd[8092] = SECRET
check(byId.mindBlast("target") == nil, "secret cooldown: hidden")

reset()
W.known[8122] = true
s, _, _, tip = byId.scream("target")
check(s == "ok" and tip == "Psychic Scream ready, target within about 10 yd", "Scream ready, target within about 10 yd")
W.interact3 = false
check(byId.scream("target") == nil, "target farther: hidden")
W.interact3 = true
W.cd[8122] = { NOW, 30 }
check(byId.scream("target") == nil, "Scream on cooldown: hidden")
W.cd[8122] = nil
local saved = CheckInteractDistance
CheckInteractDistance = nil
check(byId.scream("target") == nil, "no distance check: hidden")
CheckInteractDistance = function() error("restricted") end
check(byId.scream("target") == nil, "distance check raising an error: hidden")
CheckInteractDistance = saved

reset()
check(byId.innerFocus("target") == nil, "Inner Focus not learned: hidden")
W.known[14751] = true
check(byId.innerFocus("target") == "ok", "Inner Focus ready")
W.cd[14751] = { NOW, 180 }
check(byId.innerFocus("target") == nil, "Inner Focus on cooldown: hidden")
W.cd[14751] = SECRET
check(byId.innerFocus("target") == nil, "secret cooldown: hidden")

---------------------------------------------------------------------------
-- Final review fixes
---------------------------------------------------------------------------
-- Helpful cast while the target GUID is secret, or while a hostile mob is targeted (heal through a party frame or
-- mouseover): record nothing, never on yourself.
reset()
W.known[17], W.known[139] = true, true
W.aurasHidden = true
UNIT = { attack = false, assist = true, player = true }
GUIDS = { target = SECRET, player = "ME" }
cast(17)
cast(139)
check(next(mod.Tracked()) == nil, "secret target GUID: heals recorded on nobody")
UNIT = { attack = true, assist = false, player = false }
GUIDS = { target = "MOB", player = "ME" }
cast(17)
check(next(mod.Tracked()) == nil, "heal while a mob is targeted: recorded on nobody")
UNIT = { attack = false, assist = true, player = true }
GUIDS = { target = "ME", player = "ME" }
check(byId.shield("target") == nil, "targeting yourself afterwards: no false Weakened Soul")

-- Another priest's aura first in the list must not hide yours.
reset()
W.known[589] = true
W.debuffs = { { name = "Shadow Word: Pain", duration = 18, expires = NOW + 5, source = "party1" },
              { name = "Shadow Word: Pain", duration = 18, expires = NOW + 14, source = "player" } }
local s9, _, t9 = byId.swp("target")
check(s9 == "ok" and t9 == "14", "your SW:P found behind another priest's")

-- Readable auras correct the tracked shield: a broken shield is not reported as on once auras are hidden.
reset()
UNIT = { attack = false, assist = true, player = true }
W.known[17] = true
cast(17)
NOW = NOW + 16
W.debuffs, W.targetBuffs = {}, {}
check(byId.shield("target") == nil, "shield broke and Weakened Soul is over: hidden")
W.aurasHidden = true
check(byId.shield("target") == nil, "combat starts: the broken shield is not tracked as on")

-- Inner Focus is not ready while its buff is up (the cooldown starts when the buff is used).
reset()
W.known[14751] = true
W.buffs = { { name = "Inner Focus" } }
check(byId.innerFocus("target") == nil, "Inner Focus buff active: not ready")

if fails > 0 then print(fails .. " FAILED") os.exit(1) end
print("ALL PASS (priest)")
