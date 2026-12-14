# Priest module and spec detection: design

Status: approved 2026-12-14, implemented (Core 0.6.0, Priest 0.1.0), awaiting in-game check.

## Intent

The player wants a Priest module with "all features and indicators needed", like the Hunter and Rogue modules. Priests play very differently (Shadow solo, Holy or Discipline healing, hybrids), and the addon cannot know in advance which. The player's answer: read the talent points to see what the character plays, and make that work for every class and module, not only the Priest.

The work is two pieces, built in this order:

1. **Core: spec detection and friendly-target indicators.** Generic, used by any module.
2. **Priest module** (`BajtFightAssist_Priest`), built on top of piece 1.

## Goals

- Core works out the character's leading talent tree from the points spent, at login and whenever talents change, for any class.
- An indicator can declare the trees it belongs to; Core hides it while another tree leads.
- An indicator can declare that it is for friendly targets, hostile targets or both; the indicator row also appears while a living friendly unit is targeted.
- A Priest module covering the range badge, self buffs, damage over time tracking, healing helpers for a friendly target, the trainer finder and rank reminder.
- Hunter and Rogue keep behaving exactly as today.

## Non-goals (this version)

- Range badge for friendly targets (heal range). The badge stays hostile only; the friendly row sits by the target frame.
- Party or raid frames, a list of who is missing a buff in the group, mouseover healing. Only the current target is watched.
- Tagging Hunter and Rogue indicators with specs. They get the spec in the log and in `/bfa modules`, nothing changes on screen.
- Health numbers of friendly targets. The Hunter logs show unit health can be a secret value at all times; a health display would often be wrong or missing.
- Uploading the new addon to CurseForge. The player must create the CurseForge project first; the upload is a separate step following the CurseForge release rules.

## Anti-goals (a failure even if it technically works)

- An indicator that claims something is true when the client did not say so. Tracked state (from own casts while auras are hidden) is labelled "tracked" in the tooltip, like the Hunter module does.
- Hiding an indicator because of a spec guess the player cannot see or correct. The detected spec is visible (`/bfa modules`, settings window) and can be overridden.
- Breaking the installed Hunter 0.4.5 and Rogue modules, or requiring an API change.
- Indicators in the friendly row for a hostile-only module (Hunter and Rogue rows must not appear on friendly targets).

## Constraints found in the code

- **API stays 1.** `RegisterModule` and the loader accept only `apiVersion == 1`, `check.py` asserts it. New indicator fields (`specs`, `targets`) are optional; an older Core ignores them. Because an older Core would then run friendly indicators on hostile targets, every Priest friendly indicator also checks `UnitCanAssist("player", unit)` itself and returns nil otherwise.
- Auras are hidden from addons in combat (secret values). The Hunter module solves this by tracking from `UNIT_SPELLCAST_SUCCEEDED` per target GUID, correcting from real aura data whenever it is readable. The Priest module uses the same pattern.
- Indicator `Update(unit)` returns `state, icon, text, tip`; nil hides it. The Driver runs it every 0.25 s inside `pcall`; an error means "unreadable now".
- `Driver.UpdateIndicators` today requires `UnitCanAttack("player", "target")`. That is the only place the friendly row needs to open up.
- `UI.PlaceMain` already falls back to the target frame when no badge is shown, so a friendly target (no badge) gets the row next to the target frame. Exception: with `anchor = "nameplate"` the main row is skipped and the plate row needs the hostile-only plate badge, so a friendly target would show nothing. **Decision (builder's call): for a friendly target the main row is always used, placed by the target frame, whatever the anchor.** `UI.ShowIndicators` gets a `friendly` flag for this.
- New addon folders are picked up by `tools/common.py`, `check.py`, `package.py` and `install.py`. `generate_icons.py` needs a `priest` emblem entry, `curseforge_upload.py` a project ID once the project exists.
- Offline tests in `tools/*_test.lua` under LuaJIT with stubbed client functions.
- WoW Forever spell IDs run up to The Burning Crusade ranks (Rogue Backstab rank 10 is 26863), so Priest rank lists include TBC ranks.

## Approaches considered (spec detection)

| Option | What it is | Trade-off |
|---|---|---|
| **A. Talent points (chosen)** | Core reads points per tree with `GetTalentTabInfo`, the leading tree is the spec; indicators declare their trees | Same for every class, honest for hybrids. Below a few points there is no spec yet, then spec-tagged indicators show for everyone |
| B. Signature spells | Shadowform known means Shadow, and so on | No talent API needed, but only recognises 31-point builds and needs a hand list per class |

The player chose A. B is the fallback if `GetTalentTabInfo` is missing in WoW Forever (see below).

## Part 1: Core

### Spec detection (`Spec.lua`, new, logic without frames)

- `GetNumTalentTabs()` and `GetTalentTabInfo(tab)`; the points spent are read from the return values. Classic returns `name, icon, pointsSpent, background`; newer clients return `id, name, description, icon, pointsSpent, ...`. The reader tries the classic layout (3rd value numeric) first, then the newer one (5th value numeric), and logs the raw returns once at login so the layout on WoW Forever is confirmed from the log.
- Result: `BFA.spec = { tab = <index or nil>, name = <tab name or nil>, points = { n1, n2, n3 }, source = "talents"|"spells"|"override"|"none" }`.
- **Leading tree rule:** the tab with the most points, if it has at least 5 points and strictly more than every other tab. Otherwise `tab = nil` (no spec yet, or an even hybrid).
- **Fallback (option B):** if the talent functions are missing or error, a module may give `specSpells = { [tab] = { spellID, ... } }`; the first tab with a known spell wins, `source = "spells"`.
- **Override:** `/bfa spec auto|1|2|3` stores `db.specOverride[<realm-name>]` (per character). `auto` removes it. With an override, `source = "override"`.
- Recomputed at `PLAYER_LOGIN` (after modules registered), `CHARACTER_POINTS_CHANGED`, `PLAYER_TALENT_UPDATE`, `SPELLS_CHANGED` (only events the client knows are registered, as Training does), not during combat (dirty flag, recompute on `PLAYER_REGEN_ENABLED`).
- Every change is logged: `SPEC Shadow 5/0/31 source=talents`.
- Tab indices are used everywhere, not names (names are localized). The module gives display names only for the override help and the settings label.
- `GetNumTalentTabs`, `GetTalentTabInfo` are added to the `/bfa probe` list.

### Indicator fields (both optional)

```lua
{ id = "renew", title = "Renew", order = 40,
  specs = { 1, 2 },          -- talent tabs this indicator belongs to; nil = every spec
  targets = "friendly",      -- "hostile" (default) | "friendly" | "any"
  Update = RenewUpdate }
```

- **Shown when:** enabled by the player, AND (`specs` is nil, OR `BFA.spec.tab` is nil, OR `BFA.spec.tab` is in `specs`), AND the target kind matches `targets`.
- Target kind: hostile = living and `UnitCanAttack`; friendly = living, `UnitCanAssist`, and a player or a player's pet (`UnitIsPlayer` or `UnitPlayerControlled`), which includes targeting yourself. **Friendly NPCs (vendors, guards, quest givers) get no row** (builder's call, approved with this document): otherwise every NPC you click would show Renew and buff warnings. A unit that is neither (neutral NPC you cannot attack, dead unit) shows no row, as today.
- A module may also give `specNames = { "Discipline", "Holy", "Shadow" }` for display.

### Driver change

`UpdateIndicators` accepts a living target that is hostile or friendly, works out the kind once per tick and skips indicators whose `targets` or `specs` do not match. Logging stays per indicator as today. Hidden by spec or kind is not logged per tick (it is not a state change of the indicator).

### Visible spec

- `/bfa modules` adds a line: `Spec: Shadow (5/0/31, talents)` or `Spec: none yet (2/0/0)`.
- Settings window: one read-only line with the same text, and the override drop-down if it fits the layout (builder's call: a drop-down or a cycling button).
- `/bfa debug` prints for each indicator also `hidden (spec)` or `hidden (target kind)`.

## Part 2: Priest module

Folder `BajtFightAssist_Priest`, TOC like Hunter (`X-BFA-Class: PRIEST`, `LoadOnDemand: 1`, `Dependencies: BajtFightAssist`, version 0.1.0). Tabs: 1 Discipline, 2 Holy, 3 Shadow.

### Range badge

Primary probes (first known wins): Smite (585), Mind Blast (8092), Shadow Word: Pain (589), all 30 yd; Shoot (wand, 5019) 30 yd. Secondary: Mind Flay (15407, 20 yd), Psychic Scream needs no target and is not a probe. Fallback range 0 to 30 yd. Label stays the default "IN RANGE". Exploration probes (logged only): Holy Fire (14914), Mana Burn (8129), Mind Soothe (453), Shackle Undead (9484).

### Tracking (hidden auras)

Same pattern as the Hunter module: on `UNIT_SPELLCAST_SUCCEEDED` (player) store per target GUID what was cast and when; whenever auras are readable, the real aura wins and corrects the tracked state; when the tracked time runs out the state becomes "expired". Spells are matched by name (all ranks share the name). Tracked durations, adjustable in module defaults and learned from the log like `markDuration`:

| Spell | Default duration | Note |
|---|---|---|
| Shadow Word: Pain | 18 s | +3 s per point of Improved Shadow Word: Pain; the real aura corrects it |
| Vampiric Embrace | 60 s | |
| Renew | 15 s | |
| Power Word: Shield | 30 s | the shield may break early; only the aura can say so |
| Weakened Soul | 15 s | starts with every Power Word: Shield cast on that GUID |

The cast target GUID comes from the current target at cast time (as the Hunter module does). Casts on a unit other than the target (mouseover, self-cast by modifier) are therefore not tracked; logged as a known limit.

### Indicators

All return nil when the spell is not learned. "Self" indicators read the player's own auras.

| id | Title | targets | specs | What it shows |
|---|---|---|---|---|
| `innerFire` | Inner Fire | any | all | On you: ok with charges as text; missing: warn "!" |
| `fortitude` | Power Word: Fortitude (you) | any | all | Missing on you: warn "!"; present: hidden (no clutter) |
| `swp` | Shadow Word: Pain | hostile | all | On target: ok, time left when known; missing: warn |
| `ve` | Vampiric Embrace | hostile | 3 | Same as `swp`, only when Vampiric Embrace is learned |
| `shadowform` | Shadowform | any | 3 | Missing while learned: warn "!"; on: hidden |
| `mindBlast` | Mind Blast ready | hostile | all | Shown ok only while off cooldown, usable and target in range (like Backstab readiness) |
| `scream` | Psychic Scream ready | hostile | all | Shown ok only when off cooldown and the target is within about 10 yd by `CheckInteractDistance(unit, 3)` (tooltip says "target within about 10 yd"; the scream radius is 8 yd). If that check is missing, errors or is secret, the indicator is hidden. The range engine cannot help: CLOSE only exists for probes with a minimum range, and the Priest badge never shows MELEE (builder's call) |
| `mana` | Mana | any | all | Percent text; warn below 30 %, bad below 15 %; hidden at 100 % out of combat and when the value is secret |
| `shield` | Power Word: Shield | friendly | all | Weakened Soul on target: bad with seconds left ("cannot shield"); shield on: ok; neither: hidden |
| `renew` | Renew | friendly | 1, 2 | On target: ok with time left; missing: warn |
| `friendFort` | Fortitude on target | friendly | all | Target missing Fortitude (any rank, also Prayer of Fortitude): warn; present: hidden. Out of combat only (auras are hidden in combat) |
| `innerFocus` | Inner Focus ready | any | 1 | Learned and off cooldown: ok; otherwise hidden |

**Self buffs while your auras are hidden (combat), builder's call:** Shadowform comes from `GetShapeshiftForm()` when it is readable (form index above 0 means on), so it needs no tracking. Fortitude (30 min) keeps the last seen or cast state, labelled "tracked". Inner Fire keeps the last seen or cast state labelled "tracked" but **without a charge count**, because charges are used up in combat and an old count would be false. A cast of either spell during combat sets them to tracked ok. Death and loading screens reset them to unknown (hidden), as in the Hunter module.

Colours use the existing `ok`, `warn`, `bad`. Cooldowns use `GetSpellCooldown` (or `C_Spell.GetSpellCooldown`) inside `pcall`; a secret or missing value hides the indicator. Mana uses `UnitPower("player", 0)` and `UnitPowerMax`; a secret value hides it.

On plate (`onPlate = true`) by default: `swp`, `mana`. The rest only in the main row; the player can change it as for other modules.

### Training

`training = { class = "PRIEST", trainers = { ... } }`: Priest trainers of both factions, capital cities first, from memory like the Rogue list, all unconfirmed until visited (Stormwind Cathedral, Ironforge Mystic Ward, Darnassus Temple of the Moon, Northshire, Coldridge, Shadowglen, Goldshire/Kharanos where present; Orgrimmar Valley of Spirits, Undercity, Thunder Bluff Spirit Rise, Valley of Trials, Deathknell, Brill, Razor Hill, Camp Narache). TBC cities (Exodar, Silvermoon) are included only if the client knows the map IDs; unknown maps are skipped and logged by Core already.

`specSpells` fallback: Discipline 10060 (Power Infusion) and 14751 (Inner Focus), Holy 20711 (Spirit of Redemption) and 724 (Lightwell), Shadow 15473 (Shadowform) and 15286 (Vampiric Embrace).

### Artwork

`generate_icons.py` gets a `priest` emblem in the same style (a simple holy symbol drawn with the existing helpers; builder's design), `artwork/BajtFightAssist_Priest/` generated like the others. `check.py --check` keeps icons current.

## Tests

- `tools/spec_test.lua`: both `GetTalentTabInfo` layouts, leading tree rule (ties, under 5 points, clear lead), missing talent API with and without `specSpells`, override per character, no recompute in combat, indicator filtering by `specs` and `targets` in the Driver, friendly NPCs give no row, friendly row placed by the target frame in nameplate mode, Hunter and Rogue indicators unchanged on hostile targets and absent on friendly ones.
- `tools/priest_test.lua` (also: Inner Fire tracked state without charges, Shadowform from the form index, scream hidden when the distance check is missing): module registers, probes and trainers valid (as `rogue_test.lua`), each indicator with readable auras, hidden auras plus tracked casts, expiry, secret values, spell not learned; friendly indicators return nil on hostile units (older Core safety).

## Versions and release notes

Core 0.6.0 (spec detection, friendly row, `/bfa spec`), Priest 0.1.0. `CHANGELOG.md` and `README.md` updated. Install with `tools/install.py` after the change.

## Left to the builder

- Exact Priest spell ID rank lists (used only for "is it learned", any rank counts; matching is by name).
- Trainer NPC IDs and coordinates (unconfirmed by design).
- The settings window control for the override, and the Priest emblem drawing.
- Whether `Spec.lua` lives in its own file or inside `Core.lua` (own file preferred, testable offline).
