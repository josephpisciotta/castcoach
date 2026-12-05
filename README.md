# CastCoach

A World of Warcraft: Forever addon that measures how you cast and tells you, in plain language, what to change. It works for every class and goes deepest for mages, where the advice follows your current talent build.

Target client: WoW Forever 1.60.1 (`## Interface: 16001`).

## What it shows

- **Overview** — cast uptime, casts per minute, cancelled casts, enemy interrupts, pushback, rejected key presses, damage per second, and the three changes worth making first.
- **Spells** — every spell you cast: share of casts, average cast time, cancels, damage.
- **Coach** — the full list of recommendations, most important first, plus what is already going well.
- **Talents** — your build (for example `0/31/20`) and exactly which talents switched on which advice.
- **Combat pill** — a small live readout of cast uptime while you fight.

Each page can look at the last fight, the current session, or everything recorded for the character.

## How the advice follows your talents

The addon reads your talents from the game's trait system at login and whenever they change. The tree with the most points decides which spells should carry your fights, and individual talents switch rules on and off. A few examples for a mage:

| Talent | What the coach starts checking |
| --- | --- |
| Most points in Fire, Frost or Arcane | That the tree's core spells make up most of your casts |
| Improved Scorch | That Scorch is actually being cast to keep the debuff up |
| Heating Up | That instant Pyroblast procs are spent, and how fast |
| Fingers of Frost, Shatter | That Ice Lance is used on procs and frozen targets |
| Presence of Mind | That it is paired with your longest cast, not a short one |
| Combustion, Arcane Power, Icy Veins | How often they were used against how often they were ready |
| Burning Soul, Ice Barrier | Pushback advice that names the tool you have |

Respec and the advice changes with you. Other classes get the general coaching (uptime, cancels, interrupts, pushback, rejected casts, movement, cooldown use for any talented ability, unspent points).

## Using it

| Command | Does |
| --- | --- |
| `/cc` or `/castcoach` | Open or close the window |
| `/cc tips` | Print the top three recommendations to chat |
| `/cc hud` | Turn the combat pill on or off |
| `/cc theme dark` / `/cc theme light` | Switch the colour theme |
| `/cc scale 1.3` | Make the window and combat pill bigger or smaller (0.6 to 2) |
| `/cc font` | Switch between the addon's font and the game's own |
| `/cc reset` | Clear this session (`/cc reset all` also clears saved history) |

The window is also in the addon menu on the minimap. Drag it by its header; Escape closes it.

The look is dark and high-contrast: near-black surfaces, white bold type, one green accent, rounded chips. Text is set large on purpose, because the game scales its interface down on high-resolution displays. If it is still small for you, raise it with `/cc scale`.

## Install

```bash
tools/install.sh
```

That copies `CastCoach/` into `World of Warcraft/_forever_/Interface/AddOns/`. Pass your World of Warcraft folder as an argument if it is not in `/Applications`. Restart the game the first time; later updates only need `/reload`.

## What it can and cannot see

WoW Forever does not let addons read the combat log, so CastCoach is built on what the client does allow:

- **Your own cast events** — starts, completions, cancels, interrupts, pushback, channels and failures. These drive nearly every statistic.
- **Spell highlight events** — how procs are detected (buff data is hidden in combat).
- **The built-in damage meter** — damage totals are read from it once a fight ends. If it is off or has no data, the damage column stays empty and everything else still works.
- **Mana** — sampled when a fight ends, since it is hidden during combat.

Spell and talent rules for the mage are matched by English names, so the mage-specific advice needs an English client.

## Support

CastCoach is free and stays free. If it helped your casting and you want to say thanks, you can leave a tip on [Ko-fi](https://ko-fi.com/shiotta).

## Development

```
CastCoach/          the addon (this folder is what gets installed)
  Core.lua          events, saved variables, slash commands
  Tracker.lua       turns cast events into per-fight statistics
  Stats.lua         counters and derived numbers
  Spells.lua        spellbook, cooldowns, global cooldown
  Talents.lua       talent build from the trait system
  Damage.lua        post-fight damage from the built-in meter
  Advisor.lua       rule engine and the class-agnostic rules
  Data/Mage.lua     mage rules, keyed to talents
  Theme.lua UI.lua HUD.lua   the interface
tests/              test suite and a strict mock of the client
tools/              install script, texture generator, API tools
```

Run the tests (needs LuaJIT, which speaks the same Lua 5.1 as the game):

```bash
luajit tests/run.lua
```

```bash
python3 tools/check_api.py
```

The mock client only allows functions, events, enums and widget methods that appear in Blizzard's own API documentation for the target build (`tests/api_index.lua`, generated by `tools/build_api_index.py` from the `forever` branch of [wow-ui-source](https://github.com/Gethe/wow-ui-source)). Calling something the client does not have fails the tests. `tools/check_api.py` does the same check statically over every global the addon reads.

The addon bundles Source Sans (Adobe, SIL Open Font License 1.1) in `CastCoach/Media`; see `FONT-LICENSE.txt` there. The game loads addon fonts on first use and refuses the request that triggers the load, so `Theme.lua` preloads them and retries.

To add another class, copy the shape of `Data/Mage.lua`, register it with `Advisor:RegisterClass("CLASSFILE", data)`, and list the file in `CastCoach.toc`.

## Licence

CastCoach is free and released under the [MIT licence](LICENSE). The bundled Source Sans font files keep their own licence, the SIL Open Font License 1.1 (`CastCoach/Media/FONT-LICENSE.txt`).
