# Training reminder and trainer finder: design

Status: approved 2026-11-25, implemented (Core 0.5.0, Rogue 0.4.0), awaiting in-game check. Pilot class: Rogue. Hunter follows after the pilot works in game.

## Intent

The player wants to keep the character at full strength and full DPS while levelling. The addon reminds them of two things:

1. **Trainable ranks**: a spell rank the character is high enough to learn but has not learned yet.
2. **Stale bar ranks**: a rank the character knows, while an action bar button still casts an older rank of the same spell.

When the player decides to go and train, the addon finds the nearest trainer of their class and faction and marks it on the map.

## Goals

- Count trainable ranks and stale bar ranks for the current character, correctly for WoW Forever (Interface 16001).
- Remind without nagging: one chat line at login and on level up, plus a number on the minimap button.
- A Training window with the full list and a "Find trainer" button.
- World map icons for all known trainers of the player's class and faction; the game's own waypoint on the nearest one.
- Floating text when the player casts an older rank than the highest one they know, also during combat.
- Shared engine in Core, class data in class modules, Rogue first.

## Non-goals (this version)

- Hunter pet training, profession trainers, weapon skill trainers.
- Spells learned from quests (Rogue poisons): they are not on the trainer list and are ignored.
- Replacing old ranks on the action bars automatically. Possible later (out of combat only), not asked for now.
- Hunter module data. Hunter keeps working unchanged and simply has no Training feature until its data is added.

## Anti-goals (a failure even if it technically works)

- Training information in the fight row, or reminders, counts or windows updating during combat. The fight row stays reserved for fight state. The one exception is the old rank floating text below, which the player asked for explicitly.
- More than one old rank floating text per fight.
- Repeated reminders: no chat line more than once per login and once per level gained.
- Guessed data shown as fact. Unknown is hidden or labelled, following the README rule.
- Breaking the installed Hunter 0.4.5 module.

## Constraints found in the code

- `RegisterModule` and the loader accept a module only when its API number equals `BFA.API_VERSION` (1). `tools/check.py` asserts `X-BFA-API` is 1. **Decision: keep API 1.** The feature is an optional `training` table in the module definition; a module without it gets no Training feature. An older Core ignores the new field.
- No libraries are bundled. This design adds none.
- `BajtFightAssistDB` is account-wide, so data captured on one Rogue serves every Rogue on the account.
- The client has secret values (`issecretvalue`, see `Core.lua`). All scanning in this feature runs out of combat only, and every client call is wrapped in `pcall` with the result logged.
- Diagnostics go to the log (`BFA:Log`), user-facing lines through `BFA:Say`.
- Offline tests are `tools/*_test.lua` run by `check.py` under LuaJIT with stubbed client functions. The new engine logic must be testable that way (logic separated from frames, like `Config.lua`).

## Approaches considered (map and waypoint)

| Option | What it is | Trade-off |
|---|---|---|
| **1. Game waypoint plus own world map pins (chosen)** | "Find trainer" calls `C_Map.SetUserWaypoint` and super-tracks it; all known trainers drawn on the world map by our own data provider | No library, about 80 lines of pin code, minimap marker and distance arrow come from the game. Risk: the waypoint API may be missing in WoW Forever; then only the world map pin is used |
| 2. HereBeDragons library | Proven world map and minimap pin library | First bundled library, licence to verify, minimap code is client dependent |
| 3. Everything hand written | Own minimap pins too | Minimap zoom, indoor scale and rotation math, a lot of code for what the game waypoint gives for free |

The player chose option 1.

## Where the data comes from

### Rank table: captured from the trainer window

The class trainer window lists every class spell, including ranks above the character's level (category "unavailable"), with required level and cost. One visit to any trainer of the class therefore yields the full rank table for WoW Forever.

On `TRAINER_SHOW` (and `TRAINER_UPDATE`), when the NPC is a trainer of the player's class:

- Temporarily enable all service type filters (`available`, `unavailable`, `used`), read every service, then restore the player's filter settings.
- For each service: name, rank text (for example "Rank 3"), required level (`GetTrainerServiceLevelReq`), cost (`GetTrainerServiceCost`), and spell ID (read through a hidden tooltip: `SetTrainerService(i)` then `GetSpell()`).
- Skip entries that are not spells (headers, skills).
- **If the tooltip gives no spell ID** (some Classic builds return only a name): the row is stored with `spell = nil`. Known ranks of such a family are then found by name and rank text in the spellbook (`GetSpellInfo(name)` and `GetSpellSubtext`), and their IDs filled in from the spellbook. A rank still not learned keeps `spell = nil`; it can count as trainable, but cannot be matched on the action bars, which is harmless because an unlearned rank cannot be on a bar. The capture logs how many rows had an ID, so the first trainer visit doubles as the probe for this API.
- Group ranks into **families** by spell name. Rank number from the rank text; when absent, the family has a single rank.
- Store as `db.training[CLASS] = { captured = <time>, coreVersion = ..., families = { [name] = { {rank=1, spell=ID, level=N, cost=C}, ... } } }`, replacing the previous capture.
- Log the capture summary and every row (tag `Train`), so a capture can be turned into bundled data later.

Before the first capture the Training window says "Visit any <class> trainer once to read the spell list" and no counts are shown. The minimap number stays hidden.

Optional bundled table: a class module may ship `training.ranks` in the same format (built from a logged capture). A captured table always wins over the bundled one. For the pilot the bundled table stays empty; filling it from the user's first capture is a follow-up step.

### Trainer locations: bundled seed list, confirmed by visits

The class module ships `training.trainers`, a list of `{ npc = <npc ID>, name = "...", faction = "Alliance"|"Horde", mapID = <uiMapID>, x = 0..1, y = 0..1 }`. Every bundled entry is **unconfirmed** until the player opens that trainer.

On a capture the addon records the trainer it is talking to: NPC ID from `UnitGUID("npc")`, name, the player's faction, `C_Map.GetBestMapForUnit("player")` and the player's position on that map (the player stands next to the trainer). Stored in `db.trainers[CLASS][npcID]` with `confirmed = true`; it overrides the bundled entry with the same NPC ID and adds trainers not in the bundled list.

A bundled entry whose `mapID` the client does not know (`C_Map.GetMapInfo` returns nil) is skipped and logged.

## How the counts are computed

Input: rank table, `UnitLevel("player")`, `IsPlayerSpell(spellID)`.

- **Known rank of a family**: the highest rank whose spell ID `IsPlayerSpell` returns true for.
- **Trainable rank**: required level at most the player's level, not known, and either rank 1 or the previous rank known. The previous-rank rule handles talent spells (Hemorrhage, for example) without a talent table: if rank 1 is unknown, higher ranks never count.
- **Stale bar rank**: scan action slots 1 to 180 with `HasAction` and `GetActionInfo`. A `spell` action, or a `macro` action resolved with `GetMacroSpell`, whose spell ID is a rank of a family lower than the family's known rank. One family counts once, however many buttons hold old ranks.
- **Ignored families**: the player can mark a family "keep low rank" in the Training window. Stored per character in `db.training.ignore[<realm-name>][family] = true`. Ignored families never count as stale. They still count as trainable.
- Total cost of trainable ranks is shown and compared with `GetMoney()`.

Recompute (out of combat only; if in combat, mark dirty and recompute on `PLAYER_REGEN_ENABLED`): `PLAYER_LOGIN` (after modules registered), `PLAYER_LEVEL_UP`, `SPELLS_CHANGED`, `LEARNED_SPELL_IN_TAB`, `ACTIONBAR_SLOT_CHANGED`, `UPDATE_MACROS`, after a capture.

## What the player sees

### Chat reminder

A short table when the counts are first computed after login, and again on each level up, only when the total is above zero. One chat line per row, the addon prefix only on the first, spell names in gold:

```
BajtFightAssist: 2 new ranks to train, total 1 s 40 c:
    Gouge  Rank 2  (level 20)  60 c
    Kick  Rank 2  (level 20)  80 c
1 old rank on your action bars:
    Eviscerate  bar has Rank 1, you know Rank 2
Details and Find trainer: /bfa train
```

At most eight rows per list, then "and N more, see /bfa train".

### Minimap button

A small number in the corner of the existing button: trainable plus stale count, hidden at zero or before the first capture. Tooltip gains two lines (counts) and "Shift click: Training". Shift click opens the Training window; left and right click keep their current meaning.

### Training window

Opened by `/bfa train`, shift click on the minimap button, and a "Training" button in the settings window. Plain client frames, same style as `Config.lua`.

```
Training (Rogue, level 26)                      Spell list read 24 Nov
-----------------------------------------------------------------------
To train (2)                                    total 1 s 40 c  [you have 3 g]
  Sinister Strike     Rank 5    level 26        80 c
  Gouge               Rank 3    level 26        60 c
Old rank on action bars (1)
  Eviscerate          bar has Rank 3, you know Rank 4     [ ] keep low rank
Next ranks
  Backstab            Rank 4    level 28
  ...
-----------------------------------------------------------------------
[Find trainer]   Nearest: Osborne the Night Man, Stormwind, 340 yd
```

"Next ranks" lists the next few ranks above the player's level so they can plan a trip. The window refreshes when it is shown and after each recompute.

### Old rank floating text

When the player casts an older rank than the highest rank they know of that family, the existing floating text (`UI.Float`, `UI.lua`) shows:

```
OLD RANK: Sinister Strike 4 (you know 5)
```

When the player casts the highest rank they know and the next rank of that family is trainable now, it shows instead:

```
NEW RANK: Sinister Strike 6 at the trainer
```

Both kinds share the one alert per fight below.

The alert stays on screen 4 seconds (the range floats keep 1.4 s and do not replace it meanwhile). The same information is printed once in chat, for example `Old rank cast: Sinister Strike Rank 4, you know Rank 5. Put the new rank on your action bar.` or `New rank waiting at the trainer: Sinister Strike Rank 6. /bfa train`. While the world map is open no alert is shown; it waits for a later cast.

- Source: `UNIT_SPELLCAST_SUCCEEDED` for unit `player`, spell ID from the event. The lookup uses a spell ID to family and rank index prepared at the last recompute, so no spellbook calls run in combat.
- Shown also during combat. **At most one alert per fight**, whatever the spell: the first old rank cast in a fight shows the text, every later old rank cast in that fight stays quiet (still logged). The flag is cleared on `PLAYER_REGEN_ENABLED`. Out of combat the same rule applies, with the period running until the next fight starts.
- Families marked "keep low rank" never trigger it.
- If the event's spell ID is a secret value (`issecretvalue`) or not a number, nothing is shown and the case is logged once per fight. Unknown stays hidden.
- Own setting `oldRankFloat`, default on, with a checkbox in the settings window ("Spell rank warning in fights (floating text and chat)", also at the top of the Training window) and `/bfa oldrank on|off`. Independent of the existing `floatingText` setting.
- Every trigger is logged (tag `Train`): family, cast rank, known rank, in combat or not.

### Find trainer and map

- **Able to teach**: each trainer the player opens stores `teachesTo`, the highest learn level in its list. Only trainers whose `teachesTo` reaches the highest learn level of the ranks waiting now take part; a trainer never visited counts as able. When no trainer is able, all of them take part.
- **Nearest**: among those trainers of the player's class and faction, convert each to world position with `C_Map.GetWorldPosFromMapPos`; pick the closest on the player's continent. Confirmed and unconfirmed trainers both count; unconfirmed ones are labelled.
- **No trainer on the player's continent** (builder's call, approved with this document): distances across continents cannot be compared, so no distance is shown. Pick in this order: the most recently confirmed trainer, otherwise the first entry in the module's seed list for the player's faction (the module lists capital city trainers first). The window says "on another continent: <name>, <zone>".
- **Map**: Find trainer opens the world map on the chosen trainer's zone (`ShowUIPanel(WorldMapFrame)`, `WorldMapFrame:SetMapID`), except during combat. The chosen trainer keeps its class icon unchanged, with a slowly blinking red ring drawn a few pixels outside the icon's edge, and "Nearest trainer for your new ranks" in its tooltip.
- **No game waypoint**: the game's waypoint pin (gold diamond) is drawn on top of the trainer icon and hides it, so Find trainer does not set one. A waypoint an earlier version left on a trainer is cleared at login and on Find trainer; a waypoint the player set elsewhere is kept.
- **World map icons**: a data provider added to `WorldMapFrame` draws all known trainers of the player's class and faction on the shown map. Tooltip: name, zone, "confirmed" or "not confirmed yet". Icon from the class (Rogue: a class texture or spell icon; builder's choice).

## Module data contract (API stays 1)

```lua
BFA:RegisterModule("Rogue", {
    apiVersion = 1,
    -- ... existing fields ...
    training = {
        class = "ROGUE",          -- must match UnitClass token
        trainers = { ... },       -- seed list, see above
        ranks = nil,              -- optional bundled rank table, same format as a capture
    },
})
```

Core owns everything else: capture, storage, computation, chat, minimap number, window, map, waypoint.

## Pieces to build

Core (new files, added to the TOC):

- `Training.lua`: logic without frames. Capture parsing, family grouping, counts, stale scan, nearest trainer, ignore list. Tested offline.
- `TrainingUI.lua`: Training window, chat reminder, minimap number hook, old rank floating text, settings checkbox, `/bfa train`, `/bfa oldrank` and `/bfa probe` commands.
- `TrainerMap.lua`: world map data provider and waypoint.

Rogue: `training` table with the seed trainer list.

Tests: `tools/training_test.lua` covering capture parsing (including filters restored), the previous-rank rule, stale detection through spells and macros, ignore list, the old rank alert (once per fight across all spells, reset after combat, ignored families, secret spell ID stays silent), nearest trainer on the same and another continent, no work during combat, and missing-API fallbacks.

## First step: probe in game

Before the UI code, build `/bfa probe`: it reports (chat and log) whether these exist in WoW Forever: `C_Map.SetUserWaypoint`, `UiMapPoint`, `C_SuperTrack.SetSuperTrackedUserWaypoint`, `C_Map.GetWorldPosFromMapPos`, `WorldMapFrame.AddDataProvider`, `GetTrainerServiceInfo`, `GetTrainerServiceLevelReq`, `GameTooltip.SetTrainerService`, `GetActionInfo`, `GetMacroSpell`, `IsPlayerSpell`. The player runs it once in game. Whether the cast event's spell ID is secret during combat cannot be checked by a command: the old rank alert logs it on its first cast in combat, and the player checks the log after one fight. `Training.lua` and its tests do not depend on the result and can be built while waiting; `TrainerMap.lua` and the UI wait for it.

What a missing API means:

| Missing | Effect |
|---|---|
| `SetUserWaypoint`, `UiMapPoint` or `C_SuperTrack` | No waypoint; world map icons only, said once in chat |
| `GetWorldPosFromMapPos` | Nearest is computed only among trainers on the player's current map (map coordinates); otherwise the window lists trainers by zone without distance |
| `WorldMapFrame.AddDataProvider` | No world map icons; waypoint only. If the waypoint is missing too, "Find trainer" shows name and zone in the window only |
| `GetMacroSpell` | Stale detection covers plain spell buttons only; macros ignored |
| `GetTrainerServiceInfo`, `GetTrainerServiceLevelReq`, `GetActionInfo` or `IsPlayerSpell` | The design comes back for a revision before the rest is built |

## Versions and release

Core 0.5.0, Rogue 0.4.0, Hunter unchanged. CHANGELOG entry. Packaging and CurseForge upload follow the existing README rules.

## Left to the builder

- Exact seed trainer list for Rogue (NPC IDs and positions, with the source noted in a comment; all unconfirmed).
- Icon textures, fonts, window size, colours (consistent with `Config.lua`).
- Number of "next ranks" shown (suggest the next 5).
- Short delay after login before the first computation, so modules and the spellbook are ready.
