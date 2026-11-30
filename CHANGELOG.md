# Changelog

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
