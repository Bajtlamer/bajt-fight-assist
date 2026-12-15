-- Bajt's Fight Assist: spec detection. The leading talent tree from the points spent, for any class.
-- Indicators may declare specs = { tab, ... }; they are hidden while another tree leads. Tab indices decide everything
-- (tab names are localized). See docs/plan-priest-module.md.
local ADDON, BFA = ...
local S = {}
BFA.Spec = S

local MIN_POINTS = 5
local loggedRaw = false
local lastSig

local function Log(text) BFA:Log("Spec", text) end

-- Points per tab and the client's tab names, or nil when the talent functions are missing or fail.
-- Classic returns name, icon, pointsSpent, background; newer clients id, name, description, icon, pointsSpent, ...
function S.ReadPoints()
    if type(GetNumTalentTabs) ~= "function" or type(GetTalentTabInfo) ~= "function" then return nil end
    local okN, n = pcall(GetNumTalentTabs)
    if not okN or type(n) ~= "number" or n < 1 then return nil end
    local points, names = {}, {}
    for tab = 1, n do
        local r = { pcall(GetTalentTabInfo, tab) }
        if not r[1] then return nil end
        if not loggedRaw and tab == 1 then
            loggedRaw = true
            local raw = {}
            for i = 2, math.min(#r, 8) do raw[#raw + 1] = tostring(r[i]) end
            Log("raw GetTalentTabInfo(1): " .. table.concat(raw, " | "))
        end
        if type(r[4]) == "number" then
            points[tab], names[tab] = r[4], r[2]
        elseif type(r[6]) == "number" then
            points[tab], names[tab] = r[6], r[3]
        else
            return nil
        end
    end
    return points, names
end

-- The tab with the most points, at least MIN_POINTS and strictly more than every other tab; otherwise nil.
function S.Leading(points)
    if not points then return nil end
    local best, bestPoints, tie = nil, -1, false
    for tab, p in ipairs(points) do
        if p > bestPoints then
            best, bestPoints, tie = tab, p, false
        elseif p == bestPoints then
            tie = true
        end
    end
    if tie or bestPoints < MIN_POINTS then return nil end
    return best
end

local function Known(id)
    return (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id)) or false
end

-- The first tab (ascending) with a known signature spell.
function S.FromSpells(specSpells)
    if not specSpells then return nil end
    local tabs = {}
    for tab in pairs(specSpells) do tabs[#tabs + 1] = tab end
    table.sort(tabs)
    for _, tab in ipairs(tabs) do
        for _, id in ipairs(specSpells[tab]) do
            if Known(id) then return tab end
        end
    end
end

function S.CharKey()
    return tostring(GetRealmName and GetRealmName() or "?") .. "-" .. tostring(UnitName("player"))
end

function S.SetOverride(tab)
    BFA.db.specOverride = BFA.db.specOverride or {}
    BFA.db.specOverride[S.CharKey()] = tab
end

-- The class module that carries spec data (the first registered one with specSpells or specNames).
local function SpecModule()
    for _, name in ipairs(BFA.moduleOrder) do
        local m = BFA.modules[name]
        if m and (m.specSpells or m.specNames) then return m end
    end
end

function S.Refresh()
    local mod = SpecModule()
    local points, names = S.ReadPoints()
    local override = BFA.db.specOverride and BFA.db.specOverride[S.CharKey()]
    local tab, source
    if override then
        tab, source = override, "override"
    elseif points then
        tab, source = S.Leading(points), "talents"
    else
        tab = mod and S.FromSpells(mod.specSpells)
        source = tab and "spells" or "none"
    end
    local name = tab and ((mod and mod.specNames and mod.specNames[tab]) or (names and names[tab])) or nil
    BFA.spec = { tab = tab, name = name, points = points, source = source }
    local sig = string.format("%s %s source=%s", tostring(name or "none"),
        points and table.concat(points, "/") or "-", source)
    if sig ~= lastSig then
        lastSig = sig
        Log("SPEC " .. sig)
    end
    return BFA.spec
end

-- "1 Discipline|2 Holy|3 Shadow" for help texts (module names first, then the client's tab names).
function S.TabList()
    local mod = SpecModule()
    local _, names = S.ReadPoints()
    local n = math.max(names and #names or 0, mod and mod.specNames and #mod.specNames or 0, 3)
    local out = {}
    for tab = 1, n do
        local name = (mod and mod.specNames and mod.specNames[tab]) or (names and names[tab])
        out[#out + 1] = name and (tab .. " " .. name) or tostring(tab)
    end
    return table.concat(out, "|")
end

function S.Matches(specs)
    local spec = BFA.spec
    if specs == nil or spec == nil or spec.tab == nil then return true end
    for _, tab in ipairs(specs) do
        if tab == spec.tab then return true end
    end
    return false
end

function S.Describe()
    local spec = BFA.spec
    if not spec then return "unknown (not read yet)" end
    local pts = spec.points and table.concat(spec.points, "/")
    if spec.tab then
        local label = spec.name or ("tree " .. spec.tab)
        if spec.source == "spells" then return label .. " (signature spells)" end
        return string.format("%s (%s%s)", label, pts and (pts .. ", ") or "", spec.source)
    end
    if pts then return "none yet (" .. pts .. ")" end
    return "unknown (no talent data)"
end

---------------------------------------------------------------------------
-- Events: recompute when talents change, never during combat (marked dirty, done when the fight ends).
---------------------------------------------------------------------------
local dirty = false

function S.OnEvent(event)
    if not BFA.db then return end
    if event == "PLAYER_REGEN_ENABLED" then
        if dirty then
            dirty = false
            S.Refresh()
        end
        return
    end
    if InCombatLockdown and InCombatLockdown() then
        dirty = true
        return
    end
    S.Refresh()
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "SPELLS_CHANGED", "PLAYER_REGEN_ENABLED" }) do
    pcall(ev.RegisterEvent, ev, e) -- events this client does not know are skipped
end
ev:SetScript("OnEvent", function(_, event)
    local ok, err = pcall(S.OnEvent, event)
    if not ok then Log("event error: " .. tostring(err)) end
end)

-- Runs after Loader's hook (Spec.lua follows Loader.lua in the TOC), so the class module's spec data is registered.
BFA:OnLogin(function() S.Refresh() end)
