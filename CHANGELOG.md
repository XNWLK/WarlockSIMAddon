# Changelog — Xn's Warlock Sim

What changed in each version, newest first. Download a version from the
[Releases page](https://github.com/XNWLK/WarlockSIMAddon/releases).

## v0.24.0

A /reload is enough after updating. DPS numbers change: Fire Demo drops the most (about 29 DPS at the default settings), the other
builds hardly move. All of it comes from measured Forever combat logs, as on the website (sim v307).

**Changed**
- Your demon picks its next spell only every 0.81 s. An Imp's Firebolt goes out every 2.43 s, and every 1.62 s from about 23.5% haste
  on (your haste and the world buff together). Just below that, haste is worth far more than usual; the hover text of *Stat weights*
  says so.
- Life Tap: Improved Life Tap and the Demonheart Raiment (5) bonus multiply: +44% mana with both, not +40%.
- Demonic Energies gives your demon its share of the whole Life Tap, also of mana your own full bar could not take.
- Bane of Havoc copies a little less on enemies above your level: 2.9% less at level 61, 5.7% at 62, 8.4% at 63.
- An enemy's resistance that is left resists more of your damage: 75 resistance takes 18.75% (before: 13.1%).
- Procs: Spire of Hakkar 2 a minute and never on a curse without damage or Rain of Fire's cast, Farraki Kris 1.8, Prism of Duality
  2.65, Left Tusk of Umbrinoth 2.15.

## v0.23.1

A /reload is enough after updating. No DPS number changes.

**Fixed**
- *Raid setup*, the hover text about a demon that is summoned again: Fel Domination makes that cast 5.5 s shorter, not 6 s. The sim
  already counted 5.5 s.

## v0.23.0

A /reload is enough after updating. No DPS number changes.

**New**
- *My DPS* says until when each of your DoTs is worth recasting near the end of a fight, for example "Recast DoTs until: Corruption
  4 s, Bane of Agony 4 s, Siphon Life 8 s left". With less time left, your next spell usually does more damage. Two numbers
  ("Immolate 3-8.5 s") mean that it depends on which spell is ready. The seconds are worked out for your
  character and your Raid setup with every sim. Hover the line for the reason, and for the seconds when a free Shadow Bolt from
  Nightfall is ready. The sim already played by this rule, now it tells you.

## v0.22.3

Left Tusk of Umbrinoth does more against Demons. Nothing changes for anyone else. A /reload is enough after updating.

**Changed**
- Left Tusk of Umbrinoth, from a combat log: it goes off about 2.6 times a minute of casting instead of 2, and the 15% of a
  sacrificed Imp or Succubus counts for its hits, as they are Shadow and Fire at once. It still does nothing unless the boss is a Demon.

## v0.22.2

Your haste speeds up your demon. A /reload is enough after updating.

**Changed**
- Haste on your gear, enchants and flask makes your Imp cast and your demon's melee swings faster by the same amount, as combat logs
  show. Haste is worth a little more while a demon is out. Without haste, or without a demon, nothing changes.
- A Spellstone's 2% is spell haste: it speeds up the Imp's Firebolt, but not melee swings. If one is on your weapon when your
  character is read, the addon takes that into account.

## v0.22.1

A /reload is enough after updating. No DPS number changes.

**Fixed**
- Run speed enchants on boots ("Speed", "Minor Speed") are understood now. Item sims said "Could not be read" and the gear code said
  "Enchant not understood" about them. They still add no DPS, as the sim has no use for run speed.

## v0.22.0

A /reload is enough after updating.

**New**
- *Sim my bags* also tries set pieces together. A single piece of a set often looks worse than what you wear, because the bonus
  only comes with several of them. Now the pieces in your bags that reach a set bonus together get a line of their own at the top
  of the list, for example "Demonheart Raiment, 4 pieces: +12.3 DPS". Pieces you already wear count towards the bonus. Hover the line
  to see which pieces to put on, what comes off, and how much of it is the set bonus.
- An item in the list that is better together with others says so when you hover it.
- Item sims say which kind of enemy a set bonus works against, and whether your "Boss type" in Raid setup is one of them.

## v0.21.7

Six raid items do more against their kind of enemy. Nothing changes for anyone else. A /reload is enough after updating.

**Changed**
- The spell power of these items against their kind of enemy, by the newest item data (it counts with that "Boss type" in Raid setup):
  Eventide Blade 26 against Undead (was 12), Band of the Bound Wyrm 28 against Demons (was 12), Astralthorn Dagger 28 against
  Elementals (was 14), Gharalis' Nightmare 30 against Undead (was 23), Vest of Unshackled Beasts 21 against Humanoids (was 11).

**New**
- Webwoven Sash: its 28 spell power against Beasts counts.

## v0.21.6

No DPS changes. A /reload is enough after updating.

**New**
- Item sims show a second number when the new item or the one it replaces has an enchant: "With the enchants as they are now". The
  first number still leaves enchants out on both sides. An enchant on the new item is now named as well. So an enchanted staff that
  is worse than your weapons without its enchant, but better with it, shows both.
- The same for an item you wear: what it is worth without and with its enchant.
- "DPS as you are" under an item sim is then the number with your enchants, as on the character sheet.

## v0.21.5

No DPS changes. A /reload is enough after updating.

**New**
- "Boss type" and "Zone" in Raid setup are lists you can tick several entries in, for example Demon and Undead: every item that
  works against one of them counts. An effect that two of them raise is raised once.
- Settings codes from the website with several boss types or zones work.

## v0.21.4

Four damage corrections, measured in raid combat logs by the website's sim. Wrack DS gains about 2 DPS in a 3 minute fight (up to
10 in short ones), both Incinerate builds about 1.5. A /reload is enough after updating.

**Changed**
- Improved Corruption and Improved Bane of Agony multiply with Shadow Mastery instead of adding to it.
- Bane of Agony: only the base damage grows from tick to tick, the part from spell power is the same in every tick. A full Bane
  deals the same as before, one that ends early deals more. The helper bar counts it the same way near the end of a fight.
- Aftermath multiplies with Agonizing Flames on Immolate's first hit.
- Gnome: Eureka!'s 10% damage multiplies with your talents instead of adding to them.

**New**
- The addon keeps the details of everything you wear with your character: every enchant, the stats of each item and which
  "of ..." version it is. Programs that read the addon's saved file can then take over your whole character. The game writes that
  file when you log out or type /reload.

## v0.21.3

The fixes from a full check of the website's sim. The builds' DPS changes by less than 1. A /reload is enough after updating.

**New**
- Eight more items do what their tooltip says: Spire of Hakkar, Farraki Kris, Searing Dagger, Electromagnetic Gigaflux
  Reactivator, Cloak of Fire, Energy Cloak, Robes of Insight and Eluvi'tor. The helper bar shows the ones you can use, and
  "Trinkets" in Raid setup decides when.
- Four pieces of Champion's or Lieutenant Commander's Dreadgear or Threads make Immolate 0.2 seconds faster.

**Fixed**
- Gnome: Eureka! and Decimation add up instead of multiplying. Eureka!'s and Cataclysm's mana savings add up too.
- Your demon gets your temporary hit and crit (Eye of the Beast, Weakness Analyzer).
- Several enemies: bombs and area trinkets hit all of them, and Rain of Fire's cast can trigger Prism of Duality on each.
- Hits from items use your temporary crit. Demonic Brand gets Shadow-only spell power from trinkets. Blessing of Kings raises
  the Spirit from trinkets.
- A demon out of mana attacks again as soon as Life Tap or Judgement of Wisdom has given it enough.
- A build's fight timeline no longer cuts a channel inside its global cooldown.
- The helper bar and the item panel know that Cloak of Fire and Everlook Pathcarver only reach a few yards: with a larger
  "Distance to the boss" in Raid setup they are not used.

## v0.21.2

New numbers from combat logs for Revelation, Insight and Prism of Duality. A /reload is enough after updating.

**Changed**
- Low spell ranks trigger the weapon enchants Revelation and Insight less often, or never. Rank 2 Shadow Bolt, Shadow Demo's
  filler, never does, so Shadow Demo with Revelation on the weapon shows less DPS than before. The old number was too high.
- Hits from Prism of Duality, Left Tusk of Umbrinoth, Blade of Eternal Darkness and Soulrip Staff can trigger Revelation when
  they do not crit.
- Prism of Duality procs 2.6 times a minute instead of 2.

## v0.21.1

Shadow Demo plays two ranks of Shadow Bolt. A /reload is enough after updating.

**Shadow Demo**
- The filler is now Shadow Bolt Rank 2, which costs next to no mana and still gets its full spell power. The highest rank is
  cast while your mana is at 50% or more and in the last 12 seconds of the fight. You hardly ever need Life Tap. In a 3 minute
  fight with the website's Phase 1 gear that is about 1,190 DPS instead of 1,120.
- The helper bar shows which of the two to press, each with its own key. Put both ranks on your action bars: a rank that is
  not on them shows no key. Just before a target dies it says Rank 2 when the big one would come too late.
- My DPS lists both ranks. History counts them as one Shadow Bolt.
- If you do not know the highest rank yet, the highest one you know is cast in its place.

**Fixed**
- Two or more targets: Bane of Havoc needs its mana now (Life Tap first).
- A Life Tap or Hellfire in a build's fight timeline waits until you have the health for it.
- Codes made before a setting existed now always open with that setting's default.
- Wisdom of Ursol: its mana counts only in Forest and Grassland areas (Zone on Raid setup).

## v0.21.0

New ways to use the sim. A /reload is enough after updating.

**Sim my bags**
- A new button on the Items page sims every item in your bags that you can wear against what you wear, and lists them best
  first. Click an item for the whole answer.
- A sim you start yourself goes first, and the bags go on after it. In combat they wait.
- Items with an effect the sim does not play are marked.

**Loot rolls**
- An item that comes up for a Need / Greed roll is simmed by itself, and the answer stands on the small Sim button beside
  it ("+12 DPS"). Never in combat: a roll that comes in a fight is simmed right after it. You can switch it off on the
  Items page.

**What is each buff worth to me?**
- A new button on Raid setup lists every raid buff, boss debuff and consumable with the DPS it is worth to you: what you
  would lose without the ones you have ticked, and what you would gain with the others. A flask, oil or food you do not use
  is compared in place of the one you do. The list says what it cannot compare.
- The tick boxes show the same numbers in their tooltips until you change your settings or gear.

**History: Progress**
- A new view beside the last 10 kills: for each boss your latest and best percentage of the sim, your best DPS, and whether
  your latest kill was better or worse than the ones before. Click a boss for a bar per kill.
- Every simmed kill leaves its numbers there, also after it drops out of the last 10 (up to 30 kills of each boss, your
  best ones always). Kills you already have saved are included. It needs the game's damage meter to be on.
- Kills that drop out of the last 10 before you open History are no longer lost: up to 25 more wait for their sim.
- Fixed: a kill could stay unsimmed when the window was closed in the middle of a sim.

**Helper bar**
- Its look can be changed in Options: size (60 to 200%), transparency, and whether it shows only the next spell or one or
  two more. "Default look" takes it back.

**Help and reports**
- New players see three short steps to their first result on My DPS.
- Bug report: a button on the Codes page (or /wsim report) makes a short text to copy and paste into Discord. Names of
  characters, realms and guilds are taken out.
- /wsim perf measures for 30 seconds what the addon costs: milliseconds per frame for each part, your frame rate and its
  memory. Nothing is measured at any other time.

**From the website (its v288)**
- The worth of hit on My DPS is right close to the hit cap. With less than 2% hit missing it came out too low, with 1% missing
  only about half; now it counts only the hit that still fits. Further away, and at the cap, nothing changes.
- Loaded builds: the numbers of a spell line inside a group (such as "below 30% mana") are kept. They were lost after a
  /reload, so load such a build's code again once.
- A build code with talents that do not exist loads without them, and the Codes page says how many were left out.
- Two unusual conditions in builds of your own no longer stop the sim with an error: a filler spell that waits for the Death
  Coil finisher, and the cast time of a spell you do not have.

## v0.20.0

A big round of fixes and improvements all over the addon. After this update your character is read afresh, by itself, a few
seconds after you log in, because world buffs now come off your numbers.

**World buffs**
- World buffs on you are taken off your numbers and are no longer counted: Rallying Cry of the Dragonslayer, Songflower
  Serenade, Spirit of Zandalar, Fengus' Ferocity, Slip'kik's Savvy, Mol'dar's Moxie and Sayge's fortunes. Hover the line
  under your name on My DPS to see what was taken off.
- Warchief's Blessing / Might of Stormwind counts only when you tick it in Raid setup.

**Your characters and results**
- Fixed: a character could be saved twice, so boss kills and item sims seemed to come and go between logins. Such double
  entries are joined into one, and nothing is lost.
- The rotation list has **Automatic** again: the addon picks the build closest to your talents. Rotation, demon, sacrifice
  and stone are now remembered for each Warlock.
- An old result turns grey and says so when your settings, gear or buffs have changed since.
- Each result shows the raid setup and fight length it was made with. Click that line to change them.
- Fixed: Sim did nothing while boss kills were waiting for theirs, and "still simming" could stay after Stop.
- Lists no longer run off the screen, and hovering the bottom line shows the whole message.

**Item sims**
- An item's special effect now counts in every slot, not only on trinkets and weapons: the new item's effect goes in and
  the old one's comes out.
- The bonus of zone trinkets such as Briarwood Reed is no longer counted twice when it is on you.
- Items with "healing done by up to X and damage done by up to Y" now count their spell power.
- Fixed for game clients in other languages: "1,3%" was read as 13%, and group versions of raid buffs were not recognised.
- Items the game is still loading are waited for, and an item clicked during a sim waits for its turn.

**Helper bar**
- Another Warlock's DoTs no longer count as yours.
- Targeting a friend during a boss fight no longer makes the bar forget your DoTs.
- The time to kill no longer drops to 0 in long fights or after you change targets.
- It follows pushback, new talents and new gear, resisted Searing Pains, and a boss pulled while you still fight its trash.
- No more needless Life Taps for your demon, and Curse of Exhaustion is no longer suggested over and over.

**History**
- A second number for each new kill: how close you came to the sim with only the buffs you really had, and which ticked ones
  were missing. Kills saved before this version have only the first number.
- DoTs on adds no longer count as DoTs on the boss, and leaving the raid after a kill no longer changes its numbers.

**Faster**
- Sims need about 7% less computing time and make about a fifth less memory garbage. The results stay the same.
- Fixed: after changing demons during a fight, Demonic Brand used the boss's resistance to the first demon's damage.

## v0.19.27

- From the website (its v285): the PvP sets' "Reduces the casting time of your Immolate spell by 0.2 sec" now counts in the
  fight. It needs 3 pieces of the epic sets (Warlord's Threads, Field Marshal's Threads) or 4 of the blue Premier ones
  (Champion's Threads, Lieutenant Commander's Threads). With Bane 5/5 it is worth about nothing: Immolate is as short as
  the global cooldown already.
- The item panel shows it as a set bonus when an item completes or breaks one of these sets.

## v0.19.26

- From the website (its v283), effects of six items that were not counted, or counted everywhere:
  - Blackthorne Boots: 6% more crit for your spells while the boss is below 25% health.
  - Legwraps of Gathering Flame: 15 more spell power while you stand still. If you set movement in Raid setup, it counts
    only for the part of the fight in which you have not moved for 5 seconds.
  - Darlissa's Embrace: 35 more spell power against Demons.
  - Moonwoven Leggings: 7 more spell power at night.
  - Fang of the Forlorn (6 more in Snowy areas) and Black Horn Necklace (4 more in Strongholds and Cities): only there.
- Raid setup: a **Time of day** setting (Day or Night) next to Boss type and Zone. Day is the default.
- If one of these bonuses is on you while the addon reads your character (for example because you stand still), it is not
  counted twice.
- The Druid aura in Raid setup is now called "Moonkin / Feral aura": both give 3% crit and they do not add up. The addon
  now also recognises Leader of the Pack on you.

## v0.19.25

- From the website (its v280): 15 more items whose "+spell power against one kind of enemy" now counts when you fight that
  kind. For example: Band of the Bound Wyrm (+12 vs Demons), Shaper's Robe (+26 vs Beasts), Threadbare Trousers (+23 vs
  Undead), Courier's Clasp (+10 vs Humanoids), Sandcaster's Mantle (+14 vs Elementals).
- A ring with such a bonus counts in either ring slot, and twice if you wear two of them, as in the game.
- Stat weights (website v281): Undead also get a **Stamina** weight. Touch of the Grave hits by your maximum health, so
  Stamina is worth a little DPS for Undead (about 25 Stamina = 1 spell power). Other races: nothing, as before.
- From the website (its v275 to v279): faster sims there and changes to its pages; the addon's numbers stay the same.

## v0.19.24

- Raid setup: a **None** button next to Default, Self-buffed and Full buffs. It unticks every raid buff, boss debuff and
  consumable, so only your character as it is gets simmed.
- My DPS: a new **In fight** row under Sheet and As gear: your numbers as the sim plays them, with everything ticked in
  Raid setup (raid buffs, consumables, a stone) and the talents that add stats. Hover it to see what each buff adds.
- Fixed: Blessing of Wisdom and Mana Spring were taken off your MP5 although the game's character sheet does not count them
  (they give their mana in ticks). Your gear could end up with negative MP5, and the sim then had too little mana.
- From the website (its v274, values from the game's own data): Life Tap now costs 424 health plus your Spirit (Improved
  Life Tap raises only the mana); Health Funnel heals 191.25 a second (it was 238.75); Fel Domination takes 5.5 s off a
  summon, so the swap to the Imp at execute is a 0.5 s cast; new values for Drain Life ranks 2 to 5, Consume Shadows,
  Sacrifice, Soothing Kiss and the Felhunter's and Voidwalker's summon cost; the ready Fire Demo and Shadow Demo builds are
  now 2/31/18.

## v0.19.23

- From the website (its v272): new trinkets counted. Left Tusk of Umbrinoth: 368 to 416 Shadowflame damage, only against
  Demons, about twice a minute (assumed), your curses can proc it too. Wild God's Blessing: +53 spell power against Beasts.
  Bark of the Scale and Shard of the Scale: +33 spell power against Dragonkin each (both worn: +53 more from the set);
  Bark of the Scale no longer gives health per 5 seconds.

## v0.19.22

- From the website (its v270): Prism of Duality no longer procs from your curses or Bane of Doom (from log evidence);
  it still procs about twice a minute from your other spells.

## v0.19.21

- From the website (its v267): the Arcanite Dragonling casts Flame Buffet a little more often (5.9 to 20 s after each
  cast instead of 7 to 20 s), and its swings and spells can now crit (5%, assumed: swings for double damage, spells for
  150%). It is off unless you tick it.
- From the website (its v268):
  - Spell Pierce beyond the boss's resistance now also gives hit to the spells that either land in full or miss in
    full (Immolate, Incinerate, Shadowburn, Death Coil, Bane of Agony, Drain Soul): 1% for every 6 points, up to the
    hit cap.
  - Your demon attacks faster with your Berserking (10%) and the world buff (15%); its Firebolt casts faster too.
    Haste from gear does not reach it.
  - New on the Raid setup page: "Warchief's Blessing / Might of Stormwind" (the world buff, off by default): 15% cast
    speed (also your global cooldown), +300 health and 10 mana every 5 seconds. It does nothing in a raid instance.
    On your character it is found and counted once.
- From the website (its v269): Footpads of Final Judgment (Barrow Deeps) add 30 spell power against Humanoids (pick
  the boss type in the fight settings).

## v0.19.20

- The helper bar works everywhere now: on any enemy you target, in dungeons, in the open world and on raid bosses. A
  new choice in its options, "Helper works: Everywhere / Raid bosses only", brings back the old way.
- Its time to kill starts over when you switch targets, and away from raid bosses it is guessed from the enemy's health
  and your damage (and your group's) and quickly follows how fast the health really goes down.
- It plans for that time to kill: no cast that cannot finish before the target dies; Bane of Doom only on targets
  that live a minute or more (and never on normal mobs), Bane of Agony only for 10 s or more, Curse of the Elements
  outside raids only when it pays off; at the very end a finisher (Shadowburn, Death Coil, Conflagrate or Searing
  Pain), or "next target"; Life Tap away from bosses only when you cannot pay for the next spell. On raid bosses it
  plays as before.

## v0.19.19

- From the website (its v265): the Hyjal / Barrow Deeps flasks give what their tooltips say: Flask of Natural Accuracy
  +30 Stamina and +2% hit, Natural Aggression +30 Stamina and +2% crit, Natural Swiftness +30 Stamina and +2% haste
  (they were 60 Stamina and 5% / 4% / 5%). They are off unless you tick them.

## v0.19.18

Faster and lighter in the game:

- Fights play faster: 11 to 55% depending on the build (the Shadow Bolt Wrack / Demonic Sacrifice build the most). The
  results are exactly the same.
- Speed "Automatic" now follows your frame rate: while a sim runs out of combat it keeps the game at about 30 FPS or
  more (before it could drop to about 20), and in combat it takes very little. A sim can take a little longer; "Fast"
  and "Fastest" are unchanged.
- The History page sims your kills only while the page is open and you are not fighting; otherwise it waits and goes
  on later.
- The character sheet numbers: much less work while the sheet is open (they are only looked at again when your items,
  talents, demon or settings change); after you change an item the old numbers stay in grey and the changed slot is
  worked out first; the run of your character as it is is shared with the item click, so that one plays fewer fights.
- The item link panel and the Sim buttons on loot rolls only look around while an item link window or a roll is shown,
  instead of five times a second all the time.

Also:

- From the website (its v263): a new raid buff on the Raid setup page, "Headmaster's Charge (party member)" (+20
  Intellect, off by default, not in Full buffs): another party member uses Headmaster's Charge before the pull. It does
  not stack with your own: with it ticked, the Use of the Headmaster's Charge you wear adds nothing (the staff's stats
  still count).
- Read from your character: that buff on you while you do not wear the staff is a party member's, and is now taken off
  your numbers like Arcane Intellect; the box on the Raid setup page decides whether the sim counts it.

## v0.19.16

- The numbers on your character sheet cost far less. They are now worked out only while the character sheet is
  open and you are not fighting: close it or pull, and the work waits and goes on later. Before, a run went on after
  the sheet was closed and through fights, which could lower your frame rate for half a minute.
- That work takes half as much of each frame as before (it takes a little longer to finish).
- Your demon being away for a moment (dead, dismissed, or the Demonic Sacrifice buff gone after a death) no longer
  makes the addon sim all your items again: the numbers for your usual setup stay.
- A small "sim: on" / "sim: off" beside the total on the character sheet turns the numbers off and on. The Items
  page still has the same switch.

## v0.19.15

- From the website (its v262, the December hotfixes): Health Funnel heals your demon 238.75 a second instead of 191,
  and the Voidwalker's Sacrifice shield absorbs 2428.75 instead of 1943 (both +25%). The health Health Funnel costs
  you is the same. Your damage does not change.

## v0.19.14

- From the website (its v260): Elixir of the Owl, Elixir of the Sages and the new Elixir of the Mongoose (+2% crit) are
  one "Crit elixir" on the Raid setup page: one at a time, ticking one unticks the others. The website's Default and
  Full buffs presets now give the Mongoose instead of the Owl and the Sages. With the raid's Arcane Intellect and
  Divine Spirit up nothing changes; without them the Owl's Intellect and the Sages' Spirit are no longer added.
- The Mongoose on your character is found and its crit counted once. Settings saved with both the Owl and the Sages on
  count the Owl, as on the website.
- From the website (its v261): the Full buffs preset gives Wizard Oil instead of Brilliant Wizard Oil and no Spirit of
  Zanza (neither is in the game).

## v0.19.13

- From the website (its v257):
  - Items that summon a creature no longer do by default: Book of the Dead, Ancient Cornerstone Grimoire (Summoned
    Skeleton), Zarla's Snack Pouch (Black Dragon Whelp), Cannonball Runner (Scarlet Cannon). Their stats still count.
    Raid setup, a new check box "Count item summons" turns them back on. Your saved settings start with it off; a
    website settings code from before this change turns it on.
  - My DPS and the item panel say when a worn item's creature is not counted, and about how much it would add.
  - The helper bar does not suggest those items while the box is off.
  - Drain Life ranks 1 to 4 deal 20% more, rank 5 9% more (an official patch); rank 6 unchanged.
- From the website (its v258): the Fire Demo build uses its trinkets by the Trinkets setting (Raid setup) like the
  other builds, instead of only after the first minute.

## v0.19.12

- From the website (its v254, seen in the game): the crafted Demonheart pieces (Leggings, Gloves, Spaulders, Boots)
  count toward the Demonheart Raiment set bonuses, like the raid piece of their slot.

## v0.19.11

- From the website (its v251, the new raids' loot):
  - Gear and set bonuses that add spell damage against one kind of enemy now count when the boss is that kind (Boss
    type in Raid setup): Eventide Blade, Soulrip Staff, Footwraps of the Fallen Watch, Gharalis' Nightmare (Undead), Old
    Gloomlurker Eye (Elementals), Demonheart Raiment 4 pieces (Demons), Scale of the Gods (Dragonkin).
  - Demonheart Raiment 5 pieces: Life Tap gives 20% more mana (on top of Improved Life Tap).
  - Soulrip Staff and Prism of Duality procs.
  - New Boss type: Elf (counts as Humanoid too).
- From the website (its v252): a settings code made with its new default gear, Phase 1 BiS, is understood like its
  Pre-BiS codes: the settings load and you keep your own gear numbers.
- From the website (its v253): the boss's extra resistance from being higher level is off by default now (it was on),
  so results come out a little higher. Settings you saved before are moved over once; a website settings code still
  sets it on or off.
- Fixed: an equip effect on a worn neck, ring, feet or other non-trinket, non-weapon item was not found by the sim of
  your own character. Only items the sim knows an effect for were affected.

## v0.19.10

- From the website (its v250, the new raids):
  - Mana from Spirit: above 50 Spirit 12.5 + Spirit / 4 every 2 seconds (was 8 + Spirit / 4); up to 50 Spirit, Spirit / 2.
    Counts while you are not casting (the 5-second rule) and for Innervate.
  - Two Draconic Infused Emblems worn: each can proc, but they share one buff (a proc refreshes it).
  - Arcanite Dragonling: new in Raid setup's consumables (Engineering), off by default. It fights for 60 seconds with
    its melee, Flame Buffet (stacks make your Fire spells hit harder) and Flame Breath.

## v0.19.9

- From the website (its v249): your distance to the boss. Raid setup, More fight settings, "Distance to the boss (yd)":
  0 (the default) = everything reaches. Further away, spells out of range are skipped and the next one in the priority is
  cast; Grim Reach makes Affliction spells reach further, Destructive Reach Destruction spells (Shadow Bolt included).
  Hellfire and the Goblin Sapper Charge only hit within 10 yards of you; Rain of Fire and the grenades and dynamite reach
  by their range plus their radius; Health Funnel needs your demon in range; the Everlook Pathcarver 8 yards. When nothing
  reaches, you wait. The helper bar ignores the setting (the game itself refuses a spell out of range).

## v0.19.8

- From the website (its v247), the patch of 8 December: Touch of the Grave (Undead) hits for 4% of your maximum health
  (was 5%) and heals for 25% more. Undead lose about 2 to 3 DPS.
- From the website (its v248): every Warlock talent is now simulated, and the Goblin Sapper Charge no longer uses the
  global cooldown (it goes off at the same moment as your next spell). The ready builds' DPS does not change.
- New fight rules: your own Demon Armor (on by default; its health every 5 seconds, more with Demonic Aegis), Curse of
  Exhaustion as a curse a build can cast, Pyroclasm's stun and Aftermath's daze (bosses are immune), Health Funnel as
  a priority action (with Improved Health Funnel), and your demon's health: it can take damage, die and be summoned again.
- Raid setup, More fight settings: Imp's Fire Shield on the tank, how often the boss hits the tank, an add dying under
  Drain Soul every so many seconds (Soul Harvesting), and Demon Armor.
- Raid setup, a new fold "Your demon": the damage it takes, summoning it again when it dies, and the Voidwalker's,
  Felhunter's and Succubus's own spells (Sacrifice, Torment, Tainted Blood, Spell Lock, Devour Magic, Soothing Kiss).
  All off by default.

## v0.19.7

- My DPS: a line under your numbers says what your talents add (for example "Talents: +5% hit, +5% Shadow crit") and
  your chance to hit a boss. Hover it for the talents by name and how the sim counts them.

## v0.19.6

- Fixed: your hit from Suppression was counted twice. The game's spell hit already has the talent in it, and the sim added
  it once more, so with Suppression your own character was simmed with up to 5% too much hit (and too much DPS when below
  the hit cap). Item sims, the History page and the helper bar use the right hit now too.

## v0.19.5

- From the website (its v238): spell ranks. A build code can name the rank of each spell, and the rank of the Shadow Bolt
  cast with Shadow Trance. Your own character is never simmed with a rank you have not learned: a sentence under your
  result says when a spell is cast at a lower rank.
- Cerebral Cortex Compound now adds up with every other buff. It shares its slot with Gizzard Gum and Lung Juice Cocktail
  (one of the three). New: the Rumsey Rums (one at a time); the Full buffs preset has Rumsey Rum Black Label.
- Health comes back in the fight: from items with health per 5 sec. and, for Trolls, their Regeneration. Leech heals can be
  made weaker under *More fight settings* ("Leech heals", 1 = full).
- Scented Runewood Brooch: about 1.6 procs a minute, also on curses, only against Furbolg. Lord Sakrasis' Scepter counts.
- The item panel says which effects of an item are played in the fight.

## v0.19.4

- From the website (its v237), the patch of 1 December: Stamina gives 15 health per point above 20; your demons crit with
  your own spell crit.
- Curse of the Elements is first in every ready build, because other casters need it at once, and is cast again with 3 s
  or less left.
- The fight length now varies by seconds or by %, by default give or take 5 s. A new row under the fight length on the
  Raid setup page. Saved settings with the old 10% become 5 s once.
- With *When Bane of Doom explodes*, Blood Fury, the potion and Power Infusion are used right before a Life Tap or a curse
  when the explosion falls into its global cooldown. The helper bar shows this too.
- Insight: 35% on each landing, 45 s cooldown. Draconic Infused Emblem also on the second and third target. Rain of Fire
  counts as a 1 s cast for procs. Blood Fury raises your Imp's Demonic Brand. Magister's and Devout 5 pieces: on every cast
  that costs mana, not Life Tap.
- Item sims: two items of which only one can be worn (Don Julio's and Don Rodrigo's Band, or any "Unique" ring or trinket
  you already wear) are simmed in place of each other.
- History: a kill is simmed at exactly its own length again.

## v0.19.3

- From the website (its v235 and v236): Wrack DS has its talents from before back, 35/11/5 (Corruption is instant again);
  956.5 DPS at the website's default settings.

## v0.19.2

- From the website (its v234): smarter cooldown timing. With *When Bane of Doom explodes*, a cooldown that would lose more
  than a quarter of a use by waiting is now used earlier, right before the first filler cast. The helper bar does the same,
  by the time the boss has left.
- Eureka! (Gnome) goes right before a filler, no longer at the Bane of Doom explosion.
- Wrack DS: new talents (34/11/6) and rotation. Bane of Agony and Siphon Life are recast a little early when you are free,
  and a Nightfall proc is used at once when you are free. 959.0 DPS at the website's default settings (944.9 before).
- Max mana: Fel Vitality and the Gnome's Expansive Mind now multiply. Crit: a race's Intellect counts for every race.
- Headmaster's Charge: its +20 Intellect is used before the pull and counts. If the buff is on you when your character is
  read and you wear the staff, it counts once.
- Trinkets: Serenity Field has a 6 minute cooldown, Darkmoon Card: Blue Dragon procs at 3%, Scented Runewood Brooch at 20%
  (a placeholder). Dreadmist's 3-piece bonus is 18.
- A build's own rule whose talent you do not have is only a mistake if the rule is in its priority list or a group.
- The helper bar no longer jumps between spells when you press a little late after a DoT with Wrack DS.

## v0.19.1

- The **Sim** button beside loot rolls now also works with the loot rolls of EllesmereUI and ElvUI. Thanks to n0n0man on
  GitHub, who made it.

## v0.19.0

- New page **History**: the last 10 raid bosses you killed (world bosses too, no dungeon bosses; per character; wipes are
  not kept), and how you did next to what the sim does with your character in the same time.
  - First your percentage of the sim, then *What it cost you*: time not casting, casts you stopped, DoTs that ran out or
    were cast again too early, Life Taps you did not need, dead time and your demon, each as the DPS it took, biggest first.
  - Then the facts (not casting, how long each DoT was up, Life Taps, mana left) and your casts and damage per spell, each
    beside the sim's.
  - Your damage comes from the game's own damage meter, which addons can read after combat; your casts are noted during
    the fight. With the meter off, the kill is kept without damage.
  - The sim plays your talents, gear and Raid setup as they were at the kill, on one boss for the same time. It runs only
    while the History page is open, never in combat. Your damage includes hits on adds.
  - Your character is read once more when you have been out of combat for half a minute, so that trinkets and potions still
    running at the end of the fight do not count; the kill can be simmed after that.
- Your own character with a loaded build's priority list now plays that build's own rules, groups and variables too. Before,
  they were left out without a word. A line whose talent you do not have, or whose condition cannot be read, is named in
  the notes. The helper bar follows these lines as well.
- A loaded build keeps numbers like a cast time or the execute % in its conditions after a reload. If you loaded such a
  build before this version, load its code again.
- Fixed: a flask, elixir, food or weapon oil that was on you when your character was read and was also ticked in Raid
  setup counted twice, so your DPS showed too high (a flask is 150 spell power). Now it counts once, in every sim of your
  character, the item numbers, the helper bar and the settings code. One on you that is not ticked still counts, as before.
  - Of one kind only the one on you counts: another flask ticked in Raid setup is not added while you have one. To compare
    flasks, let yours run out or take it off first.
  - A sentence under your result names what was not added again.
  - Elixir of the Owl, Elixir of Sages and Cerebral Cortex Compound on you now follow their rules with raid buffs and with
    one another (their crit and Intellect do not add up).
- After installing, restart the game (a new file); `/reload` is not enough.

## v0.18.15

- From the website (its v233, from public combat logs): reaction time around channels.
  - After a channel (Wrack, Drain Life, Hellfire, Rain of Fire) that runs to its end, the next spell starts 150 ms later,
    because you cannot queue a spell during a channel.
  - A channel cut short for a spell higher in the priority is cut 150 ms (and your latency) after the tick, not right on
    it. A tick that lands in that time still counts.
  - Wrack DS loses about 16 DPS at the website's default settings; the other ready builds do not change.
- Two new settings on the Raid setup page under *More fight settings*: *Channel end delay (ms)* (0 = none) and *Reaction
  before cutting a channel short* (on / off). With 0 and off, channels work as before. Settings saved or codes made
  before this version get the new defaults.
- The Wrack filler can cast Wrack again on itself after a tick you choose, if a build code says so. The ready builds do
  not use it, and the helper bar does not follow it.

## v0.18.14

- From the website (its v232): Shadow Demo renews Demonic Brand with Searing Pain when the brand has less than 3 s left,
  and it does not Life Tap for mana in the last 15 s of Bane of Doom, so the explosion lands with your damage bonuses up.
  Shadow Demo gains about 4 to 7 DPS; the other builds do not change. A character played with the Shadow Demo priority
  gets the same timing.
- Build codes keep the website's note of which ready build a copy came from.

## v0.18.13

- New in the consumables on the Raid setup page (the website's v228):
  - **Hot Smoked Bass** as a food (+1% crit).
  - The weapon stone is now a choice of three: **Spellstone / Firestone (auto: best for the build)**, ticked by default,
    then **Major Spellstone** and **Major Firestone**, each for every build. One stone at a time; untick it for none.
  - With your character read: on "Already in my numbers" no stone is added. "Add a Major Spellstone / Firestone" counts
    while the Raid setup stone is on auto; a single stone picked in Raid setup counts for everyone and wins.
- From the website (its v229 and v230, public combat-log studies):
  - Decimation's extra damage to Shadow Bolt and Searing Pain now counts at any boss health; only its faster Soul Fire
    still needs the boss low. The Demonology builds gain about 12 to 15 DPS.
  - Draconic Infused Emblem also procs on Curse of the Elements and Bane of Havoc, and Rain of Fire's cast rolls it once
    more for each extra enemy.
  - Blade of Eternal Darkness's shadow proc is resisted in full or not at all, and gets no Spell Pierce bonus.

## v0.18.12

- From the website (its v222 and v223):
  - Zarla's Snack Pouch as combat logs show it: 4 Fireballs of 213 to 254 damage, landing 4 s after use and then every
    3.3 s, with your hit, crit and Curse of the Elements (was 5 hits of 439 every 3 s).
  - New talents in three ready builds: Incinerate Pandemic is now 18/0/33 (Malevolence and more Improved Corruption
    instead of Unholy Power), Incinerate DS 8/11/32 (Improved Life Tap, one point less in Aftermath and Improved
    Corruption), and Fire Demo moves points from Demonic Embrace into Demonic Energies and Demonic Brand.
- Your own character is simmed with your own talents as before; only the ready builds and their ranking change.
- From the website (its v224, from public combat-log studies):
  - Bolt's Charged Eyeball hits you 26% of the time (was 32%).
  - Kindling Stave's fire proc is in the fight: 60 to 81 Fire damage (three times as much against Plants), about 1.85
    times a minute, on landed spells you cast at an enemy; Rain of Fire's cast rolls it on each enemy in its area.
  - Book of the Dead's use is in the fight: a Summoned Skeleton for 60 s that swings every 2 s for 104 to 138 Physical
    damage less the boss's armor (it can miss, be dodged or glance; it never crits, and it is not your demon). It is used
    like an on-use trinket and follows the same *Trinkets* choice on the Raid setup page.

## v0.18.11

- From the website (its v217, from a public log study after the hotfix): a Hellfire or Rain of Fire tick gets its one
  chance to trigger Revelation only when the first target it lands on is not a crit. Before, any target that was not a
  crit was enough. Only area spells on 2 or 3 targets change, by a little.

## v0.18.10

- From the website (its v213), both from public in-game checks and log studies in Forever:
  - Elixir stats count once. Of the elixirs only the largest amount of each stat counts (Elixir of the Owl + Cerebral
    Cortex Compound = +25 Intellect, not +50). Arcane Intellect, Divine Spirit and Power Word: Fortitude replace that
    stat of the elixirs while they are up (Arcane Intellect + Owl = 31 Intellect, not 56). The elixirs' crit, Mark of
    the Wild, Kings, food, flasks and Spirit of Zanza are unchanged.
  - Spell Pierce beyond the boss's resistance gives no bonus damage while its share is under 1% (at level 60: 5 points
    give none, 6 give a bonus).
- Revelation hotfix (the website's v214, from the live hotfix): a Revelation charge that is up when a channel tick lands
  (Hellfire, Rain of Fire, Drain Life, Drain Soul, Wrack) makes only that one tick crit and is used up there. Before, it
  made the whole channel crit. Hellfire and Rain of Fire now get one chance per tick to trigger it, not one per target
  hit. One target barely changes; Hellfire and Rain of Fire on 2 or 3 targets lose a few percent.
- The default fights lose about 7 to 9 DPS. Your character sheet already follows the elixir rule in the game; the
  addon now follows it too for the buffs and consumables you switch on in its window.

## v0.18.9

- From the website (its v212): better cooldown timing for the Wrack builds (any build that never casts Bane of Doom,
  with *Pop cooldowns* on "When Bane of Doom explodes", the default). The racial, the Spellblasting potion and Power
  Infusion are no longer used on the pull but right before the first Wrack or Shadow Bolt, once the DoTs and the curse
  are up. Blood Fury and Power Infusion also wait for the last 17 s of a Bane of Agony with Amplify Curse, its strongest
  ticks. Berserking stays on the pull. Wrack DS gains about 5 DPS in a 3 minute fight; the Bane of Doom builds do not
  change. The helper bar suggests the racial and potion at that first Wrack too (it does not follow Amplify Curse, so it
  does not wait for the Bane).
- A website settings code with the new *Max Pre-BiS* gear says it uses the website's gear, like Realistic Pre-BiS.

## v0.18.8

- A sacrificed Imp is recognised. Its buff in Forever is *Burning Shadow* (+15% Shadow damage), which has the spell
  number the old table gave the Succubus, so a sacrificed Imp was read as the Succubus and simmed with +15% Fire. The
  sacrifice is now matched by its spell number first. The Succubus's *Touch of Fire* (+15% Fire) is recognised too. (Voidwalker: not seen in the game
  yet. If it is read wrong, type `/wsim dump` with it sacrificed.)

## v0.18.7

- From the website (its v209), measured from public combat logs of the live realms:
  - Revelation (weapon enchant): triggers less often the more crit you have, and on any non-crit direct hit or Hellfire /
    Rain of Fire tick (never on DoT ticks or drains). While it is up, every tick of Drain Life, Drain Soul, Wrack,
    Hellfire and Rain of Fire crits; a channel keeps it until the channel ends.
  - Your demon: its mana comes back from your Intellect, its crit comes from your gear (not all of your crit), its spell
    power uses the better of your Shadow / Fire spell power, and the Voidwalker hits half as hard.
  - Hellfire's cast no longer triggers item, set, trinket or enchant effects, Touch of the Grave or Judgement of Wisdom;
    Rain of Fire's cast no longer triggers Touch of the Grave.
  - Necropile Raiment 3, Violet Sorcerer's Vestments 4 and Insight trigger at their measured rates; Innervate also counts
    your gear's mana per 5 seconds.
  - The DPS moves a little: Shadow Demo about 1% less, Incinerate builds up to 1% less.
- From the website (its v210): Weakness Analyzer has a 6 minute cooldown (was 90 s), as its tooltip says. Deathmist
  Raiment is recognised as the Forever set (its new item numbers); its 3-piece (8 mana per 5 s) and 6-piece (+23 spell
  damage) bonuses count as before.

## v0.18.6

- From the website (its v207), resists:
  - No hit loses more than 75% to a partial resist any more (from combat logs of the live realms). Against a boss with
    very high resistance, a hit that would have lost 80% or more now loses 75%.
  - Rain of Fire's ticks lose a tenth as much as a direct hit, like DoT ticks. Hellfire is unchanged.
- New trinkets and a weapon enchant the sim plays when you wear them:
  - Blackhand's Breadth: on use, +5% crit for your spells on your target for 20 s, doubled against Orcs and Ogres.
  - Everlook Pathcarver: on use, 607 Physical damage (less the boss's armor), doubled against Plants.
  - Zarla's Snack Pouch: on use, a whelp casts 5 Fireballs of 439 Fire damage.
  - Scented Runewood Brooch: 84-126 Nature damage with your spells, only against Furbolgs.
  - Dismantle (weapon enchant): 60-90 Nature damage now and then, only against Mechanical bosses. How often is a guess
    (10% of your spells).
- From the website (its v208): with DoTs on 2-3 targets, the DoTs on the extra targets now come before "Life Tap when
  needed" in every build (a little more DPS on 2-3 targets).
- The default DPS numbers (one boss) do not change.

## v0.18.5

- From the website (its v205): resists now follow each spell's own rule.
  - Immolate, Incinerate, Shadowburn, Death Coil, Bane of Agony and Drain Soul are all or nothing: while the boss has
    resistance left, the whole cast is sometimes resisted (it counts as a miss), and it never loses part of its damage.
  - Shadow Bolt, Searing Pain, Soul Fire, Conflagrate, Hellfire and Rain of Fire can lose part of a hit, as before.
  - DoT and channel ticks lose a tenth as much.
  - Spell Pierce past the boss's resistance adds damage only to direct hits, never to ticks or Rain of Fire.
  - Your demon's spells are now resisted by the boss: the Imp's Firebolt all or nothing, Lash of Pain and Demonic Brand
    in part. Your Spell Pierce does not help them.
  - The DPS moves by less than 1 in most fights; Spell Pierce is worth less in the stat weights.

## v0.18.4

- Items page: a new box, *Also over each item you wear*. Untick it to hide the numbers over your items on the character
  sheet and keep only the DPS over your character; no fights are played for the items then.

## v0.18.3

- From the website (its v203): new consumables. Baked Salmon / Lobster Stew (+28 spell damage) replaces Nightfin Soup, and
  Soaring Pamplona / Bat Hachee / Prehistoric Pulled Raptor (+20 Intellect) replace Runn Tum Tuber Surprise; old settings
  codes turn on the new ones. Blessed Wizard Oil (+60 spell damage against Undead) and the Potion of Elemental Purging
  (+105 spell damage against Elementals) count only when Boss type (Raid setup) is Undead or Elemental. The Default and
  Full buffs presets now include the new food.

## v0.18.2

- The sacrificed demon is recognised the Forever way. Forever swapped what the sacrifices do (Imp: +15% Shadow, Succubus:
  +15% Fire, Voidwalker: mana, Felhunter: health), and their buffs moved with them, so a sacrificed Felhunter was read as the
  Voidwalker - and a sacrificed Imp as the Succubus, simmed with +15% Fire instead of Shadow. Fixed.
- `/wsim dump` reads your character fresh, so the list of buffs on you is always in it.

## v0.18.1

- My DPS: the table of your numbers also shows the spell power of your Shadow and Fire spells, on the sheet and as the sim
  counts it. The window is a little wider at its smallest (620 instead of 600).
- A warning when you have Demonic Sacrifice but no sacrificed demon was found on you (you would be simmed without its
  bonus), or when you sacrificed another demon than your rotation's build is made for. It shows under your name on My DPS
  and under the result.

## v0.18.0

- A new window. A menu down the left side has a page for each job: **My DPS**, **What if**, **Items**, **Builds**,
  **Raid setup**, **Codes** and **Options**. Each page keeps its own result, so the ranking stays on Builds while you try a
  What if. The window opens on the page you used last.
- The window can be made bigger or smaller: drag its bottom right corner. A bigger window shows more spell bars.
- *Sim* reads your character itself (out of combat); the *Read my character* button is gone. `/wsim read` still works.
- My DPS: your numbers in a table (your character sheet, and what the sim counts as your gear), your rotation and demon
  under it; the sacrificed demon and weapon stone under *More choices*. What each stat is worth in spell power is a table
  under the spell bars. What the addon noticed (buffs it took off, effects it counts) is a hover on the line under your name.
- Items (new): the last 10 items you simmed, newest first, with their answer; click one to sim it again. The numbers on
  the character sheet, the item click and the fights of an item sim are set here now.
- Builds: *Rank builds*; click a build, then *Use this rotation* to play your character with its priority list.
- Raid setup: buffs, boss debuffs, consumables and the fight on one page, with the website's three presets — *Default*,
  *Self-buffed* and *Full buffs*. Each list opens and closes with a click and shows how many are ticked; the rarer fight
  settings are under *More fight settings*.
- Codes: shorter buttons (*My settings*, *My build*, *My gear*), and the loaded builds are listed, each with *Remove*.
- Options: fights, stopping early, stat weights, sim speed, the helper bar (with a *Move the bar* button) and the minimap
  button.
- What if: *Your own change* is open from the start.
- Long explanations moved into the tooltips.
- From the website (its v201 and v202): spells get their per-level bonus from the game's data, so at level 60 Searing Pain,
  Shadowburn, Soul Fire, Death Coil, Hellfire, Rain of Fire and the Imp's Firebolt hit a little harder, and Life Tap gives
  424 mana for 424 health. Blade of Eternal Darkness in your main hand counts its proc in the fight: 112 Shadow damage and
  104 mana, about 4.5% on an instant and 7.5% on a 2.5 s Shadow Bolt, on any spell you land on an enemy (not on DoT ticks).
- After installing this version, `/reload` is enough.

## v0.17.0

- The addon only loads on a Warlock. On any other class nothing of it runs (no window, minimap button, numbers on the
  character sheet or item clicks); a line in chat at login says that it cannot be used on other classes, and so do
  `/wsim` and its key bindings. Your saved settings are not touched. After installing this version, restart the game
  once (it has a new file).

## v0.16.0

- Items that drop for a roll can be simmed: beside each Need / Greed popup of an item you can wear there is a small
  **Sim** button. It opens the item panel and sims the item against the one you wear in its slot, as Shift + right-click
  does elsewhere (the popup's item icon only takes left clicks, so that click cannot work there). Off together with
  item sims ("Sim an item with": off).
- Bolt's Charged Eyeball: its lightning hits you 32% of the time and your target 68% (was half and half), as measured
  from a combat log on the Warlock SIM.

## v0.15.3

- Item sims: an enchant with two stats joined by "and" is read whole: "+6 Intellect and +5 Spirit" on an off hand was
  read as +6 Intellect only. Armor in an enchant's name ("Spell Power +6 and Armor +40") is read and counts as nothing.

## v0.15.2

- New step in the priority lists: **Activate trinket**. It uses every on-use trinket you wear that is ready (not the mana
  ones), without taking a global cooldown, then goes on down the list. With it in a build's priority, the Trinkets
  setting on the Fight tab is not used, except "Never". The ready builds have it, as on the Warlock SIM: Shadow Demo,
  Incinerate DS and Wrack DS right above their filler, Fire Demo first but only after the first 60 seconds of the fight.
  Incinerate Pandemic has none.
- Shadow Demo no longer casts Immolate: its priority is now Death Coil to finish, Curse of the Elements, Searing Pain
  for Demonic Brand, Corruption, Life Tap when needed, Shadow Bolt (as on the Warlock SIM). Immolate was worth
  nothing there, or a little less than nothing.
- Item sims: the set bonus lines under an item ("(5) Set: ...") were counted as the item's own stats, even for a set
  you do not wear (Ironweave Boots showed +23 spell power and 5 Spell Penetration they do not have). Set bonuses are
  only counted for the pieces you really wear, as the "Set bonus" line shows.
- "Improves your chance to hit by 1.0%" (with a decimal) is read now; before, it was listed as not counted.

## v0.15.1

- Draconic Infused Emblem: an 8% chance on each damaging spell for its 35 spell power over 10 seconds, with no cooldown
  between procs (it was a sure proc with a cooldown).

## v0.15.0

- 25 more trinket effects from the Warlock SIM count in the fight when you wear them, among them Mark of the Champion,
  Rune of the Dawn, Royal Seal of Eldre'Thalas, Draconic Infused Emblem, Eye of the Beast, Burst of Knowledge, Mindtap
  Talisman, Second Wind, Golden Banana, Cannonball Runner, Goblin Mortar, Bolt's Charged Eyeball, Cursed Murloc Eye,
  Pimgib's Collar, Briarwood Reed, Rune of Perfection and the Enriched / Darkspear Voodoo Seals.
- New on the Fight tab: **Boss type** and **Zone**. Only trinkets care about them: bonuses against Demons, Undead,
  Dragonkin and so on, and effects that are stronger in some areas ("doubled in Marsh and Swamp areas"). A kind of enemy
  counts as its creature type too (a Satyr is a Demon). "Not set" = none of those bonuses count.
- A trinket's own hit of Holy or Nature damage no longer gets Curse of the Elements.
- Item sims of the zone trinkets use their stats without the zone bonus; the bonus counts when the Zone matches.
- Set bonuses that do something in the fight count when you wear the pieces: Magister's Regalia and Vestments of the
  Devout (5 pieces: a chance for 200 mana), Necropile Raiment (3: Necropile Drain), Rotmender's Raiment (4: mana when you
  run low, doubled in Haunted and Wasteland areas) and Violet Sorcerer's Vestments (4: a part of your Spirit regeneration
  also while casting, doubled in a Stronghold or City). Plain stat bonuses of sets were already in your character's numbers.
- Resistance and Spell Pierce follow the Warlock SIM's new model, fitted to Forever combat logs: each hit is resisted
  (or, with Spell Pierce past the boss's resistance, deals extra damage) in steps of 10%, and a damage-over-time tick
  rolls only a tenth of that. The default results do not change; Spell Pierce is worth about half of what it was.
- "Your spells pierce N Magical Resistance" on an item counts as Spell Pierce, and so does Rune of Perfection's bonus.
- The damage list names trinket hits and set bonuses (it showed a number for them).
- An item sim that completes or breaks a set bonus shows three numbers: what the item itself changes, what the set
  bonus changes, and the total. The number over a worn set piece on the character sheet includes the set bonus it keeps up.
- Resistances use your character's level (the new model depends on it); the rest is still played as a level 60 Warlock.
- New consumable on the Buffs tab: Wizard Oil (+24 spell damage).
- Draconic Infused Emblem: 75 seconds between its procs (was 60).
- Set bonuses: Dreadmist Raiment (3 pieces) gives 12 spell power (was 18); Deathmist Raiment's bonuses are 8 mana per 5
  seconds (2 pieces) and 12 spell power (5 pieces).
- Settings codes from the Warlock SIM in its new Pre-BiS gear mode (each build in its own items) load their buffs and
  fight settings; the addon keeps your own gear numbers and says so.

## v0.14.1

- Item sims: an "Equip: Improves your chance to get a critical strike by 1%." line (no "with spells", e.g. Emberfury
  Talisman) was counted but also listed as "Not counted". Crit that names no type counts for spells and attacks, so it
  is now read as spell crit and no longer listed; the same for "Improves your chance to hit by X%.". Crit or hit that
  names attacks only still does nothing for your spells.

## v0.14.0

- Wrack follows the Warlock SIM's new model: while you channel Wrack, Corruption, Bane of Agony and Siphon Life keep
  their normal ticks and get one extra tick at every half-way point between two of them that falls inside the channel.
  Bane of Agony's extra ticks grow with the time since it was cast, like its normal ones. Stopping Wrack changes
  nothing else, and a DoT that runs out leaves no smaller last tick. A half-way point gives its extra tick once, even
  when Wrack is cast again at that moment.
- Wrack cast while Wrack is channelling replaces it, like recasting any drain: the new Wrack runs its own 6 ticks and
  the ticks the old one had left are lost (before, they were added to the new one). If the new Wrack is resisted, the
  old one is lost too. The DoTs' extra ticks go on across the recast. The built-in builds never do this.

## v0.13.5

- Simming an item now ignores the enchant on the item you would take off: both sides (as you are, and with the new
  item) are simmed without it, so the two items are compared as they are. The result says which enchant was ignored,
  e.g. "Enchant ignored: Revelation on Witchblade". An enchant text the addon cannot read is named and still counted.

## v0.13.4

- The What if tab has two more boxes: **Shadow power** and **Fire power** (spell damage for that school only, like
  "Increases damage done by Shadow spells" on gear).

## v0.13.3

- From the official notes of Forever's patch of 2026-11-10:
  - Wrack deals 60 + 20% of your spell power per tick (was 60.2).
  - Bane of Havoc now takes a global cooldown. With 2 or more targets it is cast at the pull, and your first spell
    comes one global cooldown later. Incinerate builds lose about 1% against 2 or 3 targets; one target is unchanged.
- Amplify Curse stays up when its Bane of Agony misses: the next Bane of Agony still gets the bonus.
- Wrack DS casts Corruption before Bane of Agony, and uses a Nightfall proc only once it has 8 seconds or less left,
  so it does not cut a Wrack short at once. About +0.5%.

## v0.13.2

- New talents in the two Demo builds, as on the website (both still 2/31/18):
  - **Fire Demo:** Demonic Embrace 4, Demonic Energies 1, Demonic Brand 2.
  - **Shadow Demo:** Demonic Embrace 3, Demonic Energies 1, Demonic Brand 3.
- DPS barely moves: Fire Demo changes by less than 0.1% depending on race, and Shadow Demo is the same except a hair
  more for Undead.

## v0.13.1

- Shadow Demo and Fire Demo take 2 points of Demonic Embrace (+6% Stamina) instead of Master Summoner, as on the
  website. Still 2/31/18. Only Undead see a difference (Touch of the Grave grows with your health): about +0.07%.

## v0.13.0

- Forever's Wrack patch of 2026-11-10:
  - While you channel Wrack, your Corruption, Bane of Agony and Siphon Life tick twice as often. They last just as
    long. Bane of Doom and Immolate are not affected. A DoT that ends between two ticks deals the part of a tick it
    has built up.
  - Wrack deals 70% of its old damage, and its old +10% to your DoTs is gone.
  - Wrack cast again while it still channels does not cut it short: the new Wrack keeps the ticks the old one had left.
  - Soul Siphon counts only Corruption, Bane of Agony and Siphon Life (no longer Bane of Doom or Curse of the
    Elements).
- Wrack DS keeps Bane of Agony and Siphon Life up again (it used Bane of Doom and no Siphon Life before).
- Near the end of a fight, "is this DoT still worth casting" counts the faster ticks when Wrack is the filler (also
  on the helper bar).
- Same rules as the website's version of 2026-11-10.

## v0.12.1

- Three ready builds have new names, as on the website: **Shadow Demo** (was Demo Pact Shadow Bolt Succubus), **Fire
  Demo** (was Demo Pact Fire Imp) and **Incinerate Pandemic** (was Destro Incinerate Succubus). Their talents and
  priority lists are the same.

## v0.12.0

- New ready builds: **Wrack DS** (35/11/5, the Imp sacrificed, no demon out, Spellstone) replaces Wrack Succubus, and
  **Incinerate DS** (7/11/33, the Succubus sacrificed, no demon out, Firestone) is new. SM Ruin is gone. The five ready
  builds are Demo Pact Succubus SB, Demo Pact Fire, Incinerate Succubus, Incinerate DS and Wrack DS.
- Wrack DS only Life Taps right after a full Wrack (6 seconds after you last spent mana).
- Forever's patch of 2026-11-03: Wrack hits about twice as hard, Improved Drains no longer raises Wrack, Shadow and
  Flame gives 4-20% (was 2-10%), and Salvation is gone (no longer on the Buffs tab or read from your buffs).
- Build codes can use the new conditions of the website's priority editor (0.11.1 and 0.12.0): "needs a recast",
  "still pays off", "you know a spell", points in a talent, "a demon is out", "Keep Curse of the Elements up", mana
  needed for the rest of the fight, free mana ready, the shortest DoT time left, the time since you last spent mana, a
  spell's cast time and the execute % as numbers, and the full checks of Death Coil at the end, Searing Pain before Soul
  Fire and Life Tap for the pet. Conditions compare exactly, as the built-in priority actions do.
- If "Play it like" was set to a build that is gone, the closest ready build is used.
- Same rules as the website's version of 2026-11-04.

## v0.11.1

- Build codes from the website can now use the new conditions of its priority editor: "needs a recast", "still pays
  off", "you know a spell", points in a talent, "a demon is out", "Keep Curse of the Elements up", mana needed for the
  rest of the fight, free mana ready, the shortest DoT time left, a spell's cast time and the execute % as numbers, and
  the full checks of Death Coil at the end, Searing Pain before Soul Fire and Life Tap for the pet.
- Conditions compare exactly, as the built-in priority actions do; the mana % condition uses the same sum as Life Tap.
- The ready builds and their results are unchanged. Same rules as the website's version of 2026-11-01.

## v0.11.0

- New: the helper, off by default ("Helper" on the Character tab, or `/wsim helper`). On a raid boss a small bar shows
  the spell the sim would cast next with your character, the two after it, and cooldowns or a mana potion to use with
  it. The sim's own priority list decides, for the ready build your talents fit ("Play it like" on the Character tab).
- The bar also shows how many seconds the boss has left, worked out from how fast its health went down in the last 20
  seconds. The priority list plays with that time: DoTs that would not pay off any more are left out, Death Coil comes
  at the very end, Life Tap goes by the time left, and the execute phase starts at the boss's real health.
- Only on raid bosses: a boss encounter in a raid, or a boss you target (world bosses). Not in 5-player dungeons.
- It reads the boss's health, your mana, your buffs (Shadow Trance) and the boss's debuffs (your DoTs, Improved Shadow
  Bolt, Curse of the Elements) from the game. Should the game ever hide one of them from addons, the helper follows your
  own casts instead; without the boss's health the time shown is the fight length of the Fight tab, in grey.
- `/wsim helper move` lets you drag the bar where you want it. The key that casts a spell on your action bars is shown
  on its icon.
- The Character tab's "Sim!" button is narrower to make room for the box.

## v0.10.0

- Trinkets work in the fight: if you wear one whose effect the sim knows, it is used during the fight. 19 trinkets are
  known, among them Talisman of Ephemeral Power, Zandalarian Hero Charm, Talisman of Ascendance, Eye of Moam, The Black
  Book, Hazza'rah's Charm of Destruction, Shard of the Fallen Star, Warmth of Forgiveness and Darkmoon Card: Blue
  Dragon. "Trinkets" on the Fight tab sets when they are used: with your other cooldowns (the default), whenever ready,
  in the execute phase, or never. A mana trinket is used when its mana is missing.
- The enchant on your main hand counts too, if it does more than give stats: Revelation, Grand Sorcerer, Grand Arcanist
  and Insight. How often Revelation triggers is not known; the sim uses a guess.
- The Character tab names the trinkets and the enchant whose effects count. Item sims and the numbers on the
  character sheet count them as well: a trinket you wear is worth its use effect.
- Every ready build now uses "Life Tap by need": Life Tap only when the mana you have will not last the rest of the
  fight, and not while free mana (Innervate, Mana Tide, a potion, a rune or a mana trinket) is ready. With plenty of
  mana it taps less; with default settings the results stay the same.
- Wrack Succubus only channels Wrack while Corruption, Bane of Agony and Siphon Life all have at least 4 seconds left,
  and casts Shadow Bolt in between.
- Fixed: in item sims, a "Use:" or "Chance on hit:" line could be read as a stat the item always gives (Talisman of
  Ephemeral Power came out as +175 spell power all the time).
- "Destro Incinerate Imp" is gone (Destro Incinerate Succubus does better). Five ready builds remain.
- New on the Buffs tab: Dark Inspiration, +15% Spirit from a Shadow Priest in your party.
- Build codes from the website with conditions on built-in actions work in the addon, and settings codes keep the
  website's cheat mode (spells that always hit or always crit).
- Also in this version (0.9.9 had no release of its own): Troll Berserking lasts 15 seconds (was 10).
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.9

- Follows the Forever patch notes: Troll Berserking lasts 15 seconds (was 10). Its 10% haste and 3 minute cooldown are
  unchanged.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.8

- Follows more Forever patch notes:
  - Orc: Blood Fury has a 2 minute cooldown again (was 3 minutes).
  - Undead: Touch of the Grave can happen again 15 seconds after it did (was 25 seconds).
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.7

- A fight lasts 3 minutes by default again (it was 2 minutes), as on the website: fights in Forever are expected to be
  longer. Results come out about 1 to 2% lower. If your fight length was still 2 minutes it is moved to 3 once; a length
  you set after this update stays.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.6

- Follows the Forever patch notes of 2026-10-26:
  - Human: Ruthless gives +1% crit (was 2%); The Human Spirit gives +10% Spirit (was 5%).
  - Orc: Savage is gone, and Command is back: your demon deals 5% more damage (its spells, its melee and the Demonic
    Brand bonus).
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.5

- The ready build "Aff Pact Shadow Bolt Succubus" is gone: it gave nothing that "Demo Pact Shadow Bolt Succubus" does
  not. Six ready builds remain.
- "SM Ruin (classic)" is now called "SM Ruin".
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.4

- Your demon's melee now gets 8/17 of your spell hit, all of it counting: 17% spell hit gives 8% melee hit, and then the
  Succubus never misses (she can still be dodged). Below that she misses a little more than before. Its spells still hit
  as often as yours. Imp builds do not change.
- New on the Buffs tab: the Atiesh auras of a Warlock, a Mage or a Druid in your party, and Blood Pact from another
  Warlock's Imp.
- Innervate and Power Infusion have a "how many" box for when several Druids or Priests give you theirs. The next one
  comes when the last one is over.
- Build codes from the website that use your own rules, groups and variables in the priority list now work in the addon.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.3

- Gear codes tell the website more about each item: its item level, the level needed to wear it, its icon, its item set
  and its stats exactly as the game gives them. That way the website's gear builder can learn items it does not know yet.
- Spell Penetration and Spell Pierce are two stats now, as on the website. Spell Penetration lowers the boss's resistance
  down to 0, Spell Pierce can take it below 0. Which one an item has goes by its own words: a line that says "Spell
  Piercing" is Spell Pierce, one that says "Spell Penetration" is Spell Penetration. Item sims count both.
- Enchants on your necklace, belt and off-hand item are in the gear code too (Forever has them).
- Spell Penetration on the items you wear now counts when your character is read. The character sheet has no number
  for it, so the addon adds it up from your items and enchants.
- New on the Codes tab: "Bags too". With it ticked, "My gear as a code" also lists the items in your bags that you can
  wear.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.2

- Amplify Curse now makes your whole next Bane of Agony 50% stronger, its spell power part included. Before, it only
  raised the spell's base damage.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.9.1

- Your demon's melee now crits with your spell crit, and only with that (the same as its spells). Before, it had a
  crit of its own plus a melee crit from your Agility.
- Agility no longer does anything, so it is gone: Grace of Air Totem and Scroll of Agility IV are no longer on the Buffs
  tab, and Agility on items and enchants is not counted (an Agility enchant is no longer called unreadable). Old settings
  codes with them load without a notice.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.
- The addon now names its CurseForge page as its website, for addon managers.

## v0.9.0

- Follows the Forever patch of 2026-10-16:
  - Shadow Mastery gives 2/4/6/8/10% Shadow damage.
  - Malediction is gone. Grim Reach takes its place in the tree (range only, no damage). A character or build code that
    still has Malediction points gets them as Grim Reach, up to 2.
  - Human Ruthless: +2% crit with any weapon (no sword needed any more). Orc Savage: +1% crit. Both also count for your
    Succubus' melee.
  - Blood Fury: 3 minute cooldown.
  - Eureka! (Gnome): an 8 second buff. A damaging spell that finishes while it is up deals 10% more and costs 10% less;
    channelled spells only on the ticks that come while it lasts. Damage over time spells get nothing.
  - Touch of the Grave (Undead): 30% chance, then 25 seconds before it can happen again. It deals 5% of your maximum
    health and nothing raises that any more.
  - Windfury Totem and Flametongue Totem are gone from the Buffs tab (they only help players now, not your demon), and
    so is Tranquil Air Totem. Blessing of Salvation is now Salvation (same -30% threat).
  - Ready builds, searched again under the new rules: Aff Pact Shadow Bolt Succubus is now 8/31/12, Destro Incinerate
    Succubus 14/4/33, SM Ruin (classic) 30/0/21 and Wrack Succubus 33/0/18.
- Old settings codes with the removed totems load without a notice.
- After updating, your character is read again once and the numbers on the character sheet are worked out again.

## v0.8.0

- Gear codes: "My gear as a code" on the Codes tab turns everything you wear into a code for the website's gear
  builder: each item with its name and stats, and your enchants. Paste it there to look at your own gear on the website.
  An enchant whose text the addon cannot read is counted as 0 and named.
- Fixed: a Human Warlock's sword was never recognised, so Sword Specialization was left out when your character was read
  and in item sims.

## v0.7.0

- Sims stop as soon as the result is exact enough ("Stop early" on the Fight tab, on by default). The number of fights
  set is then the most that are played. Comparisons gain the most, because both sides play the same fights: What if,
  item sims, stat weights and the numbers on the character sheet often finish after a few dozen fights.
- Opening the window reads your character (out of combat), so "Read my character" is rarely needed.
- Below level 60 the addon says more clearly that its DPS is a level 60 number: on the Character tab, under a result,
  in the item panel and on the character sheet.

## v0.6.4

- If the game ever blocks an action of this addon, it is noted with the action and the time, and said once in chat.
  `/wsim blocked` lists them (and `/wsim dump` saves them for a bug report). The addon only listens; it changes nothing.

## v0.6.3

- Closing the window with Escape no longer brings up the message "WarlockSim has been blocked from an action only
  available to the Blizzard UI".

## v0.6.2

- Escape really closes the window now (the way 0.6.1 used did not work in the game).

## v0.6.1

- Escape closes the window.

## v0.6.0

- Minimap button: click opens or closes the window, right-click sims your character, drag moves it around the minimap.
  "Minimap button" on the Fight tab (or `/wsim minimap`) hides it.
- Key bindings: "Open or close the window" and "Sim my character", in the game's Key Bindings under AddOns.
- Your character and the numbers on your character sheet are kept over a `/reload` and a new login. The sheet numbers
  are only worked out again when your items, talents or settings changed.
- New tab "What if": your character with +10 spell power, +1% hit, +1% crit, +1% haste or +20 Intellect in one click,
  or any change you type in (a minus for less). It shows the change in DPS, the spells it comes from and what one point
  is worth. Both sides play the same fights.
- The number of fights of an item sim (and of the sheet numbers) can be set on the Fight tab ("Item sims").

## v0.5.1

- The total DPS on the character sheet now sits right above the weapon slots.
- Sim! answers sooner: the DPS and the spell bars are shown as soon as the first run is done, the stat weights follow.
  The list of builds also grows build by build.
- A sim asked for again with nothing changed is answered at once.
- New speed "Automatic", now the default: the sim takes more of each frame while you are out of combat and stays gentle
  while you fight. (Fight tab, "While simming".)
- The fight engine does the same work with half the function calls of the first version. The results are unchanged.
- The tip at the bottom of the window no longer gets cut off.

## v0.5.0

- Numbers on your character sheet: over every item you wear, the DPS that item is worth to you (your character as it is
  against the same character with that slot empty), and the DPS your character sims at. They are worked out in the
  background when you open the sheet and again when your items, talents or the sim's settings change. "Sheet numbers" on
  the Character tab switches them off.

## v0.4.1

- Item sims are on Shift + right-click by default. Alt + right-click and other clicks can be chosen on the Fight tab
  ("Sim an item with").

## v0.4.0

- The click for item sims can be chosen, or switched off, on the Fight tab. A tip line at the bottom of the window says
  which click it is.
- "Sim builds with your gear" (was "Rank the builds"): reads your character again, then plays every build of the sim
  with your gear numbers. Your own character's row is gold.
- Tabs are now Character, Builds, Buffs, Fight, Codes.
- Faster fight engine, and a third speed, "Fastest".

## v0.3.0

- Click an item in your bags, on your character sheet, at a vendor or in a loot window with the item-sim click: a small
  panel opens at the mouse and sims it against what you wear in that slot.
- An item you are wearing is simmed against an empty slot: what it is worth to you.

## v0.2.0

- "Sim this item" under the window of a clicked item link: your character as it is against your character with that one
  item changed, for rings and trinkets against both you wear. Shows what was counted ("+14 spell power, -1% hit").

## v0.1.1

- The addon is called Xn's Warlock Sim.

## v0.1.0

- First version: reads your character (talents, race, demon, sheet numbers), sims it and shows DPS, damage per spell and
  stat weights; ranks the sim's builds with your numbers; fight, buff and consumable settings; reads and writes the
  website's settings codes and build codes. `/wsim` opens the window.
