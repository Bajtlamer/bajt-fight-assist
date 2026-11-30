# Training reminder and trainer finder: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remind the player of trainable spell ranks and old ranks on the action bars, alert once per fight on an old rank cast, and mark the nearest class trainer on the map. Rogue pilot.

**Architecture:** Frame-free logic in `BajtFightAssist/Training.lua` (tested offline under LuaJIT with stubbed client functions), user interface and event wiring in `TrainingUI.lua`, world map pins and waypoint in `TrainerMap.lua` plus `TrainerMap.xml`. Class modules contribute an optional `training` table to their existing `RegisterModule` definition; the API stays 1.

**Tech Stack:** Lua 5.1 (WoW Forever client, Interface 16001), plain client frames, LuaJIT offline tests run by `tools/check.py`.

**Spec:** `docs/plan-trainer-ranks.md` (approved 2026-11-25). Read it before any task.

## Global Constraints

- `X-BFA-API` stays `1` in every TOC; `BFA.API_VERSION` stays 1. Hunter files are not touched.
- No bundled libraries.
- Every client call that can fail runs in `pcall`; failures go to `BFA:Log("Train", ...)`, never to a Lua error.
- Nothing in the training feature updates on screen during combat, except the old rank floating text.
- Old rank floating text: at most one per fight, whatever the spell; text `OLD RANK: <family> <castRank> (you know <knownRank>)`, or `NEW RANK: <family> <trainableRank> at the trainer` when the top known rank is cast and the next one is trainable.
- Chat reminder: a short table (header line per list, one row per spell with rank, level and cost, at most eight rows, closing line `Details and Find trainer: /bfa train`), only when n + m > 0, once per login and once per level gained. Parts with zero count are left out.
- Unknown is hidden: no counts and no minimap number before the first capture; no alert when the cast spell ID is a secret value.
- Style: no em dashes and no icons or emoji in any text or doc (owner's rule).
- Versions at release: Core `0.5.0`, Rogue `0.4.0`.
- Run all tests with `python3 tools/check.py`; it compiles every TOC-listed Lua file and runs every `tools/*_test.lua`.

## Review Focus

1. Player in an instance or anywhere `C_Map.GetPlayerMapPosition` returns nil: Find trainer must not error; the window says the position is unknown and lists trainers by zone. Test in Task 5.
2. Opening a profession trainer (`IsTradeskillTrainer()` true) or a trainer with zero services must not overwrite the class rank table. Test in Task 2.
3. Reading the trainer fails half way: the player's own service filters must still be restored. Test in Task 2.
4. Changing filters fires `TRAINER_UPDATE`, which would start a second capture inside the first: captures must not nest. Test in Task 2.
5. A level 1 character with nothing trainable, or a macro whose spell cannot be resolved: no chat line, no error, count zero. Tests in Tasks 3 and 6.

---

### Task 1: Probe command and Training skeleton

**Files:**
- Create: `BajtFightAssist/Training.lua`
- Modify: `BajtFightAssist/BajtFightAssist.toc` (add `Training.lua` after `Settings.lua`), `BajtFightAssist/Settings.lua` (slash branch `probe`, help line)
- Test: `tools/training_test.lua` (new; same harness style as `tools/config_test.lua`: stub metatable, `check(cond, text)`, loads the Core files in TOC order, exits with `os.exit(fails == 0 and 0 or 1)`)

**Interfaces:**
- Produces: `BFA.Training` table (`local T = {}; BFA.Training = T`).
- Produces: `T.Probe() -> { {name = string, ok = boolean}, ... }` in the order of the spec's probe list: `C_Map.SetUserWaypoint`, `UiMapPoint.CreateFromCoordinates`, `C_SuperTrack.SetSuperTrackedUserWaypoint`, `C_Map.GetWorldPosFromMapPos`, `WorldMapFrame.AddDataProvider`, `GetTrainerServiceInfo`, `GetTrainerServiceLevelReq`, `GameTooltip.SetTrainerService`, `GetActionInfo`, `GetMacroSpell`, `IsPlayerSpell`, `IsTradeskillTrainer`.
- Produces: `/bfa probe` prints one line per entry (`<name>: yes|missing`) through `BFA:Say`.

- [ ] **Step 1: Write the failing test**

```lua
-- with C_Map = { SetUserWaypoint = function() end } and nothing else defined
local p = BFA.Training.Probe()
check(#p == 12, "probe lists 12 entries")
check(p[1].name == "C_Map.SetUserWaypoint" and p[1].ok == true, "existing function reported yes")
check(p[2].ok == false, "missing UiMapPoint reported missing")
SlashCmdList["BAJTFIGHTASSIST"]("probe") -- must not raise
```

- [ ] **Step 2: Run it to make sure it fails**: `python3 tools/check.py`; expected: `training_test.lua` fails on `BFA.Training` being nil.
- [ ] **Step 3: Implement `T.Probe()`**, resolving dotted names through nested tables without erroring on missing parents; add the `probe` slash branch.
- [ ] **Step 4: Run the tests**: `python3 tools/check.py`; expected: all PASS, exit 0.
- [ ] **Step 5: Commit** `Training: /bfa probe reports which client functions exist`.
- [ ] **Step 6: Ask the owner to run `/bfa probe` in game** and paste the result. Tasks 2 to 5 may continue meanwhile; Tasks 6 and 7 wait. If any of `GetTrainerServiceInfo`, `GetTrainerServiceLevelReq`, `GetActionInfo`, `IsPlayerSpell` is missing, stop and return to the design.

### Task 2: Reading the trainer (rank table capture)

**Files:**
- Modify: `BajtFightAssist/Training.lua`, `BajtFightAssist/Core.lua` (in `ADDON_LOADED`: `db.training = db.training or {}`, `db.trainers = db.trainers or {}`)
- Test: `tools/training_test.lua`

**Interfaces:**
- Produces: `T.ParseRank(text) -> number|nil` (first integer in the text, so localized "Rang 3" works).
- Produces: `T.BuildFamilies(rows) -> families`, rows `{ name, rankText, level, cost, spell }`, families `{ [name] = { {rank, spell, level, cost}, ... } }` sorted by rank; a row without a rank number becomes rank 1 of a single-rank family.
- Produces: `T.ReadTrainer() -> rows|nil` (nil for a profession trainer, zero services, or nested call).
- Produces: `T.Capture(class) -> boolean` stores `db.training[class] = { captured = time(), coreVersion = BFA.version, families = ... }` and the trainer location in `db.trainers[class][npcID] = { npc, name, faction, mapID, x, y, confirmed = true, seen = time() }`. NPC ID is field 6 of `UnitGUID("npc")` split on `-`.
- Produces: `T.Families(class) -> families|nil` (captured table, else the module's `training.ranks`, else nil).

Reading rules: save `GetTrainerServiceTypeFilter` for `available`, `unavailable`, `used`; set all three to 1; read `GetNumTrainerServices()` rows inside `pcall`; restore the saved filters after the `pcall` whatever happened. Skip rows whose type (4th return of `GetTrainerServiceInfo`) is `header`. Spell ID: hidden tooltip created once (`CreateFrame("GameTooltip", "BajtFightAssistScanTip", UIParent, "GameTooltipTemplate")`), `SetOwner(UIParent, "ANCHOR_NONE")`, `SetTrainerService(i)`, second return of `GetSpell()`; non-number becomes nil. Log `capture <class>: <n> rows, <k> with spell id, trainer <name> (<npcID>) map <mapID> <x>,<y>` and one line per row.

- [ ] **Step 1: Write the failing tests**

```lua
check(T.ParseRank("Rank 3") == 3 and T.ParseRank("Rang 12") == 12 and T.ParseRank("") == nil, "rank parsing")
local fam = T.BuildFamilies({
  { name = "Sinister Strike", rankText = "Rank 2", level = 6, cost = 100, spell = 1757 },
  { name = "Sinister Strike", rankText = "Rank 1", level = 1, cost = 10, spell = 1752 },
  { name = "Sprint", rankText = "", level = 10, cost = 300, spell = 2983 } })
check(fam["Sinister Strike"][1].rank == 1 and fam["Sinister Strike"][2].spell == 1757, "ranks sorted")
check(fam["Sprint"][1].rank == 1, "rankless row is rank 1")
-- stubbed trainer: 3 services (one header), filters start { available = 1, unavailable = 0, used = 0 }
check(T.Capture("ROGUE") and #db.training.ROGUE.families["Sinister Strike"] == 2, "capture stores families")
check(filters.unavailable == 0 and filters.used == 0, "player filters restored")
check(db.trainers.ROGUE[918].confirmed and db.trainers.ROGUE[918].mapID == 1453, "trainer location confirmed")
-- GetTrainerServiceInfo errors on row 2
check(filters.unavailable == 0, "filters restored after an error")
-- IsTradeskillTrainer() returns true
check(T.Capture("ROGUE") == false and db.training.ROGUE.captured == before, "profession trainer ignored")
-- zero services
check(T.Capture("ROGUE") == false, "empty trainer ignored")
-- SetTrainerServiceTypeFilter stub calls T.Capture recursively
check(nestedResult == false and T.Capture("ROGUE") == true, "nested capture refused, outer succeeds")
```

- [ ] **Step 2: Run it**: `python3 tools/check.py`; expected FAIL on missing functions.
- [ ] **Step 3: Implement** the five functions above with the rules given.
- [ ] **Step 4: Run the tests**: expected all PASS.
- [ ] **Step 5: Commit** `Training: read the class trainer list and the trainer position`.

### Task 3: Counts (known, trainable, next, stale, ignore)

**Files:**
- Modify: `BajtFightAssist/Training.lua`
- Test: `tools/training_test.lua`

**Interfaces:**
- Consumes: `T.Families(class)`.
- Produces: `T.CharKey() -> string` (`GetRealmName() .. "-" .. UnitName("player")`).
- Produces: `T.IsIgnored(family) -> boolean`, `T.SetIgnored(family, on)`, stored in `db.training.ignore[T.CharKey()][family]`.
- Produces: `T.Recompute() -> result|nil`. Returns nil and sets `T.dirty = true` when `UnitAffectingCombat("player")` is true or no families exist. Otherwise stores and returns `T.result`:

```lua
{ class = "ROGUE", level = 26,
  trainable = { {family, rank, level, cost}, ... },   -- sorted by level then name
  stale     = { {family, barRank, knownRank}, ... },  -- one per family, lowest bar rank
  nextRanks = { {family, rank, level}, ... },         -- first 5 ranks above player level, sorted by level
  cost = <sum of trainable costs> }
```

- Produces: `T.byspell = { [spellID] = { family = name, rank = n } }`, rebuilt by every `Recompute`, used by Task 4.

Rules from the spec: known rank is the highest rank with `IsPlayerSpell(spell)` true. Rows with `spell == nil` are resolved first from the spellbook: iterate `GetNumSpellTabs`/`GetSpellTabInfo` and `GetSpellBookItemName(i, "spell")` (name, subtext) with `GetSpellBookItemInfo(i, "spell")` (second return is the ID); a match on name and `T.ParseRank(subtext)` fills `spell` in the stored table. Trainable: `level <= UnitLevel("player")`, not known, and rank 1 or previous rank known. Next ranks also obey the previous-rank rule loosely: list only families whose rank 1 is known or trainable. Stale: slots 1 to 180 with `HasAction(slot)`; `GetActionInfo(slot)` returns `"spell", id` or `"macro", index` (then `GetMacroSpell(index)` if it exists); a spell ID found in `T.byspell` whose rank is lower than the family's known rank, family not ignored.

- [ ] **Step 1: Write the failing tests**

```lua
-- families: Sinister Strike ranks 1..5 at levels 1,6,14,22,30; Hemorrhage ranks 1..2 at 30,46 (talent)
-- player level 26, known: SS 1,2,3; Hemorrhage none
local r = T.Recompute()
check(#r.trainable == 1 and r.trainable[1].family == "Sinister Strike" and r.trainable[1].rank == 4, "rank 4 trainable")
check(r.cost == 2900, "cost summed")
check(r.nextRanks[1].family == "Sinister Strike" and r.nextRanks[1].rank == 5, "next rank listed")
-- level 46, Hemorrhage rank 1 unknown
check(not hasFamily(T.Recompute().trainable, "Hemorrhage"), "talent rank 2 not trainable without rank 1")
-- bar slot 1 = spell SS rank 2, slot 2 = macro resolving to SS rank 1, slot 3 = macro resolving to nil
local s = T.Recompute().stale
check(#s == 1 and s[1].barRank == 1 and s[1].knownRank == 3, "one stale entry, lowest bar rank, macros counted")
T.SetIgnored("Sinister Strike", true)
check(#T.Recompute().stale == 0, "ignored family never stale")
check(#T.Recompute().trainable == 1, "ignored family still trainable")
-- GetMacroSpell = nil
check(T.Recompute() ~= nil, "missing GetMacroSpell: spell buttons only, no error")
-- spell = nil rows, spellbook lists "Sinister Strike" "Rank 3" id 1758
check(db.training.ROGUE.families["Sinister Strike"][3].spell == 1758, "id filled from spellbook")
-- in combat
check(T.Recompute() == nil and T.dirty, "no recompute in combat")
-- level 1, nothing known, nothing trainable at level 1 except rank 1 already known
check(#T.Recompute().trainable == 0, "level 1: zero")
```

- [ ] **Step 2: Run it**: expected FAIL.
- [ ] **Step 3: Implement** `CharKey`, `IsIgnored`, `SetIgnored`, `Recompute` and the spellbook fill.
- [ ] **Step 4: Run the tests**: expected all PASS.
- [ ] **Step 5: Commit** `Training: count trainable ranks, next ranks and old ranks on the bars`.

### Task 4: Old rank floating text

**Files:**
- Modify: `BajtFightAssist/Training.lua`, `BajtFightAssist/UI.lua` (split `UI.Float`), `BajtFightAssist/Core.lua` (`DEFAULTS.oldRankFloat = true`), `BajtFightAssist/Config.lua` (checkbox), `BajtFightAssist/Settings.lua` (`oldrank on|off`, help line)
- Test: `tools/training_test.lua`, `tools/config_test.lua` (checkbox build still passes)

**Interfaces:**
- Consumes: `T.byspell`, `T.result`, `T.IsIgnored`.
- Produces: `UI.FloatText(text, color)`: shows the floating text without checking `db.floatingText`; keeps the existing 0.6 s throttle. `UI.Float` keeps its signature and calls `UI.FloatText` after its own setting check.
- Produces: `T.OnCast(spellID) -> string|nil` returns the shown text, or nil. Shows through `UI.FloatText(text, BFA.COLORS.warn)` when `db.oldRankFloat`. Sets `T.alerted = true` after showing. Logs every old rank cast (`old rank cast <family> <cast>/<known> combat=<bool> shown=<bool>`). Secret or non-number ID: return nil, log `cast spell id unreadable` once per fight.
- Produces: `T.OnCombatEnd()` clears `T.alerted` and the once-per-fight log flag; runs `T.Recompute()` if `T.dirty`.
- Produces: `T.OnCombatStart()` clears `T.alerted` (the out-of-combat period ends when a fight starts).
- Config: checkbox "Floating text on old spell rank" in the Display block, using `C.SetFlag("oldRankFloat", v)`.

Known rank for the comparison comes from the last `T.Recompute()` (no spellbook calls in `OnCast`).

- [ ] **Step 1: Write the failing tests**

```lua
-- known SS rank 5, cast id of rank 4
check(T.OnCast(SS4) == "OLD RANK: Sinister Strike 4 (you know 5)", "alert text")
check(T.OnCast(Eviscerate2) == nil, "second alert in the same fight suppressed")
T.OnCombatEnd()
check(T.OnCast(SS4) ~= nil, "alert again after the fight")
T.OnCombatStart(); T.OnCast(SS4); T.OnCombatEnd()
check(T.OnCast(SS5) == nil, "highest rank never alerts")
T.SetIgnored("Sinister Strike", true); T.OnCombatEnd()
check(T.OnCast(SS4) == nil, "ignored family silent")
check(T.OnCast(SECRET) == nil and logCount("cast spell id unreadable") == 1, "secret id silent, logged once")
db.oldRankFloat = false; T.OnCombatEnd()
check(T.OnCast(Gouge1) == nil and floatShown == 0, "setting off: nothing shown")
db.floatingText = false; db.oldRankFloat = true; T.OnCombatEnd()
check(T.OnCast(Gouge1) ~= nil, "independent of the range floating text setting")
```

- [ ] **Step 2: Run it**: expected FAIL.
- [ ] **Step 3: Implement** the functions, the UI split, default, checkbox and slash branch.
- [ ] **Step 4: Run the tests**: expected all PASS (including `config_test.lua`).
- [ ] **Step 5: Commit** `Training: floating text once per fight on an old spell rank`.

### Task 5: Trainer list, nearest trainer and Rogue seed data

**Files:**
- Modify: `BajtFightAssist/Training.lua`, `BajtFightAssist_Rogue/Rogue.lua` (add `training = { class = "ROGUE", trainers = {...} }`)
- Test: `tools/training_test.lua`, `tools/rogue_test.lua` (module still registers)

**Interfaces:**
- Produces: `T.Def() -> training table|nil`: the `training` table of the registered module whose `training.class` equals `select(2, UnitClass("player"))`.
- Produces: `T.Trainers() -> { {npc, name, faction, mapID, x, y, confirmed, seen}, ... }`: seed list merged with `db.trainers[class]` by NPC ID (stored entry wins), filtered to `UnitFactionGroup("player")`, entries with `C_Map.GetMapInfo(mapID) == nil` dropped and logged once. Seed order kept, stored-only trainers appended.
- Produces: `T.Nearest() -> trainer|nil, yards|nil, where` with `where` one of `"here"` (same continent, yards set), `"map"` (no `GetWorldPosFromMapPos`, same map, yards nil, ordered by map distance), `"other"` (other continent, yards nil), `"unknown"` (player position unknown, trainer nil).

Rules: player position from `C_Map.GetBestMapForUnit("player")` and `C_Map.GetPlayerMapPosition(map, "player"):GetXY()`; world positions via `C_Map.GetWorldPosFromMapPos(mapID, CreateVector2D(x, y))` returning `continentID, pos` (`pos:GetXY()`). Other continent pick: highest `seen` among confirmed, else first in seed order.

Rogue seed data: Alliance and Horde Rogue trainers in the capital cities and starting areas, capital cities first. Each entry `{ npc, name, faction, mapID, x, y }` with modern uiMapIDs (Stormwind City 1453, Orgrimmar 1454, Ironforge 1455, Undercity 1458, Darnassus 1457, plus starting zones); add a comment naming the source of the positions. No entry is marked confirmed.

- [ ] **Step 1: Write the failing tests**

```lua
-- seed: A1 (Stormwind, continent 0), A2 (Elwynn, continent 0), A3 (Darnassus, continent 1), H1 (Orgrimmar)
-- player Alliance in Elwynn, continent 0, 100 yd from A2, 900 yd from A1
check(#T.Trainers() == 3, "faction filter")
local t, yd, where = T.Nearest()
check(t.npc == A2.npc and math.floor(yd) == 100 and where == "here", "nearest on the continent")
-- player on continent 2 (no trainer), A3 confirmed and seen latest
local t2, yd2, w2 = T.Nearest()
check(t2.npc == A3.npc and yd2 == nil and w2 == "other", "other continent: last confirmed")
-- no confirmed trainers on another continent
check(select(1, T.Nearest()).npc == A1.npc, "other continent: first seed entry")
-- GetPlayerMapPosition returns nil
check(select(3, T.Nearest()) == "unknown", "position unknown handled")
-- GetWorldPosFromMapPos missing, player in Elwynn map
check(select(3, T.Nearest()) == "map" and select(1, T.Nearest()).npc == A2.npc, "same map fallback")
-- seed entry with unknown mapID
check(#T.Trainers() == 2, "unknown map dropped")
```

- [ ] **Step 2: Run it**: expected FAIL.
- [ ] **Step 3: Implement** `Def`, `Trainers`, `Nearest`; add the Rogue seed list.
- [ ] **Step 4: Run the tests**: expected all PASS.
- [ ] **Step 5: Commit** `Training: nearest trainer and Rogue trainer seed list`.

### Task 6: Training window, reminders, minimap number, events

**Files:**
- Create: `BajtFightAssist/TrainingUI.lua` (TOC after `Training.lua`)
- Modify: `BajtFightAssist/Minimap.lua` (count text, shift click, tooltip lines), `BajtFightAssist/Config.lua` ("Training" button next to "Reset layout"), `BajtFightAssist/Settings.lua` (`train` branch, help line)
- Test: `tools/training_test.lua`

**Interfaces:**
- Consumes: everything from Tasks 2 to 5.
- Produces: `BFA.TrainingUI = U` with `U.Toggle()`, `U.Refresh()`, `U.Remind(reason) -> string|nil` (reason `"login"` or `"level"`, returns the line it printed).
- Produces: `BFA.Minimap.SetCount(n)` (hidden when n is nil or 0).
- Event frame registers: `TRAINER_SHOW`, `TRAINER_UPDATE` (capture if `T.Def()` exists), `PLAYER_LEVEL_UP`, `SPELLS_CHANGED`, `LEARNED_SPELL_IN_TAB`, `ACTIONBAR_SLOT_CHANGED`, `UPDATE_MACROS` (recompute), `PLAYER_REGEN_DISABLED` (`T.OnCombatStart`), `PLAYER_REGEN_ENABLED` (`T.OnCombatEnd`), `UNIT_SPELLCAST_SUCCEEDED` with unit `player` (third argument to `T.OnCast`). Login: `BFA:OnLogin` hook schedules the first recompute 3 s later (`C_Timer.After`, direct call if absent), then `U.Remind("login")`. Level up: recompute, then `U.Remind("level")`. After each recompute: `Minimap.SetCount(#trainable + #stale)` and `U.Refresh()` if the window is shown.
- `U.Remind` prints once per login and once per level (remember the last reminded level), formats cost with `GetCoinText` when it exists, else `<g>g <s>s <c>c` with zero parts left out (140 copper is `1s 40c`).
- Window: layout as the spec sketch (title with class and level, read date, "To train" with cost and `GetMoney()`, "Old rank on action bars" with a "keep low rank" checkbox per row calling `T.SetIgnored` and `T.Recompute`, "Next ranks", bottom "Find trainer" button and the nearest trainer line). Before the first capture it shows only `Visit any <class> trainer once to read the spell list.` Frame name `BajtFightAssistTraining`, added to `UISpecialFrames`. "Find trainer" calls `BFA.TrainerMap.Go()` (Task 7; guard with `if BFA.TrainerMap`). Nearest line by `where`: `"here"` `Nearest: <name>, <zone>, <yd> yd`; `"map"` `Nearest on this map: <name>`; `"other"` `On another continent: <name>, <zone>`; `"unknown"` `Your position is unknown here.` followed by the trainers by zone. Zone from `C_Map.GetMapInfo(mapID).name`; unconfirmed trainers get ` (not confirmed yet)`.

- [ ] **Step 1: Write the failing tests**

```lua
-- 2 trainable (cost 140), 1 stale
check(U.Remind("login") == "2 new ranks to train (1s 40c), 1 old rank on your action bars. /bfa train", "login line")
check(U.Remind("login") == nil, "only once per login")
UnitLevel = function() return 27 end; T.Recompute()
check(U.Remind("level") ~= nil and U.Remind("level") == nil, "once per level")
-- nothing to do
check(U.Remind("level") == nil, "no line when counts are zero")
-- no capture yet
check(U.Remind("login") == nil and minimapCount == nil, "nothing before the first capture")
U.Toggle(); U.Toggle() -- builds and hides without error
SlashCmdList["BAJTFIGHTASSIST"]("train") -- must not raise
-- UNIT_SPELLCAST_SUCCEEDED for "target" ignored, for "player" reaches T.OnCast
```

- [ ] **Step 2: Run it**: expected FAIL.
- [ ] **Step 3: Implement** `TrainingUI.lua` and the Minimap, Config, Settings changes.
- [ ] **Step 4: Run the tests**: expected all PASS (all test files).
- [ ] **Step 5: Commit** `Training: window, chat reminder, minimap number and event wiring`.

### Task 7: World map pins and waypoint

**Files:**
- Create: `BajtFightAssist/TrainerMap.lua`, `BajtFightAssist/TrainerMap.xml` (TOC: `TrainerMap.lua` then `TrainerMap.xml`, after `TrainingUI.lua`)
- Test: `tools/training_test.lua`

**Interfaces:**
- Consumes: `T.Trainers()`, `T.Nearest()`.
- Produces: `BFA.TrainerMap = P` with `P.Go() -> string` (the message it said) and `P.Refresh()`.
- XML: one pin template `BajtFightAssistTrainerPinTemplate` inheriting `MapCanvasPinTemplate`, mixin `BajtFightAssistTrainerPinMixin` (defined in the Lua file), size 16, one texture; tooltip on enter: name, zone, `confirmed` or `not confirmed yet`.
- Data provider: `CreateFromMixins(MapCanvasDataProviderMixin)`; `RefreshAllData` removes all pins of the template and adds one per trainer from `T.Trainers()` whose `mapID` equals `self:GetMap():GetMapID()`. Added once on login with `WorldMapFrame:AddDataProvider`, only when it exists. `P.Refresh()` calls `RefreshAllData` after a capture.
- `P.Go()`: `T.Nearest()`; if a trainer, set the waypoint when `C_Map.SetUserWaypoint`, `UiMapPoint` and `C_SuperTrack` exist and `C_Map.CanSetUserWaypointOnMap(mapID)` is not false; say `Waypoint set: <name>, <zone>` or, without the API, `Marked on the world map: <name>, <zone>` (said once per session as the fallback notice). With neither waypoint nor data provider: `<name>, <zone>` only. Position unknown: `Your position is unknown here. See /bfa train for the list.`

- [ ] **Step 1: Write the failing tests**

```lua
-- full API stubs: SetUserWaypoint records its point
check(P.Go() == "Waypoint set: Osborne, Stormwind City" and wp.mapID == 1453, "waypoint set")
-- C_Map.SetUserWaypoint = nil
check(P.Go():find("^Marked on the world map") ~= nil, "fallback to map pins")
-- no WorldMapFrame.AddDataProvider and no waypoint API
check(P.Go() == "Osborne, Stormwind City", "name and zone only")
-- provider RefreshAllData on map 1453 adds pins only for trainers on 1453
check(pinsAdded == 1, "pins only for the shown map")
```

- [ ] **Step 2: Run it**: expected FAIL.
- [ ] **Step 3: Implement** the Lua and XML files.
- [ ] **Step 4: Run the tests**: expected all PASS.
- [ ] **Step 5: Commit** `Training: trainer pins on the world map and waypoint to the nearest`.

### Task 8: Versions, docs, package, in-game check

**Files:**
- Modify: `BajtFightAssist/BajtFightAssist.toc` (`Version: 0.5.0`), `BajtFightAssist_Rogue/BajtFightAssist_Rogue.toc` (`Version: 0.4.0`, Notes mention training), `CHANGELOG.md` (section `Core 0.5.0, Rogue 0.4.0`), `README.md` (one line per new command: `/bfa train`, `/bfa oldrank on|off`, `/bfa probe`), `docs/plan-trainer-ranks.md` (status line: `implemented, awaiting in-game check`)

- [ ] **Step 1: Update versions and docs** as listed.
- [ ] **Step 2: Run** `python3 tools/check.py`; expected all PASS, exit 0.
- [ ] **Step 3: Run** `python3 tools/package.py`; expected new ZIPs `BajtFightAssist-0.5.0.zip` and `BajtFightAssist_Rogue-0.4.0.zip` in `dist/`.
- [ ] **Step 4: Commit** `Core 0.5.0, Rogue 0.4.0: training reminder, old rank alert, trainer finder`.
- [ ] **Step 5: Hand the owner the in-game checklist** (no release or upload until it passes): `/bfa probe`; open a Rogue trainer, then `/reload` and check the `Train` capture lines in the log; `/bfa train` shows the lists; put an old rank on a bar and see the count and the chat line; cast it in a fight and see one floating text; read the log for `cast spell id unreadable`; Find trainer sets the waypoint; world map shows the pins.
