# Changelog

## Core 0.5.0, Rogue 0.4.0

Core 0.5.0
- Training reminder: counts spell ranks you can train now and old ranks still on your action bars. One chat line at login and on each level up, a number on the minimap button.
- Training window (`/bfa train`, shift click on the minimap button, or the Training button in the settings): ranks to train with cost, old ranks on the bars with a "keep low rank" choice, next ranks, nearest trainer.
- Floating text when you cast an older rank than the best one you know, at most once per fight (`/bfa oldrank on|off`, own checkbox in the settings).
- Find trainer: the game's waypoint on the nearest trainer of your class and faction, trainer icons on the world map.
- The spell list is read when you open any trainer of your class once. Trainers you visit are marked as confirmed.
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
