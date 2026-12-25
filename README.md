# Xn's Warlock Sim

A Warlock DPS simulator **inside the game**, for World of Warcraft: Forever. It reads your character — talents, race,
demon and the spell numbers on your character sheet — plays a few hundred fights in the background and shows your DPS,
what each spell contributes and what each stat is worth to you.

**Download it on [CurseForge](https://www.curseforge.com/wow/addons/xns-warlock-sim)** (or from the
[Releases page](https://github.com/XNWLK/WarlockSIMAddon/releases) here).

> Built for the WoW: Forever client (interface 16001). What changed in each version:
> [changelog](CHANGELOG.md).

## At a glance

- **Sim your character:** your DPS with its margin, a bar per spell (casts, crits, misses), Life Taps, lowest mana and threat.
- **Stat weights:** what hit, crit, haste, Intellect and Spell Pierce are worth in spell power for your build.
- **What if:** +10 spell power, +1% hit, +1% crit, +1% haste or +20 Intellect in one click, or any change you type in.
- **What is each buff worth to me?** Every raid buff, boss debuff, flask, food, elixir, oil and potion in one list, with the DPS
  it is worth to you with your own gear: what to pay for, what to ask for.
- **Rank the builds:** every ready build of the sim played with your gear, in order; your own character is in the list in gold.
- **Sim an item:** Shift + right-click an item in your bags, on your character sheet, at a vendor or in a loot window — how
  much DPS it would gain or lose you against what you wear. A worn item is simmed against an empty slot.
- **Sim my bags:** one button, and every item in your bags that you can wear is simmed and listed, best first.
- **Loot rolls:** the answer stands beside the Need / Greed popup by itself (can be switched off).
- **Numbers on your character sheet:** over every item, the DPS it is worth to you; above the weapons, the DPS your
  character sims at.
- **Trinkets and weapon enchants:** known trinkets (Talisman of Ephemeral Power, Zandalarian Hero Charm, The Black Book and
  more), main-hand enchants like Revelation and the Blade of Eternal Darkness's proc count in the fight.
- **The helper** (off by default): in any fight — raid bosses, dungeons, the open world — a small bar shows the spell the
  sim would cast next, the two after it, cooldowns to use with it and the seconds your target has left — and the rotation
  follows that time.
- **History:** the last 10 bosses you killed, how close you came to the sim in the same time, and what cost you the most. *Progress* shows whether you get better on each boss.
- **Codes:** settings and build codes from the website go in and out; *My gear* sends everything you wear to the
  website's gear builder.
- **Your settings:** the website's presets (Default, Self-buffed, Full buffs) or your own raid buffs, debuffs on the boss and
  consumables; fight length, 1 to 3 targets, precast, movement, latency and more, as on the website.

## One of three

| | |
|---|---|
| **Xn's Warlock Sim** (this addon) | The simulator in the game, with your own character. |
| [Xn's Forever Warlock Sim](https://xnwlk.github.io/WarlockSIM/) ([source](https://github.com/XNWLK/WarlockSIM)) | The simulator as a website: every setting, the build editor, charts, comparisons, the fight log, and how each number is calculated. |
| [Forever Warlocking](https://xnwlk.github.io/ForeverWarlocking/) ([source](https://github.com/XNWLK/ForeverWarlocking)) | A 3D practice room in the browser: you press the buttons yourself against training dummies and are measured against the simulator. |

All three use the same data and the same rules. Every fight the addon plays gives the same damage, to the last digit,
as the website's engine with the same settings. The rules themselves are described in the website's
[rule book](https://github.com/XNWLK/WarlockSIM/blob/main/MECHANICS.md).

A way to use them together: sim your character here, take the build to the website with a code to look closer, then
practise its priority list in Forever Warlocking — it reads the same build and settings codes.

## Install

1. Install it from [CurseForge](https://www.curseforge.com/wow/addons/xns-warlock-sim) (with the CurseForge app, or
   download the file there), or download `WarlockSim-x.y.z.zip` from the newest entry on the
   [Releases page](https://github.com/XNWLK/WarlockSIMAddon/releases).
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns`, so that there is a folder `AddOns\WarlockSim`.
   (To update, unzip over the old folder. The CurseForge app does this step for you.)
3. Restart the game and tick **Xn's Warlock Sim** in the AddOns list.
4. Type `/wsim` or click the minimap button to open the window; Escape closes it. Key bindings for opening it and for simming your
   character are in the game's Key Bindings, under AddOns.

## What it does

The window has a menu down its left side, one page for each job; each page keeps its own result. Drag the title to move
the window, and its bottom right corner to make it bigger or smaller. It opens on the page you used last. The first time, My DPS shows three short steps to your first result.

| Page | |
|---|---|
| **My DPS** | *Sim* reads your character (out of combat) and plays the fights: your talents, race, demon, sacrificed demon and your spell power, hit, crit, haste, Intellect, Spirit, Stamina, mana per 5 s and Spell Pierce from the game. Opening the window reads it too. The order of your spells (*Rotation*, the priority list) is taken from the ready build closest to your talents, or from one you pick. Your numbers are in a table (the character sheet, and what the sim counts as your gear), and what each stat is worth in spell power is a table under the result; hover the line under your name for what the addon noticed. |
| **What if** | Your character with +10 spell power, +1% hit, +1% crit, +1% haste or +20 Intellect in one click, or any change you type in under *Your own change* (a minus for less): the change in DPS, the spells it comes from and what one point is worth. Both sides play the same fights. |
| **Items** | The last 10 items you simmed, newest first, with their answer; click one to sim it again. *Sim my bags* sims everything in your bags you can wear and lists it best first. Also: the numbers on your character sheet on or off, the click that sims an item, how many fights it plays, and loot rolls simmed by themselves on or off. |
| **Builds** | *Rank builds* plays every build of the website with **your** gear numbers and puts them in order — which build is best for your gear. Your own character, with the talents you have now, is in the list in gold. Click a build for its spells; *Use this rotation* makes its priority list yours. |
| **Raid setup** | The website's three presets — *Default*, *Self-buffed*, *Full buffs* — or your own raid buffs, debuffs on the boss and consumables (each list opens with a click). *What is each buff worth to me?* plays your character with and without each of them and lists the DPS (with its +-): what you would lose without a ticked one, what you would gain with one that is not ticked; a flask, oil or food you do not use is compared in place of the one you do. It takes one to a few minutes; Stop keeps what is done, and the tick boxes show the numbers in their tooltips until you change your settings or gear. The fight: length, 1–3 targets, when cooldowns and trinkets are used, boss type and zone; under *More fight settings* precast, movement, hits taken and latency. |
| **History** | Your last 10 raid boss kills (world bosses too, no dungeon bosses; wipes are not kept). Open the page and they are simmed with your character and Raid setup as they were then, for the same time. Click a kill: your percentage of the sim, a second one against the sim with only the buffs you really had, what it cost you (biggest mistake first), DoT uptimes, Life Taps, casts and damage per spell beside the sim's. Your damage comes from the game's own damage meter, so it has to be on. *Progress* (under the list) keeps a few numbers of each simmed kill, also when it has dropped out of the last 10 (the last 30 kills of each boss, your best ones always; not kills without your DPS because the damage meter was off, nor fights under 15 seconds): per boss your latest and best percentage, your best DPS and whether the latest kill was better or worse than the ones before; click a boss for a bar per kill. Kills that drop out of the last 10 before you open the page wait for their sim (up to 25 more), so a long raid evening is not lost. |
| **Codes** | Paste a settings code or a build code from the website, or make one to open there (*My settings*, *My build*). *My gear* makes a gear code of everything you wear (items and enchants) for the website's gear builder. Loaded builds are listed, each with a *Remove* button. *Bug report* makes a short text to paste into Discord. |
| **Options** | Number of fights, stopping early once the result is exact enough, stat weights on or off, how much of each frame the sim may take, the helper bar (on, where it works, where it sits, its size, transparency and how many spells it shows), the minimap button. |

**The helper** (off by default; Options, or `/wsim helper`): in a fight a small bar shows the spell the sim would cast
next with your character, the two after it, cooldowns to use with it and the seconds your target has left. *Helper works*
(Options) is *Everywhere* (raid bosses, dungeons, the open world) or *Raid bosses only*. The time comes from how fast your
target loses health — on a raid boss leaning on the fight length (Raid setup) for the first seconds, elsewhere on a first
guess from its health and your DPS — and the sim's priority list plays with it (DoTs that no longer pay off, Death Coil at
the end, Life Tap by the time left, the execute phase at the target's real health). On a short fight it also skips what
would not pay off: a cast that cannot end before the target dies, Bane of Doom, Curse of the Elements outside raids, Life
Tap while your mana still pays the next spell; right before the target dies it shows an instant finisher (Shadowburn,
Death Coil, Conflagrate) or that it is too late for a cast. A new target is followed at once (its own health and your DoTs
on it). It reads the target's health, your mana, your buffs and the target's debuffs from the game; should the game hide
one of them from addons, it follows your own casts instead. *Move the bar* (Options) or `/wsim helper move` places it.
*Size* (60% to 200%), *Transparency* and *Spells shown* (only the next one, or one or two more) change its look at once, also in
a fight; *Default look* takes that back.

The result shows DPS with its margin, a bar per spell (hover for casts, crits and misses), the stat weights in spell
power, Life Taps, lowest mana and threat.

### Numbers on your character sheet

Open your character sheet: over every item you wear there is a small number, the **DPS that item is worth to you** —
your character as it is against the same character with that slot empty — and above the weapon slots the **DPS your
character sims at**. One glance shows which pieces carry you and which slot is weak.

The numbers are worked out in the background, a little each frame, one item after the other, only while the sheet is
open and you are not fighting (closed or in combat the work waits and goes on later), and again when your items,
talents or the sim's settings change. A sim you start yourself always goes first. A demon that is away for a moment
(dead, or sent away) does not start the work again: the numbers for your usual setup stay.
Green is a real contribution; grey means the item gives nothing the sim counts, or less than the run can tell apart.
The small **sim: on / sim: off** beside the total on the sheet switches them off and on; the Items page does too, or
switches off only the numbers over the items (the total stays).

### Sim an item

**Shift + right-click an item** — in your bags, on your character sheet, at a vendor, in a loot or quest window. A small panel
opens at the mouse and plays your character as it is, and again with that one item in place of the one you wear in its
slot, and tells you the difference in DPS — for a ring or a trinket against each of the two you wear. The same fights
are played on both sides, so even small differences show. It also lists what changed ("+14 spell power, -1% hit") so
you can see what was counted.

- **An item you are wearing** is simmed against an empty slot: the panel says what the item is worth to you.
- **An item link in chat:** click it, and under the window that opens there is a **Sim this item** button.
- **An item that drops for a roll:** beside the Need / Greed popup there is a small **Sim** button (the popup's item
  icon only takes left clicks, so the right-click does not work there). Out of combat the item is simmed by itself and
  the answer stands on that button ("+12 DPS", "-5 DPS", "about the same"); a roll that comes in a fight is simmed right
  after it (up to a minute later if you changed your gear since: your procs have to be gone first). *Sim loot rolls by
  itself* on the Items page switches this off.
- **Everything in your bags:** *Sim my bags* on the Items page (not in combat) sims every item you can wear now against
  what you wear, in the same way, and lists them best first: what is better is open, the rest folded below. Hover an item
  for its details, click it for the item panel. A sim you start yourself goes first; the bags go on after it. When you
  change your gear or a setting meanwhile, the rest is not simmed: press *Sim again*. Each number is for that one item:
  two of them together can give a little more or less than their sum.
- **Set pieces in your bags:** pieces that give a set bonus only together are simmed together too, after the items. They
  stand at the top of the list ("Demonheart Raiment, 4 pieces"), one line for each bonus your bags can reach with two or
  more of them; hover it for the pieces, what comes off, and how much of it is the set bonus.

Enchants are left out on both sides, so two items are compared as they are. When the new item or the one it replaces has an
enchant, a second number follows with the enchants as they are now. When the item starts or ends a set bonus, the panel shows the item alone, the set
bonus and the total. An effect the sim knows goes with its item, whatever slot it is in: the new item's is played in the
fight, and that of the item it replaces is taken out. Any other "Use:", "Equip:" or "Chance on hit:" effect is not simulated,
and the panel names it.

The click can be changed on the Items page ("Sim an item with": Alt + right-click, Alt + left-click and others, or off) if
Shift + right-click is taken by another addon or gets in your way.

| Command | |
|---|---|
| `/wsim` | Opens or closes the window (`/warlocksim` works too). |
| `/wsim read` | Reads your character. |
| `/wsim minimap` | Shows or hides the minimap button. |
| `/wsim helper` | The helper bar on or off; `/wsim helper move` lets you drag it where you want it. |
| `/wsim test` | Plays 10 fights and compares them with the website's engine: the maths check. |
| `/wsim report` | Opens a bug report to copy (Ctrl+C) and paste into Discord: versions, your numbers, talents, items (by number), settings, the last result and the last error. No character, realm, guild or player names. What finds no room is named at its end. |
| `/wsim dump` | Saves what the game returned when your character was read (for bug reports). |
| `/wsim stop` | Stops a running sim. |
| `/wsim blocked` | Lists actions of this addon the game blocked, if any (for bug reports). |
| `/wsim perf` | Measures for 30 s what the addon costs: milliseconds per frame for its parts (without clicks and timers), your frame rate, its memory. Fight or sim something meanwhile; typed again it ends earlier. Nothing is measured at any other time. |

## Good to know

- **Warlocks only.** On any other class the addon does not load; a line in chat at login says so.
- **Not in combat.** The Forever client hides your numbers from addons while you fight, so your character can only be
  read out of combat. Sims can run at any time.
- **Kept over a reload.** The character you read last and the numbers on your character sheet are kept per character,
  over a `/reload` and the next login. *Sim* reads your character again (out of combat), so a change of items or talents is
  always in it.
- **Your numbers are read as they are.** Raid buffs the addon recognises on you are taken off again, so that Raid
  setup alone decides which buffs the sim uses. Anything else that is on you while reading — a flask, food, a weapon stone
  or oil — stays inside your numbers and counts as gear. My DPS lists what it found (hover the line under your name).
  World buffs (Rallying Cry of the Dragonslayer, Songflower Serenade, Spirit of Zandalar and the others) are taken off
  as well and are not counted; Warchief's Blessing / Might of Stormwind counts only when you tick it in Raid setup.
- **Level 60.** The sim plays level-60 spells against a level-63 boss. Below level 60 the DPS shown is what a level 60
  Warlock with your numbers would do, not what you do now; item and stat comparisons still give a rough idea (hit counts
  for more there than against enemies of your own level).
- **Speed.** The game gives addons one processor core, shared with the game itself, and no background threads — an addon
  cannot use more cores. Fights are played a few milliseconds per frame. "While simming" (Options) decides how
  many: "Automatic" (quick while you are out of combat, gentle while you fight), "Stay smooth", "Sim faster" or
  "Fastest". The DPS is shown as soon as it is known, the stat weights follow; and a sim asked for again with nothing
  changed is answered at once. "Stop early" (on by default) ends a sim once its result is exact enough; comparisons,
  which play the same fights on both sides, often need only a few dozen. Fewer fights are quicker and less exact (the
  "+-" behind the DPS says how exact).
- **On the website, not in the addon:** the build editor, charts, comparing runs, the fight timeline and log, share
  links (settings codes and build codes do work here).

## For maintainers

The addon holds a copy of the simulator's data (`WarlockSim/Data.lua`, generated) and a line-by-line port of its engine
(`Engine.lua`, `Sim.lua`). With the simulator's folder next to this one:

```
cd tools
npm install                 # once: the Lua runner the checks use
node gen-data.js            # data from the simulator -> WarlockSim/Data.lua
node gen-expected.js        # exact results for the in-game self-test -> WarlockSim/Expected.lua
node check-all.js           # every check; "full" for the long engine comparison
```

`node arena-server.js` opens a practice page at http://localhost:8642: the addon's real code against a practice boss, to
try the helper bar in a browser (build, race, raid damage, what the game hides, auto-play; a raid boss, dungeon trash, open
world trash or a dungeon boss). `check-helper.js` plays a fight per build with it, and packs of trash.

`check-engine.js` plays the same fights in both engines and compares damage, casts, crits, mana, health and threat per
spell. A changed fight rule in the simulator has to be carried into `Sim.lua` / `Engine.lua` by hand; the check fails
until it is.

## License

Copyright (c) 2026 XNWLK and contributors. This project is free software under the GNU General Public License, version 3
(GPL-3.0): you may use, change and share it, and a version you share must come under the same license, with its source
code. The full text is in [LICENSE](LICENSE). It comes without any warranty.

The Sim button on the loot rolls of EllesmereUI and ElvUI was made by [n0n0man](https://github.com/n0n0man) and is
included under the same license. The game's names, tooltip text, icons and data are not covered by it.

## Notice

World of Warcraft and Warcraft are trademarks of Blizzard Entertainment, Inc. This is a fan project, not affiliated
with or endorsed by Blizzard. Spell names, values and icons belong to their owner.
