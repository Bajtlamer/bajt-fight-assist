# Changelog

## Core 0.7.0, Priest 0.2.0, - The game's own debuff icons on nameplates can be hidden ("Hide the game's debuff icons on nameplates" in the settings, `/bfa plateicons show|hide|auto`). Automatic: hidden when the class module asks for it (Priest), shown otherwise.

Hunter 0.4.6, Rogue 0.4.1

Core 0.7.0
- Casts left: the mana indicator shows how many casts your mana still allows, counted in the last spell you cast that costs mana (before your first cast: the class default for your talent tree). The tooltip shows the percent and the spell. Capped at 99+; when the client gives no spell cost, the percent is shown as before.
- Finish hint: WAND (wand equipped) or MELEE on a mob below 20 % health, or while your mana is below 20 %, so you do not spend mana on a nearly dead mob. Not shown on player targets.
- LOW MANA floating text when your mana drops below 20 %, in combat only, once per fight (also right at the pull when you start low).
- Settings window and commands: `/bfa lowmana on|off|5-50`, `/bfa finish 5-50`. Only shown for class modules that use mana.
- `/bfa probe` also lists GetSpellPowerCost.
- Missing buffs and debuffs are easy to spot: the icon turns grey with a red ring and a small red dot in the corner, while applied ones stay in full colour with their timer.

Hunter 0.4.6, Rogue 0.4.1
- No aspect, no pet and no poison use the new missing look (grey icon, red ring, red dot) with Core 0.7.0; with an older Core they look as before.

Priest 0.2.0 (released together with Core 0.7.0)
- Shadow Word: Pain, Vampiric Embrace and Renew show the seconds left ("13"), also in combat: counted from your cast, with the duration learned from the real aura (talents such as Improved Shadow Word: Pain). The game's own debuff icons on the nameplate are hidden by default, as they are no longer needed.
- The ring and number change colour as they run out: green, yellow under a third of the duration, orange under 15 % (recast now). Shadow Word: Pain: yellow under 6 s, orange under 3 s.
- Shadow Word: Pain, Vampiric Embrace, Renew, Inner Fire, Fortitude and Shadowform show the missing look when they are not up.
- Uses the Core mana indicator (casts of Flash Heal for Discipline and Holy, Mind Blast for Shadow, Smite before a spec) and the finish hint with your wand. Your show and nameplate choices for the mana indicator are kept.

## Core 0.6.0, Priest 0.1.0

Core 0.6.0
- Spec detection: the addon reads your talent points and works out which tree you play (the tree with the most points, from 5 points and a clear lead). Indicators made for one tree are hidden while you play another; with no clear tree yet, everything is shown.
- `/bfa spec auto|1|2|3` and a Change button in the settings window set the tree by hand for this character; `/bfa modules` and the settings window show the detected tree.
- Indicator row on friendly targets: class modules can now show indicators while you target a friendly player, a pet or yourself (not friendly NPCs). The row sits by the target frame, also when the badge is set to nameplate only. Hunter and Rogue indicators stay on hostile targets as before.
- `/bfa debug` says why an indicator is hidden (spec or target kind). `/bfa probe` also lists the talent functions.

Priest 0.1.0 (new, not on CurseForge yet)
- Range badge with Smite, Mind Blast, Shadow Word: Pain or your wand (30 yd).
- On you: Inner Fire with charges, Fortitude missing, Shadowform off (Shadow), mana in percent, Inner Focus ready (Discipline).
- On enemies: Shadow Word: Pain, Vampiric Embrace (Shadow), Mind Blast ready, Psychic Scream ready when the target is within about 10 yd.
- On friends: Power Word: Shield and Weakened Soul ("cannot shield yet" with seconds), Renew (Discipline and Holy), Fortitude missing (out of combat).
- During combat the game hides auras: the module keeps track from your own casts and says "tracked" in the tooltip.
- Priest trainer locations for the trainer finder (not confirmed until you visit them).

## Core 0.5.1

- Range badges, indicator rows and floating text no longer show through the world map; they hide while the map is open.
- The spell rank warning stays on screen longer (4 seconds) and is not replaced by range texts meanwhile; the same information is printed once in chat.
- The spell rank warning stays silent when the addon is switched off.
- Clearer name for its switch ("Spell rank warning in fights"), also at the top of the Training window.
- Settings window is wider, so the right column labels fit; Test closes it so the test texts are not hidden behind it.

## Core 0.5.0, Rogue 0.4.0

Core 0.5.0
- Training reminder: spell ranks you can train now and old ranks still on your action bars. A short table in chat at login and on each level up (spell, rank, level, cost), and a number on the minimap button.
- Training window (`/bfa train`, shift click on the minimap button, or the Training button in the settings): ranks to train with cost, old ranks on the bars with a "keep low rank" choice, next ranks, nearest trainer.
- Floating text, at most once per fight: when you cast an older rank than the best one you know, or when the next rank of the spell you cast waits at the trainer (`/bfa oldrank on|off`, own checkbox in the settings).
- Find trainer: opens the world map on the nearest trainer of your class and faction that can teach the ranks you are waiting for, and marks it with a blinking red ring. Trainer icons on the world map for all known trainers.
- The spell list is read when you open any trainer of your class once. Trainers you visit are marked as confirmed and remember which levels they teach.
- `/bfa probe` reports which client functions the training feature can use.

Rogue 0.4.0
- Rogue trainer locations for the trainer finder (not confirmed until you visit them).

## Core 0.4.7

- Size the range badge background to fit both lines of text for Rogue and Hunter.

## First release (Core 0.4.6, Hunter 0.4.5, Rogue 0.3.4)

Bajt's Fight Assist for WoW Forever (interface 16001): a core addon plus small class modules that show fight-relevant state next to your target and its nameplate.

Core 0.4.6
- Range badge with estimated distance brackets, indicator rows on the target frame and nameplate, `/bfa` settings window, minimap button, diagnostic log in SavedVariables.
- Addon list icon.

Hunter 0.4.5
- Ranged attack range, ammo, Hunter's Mark, aspect and pet indicators.
- Addon list icon.

Rogue 0.3.4
- THROW IN RANGE badge while Throw can be used, green MELEE ATTACK inside melee reach.
- Poison timers for both weapons, combo points coloured by count, Backstab readiness icon (shown only when Backstab can be used with a dagger in the main hand).
- Poison timers, Backstab and combo points are also shown next to the nameplate.
- Addon list icon.

Limits: standing behind the target cannot be read from the client, so Backstab readiness covers weapon, reach, energy and usability only. Combo point colours are still being tuned.

Install: unzip BajtFightAssist plus the class module you play into `Interface/AddOns`. Modules require the core.
