# Priest module and spec detection: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Core detects the character's leading talent tree and filters indicators by spec and by target kind (hostile or friendly); a new `BajtFightAssist_Priest` module uses both.

**Architecture:** Frame-free spec logic in a new `BajtFightAssist/Spec.lua` (tested offline), a target-kind and visibility filter in `Driver.lua`, a friendly placement flag in `UI.ShowIndicators`. The Priest module follows the Hunter module pattern: indicator `Update` functions plus cast tracking per target GUID for the time auras are hidden. API stays 1; the new indicator fields `specs` and `targets` are optional.

**Tech Stack:** Lua 5.1 (WoW Forever client, Interface 16001), plain client frames, LuaJIT offline tests run by `tools/check.py`, Python tools.

**Spec:** `docs/plan-priest-module.md` (approved 2026-12-14). Read it before any task; its tables (tracked durations, indicators) are the source of the values below.

## Global Constraints

- `X-BFA-API` stays `1` in every TOC; `BFA.API_VERSION` stays 1.
- Hunter and Rogue indicators behave exactly as today on hostile targets and never appear on friendly targets.
- Every client call that can fail runs in `pcall`; a secret value (`issecretvalue`) is unknown and hides the indicator.
- Tracked state is labelled `(tracked)` in the tooltip. Inner Fire never shows a charge count while tracked.
- Leading tree: most points, at least 5, strictly more than every other tab; otherwise no spec (`tab = nil`), and then every spec-tagged indicator shows.
- Friendly row: only living units with `UnitCanAssist` that are players or player-controlled (`UnitIsPlayer` or `UnitPlayerControlled`); friendly NPCs get no row.
- Tab indices, never localized tab names, decide anything. Priest tabs: 1 Discipline, 2 Holy, 3 Shadow.
- Style: no em dashes, no icons or emoji in any text or doc (owner's rule).
- Versions at release: Core `0.6.0`, Priest `0.1.0`.
- Work on branch `priest-module`. Commit only when the owner asks; each task's commit step is prepared, then run when approved.
- Tests: `python3 tools/check.py` (compiles every TOC-listed Lua file, checks icons, runs every `tools/*_test.lua`). After each code change install with `python3 tools/install.py --addons-dir "/Applications/World of Warcraft/_forever_/Interface/AddOns" --apply` (owner's rule).

## Review Focus

1. A character with no talent points at all (level 1 to 9): `GetTalentTabInfo` returns 0 everywhere; spec must be "none yet", every indicator shows, no error. Test in Task 1.
2. Talents changed during combat (dual spec swap, or respec event fired while in combat): no recompute in combat, recompute on `PLAYER_REGEN_ENABLED`. Test in Task 2.
3. Targeting yourself: the friendly row appears (self is a player) and the hostile Hunter/Rogue indicators do not. Test in Task 3.
4. A friendly player who leaves line of sight or dies while targeted: the row disappears (dead is neither kind). Test in Task 3.
5. A cast event while no target GUID is readable (target cleared, or the GUID is a secret value): nothing is recorded, so no unit is marked by a guess. The spec accepts that a target switch between cast and event marks the new target (documented limit). Test in Task 5.

---

### Task 1: Spec logic

**Files:**
- Create: `BajtFightAssist/Spec.lua`
- Modify: `BajtFightAssist/BajtFightAssist.toc` (add `Spec.lua` after `Loader.lua`, so its login hook runs after `LoadModules`), `BajtFightAssist/Training.lua:8-12` (append `"GetNumTalentTabs", "GetTalentTabInfo"` to `PROBES`), `BajtFightAssist/Core.lua` (`db.specOverride = db.specOverride or {}` next to the other table defaults)
- Test: `tools/spec_test.lua`

**Interfaces:**
- Produces (all on `BFA.Spec`):
  - `ReadPoints() -> points table {n1, n2, ...} | nil, names table {name1, ...}` reads `GetNumTalentTabs`/`GetTalentTabInfo` in `pcall`; classic layout (3rd return numeric) first, then newer (5th return numeric); nil when the API is missing or every call fails. Logs raw returns of tab 1 once per session.
  - `Leading(points) -> tab | nil` implements the leading tree rule.
  - `FromSpells(specSpells) -> tab | nil` first tab (ascending index) with a known spell (`IsPlayerSpell` or `IsSpellKnown`).
  - `Refresh()` sets `BFA.spec = { tab, name, points, source }` with source `"override" | "talents" | "spells" | "none"`; override from `db.specOverride[CharKey()]`, else talents, else the first registered module's `specSpells`; `name` from the module's `specNames[tab]`, else the tab name from the client. Logs `SPEC <name or none> <p1/p2/p3> source=<source>` only when the result changes.
  - `Matches(specs) -> bool`: true when `specs` is nil, `BFA.spec` is nil, `BFA.spec.tab` is nil, or `specs` contains `BFA.spec.tab`.
  - `Describe() -> string`: `"Shadow (5/0/31, talents)"`, `"none yet (2/0/0)"`, `"unknown (no talent data)"`.
  - `SetOverride(tab | nil)`, `CharKey() -> "<realm>-<name>"` (`GetRealmName()`, `UnitName("player")`).

- [ ] **Step 1: Write `tools/spec_test.lua`** with the stub setup of `tools/config_test.lua` (loads `Log, Core, Range, UI, Driver, Spec`), a mutable `TALENTS` table driving `GetNumTalentTabs`/`GetTalentTabInfo`, and these checks:

```lua
TALENTS = { layout = "classic", { "Discipline", 5 }, { "Holy", 0 }, { "Shadow", 31 } }
check(BFA.Spec.Leading(BFA.Spec.ReadPoints()) == 3, "classic layout: Shadow leads 5/0/31")
TALENTS.layout = "modern"
check(BFA.Spec.Leading(BFA.Spec.ReadPoints()) == 3, "modern layout: points from the 5th return")
check(BFA.Spec.Leading({ 0, 0, 0 }) == nil, "no points: no spec")
check(BFA.Spec.Leading({ 4, 0, 0 }) == nil, "under 5 points: no spec")
check(BFA.Spec.Leading({ 20, 20, 0 }) == nil, "tie: no spec")
check(BFA.Spec.Leading({ 5, 0, 0 }) == 1, "5 points and a clear lead: spec")
GetTalentTabInfo = nil
BFA.modules.Test = { specSpells = { [2] = { 20711 } }, specNames = { "A", "B", "C" } }
KNOWN[20711] = true; BFA.Spec.Refresh()
check(BFA.spec.tab == 2 and BFA.spec.source == "spells", "missing talent API: signature spells decide")
BFA.Spec.SetOverride(1); BFA.Spec.Refresh()
check(BFA.spec.tab == 1 and BFA.spec.source == "override", "override wins, per character")
check(BFA.Spec.Matches(nil) and BFA.Spec.Matches({ 1, 2 }) and not BFA.Spec.Matches({ 3 }), "Matches by tab")
BFA.Spec.SetOverride(nil); KNOWN[20711] = nil; BFA.Spec.Refresh()
check(BFA.spec.tab == nil and BFA.Spec.Matches({ 3 }), "no spec: tagged indicators show")
check(BFA.Spec.Describe() == "unknown (no talent data)", "describe without data")
```

- [ ] **Step 2: Run** `luajit tools/spec_test.lua .`; expected: FAIL (`Spec.lua` missing).
- [ ] **Step 3: Implement `BajtFightAssist/Spec.lua`** with the interfaces above; TOC, `PROBES` and `db.specOverride` changes.
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS, spec_test included.
- [ ] **Step 5: Commit** `Spec: leading talent tree, signature spell fallback, per character override`.

### Task 2: Spec wiring and visibility

**Files:**
- Modify: `BajtFightAssist/Spec.lua` (event frame), `BajtFightAssist/Settings.lua` (`spec` command, `modules` line, `debug` hidden reasons, help line), `BajtFightAssist/Config.lua` (read-only spec line plus a cycling button `Spec: auto` -> `1` -> `2` -> `3` -> `auto`, placed under the Display section)
- Test: `tools/spec_test.lua`, `tools/config_test.lua` (window still builds)

**Interfaces:**
- Consumes: Task 1 `BFA.Spec.*`.
- Produces: `BFA.Spec.OnEvent(event)` (exposed for tests). `BFA:OnLogin` hook calls `Refresh()`; it runs after `LoadModules` because `Spec.lua` follows `Loader.lua` in the TOC.

- [ ] **Step 1: Add tests**

```lua
InCombat = true; TALENTS = { layout = "classic", { "D", 0 }, { "H", 31 }, { "S", 0 } }
BFA.Spec.OnEvent("CHARACTER_POINTS_CHANGED")
check(BFA.spec.tab ~= 2, "no recompute during combat")
InCombat = false; BFA.Spec.OnEvent("PLAYER_REGEN_ENABLED")
check(BFA.spec.tab == 2, "recompute after combat when talents changed meanwhile")
SlashCmdList.BAJTFIGHTASSIST("spec 3")
check(BFA.spec.tab == 3 and BFA.db.specOverride[BFA.Spec.CharKey()] == 3, "/bfa spec 3 sets the override")
SlashCmdList.BAJTFIGHTASSIST("spec auto")
check(BFA.spec.tab == 2, "/bfa spec auto returns to talents")
```

- [ ] **Step 2: Run** `luajit tools/spec_test.lua .`; expected: FAIL on the new checks.
- [ ] **Step 3: Implement.** Register `PLAYER_LOGIN`-independent events with `pcall(ev.RegisterEvent, ev, e)` as `TrainingUI.lua:351` does: `CHARACTER_POINTS_CHANGED`, `PLAYER_TALENT_UPDATE`, `SPELLS_CHANGED`, `PLAYER_REGEN_ENABLED`. In combat (`InCombatLockdown()`) set a dirty flag instead. `/bfa spec auto|1|2|3` (other values print usage with the module's `specNames`). `/bfa modules` adds `Spec: <Describe()>`. `/bfa debug` prints `hidden (spec)` or `hidden (target kind)` using Task 3's `D.Shows` when present.
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS.
- [ ] **Step 5: Commit** `Spec: events, /bfa spec, spec line in /bfa modules and settings`.

### Task 3: Friendly targets and indicator filtering

**Files:**
- Modify: `BajtFightAssist/Driver.lua` (`UpdateIndicators`), `BajtFightAssist/UI.lua` (`ShowIndicators(items, friendly)`)
- Test: `tools/spec_test.lua`

**Interfaces:**
- Consumes: `BFA.Spec.Matches(specs)`.
- Produces:
  - `D.TargetKind(unit) -> "hostile" | "friendly" | nil`: nil when missing or dead; hostile when `UnitCanAttack("player", unit)`; friendly when `UnitCanAssist("player", unit)` and (`UnitIsPlayer(unit)` or `UnitPlayerControlled(unit)`).
  - `D.Shows(def, kind) -> bool, reason`: `targets` default `"hostile"`; `"any"` matches both kinds; reason `"target kind"` or `"spec"` when false.
  - `UI.ShowIndicators(items, friendly)`: when `friendly` is true the main row is placed by the target frame (the `TargetFrame` branch of `PlaceMain`) whatever `db.anchor` is, and the plate row stays hidden.

- [ ] **Step 1: Add tests** (stub `UnitExists`, `UnitIsDeadOrGhost`, `UnitCanAttack`, `UnitCanAssist`, `UnitIsPlayer`, `UnitPlayerControlled` from a `UNIT` table):

```lua
UNIT = { exists = true, dead = false, attack = false, assist = true, player = true }
check(BFA.Driver.TargetKind("target") == "friendly", "friendly player")
UNIT.player = false; UNIT.controlled = false
check(BFA.Driver.TargetKind("target") == nil, "friendly NPC: no row")
UNIT.controlled = true
check(BFA.Driver.TargetKind("target") == "friendly", "friendly pet")
UNIT.dead = true
check(BFA.Driver.TargetKind("target") == nil, "dead friend: no row")
local hostileDef, friendDef, anyDef = { id = "h" }, { id = "f", targets = "friendly" }, { id = "a", targets = "any" }
check(BFA.Driver.Shows(hostileDef, "hostile") and not BFA.Driver.Shows(hostileDef, "friendly"), "untagged = hostile only (Hunter, Rogue unchanged)")
check(BFA.Driver.Shows(friendDef, "friendly") and not BFA.Driver.Shows(friendDef, "hostile"), "friendly only")
check(BFA.Driver.Shows(anyDef, "hostile") and BFA.Driver.Shows(anyDef, "friendly"), "any")
BFA.spec = { tab = 3 }
local ok, why = BFA.Driver.Shows({ id = "r", targets = "any", specs = { 1, 2 } }, "friendly")
check(not ok and why == "spec", "hidden by spec with the reason")
BFA.db.anchor = "nameplate"; BFA.UI.ShowIndicators({ { state = "ok", icon = "x" } }, true)
check(PLACED_BY == "target frame", "friendly row by the target frame in nameplate mode")
```

`PLACED_BY` comes from the existing `indicator rows: main=<where>` log line (read the last `BFA.db.logLines` entry).

- [ ] **Step 2: Run** `luajit tools/spec_test.lua .`; expected: FAIL.
- [ ] **Step 3: Implement** `TargetKind`, `Shows`, use them in `UpdateIndicators` (skip without logging when `Shows` is false), pass `kind == "friendly"` to `UI.ShowIndicators`.
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS, `hunter_test.lua` and `rogue_test.lua` unchanged and passing.
- [ ] **Step 5: Commit** `Core: indicator rows on friendly players and pets, indicators filtered by spec and target kind`.

### Task 4: Priest module skeleton

**Files:**
- Create: `BajtFightAssist_Priest/BajtFightAssist_Priest.toc`, `BajtFightAssist_Priest/Priest.lua`, `artwork/BajtFightAssist_Priest/*` and `BajtFightAssist_Priest/Artwork/AddonIcon.tga` (generated)
- Modify: `tools/generate_icons.py` (`priest` emblem, `ICONS` entry)
- Test: `tools/priest_test.lua`

**Interfaces:**
- Produces: the module definition `BFA.modules.Priest` with `apiVersion = 1`, `specNames = { "Discipline", "Holy", "Shadow" }`, `specSpells = { [1] = { 10060, 14751 }, [2] = { 20711, 724 }, [3] = { 15473, 15286 } }`, `training = { class = "PRIEST", trainers = TRAINERS }`, `ranged`, `explore`, `defaults = { swpDuration = 18, veDuration = 60, renewDuration = 15, shieldDuration = 30, weakenedDuration = 15 }`, `indicators = {}` (filled in Tasks 5 to 7), and test hooks `OnEvent`, `ResetTracking`. Shared local helpers in `Priest.lua` (copied from `Hunter.lua`): `Readable`, `Try`, `Known`, `SpellNameIcon`, `FindAura`, `Log`, `LogChange`.

- [ ] **Step 1: Write `tools/priest_test.lua`** (stub setup of `tools/hunter_test.lua`, loads `Log, Core, Range, Spec` and the module) with:

```lua
check(BFA.modules.Priest ~= nil, "Priest module registered")
-- trainers: same validity loop as rogue_test.lua (both factions, valid unconfirmed entries)
local primary = {}
for _, p in ipairs(BFA.modules.Priest.ranged) do if p.primary then primary[p.id] = p.fmax end end
check(primary[585] == 30 and primary[8092] == 30 and primary[589] == 30 and primary[5019] == 30, "Smite, Mind Blast, SW:P, Shoot are 30 yd primaries")
check(BFA.modules.Priest.specSpells[3][1] == 15473, "Shadowform marks Shadow")
```

- [ ] **Step 2: Run** `luajit tools/priest_test.lua .`; expected: FAIL (module missing).
- [ ] **Step 3: Implement.** TOC as `BajtFightAssist_Hunter.toc` with `X-BFA-Class: PRIEST`, `Version: 0.1.0`, Title `Bajt's Fight Assist: Priest`. `ranged`: primaries 585, 8092, 589, 5019 (`fmin = 0, fmax = 30`), secondary 15407 (`fmax = 20`). `explore`: 14914, 8129, 453, 9484. Trainer list per the spec's Training section, capital cities first, all unconfirmed. Priest emblem: a gold holy symbol (circle with a vertical and short horizontal bar) on the shared base and frame. Run `python3 tools/generate_icons.py`.
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS, icons current.
- [ ] **Step 5: Commit** `Priest 0.1.0 skeleton: range probes, trainers, spec data, icon`.

### Task 5: Priest target tracking indicators

**Files:**
- Modify: `BajtFightAssist_Priest/Priest.lua`
- Test: `tools/priest_test.lua`

**Interfaces:**
- Consumes: Task 4 helpers and defaults.
- Produces: `tracked[guid][spellName] = { at, expires, src = "cast" | "seen" | "expired" }`, `OnCast(spellID)` from `UNIT_SPELLCAST_SUCCEEDED` (player); a Power Word: Shield cast also records Weakened Soul with `weakenedDuration`. Indicators: `swp` (hostile, onPlate), `ve` (hostile, specs {3}), `renew` (friendly, specs {1, 2}), `shield` (friendly). Friendly indicators return nil unless `UnitCanAssist("player", unit)`.

- [ ] **Step 1: Add tests** (cases per indicator: aura readable, aura hidden plus tracked cast, tracked expiry, not learned):

```lua
-- readable aura with time
W.debuffs = { { name = "Shadow Word: Pain", duration = 18, expires = NOW + 12 } }
local s, _, text = byId.swp("target"); check(s == "ok" and text == "0:12", "SW:P on target with time left")
W.debuffs = {}; s = byId.swp("target"); check(s == "warn", "SW:P missing")
-- hidden auras: tracked from the cast, then expiry after swpDuration
W.aurasHidden = true; mod.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 589)
local s2, _, _, tip = byId.swp("target"); check(s2 == "ok" and tip:find("tracked"), "SW:P tracked from cast")
NOW = NOW + 19; s2 = byId.swp("target"); check(s2 == "warn", "tracked SW:P expires after 18 s")
-- shield: Weakened Soul blocks
UNIT.assist = true; mod.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 17)
local s3, _, t3 = byId.shield("target"); check(s3 == "ok", "shield tracked on the friend")
NOW = NOW + 31; s3, _, t3 = byId.shield("target"); check(s3 == nil, "shield and Weakened Soul gone after 30 s")
UNIT.assist = false; check(byId.renew("target") == nil and byId.shield("target") == nil, "friendly indicators silent on hostile units (older Core)")
GUID = nil; mod.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 589); check(next(mod.Tracked()) == nil, "no GUID: nothing recorded")
```

Add `mod.Tracked()` returning the tracking table (test hook). Shield states: Weakened Soul with time left -> `"bad"`, text seconds, tip `cannot shield`; shield on and no Weakened Soul known -> `"ok"`; neither -> nil.

- [ ] **Step 2: Run** `luajit tools/priest_test.lua .`; expected: FAIL.
- [ ] **Step 3: Implement** following `Hunter.lua` `MarkUpdate` (readable aura corrects tracking; hidden auras fall back to `tracked`; expiry flips to `"expired"`). Prune entries older than their expiry plus 60 s once more than 60 GUIDs are stored. Spell IDs for name lookup: 589, 15286, 139, 17, 6788 (Weakened Soul).
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS.
- [ ] **Step 5: Commit** `Priest: SW:P, Vampiric Embrace, Renew and Shield indicators with cast tracking`.

### Task 6: Priest self buffs, mana and Fortitude on the target

**Files:**
- Modify: `BajtFightAssist_Priest/Priest.lua`
- Test: `tools/priest_test.lua`

**Interfaces:**
- Produces indicators: `innerFire` (any), `fortitude` (any), `shadowform` (any, specs {3}), `mana` (any, onPlate), `friendFort` (friendly). `selfTracked = { innerFire = true | false | nil, fortitude = ... }` reset on `PLAYER_DEAD` and `PLAYER_ENTERING_WORLD`.

- [ ] **Step 1: Add tests**

```lua
W.buffs = { { name = "Inner Fire", charges = 17 } }
local s, _, text = byId.innerFire("target"); check(s == "ok" and text == "17", "Inner Fire with charges")
W.aurasHidden = true; s, _, text, tip = byId.innerFire("target")
check(s == "ok" and text == nil and tip:find("tracked"), "hidden auras: tracked, no charge count")
mod.OnEvent("PLAYER_DEAD"); check(byId.innerFire("target") == nil, "death resets to unknown")
W.aurasHidden = false; W.buffs = {}; check(byId.fortitude("target") == "warn", "Fortitude missing on you")
W.buffs = { { name = "Power Word: Fortitude" } }; check(byId.fortitude("target") == nil, "Fortitude present: hidden")
W.form = 1; check(byId.shadowform("target") == nil, "Shadowform on (form index): hidden")
W.form = 0; check(byId.shadowform("target") == "warn", "Shadowform off: warn")
W.form = SECRET; check(byId.shadowform("target") == nil, "secret form: unknown")
W.mana, W.manaMax = 280, 1000; s, _, text = byId.mana("target"); check(s == "warn" and text == "28%", "mana under 30 %")
W.mana = 140; check(byId.mana("target") == "bad", "mana under 15 %")
W.mana, W.combat = 1000, false; check(byId.mana("target") == nil, "full mana out of combat: hidden")
W.mana = SECRET; check(byId.mana("target") == nil, "secret mana: hidden")
UNIT.assist = true; W.targetBuffs = { { name = "Prayer of Fortitude" } }; check(byId.friendFort("target") == nil, "Prayer of Fortitude counts")
W.targetBuffs = {}; W.combat = true; check(byId.friendFort("target") == nil, "target Fortitude only out of combat")
```

- [ ] **Step 2: Run** `luajit tools/priest_test.lua .`; expected: FAIL.
- [ ] **Step 3: Implement.** Charges from `C_UnitAuras` `applications` or `UnitBuff` 3rd return. Shadowform from `GetShapeshiftForm()` (form index above 0 means on). Mana from `UnitPower("player", 0)` and `UnitPowerMax("player", 0)`; out of combat via `UnitAffectingCombat("player")`. Fortitude names: Power Word: Fortitude (1243), Prayer of Fortitude (21562).
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS.
- [ ] **Step 5: Commit** `Priest: Inner Fire, Fortitude, Shadowform, mana and Fortitude on the target`.

### Task 7: Priest readiness indicators

**Files:**
- Modify: `BajtFightAssist_Priest/Priest.lua`
- Test: `tools/priest_test.lua`

**Interfaces:**
- Produces indicators: `mindBlast` (hostile), `scream` (hostile), `innerFocus` (any, specs {1}). Local `Ready(id) -> bool | nil` (nil = unknown): `C_Spell.GetSpellCooldown` (table `startTime`, `duration`) or `GetSpellCooldown` (start, duration) in `pcall`; ready when duration is 0 or at most 1.5 (global cooldown); secret or error -> nil.

- [ ] **Step 1: Add tests**

```lua
W.known[8092] = true; W.cd[8092] = { 0, 0 }; W.inRange = 1; W.usable = true
check(byId.mindBlast("target") == "ok", "Mind Blast ready, usable, in range")
W.cd[8092] = { NOW, 8 }; check(byId.mindBlast("target") == nil, "on cooldown: hidden")
W.cd[8092] = { NOW, 1.5 }; check(byId.mindBlast("target") == "ok", "global cooldown counts as ready")
W.known[8122] = true; W.cd[8122] = { 0, 0 }; W.interact3 = true
check(byId.scream("target") == "ok", "Scream ready, target within about 10 yd")
W.interact3 = false; check(byId.scream("target") == nil, "target farther: hidden")
CheckInteractDistance = nil; check(byId.scream("target") == nil, "no distance check: hidden")
W.known[14751] = true; W.cd[14751] = SECRET; check(byId.innerFocus("target") == nil, "secret cooldown: hidden")
```

- [ ] **Step 2: Run** `luajit tools/priest_test.lua .`; expected: FAIL.
- [ ] **Step 3: Implement.** Mind Blast in range via `C_Spell.IsSpellInRange` or `IsSpellInRange` (1 = in range); usable via `C_Spell.IsSpellUsable` or `IsUsableSpell`, as `BackstabUpdate` in `Rogue.lua`. Scream tooltip: `Psychic Scream ready, target within about 10 yd`. Spell IDs: 8092, 8122, 14751; any learned rank counts (rank lists by name are the builder's choice).
- [ ] **Step 4: Run** `python3 tools/check.py`; expected: all PASS.
- [ ] **Step 5: Commit** `Priest: Mind Blast, Psychic Scream and Inner Focus readiness`.

### Task 8: Release notes, versions, install

**Files:**
- Modify: `BajtFightAssist/BajtFightAssist.toc` (`Version: 0.6.0`), `CHANGELOG.md` (section `## Core 0.6.0, Priest 0.1.0`), `README.md` (Priest module line, spec detection and friendly row paragraph, `/bfa spec`), `docs/plan-priest-module.md` (status: implemented, awaiting in-game check)

- [ ] **Step 1: Write the notes** in the existing CHANGELOG style (player-facing lines, no em dashes). Note that the Priest module is not on CurseForge yet.
- [ ] **Step 2: Run** `python3 tools/check.py`; expected: all PASS.
- [ ] **Step 3: Install** `python3 tools/install.py --addons-dir "/Applications/World of Warcraft/_forever_/Interface/AddOns" --apply`; expected: four addons installed with byte verification.
- [ ] **Step 4: Commit** `Core 0.6.0, Priest 0.1.0: spec detection, friendly indicator row, Priest module`.
