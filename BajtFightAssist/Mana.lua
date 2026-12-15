-- Bajt's Fight Assist: mana economy for caster modules. A module that declares
--   mana = { spells = { [tab] = rank ids, default = rank ids }, wand = true }
-- gets two Core indicators: casts left with the current mana, and a finish hint (WAND or MELEE) when the mob is
-- nearly dead or your mana is low. Plus a LOW MANA floating text, once per fight. See docs/plan-mana-economy.md.
local ADDON, BFA = ...

local M = {}
BFA.Mana = M

local MANA = 0
local MANA_ICON = "Interface\\Icons\\INV_Potion_76"
local MELEE_ICON = "Interface\\Icons\\INV_Sword_04"
local ATTACK = 6603
local RANGED_SLOT = 18
local lastSpell -- last spell you cast that costs mana
local lastTab   -- talent tree when lastSpell was cast
local warned    -- LOW MANA shown in this fight

local function IsSecret(v) return v ~= nil and issecretvalue and issecretvalue(v) or false end
local function Num(v) if type(v) == "number" and not IsSecret(v) then return v end end

local function Known(id)
    return (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id)) or false
end

local function SpellName(id)
    local ok, name = pcall(function()
        if C_Spell and C_Spell.GetSpellInfo then
            local i = C_Spell.GetSpellInfo(id)
            return i and i.name
        end
        return GetSpellInfo and (GetSpellInfo(id))
    end)
    if ok and type(name) == "string" then return name end
end

local function SpellIcon(id)
    local ok, icon = pcall(function()
        if C_Spell and C_Spell.GetSpellInfo then
            local i = C_Spell.GetSpellInfo(id)
            return i and i.iconID
        end
        return GetSpellInfo and select(3, GetSpellInfo(id))
    end)
    if ok then return icon end
end

local function InCombat()
    local ok, v = pcall(UnitAffectingCombat, "player")
    return ok and not IsSecret(v) and v and true or false
end

-- Mana cost of a spell, nil when the client gives none, a secret one or 0.
function M.Cost(id)
    local ok, cost = pcall(function()
        local fn = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
        if not fn or not id then return nil end
        local list = fn(id)
        if type(list) ~= "table" then return nil end
        for _, e in ipairs(list) do
            if type(e) == "table" and (e.type == MANA or e.name == "MANA") then return Num(e.cost) end
        end
    end)
    if ok and cost and cost > 0 then return cost end
end

-- Mana in percent (rounded), current, max. nil when hidden or there is no mana pool.
function M.Percent()
    local ok, cur, max = pcall(function() return UnitPower("player", MANA), UnitPowerMax("player", MANA) end)
    if not ok then return nil end
    cur, max = Num(cur), Num(max)
    if not cur or not max or max <= 0 then return nil end
    return math.floor(cur * 100 / max + 0.5), cur, max
end

-- Only casts in combat count (a buff before the pull is not what you fight with), and only for the talent tree
-- they were cast in.
function M.OnCast(spellID)
    if Num(spellID) and InCombat() and M.Cost(spellID) then
        lastSpell, lastTab = spellID, BFA.spec and BFA.spec.tab
    end
end

local function Highest(ids)
    local found
    for _, id in ipairs(ids or {}) do
        if Known(id) then found = id end
    end
    return found
end

-- The spell casts are counted in: the last one cast, else the module default of your spec, else the plain default.
function M.CountedSpell(manaDef)
    if lastSpell and lastTab == (BFA.spec and BFA.spec.tab) and Known(lastSpell) then return lastSpell end
    if not manaDef or not manaDef.spells then return nil end
    local tab = BFA.spec and BFA.spec.tab
    return (tab and Highest(manaDef.spells[tab])) or Highest(manaDef.spells.default)
end

local function SpellLabel(id)
    local name = SpellName(id) or ("spell " .. id)
    local ok, sub = pcall(function() return GetSpellSubtext and GetSpellSubtext(id) end)
    if ok and type(sub) == "string" and sub ~= "" then name = name .. " (" .. sub .. ")" end
    return name
end

function M.ManaUpdate(manaDef)
    local pct, cur = M.Percent()
    if not pct then return nil end
    if pct >= 100 and not InCombat() then return nil end
    local spell = M.CountedSpell(manaDef)
    local cost = spell and M.Cost(spell)
    if not cost then
        local state = pct < 15 and "bad" or (pct < 30 and "warn" or "ok")
        return state, MANA_ICON, pct .. "%", string.format("Mana: %d %%", pct)
    end
    local casts = math.floor(cur / cost)
    local state = (casts == 0 or pct < 15) and "bad" or ((casts < 3 or pct < 30) and "warn" or "ok")
    local text = casts > 99 and "99+" or tostring(casts)
    return state, MANA_ICON, text, string.format("Mana %d %%: %d casts of %s", pct, casts, SpellLabel(spell))
end

-- Wand in the ranged slot: its icon, else nil.
local function WandIcon()
    local ok, icon = pcall(function()
        local item = GetInventoryItemID and GetInventoryItemID("player", RANGED_SLOT)
        if not item or not GetItemInfoInstant then return nil end
        local _, _, _, _, tex, classID, subID = GetItemInfoInstant(item)
        if classID == 2 and subID == 19 then
            return (GetInventoryItemTexture and GetInventoryItemTexture("player", RANGED_SLOT)) or tex
        end
    end)
    if ok then return icon end
end

-- Target health in percent; nil when hidden or unknown.
local function TargetPercent(unit)
    local ok, h, max = pcall(function() return UnitHealth(unit), UnitHealthMax(unit) end)
    if not ok then return nil end
    h, max = Num(h), Num(max)
    if not h or not max or max <= 0 then return nil end
    return h * 100 / max
end

function M.FinishUpdate(manaDef, unit)
    local okP, isPlayer = pcall(UnitIsPlayer, unit)
    if not okP or IsSecret(isPlayer) or isPlayer then return nil end
    local db = BFA.db
    local hp = TargetPercent(unit)
    local mana = M.Percent()
    local lowTarget = hp and hp < (db.finishPct or 20)
    local lowMana = mana and mana < (db.lowManaPct or 20)
    if not lowTarget and not lowMana then return nil end
    local wand = manaDef and manaDef.wand and WandIcon()
    local text, icon, how
    if wand then
        text, icon, how = "WAND", wand, "your wand"
    else
        text, icon, how = "MELEE", SpellIcon(ATTACK) or MELEE_ICON, "melee"
    end
    local tip
    if lowTarget then
        tip = string.format("Target at %d %%: finish it with %s, save mana", math.floor(hp + 0.5), how)
    else
        tip = string.format("Mana at %d %%: use %s", mana, how)
    end
    return "ok", icon, text, tip
end

-- Core's indicators for a module with a mana table. Ids the module already defines are left to the module.
function M.Indicators(def)
    local manaDef = def.mana
    if type(manaDef) ~= "table" then return {} end
    local own = {}
    for _, ind in ipairs(def.indicators or {}) do own[ind.id] = true end
    local list = {
        { id = "mana", title = "Mana and casts left", order = 16, targets = "any", onPlate = true,
          Update = function() return M.ManaUpdate(manaDef) end },
        { id = "finish", title = "Finish with wand or melee", order = 18,
          Update = function(unit) return M.FinishUpdate(manaDef, unit) end },
    }
    local out = {}
    for _, ind in ipairs(list) do
        if own[ind.id] then
            BFA:Log("Core", string.format("module %s has its own %s indicator", def.name or "?", ind.id))
        else
            out[#out + 1] = ind
        end
    end
    return out
end

-- A loaded module declares mana.
function M.HasModule()
    for _, def in pairs(BFA.modules or {}) do
        if type(def) == "table" and type(def.mana) == "table" then return true end
    end
    return false
end

-- LOW MANA floating text: in combat, once per fight, when mana is strictly below the set percent.
function M.CheckLow()
    local db = BFA.db
    if not db or not db.enabled or not db.lowManaFloat or warned then return false end
    if not M.HasModule() or not InCombat() then return false end
    local pct = M.Percent()
    if not pct or pct >= (db.lowManaPct or 20) then return false end
    local shown = BFA.UI and BFA.UI.FloatText and BFA.UI.FloatText("LOW MANA", BFA.COLORS.warn, 2) == true
    if shown then
        warned = true
        BFA:Log("Mana", "LOW MANA at " .. pct .. " %")
    end
    return shown and true or false
end

function M.OnEvent(event, unit, _, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit == "player" then M.OnCast(spellID) end
    elseif event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" then
        if unit == "player" then M.CheckLow() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        M.CheckLow()
    elseif event == "PLAYER_REGEN_ENABLED" then
        warned = nil
    end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do pcall(ev.RegisterEvent, ev, e) end
-- Unit events for the player only where the client allows it; events the client does not know are skipped.
for _, e in ipairs({ "UNIT_SPELLCAST_SUCCEEDED", "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT" }) do
    if not (ev.RegisterUnitEvent and pcall(ev.RegisterUnitEvent, ev, e, "player")) then pcall(ev.RegisterEvent, ev, e) end
end
ev:SetScript("OnEvent", function(_, event, ...)
    local ok, err = pcall(M.OnEvent, event, ...)
    if not ok then BFA:Log("Mana", "event error: " .. tostring(err)) end
end)

-- Test hook.
function M.Reset()
    lastSpell, lastTab, warned = nil, nil, nil
end
