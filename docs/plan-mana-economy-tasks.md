# Mana economy: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Core gives any caster module a casts-left mana indicator, a WAND/MELEE finish hint and a LOW MANA floating text; the Priest module uses it.

**Architecture:** New frame-free `BajtFightAssist/Mana.lua` (logic plus one event frame), tested offline. `RegisterModule` appends Core's `mana` and `finish` indicators to a module that declares a `mana` table. Settings in `Config.lua` and `Settings.lua`.

**Tech Stack:** Lua 5.1 (WoW Forever, Interface 16001), LuaJIT offline tests via `tools/check.py`.

**Spec:** `docs/plan-mana-economy.md` (approved 2026-12-15).

## Global Constraints

- API stays 1; `mana` is optional in the module definition.
- Secret or missing values hide the indicator; nothing is guessed.
- LOW MANA: in combat only, at most once per fight, also at the pull when already low; cleared on `PLAYER_REGEN_ENABLED`; independent of `floatingText`.
- Defaults: `lowManaFloat = true`, `lowManaPct = 20`, `finishPct = 20`.
- Indicator keys `Priest.mana` and `Priest.finish`; Hunter and Rogue unchanged.
- No em dashes, no icons or emoji in texts (owner's rule).
- Versions: Core `0.7.0`, Priest `0.2.0`, released together.
- Branch `mana-economy` (based on `priest-module`); commit per task locally; PR at the end (owner always wants a PR).
- Tests: `tools/check.py` with the scratchpad venv Python (Pillow); install with `python3 tools/install.py --addons-dir "/Applications/World of Warcraft/_forever_/Interface/AddOns" --apply BajtFightAssist BajtFightAssist_Priest`.

## Review Focus

1. A spell with no mana cost (Shoot, Psychic Scream at 0 cost on a free-cast proc, a buff with reagent only) cast last: it must not become the counted spell. Test in Task 1.
2. Mana at exactly the threshold (20 % with `lowManaPct = 20`): "below" means strictly below; no text at exactly 20 %. Test in Task 2.
3. Target health max of 0 or 1 (some mobs report 1/1 or 100 as percent): percent from the ratio works for both; max 0 hides. Test in Task 1.
4. A module that declares `mana` and also its own `mana` indicator: its own wins, Core logs it, no duplicate key. Test in Task 1.
5. Player switches the low mana warning off mid fight: no text after that. Test in Task 2.

---

### Task 1: Mana core: cost, casts left, finish hint

**Files:**
- Create: `BajtFightAssist/Mana.lua`, `tools/mana_test.lua`
- Modify: `BajtFightAssist/BajtFightAssist.toc` (add `Mana.lua` after `Spec.lua`), `BajtFightAssist/Core.lua` (`RegisterModule` appends `BFA.Mana.Indicators(def)` before indicators are added; defaults `lowManaFloat`, `lowManaPct`, `finishPct`), `BajtFightAssist/Training.lua` (`PROBES` add `"GetSpellPowerCost"`), `tools/training_test.lua` (probe count 15)

**Interfaces (all on `BFA.Mana`):**
- `Cost(id) -> number | nil`: mana entry (`type == 0` or `name == "MANA"`) of `C_Spell.GetSpellPowerCost(id)` or `GetSpellPowerCost(id)`, in `pcall`; nil when missing, secret or 0.
- `Percent() -> pct | nil, cur, max`: `UnitPower("player", 0)` / `UnitPowerMax`, nil when secret or max <= 0; pct rounded.
- `OnCast(spellID)`: remembers the spell when `Cost(spellID)` is a number > 0.
- `CountedSpell(manaDef) -> id | nil`: last remembered spell, else highest learned rank of `manaDef.spells[BFA.spec.tab]`, else of `manaDef.spells.default`.
- `ManaUpdate(manaDef) -> state, icon, text, tip` and `FinishUpdate(manaDef, unit) -> state, icon, text, tip`.
- `Indicators(def) -> { manaInd, finishInd }`: `{ id = "mana", title = "Mana and casts left", order = 16, targets = "any", onPlate = true }`, `{ id = "finish", title = "Finish with wand or melee", order = 18 }`; skips an id the module already defines (log `module <name> has its own <id> indicator`).
- `Reset()` test hook (forget the last spell, fight flag).

- [ ] **Step 1: Write `tools/mana_test.lua`** (stub harness like `priest_test.lua`; a test module `Caster` with `mana = { spells = { [3] = { 8092, 8102 }, default = { 585, 591 } }, wand = true }`) with:

```lua
COST[585] = { { type = 0, cost = 25 } }; COST[591] = { { type = 0, cost = 40 } }
check(M.Cost(591) == 40, "mana entry from GetSpellPowerCost")
GetSpellPowerCost = nil; C_Spell = { GetSpellPowerCost = function(id) return COST[id] end }
check(M.Cost(591) == 40, "mana entry from C_Spell.GetSpellPowerCost")
COST[5019] = {}; check(M.Cost(5019) == nil, "no mana cost: nil")
COST[99] = { { type = 0, cost = SECRET } }; check(M.Cost(99) == nil, "secret cost: nil")
KNOWN[585], KNOWN[591] = true, true; BFA.spec = { tab = nil }
check(M.CountedSpell(def) == 591, "no cast yet: highest learned rank of the default")
BFA.spec = { tab = 3 }; KNOWN[8092] = true; COST[8092] = { { type = 0, cost = 50 } }
check(M.CountedSpell(def) == 8092, "spec default for Shadow")
M.OnCast(5019); check(M.CountedSpell(def) == 8092, "a cast without mana cost is not counted")
M.OnCast(585); check(M.CountedSpell(def) == 585, "last cast with mana cost wins")
W.mana, W.manaMax = 460, 1000
local s, _, text, tip = ind.mana("target")
check(s == "ok" and text == "18" and tip == "Mana 46 %: 18 casts of Smite", "casts left text and tooltip")
W.mana = 50; s, _, text = ind.mana("target"); check(s == "bad" and text == "2", "under 15 %: bad")
W.mana = 280; check(ind.mana("target") == "warn", "under 30 %: warn")
COST[585] = { { type = 0, cost = 1 } }; W.mana = 900; _, _, text = ind.mana("target"); check(text == "99+", "capped at 99+")
COST[585] = nil; M.Reset(); BFA.spec = { tab = nil }; KNOWN[591] = nil
_, _, text = ind.mana("target"); check(text == "90%", "cost unknown: percent as before")
W.mana, W.combat = 1000, false; check(ind.mana("target") == nil, "full out of combat: hidden")
W.mana = SECRET; check(ind.mana("target") == nil, "secret mana: hidden")
-- finish hint
W.mana = 800; UNIT.player = false; W.health, W.healthMax = 14, 100; W.inv[18] = "wand"
s, _, text, tip = ind.finish("target")
check(s == "ok" and text == "WAND" and tip:find("Target at 14 %%"), "low target: WAND")
W.inv[18] = nil; _, _, text = ind.finish("target"); check(text == "MELEE", "no wand: MELEE")
W.health = 60; check(ind.finish("target") == nil, "healthy target, mana fine: hidden")
W.mana = 150; _, _, _, tip = ind.finish("target"); check(tip:find("Mana at 15 %%"), "low mana: hint")
UNIT.player = true; check(ind.finish("target") == nil, "player target: hidden")
UNIT.player = false; W.mana = 800; W.health = SECRET; check(ind.finish("target") == nil, "secret target health: hidden")
W.health, W.healthMax = 1, 1; check(ind.finish("target") == nil, "1/1 health is 100 %")
W.healthMax = 0; check(ind.finish("target") == nil, "max 0: hidden")
-- registration
check(byKey["Caster.mana"] and byKey["Caster.finish"], "indicators appended under the module's name")
-- a module with its own mana indicator keeps it
BFA:RegisterModule("Own", { apiVersion = 1, mana = { spells = { default = { 585 } } }, indicators = { { id = "mana", Update = function() return "ok" end } } })
check(count("Own.mana") == 1 and count("Own.finish") == 1, "own mana indicator wins, finish still added")
```

- [ ] **Step 2: Run** `luajit tools/mana_test.lua .`; expected: FAIL (`Mana.lua` missing).
- [ ] **Step 3: Implement** `Mana.lua` per the interfaces; tooltip spell label `<name>` plus ` (<subtext>)` when `GetSpellSubtext` gives one (the test stub gives none). Wand: slot 18, item class 2, subclass 19. MELEE icon: spell 6603 icon, fallback `Interface\Icons\INV_Sword_04`. States per the spec (bad: 0 casts or < 15 %; warn: < 30 % or < 3 casts). Core appends the indicators; probe list; training probe count.
- [ ] **Step 4: Run** `python3 tools/check.py` (venv); expected: all PASS.
- [ ] **Step 5: Commit** `Mana: casts left and finish hint for caster modules`.

### Task 2: LOW MANA floating text and settings

**Files:**
- Modify: `BajtFightAssist/Mana.lua` (event frame), `BajtFightAssist/Config.lua` (checkbox, two sliders, only when a module with `mana` is loaded), `BajtFightAssist/Settings.lua` (`/bfa lowmana on|off|<5-50>`, `/bfa finish <5-50>`, help line)
- Test: `tools/mana_test.lua`, `tools/config_test.lua` (window builds)

**Interfaces:**
- `BFA.Mana.OnEvent(event, unit, castGUID, spellID)`: `UNIT_SPELLCAST_SUCCEEDED` -> `OnCast`; `UNIT_POWER_UPDATE` / `UNIT_POWER_FREQUENT` (player) and `PLAYER_REGEN_DISABLED` -> `CheckLow()`; `PLAYER_REGEN_ENABLED` clears the fight flag.
- `BFA.Mana.CheckLow() -> bool` (true when the text was shown): needs `db.enabled`, `db.lowManaFloat`, a loaded module with `mana`, combat, no text this fight, `Percent() < db.lowManaPct`. Shows `UI.FloatText("LOW MANA", BFA.COLORS.warn, 2)`; the fight flag is set only when `FloatText` returns true.

- [ ] **Step 1: Add tests**

```lua
local floats = {}; BFA.UI = { FloatText = function(t) floats[#floats + 1] = t return true end }
W.combat = false; W.mana = 100; M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 0, "never out of combat")
W.combat = true; M.OnEvent("PLAYER_REGEN_DISABLED"); check(floats[1] == "LOW MANA", "fires at the pull when already low")
M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 1, "once per fight")
M.OnEvent("PLAYER_REGEN_ENABLED"); M.OnEvent("PLAYER_REGEN_DISABLED"); check(#floats == 2, "again in the next fight")
M.OnEvent("PLAYER_REGEN_ENABLED"); W.mana = 200; M.OnEvent("PLAYER_REGEN_DISABLED"); check(#floats == 2, "exactly 20 %: not below")
W.mana = 190; BFA.db.lowManaFloat = false; M.OnEvent("UNIT_POWER_UPDATE", "player"); check(#floats == 2, "switched off: silent")
BFA.db.lowManaFloat = true; SlashCmdList.BAJTFIGHTASSIST("lowmana 30"); check(BFA.db.lowManaPct == 30, "/bfa lowmana 30")
SlashCmdList.BAJTFIGHTASSIST("lowmana 80"); check(BFA.db.lowManaPct == 30, "out of range: unchanged")
SlashCmdList.BAJTFIGHTASSIST("finish 25"); check(BFA.db.finishPct == 25, "/bfa finish 25")
```

Plus one check that `CheckLow` is silent when no loaded module declares `mana` (temporarily clear `BFA.modules`).

- [ ] **Step 2: Run** `luajit tools/mana_test.lua .`; expected: FAIL.
- [ ] **Step 3: Implement** events (registered with `pcall`, unit events for the player via `RegisterUnitEvent` when available), `CheckLow`, settings controls and commands.
- [ ] **Step 4: Run** `python3 tools/check.py` (venv); expected: all PASS.
- [ ] **Step 5: Commit** `Mana: LOW MANA floating text once per fight, settings and commands`.

### Task 3: Priest 0.2.0, release notes, install

**Files:**
- Modify: `BajtFightAssist_Priest/Priest.lua` (add `mana` table, remove `ManaUpdate`, `MANA_ICON` and its indicator entry), `BajtFightAssist_Priest/BajtFightAssist_Priest.toc` (`0.2.0`), `tools/priest_test.lua` (drop the Task 6 mana checks and the `defs.mana` tag check; add checks below), `BajtFightAssist/BajtFightAssist.toc` (`0.7.0`), `CHANGELOG.md`, `README.md`, `docs/plan-mana-economy.md` (status)

- [ ] **Step 1: Change `priest_test.lua`**: load `Mana.lua` too, then

```lua
check(mod.mana.wand == true and mod.mana.spells[3][1] == 8092 and mod.mana.spells[1][1] == 2061 and mod.mana.spells.default[1] == 585, "Priest mana spells")
check(defs.mana ~= nil and defs.mana.targets == "any" and defs.finish ~= nil, "Core mana and finish indicators on the Priest")
```

- [ ] **Step 2: Run** `luajit tools/priest_test.lua .`; expected: FAIL (no `mana` table).
- [ ] **Step 3: Implement** the Priest changes (Flash Heal and Smite rank lists from the spec; Mind Blast list already in `Priest.lua`), versions, CHANGELOG section `## Core 0.7.0, Priest 0.2.0`, README line.
- [ ] **Step 4: Run** `python3 tools/check.py` (venv); expected: all PASS. Install Core and Priest.
- [ ] **Step 5: Commit** `Core 0.7.0, Priest 0.2.0: casts left, finish hint, low mana warning`.
