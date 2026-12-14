-- Bajt's Fight Assist: Priest module.
-- Works for every talent spec: indicators declare their trees (specs) and whether they are for hostile or friendly
-- targets (targets); Core hides the ones that do not fit. During combat the client hides auras from addons, so damage
-- over time, Renew, Shield and Weakened Soul are tracked from your own casts per target, and the real aura corrects the
-- tracking whenever it can be read (the Hunter module's pattern). See docs/plan-priest-module.md.
local BFA = _G.BajtFightAssist

local function Log(text) BFA:Log("Priest", text) end
local last = {}
-- Log raw values only when they change, so the log shows what the client really returned.
local function LogChange(key, text)
    if last[key] ~= text then
        last[key] = text
        Log(key .. " raw: " .. text)
    end
end

---------------------------------------------------------------------------
-- API helpers (Classic and newer clients)
---------------------------------------------------------------------------
local function IsSecret(v) return v ~= nil and issecretvalue and issecretvalue(v) or false end

-- A secret value is unknown to us.
local function Readable(v)
    if IsSecret(v) then return nil end
    return v
end

-- Calls fn; returns ok, results. Not ok when the call raised an error (for example secret aura data).
local function Try(fn, ...)
    local r = { pcall(fn, ...) }
    if not r[1] then return false end
    for i = 2, #r do r[i] = Readable(r[i]) end
    return true, unpack(r, 2)
end

local function Known(id)
    return (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id)) or false
end

-- Any of the ids learned (rank lists: any rank counts).
local function KnowsAny(ids)
    for _, id in ipairs(ids) do
        if Known(id) then return id end
    end
end

local function SpellNameIcon(id)
    if C_Spell and C_Spell.GetSpellInfo then
        local i = C_Spell.GetSpellInfo(id)
        if i then return i.name, i.iconID end
        return nil
    end
    if GetSpellInfo then
        local name, _, icon = GetSpellInfo(id)
        return name, icon
    end
end

-- Returns name, icon, charges, duration, expirationTime, source of aura number index, or nil at the end of the list.
local function RawAura(unit, index, filter)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local a = C_UnitAuras.GetAuraDataByIndex(unit, index, filter)
        if not a then return nil end
        return a.name, a.icon, a.applications, a.duration, a.expirationTime, a.sourceUnit
    end
    local fn = (filter == "HARMFUL") and UnitDebuff or UnitBuff
    local name, icon, count, _, duration, expirationTime, source = fn(unit, index)
    return name, icon, count, duration, expirationTime, source
end

-- Returns readable, name, icon, charges, duration, expirationTime, source. readable is false when the client hides the
-- auras (combat restrictions): then nothing is known. name is nil when no wanted aura is there.
local function FindAura(unit, filter, wanted)
    for i = 1, 40 do
        local ok, name, icon, charges, duration, expirationTime, source = Try(RawAura, unit, i, filter)
        if not ok then return false end
        if name == nil then
            -- end of the list, or a secret name: only the end of the list proves the aura is absent
            local ok2, probe = pcall(RawAura, unit, i, filter)
            if ok2 and probe == nil then return true end
            return false
        end
        if wanted(name) then return true, name, icon, charges, duration, expirationTime, source end
    end
    return true
end

---------------------------------------------------------------------------
-- Trainers
---------------------------------------------------------------------------
-- Priest trainers for the trainer finder, capital cities first per faction. Source: classic (1.12) trainer data recalled
-- from memory, positions approximate (0..1 map coordinates, modern uiMapIDs). None is confirmed: an entry is confirmed
-- and corrected when the player opens that trainer (BajtFightAssistDB.trainers.PRIEST). Maps the client does not know
-- are skipped and logged.
local TRAINERS = {
    -- Alliance
    { npc = 376, name = "High Priestess Laurena", faction = "Alliance", mapID = 1453, x = 0.386, y = 0.260 },  -- Stormwind, Cathedral of Light
    { npc = 11397, name = "Nara Meideros", faction = "Alliance", mapID = 1453, x = 0.384, y = 0.264 },
    { npc = 5142, name = "Braenna Flintcrag", faction = "Alliance", mapID = 1455, x = 0.250, y = 0.100 },       -- Ironforge, Mystic Ward
    { npc = 5143, name = "Toldren Deepiron", faction = "Alliance", mapID = 1455, x = 0.246, y = 0.090 },
    { npc = 5144, name = "Theodrus Frostbeard", faction = "Alliance", mapID = 1455, x = 0.246, y = 0.084 },
    { npc = 4090, name = "Jandria", faction = "Alliance", mapID = 1457, x = 0.390, y = 0.810 },                 -- Darnassus, Temple of the Moon
    { npc = 4091, name = "Lariia", faction = "Alliance", mapID = 1457, x = 0.396, y = 0.814 },
    { npc = 375, name = "Priestess Anetta", faction = "Alliance", mapID = 1429, x = 0.498, y = 0.396 },        -- Northshire
    { npc = 377, name = "Priestess Josetta", faction = "Alliance", mapID = 1429, x = 0.432, y = 0.656 },       -- Goldshire
    { npc = 837, name = "Branstock Khalder", faction = "Alliance", mapID = 1426, x = 0.286, y = 0.664 },       -- Coldridge Valley
    { npc = 1226, name = "Maxan Anvol", faction = "Alliance", mapID = 1426, x = 0.472, y = 0.524 },            -- Kharanos
    { npc = 3595, name = "Shanda", faction = "Alliance", mapID = 1438, x = 0.592, y = 0.404 },                 -- Shadowglen
    { npc = 3600, name = "Laurna Morninglight", faction = "Alliance", mapID = 1438, x = 0.556, y = 0.568 },    -- Dolanaar
    -- Horde
    { npc = 6018, name = "Ur'kyo", faction = "Horde", mapID = 1454, x = 0.356, y = 0.878 },                    -- Orgrimmar, Valley of Spirits
    { npc = 4606, name = "Aelthalyste", faction = "Horde", mapID = 1458, x = 0.490, y = 0.186 },               -- Undercity, War Quarter
    { npc = 4607, name = "Father Lankester", faction = "Horde", mapID = 1458, x = 0.490, y = 0.180 },
    { npc = 4608, name = "Father Lazarus", faction = "Horde", mapID = 1458, x = 0.494, y = 0.174 },
    { npc = 3707, name = "Ken'jai", faction = "Horde", mapID = 1411, x = 0.422, y = 0.684 },                   -- Valley of Trials
    { npc = 3706, name = "Tai'jin", faction = "Horde", mapID = 1411, x = 0.544, y = 0.422 },                   -- Razor Hill
    { npc = 2123, name = "Dark Cleric Duesten", faction = "Horde", mapID = 1420, x = 0.310, y = 0.660 },       -- Deathknell
    { npc = 2129, name = "Dark Cleric Beryl", faction = "Horde", mapID = 1420, x = 0.616, y = 0.526 },         -- Brill
}

---------------------------------------------------------------------------
-- Events and tracking state (filled by the indicator sections below)
---------------------------------------------------------------------------
local function ResetTracking() end
local function OnEvent() end

BFA:RegisterModule("Priest", {
    OnEvent = function(...) return OnEvent(...) end, -- exposed for the offline tests
    ResetTracking = function() return ResetTracking() end,
    apiVersion = 1,
    -- Talent trees by tab index; signature spells decide the spec when the talent functions are missing.
    specNames = { "Discipline", "Holy", "Shadow" },
    specSpells = { [1] = { 10060, 14751 }, [2] = { 20711, 724 }, [3] = { 15473, 15286 } },
    training = { class = "PRIEST", trainers = TRAINERS },
    -- Tracked durations in seconds while auras are hidden; the real aura corrects them whenever it can be read.
    defaults = { swpDuration = 18, veDuration = 60, renewDuration = 15, shieldDuration = 30, weakenedDuration = 15 },
    -- Spell probes for range. primary = the attack the state is judged against (first known wins). All 30 yd, no
    -- minimum range, so the badge never says MELEE for a Priest.
    ranged = {
        { id = 585, primary = true, fmin = 0, fmax = 30 },  -- Smite
        { id = 8092, primary = true, fmin = 0, fmax = 30 }, -- Mind Blast
        { id = 589, primary = true, fmin = 0, fmax = 30 },  -- Shadow Word: Pain
        { id = 5019, primary = true, fmin = 0, fmax = 30 }, -- Shoot (wand)
        { id = 15407, fmin = 0, fmax = 20 },                -- Mind Flay
    },
    -- Exploration probes: logged as x:<spell> in every range sample, never used for the state.
    explore = {
        { id = 14914 }, -- Holy Fire
        { id = 8129 },  -- Mana Burn
        { id = 453 },   -- Mind Soothe
        { id = 9484 },  -- Shackle Undead
    },
    indicators = {},
})
