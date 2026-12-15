# Mana economy: finish hint, casts left, low mana warning: design

Status: draft 2026-12-15, reviewed by a builder check, awaiting approval. Builds on `docs/plan-priest-module.md` (Core 0.6.0, Priest 0.1.0, PR #4).

## Intent

A caster should not waste mana. The player asked for three things:

1. Tell the player when it is better to finish the mob with the wand (or melee) than to spend mana on it.
2. Show how many casts the current mana still allows.
3. Floating text when mana falls below a percentage.

The player chose to build it in Core, so any caster module (Priest now; Mage, Warlock, Druid later) gets it by declaring a small `mana` table.

## Goals

- Finish hint indicator: WAND (wand equipped) or MELEE (no wand) while the target is a mob below a health percentage, or while your mana is low.
- The mana indicator shows casts left as its text; the percent moves to the tooltip.
- LOW MANA floating text when mana drops below a set percentage, at most once per fight.
- Settings for the warning (on/off, percentage) in the settings window and as a slash command.

## Non-goals

- Comparing mana cost with the mob's hit points. The client gives only a health percent for units outside the party (and may hide it in combat), so "is one more Smite worth it" cannot be computed. The hint uses percentages.
- Hints against player targets. A player can heal, flee or be healed; the hint is for mobs only.
- Mana regeneration timing (five second rule), drinking reminders, mana potion cooldowns.

## Anti-goals

- A hint or a number when the client did not give the values (secret or missing): then it is hidden.
- A LOW MANA text more than once per fight, or any LOW MANA text out of combat.
- Changing Hunter or Rogue: they declare no `mana` table and get nothing new.

## Constraints found in the code

- API stays 1; `mana` is an optional field of the module definition, ignored by an older Core.
- Indicators belong to a module (`BFA.indicators` entries `{ module, def }`, settings keyed `Module.id`). The Priest module's own `mana` indicator (id `mana`, key `Priest.mana`) is replaced by the Core one under the same key, so the player's show and nameplate choices are kept.
- `UI.FloatText(text, color, duration)` already handles throttling and the world map; the rank warning uses it with a 4 s duration.
- `D.Shows` and indicator `targets` / `specs` (Core 0.6.0) apply to the new indicators as to any other.
- Offline tests in `tools/*_test.lua` under LuaJIT.

## Approaches considered

| Option | What it is | Trade-off |
|---|---|---|
| **A. Core feature (chosen)** | `BajtFightAssist/Mana.lua`: low mana text, casts left, finish hint; modules declare default spells and wand use | Reused by every caster module, settings in one place; a Core release (0.7.0) |
| B. Priest module only | Same features inside `Priest.lua` | Smaller now, copied into each caster module later, setting lives in a class module |

The player chose A.

## Module contract

```lua
mana = {
    -- default spell per talent tab (any learned rank, highest learned rank is used for the cost), and for no spec yet
    spells = { [1] = FLASH_HEAL, [2] = FLASH_HEAL, [3] = MIND_BLAST, default = SMITE },
    wand = true,          -- the class can use wands: the hint says WAND when one is equipped
},
```

When `RegisterModule` sees `def.mana`, Core appends two indicators to that module: `mana` (targets `any`, onPlate true by default) and `finish` (hostile). A module that also defines an indicator with id `mana` keeps its own and Core logs it (the Priest module removes its own in this change).

## Behaviour

### Casts left (indicator `mana`)

- Spell: the last spell you cast that costs mana (`UNIT_SPELLCAST_SUCCEEDED`, player, cost > 0 in mana). Before any such cast in this session, the module default for the current spec (`BFA.spec.tab`), else `spells.default`, using the highest learned rank.
- Cost: `C_Spell.GetSpellPowerCost(id)` or `GetSpellPowerCost(id)`: the entry with mana type (`type == 0` or `name == "MANA"`). Missing, secret or zero: casts left unknown.
- Text: `floor(mana / cost)`, capped display `99+`. Tooltip: `Mana 46 %: 7 casts of Smite (Rank 6)`. When the cost is unknown the text falls back to the percent, as today.
- State: bad at 0 casts or under 15 %, warn under 30 % or fewer than 3 casts, otherwise ok. Hidden at full mana out of combat, and when mana is secret (as today).

### Finish hint (indicator `finish`, hostile)

- Shown only when the target is not a player and one of:
  - target health under `finishPct` (default 20 %), from `UnitHealth / UnitHealthMax` of the target (readable, max above 0);
  - your mana under `lowManaPct` (default 20 %).
- Text and icon: WAND with the wand's icon when the ranged slot (18) holds a wand (item class 2, subclass 19) and the module says `wand = true`; otherwise MELEE with the Attack icon. Tooltip says why: `Target at 14 %: finish it with your wand, save mana` or `Mana at 12 %: use your wand`.
- State `ok` (it is advice, not an alarm). Hidden when the target health is secret or missing and mana is not low.

### Low mana warning (floating text)

- `LOW MANA` in the warn colour, 2 s on screen, when your mana goes below `lowManaPct`.
- **In combat only, at most once per fight** (builder's call, approved with this document). It fires on the first mana check in a fight where mana is below `lowManaPct`, including right at the pull when you start the fight already low (the case the warning is most useful for). The flag is cleared when the fight ends (`PLAYER_REGEN_ENABLED`). Out of combat it never fires: you are drinking or buffing and can see the number.
- Checked on `UNIT_POWER_UPDATE` / `UNIT_POWER_FREQUENT` for the player (events the client does not know are skipped), only when the loaded module declares `mana`. Secret mana: nothing.
- Independent of `floatingText` (the range text switch), like the rank warning.

### Settings

- `db.lowManaFloat` (default true), `db.lowManaPct` (default 20), `db.finishPct` (default 20).
- Settings window, Display section: checkbox "Low mana warning (floating text)", sliders "Low mana at %" (5 to 50) and "Finish hint below target health %" (5 to 50), shown only when a module with `mana` is loaded (builder's call on exact placement; the window is already tall).
- `/bfa lowmana on|off|<percent>`, `/bfa finish <percent>`.

## Priest module changes

- `mana = { spells = { [1] = FLASH_HEAL, [2] = FLASH_HEAL, [3] = MIND_BLAST, default = SMITE }, wand = true }`. Flash Heal ranks: 2061, 9472, 9473, 9474, 10915, 10916, 10917, 25233, 25235. Smite ranks: 585, 591, 598, 984, 1004, 6060, 10933, 10934, 25363, 25364.
- Its own `mana` indicator and `ManaUpdate` are removed.
- Version 0.2.0. **Released together with Core 0.7.0** (builder's call): with Core 0.6.0 the Priest 0.2.0 module would have no mana indicator. Priest has never been on CurseForge, so no player has the mixed pair; no fallback and no version check.

## Tests

`tools/mana_test.lua`: cost read from both APIs and the mana entry picked; last cast spell wins, spec default before any cast, highest rank used; casts left text, `99+`, percent fallback when the cost is unknown; states; finish hint by target health, by low mana, WAND vs MELEE, player target hidden, secret health hidden; low mana text once per fight, fires at the pull when already low, never out of combat, fires again in the next fight, silent when switched off, silent for a module without `mana`; indicators appended under the module's name and key `Priest.mana` kept. `priest_test.lua` updated (its mana checks move to `mana_test.lua`).

## Versions

Core 0.7.0, Priest 0.2.0. `CHANGELOG.md`, `README.md`. `/bfa probe` gains `GetSpellPowerCost`.

## Left to the builder

- Exact settings window layout.
- Attack icon texture (spell 6603 icon or a fixed texture path).
