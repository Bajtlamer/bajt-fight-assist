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
        if wanted(name, source) then return true, name, icon, charges, duration, expirationTime, source end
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
-- Spells (any learned rank counts; casts and auras are matched by name, which all ranks share)
---------------------------------------------------------------------------
local SWP = { 589, 594, 970, 992, 2767, 10892, 10893, 10894, 25367, 25368 }
local VE = { 15286 }
local RENEW = { 139, 6074, 6075, 6076, 6077, 6078, 10927, 10928, 10929, 25315, 25221, 25222 }
local SHIELD = { 17, 592, 600, 3747, 6065, 6066, 10898, 10899, 10900, 10901, 25217, 25218 }
local WEAKENED_SOUL = 6788
local INNER_FIRE = { 588, 7128, 602, 1006, 10951, 10952, 25431 }
local FORTITUDE = { 1243, 1244, 1245, 2791, 10937, 10938, 25389 }
local PRAYER_OF_FORTITUDE = { 21562, 21564, 25392 }
local SHADOWFORM = 15473
local MIND_BLAST = { 8092, 8102, 8103, 8104, 8105, 8106, 10945, 10946, 10947, 25372, 25375 }
local PSYCHIC_SCREAM = { 8122, 8124, 10888, 10890 }
local INNER_FOCUS = { 14751 }
local FLASH_HEAL = { 2061, 9472, 9473, 9474, 10915, 10916, 10917, 25233, 25235 }
local SMITE = { 585, 591, 598, 984, 1004, 6060, 10933, 10934, 25363, 25364 }
local GCD = 1.5

local function Db() return BFA.modules.Priest.db end

---------------------------------------------------------------------------
-- Tracking from your own casts. tracked[guid][spell name] = { at, expires, absent, src = "cast"|"seen"|"expired" }
---------------------------------------------------------------------------
local tracked = {}

local function ReadGuid(unit)
    local ok, g = Try(UnitGUID, unit)
    return ok and g or nil
end

local function Prune(now)
    local n = 0
    for _ in pairs(tracked) do n = n + 1 end
    if n < 60 then return end
    for guid, spells in pairs(tracked) do
        local live = false
        for _, t in pairs(spells) do
            if t.expires and now <= t.expires + 60 then live = true end
        end
        if not live then tracked[guid] = nil end
    end
end

local function Record(guid, name, duration, now)
    Prune(now)
    tracked[guid] = tracked[guid] or {}
    tracked[guid][name] = { at = now, expires = now + duration, src = "cast" }
end

-- Harmful spells are recorded on the attackable target, helpful ones on the friendly target. Anything else (a heal
-- through a party frame or mouseover while a mob is targeted, an unreadable GUID) records nothing: where it went is a guess.
local CAST_RULES -- name -> { helpful = bool, durationKey = string }, built lazily (spell names need the client)

local function Rules()
    if CAST_RULES then return CAST_RULES end
    CAST_RULES = {}
    local function add(ids, helpful, durationKey)
        local name = SpellNameIcon(ids[1])
        if name then CAST_RULES[name] = { helpful = helpful, durationKey = durationKey } end
    end
    add(SWP, false, "swpDuration")
    add(VE, false, "veDuration")
    add(RENEW, true, "renewDuration")
    add(SHIELD, true, "shieldDuration")
    return CAST_RULES
end

-- Your own buffs while auras are hidden: true (on), false (seen missing), nil (unknown). Death and loading screens
-- remove buffs, so they reset to unknown.
local selfTracked = {}

local function OnSelfCast(name)
    if name == SpellNameIcon(INNER_FIRE[1]) then
        selfTracked.innerFire = true
    elseif name == SpellNameIcon(FORTITUDE[1]) or name == SpellNameIcon(PRAYER_OF_FORTITUDE[1]) then
        local okA, assist = Try(UnitCanAssist, "player", "target")
        local okS, isSelf = Try(UnitIsUnit or function() return false end, "target", "player")
        if not (okA and assist) or (okS and isSelf) then selfTracked.fortitude = true end
    end
end

local function OnCast(spellID)
    if IsSecret(spellID) or type(spellID) ~= "number" then return end
    local name = SpellNameIcon(spellID)
    if name then OnSelfCast(name) end
    local rule = name and Rules()[name]
    if not rule then return end
    local guid
    if rule.helpful then
        local okA, assist = Try(UnitCanAssist, "player", "target")
        if okA and assist == true then guid = ReadGuid("target") end
    else
        local okA, attack = Try(UnitCanAttack, "player", "target")
        if okA and attack == true then guid = ReadGuid("target") end
    end
    Log(string.format("cast %s spell=%s guid=%s", name, tostring(spellID), tostring(guid)))
    if not guid then return end -- unknown target: record nothing rather than a guess
    local now, db = GetTime(), Db()
    Record(guid, name, db[rule.durationKey], now)
    if name == SpellNameIcon(SHIELD[1]) then
        local ws = SpellNameIcon(WEAKENED_SOUL)
        if ws then Record(guid, ws, db.weakenedDuration, now) end
    end
end

local function Own(source)
    return source == nil or source == "player"
end

-- Time left: seconds under a minute ("13"), else "m:ss", when the client gives a duration (Classic often reports
-- none for other units).
local function TimeLeft(duration, expires)
    local ok, text = pcall(function()
        if duration and duration > 0 and expires and expires > 0 then
            local left = math.max(0, math.floor(expires - GetTime() + 0.5))
            if left < 60 then return tostring(left) end
            return string.format("%d:%02d", math.floor(left / 60), left % 60)
        end
    end)
    return ok and text or nil
end

-- Colour by the share of the duration left (seconds as shown, rounded): green, yellow under a third (get ready),
-- orange under 15 % (recast now). SW:P 18 s: yellow under 6 s, orange under 3 s. Unknown time stays green.
local function ExpiryState(duration, expires)
    local ok, state = pcall(function()
        if not (duration and duration > 0 and expires and expires > 0) then return "ok" end
        local left = math.floor(expires - GetTime() + 0.5)
        if left * 100 < duration * 15 then return "warn" end
        if left * 3 < duration then return "yellow" end
        return "ok"
    end)
    return ok and state or "ok"
end

-- Shared logic for an aura you keep up on the target (SW:P, Vampiric Embrace, Renew).
-- Readable auras are the truth and correct the tracking; hidden auras fall back to what was cast or seen on this GUID.
local function TrackedAura(unit, ids, filter, durationKey)
    if not KnowsAny(ids) then return nil end
    local spellName, spellIcon = SpellNameIcon(ids[1])
    if not spellName then return nil end
    local now = GetTime()
    local guid = ReadGuid(unit)
    -- Only your own aura counts: another priest's may come first in the list.
    local readable, name, icon, _, duration, expires = FindAura(unit, filter, function(n, src) return n == spellName and Own(src) end)
    if readable then
        local spells = guid and tracked[guid]
        local t = spells and spells[spellName]
        if name then
            -- The real duration (talents such as Improved Shadow Word: Pain) is what the next casts count down from.
            local okD, d = pcall(function() return (duration and duration > 0) and math.floor(duration + 0.5) or nil end)
            if okD and d and Db()[durationKey] ~= d then
                Log(string.format("%s duration learned: %d s (was %s)", spellName, d, tostring(Db()[durationKey])))
                Db()[durationKey] = d
            end
            if guid then
                tracked[guid] = spells or {}
                local okE, e = pcall(function() return (expires and expires > 0) and expires or nil end)
                tracked[guid][spellName] = { at = (t and t.at) or now, expires = (okE and e) or (now + Db()[durationKey]), src = "seen" }
            end
            return ExpiryState(duration, expires), icon or spellIcon, TimeLeft(duration, expires),
                spellName .. " is on the target"
        end
        if guid then
            if t and t.src == "cast" and not t.absent and now - t.at > 2 then
                Log(string.format("%s gone %.0f s after the cast (tracked duration %s s)", spellName, now - t.at,
                    tostring(Db()[durationKey])))
            end
            if t and t.src == "cast" and now - t.at <= 2 then -- right after a cast the aura may not show yet
                return "ok", spellIcon, TimeLeft(Db()[durationKey], t.expires), spellName .. " was just cast on the target"
            end
            tracked[guid] = spells or {}
            tracked[guid][spellName] = { at = now, absent = true, src = "seen" }
        end
        return "warn", spellIcon, nil, spellName .. " is not on the target", true
    end
    -- Auras are hidden (combat): what was cast or seen for this very target.
    local t = guid and tracked[guid] and tracked[guid][spellName]
    if not t then return nil end
    if not t.absent and t.expires and now >= t.expires then
        t.absent, t.src = true, "expired"
    end
    LogChange(spellName, "tracked absent=" .. tostring(t.absent or false) .. " src=" .. t.src)
    if t.absent then return "warn", spellIcon, nil, spellName .. " is not on the target (tracked)", true end
    return ExpiryState(Db()[durationKey], t.expires), spellIcon, TimeLeft(t.expires and 1, t.expires), spellName .. " (tracked from your cast)"
end

local function SwpUpdate(unit) return TrackedAura(unit, SWP, "HARMFUL", "swpDuration") end
local function VeUpdate(unit) return TrackedAura(unit, VE, "HARMFUL", "veDuration") end

-- Friendly indicators check the unit themselves: an older Core without target kinds runs them on hostile targets too.
local function Assistable(unit)
    local ok, assist = Try(UnitCanAssist, "player", unit)
    return ok and assist or false
end

local function RenewUpdate(unit)
    if not Assistable(unit) then return nil end
    return TrackedAura(unit, RENEW, "HELPFUL", "renewDuration")
end

-- Seconds left of a tracked or seen aura, nil when it is over or unknown.
local function SecondsLeft(expires)
    local ok, left = pcall(function()
        if expires and expires > 0 then return expires - GetTime() end
    end)
    if ok and left and left > 0 then return left end
end

-- Weakened Soul on the friend: you cannot shield them (bad, seconds left). Shield on them: ok. Neither: hidden.
local function ShieldUpdate(unit)
    if not Assistable(unit) or not KnowsAny(SHIELD) then return nil end
    local shieldName, shieldIcon = SpellNameIcon(SHIELD[1])
    local wsName = SpellNameIcon(WEAKENED_SOUL)
    if not shieldName then return nil end
    local readableWs, ws, _, _, _, wsExpires = FindAura(unit, "HARMFUL", function(n) return n == wsName end)
    local readableSh, sh, _, _, _, shExpires = FindAura(unit, "HELPFUL", function(n) return n == shieldName end)
    local guid = ReadGuid(unit)
    if readableWs and readableSh then
        -- The real auras correct the tracking (a shield can break early).
        if guid then
            local now = GetTime()
            tracked[guid] = tracked[guid] or {}
            local function correct(name, found, expires)
                if not name then return end
                local t = tracked[guid][name]
                if found then
                    local okE, e = pcall(function() return (expires and expires > 0) and expires or nil end)
                    tracked[guid][name] = { at = (t and t.at) or now, expires = (okE and e) or (t and t.expires) or now, src = "seen" }
                elseif not (t and t.src == "cast" and now - t.at <= 2) then -- right after a cast the aura may not show yet
                    tracked[guid][name] = { at = now, absent = true, src = "seen" }
                end
            end
            correct(wsName, ws, wsExpires)
            correct(shieldName, sh, shExpires)
        end
        if ws then
            local left = SecondsLeft(wsExpires)
            return "bad", shieldIcon, left and tostring(math.floor(left + 0.5)) or nil, "Weakened Soul: cannot shield yet"
        end
        if sh then return "ok", shieldIcon, nil, shieldName .. " is on the target" end
        return nil
    end
    local spells = guid and tracked[guid]
    if not spells then return nil end
    local wsT, shT = wsName and spells[wsName], spells[shieldName]
    local wsLeft = wsT and not wsT.absent and SecondsLeft(wsT.expires)
    if wsLeft then
        return "bad", shieldIcon, tostring(math.floor(wsLeft + 0.5)), "Weakened Soul: cannot shield yet (tracked)"
    end
    if shT and not shT.absent and SecondsLeft(shT.expires) then
        return "ok", shieldIcon, nil, shieldName .. " (tracked from your cast)"
    end
    return nil
end

---------------------------------------------------------------------------
-- Your own buffs
---------------------------------------------------------------------------
local function NameSet(...)
    local set = {}
    for _, ids in ipairs({ ... }) do
        local n = SpellNameIcon(ids[1])
        if n then set[n] = true end
    end
    return set
end

-- Inner Fire on you: ok with charges; missing: warn. While auras are hidden the last seen or cast state, labelled
-- tracked and without a charge count (charges are used up in combat, an old count would be false).
local function InnerFireUpdate()
    if not KnowsAny(INNER_FIRE) then return nil end
    local fireName, fireIcon = SpellNameIcon(INNER_FIRE[1])
    if not fireName then return nil end
    local readable, name, icon, charges = FindAura("player", "HELPFUL", function(n) return n == fireName end)
    if readable then
        selfTracked.innerFire = name and true or false
        if not name then return "warn", fireIcon, "!", "Inner Fire is not on you", true end
        local text = (type(charges) == "number" and charges > 0) and tostring(charges) or nil
        return "ok", icon or fireIcon, text, text and ("Inner Fire: " .. text .. " charges") or "Inner Fire is on you"
    end
    if selfTracked.innerFire == true then return "ok", fireIcon, nil, "Inner Fire (tracked)" end
    if selfTracked.innerFire == false then return "warn", fireIcon, "!", "Inner Fire is not on you (tracked)", true end
    return nil
end

-- Fortitude on you (either spell): only its absence is shown.
local function FortitudeUpdate()
    if not KnowsAny(FORTITUDE) then return nil end
    local _, fortIcon = SpellNameIcon(FORTITUDE[1])
    local names = NameSet(FORTITUDE, PRAYER_OF_FORTITUDE)
    local readable, name = FindAura("player", "HELPFUL", function(n) return names[n] end)
    if readable then
        selfTracked.fortitude = name and true or false
        if name then return nil end
        return "warn", fortIcon, "!", "Power Word: Fortitude is not on you", true
    end
    if selfTracked.fortitude == false then return "warn", fortIcon, "!", "Power Word: Fortitude is not on you (tracked)", true end
    return nil
end

-- Shadowform from the form index, which the client does not hide during combat. On: hidden; off: warn.
local function ShadowformUpdate()
    if not Known(SHADOWFORM) then return nil end
    local ok, form = Try(GetShapeshiftForm or function() return nil end)
    if not ok or type(form) ~= "number" then return nil end
    if form > 0 then return nil end
    local _, icon = SpellNameIcon(SHADOWFORM)
    return "warn", icon, "!", "Shadowform is off", true
end

-- Fortitude missing on the friendly target, out of combat only (auras are hidden in combat).
local function FriendFortUpdate(unit)
    if not Assistable(unit) or not KnowsAny(FORTITUDE) then return nil end
    local okC, inCombat = Try(UnitAffectingCombat, "player")
    if not okC or inCombat then return nil end
    local _, fortIcon = SpellNameIcon(FORTITUDE[1])
    local names = NameSet(FORTITUDE, PRAYER_OF_FORTITUDE)
    local readable, name = FindAura(unit, "HELPFUL", function(n) return names[n] end)
    if not readable or name then return nil end
    return "warn", fortIcon, "!", "Power Word: Fortitude is not on the target", true
end

---------------------------------------------------------------------------
-- Readiness: shown only when it can be used now
---------------------------------------------------------------------------
-- true when off cooldown (the global cooldown counts as ready), false on cooldown, nil when unknown (secret or error).
local function Ready(id)
    local ok, start, duration = pcall(function()
        if C_Spell and C_Spell.GetSpellCooldown then
            local c = C_Spell.GetSpellCooldown(id)
            if c then return c.startTime, c.duration end
            return nil
        end
        return GetSpellCooldown(id)
    end)
    if not ok or IsSecret(start) or IsSecret(duration) or type(duration) ~= "number" then return nil end
    return duration <= GCD
end

local function Usable(id)
    local ok, usable, noPower
    if C_Spell and C_Spell.IsSpellUsable then
        ok, usable, noPower = pcall(C_Spell.IsSpellUsable, id)
    elseif IsUsableSpell then
        ok, usable, noPower = pcall(IsUsableSpell, id)
    else
        return nil
    end
    if not ok or IsSecret(usable) or IsSecret(noPower) then return nil end
    return usable and true or false
end

local function InRange(id, unit)
    local ok, r
    if C_Spell and C_Spell.IsSpellInRange then
        ok, r = pcall(C_Spell.IsSpellInRange, id, unit)
    elseif IsSpellInRange then
        ok, r = pcall(IsSpellInRange, (SpellNameIcon(id)), unit)
    else
        return nil
    end
    if not ok or IsSecret(r) then return nil end
    return r == true or r == 1
end

-- Mind Blast: learned, off cooldown, usable (mana) and the target in range.
local function MindBlastUpdate(unit)
    local id = KnowsAny(MIND_BLAST)
    if not id or not Ready(id) or not Usable(id) or not InRange(id, unit) then return nil end
    local _, icon = SpellNameIcon(id)
    return "ok", icon, nil, "Mind Blast ready"
end

-- Psychic Scream: off cooldown and the target close. The scream reaches 8 yd; the nearest distance the client can
-- check is about 10 yd (CheckInteractDistance index 3). The range engine cannot help: Priest probes have no minimum range.
local function ScreamUpdate(unit)
    local id = KnowsAny(PSYCHIC_SCREAM)
    if not id or not Ready(id) or type(CheckInteractDistance) ~= "function" then return nil end
    local ok, close = Try(CheckInteractDistance, unit, 3)
    if not ok or not close then return nil end
    local _, icon = SpellNameIcon(id)
    return "ok", icon, nil, "Psychic Scream ready, target within about 10 yd"
end

-- Its cooldown starts only when the buff is used, so while the buff is up the client reports no cooldown.
local function InnerFocusUpdate()
    local id = KnowsAny(INNER_FOCUS)
    if not id or not Ready(id) then return nil end
    local focusName = SpellNameIcon(id)
    local readable, active = FindAura("player", "HELPFUL", function(n) return n == focusName end)
    if not readable or active then return nil end
    local _, icon = SpellNameIcon(id)
    return "ok", icon, nil, "Inner Focus ready"
end

local function ResetTracking()
    tracked = {}
    selfTracked = {}
end

local function OnEvent(event, unit, castGUID, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        OnCast(spellID)
    elseif event == "PLAYER_DEAD" or event == "PLAYER_ENTERING_WORLD" then
        selfTracked = {} -- death and loading screens remove buffs
    end
end

local events = CreateFrame("Frame")
if events.RegisterUnitEvent then events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player") end
events:RegisterEvent("PLAYER_DEAD")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, unit, castGUID, spellID)
    local ok, err = pcall(OnEvent, event, unit, castGUID, spellID)
    if not ok then Log("event error: " .. tostring(err)) end
end)

BFA:RegisterModule("Priest", {
    OnEvent = function(...) return OnEvent(...) end, -- exposed for the offline tests
    ResetTracking = function() return ResetTracking() end,
    Tracked = function() return tracked end,
    apiVersion = 1,
    -- Talent trees by tab index; signature spells decide the spec when the talent functions are missing.
    specNames = { "Discipline", "Holy", "Shadow" },
    specSpells = { [1] = { 10060, 14751 }, [2] = { 20711, 724 }, [3] = { 15473, 15286 } },
    training = { class = "PRIEST", trainers = TRAINERS },
    -- The DoT indicators show the seconds left, so the game's own debuff icons on the nameplate are not needed.
    hideGameAuras = true,
    -- Core mana economy: casts left counted in the last mana spell cast, before that in the spec default; finish
    -- hint says WAND when a wand is equipped.
    mana = { spells = { [1] = FLASH_HEAL, [2] = FLASH_HEAL, [3] = MIND_BLAST, default = SMITE }, wand = true },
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
    -- Update returns state ("ok"|"warn"|"bad"), icon, short text, tooltip; nil hides the indicator (unknown or irrelevant).
    -- targets: "hostile" (default), "friendly" or "any"; specs: talent tabs (nil = every spec).
    indicators = {
        { id = "innerFire", title = "Inner Fire", order = 10, targets = "any", Update = InnerFireUpdate },
        { id = "fortitude", title = "Power Word: Fortitude (you)", order = 12, targets = "any", Update = FortitudeUpdate },
        { id = "shadowform", title = "Shadowform", order = 14, targets = "any", specs = { 3 }, Update = ShadowformUpdate },
        { id = "swp", title = "Shadow Word: Pain", order = 20, onPlate = true, Update = SwpUpdate },
        { id = "ve", title = "Vampiric Embrace", order = 25, specs = { 3 }, Update = VeUpdate },
        { id = "mindBlast", title = "Mind Blast ready", order = 30, Update = MindBlastUpdate },
        { id = "scream", title = "Psychic Scream ready", order = 32, Update = ScreamUpdate },
        { id = "innerFocus", title = "Inner Focus ready", order = 34, targets = "any", specs = { 1 }, Update = InnerFocusUpdate },
        { id = "shield", title = "Power Word: Shield", order = 40, targets = "friendly", Update = ShieldUpdate },
        { id = "renew", title = "Renew", order = 45, targets = "friendly", specs = { 1, 2 }, Update = RenewUpdate },
        { id = "friendFort", title = "Fortitude on target", order = 50, targets = "friendly", Update = FriendFortUpdate },
    },
})
