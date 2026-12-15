# Bajt's Fight Assist

Core addon plus small class modules that show fight-relevant state next to your target (WoW Forever, Interface 16001).

- `BajtFightAssist`: range engine, badge, indicator row, log, `/bfa` commands, module loader.
- `BajtFightAssist_Hunter`: Hunter module (ranged attack range, ammo, Hunter's Mark, aspect, pet).
- `BajtFightAssist_Rogue`: Rogue module (THROW IN RANGE, poison timers, Backstab readiness, combo points).
- `BajtFightAssist_Priest`: Priest module for every spec (range, Shadow Word: Pain, Vampiric Embrace, Inner Fire, Fortitude, Shadowform, mana, Mind Blast and Psychic Scream readiness, Shield / Weakened Soul and Renew on friends).

Spec and friendly targets (Core): the leading talent tree is read from the talent points (`/bfa spec auto|1|2|3` overrides it per character); indicators may belong to some trees only (`specs`) and to hostile targets, friendly players and pets, or both (`targets`). Design: `docs/plan-priest-module.md`.

Mana economy (Core, for class modules with a `mana` table: Priest): casts left with the current mana, a WAND / MELEE finish hint on nearly dead mobs or at low mana, LOW MANA floating text once per fight (`/bfa lowmana on|off|5-50`, `/bfa finish 5-50`). Design: `docs/plan-mana-economy.md`.

Training (Core, for class modules with a `training` table: Rogue, Priest): `/bfa train` window, chat reminder and minimap number for spell ranks to train and old ranks on the action bars, old rank or new rank waiting at the trainer floating text once per fight (`/bfa oldrank on|off`), Find trainer opens the world map on the nearest trainer able to teach your waiting ranks (blinking red ring), trainer icons on the world map. `/bfa probe` lists which client functions are available. Design: `docs/plan-trainer-ranks.md`.

Rules: show only what is known to be true and current (unknown is hidden), and write all diagnostic data to the log in SavedVariables.

Tools (`tools/`): `check.py` (TOC rules, Lua compilation, offline range tests), `package.py` (zip per addon), `install.py --addons-dir DIR [--apply]`, `generate_icons.py [--check]` (addon list icons), `curseforge_upload.py plan|upload` (CurseForge files of the projects; the Priest project does not exist yet; token from `../curseforge/.env`).
Release notes: `CHANGELOG.md`.

GitHub releases and CurseForge packages are the same thing: a release `v<version>` exists exactly when a package was published on CurseForge, with the same ZIPs. Changes and fixes between two releases (tools, documentation, repairs that are not yet packaged) are marked with plain tags that are not releases, for example `tools-2026-11-23`.
Design and plan: see `plan-bajt-fight-assist.md` in the original `target-ranger` repository.
