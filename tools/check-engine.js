// Plays the same fights in the DPS sim's own engine (JavaScript) and in the addon's engine (Lua, run by fengari) and
// compares them: total damage, damage / casts / misses / crits per spell, mana, health, threat, Life Taps.
//   node tools/check-engine.js            every scene, 4 fights each
//   node tools/check-engine.js 12         12 fights per scene
//   node tools/check-engine.js 4 pushback only scenes whose name contains "pushback"
// Must say OK after every change of WarlockSim/Engine.lua or Sim.lua and after every tools/gen-data.js.
const fs = require('fs'), path = require('path');
const ROOT = path.join(__dirname, '..');
const SIM = require('./sim-dir.js').simDir();               // the sim at the commit the addon is at
const { toLua } = require('./lua-ser.js');
const { newLua } = require('./lua-host.js');

const FIGHTS = parseInt(process.argv[2], 10) || 4, ONLY = process.argv[3] || '';
// CHECK_SHARD=i/n (tools/check-all.js runs several at once): only every n-th scene from the i-th (0-based); shard 0 also
// compares the stats and spell tables.
const SHARD = (process.env.CHECK_SHARD || '0/1').split('/').map(Number);
// app/gear-builder.js: WL.gearOffHandBlocked (sim v224: an off hand counts only while the main hand is not a two-hander; the
// engine asks it when it is there). Without the item list (WL.ITEMS), as in the addon, only a custom item tells its slot.
const WL = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM, ['tests/retired-builds.js', 'app/gear-builder.js'].filter(f => fs.existsSync(path.join(SIM, f))));
if (!WL.ITEMS) WL.ITEMS = {};
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua'].filter(f => fs.existsSync(path.join(ROOT, 'WarlockSim', f))));
host.run(fs.readFileSync(path.join(__dirname, 'check-engine.lua'), 'utf8'), '@check-engine.lua');

const missing = host.eval('return table.concat(WLX.ACTIONS_MISSING, ",")');
if (missing) { console.log('FAIL: priority actions of the sim that Engine.lua does not know: ' + missing); process.exit(1); }

// ---- scenes: a name and a list of [path, value] changes to the default settings ----
// opt: builds (keys; then every race, unless races), races, rotation / timeline / mod (change the build), noRow; has: what must
// have happened in some fight of the scene, or the scene tests nothing - a count of the result (chanEnds ...), 'early:Name'
// (a racial, trinket, potion or Power Infusion used more than 10 s before the Bane of Doom that did explode first exploded),
// 'use:Name' (used at all), 'prepull' (a worn item's pre-pull buff), 'unlike' (opt.unlike changes the build: the sim's total
// must differ from that build's in some fight), 'row:key' (a damage row with damage, e.g. 'row:trinket:5028'), 'regen' / 'leech'
// (health from regeneration ticks / leeching, sim v238), the log keys below (noteRules); hasNot: must not have happened; stats: compare the stats and spell table too
// (statsOnly: no fights); problems: how many problems WL.validateBuild must find, in both engines (true = some)
const S = (name, patch, opt) => Object.assign({ name, patch: patch || [] }, opt || {});
const RACES_ALL = WL.RACE_KEYS.concat(['none']);
// Wrack DS without Siphon Life and Wrack (Shadow Bolt the filler), as a copy from the website's editor would be: the rule stays in b.rules
const noSiphon = b => { delete b.talents.siphonLife; delete b.talents.wrack; b.talents.improvedCorruption = 5; delete b.talents.felConcentration;
  b.talents.felConcentration = 51 - Object.keys(b.talents).reduce((n, k) => n + b.talents[k], 0);   // the points left over
  b.rotation = b.rotation.filter(k => k !== 'rule:1' && k !== 'siphonLife').map(k => k === 'wrack' ? 'shadowBolt' : k); };
const scenes = [
  S('defaults'),
  S('no buffs', [['buffs.*.on', false], ['debuffs.*.on', false]]),
  S('max buffs', [['buffs.*.on', true], ['debuffs.*.on', true], ['consumables.flaskSupremePower.on', true], ['consumables.greaterArcaneElixir.on', true],
    ['consumables.shadowPower.on', true], ['consumables.elixirOwl.on', true], ['consumables.elixirSages.on', true], ['consumables.brilliantWizardOil.on', true],
    ['consumables.majorSpellblasting.on', true], ['consumables.demonicRune.on', true], ['consumables.bakedSalmon.on', true]]),
  S('hit-capped gear', [['gear.sp', 1000], ['gear.hitPct', 17], ['gear.critPct', 20], ['gear.int', 250], ['gear.spi', 100], ['gear.sta', 300], ['gear.hastePct', 6], ['gear.pierce', 40]]),
  S('poor gear, long fight', [['gear.sp', 150], ['gear.hitPct', 0], ['gear.critPct', 5], ['gear.int', 60], ['gear.spi', 20], ['gear.mp5', 12], ['fight.duration', 300]]),
  S('short fight', [['fight.duration', 35]]),
  S('2 targets', [['fight.targets', 2]]),
  S('3 targets multi-DoT', [['fight.targets', 3], ['fight.multiDot', true]]),
  S('movement + latency + travel', [['fight.moveEvery', 20], ['fight.moveDuration', 5], ['fight.latencyMs', 150], ['fight.travelMs', 400], ['fight.lifeTapWhileMoving', true]]),
  S('pushback', [['fight.hitEvery', 2], ['buffs.concentrationAura.on', true]]),
  S('precast soul fire, pull', [['fight.precast', 'soulFire'], ['options.activesPolicy', 'pull']]),
  S('precast shadow bolt, execute', [['fight.precast', 'shadowBolt'], ['options.activesPolicy', 'execute']]),
  S('high crit', [['gear.critPct', 25]], { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_ds'] }),
  // Improved Drains raises Drain Life but not Wrack (Forever patch of 2026-11-03)
  S('improved drains: not Wrack', [], { builds: ['wrack_ds'], mod: b => { b.talents.improvedDrains = 3; } }),
  S('improved drains: Drain Life', [], { builds: ['wrack_ds'], mod: b => { b.talents.improvedDrains = 3; b.rotation = b.rotation.slice(0, -1).concat(['drainLife']); } }),
  // Wrack makes Corruption, Bane of Agony and Siphon Life tick twice as often; Wrack cast on Wrack keeps the old one's ticks (patch of 2026-11-10)
  S('wrack: recast on itself', [], { builds: ['wrack_ds'], mod: b => {
    b.rotation = ['deathCoilFinisher', 'baneOfAgony', 'corruption', 'siphonLife', 'wrackDots', 'lifeTapNeed', 'wrack'];
    b.params = Object.assign({}, b.params, { wrackDots: { sec: 0 } });
    b.actWhen = Object.assign({}, b.actWhen, { wrackDots: { t: 'fight', what: 'elapsed', op: '>=', v: 20.5 } }); } }),
  S('wrack: Bane of Doom, pushback, movement', [['fight.duration', 200], ['fight.hitEvery', 2], ['fight.moveEvery', 25], ['fight.moveDuration', 4]],
    { builds: ['wrack_ds'], mod: b => { b.rotation = ['bane', 'corruption', 'siphonLife', 'lifeTapNeed', 'wrack']; } }),
  S('wrack: short fights, the end check', [['fight.duration', 47]], { builds: ['wrack_ds'] }),
  S('wrack: 2 targets multi-DoT, haste', [['fight.targets', 2], ['fight.multiDot', true], ['gear.hastePct', 8]], { builds: ['wrack_ds'] }),
  S('every race, pushback', [['fight.hitEvery', 1.5]],{ builds: ['demo_pact_fire', 'wrack_succubus', 'destro_incin_imp'] }),
  S('mana buffs + potions', [['buffs.manaTide.on', true], ['buffs.innervate.on', true], ['buffs.powerInfusion.on', true], ['buffs.manaSpring.on', true], ['buffs.restorativeTotems.on', true],
    ['consumables.majorManaPotion.on', true], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 240]]),
  S('several Druids and Priests', [['buffs.innervate.on', true], ['buffs.innervate.count', 3], ['buffs.powerInfusion.on', true], ['buffs.powerInfusion.count', 3],
    ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 400]]),
  S('party auras', [['buffs.atieshWarlock.on', true], ['buffs.atieshMage.on', true], ['buffs.atieshDruid.on', true], ['buffs.bloodPact.on', true]]),
  S('stat-weight test slots', [['extra.spi', 40], ['extra.mp5', 10], ['extra.spellPen', 20], ['combat.targetResist.shadow', 30], ['combat.targetResist.fire', 30], ['gear.spi', 0]]),
  S('pet melee hit, part of the misses left', [['gear.hitPct', 11]], { builds: ['demo_pact_succ_sb', 'wrack_succubus'] }),
  // the website's default since sim v181: an ideal Phase 1 raid (its buffs and consumables, Wizard Oil among them)
  S("the website's Phase 1 raid setup", [['buffs.*.on', false], ['consumables.*.on', false]].concat((WL.PAGE_BUFFS_ON || []).map(k => ['buffs.' + k + '.on', true]),
    (WL.PAGE_CONSUMABLES_ON || []).map(k => ['consumables.' + k + '.on', true]))),
  S('engineering', [['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.denseDynamite.on', true]]),
  S('book ranks, old dot rule, no curse', [['options.bookRanks', true], ['options.dotEndCheck', false], ['options.useCurseOfElements', false], ['debuffs.coeOther.on', true]]),
  S('spell pierce + resist', [['gear.pierce', 60], ['combat.targetResist.shadow', 30], ['combat.targetResist.fire', 70]]),
  // sim v213: of the elixirs only the largest amount of a stat counts; Arcane Intellect / Divine Spirit / Fortitude replace it
S('elixirs alone: Owl + Cerebral Cortex + Sages + Zanza', [['buffs.*.on', false], ['consumables.elixirOwl.on', true], ['consumables.cerebralCortex.on', true],
['consumables.elixirSages.on', true], ['consumables.spiritOfZanza.on', true]]),
S('elixirs under Arcane Intellect, Divine Spirit, Fortitude', [['consumables.elixirOwl.on', true], ['consumables.cerebralCortex.on', true],
['consumables.elixirSages.on', true], ['consumables.spiritOfZanza.on', true]]),
// sim v260: Owl, Sages and Mongoose one slot - the scenes above with both are old settings (the Owl counts); Sages's Spirit
// beside Zanza, and the Mongoose, on their own
S('v260 crit elixir: Sages + Zanza, no buffs', [['buffs.*.on', false], ['consumables.elixirSages.on', true], ['consumables.spiritOfZanza.on', true]]),
S('v260 crit elixir: the Mongoose, no buffs', [['buffs.*.on', false], ['consumables.elixirMongoose.on', true]]),
// sim v213: Spell Pierce beyond the resistance gives no bonus under a 1% share (5 points at level 60: none, 6: a bonus)
S('spell pierce 5 beyond zero resistance', [['gear.pierce', 5], ['combat.targetResist.shadow', 0], ['combat.targetResist.fire', 0]]),
S('spell pierce 6 beyond zero resistance', [['gear.pierce', 6], ['combat.targetResist.shadow', 0], ['combat.targetResist.fire', 0]]),
S('spell penetration + pierce + resist',[['gear.spellPen', 50], ['gear.pierce', 20], ['combat.targetResist.shadow', 30], ['combat.targetResist.fire', 120]]),
  S('no level resist, no 5s rule, no heal', [['combat.levelResist.on', false], ['combat.fsrSeconds', 0], ['fight.healAmount', 0]]),
  S('crit includes all, no pets', [['gear.critIncludesAll', true], ['options.includePetDamage', false]]),
  S('custom cooldown timeline', [['options.activesPolicy', 'custom'], ['options.activesTimeline', { racial: [10, 'exec'], pi: ['doom'], majorSpellblasting: [0, 130], demonicRune: [40] }],
    ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['consumables.demonicRune.on', true], ['fight.duration', 200]]),
  S('hellfire filler 3 targets', [['fight.targets', 3]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['hellfire']) }),
  S('rain of fire filler 2 targets', [['fight.targets', 2]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('drain life filler', [], { builds: ['sm_ruin_classic', 'wrack_succubus', 'wrack_ds'], rotation: r => r.slice(0, -1).concat(['drainLife']) }),
  S('pet swap at execute', [], { builds: ['demo_pact_succ_sb'], rotation: r => ['swapToImp'].concat(r) }),
  // a build's own rules, groups and variables (they come in build codes): the sim's own test build, and one with every condition
  S('rules, groups and variables', [], { builds: ['sm_ruin_classic'], mod: b => {
    b.rules = [{ spell: 'shadowBolt', name: 'Nightfall', when: { t: 'aura', aura: 'shadowTrance', op: '>', v: 0 } },
      { spell: 'corruption', when: { t: 'all', c: [{ t: 'dot', spell: 'corruption', op: '<=', v: 0 }, { t: 'var', name: 'Not ending' }] } }];
    b.vars = { 'Not ending': { cond: { t: 'fight', what: 'remaining', op: '>', v: { var: 'Min left' } } }, 'Min left': { num: 12 } };
    b.groups = { DoTs: ['rule:1', 'siphonLife'] };
    b.rotation = b.rotation.map(a => a === 'shadowTrance' ? 'rule:0' : a === 'corruption' ? 'group:DoTs' : a).filter(a => a !== 'siphonLife');
  } }),
  S('rules: every condition', [['fight.targets', 2], ['fight.multiDot', true]], { builds: ['destro_incin_imp', 'demo_pact_fire', 'wrack_succubus'], mod: b => {
    b.rules = [{ spell: 'lifeTap', when: { t: 'all', c: [{ t: 'mana', op: '<', v: 30 }, { t: 'fight', what: 'remaining', op: '>', v: { var: 'Ten' } }] } },
      { spell: 'deathCoil', when: { t: 'any', c: [{ t: 'fight', what: 'bossHp', op: '<', v: 20 }, { t: 'cd', spell: 'shadowburn', op: '>', v: 5 }, { t: 'any', c: [] }] } },
      { spell: 'searingPain', when: { t: 'all', c: [{ t: 'brand', op: '<=', v: 1 }, { t: 'not', c: { t: 'shards', op: '=', v: 0 } }, { t: 'dot', spell: 'immolate', op: '>=', v: 3 }] } },
      { spell: 'shadowburn', when: { t: 'var', name: 'Late' } },
      { spell: 'immolate', when: { t: 'all', c: [{ t: 'dot', spell: 'immolate', op: '=', v: 0 }, { t: 'aura', aura: 'coe', op: '>', v: 2 }] } },
      { spell: 'shadowBolt' }];
    b.vars = { Ten: { num: 10 }, Late: { cond: { t: 'fight', what: 'elapsed', op: '>=', v: 60 } } };
    b.groups = { Top: ['rule:0', 'rule:1'], Empty: [] };
    b.rotation = ['group:Top', 'group:Empty', 'rule:2', 'rule:3', 'rule:4'].concat(b.rotation.slice(0, -1)).concat(['rule:5']);
  } }),
  // the APL conditions of sim v154-v155: the built-in actions' own checks as conditions, cast time and execute as numbers
  S('rules: the built-in checks as conditions', [], { builds: ['demo_pact_fire', 'sm_ruin_classic', 'wrack_succubus', 'destro_incin_imp'], mod: b => {
    b.rules = [{ spell: 'lifeTap', when: { t: 'all', c: [{ t: 'manaNeed' }, { t: 'not', c: { t: 'freeMana' } }, { t: 'mana', op: '<', v: 40 }] } },
      { spell: 'corruption', when: { t: 'refresh', spell: 'corruption' } },
      { spell: 'immolate', when: { t: 'all', c: [{ t: 'paysOff', spell: 'immolate' }, { t: 'dot', spell: 'immolate', op: '<=', v: { cast: 'immolate' } }] } },
      { spell: 'searingPain', when: { t: 'all', c: [{ t: 'known', spell: 'searingPain' }, { t: 'fight', what: 'bossHp', op: '<', v: { exec: 1 } }, { t: 'talent', talent: 'ruin', op: '>=', v: 1 }] } },
      { spell: 'shadowBolt', when: { t: 'all', c: [{ t: 'talent', talent: 'improvedShadowBolt', op: '>=', v: 1 }, { t: 'aura', aura: 'isb', op: '<=', v: { cast: 'shadowBolt' } }] } },
      { spell: 'deathCoil', when: { t: 'check', act: 'deathCoilFinisher' } },
      { spell: 'wrack', when: { t: 'all', c: [{ t: 'pet' }, { t: 'minDot', op: '>', v: 4 }] } },
      { spell: 'curseOfElements', when: { t: 'all', c: [{ t: 'setting', key: 'coe' }, { t: 'aura', aura: 'coe', op: '<=', v: 0 }] } },
      { spell: 'shadowBolt' },
      { spell: 'lifeTap', when: { t: 'all', c: [{ t: 'fsr', op: '>=', v: 4 }, { t: 'mana', op: '<', v: 60 }] } }];
    b.actWhen = { shadowBolt: { t: 'not', c: { t: 'refresh', spell: 'siphonLife' } }, lifeTapPet: { t: 'check', act: 'lifeTapPet' } };
    b.rotation = ['rule:9', 'rule:0', 'rule:7', 'rule:1', 'rule:2', 'rule:5', 'rule:3', 'rule:4', 'rule:6'].concat(b.rotation.slice(0, -1)).concat(['rule:8']);
  } }),
  // sim v288: two conditions that stopped the fight in both engines. A filler whose own condition asks for the Death Coil
  // finisher (the check looks at the filler: it is not asked again from inside itself), as the action's condition ...
  S('rules: a filler that asks for the Death Coil finisher', [], { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_ds', 'wrack_ds'], mod: b => {
    const f = b.rotation[b.rotation.length - 1];
    b.rotation = b.rotation.filter(k => k !== 'deathCoilFinisher'); b.actWhen = Object.assign({}, b.actWhen, { [f]: { t: 'not', c: { t: 'check', act: 'deathCoilFinisher' } } });
  }, unlike: b => { delete b.actWhen[b.rotation[b.rotation.length - 1]]; return b; }, has: ['unlike'] }),
  // ... and as a rule's, through a named condition, with the finisher itself in the list
  S('rules: a filler rule that asks for the Death Coil finisher', [], { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_succubus'], mod: b => {
    b.vars = { Ending: { cond: { t: 'check', act: 'deathCoilFinisher' } } };
    b.rules = (b.rules || []).concat([{ spell: 'searingPain', when: { t: 'any', c: [{ t: 'var', name: 'Ending' }, { t: 'mana', op: '<', v: 20 }] } }]);
    b.actWhen = Object.assign({}, b.actWhen, { shadowBolt: { t: 'any', c: [{ t: 'var', name: 'Ending' }, { t: 'fight', what: 'elapsed', op: '<', v: 60 }] } });
    const r = 'rule:' + (b.rules.length - 1);
    b.rotation = b.rotation.slice(0, -1).filter(k => k !== 'shadowBolt').concat([r, 'shadowBolt', b.rotation[b.rotation.length - 1] === 'shadowBolt' ? 'searingPain' : b.rotation[b.rotation.length - 1]]);
  } }),
  // the cast time of a spell the build does not have: its plain cast time
  S('rules: the cast time of a spell the build does not have', [], { builds: ['demo_pact_succ_sb', 'wrack_ds', 'sm_ruin_classic'], mod: b => {
    b.rules = (b.rules || []).concat([{ spell: 'corruption', when: { t: 'dot', spell: 'corruption', op: '<=', v: { cast: 'incinerate' } } },
      { spell: 'searingPain', when: { t: 'fight', what: 'remaining', op: '<', v: { cast: 'incinerate' } } }, { spell: 'baneOfAgony', when: { t: 'dot', spell: 'baneOfAgony', op: '<', v: { cast: 'conflagrate' } } }]);
    const n = b.rules.length; b.rotation = ['rule:' + (n - 3), 'rule:' + (n - 2), 'rule:' + (n - 1)].concat(b.rotation.filter(k => k !== 'corruption'));
  }, unlike: b => { b.rules[b.rules.length - 3].when.v = 0; return b; }, has: ['unlike'] }),
  // trinkets and weapon enchants (the gear builder's slots; in the game: the items you wear)
  S('trinkets: spell power, pierce', [['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 21473 } } }], ['combat.targetResist.shadow', 60], ['combat.targetResist.fire', 60]]),
  S('trinkets: decay, stacks', [['gearBuilder', { on: true, slots: { trinket1: { id: 19950 }, trinket2: { id: 22678 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'execute' }]]),
  S('trinkets: school sp, crit tree', [['gearBuilder', { on: true, slots: { trinket1: { id: 249469 }, trinket2: { id: 19957 } } }], ['options.activesPolicy', 'execute']],
    { builds: ['demo_pact_fire', 'destro_incin_succ', 'sm_ruin_classic'] }),
  S('trinkets: ends on crit, black book', [['gearBuilder', { on: true, slots: { trinket1: { id: 272438 }, trinket2: { custom: { id: 19337 } } } }], ['gear.critPct', 20]]),
  S('trinkets: spirit, proc spirit', [['gearBuilder', { on: true, slots: { trinket1: { id: 272439 }, trinket2: { id: 19288 } } }], ['gear.spi', 0], ['gear.int', 20], ['fight.duration', 300]]),
  S('trinkets: mana, life tap by need', [['gearBuilder', { on: true, slots: { trinket1: { id: 23027 }, trinket2: { id: 20525 } } }], ['gear.int', 20], ['gear.spi', 0],
    ['consumables.majorManaPotion.on', true], ['buffs.innervate.on', true], ['fight.duration', 300]]),
  S('trinkets: hits', [['gearBuilder', { on: true, slots: { trinket1: { id: 21891 }, trinket2: { id: 274760 } } }], ['options.trinketUse', { trinket1: 'never', trinket2: 'cds' }], ['fight.duration', 400]]),
  S('trinkets: hits 2, ready', [['gearBuilder', { on: true, slots: { trinket1: { id: 13171 }, trinket2: { id: 10587 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }], ['gear.hitPct', 2]]),
  S('trinkets in a custom timeline', [['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }], ['options.activesPolicy', 'custom'],
    ['options.activesTimeline', { racial: [10], trinket1: [5, 100], trinket2: ['exec'] }], ['fight.duration', 200]]),
  // sim v178 (round 209): new trinket kinds, the boss type and the zone
  S('trinkets: hit, cost reduction', [['gearBuilder', { on: true, slots: { trinket1: { id: 13968 }, trinket2: { id: 11832 } } }], ['gear.hitPct', 2], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }]]),
  S('trinkets: Mindtap, Second Wind in the mountains', [['gearBuilder', { on: true, slots: { trinket1: { id: 18371 }, trinket2: { id: 11819 } } }], ['fight.zone', 'mountain'], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 300]]),
  S('trinkets: Golden Banana in a forest, Heart of the Primeval', [['gearBuilder', { on: true, slots: { trinket1: { id: 270226 }, trinket2: { id: 274615 } } }], ['fight.zone', 'forest'], ['buffs.*.on', true], ['options.trinketUse', { trinket1: 'ready', trinket2: 'cds' }]]),
  S('trinkets: Cannonball Runner vs undead, Goblin Mortar', [['gearBuilder', { on: true, slots: { trinket1: { id: 13382 }, trinket2: { id: 10577 } } }], ['fight.bossType', 'undead'], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }]]),
  S('trinkets: Draconic Emblem vs dragonkin, EZ-Thro Mortar', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 }, trinket2: { id: 260802 } } }], ['fight.bossType', 'dragonkin'], ['options.trinketUse', { trinket2: 'execute' }]]),
  S('trinkets: Cursed Murloc Eye vs murloc, Charged Eyeball', [['gearBuilder', { on: true, slots: { trinket1: { id: 273840 }, trinket2: { id: 280032 } } }], ['fight.bossType', 'murloc']]),
  S('trinkets: Charged Eyeball vs dinosaur, Delivery Bot in the snow', [['gearBuilder', { on: true, slots: { trinket1: { id: 280032 }, trinket2: { id: 274760 } } }], ['fight.bossType', 'dinosaur'], ['fight.zone', 'snowy'], ['fight.healAmount', 0]]),
  S('trinkets: equip vs satyr (a demon)', [['gearBuilder', { on: true, slots: { trinket1: { id: 23207 }, trinket2: { id: 18467 } } }], ['fight.bossType', 'satyr']]),
  S('trinkets: equip vs undead, imp mana', [['gearBuilder', { on: true, slots: { trinket1: { id: 19812 }, trinket2: { id: 18354 } } }], ['fight.bossType', 'undead']]),
  S('trinkets: zone equip in a marsh', [['gearBuilder', { on: true, slots: { trinket1: { id: 12930 }, trinket2: { id: 21565 } } }], ['fight.zone', 'marsh'], ['combat.targetResist.shadow', 40], ['combat.targetResist.fire', 40]]),
  S('consumables vs a boss type: Blessed Wizard Oil vs undead, Elemental Purging (not an elemental)', [['consumables.blessedWizardOil.on', true], ['consumables.elementalPurging.on', true], ['consumables.soaringPamplona.on', true], ['fight.bossType', 'undead']]),
  S('consumables vs a boss type: Elemental Purging vs elemental, Blessed Wizard Oil (not undead)', [['consumables.blessedWizardOil.on', true], ['consumables.elementalPurging.on', true], ['consumables.bakedSalmon.on', true], ['fight.bossType', 'elemental']]),
  S('Blade of Eternal Darkness', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 } } }], ['fight.duration', 300]]),
  S('Blade of Eternal Darkness: 3 targets multi-DoT, Curse of the Elements, a trinket', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, trinket1: { id: 18820 } } }], ['fight.targets', 3], ['fight.multiDot', true], ['options.useCurseOfElements', true], ['fight.travelMs', 300]]),
  // sim v224: Kindling Stave (a proc without mana, x3 against Plants, rolled on each enemy of Rain of Fire's cast), Book of the
  // Dead (an off hand whose use summons a fighter that swings on its own attack table; not under a two-hander)
  S('Kindling Stave vs plant, Rain of Fire on 3 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 11750 } } }], ['fight.bossType', 'plant'], ['fight.targets', 3]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('Kindling Stave vs a normal boss', [['gearBuilder', { on: true, slots: { mainHand: { id: 11750 } } }], ['fight.duration', 300]]),
  S('Kindling Stave: Rain of Fire on 2 targets, Curse of the Elements, travel, a trinket', [['gearBuilder', { on: true, slots: { mainHand: { id: 11750 }, trinket1: { id: 273840 } } }],
    ['fight.targets', 2], ['options.useCurseOfElements', true], ['fight.travelMs', 300], ['fight.bossType', 'plant']], { builds: ['destro_incin_imp', 'sm_ruin_classic'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  // sim v230: Decimation's damage at any boss health (only the Soul Fire buff below the execute line); Engulfing Shadows
  // binary (no Spell Pierce bonus); Draconic Infused Emblem on curses (v229) and once more per extra enemy of Rain of Fire
  S('Decimation: demo builds, long fight above execute', [['fight.duration', 360]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire'] }),
  S('Decimation: demo builds, no execute phase', [['fight.executePct', 0], ['fight.duration', 200]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire'] }),
  S('trinkets: Draconic Emblem, Curse of the Elements, Bane of Havoc on 2 targets', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 } } }], ['options.useCurseOfElements', true], ['fight.targets', 2]],
    { builds: ['destro_incin_succ', 'destro_incin_ds', 'demo_pact_fire'] }),
  S('trinkets: Draconic Emblem, Curse of the Elements, 3 targets multi-DoT', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 } } }], ['options.useCurseOfElements', true], ['fight.targets', 3], ['fight.multiDot', true]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds', 'sm_ruin_classic'] }),
  S('trinkets: Draconic Emblem vs dragonkin, Rain of Fire on 3 targets', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 } } }], ['fight.bossType', 'dragonkin'], ['fight.targets', 3]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('Blade of Eternal Darkness vs shadow resistance 60', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 } } }], ['combat.targetResist.shadow', 60], ['fight.duration', 300]]),
  S('Blade of Eternal Darkness vs 0 resistance, Spell Pierce 40, 2 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 } } }], ['combat.targetResist.shadow', 0], ['combat.targetResist.fire', 0], ['gear.pierce', 40], ['fight.targets', 2], ['fight.duration', 300]]),
  S('Book of the Dead with a one-hand main hand', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, offHand: { id: 13353 } } }], ['fight.duration', 200]]),
  S('Book of the Dead: when ready, no armor debuffs, Zarlas Snack Pouch vs plant', [['gearBuilder', { on: true, slots: { offHand: { id: 13353 }, trinket1: { id: 276744 } } }],
    ['options.trinketUse', { trinket1: 'ready', offHand: 'ready' }], ['debuffs.sunderArmor.on', false], ['debuffs.faerieFire.on', false], ['debuffs.exposeArmor.on', false], ['fight.bossType', 'plant']]),
  S('Book of the Dead: execute phase, long fight', [['gearBuilder', { on: true, slots: { offHand: { custom: { id: 13353 } } } }], ['options.trinketUse', { offHand: 'execute' }], ['fight.duration', 400]], { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_imp'] }),
  S('Book of the Dead in a custom timeline, short fight', [['gearBuilder', { on: true, slots: { offHand: { id: 13353 }, trinket1: { id: 18820 } } }], ['options.activesPolicy', 'custom'],
    ['options.activesTimeline', { racial: [10], trinket1: [5], offHand: [30] }], ['fight.duration', 70]], { builds: ['demo_pact_fire', 'destro_incin_imp', 'wrack_succubus'] }),
  S('Book of the Dead under a two-hander does not play', [['gearBuilder', { on: true, slots: { mainHand: { custom: { id: 11750, name: 'Kindling Stave', slot: 'twoHand', stats: {} } }, offHand: { id: 13353 } } }]],
    { noRow: 'trinket:13353' }),
  S('trinkets: zone equip in a forest', [['gearBuilder', { on: true, slots: { trinket1: { id: 271903 }, trinket2: { id: 270225 } } }], ['fight.zone', 'forest'], ['combat.targetResist.shadow', 40], ['combat.targetResist.fire', 40]]),
  S('trinkets: fire hits vs plant, Second Wind not in its zone', [['gearBuilder', { on: true, slots: { trinket1: { id: 13171 }, trinket2: { id: 11819 } } }], ['fight.bossType', 'plant'], ['fight.zone', 'desert'], ['options.trinketUse', { trinket1: 'ready' }]]),
  // sim v179 (round 210): set bonuses in the fight, the fitted resist model (DoT ticks a tenth), Spell Pierce on a trinket
  S('sets: Magister 5, Necropile 3', [['gearBuilder', { on: true, slots: { head: { id: 16686 }, chest: { id: 16688 }, legs: { id: 16687 }, hands: { id: 16684 }, feet: { id: 16682 }, wrist: { id: 14626 }, waist: { id: 14629 }, shoulder: { id: 14631 } } }], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 300], ['combat.targetResist.shadow', 30]]),
  S('sets: Rotmender 4 in a haunted area', [['gearBuilder', { on: true, slots: { head: { id: 271207 }, chest: { id: 271214 }, legs: { id: 286978 }, hands: { custom: { id: 286979 } } } }], ['fight.zone', 'haunted'], ['gear.int', 10], ['gear.spi', 0], ['fight.duration', 360]]),
  S('sets: Violet Sorcerer 4 in a city', [['gearBuilder', { on: true, slots: { head: { id: 273044 }, chest: { id: 273051 }, legs: { id: 286987 }, hands: { id: 286988 }, trinket1: { id: 11819 } } }], ['fight.zone', 'city'], ['gear.spi', 150], ['gear.int', 20], ['fight.duration', 300]]),
  S('sets: Violet Sorcerer 4, not in a city, three pieces of Magister', [['gearBuilder', { on: true, slots: { head: { id: 273044 }, chest: { id: 273051 }, legs: { id: 286987 }, hands: { id: 286988 }, feet: { id: 16682 }, wrist: { id: 16683 }, waist: { id: 16685 } } }], ['gear.spi', 80], ['fight.duration', 240]]),
  S('resist model: fitted, high resistance, level 40', [['combat.targetResist.shadow', 150], ['combat.targetResist.fire', 250], ['combat.casterLevel', 40]]),
  S('resist model: fitted, Spell Pierce past the curse, extra targets', [['gear.pierce', 120], ['combat.targetResist.shadow', 20], ['fight.targets', 3]]),
  // sim v205: each spell's resist rule (binary / hit / tick), demons resisted by the boss
  S('resist rules: Bane of Agony (binary) and ticks against resistance', [['combat.targetResist.shadow', 60]], { builds: ['sm_ruin_classic', 'wrack_ds', 'wrack_succubus'] }),
  S('resist rules: demons and binary spells, high resistance, no curse', [['combat.targetResist.shadow', 90], ['combat.targetResist.fire', 90], ['debuffs.*.on', false]], { builds: ['destro_incin_imp', 'demo_pact_fire', 'demo_pact_succ_sb'], rotation: r => r.filter(k => k !== 'curseOfElements') }),
  // sim v207: no partial resist above 75%, Rain of Fire ticks at a tenth; four trinkets and Dismantle
  S('resist rules: the 75% cap, very high resistance', [['combat.targetResist.shadow', 1500], ['combat.targetResist.fire', 1500], ['gear.pierce', 30]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_succubus'] }),
  S('resist rules: Rain of Fire ticks against resistance', [['fight.targets', 2], ['combat.targetResist.fire', 120]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('trinkets: Blackhands Breadth vs orc, 2 targets, Everlook Pathcarver', [['gearBuilder', { on: true, slots: { trinket1: { id: 13965 }, trinket2: { id: 274759 } } }], ['fight.bossType', 'orc'], ['fight.targets', 2], ['fight.multiDot', true], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }]]),
  S('trinkets: Everlook Pathcarver vs plant, Zarlas Snack Pouch', [['gearBuilder', { on: true, slots: { trinket1: { id: 274759 }, trinket2: { id: 276744 } } }], ['fight.bossType', 'plant'], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }]]),
  S('trinkets: Scented Runewood Brooch vs furbolg, Blackhands Breadth', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 }, trinket2: { id: 13965 } } }], ['fight.bossType', 'furbolg']]),
  S('trinkets: Scented Runewood Brooch not vs furbolg', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 }, trinket2: { id: 18467 } } }], ['fight.bossType', 'undead']]),
  S('weapon enchant: Dismantle vs mechanical', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 7210 } } }], ['fight.bossType', 'mechanical'], ['combat.dismantleChancePct', 30]]),
  S('weapon enchant: Dismantle not vs mechanical', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 7210 } } }], ['fight.bossType', 'beast']]),
  S('resist model: classic', [['combat.resistModel', 'classic'], ['gear.pierce', 40], ['combat.targetResist.shadow', 60], ['combat.targetResist.fire', 90]]),
  S('resist model: Rune of Perfection in a forest', [['gearBuilder', { on: true, slots: { trinket1: { id: 21565 }, trinket2: { id: 21566 } } }], ['fight.zone', 'forest'], ['combat.targetResist.shadow', 10], ['combat.targetResist.fire', 10]]),
  S('trinkets off: builder off', [['gearBuilder', { on: false, slots: { trinket1: { id: 18820 } } }]], { builds: ['demo_pact_succ_sb'] }),
  S('weapon enchant: Revelation', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 40]]),
  S('weapon enchant: Grand Sorcerer', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 }, trinket1: { id: 18820 } }, enchants: { mainHand: { id: 7942 } } }], ['gear.int', 20]]),
  S('weapon enchant: Grand Arcanist, Insight', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 7941 } } }]], { builds: ['demo_pact_fire', 'wrack_succubus'] }),
  S('weapon enchant: Insight', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8216 } } }], ['gear.spi', 0], ['fight.duration', 300]]),
  // sim v209: Revelation as measured (taken at the cast, area ticks trigger it); sim v214: a channel tick takes it, one roll per area tick
  S('Revelation: Drain Life filler', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 40]],
    { builds: ['sm_ruin_classic', 'wrack_succubus', 'aff_pact_succ_drain'], rotation: r => r.slice(0, -1).concat(['drainLife']) }),
  S('Revelation: Wrack, pushback', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 40], ['fight.hitEvery', 2]],
    { builds: ['wrack_ds', 'wrack_succubus'] }),
  S('Revelation: Hellfire filler 3 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['fight.targets', 3]],
    { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['hellfire']) }),
  S('Revelation: Rain of Fire filler 2 targets, low crit', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['fight.targets', 2], ['gear.critPct', 3], ['combat.revelationChancePct', 30]],
    { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('Revelation: travel time, pushback, 2 targets multi-DoT', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 40],
    ['fight.travelMs', 500], ['fight.hitEvery', 1.5], ['fight.targets', 2], ['fight.multiDot', true]], { builds: ['demo_pact_succ_sb', 'destro_incin_succ', 'sm_ruin_classic', 'demo_pact_fire'] }),
  S('Revelation: old chance rule (no crit factor), high crit', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationCritFactor', null], ['gear.critPct', 30]],
    { builds: ['destro_incin_imp', 'wrack_succubus'] }),
  // sim v209: demons - mana regen from your Intellect, live crit (own + your gear crit), school spell power, the Voidwalker halved
  S('demons: every pet, live crit, school spell power', [['gear.critPct', 18], ['gear.shadowSp', 60], ['gear.fireSp', 90]],
    { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_succubus', 'demo_pact_fire'] }),
  S('demons: Voidwalker', [['gear.critPct', 15]], { builds: ['demo_pact_succ_sb', 'sm_ruin_classic'], mod: b => { b.pet = 'voidwalker'; } }),
  S('demons: Felhunter', [['gear.critPct', 15], ['gear.shadowSp', 40]], { builds: ['demo_pact_succ_sb', 'sm_ruin_classic'], mod: b => { b.pet = 'felhunter'; } }),
  S('demons: crit from owner, no school spell power', [['petCrit.fromOwner', true], ['petSchoolSp', false], ['gear.shadowSp', 60]],
    { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_succubus'] }),
  S('demons: crit from owner, Voidwalker and Felhunter', [['petCrit.fromOwner', true]], { builds: ['sm_ruin_classic', 'destro_incin_imp'], mod: b => { b.pet = b.pet === 'succubus' ? 'voidwalker' : 'felhunter'; } }),
  S('demons: low Intellect, pets out of mana', [['gear.int', 0], ['fight.duration', 240]], { builds: ['demo_pact_fire', 'destro_incin_imp', 'demo_pact_succ_sb', 'wrack_succubus'],
    mod: b => { b.rotation = b.rotation.filter(k => k !== 'lifeTapPet'); b.talents.demonicEnergies = 0; } }),
  S('demons: Felhunter low Intellect, Imp with a trinket', [['gear.int', 0], ['gearBuilder', { on: true, slots: { trinket1: { id: 19812 }, trinket2: { id: 18354 } } }], ['fight.bossType', 'undead']],
    { builds: ['demo_pact_fire', 'sm_ruin_classic'], mod: b => { if (b.pet === 'succubus') b.pet = 'felhunter'; } }),
  S('demons: pet swap, Blood Fury and trinkets', [['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 249469 } } }], ['gear.fireSp', 50]],
    { builds: ['demo_pact_succ_sb'], rotation: r => ['swapToImp'].concat(r) }),
  // sim v209: set procs on cast time / per target, Insight's chance, Innervate on MP5, Hellfire's cast rolls nothing
  S('sets: Necropile 3, Violet Sorcerer 4, 3 targets multi-DoT, travel', [['gearBuilder', { on: true, slots: { head: { id: 273044 }, chest: { id: 273051 }, legs: { id: 286987 }, hands: { id: 286988 },
    wrist: { id: 14626 }, waist: { id: 14629 }, shoulder: { id: 14631 } } }], ['fight.targets', 3], ['fight.multiDot', true], ['options.useCurseOfElements', true], ['fight.travelMs', 300], ['gear.int', 20], ['fight.duration', 240]]),
  S('sets: Necropile 3, Violet Sorcerer 4 with Rain of Fire', [['gearBuilder', { on: true, slots: { head: { id: 273044 }, chest: { id: 273051 }, legs: { id: 286987 }, hands: { id: 286988 },
    wrist: { id: 14626 }, waist: { id: 14629 }, shoulder: { id: 14631 } } }], ['fight.targets', 3]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('sets: Necropile 3, Violet Sorcerer 4 with drains and Wrack', [['gearBuilder', { on: true, slots: { head: { id: 273044 }, chest: { id: 273051 }, legs: { id: 286987 }, hands: { id: 286988 },
    wrist: { id: 14626 }, waist: { id: 14629 }, shoulder: { id: 14631 } } }], ['fight.zone', 'city'], ['gear.int', 30]], { builds: ['wrack_ds', 'sm_ruin_classic'], rotation: r => r.slice(0, -1).concat(['drainLife']) }),
  S('Hellfire cast rolls no procs', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, trinket1: { id: 273840 }, wrist: { id: 14626 }, waist: { id: 14629 }, shoulder: { id: 14631 } },
    enchants: { mainHand: { id: 7942 } } }], ['fight.bossType', 'murloc'], ['fight.targets', 3]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['hellfire']) }),
  S('Rain of Fire cast without Touch of the Grave, procs', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, trinket1: { id: 273840 } }, enchants: { mainHand: { id: 8216 } } }],
    ['fight.bossType', 'murloc'], ['fight.targets', 2]], { builds: ['destro_incin_imp'], rotation: r => r.slice(0, -1).concat(['rainOfFire']) }),
  S('Innervate on MP5, not on Blessing of Wisdom or Mana Spring', [['buffs.innervate.on', true], ['buffs.innervate.count', 2], ['buffs.manaSpring.on', true], ['gear.mp5', 60], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 300]]),
  S('Innervate on MP5 from a trinket and Mageblood', [['buffs.innervate.on', true], ['buffs.blessingOfWisdom.on', false], ['consumables.greaterMageblood.on', true],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 271903 } } }], ['fight.zone', 'forest'], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 300]]),
  S('cheat mode', [['options.cheat', { hit: { shadowBolt: true, corruption: true, 'pet:melee': true, 'pet:firebolt': true, hellfire: true }, crit: { shadowBolt: true, immolate: true, 'pet:lashOfPain': true, 'pet:melee': true, incinerate: true } }],
    ['gear.hitPct', 0]]),
  S('dark inspiration + kings', [['buffs.darkInspiration.on', true], ['buffs.blessingOfKings.on', true], ['gear.spi', 120]]),
  S('wrack conditions off, own condition', [], { builds: ['wrack_succubus', 'wrack_ds', 'demo_pact_succ_sb'], mod: b => {
    b.actWhen = { shadowBolt: { t: 'fight', what: 'remaining', op: '>', v: 20 }, lifeTapNeed: { t: 'mana', op: '<', v: 50 } };
    if (b.rotation.indexOf('drainLife') < 0) b.rotation.push('drainLife');
  } }),
  // sim v289: Shadow Demo with two ranks of Shadow Bolt (the highest while there is mana for it and at the end), and as it was before
  // (one rank, Life Tap when needed, not in Doom's last 15 s); both ranks in rules, under Shadow Trance, on 2 targets, as the precast
  S('v289 Shadow Demo, two ranks', [['fight.duration', 240]], { builds: ['demo_pact_succ_sb'], fights: 8, has: ['row:shadowBolt', 'row:shadowBoltMax', 'unlike'], unlike: b => { b.rotation = b.rotation.filter(k => k !== 'shadowBoltMax'); return b; } }),
  S('v289 Shadow Demo, two ranks: other numbers, 25 s and Berserking', [['fight.duration', 25], ['fight.durationVarSec', 8]], { builds: ['demo_pact_succ_sb'], fights: 8, races: ['troll', 'orc'], mod: b => { b.params.shadowBoltMax = { pct: 100, sec: 4 }; }, has: ['row:shadowBolt', 'row:shadowBoltMax'] }),
  S('v289 Shadow Demo as it was until v288', [['fight.duration', 200]], { builds: ['demo_pact_succ_sb'], fights: 8, mod: b => { const o = WL.oldShadowDemo(); delete b.ranks; b.rotation = o.rotation; b.actWhen = o.actWhen; b.params = o.params; }, hasNot: ['row:shadowBoltMax'] }),
  S('v289 two ranks: Shadow Trance, a rule, precast, pushback', [['fight.precast', 'shadowBolt'], ['fight.hitEvery', 3], ['fight.duration', 150]],
    { builds: ['wrack_ds', 'sm_ruin_classic', 'aff_succ_sb'], problems: 0, has: ['row:shadowBolt', 'row:shadowBoltMax'], mod: b => { b.ranks = { shadowBolt: 3, nightfall: 5 }; const f = b.rotation.indexOf('shadowBolt'); b.rules = (b.rules || []).concat([{ spell: 'shadowBoltMax', when: { t: 'mana', op: '>=', v: 40 } }]);
      const k = 'rule:' + (b.rules.length - 1); if (f >= 0) b.rotation.splice(f, 0, k); else b.rotation.splice(b.rotation.length - 1, 1, k, 'shadowBolt'); } }),
  S('v289 two ranks: Decimation, Improved Shadow Bolt, 2 targets, book ranks', [['options.bookRanks', true], ['fight.targets', 2], ['fight.multiDot', true], ['fight.travelMs', 400], ['fight.precast', 'shadowBolt'], ['fight.executePct', 60]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_imp_sb'], has: ['row:shadowBoltMax'], mod: b => { if (b.rotation.indexOf('shadowBoltMax') < 0) b.rotation.splice(b.rotation.length - 1, 0, 'shadowBoltMax'); b.ranks = { shadowBolt: 2 }; } }),
  // sim v289: a timeline Life Tap or Hellfire waits for your health and is skipped when the next entry is due; the last one waits on
  S('v289 timeline: Hellfire without the health for it', [['fight.healAmount', 0], ['fight.distance', 5], ['fight.duration', 120]], { builds: ['destro_incin_succ', 'demo_pact_succ_sb'], has: ['row:hellfire', 'vsDiff', 'tlSkip:hellfire'], vs: [['fight.healAmount', 5000], ['fight.healEvery', 1]],
    timeline: [0, 15.5, 31, 46.5].map(t => ({ t, k: 'hellfire' })) }),
  S('v289 timeline: Life Tap every 2 s, no heals', [['fight.healAmount', 0], ['fight.duration', 70]], { builds: ['destro_incin_succ', 'wrack_ds'], has: ['vsDiff', 'tlSkip:lifeTap'], vs: [['fight.healAmount', 5000], ['fight.healEvery', 1]],
    timeline: Array.from({ length: 20 }, (x, i) => ({ t: 2 * i, k: 'lifeTap' })).concat([{ t: 41, k: 'corruption' }]) }),
  S('v289 timeline: the last Hellfire waits for heals, channels in the gap', [['fight.healAmount', 400], ['fight.healEvery', 5], ['fight.distance', 5], ['fight.duration', 120]], { builds: ['wrack_ds', 'destro_incin_imp'], has: ['row:hellfire'], timeline: [{ t: 0, k: 'hellfire' }, { t: 15.5, k: 'hellfire' }] }),
  // sim v289: Bane of Havoc only with its mana (Life Tap first); without heals not even that
  S('v289 Bane of Havoc short of mana', [['fight.targets', 3], ['fight.multiDot', true], ['debuffs.judgementOfWisdom.on', false], ['fight.duration', 400]], { builds: ['destro_incin_succ', 'destro_incin_ds'], fights: 8, has: ['havocTap'] }),
  S('v289 Bane of Havoc short of mana and health', [['fight.targets', 2], ['debuffs.judgementOfWisdom.on', false], ['gear.int', 0], ['fight.healAmount', 0], ['fight.duration', 200]], { builds: ['destro_incin_succ', 'destro_incin_ds'], fights: 8 }),
  // sim v289: the demon's cast at exactly its mana; a rule at "cooldown at most 0"
  S('v289 the Imp short of mana, latency 1.5 s', [['fight.latencyMs', 1500], ['debuffs.judgementOfWisdom.on', false], ['fight.duration', 650]], { builds: ['demo_pact_fire'], races: ['human', 'orc'], fights: 8 }),
  S('v289 rule: cooldown at most 0', [['fight.duration', 300]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], problems: 0, mod: b => { b.rules = (b.rules || []).concat([{ spell: 'deathCoil', when: { t: 'cd', spell: 'deathCoil', op: '<=', v: 0 } }]); b.rotation.splice(1, 0, 'rule:' + (b.rules.length - 1)); } }),
  S('v289 Wisdom of Ursol in a forest', [['gearBuilder', { on: true, slots: { back: { id: 279892 } } }], ['fight.zone', 'forest']], { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['human'], stats: true, vs: [['fight.zone', '']], has: ['vsDiff'] }),
  S('v289 Wisdom of Ursol in the snow: nothing', [['gearBuilder', { on: true, slots: { back: { id: 279892 } } }], ['fight.zone', 'snowy']], { builds: ['wrack_ds'], races: ['orc'], stats: true, vs: [['gearBuilder', { on: false }]], has: ['vsSame'], hasNot: ['vsDiff'] }),
  // sim v292: Revelation and Insight at the share of the spell's level (WL.spellLevelShare); an item's hit rolls Revelation (rollsRev)
  S('v292 Revelation: Prism of Duality hits roll it', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 }, trinket1: { id: 278304 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5], ['fight.duration', 300]], { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_ds'], races: ['human', 'orc'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'row:trinket:278304'] }),
  S('v292 Revelation: Blade of Eternal Darkness, Left Tusk of Umbrinoth, 3 targets multi-DoT', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, trinket2: { id: 278990 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5], ['fight.bossType', 'demon'], ['fight.targets', 3], ['fight.multiDot', true]], { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_ds'], races: ['undead'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'row:trinket:17780', 'row:trinket:278990'] }),
  S('v292 Revelation: Soulrip Staff', [['gearBuilder', { on: true, slots: { mainHand: { id: 278229 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['gnome'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'row:trinket:278229'] }),
  S('v292 Revelation: Kindling Stave', [['gearBuilder', { on: true, slots: { mainHand: { id: 11750 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5]], { builds: ['wrack_ds'], races: ['gnome'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'row:trinket:11750'] }),
  S('v292 Revelation: middle ranks, travel, 2 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5], ['fight.travelMs', 400], ['fight.targets', 2]], { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'sm_ruin_classic'], races: ['human', 'orc'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'unlike'], unlike: b => { delete b.ranks; return b; }, mod: b => { b.ranks = { shadowBolt: 6, nightfall: 7, searingPain: 4, immolate: 5, conflagrate: 2, incinerate: 1 }; } }),
  S('v292 Revelation: Rain of Fire rank 2, Hellfire rank 1', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8217 } } }], ['combat.revelationChancePct', 80], ['combat.revelationCritFactor', 0.5], ['fight.targets', 2], ['fight.distance', 5]], { builds: ['destro_incin_imp'], races: ['human'], vs: [['combat.revelationChancePct', 0]], has: ['vsDiff', 'unlike'], unlike: b => { delete b.ranks; return b; }, rotation: r => r.slice(0, -1).concat(['rainOfFire']), mod: b => { b.ranks = { rainOfFire: 2, hellfire: 1 }; } }),
  S('v292 Insight: middle ranks and a channel at a low rank', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8216 } } }], ['gear.spi', 200], ['fight.duration', 300]], { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'sm_ruin_classic'], races: ['human', 'undead'], has: ['unlike'], unlike: b => { delete b.ranks; return b; }, mod: b => { b.ranks = { shadowBolt: 5, nightfall: 6, corruption: 5, baneOfAgony: 4, immolate: 4, incinerate: 1, drainSoul: 1 }; } }),
  S('v292 Insight: a low rank on extra targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8216 } } }], ['gear.spi', 200], ['fight.targets', 3], ['fight.multiDot', true]], { builds: ['wrack_ds', 'sm_ruin_classic'], races: ['troll'], has: ['unlike'], unlike: b => { delete b.ranks; return b; }, mod: b => { b.ranks = { corruption: 5, baneOfAgony: 4, immolate: 4, shadowBolt: 5 }; } }),
  // sim v294 (a full check of the sim)
  S('v294 / v295 Eureka! multiplies with Decimation and the talents, its mana saving adds to Cataclysm\'s', [['fight.duration', 240]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ', 'destro_incin_ds', 'wrack_ds'], races: ['gnome'], fights: 8 }),
  // sim v296 (round 394): several boss types and zones at once
  S('v296 Demon and Undead: Rune of the Dawn and Royal Seal both count', [['gearBuilder', { on: true, slots: { trinket1: { id: 19812 }, trinket2: { id: 18467 } } }], ['fight.bossType', 'demon,undead']], { builds: ['wrack_ds', 'demo_pact_fire'], races: ['human', 'orc'], fights: 4, vs: [['fight.bossType', 'undead']], has: ['vsDiff'], stats: true }),
  S('v296 a Satyr among others is a Demon; a kind that does not fit changes nothing', [['gearBuilder', { on: true, slots: { trinket1: { id: 23207 }, trinket2: { id: 18467 } } }], ['fight.bossType', 'dragonkin,satyr']], { builds: ['wrack_ds'], races: ['orc'], fights: 4, vs: [['fight.bossType', 'satyr']], has: ['vsSame'], hasNot: ['vsDiff'], stats: true }),
  S('v296 Scented Runewood Brooch against Murlocs and Furbolgs', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 } } }], ['fight.bossType', 'murloc,furbolg']], { builds: ['destro_incin_imp', 'wrack_ds'], races: ['human', 'orc'], fights: 4, vs: [['fight.bossType', 'murloc']], has: ['vsDiff'] }),
  S('v296 Second Wind and Briarwood Reed: mountains and marsh', [['gearBuilder', { on: true, slots: { trinket1: { id: 11819 }, trinket2: { id: 12930 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['fight.zone', 'marsh,mountain']], { builds: ['wrack_ds', 'demo_pact_fire'], races: ['human'], fights: 4, vs: [['fight.zone', 'marsh']], has: ['vsDiff'], stats: true }),
  // sim v295 (rounds 391, 392): Improved Corruption / Bane of Agony and Aftermath multiply, Bane of Agony's ramp only on the base damage, Eureka! x 1.10
  S('v295 Improved Corruption and Bane of Agony multiply', [['fight.duration', 90]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['human', 'orc'], fights: 6, mod: b => { b.talents.improvedCorruption = 5; b.talents.improvedBaneOfAgony = 2; }, unlike: b => { b.talents.improvedCorruption = 0; b.talents.improvedBaneOfAgony = 0; return b; }, has: ['unlike', 'row:baneOfAgony'] }),
  S('v295 Aftermath multiplies on Immolate\'s hit', [['fight.duration', 90]], { builds: ['destro_incin_ds', 'destro_incin_succ', 'demo_pact_fire'], races: ['human', 'gnome'], fights: 6, mod: b => { b.talents.aftermath = 5; }, unlike: b => { b.talents.aftermath = 0; return b; }, has: ['unlike', 'row:immolate'] }),
  ...[17, 23, 29, 35, 41].map(d => S('v295 Bane of Agony cut off by the end, ' + d + ' s', [['fight.duration', d]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['human', 'troll'], fights: 10, has: ['row:baneOfAgony'] })),
  S('v295 Bane of Agony on 3 enemies, little and much spell power', [['fight.targets', 3], ['fight.multiDot', true], ['gear.sp', 100], ['fight.duration', 45]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], fights: 6, has: ['row:baneOfAgony'] }),
  S('v295 Eureka! on channel ticks: Drain Life, Wrack', [['fight.duration', 60]], { builds: ['wrack_ds'], races: ['gnome'], fights: 20, mod: b => { b.talents.improvedDrains = 3; }, rotation: r => r.slice(0, -1).concat(['drainLife']), has: ['row:drainLife'] }),
  S('v294 Eureka! with Burst of Knowledge and Robes of Insight', [['gearBuilder', { on: true, slots: { trinket1: { id: 11832 }, chest: { id: 940 } } }], ['options.trinketUse', { trinket1: 'ready', chest: 'ready' }], ['fight.duration', 200], ['debuffs.judgementOfWisdom.on', false]],
    { builds: ['demo_pact_fire', 'destro_incin_ds', 'wrack_ds'], races: ['gnome', 'orc'], fights: 8, vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 temporary crit reaches the demon and item hits', [['gearBuilder', { on: true, slots: { trinket1: { id: 272438 }, trinket2: { id: 278304 }, mainHand: { id: 17780 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['fight.duration', 90]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ'], fights: 8, vs: [['gearBuilder', { on: true, slots: { trinket2: { id: 278304 }, mainHand: { id: 17780 } } }]], has: ['vsDiff', 'row:pet:firebolt', 'row:trinket:278304'] }),
  S("v294 Blackhand's Breadth and Hazza'rah's Charm: not the demon's; Golden Banana's Intellect is", [['gearBuilder', { on: true, slots: { trinket1: { id: 13965 }, trinket2: { id: 19957 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }], ['fight.targets', 2]], { builds: ['demo_pact_fire', 'demo_pact_succ_sb', 'destro_incin_succ'], races: ['human', 'orc'] }),
  S('v294 Golden Banana in a forest: Intellect crit for the demon and item hits', [['gearBuilder', { on: true, slots: { trinket1: { id: 270226 }, mainHand: { id: 17780 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['fight.zone', 'forest'], ['fight.duration', 60], ['petCrit.fromOwner', true]],
    { builds: ['demo_pact_fire', 'demo_pact_succ_sb'], races: ['human', 'undead'], fights: 10, vs: [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 } } }]], has: ['vsDiff'] }),
  S('v294 temporary hit reaches the demon', [['gearBuilder', { on: true, slots: { trinket1: { id: 13968 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['gear.hitPct', 0], ['fight.duration', 60]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ'], fights: 10, vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 Frozen Heart of the Mountain and Demonic Brand, snow', [['gearBuilder', { on: true, slots: { trinket1: { id: 249469 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['fight.zone', 'snowy'], ['fight.duration', 60]],
    { builds: ['demo_pact_fire', 'demo_pact_succ_sb'], fights: 8, has: ['row:pet:brand', 'unlike'], unlike: b => { delete b.talents.demonicBrand; return b; }, rotation: r => r.slice(0, -1).concat(['searingPain']),
      mod: b => { b.talents.demonicBrand = b.talents.demonicBrand || 1; } }),
  S('v294 a demon out of mana wakes for Life Tap and Judgement of Wisdom', [['debuffs.judgementOfWisdom.on', true], ['fight.duration', 200], ['fight.fireShield', true], ['pets.imp.mana', 400], ['pets.imp.mp5PerOwnerInt', 0.1]],
    { builds: ['demo_pact_fire'], races: ['human', 'orc', 'undead'], fights: 8, rotation: r => r.filter(k => k !== 'lifeTapPet'), vs: [['debuffs.judgementOfWisdom.on', false]], has: ['petOom', 'vsDiff'] }),
  S('v294 a demon out of mana wakes for Life Tap alone', [['debuffs.judgementOfWisdom.on', false], ['fight.duration', 200], ['pets.imp.mana', 300], ['pets.imp.mp5PerOwnerInt', 0.1]], { builds: ['demo_pact_fire', 'demo_pact_succ_sb'], races: ['human', 'orc'], fights: 8, has: ['petOom'],
    mod: b => { b.ranks = null; b.pet = 'imp'; }, rotation: r => ['lifeTapBelow'].concat(r.filter(k => k !== 'lifeTapPet')) }),
  S('v294 trinket Spirit with Blessing of Kings: Serenity Field, Blue Dragon', [['gearBuilder', { on: true, slots: { trinket1: { id: 272439 }, trinket2: { id: 19288 } } }], ['options.trinketUse', { trinket1: 'ready' }], ['buffs.blessingOfKings.on', true], ['debuffs.judgementOfWisdom.on', false], ['fight.duration', 240]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ', 'destro_incin_ds', 'wrack_ds'], fights: 6, rotation: r => ['lifeTapBelow'].concat(r), vs: [['buffs.blessingOfKings.on', false]], has: ['vsDiff'] }),
  S("v294 Eluvi'tor and Energy Cloak, Kings", [['gearBuilder', { on: true, slots: { mainHand: { id: 284042 }, back: { id: 9397 } } }], ['options.trinketUse', { mainHand: 'ready' }], ['buffs.blessingOfKings.on', true], ['debuffs.judgementOfWisdom.on', false], ['fight.duration', 240]],
    { builds: ['destro_incin_ds', 'wrack_ds', 'demo_pact_fire'], fights: 8, vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 bombs and area trinkets hit three enemies', [['fight.targets', 3], ['fight.multiDot', true], ['fight.distance', 5], ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.denseDynamite.on', true],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 21891 }, trinket2: { id: 10577 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ', 'destro_incin_ds', 'wrack_ds'], vs: [['fight.targets', 1]], has: ['vsDiff', 'row:item:goblinSapper', 'row:trinket:21891', 'row:trinket:10577'] }),
  S('v294 Gigaflux Reactivator, Cloak of Fire on 1 and 3 enemies at 5 yd', [['fight.targets', 3], ['fight.distance', 5], ['gearBuilder', { on: true, slots: { head: { id: 9492 }, back: { id: 14134 } } }], ['options.trinketUse', { head: 'ready', back: 'ready' }], ['fight.duration', 200]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_ds'], vs: [['fight.targets', 1]], has: ['vsDiff', 'row:trinket:9492', 'row:trinket:14134'] }),
  S('v294 Cloak of Fire at 20 yd: never; head and back with your cooldowns', [['fight.distance', 20], ['gearBuilder', { on: true, slots: { head: { id: 9492 }, back: { id: 14134 } } }], ['options.trinketUse', { back: 'execute' }]], { builds: ['wrack_ds', 'demo_pact_fire'], has: ['row:trinket:9492'], hasNot: ['row:trinket:14134'] }),
  S('v294 use set to never on head, chest, back, main hand', [['gearBuilder', { on: true, slots: { head: { id: 9492 }, chest: { id: 940 }, back: { id: 9397 }, mainHand: { id: 284042 } } }], ['options.trinketUse', { head: 'never', chest: 'never', back: 'never', mainHand: 'never' }]], { builds: ['wrack_ds'], vs: [['gearBuilder', { on: false }]], has: ['vsSame'], hasNot: ['vsDiff', 'row:trinket:9492'] }),
  S('v294 Rain of Fire on 3 enemies: Prism of Duality and Left Tusk on each', [['fight.targets', 3], ['fight.bossType', 'demon'], ['gearBuilder', { on: true, slots: { trinket1: { id: 278304 }, trinket2: { id: 278990 } } }]],
    { builds: ['destro_incin_succ', 'demo_pact_fire'], races: ['human', 'gnome'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), vs: [['fight.targets', 1]], has: ['vsDiff', 'row:trinket:278304', 'row:trinket:278990'] }),
  S('v294 Rain of Fire on 3 enemies: Scented Runewood Brooch, Necropile Raiment, Emblem', [['fight.targets', 3], ['fight.bossType', 'furbolg'], ['gearBuilder', { on: true, slots: { trinket1: { id: 269741 }, trinket2: { id: 22268 }, chest: { id: 14626 }, wrist: { id: 14629 }, legs: { id: 14632 } } }]],
    { builds: ['destro_incin_succ', 'demo_pact_fire'], races: ['human', 'gnome'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), has: ['row:trinket:269741'] }),
  S('v294 Spire of Hakkar, 40 s', [['gearBuilder', { on: true, slots: { mainHand: { id: 10844 } } }], ['fight.duration', 40]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'destro_incin_succ', 'destro_incin_ds', 'wrack_ds'], fights: 12, has: ['row:trinket:10844'] }),
  S('v294 Farraki Kris on 3 enemies', [['gearBuilder', { on: true, slots: { mainHand: { id: 274647 } } }], ['fight.targets', 3], ['fight.multiDot', true], ['fight.duration', 60]], { builds: ['wrack_ds', 'destro_incin_ds', 'demo_pact_succ_sb'], fights: 10, has: ['row:trinket:274647'] }),
  S('v294 Searing Dagger on 2 enemies, Rain of Fire', [['gearBuilder', { on: true, slots: { mainHand: { id: 273003 } } }], ['fight.targets', 2], ['fight.multiDot', true]], { builds: ['destro_incin_ds', 'wrack_ds'], has: ['row:trinket:273003'], rotation: r => r.slice(0, -1).concat(['rainOfFire', r[r.length - 1]]) }),
  S('v294 channels that miss', [['gear.hitPct', 0], ['fight.duration', 200]], { builds: ['wrack_ds', 'sm_ruin_classic', 'demo_pact_succ_sb'], fights: 8, rotation: r => r.slice(0, -1).concat([r[r.length - 1] === 'wrack' ? 'wrack' : 'drainLife']) }),
  S('v294 timeline: a channel in a gap is cut inside its own global cooldown', [['fight.distance', 5], ['fight.duration', 60]], { builds: ['wrack_ds', 'destro_incin_succ'], fights: 6, rotation: () => ['hellfire'],
    mod: b => { b.timeline = []; for (let t = 0; t < 59; t += 2.7) b.timeline.push({ t: Math.round(t * 10) / 10, k: 'searingPain' }); } }),
  S('v294 the Eureka! cost check with little mana', [['debuffs.judgementOfWisdom.on', false], ['buffs.arcaneIntellect.on', false], ['gear.int', 0], ['gear.mp5', 0], ['fight.duration', 150]],
    { builds: ['destro_incin_ds', 'demo_pact_fire', 'destro_incin_succ'], races: ['gnome'], fights: 30 }),
  S('v294 the Eureka! cost check with Burst of Knowledge, little mana', [['debuffs.judgementOfWisdom.on', false], ['buffs.arcaneIntellect.on', false], ['gear.int', 0], ['gear.mp5', 0], ['fight.duration', 15], ['options.activesPolicy', 'execute'], ['fight.executePct', 60], ['gear.int', -190], ['gearBuilder', { on: true, slots: { trinket1: { id: 11832 }, trinket2: { id: 18820 }, chest: { id: 940 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'execute', chest: 'ready' }]],
    { builds: ['destro_incin_ds', 'demo_pact_fire', 'wrack_ds'], races: ['gnome', 'orc', 'troll'], fights: 40 }),
  S('v294 temporary crit on Searing Dagger hits', [['gearBuilder', { on: true, slots: { trinket1: { id: 270226 }, trinket2: { id: 272438 }, mainHand: { id: 273003 } } }], ['options.trinketUse', { trinket1: 'ready', trinket2: 'ready' }], ['fight.zone', 'forest'], ['fight.duration', 60]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_ds'], races: ['human', 'orc'], fights: 25, has: ['row:trinket:273003'] }),
  S('v294 a demon out of mana wakes for Judgement of Wisdom: her melee, a Firebolt in the air', [['debuffs.judgementOfWisdom.on', true], ['fight.travelMs', 700], ['fight.duration', 200], ['pets.succubus.mana', 300], ['pets.succubus.mp5PerOwnerInt', 0.05], ['pets.imp.mana', 300], ['pets.imp.mp5PerOwnerInt', 0.05]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire'], races: ['human', 'orc'], fights: 10, has: ['petOom'] }),
  S('v294 bombs on three enemies, Curse of the Elements on the boss only', [['fight.targets', 3], ['fight.multiDot', false], ['fight.distance', 5], ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['options.useCurseOfElements', true], ['fight.duration', 400]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_ds'], races: ['human', 'orc'], fights: 6, has: ['row:item:goblinSapper'] }),
  S('v294 Lieutenant Commander\'s Dreadgear 4 pieces: a faster Immolate', [['gearBuilder', { on: true, slots: { head: { id: 23282 }, chest: { id: 23283 }, legs: { id: 23296 }, feet: { id: 23297 } } }]], { builds: ['destro_incin_ds', 'demo_pact_fire'], vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 Champion\'s Threads 4 pieces: a faster Immolate', [['gearBuilder', { on: true, slots: { head: { id: 227090 }, chest: { id: 227092 }, legs: { id: 227094 }, feet: { id: 227097 } } }]], { builds: ['destro_incin_ds', 'demo_pact_fire'], vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 Lieutenant Commander\'s Threads 4 pieces: a faster Immolate', [['gearBuilder', { on: true, slots: { head: { id: 227091 }, chest: { id: 227093 }, legs: { id: 227095 }, feet: { id: 227096 } } }]], { builds: ['destro_incin_ds', 'demo_pact_fire'], vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('v294 Dreadgear 4 pieces: a faster Immolate', [['gearBuilder', { on: true, slots: { head: { id: 23255 }, chest: { id: 22855 }, legs: { id: 22865 }, feet: { id: 22881 } } }]], { builds: ['destro_incin_ds', 'demo_pact_fire'], vs: [['gearBuilder', { on: false }]], has: ['vsDiff'] }),
  S('timeline', [], { builds: ['demo_pact_fire', 'sm_ruin_classic'], timeline: [{ t: 0, k: 'curseOfElements' }, { t: 1.5, k: 'corruption' }, { t: 3.5, k: 'immolate' }, { t: 30, k: 'lifeTap' }, { t: 45, k: 'soulFire' }, { t: 60, k: 'drainLife' }] }),
  // sim v212: under 'doom' a build without Bane of Doom pops racial / potion / Power Infusion right before its first filler;
  // Blood Fury and Power Infusion also wait for the Amplify Curse Bane of Agony (options.activesAmpLeft s left); Berserking on the pull
  S('wrack DS cooldowns: Doom rule, Power Infusion, potion', [['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]], { builds: ['wrack_ds', 'wrack_succubus'] }),
  S('wrack DS cooldowns: no wait for the Bane (activesAmpLeft 0)', [['options.activesAmpLeft', 0], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]], { builds: ['wrack_ds'] }),
  S('wrack DS cooldowns: activesAmpLeft 8, long fight, two Priests', [['options.activesAmpLeft', 8], ['buffs.powerInfusion.on', true], ['buffs.powerInfusion.count', 2],
    ['consumables.majorSpellblasting.on', true], ['fight.duration', 300]], { builds: ['wrack_ds'] }),
  S('wrack DS cooldowns: short fight, no potion', [['buffs.powerInfusion.on', true], ['fight.duration', 40]], { builds: ['wrack_ds'] }),
  S('wrack DS cooldowns: custom timeline, unplaced racial and Power Infusion', [['options.activesPolicy', 'custom'], ['options.activesTimeline', { majorSpellblasting: [25] }],
    ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['fight.duration', 200]], { builds: ['wrack_ds'] }),
  S('wrack DS cooldowns: custom timeline, every row unplaced', [['options.activesPolicy', 'custom'], ['options.activesTimeline', {}], ['options.activesAmpLeft', 12],
    ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]], { builds: ['wrack_ds', 'sm_ruin_classic'] }),
  // sim v233: the reaction time after a channel (fight.channelEndDelayMs), clips after a reaction time (fight.clipReaction),
  // Wrack cast again on itself after its tick N (params.wrack.tick; recastTick of an own rule)
  S('channel reaction: both off (the rules before v233)', [['fight.channelEndDelayMs', 0], ['fight.clipReaction', false]],
    { builds: ['wrack_ds', 'wrack_succubus', 'sm_ruin_classic', 'aff_pact_succ_drain'] }),
  S('channel reaction: end delay 300', [['fight.channelEndDelayMs', 300]], { builds: ['wrack_ds', 'wrack_succubus', 'sm_ruin_classic', 'aff_pact_succ_drain'], has: ['chanEnds', 'chanDelay', 'clipped'] }),
  S('channel reaction: end delay 0, clip reaction on', [['fight.channelEndDelayMs', 0]], { builds: ['wrack_ds', 'wrack_succubus'] }),
  S('channel reaction: end delay 5000', [['fight.channelEndDelayMs', 5000]], { builds: ['wrack_ds'], rotation: r => r.slice(0, -1).concat(['drainLife']) }),
  S('channel reaction: latency 100, Wrack', [['fight.latencyMs', 100]], { builds: ['wrack_ds', 'wrack_succubus'], has: ['chanEnds', 'clipped'] }),
  S('channel reaction: latency 100, Drain Life filler', [['fight.latencyMs', 100]], { builds: ['wrack_ds', 'sm_ruin_classic', 'aff_pact_succ_drain'],
    rotation: r => r.slice(0, -1).concat(['drainLife']), has: ['chanEnds', 'clipped'] }),
  S('channel reaction: clip reaction off', [['fight.clipReaction', false]], { builds: ['wrack_ds', 'wrack_succubus', 'sm_ruin_classic'], has: ['chanEnds', 'clipped'] }),
  S('channel reaction: pushback, Wrack', [['fight.hitEvery', 2]], { builds: ['wrack_ds', 'wrack_succubus'], has: ['chanEnds', 'chanPushEnds', 'clipped'] }),
  S('channel reaction: pushback, Drain Life filler, latency 60', [['fight.hitEvery', 2], ['fight.latencyMs', 60]], { builds: ['wrack_ds', 'sm_ruin_classic', 'aff_pact_succ_drain'],
    rotation: r => r.slice(0, -1).concat(['drainLife']), has: ['chanEnds', 'chanPushEnds'] }),
  S('channel reaction: pushback, clip reaction off, end delay 300', [['fight.hitEvery', 2], ['fight.clipReaction', false], ['fight.channelEndDelayMs', 300]],
    { builds: ['wrack_ds', 'wrack_succubus'], has: ['chanPushEnds'] }),
  S('channel reaction: Hellfire filler, 3 targets', [['fight.targets', 3]], { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['clipped'] }),
  S('channel reaction: nothing but Hellfire, 3 targets', [['fight.targets', 3]], { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: () => ['curseOfElements', 'hellfire'], has: ['chanEnds'] }),
  S('channel reaction: Rain of Fire filler, 3 targets, pushback', [['fight.targets', 3], ['fight.hitEvery', 2], ['fight.latencyMs', 50]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), has: ['chanEnds'] }),
  S('channel reaction: Wrack again after tick 5', [], { builds: ['wrack_ds', 'wrack_succubus'], mod: b => { b.params = Object.assign({}, b.params, { wrack: { tick: 5 } }); }, has: ['chanRecasts', 'clipped'] }),
  S('channel reaction: Wrack again after tick 3, latency 50', [['fight.latencyMs', 50]], { builds: ['wrack_ds', 'wrack_succubus'],
    mod: b => { b.params = Object.assign({}, b.params, { wrack: { tick: 3 } }); }, has: ['chanRecasts'] }),
  S('channel reaction: Wrack again after tick 5, end delay 1500', [['fight.channelEndDelayMs', 1500]], { builds: ['wrack_ds'],
    mod: b => { b.params = Object.assign({}, b.params, { wrack: { tick: 5 } }); }, has: ['chanEnds', 'clipped'] }),
  S('channel reaction: Wrack again after tick 2, pushback, clip reaction off', [['fight.hitEvery', 2], ['fight.clipReaction', false]], { builds: ['wrack_ds', 'wrack_succubus'],
    mod: b => { b.params = Object.assign({}, b.params, { wrack: { tick: 2 } }); }, has: ['chanPushEnds', 'chanRecasts'] }),
  S('channel reaction: an own Wrack line again after tick 4', [], { builds: ['wrack_ds', 'wrack_succubus'],
    mod: b => { b.rules = [{ spell: 'wrack', recastTick: 4 }]; b.rotation = b.rotation.map(k => k === 'wrack' ? 'rule:0' : k); }, has: ['chanRecasts'] }),
  S('channel reaction: an own Drain Life line again after tick 2', [], { builds: ['sm_ruin_classic', 'wrack_ds'],
    mod: b => { b.rules = [{ spell: 'drainLife', recastTick: 2 }]; b.rotation = b.rotation.slice(0, -1).concat(['rule:0']); }, has: ['chanRecasts'] }),
  S('channel reaction: move every 20 s for 3 s', [['fight.moveEvery', 20], ['fight.moveDuration', 3]], { builds: ['wrack_ds', 'wrack_succubus', 'sm_ruin_classic'], has: ['chanEnds'] }),
  S('channel reaction: move, Wrack again after tick 5, latency 30', [['fight.moveEvery', 25], ['fight.moveDuration', 4], ['fight.latencyMs', 30]], { builds: ['wrack_ds', 'wrack_succubus'],
    mod: b => { b.params = Object.assign({}, b.params, { wrack: { tick: 5 } }); }, has: ['chanRecasts'] }),
  S('channel reaction: a Wrack and a Drain Life in a timeline', [['fight.latencyMs', 40]], { builds: ['wrack_ds', 'wrack_succubus'], has: ['chanEnds', 'clipped'],
    timeline: [{ t: 0, k: 'corruption' }, { t: 2, k: 'wrack' }, { t: 12, k: 'drainLife' }, { t: 14.2, k: 'baneOfAgony' }, { t: 40, k: 'wrack' }, { t: 60, k: 'lifeTap' }] }),
  // sim v234: under 'doom' (and unplaced rows of a custom timeline) a cooldown that would lose more than a quarter of a use by
  // waiting for the Doom explosion goes right before the first filler; Eureka! always before a filler
  S('cooldowns before Doom: 45 s', [['fight.duration', 45], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 22678 }, trinket2: { id: 19950 } } }]], { has: ['use:Blood Fury', 'use:Eureka!', 'use:Power Infusion'], builds: ['destro_incin_succ'], races: ['orc', 'gnome'] }),
  S('cooldowns before Doom: 60 s', [['fight.duration', 60], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 21891 } } }]], { builds: ['sm_ruin_classic'], races: ['troll', 'human'] }),
  S('cooldowns before Doom: 80 s', [['fight.duration', 80], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 22678 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ascendance', 'early:The Restrained Essence of Sapphiron', 'early:Major Spellblasting Potion'], builds: ['destro_incin_succ', 'demo_pact_succ_sb'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: 100 s', [['fight.duration', 100], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 249469 } } }]], { has: ['use:Blood Fury', 'use:Power Infusion'], hasNot: ['early:Talisman of Ephemeral Power', 'early:Blood Fury', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['destro_incin_succ', 'sm_ruin_classic'], races: ['orc', 'gnome'] }),
  S('cooldowns before Doom: 130 s, a trinket that hits', [['fight.duration', 130], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 13171 }, trinket2: { id: 23046 } } }]], { has: ["early:Smokey's Lighter"], builds: ['destro_incin_imp'], races: ['troll', 'undead'] }),
  S('cooldowns before Doom: 150 s', [['fight.duration', 150], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 21473 }, trinket2: { id: 19950 } } }]], { has: ['early:Blood Fury', 'early:Major Spellblasting Potion', 'early:Zandalarian Hero Charm'], builds: ['sm_ruin_classic', 'demo_pact_fire'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: 192 s, not the length of the single fight', [['fight.duration', 192], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 21891 }, trinket2: { id: 21473 } } }]], { has: ['early:Shard of the Fallen Star'], builds: ['destro_incin_succ', 'sm_ruin_classic'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: 200 s, every race', [['fight.duration', 200], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 272438 }, trinket2: { id: 19957 } } }]], { has: ["early:Hazza'rah's Charm of Destruction", 'early:Major Spellblasting Potion', 'early:Power Infusion', 'early:Berserking'], builds: ['destro_incin_succ'] }),
  S('cooldowns before Doom: 240 s, two Priests', [['fight.duration', 240], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['buffs.powerInfusion.count', 2], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 272439 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Power Infusion', 'early:Berserking'], builds: ['destro_incin_succ'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: Book of the Dead, 100 s', [['fight.duration', 100], ['consumables.elementalPurging.on', true], ['fight.bossType', 'elemental'], ['itemSummons', true],   // sim v257: its Skeleton only with Count item summons on
    ['gearBuilder', { on: true, slots: { offHand: { id: 13353 }, trinket1: { id: 274615 } } }]], { has: ['early:Book of the Dead'], builds: ['destro_incin_succ'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: Elemental Purging, 160 s', [['fight.duration', 160], ['consumables.elementalPurging.on', true], ['fight.bossType', 'elemental'],
    ['gearBuilder', { on: true, slots: { offHand: { id: 13353 }, trinket1: { id: 274615 } } }]], { has: ['early:Potion of Elemental Purging', 'early:Blood Fury'], builds: ['destro_incin_succ'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: 2 targets multi-DoT', [['fight.duration', 215], ['fight.targets', 2], ['fight.multiDot', true], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Power Infusion', 'early:Berserking'], builds: ['destro_incin_succ', 'sm_ruin_classic'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: movement, latency', [['fight.duration', 200], ['fight.moveEvery', 12], ['fight.moveDuration', 4], ['fight.latencyMs', 80], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Major Spellblasting Potion', 'early:Power Infusion', 'early:Berserking'], builds: ['destro_incin_succ'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: a priority without a filler', [['fight.duration', 200], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['sm_ruin_classic'], races: ['orc', 'gnome'], rotation: r => r.slice(0, -1) }),
  S('cooldowns before Doom: a filler with a condition', [['fight.duration', 200], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['sm_ruin_classic'], races: ['orc', 'gnome'],
    mod: b => { b.actWhen = { shadowBolt: { t: 'fight', what: 'elapsed', op: '>', v: 12 } }; b.rotation = b.rotation.concat(['drainLife']); } }),
  S('cooldowns before Doom: no Bane of Doom', [['fight.duration', 200], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['use:Blood Fury', 'use:Power Infusion'], builds: ['destro_incin_succ'], races: ['orc', 'troll'], rotation: r => r.map(k => k === 'bane' ? 'baneOfAgony' : k) }),
  S('cooldowns before Doom: the pull', [['fight.duration', 200], ['options.activesPolicy', 'pull'], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Blood Fury', 'early:Major Spellblasting Potion', 'early:Power Infusion', 'early:The Restrained Essence of Sapphiron'], builds: ['destro_incin_succ'], races: ['orc', 'gnome'] }),
  S('cooldowns before Doom: the execute phase', [['fight.duration', 200], ['options.activesPolicy', 'execute'], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['use:Blood Fury', 'use:Power Infusion'], hasNot: ['early:Talisman of Ephemeral Power', 'early:Blood Fury', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['destro_incin_succ'], races: ['orc', 'gnome'] }),
  S('cooldowns before Doom: custom, some placed', [['fight.duration', 200], ['options.activesPolicy', 'custom'], ['options.activesTimeline', { racial: [10], trinket1: [5, 'doom'] }], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]],
    { has: ['early:Talisman of Ephemeral Power', 'early:Blood Fury', 'early:Berserking', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['destro_incin_succ', 'sm_ruin_classic'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: custom, the others placed', [['fight.duration', 200], ['options.activesPolicy', 'custom'], ['options.activesTimeline', { pi: [75], majorSpellblasting: ['doom'], trinket2: [80] }], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]],
    { has: ['early:Talisman of Ephemeral Power', 'early:Berserking'], builds: ['destro_incin_succ'], races: ['orc', 'troll'] }),
  S('cooldowns before Doom: a fight timeline', [['fight.duration', 200], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true], ['gearBuilder', { on: true, slots: { trinket1: { id: 18820 }, trinket2: { id: 23046 } } }]], { has: ['early:Talisman of Ephemeral Power', 'early:Major Spellblasting Potion', 'early:Power Infusion'], builds: ['demo_pact_fire', 'sm_ruin_classic', 'destro_incin_succ'], races: ['orc', 'gnome'],
    timeline: [{ t: 0, k: 'baneOfDoom' }, { t: 1.5, k: 'corruption' }, { t: 3, k: 'immolate' }, { t: 5, k: 'incinerate' }, { t: 5, k: 'shadowBolt' }, { t: 7, k: 'searingPain' }, { t: 9, k: 'incinerate' }, { t: 12, k: 'shadowBolt' }] }),
  S('Eureka! before a filler: Doom rule', [['fight.duration', 200]], { has: ['early:Eureka!'], builds: ['destro_incin_succ', 'demo_pact_fire', 'sm_ruin_classic', 'wrack_ds'], races: ['gnome'] }),
  S('Eureka! before a filler: short fight, no filler', [['fight.duration', 70]], { builds: ['sm_ruin_classic'], races: ['gnome'], rotation: r => r.slice(0, -1) }),
  S('Eureka! before a filler: custom, unplaced', [['options.activesPolicy', 'custom'], ['options.activesTimeline', { pi: [10] }], ['buffs.powerInfusion.on', true]], { has: ['early:Eureka!'], builds: ['destro_incin_succ', 'demo_pact_fire'], races: ['gnome'] }),
  S('Eureka! before a filler: custom, placed at 20 s and Doom', [['options.activesPolicy', 'custom'], ['options.activesRacialSplit', true], ['options.activesTimeline', { racial_gnome: [20, 'doom'] }]], { has: ['early:Eureka!'], builds: ['destro_incin_succ'], races: ['gnome'] }),
  // sim v234: Headmaster's Charge (used before the pull, +20 Intellect, stacks with everything), the race's Intellect in the crit
  S("Headmaster's Charge: no buffs", [['buffs.*.on', false], ['gearBuilder', { on: true, slots: { mainHand: { id: 13937 } } }]], { builds: ['destro_incin_succ'], races: RACES_ALL, statsOnly: true, stats: true, has: ['prepull'] }),
  S("Headmaster's Charge: Kings, Arcane Intellect, Elixir of the Owl", [['buffs.blessingOfKings.on', true], ['buffs.arcaneIntellect.on', true], ['consumables.elixirOwl.on', true],
    ['gearBuilder', { on: true, slots: { mainHand: { id: 13937 }, trinket1: { id: 18820 } } }]], { builds: ['sm_ruin_classic'], races: ['gnome', 'troll'], stats: true, has: ['prepull'] }),
  S("Headmaster's Charge: Elixir of the Owl alone, a custom item, Book of the Dead does not play", [['buffs.*.on', false], ['consumables.elixirOwl.on', true],
    ['gearBuilder', { on: true, slots: { mainHand: { custom: { id: 13937, name: "Headmaster's Charge", slot: 'twoHand', stats: {} } }, offHand: { id: 13353 } } }]],
    { builds: ['wrack_ds'], races: ['gnome', 'orc'], stats: true, has: ['prepull'], noRow: 'trinket:13353' }),
  S("Headmaster's Charge: the worn items off", [['gearBuilder', { on: false, slots: { mainHand: { id: 13937 } } }]], { builds: ['wrack_ds'], races: ['orc'], stats: true, hasNot: ['prepull'] }),
  S("race crit: crit includes all, Headmaster's Charge", [['gear.critIncludesAll', true], ['gearBuilder', { on: true, slots: { mainHand: { id: 13937 } } }]], { builds: ['wrack_ds'], races: RACES_ALL, statsOnly: true, stats: true, has: ['prepull'] }),
  S('race crit: every race, low crit, oil, Kings', [['gear.critPct', 1], ['consumables.brilliantWizardOil.on', true], ['buffs.blessingOfKings.on', true]], { builds: ['destro_incin_imp', 'wrack_ds', 'demo_pact_fire'], races: RACES_ALL, statsOnly: true, stats: true }),
  // sim v234: Wrack DS casts Bane of Agony / Siphon Life again a little early when it is free (its own rules)
  S('wrack DS: its early recasts', [], { builds: ['wrack_ds'], races: ['troll', 'undead'], has: ['unlike'], unlike: b => { b.rotation = b.rotation.filter(k => !/^rule:/.test(k)); return b; }, problems: 0 }),
  S('wrack DS: without Siphon Life, its rule not in the priority', [], { builds: ['wrack_ds'], races: ['orc', 'gnome'], problems: 0, mod: b => {
    noSiphon(b); } }),
  S('wrack DS: without Siphon Life, its rule in a group', [], { builds: ['wrack_ds'], races: ['orc'], problems: 1, mod: b => {
    noSiphon(b); b.groups = { Spare: ['rule:1'] }; } }),
  // sim v237 (the rules of v237; the has keys are listed above noteRules): Curse of the Elements recast with 3 s left
  S('v237: Curse of the Elements again with 3 s left, 400 s', [['fight.duration', 400]], { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_ds'], races: ['orc', 'undead'], has: ['coeRefresh'] }),
  S('v237: Curse of the Elements again with 3 s left, 3 targets multi-DoT, 400 s', [['fight.duration', 400], ['fight.targets', 3], ['fight.multiDot', true]],
    { builds: ['sm_ruin_classic', 'destro_incin_succ'], races: ['gnome', 'orc'], has: ['coeRefresh', 'coeRefreshX'] }),
  // Insight: 35% per landing, 45 s cooldown, a cast at an extra target rolls too (one roll per cast)
  S('v237: Insight on extra targets, 3 targets multi-DoT', [['gearBuilder', { on: true, slots: { mainHand: { id: 1 } }, enchants: { mainHand: { id: 8216 } } }],
    ['fight.targets', 3], ['fight.multiDot', true], ['fight.duration', 300], ['gear.spi', 60]], { builds: ['sm_ruin_classic', 'demo_pact_fire', 'destro_incin_succ'], has: ['buffX:Insight'] }),
  // Draconic Infused Emblem rolls on the 2nd / 3rd target's hits too
  S('v237: Draconic Emblem on extra targets, 3 targets multi-DoT, dragonkin', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 } } }], ['fight.targets', 3], ['fight.multiDot', true], ['fight.bossType', 'dragonkin']],
    { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_ds'], races: ['orc', 'troll'], has: ['buffX:Draconic Infused Emblem'] }),
  // Rain of Fire's cast priced at 1 s for the items that proc on cast time, on every enemy in its area (Blade of Eternal Darkness too now)
  S('v237: Blade of Eternal Darkness on Rain of Fire casts, 3 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 } } }], ['fight.targets', 3], ['fight.duration', 240]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), has: ['rofProc:trinket:17780'] }),
  S('v237: Kindling Stave on Rain of Fire casts, 2 targets, a plant', [['gearBuilder', { on: true, slots: { mainHand: { id: 11750 } } }], ['fight.targets', 2], ['fight.bossType', 'plant']],
    { builds: ['destro_incin_imp'], races: ['orc', 'gnome', 'undead'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), has: ['rofProc:trinket:11750'] }),
  // Blood Fury raises Demonic Brand's Shadow-only spell power too
  S('v237: Blood Fury and Demonic Brand, Shadow spell power', [['options.activesPolicy', 'pull'], ['gear.shadowSp', 40], ['consumables.majorSpellblasting.on', true]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire'], races: ['orc'], has: ['brandFury'] }),
  // Magister's / Devout 5: every cast that costs mana (curses, Bane of Havoc, Hellfire, summons, the precast), never Life Tap
  S("v237: Magister's 5 on curses and Bane of Havoc, 2 targets", [['gearBuilder', { on: true, slots: { head: { id: 16686 }, chest: { id: 16688 }, legs: { id: 16687 }, hands: { id: 16684 }, feet: { id: 16682 } } }],
    ['fight.targets', 2], ['gear.int', 20], ['gear.spi', 0], ['fight.duration', 240]], { builds: ['destro_incin_succ', 'destro_incin_ds', 'demo_pact_fire'], has: ['manaCast:baneOfHavoc', 'manaCast:curseOfElements'] }),
  S("v237: Magister's 5 on Hellfire, 3 targets", [['gearBuilder', { on: true, slots: { head: { id: 16686 }, chest: { id: 16688 }, legs: { id: 16687 }, hands: { id: 16684 }, feet: { id: 16682 } } }],
    ['fight.targets', 3]], { builds: ['destro_incin_imp'], races: ['orc', 'gnome', 'human'], rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['manaCast:hellfire'] }),
  S("v237: Vestments of the Devout 5 on the precast and a summon", [['gearBuilder', { on: true, slots: { head: { id: 16693 }, chest: { id: 16690 }, legs: { id: 16694 }, hands: { id: 16692 }, feet: { id: 16691 } } }],
    ['fight.precast', 'soulFire']], { builds: ['demo_pact_succ_sb'], rotation: r => ['swapToImp'].concat(r), fights: 12, has: ['manaCast:precast', 'manaCast:summon:imp'],
    mod: b => { b.talents.felDomination = 1; b.talents.agonizingFlames = 2; } }),   // the swap needs Fel Domination
  // Blood Fury / the potion / Power Infusion right before a Life Tap or a curse whose GCD holds the Doom explosion
  S('v237: cooldowns at the Doom explosion before a Life Tap or a curse, 120 s', [['fight.duration', 120], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]],
    { builds: ['demo_pact_fire', 'demo_pact_succ_sb', 'sm_ruin_classic', 'destro_incin_succ'], races: ['orc', 'troll', 'gnome'], fights: 12, has: ['boomPop:Blood Fury', 'boomPopTap:Power Infusion'] }),
  // ... before a Life Tap for mana (no Life Tap action in the priority: every Life Tap is one for the next cast's mana)
  S('v237: cooldowns at the Doom explosion before a Life Tap for mana, low mana', [['fight.duration', 120], ['gear.int', 0], ['gear.spi', 0], ['gear.mp5', 0], ['buffs.*.on', false],
    ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]], { builds: ['demo_pact_fire', 'sm_ruin_classic', 'destro_incin_succ'], races: ['orc', 'troll'], fights: 12,
    rotation: r => r.filter(k => !/^lifeTap/.test(k)), has: ['boomPopTap:Blood Fury', 'boomPopTap:Major Spellblasting Potion'] }),
  // ... before a curse: an own rule casts Curse of the Elements while Bane of Doom has 3 s or less left
  S('v237: cooldowns at the Doom explosion before a curse', [['fight.duration', 150], ['buffs.powerInfusion.on', true], ['consumables.majorSpellblasting.on', true]],
    { builds: ['demo_pact_fire', 'sm_ruin_classic', 'destro_incin_succ'], races: ['orc', 'troll'], has: ['boomPopCurse:Berserking', 'boomPopCurse:Power Infusion'], mod: b => {
      b.rules = [{ spell: 'curseOfElements', when: { t: 'all', c: [{ t: 'dot', spell: 'baneOfDoom', op: '>', v: 0 }, { t: 'dot', spell: 'baneOfDoom', op: '<=', v: 3 }] } }];
      b.rotation = ['rule:0'].concat(b.rotation); } }),
  // fight length: +- seconds (the default now), +- % (codes made before), none, and a draw below 1 s
  S('v237: fight length +-10% (the way before)', [['fight.durationVarMode', 'pct']]),
  S('v237: fight length without variation', [['fight.durationVarSec', 0]], { builds: ['wrack_ds', 'destro_incin_imp'], races: ['orc'] }),
  S('v237: fight length +-30 s of a 20 s fight', [['fight.duration', 20], ['fight.durationVarSec', 30]], { builds: ['demo_pact_fire', 'wrack_ds'], races: ['orc', 'undead'], fights: 12, has: ['durClamp'] }),
  // demons: their own crit + your gear's crit, the rule before the patch of 2026-12-01 (petCrit.fromOwner false; the default is true now)
  S('demons: own crit + gear crit (before the patch of 2026-12-01)', [['petCrit.fromOwner', false], ['gear.critPct', 12]], { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_succubus', 'demo_pact_fire'] }),
  // sim v238: spell ranks per build (build.ranks; the Shadow Trance cast at the Nightfall rank), validated
  S('v238 ranks: Shadow Bolt, DoTs, Life Tap, Drain Life, Nightfall rank', [['fight.duration', 240]],
    { builds: ['ds_ruin_classic', 'sm_ruin_classic', 'wrack_succubus', 'aff_pact_succ_drain', 'wrack_ds'], problems: 0, has: ['rank', 'tranceRank', 'unlike'], unlike: b => { delete b.ranks; return b; },
      mod: b => { b.ranks = { shadowBolt: 6, corruption: 3, lifeTap: 5, nightfall: 7, immolate: 5, drainLife: 4, siphonLife: 3, baneOfAgony: 5 }; } }),
  S('v238 ranks: Rank 2 filler, "Highest" Nightfall, book ranks', [['options.bookRanks', true]],
    { builds: ['ds_ruin_classic', 'sm_ruin_classic', 'demo_pact_succ_sb', 'aff_pact_succ_sb'], problems: 0, has: ['rank', 'unlike'], unlike: b => { delete b.ranks; return b; },
      mod: b => { b.ranks = { shadowBolt: 2 }; } }),
  S('v238 ranks: Nightfall rank only, travel, pushback, 2 targets', [['fight.travelMs', 400], ['fight.hitEvery', 2], ['fight.targets', 2], ['fight.multiDot', true]],
    { builds: ['ds_ruin_classic', 'sm_ruin_classic', 'wrack_succubus'], has: ['tranceRank', 'unlike'], unlike: b => { delete b.ranks; return b; },
      mod: b => { b.ranks = { nightfall: 4 }; b.rotation = b.rotation.filter(k => k !== 'shadowBoltSpread').slice(0, -1).concat(['shadowBoltSpread', b.rotation[b.rotation.length - 1]]); } }),
  S('v238 ranks: fire spells, Death Coil, Hellfire on 3 targets', [['fight.targets', 3]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'aff_pact_fire'], has: ['rank', 'unlike'], unlike: b => { delete b.ranks; return b; },
      mod: b => { b.ranks = { searingPain: 4, soulFire: 1, deathCoil: 2, immolate: 3, conflagrate: 4, shadowburn: 5, incinerate: 2, hellfire: 2, corruption: 6, lifeTap: 4 }; } }),
  S('v238 ranks: Rain of Fire filler rank 2 on 2 targets', [['fight.targets', 2]],
    { builds: ['destro_incin_imp'], has: ['rank', 'unlike'], unlike: b => { delete b.ranks; return b; }, rotation: r => r.slice(0, -1).concat(['rainOfFire']),
      mod: b => { b.ranks = { rainOfFire: 2 }; } }),
  // the DoT worth check near the end (dotValue): the Nightfall bolt at its rank, the filler bolt it replaces at the filler's
  S('v238 ranks: Rank 1 filler under "Highest" Nightfall, short fights', [['fight.duration', 40]],
    { builds: ['ds_ruin_classic', 'sm_ruin_classic', 'wrack_succubus'], fights: 10, has: ['unlike'], unlike: b => { delete b.ranks; return b; }, mod: b => { b.ranks = { shadowBolt: 1 }; } }),
  S('v238 ranks: unknown spell and ranks that do not exist', [],
    { builds: ['ds_ruin_classic', 'destro_incin_imp'], problems: 3, mod: b => { b.ranks = { shadowBolt: 12, foo: 2, nightfall: 0 }; } }),
  // sim v238: Cerebral Cortex Compound no elixir any more (adds to Elixir of the Owl and Arcane Intellect); Gizzard Gum, Lung
  // Juice Cocktail (one of the three: group 'blastedLands'); the Rumsey Rums (group 'rum')
  S('v238 Blasted Lands and Rumsey Rum: Cortex with Owl and Arcane Intellect', [['consumables.elixirOwl.on', true], ['consumables.cerebralCortex.on', true], ['consumables.rumseyRumBlackLabel.on', true],
    ['consumables.rumseyRumLight.on', true]], { stats: true, builds: ['demo_pact_succ_sb', 'wrack_ds'] }),
  S('v238 Blasted Lands and Rumsey Rum: Gizzard Gum, Lung Juice, Zanza, no buffs', [['buffs.*.on', false], ['consumables.gizzardGum.on', true], ['consumables.lungJuiceCocktail.on', true],
    ['consumables.spiritOfZanza.on', true], ['consumables.rumseyRumDark.on', true]], { stats: true, builds: ['demo_pact_succ_sb', 'wrack_ds'] }),
  S('v238 Blasted Lands: Lung Juice Cocktail alone', [['consumables.lungJuiceCocktail.on', true], ['consumables.rumseyRum.on', true]], { stats: true, statsOnly: true }),
  // sim v238: Scented Runewood Brooch at 1.6 a minute on the cast time (1.5 s at least), on curses too, once per enemy
  S('v238 Scented Runewood Brooch vs furbolg: curses, Havoc, 3 targets multi-DoT', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 } } }], ['fight.bossType', 'furbolg'],
    ['options.useCurseOfElements', true], ['fight.targets', 3], ['fight.multiDot', true], ['fight.duration', 300]],
    { builds: ['destro_incin_ds', 'sm_ruin_classic', 'wrack_ds'], fights: 12, has: ['curseHit', 'curseHitX', 'havocHit', 'row:trinket:269741'] }),
  S('v238 Scented Runewood Brooch vs furbolg: Bane of Havoc on 2 targets', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 } } }], ['fight.bossType', 'furbolg'],
    ['fight.targets', 2], ['fight.duration', 300]], { builds: ['destro_incin_ds', 'destro_incin_succ', 'destro_incin_imp'], fights: 8, has: ['havocHit'] }),
  S('v238 Scented Runewood Brooch vs furbolg: Rain of Fire on 3 targets, travel', [['gearBuilder', { on: true, slots: { trinket1: { id: 269741 }, trinket2: { id: 22268 } } }], ['fight.bossType', 'furbolg'],
    ['fight.targets', 3], ['fight.travelMs', 300]], { builds: ['destro_incin_imp', 'demo_pact_fire'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), has: ['row:trinket:269741'] }),
  // sim v238: Lord Sakrasis' Scepter (off hand): 56 Holy at 2 a minute on the cast time, no spell power, no Curse of the Elements
  S("v238 Lord Sakrasis' Scepter", [['gearBuilder', { on: true, slots: { offHand: { id: 5028 } } }], ['fight.duration', 300]], { has: ['row:trinket:5028'] }),
  S("v238 Lord Sakrasis' Scepter: 3 targets multi-DoT, Curse of the Elements, Rain of Fire", [['gearBuilder', { on: true, slots: { mainHand: { id: 17780 }, offHand: { id: 5028 } } }],
    ['fight.targets', 3], ['fight.multiDot', true], ['options.useCurseOfElements', true], ['fight.travelMs', 300]],
    { builds: ['destro_incin_imp', 'sm_ruin_classic', 'wrack_ds'], has: ['row:trinket:5028'] }),
  S("v238 Lord Sakrasis' Scepter under a two-hander does not play", [['gearBuilder', { on: true, slots: { mainHand: { custom: { id: 11750, name: 'Kindling Stave', slot: 'twoHand', stats: {} } }, offHand: { id: 5028 } } }]],
    { builds: ['destro_incin_imp', 'wrack_ds'], noRow: 'trinket:5028' }),
  // sim v238: the leech factor (Drain Life, Siphon Life, Death Coil, Touch of the Grave heal damage x fight.leechFactor)
  S('v238 leech factor 0.5', [['fight.leechFactor', 0.5], ['fight.healAmount', 0], ['gear.spi', 0], ['gear.int', 20], ['fight.duration', 300]],
    { builds: ['aff_pact_succ_drain', 'wrack_ds', 'wrack_succubus', 'aff_succ_sb'], races: ['undead', 'human'], has: ['leech'] }),
  S('v238 leech factor 0', [['fight.leechFactor', 0], ['fight.healAmount', 0], ['gear.spi', 0], ['gear.int', 20], ['fight.duration', 300]],
    { builds: ['aff_pact_succ_drain', 'wrack_ds'], races: ['undead', 'gnome'] }),
  // sim v238: health regeneration in combat - HP5 of worn items every 2.02 s, a Troll's share; with Hellfire's health check
  S('v238 health regeneration: HP5 items, Troll, little healing', [['gearBuilder', { on: true, slots: { neck: { id: 18353 }, finger1: { id: 279853 }, waist: { id: 284162 } } }],
    ['fight.healAmount', 300], ['fight.healEvery', 15], ['gear.spi', 30], ['gear.int', 20], ['fight.duration', 300]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_imp'], races: ['troll', 'human', 'undead'], has: ['regen'] }),
  S('v238 health regeneration: Troll alone, Hellfire filler on 3 targets', [['fight.targets', 3], ['fight.healAmount', 0], ['gear.spi', 120], ['gear.sta', 40]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['troll', 'orc'], rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['regen'] }),
  S('v238 health regeneration: little health, HP5 items, Hellfire filler', [['gearBuilder', { on: true, slots: { neck: { id: 18353 }, finger1: { id: 279853 }, waist: { id: 284162 } } }],
    ['fight.targets', 3], ['fight.healAmount', 0], ['gear.sta', -40], ['gear.spi', 0], ['gear.int', 20], ['fight.duration', 240]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'destro_incin_ds'], races: ['troll', 'human', 'gnome'], fights: 6, rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['regen'] }),
  S('v238 health regeneration: an HP5 off hand under a two-hander does not count', [['gearBuilder', { on: true, slots: { mainHand: { custom: { id: 11750, name: 'Kindling Stave', slot: 'twoHand', stats: {} } },
    offHand: { id: 287028 }, head: { id: 6461 } } }], ['fight.healAmount', 0], ['gear.spi', 0], ['gear.int', 20]], { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['human'], has: ['regen'] }),
  // sim v248 ("every talent simulated"): Demon Armor (on by default), the Imp's Fire Shield, Soul Harvesting, Curse of
  // Exhaustion, Pyroclasm / Aftermath, demon health (damage taken, Soul Link, death, resummon, Health Funnel, utility spells),
  // the Goblin Sapper off the GCD
  S('v248 Demon Armor off, no healing', [['fight.demonArmor', false], ['fight.healAmount', 0]], { builds: ['wrack_ds', 'destro_incin_imp'], races: ['human', 'troll'] }),
  S('v248 Demon Armor with Demonic Aegis, Hellfire on 3 targets, no healing', [['fight.targets', 3], ['fight.healAmount', 0]],
    { builds: ['destro_incin_ds', 'wrack_ds'], races: ['gnome', 'orc'], rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['regen'] }),
  S('v248 Fire Shield: Imp builds, a hit every 2 s, fire resistance, 400 s', [['fight.fireShield', true], ['fight.tankHitEvery', 2], ['combat.targetResist.fire', 60], ['fight.duration', 400]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'demo_pact_imp_sb'], races: ['orc', 'undead'], has: ['row:pet:fireShield', 'fireShieldCast'] }),
  S('v248 Fire Shield: the Imp short of mana, 400 s', [['fight.fireShield', true], ['fight.tankHitEvery', 3.5], ['gear.int', 0], ['fight.duration', 400]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['human'], has: ['row:pet:fireShield'] }),
  S('v248 Fire Shield: a pet swap to the Imp', [['fight.fireShield', true]], { builds: ['demo_pact_succ_sb'], races: ['orc', 'gnome'], rotation: r => ['swapToImp'].concat(r), mod: b => { b.talents.felDomination = 1; b.talents.masterSummoner = 2; }, has: ['row:pet:fireShield', 'fireShieldCast'] }),
  S('v248 Soul Harvesting: an add every 15 s', [['fight.soulHarvestEvery', 15], ['gear.spi', 120]],
    { builds: ['aff_succ_sb', 'aff_pact_fire', 'wrack_ds'], races: ['human', 'undead'], mod: b => { b.talents.soulHarvesting = 2; }, has: ['harvest'] }),
  S('v248 Soul Harvesting: every 7 s, movement, little mana, Innervate', [['fight.soulHarvestEvery', 7], ['fight.moveEvery', 20], ['fight.moveDuration', 4], ['gear.int', 20], ['gear.mp5', 0], ['buffs.innervate.on', true], ['fight.duration', 240]],
    { builds: ['aff_succ_sb', 'aff_pact_fire'], races: ['gnome', 'troll'], has: ['harvest'] }),
  S('v248 Soul Harvesting: Violet Sorcerer set, pushback', [['fight.soulHarvestEvery', 10], ['fight.hitEvery', 2], ['gearBuilder', { on: true, slots: { head: { id: 16693 }, chest: { id: 16690 }, legs: { id: 16694 }, hands: { id: 16692 }, feet: { id: 16691 } } }]],
    { builds: ['aff_succ_sb'], races: ['human', 'orc'], has: ['harvest'] }),
  S('v248 Curse of Exhaustion instead of the Elements', [['options.useCurseOfElements', false]],
    { builds: ['sm_ruin_classic', 'wrack_succubus', 'destro_incin_succ'], races: ['human', 'orc'], mod: b => { b.talents.curseOfExhaustion = 1; b.talents.amplifyCurse = 1; b.rotation = ['curseOfExhaustion'].concat(b.rotation); }, has: ['coex'] }),
  S("v248 Curse of Exhaustion and the Elements, another Warlock's curse", [['debuffs.coeOther.on', true]],
    { builds: ['sm_ruin_classic', 'destro_incin_succ'], races: ['undead'], mod: b => { b.talents.curseOfExhaustion = 1; b.talents.amplifyCurse = 1; b.rotation = ['curseOfExhaustion'].concat(b.rotation); }, has: ['coex'] }),
  S('v248 Curse of Exhaustion and the Elements in a timeline, 3 targets multi-DoT', [['fight.targets', 3], ['fight.multiDot', true]],
    { builds: ['sm_ruin_classic', 'wrack_succubus'], races: ['gnome'], timeline: [{ t: 5, k: 'curseOfExhaustion' }, { t: 20, k: 'curseOfElements' }, { t: 40, k: 'curseOfExhaustion' }, { t: 41, k: 'baneOfAgony' }],
      mod: b => { b.talents.curseOfExhaustion = 1; b.talents.amplifyCurse = 1; b.rotation = b.rotation.slice(0, -1).concat(['curseOfExhaustion', b.rotation[b.rotation.length - 1]]); }, has: ['coex'] }),
  S('v248 Pyroclasm and Aftermath: Soul Fire, Conflagrate, Rain of Fire on 3 targets', [['fight.targets', 3]],
    { builds: ['destro_incin_succ', 'destro_incin_imp'], races: ['human', 'orc'], mod: b => { b.talents.pyroclasm = 2; b.talents.intensity = 3; b.talents.aftermath = 5; b.rotation = b.rotation.slice(0, -1).concat(['soulFireShards', 'rainOfFire']); },
      has: ['daze', 'stun', 'stunImmune'] }),
  S('v248 Pyroclasm: Hellfire on 2 targets', [['fight.targets', 2]],
    { builds: ['destro_incin_imp'], races: ['undead', 'troll'], mod: b => { b.talents.pyroclasm = 1; b.talents.intensity = 3; b.rotation = b.rotation.slice(0, -1).concat(['hellfire']); }, has: ['stun', 'stunImmune'] }),
  S('v248 demon health: damage taken, death and resummon, 300 s', [['fight.petDmgTaken', 60], ['fight.duration', 300]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire', 'aff_pact_fire', 'destro_incin_imp'], races: ['human', 'orc'], has: ['petDeath', 'resummon', 'energies'] }),
  S('v248 demon health: Fel Domination, movement, low mana', [['fight.petDmgTaken', 90], ['fight.moveEvery', 15], ['fight.moveDuration', 3], ['gear.int', 20], ['gear.spi', 0]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire'], races: ['gnome'], mod: b => { b.talents.felDomination = 1; b.talents.masterSummoner = 2; }, has: ['petDeath', 'resummon'] }),
  S('v248 demon health: no resummon, Soul Link with Hellfire, rune and Sapper', [['fight.petDmgTaken', 250], ['fight.petResummon', false], ['fight.targets', 3],
    ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.demonicRune.on', true], ['gear.int', 20]],
    { builds: ['demo_pact_fire', 'demo_pact_succ_sb'], races: ['orc', 'undead'], rotation: r => r.slice(0, -1).concat(['hellfire']), has: ['link', 'petDeath'], hasNot: ['resummon'] }),
  S('v248 Health Funnel below 60%, pushback', [['fight.petDmgTaken', 160], ['fight.hitEvery', 2.5]],
    { builds: ['demo_pact_imp_sb', 'demo_pact_succ_sb'], races: ['human', 'troll'], mod: b => { b.rotation = ['healthFunnel'].concat(b.rotation); b.params = Object.assign({}, b.params, { healthFunnel: { pct: 60 } }); }, has: ['funnel'] }),
  S('v248 Health Funnel: a rule on the demon health, Improved Health Funnel', [['fight.petDmgTaken', 140], ['fight.healAmount', 300]],
    { builds: ['demo_pact_fire', 'aff_pact_fire'], races: ['orc'], mod: b => { b.talents.improvedHealthFunnel = 2; b.rules = (b.rules || []).concat([{ spell: 'healthFunnel', when: { t: 'petHp', op: '<', v: 80 } }]); b.rotation = ['rule:' + (b.rules.length - 1)].concat(b.rotation); }, has: ['funnel'] }),
  S('v248 Voidwalker: Torment, Suffering, Sacrifice, Hellfire on 2 targets', [['fight.petDmgTaken', 80], ['fight.petTaunt', true], ['fight.petSacrificeBelow', 40], ['fight.hitEvery', 2], ['fight.targets', 2], ['fight.duration', 240]],
    { builds: ['demo_pact_succ_sb', 'demo_pact_fire'], races: ['human', 'undead'], mod: b => { b.pet = 'voidwalker'; b.talents.improvedVoidwalker = 3; b.rotation = b.rotation.slice(0, -1).concat(['hellfire']); },
      has: ['sacrifice', 'absorbed', 'pushShielded', 'petUtil', 'petThreat'] }),
  S('v248 Felhunter: Tainted Blood, Spell Lock, Devour Magic', [['fight.petTaintedBlood', true], ['fight.petSpellLock', true], ['fight.petDevourPerMin', 6], ['fight.petDmgTaken', 20]],
    { builds: ['demo_pact_succ_sb', 'aff_pact_fire'], races: ['orc', 'gnome'], mod: b => { b.pet = 'felhunter'; b.talents.improvedFelhunter = 3; }, has: ['petUtil', 'devour'] }),
  S('v248 Succubus: Soothing Kiss', [['fight.petSoothingKiss', true], ['fight.petDmgTaken', 15]], { builds: ['demo_pact_succ_sb', 'wrack_succubus'], races: ['human'], has: ['petUtil'] }),
  S('v248 Goblin Sapper off the GCD, Dense Dynamite, 300 s', [['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.denseDynamite.on', true], ['fight.duration', 300]],
    { builds: ['demo_pact_succ_sb', 'destro_incin_imp', 'wrack_ds'], races: ['orc', 'gnome'], has: ['row:item:goblinSapper', 'row:item:denseDynamite'] }),
  // sim v249 (fight.distance, your distance to the boss): a spell or item that does not reach that far is never used, the
  // priority goes on (nothing castable: you wait). Reach = range (x 1.1 / 1.2 with Grim Reach on Affliction spells,
  // Destructive Reach on Destruction spells, Shadow Bolt one of them), Hellfire / Goblin Sapper 10 yd around you, Rain of Fire
  // 30 + 8, Dense Dynamite 30 + 5, Thorium Grenade 45 + 3, Health Funnel 20, Everlook Pathcarver 8; the demon is never checked.
  // vs: the same fights in the sim with these changes too - 'vsSame' / 'vsDiff' (its total equal / not); 'noSpell': a fight
  // without one spell cast but Life Tap.
  S('v249 distance 0: everything reaches, as before the setting', [['fight.distance', 0], ['fight.targets', 3], ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.denseDynamite.on', true],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 274759 } } }], ['options.trinketUse', { trinket1: 'ready' }]],
    { builds: ['destro_incin_imp', 'wrack_ds'], races: ['orc', 'gnome'], rotation: r => r.slice(0, -1).concat(['hellfire', r[r.length - 1]]), vs: [['fight.distance', undefined]],
      has: ['vsSame', 'row:hellfire', 'row:item:goblinSapper', 'row:item:denseDynamite', 'row:trinket:274759'], hasNot: ['vsDiff'] }),
  S('v249 distance 8: Everlook Pathcarver in reach (at 9 it is not)', [['fight.distance', 8], ['gearBuilder', { on: true, slots: { trinket1: { id: 274759 } } }], ['options.trinketUse', { trinket1: 'ready' }]],
    { builds: ['demo_pact_succ_sb', 'destro_incin_ds'], races: ['human'], vs: [['fight.distance', 9]], has: ['row:trinket:274759', 'vsDiff'] }),
  S('v249 distance 20: Hellfire, Goblin Sapper, Pathcarver out of reach; Dense Dynamite in', [['fight.distance', 20], ['fight.targets', 3], ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.denseDynamite.on', true],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 274759 } } }], ['options.trinketUse', { trinket1: 'ready' }]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['orc', 'undead'], rotation: r => r.slice(0, -1).concat(['hellfire', r[r.length - 1]]), vs: [['fight.distance', 0]],
      has: ['vsDiff', 'row:item:denseDynamite'], hasNot: ['row:hellfire', 'row:item:goblinSapper', 'row:trinket:274759'] }),
  S('v249 distance 33: Grim Reach 1/2 (Affliction spells 33 yd; Shadow Bolt is not one)', [['fight.distance', 33]],
    { builds: ['wrack_ds', 'aff_succ_sb'], races: ['human', 'undead'], mod: b => { b.talents.grimReach = 1; }, unlike: b => { delete b.talents.grimReach; return b; },
      has: ['unlike', 'row:corruption'], hasNot: ['row:shadowBolt'] }),
  S('v249 distance 33: Destructive Reach 1/2 (Destruction spells 33 yd, Shadow Bolt too; Corruption not)', [['fight.distance', 33]],
    { builds: ['destro_incin_succ', 'demo_pact_succ_sb'], races: ['orc', 'gnome'], mod: b => { b.talents.destructiveReach = 1; }, unlike: b => { delete b.talents.destructiveReach; return b; },
      has: ['unlike', 'row:incinerate', 'row:shadowBolt'], hasNot: ['row:corruption'] }),
  S('v249 distance 33 without the talents: no spell reaches, you wait', [['fight.distance', 33]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds'], races: ['troll'], vs: [['fight.distance', 30]], has: ['noSpell', 'vsDiff'] }),
  S('v249 distance 36: a timeline with Grim Reach 2/2 (Corruption cast, Shadow Bolt / Immolate skipped)', [['fight.distance', 36]],
    { builds: ['wrack_ds', 'sm_ruin_classic'], races: ['gnome'], timeline: [{ t: 0, k: 'corruption' }, { t: 2, k: 'shadowBolt' }, { t: 5, k: 'immolate' }, { t: 8, k: 'curseOfElements' }, { t: 40, k: 'corruption' }],
      mod: b => { b.talents.grimReach = 2; }, unlike: b => { delete b.talents.grimReach; return b; }, has: ['unlike', 'row:corruption'], hasNot: ['row:shadowBolt', 'row:immolate'] }),
  S('v249 distance 37: Rain of Fire (30 + 8) and Thorium Grenade (45 + 3) reach, on 3 targets', [['fight.distance', 37], ['fight.targets', 3], ['professions.engineering', true], ['consumables.thoriumGrenade.on', true]],
    { builds: ['destro_incin_imp', 'destro_incin_succ'], races: ['human', 'orc'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), vs: [['fight.distance', 39]],
      has: ['row:rainOfFire', 'row:item:thoriumGrenade', 'vsDiff'], hasNot: ['row:incinerate', 'row:immolate'] }),
  S('v249 distance 35: Dense Dynamite just reaches (30 + 5; at 36 not)', [['fight.distance', 35], ['fight.targets', 2], ['professions.engineering', true], ['consumables.denseDynamite.on', true]],
    { builds: ['destro_incin_imp'], races: ['undead'], rotation: r => r.slice(0, -1).concat(['rainOfFire']), vs: [['fight.distance', 36]], has: ['row:item:denseDynamite', 'row:rainOfFire', 'vsDiff'] }),
  S('v249 Health Funnel: out of reach at 21 yd (at 20 it heals)', [['fight.distance', 21], ['fight.petDmgTaken', 160]],
    { builds: ['demo_pact_imp_sb', 'demo_pact_succ_sb'], races: ['human', 'troll'], mod: b => { b.rotation = ['healthFunnel'].concat(b.rotation); b.params = Object.assign({}, b.params, { healthFunnel: { pct: 60 } }); },
      vs: [['fight.distance', 20]], has: ['vsDiff', 'row:shadowBolt'], hasNot: ['funnel'] }),
  S('v249 distance 50: nothing reaches (no Bane of Havoc, Soul Harvest, precast, explosives); you wait', [['fight.distance', 50], ['fight.targets', 2], ['fight.soulHarvestEvery', 10], ['fight.precast', 'shadowBolt'],
    ['professions.engineering', true], ['consumables.goblinSapper.on', true], ['consumables.thoriumGrenade.on', true]],
    { builds: ['wrack_ds', 'destro_incin_ds'], races: ['orc'], mod: b => { b.talents.soulHarvesting = 2; b.talents.grimReach = 2; b.talents.destructiveReach = 2; }, vs: [['fight.distance', 0]],
      has: ['noSpell', 'vsDiff'], hasNot: ['havocHit', 'harvest', 'row:item:goblinSapper', 'row:item:thoriumGrenade', 'manaCast:precast'] }),
  // sim v250: Spirit regeneration per 2 s (WL.spiritRegen2s): Spirit / 2 up to 50 Spirit, 12.5 + Spirit / 4 above, for the
  // 5-second rule and Innervate's ticks. 'spiLow' / 'spiHigh': a character at or under / over 50 Spirit; 'spiritMana': mana
  // from the 5-second rule; 'innervate': mana from Innervate's ticks. vs combat.spiritRegenLowSpi 0 = without the part up to
  // 50 (12.5 + Spirit / 4 at any Spirit); vs spiritRegenBase 8 as well = the old rate (8 + Spirit / 4, before v250).
  S('v250 Spirit under 50: the 5-second rule', [['buffs.*.on', false], ['gear.spi', -80], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['human', 'undead'], vs: [['combat.spiritRegenLowSpi', 0]], has: ['spiLow', 'spiritMana', 'vsDiff'], hasNot: ['spiHigh'] }),
  S('v250 Spirit over 50: the 5-second rule (the part up to 50 does not count)', [['gear.spi', 120], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['human', 'orc'], vs: [['combat.spiritRegenLowSpi', 0]], has: ['spiHigh', 'spiritMana', 'vsSame'], hasNot: ['spiLow', 'vsDiff'] }),
  S('v250 Spirit over 50: the 5-second rule against the old rate', [['gear.spi', 120], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'aff_succ_sb'], races: ['gnome', 'troll'], vs: [['combat.spiritRegenBase', 8], ['combat.spiritRegenLowSpi', 0]], has: ['spiHigh', 'spiritMana', 'vsDiff'], hasNot: ['spiLow'] }),
  S('v250 Spirit under 50: Innervate (no Spirit regeneration in combat besides)', [['buffs.*.on', false], ['buffs.innervate.on', true], ['combat.fsrSeconds', 0], ['gear.spi', -80], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'demo_pact_fire'], races: ['orc', 'undead'], vs: [['combat.spiritRegenLowSpi', 0]], has: ['spiLow', 'innervate', 'vsDiff'], hasNot: ['spiHigh', 'spiritMana'] }),
  S('v250 Spirit under 50: Innervate and the 5-second rule, two Druids', [['buffs.*.on', false], ['buffs.innervate.on', true], ['buffs.innervate.count', 2], ['gear.spi', -80], ['gear.int', 20], ['gear.mp5', 8], ['fight.duration', 300]],
    { builds: ['sm_ruin_classic', 'destro_incin_ds'], races: ['gnome', 'human'], vs: [['combat.spiritRegenLowSpi', 0]], has: ['spiLow', 'innervate', 'spiritMana', 'vsDiff'] }),
  S('v250 Spirit over 50: Innervate against the old rate', [['buffs.*.on', false], ['buffs.innervate.on', true], ['combat.fsrSeconds', 0], ['gear.spi', 100], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'demo_pact_fire'], races: ['human', 'troll'], vs: [['combat.spiritRegenBase', 8], ['combat.spiritRegenLowSpi', 0]], has: ['spiHigh', 'innervate', 'vsDiff'], hasNot: ['spiLow', 'spiritMana'] }),
  // sim v250: two Draconic Infused Emblems (oneBuff) roll on their own but share one buff that a proc of either renews.
  // vsFx: the same fights in the sim with the Emblem's oneBuff switched (each copy its own buff, as before v250).
  S('v250 two Draconic Infused Emblems share one buff (Dragonkin, Rain of Fire and multi-DoT on 3 targets, curses)', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 }, trinket2: { id: 22268 } } }],
    ['fight.bossType', 'dragonkin'], ['fight.targets', 3], ['fight.multiDot', true]],
    { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_ds'], races: ['human', 'orc'], rotation: r => r.slice(0, -1).concat(['rainOfFire', r[r.length - 1]]), vsFx: emblemOneBuff,
      has: ['vsDiff', 'buffX:Draconic Infused Emblem'] }),
  S('v250 two Draconic Infused Emblems, one target', [['gearBuilder', { on: true, slots: { trinket1: { id: 22268 }, trinket2: { id: 22268 } } }]],
    { builds: ['demo_pact_fire', 'destro_incin_ds', 'sm_ruin_classic'], races: ['gnome', 'undead'], vsFx: emblemOneBuff, has: ['vsDiff'] }),
  S('v250 one Draconic Infused Emblem: sharing changes nothing', [['gearBuilder', { on: true, slots: { trinket2: { id: 22268 } } }], ['fight.targets', 2]],
    { builds: ['destro_incin_imp', 'wrack_ds'], races: ['troll'], vsFx: emblemOneBuff, has: ['vsSame'], hasNot: ['vsDiff'] }),
  // sim v250: the Arcanite Dragonling (an Engineering consumable, off by default): a guardian for 60 s at the pull - melee,
  // Flame Buffet (stacks on the boss: + 80 x the coefficient to every Fire hit and tick, Demonic Brand's spell power) and
  // Flame Breath; not copied by Bane of Havoc, no threat of yours.
  S('v250 Arcanite Dragonling', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'aff_pact_fire', 'demo_pact_succ_sb', 'wrack_ds'], races: ['human', 'orc', 'undead'], vs: [['consumables.arcaniteDragonling.on', false]],
      has: ['vsDiff', 'row:item:arcaniteDragonling', 'row:item:arcaniteDragonling:flameBuffet', 'row:item:arcaniteDragonling:flameBreath', 'row:pet:brand', 'row:pet:firebolt'] }),
  S('v250 Arcanite Dragonling: fire resistance, no Curse of the Elements, 300 s', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['combat.targetResist.fire', 75],
    ['options.useCurseOfElements', false], ['fight.duration', 300]],
    { builds: ['destro_incin_imp', 'demo_pact_imp_sb', 'aff_pact_succ_sb'], races: ['gnome', 'troll'], has: ['row:item:arcaniteDragonling:flameBuffet'] }),
  S('v250 Arcanite Dragonling: Bane of Havoc on 2 targets, Rain of Fire on 3', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['fight.targets', 2]],
    { builds: ['destro_incin_ds', 'destro_incin_imp', 'destro_incin_succ'], races: ['orc', 'human'], rotation: r => r.slice(0, -1).concat(['rainOfFire', r[r.length - 1]]),
      has: ['row:item:arcaniteDragonling:flameBuffet', 'row:baneOfHavoc'] }),
  S('v250 Arcanite Dragonling with Hellfire and Rain of Fire on 3 targets, Bolt\'s Charged Eyeball', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['fight.targets', 3],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 22268 }, trinket2: { id: 280032 } } }]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['undead', 'gnome'], rotation: r => r.slice(0, -1).concat(['rainOfFire', 'hellfire']), has: ['row:item:arcaniteDragonling', 'row:rainOfFire'] }),
  S('v250 Arcanite Dragonling held to 30 s by the custom timeline, Goblin Sapper', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['consumables.goblinSapper.on', true],
    ['options.activesPolicy', 'custom'], ['options.activesTimeline', { arcaniteDragonling: [30], racial: [10] }], ['fight.duration', 75]],
    { builds: ['demo_pact_fire', 'destro_incin_succ'], races: ['orc', 'human'], vs: [['options.activesTimeline', { racial: [10] }]], has: ['row:item:arcaniteDragonling', 'vsDiff', 'row:item:goblinSapper'] }),
  S('v250 Arcanite Dragonling: 20 s fights (the boss dies before it leaves)', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['fight.duration', 20]],
    { builds: ['destro_incin_imp', 'wrack_ds'], races: ['human', 'orc', 'gnome'], fights: 8, has: ['row:item:arcaniteDragonling'] }),
  // sim v267: its swings crit (a row after the glancing blows) and its spells crit (a roll after the resist), Flame Buffet 5.9-20 s;
  // ownDamage: false (the BiS page's tools) leaves its own hits out, its Flame Buffet stacks still add to your Fire spells
  S('v267 Arcanite Dragonling crits: swings and spells, 300 s', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['fight.duration', 300]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'aff_pact_fire'], races: ['human', 'orc'], fights: 12, has: ['crit:item:arcaniteDragonling', 'crit:item:arcaniteDragonling:flameBuffet', 'row:item:arcaniteDragonling:flameBreath'] }),
  S('v267 Arcanite Dragonling without its own damage (ownDamage false)', [['professions.engineering', true], ['consumables.arcaniteDragonling.on', true], ['consumables.arcaniteDragonling.ownDamage', false]],
    { builds: ['destro_incin_imp', 'demo_pact_fire', 'wrack_ds'], races: ['human', 'orc'], vs: [['consumables.arcaniteDragonling.on', false]],
      has: ['vsDiff', 'row:incinerate'], hasNot: ['row:item:arcaniteDragonling', 'row:item:arcaniteDragonling:flameBuffet', 'row:item:arcaniteDragonling:flameBreath'] }),
  S('v250 Arcanite Dragonling without Engineering does not play', [['consumables.arcaniteDragonling.on', true]],
    { builds: ['destro_incin_imp', 'wrack_ds'], races: ['human'], noRow: 'item:arcaniteDragonling' }),
  // sim v251: spell power against one kind of enemy from any worn gear and set bonuses (equip.vs: WL.ITEM_FX equip, WL.SET_FX
  // equipAt; WL.trinketEquipFx); vs: the same fights with another boss type (vsDiff: it counted, vsSame: it did not)
  S("v251 Undead gear against Undead: Gharalis' Nightmare, Footwraps of the Fallen Watch, Eventide Blade", [['gearBuilder', V251_UN()], ['fight.bossType', 'undead']],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['human', 'orc'], vs: [['fight.bossType', '']], has: ['vsDiff'] }),
  S('v251 Undead gear against Demons: nothing', [['gearBuilder', V251_UN()], ['fight.bossType', 'demon']],
    { builds: ['wrack_ds', 'destro_incin_ds'], races: ['gnome'], vs: [['fight.bossType', '']], has: ['vsSame'], hasNot: ['vsDiff'] }),
  S('v251 Old Gloomlurker Eye against an Elemental', [['gearBuilder', { on: true, slots: { trinket1: { id: 278419 } } }], ['fight.bossType', 'elemental']],
    { builds: ['demo_pact_imp_sb', 'aff_succ_sb'], races: ['undead', 'troll'], vs: [['fight.bossType', 'giant']], has: ['vsDiff'] }),
  S('v251 Demonheart Raiment 4 against a Satyr (a Demon)', [['gearBuilder', V251_DH(4)], ['fight.bossType', 'satyr']],
    { builds: ['wrack_ds', 'demo_pact_fire', 'sm_ruin_classic'], races: ['human', 'orc'], vs: [['fight.bossType', 'humanoid']], has: ['vsDiff'] }),
  S('v251 Scale of the Gods 2 against Dragonkin (one piece: nothing)', [['gearBuilder', { on: true, slots: { trinket1: { id: 278476 }, trinket2: { id: 17064 } } }], ['fight.bossType', 'dragonkin']],
    { builds: ['destro_incin_imp', 'wrack_ds'], races: ['gnome', 'undead'], vs: [['gearBuilder', { on: true, slots: { trinket2: { id: 17064 } } }]], has: ['vsDiff'] }),
  // sim v251: Demonheart Raiment 5 = Life Tap + 20% mana (sim v307: x Improved Life Tap's, 1.44 with both); vs: the same fights in 4 pieces
  S('v251 Demonheart Raiment 5: Life Tap +20% mana, no Improved Life Tap, little mana', [['gearBuilder', V251_DH(5)], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['human', 'undead'], mod: b => { b.talents.improvedLifeTap = 0; }, vs: [['gearBuilder', V251_DH(4)]], has: ['vsDiff'] }),
  S('v251 Demonheart Raiment 6 with Improved Life Tap 2/2 (x 1.44), Demonic Energies', [['gearBuilder', V251_DH(6)], ['gear.int', 20], ['gear.mp5', 0], ['fight.duration', 240]],
    { builds: ['wrack_ds', 'aff_succ_sb', 'destro_incin_ds'], races: ['orc', 'gnome'], mod: b => { b.talents.improvedLifeTap = 2; }, vs: [['gearBuilder', V251_DH(4)]], has: ['vsDiff'] }),
  // sim v251: Soulrip Staff (82-114 Shadow, 2 a minute on cast time, x3 against Undead) and Prism of Duality (123-185 Nature or
  // Arcane at random - Curse of the Elements only on the Arcane ones -, x3 against Elves, curses roll, once per enemy; sim v270: no curse rolls it, nor Bane of Doom - noRoll)
  S('v251 Soulrip Staff against Undead', [['gearBuilder', { on: true, slots: { mainHand: { id: 278229 } } }], ['fight.bossType', 'undead']],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp', 'sm_ruin_classic'], races: ['human', 'orc'], vs: [['fight.bossType', '']], has: ['row:trinket:278229', 'vsDiff'] }),
  S('v251 Soulrip Staff, Rain of Fire on 3 targets', [['gearBuilder', { on: true, slots: { mainHand: { id: 278229 } } }], ['fight.targets', 3]],
    { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['gnome'], rotation: r => r.slice(0, -1).concat(['rainOfFire', r[r.length - 1]]), has: ['row:trinket:278229'] }),
  S('v251 Prism of Duality against an Elf, Curse of the Elements', [['gearBuilder', { on: true, slots: { trinket1: { id: 278304 } } }], ['fight.bossType', 'elf']],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp', 'aff_succ_sb'], races: ['human', 'troll'], vs: [['fight.bossType', 'humanoid']], has: ['row:trinket:278304', 'vsDiff'], hasNot: ['curseHit'] }),
  S('v251 Prism of Duality without Curse of the Elements', [['gearBuilder', { on: true, slots: { trinket2: { id: 278304 } } }], ['options.useCurseOfElements', false]],
    { builds: ['wrack_ds', 'destro_incin_ds'], races: ['orc', 'undead'], has: ['row:trinket:278304'] }),
  S('v251 Prism of Duality and Soulrip Staff against an Elf, Havoc, 3 targets multi-DoT, 300 s', [['gearBuilder', { on: true, slots: { trinket1: { id: 278304 }, mainHand: { id: 278229 } } }],
    ['fight.targets', 3], ['fight.multiDot', true], ['fight.bossType', 'elf'], ['fight.duration', 300]],
    { builds: ['destro_incin_ds', 'sm_ruin_classic', 'wrack_ds'], fights: 12, has: ['row:trinket:278304', 'row:trinket:278229', 'row:baneOfDoom'], hasNot: ['curseHit', 'curseHitX'] }),
  S("v251 Prism of Duality, another Warlock's Curse of the Elements", [['gearBuilder', { on: true, slots: { trinket1: { id: 278304 } } }], ['debuffs.coeOther.on', true]],
    { builds: ['demo_pact_succ_sb', 'sm_ruin_classic'], races: ['troll'], has: ['row:trinket:278304'] }),
  // sim v272: Left Tusk of Umbrinoth (368-416 Shadowflame, 2 a minute on cast time, only against Demons, curses roll it, once
  // per enemy), Wild God's Blessing (+53 vs Beasts), Bark / Shard of the Scale (+33 vs Dragonkin each, + the set's 53)
  S('v272 Left Tusk of Umbrinoth against a Demon', [['gearBuilder', { on: true, slots: { trinket1: { id: 278990 } } }], ['fight.bossType', 'demon']],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp', 'aff_succ_sb'], races: ['human', 'orc'], vs: [['fight.bossType', 'humanoid']], has: ['row:trinket:278990', 'curseHit', 'vsDiff'] }),
  // sim v303: its hits are Shadow and Fire at once: an Imp's or a Succubus's sacrifice counts, no other item's does (Prism of Duality)
  S('v303 Left Tusk of Umbrinoth and Prism of Duality: the sacrifice bonus, no Curse of the Elements', [['gearBuilder', { on: true, slots: { trinket1: { id: 278990 }, trinket2: { id: 278304 } } }], ['fight.bossType', 'demon'],
    ['options.useCurseOfElements', false], ['debuffs.*.on', false]], { builds: ['wrack_ds', 'destro_incin_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['human', 'troll'], fights: 8, stats: true,
      has: ['row:trinket:278990', 'row:trinket:278304'] }),
  S('v272 Left Tusk of Umbrinoth against a Humanoid: nothing', [['gearBuilder', { on: true, slots: { trinket2: { id: 278990 } } }], ['fight.bossType', 'humanoid']],
    { builds: ['wrack_ds', 'destro_incin_ds'], races: ['gnome'], hasNot: ['row:trinket:278990'] }),
  S('v272 Left Tusk of Umbrinoth against Demons, 3 targets multi-DoT, 300 s', [['gearBuilder', { on: true, slots: { trinket1: { id: 278990 } } }],
    ['fight.targets', 3], ['fight.multiDot', true], ['fight.bossType', 'demon'], ['fight.duration', 300]],
    { builds: ['destro_incin_ds', 'sm_ruin_classic', 'wrack_ds'], fights: 12, has: ['row:trinket:278990', 'curseHit'] }),
  S("v272 Wild God's Blessing against a Beast", [['gearBuilder', { on: true, slots: { trinket1: { id: 291869 } } }], ['fight.bossType', 'beast']],
    { builds: ['wrack_ds', 'demo_pact_fire', 'destro_incin_imp'], races: ['undead', 'troll'], vs: [['fight.bossType', 'humanoid']], has: ['vsDiff'] }),
  S('v272 Bark of the Scale alone against Dragonkin', [['gearBuilder', { on: true, slots: { trinket2: { id: 278476 } } }], ['fight.bossType', 'dragonkin']],
    { builds: ['destro_incin_imp', 'aff_succ_sb'], races: ['human'], vs: [['fight.bossType', 'humanoid']], has: ['vsDiff'] }),
  // sim v280: other gear with "+N spell power vs <type>" (WL.ITEM_FX equip vs); a ring (slot 'finger') counts in either ring
  // slot, twice when both wear it
  S('v280 Band of the Bound Wyrm in the second ring slot against a Demon', [['gearBuilder', { on: true, slots: { finger2: { id: 278395 } } }], ['fight.bossType', 'demon']],
    { builds: ['wrack_ds', 'demo_pact_succ_sb'], races: ['orc'], vs: [['fight.bossType', 'undead']], has: ['vsDiff'] }),
  S('v280 Band of the Bound Wyrm in both ring slots against a Demon', [['gearBuilder', { on: true, slots: { finger1: { id: 278395 }, finger2: { id: 278395 } } }], ['fight.bossType', 'demon']],
    { builds: ['destro_incin_imp', 'aff_succ_sb'], races: ['human'], vs: [['gearBuilder', { on: true, slots: { finger1: { id: 278395 } } }]], has: ['vsDiff'] }),
  S("v280 Shaper's Robe, Argent Crusader and Ancient Voodoo Pouch", [['gearBuilder', { on: true, slots: { chest: { id: 287037 }, mainHand: { id: 13249 }, offHand: { id: 279880 } } }], ['fight.bossType', 'undead']],
    { builds: ['wrack_ds', 'demo_pact_fire'], races: ['undead', 'gnome'], vs: [['fight.bossType', 'beast']], has: ['vsDiff'] }),
  // sim v281: Stamina as a stat-weight stat (extra.sta, +200 in the weight runs); Undead's Touch of the Grave hits by maximum
  // health, so it moves their DPS; other races: exactly 0 in the default fights
  S('v281 Stamina weight test, Undead', [['extra.sta', 200]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp'], races: ['undead'], vs: [['extra.sta', 0]], has: ['vsDiff'] }),
  S('v281 Stamina weight test, Human and Orc: nothing', [['extra.sta', 200]],
    { builds: ['wrack_ds', 'aff_succ_sb'], races: ['human', 'orc'], vs: [['extra.sta', 0]], has: ['vsSame'] }),
  // sim v283: crit while the boss is below 25% (Blackthorne Boots: your spells, item hits, the priority's estimates; not the
  // demon's), spell power while standing still (Legwraps of Gathering Flame: x the share of the fight), at night (Moonwoven
  // Leggings), in Snowy areas / cities (Fang of the Forlorn, Black Horn Necklace), against Demons (Darlissa's Embrace)
  S('v283 Blackthorne Boots', [['gearBuilder', { on: true, slots: { feet: { id: 278501 } } }]],
    { builds: ['wrack_ds', 'demo_pact_succ_sb', 'destro_incin_imp', 'aff_succ_sb', 'sm_ruin_classic'], races: ['human', 'undead'], fights: 8, vs: [['gearBuilder', { on: true, slots: {} }]], has: ['vsDiff'] }),
  S('v283 Blackthorne Boots with item hits, 3 targets multi-DoT', [['gearBuilder', { on: true, slots: { feet: { id: 278501 }, trinket1: { id: 278990 }, trinket2: { id: 278304 } } }],
    ['fight.targets', 3], ['fight.multiDot', true], ['fight.bossType', 'demon']],
    { builds: ['destro_incin_ds', 'sm_ruin_classic', 'wrack_ds'], fights: 8, vs: [['gearBuilder', { on: true, slots: { trinket1: { id: 278990 }, trinket2: { id: 278304 } } }]], has: ['vsDiff', 'row:trinket:278990'] }),
  S('v283 Legwraps of Gathering Flame, standing still', [['gearBuilder', { on: true, slots: { legs: { id: 278970 } } }]],
    { builds: ['wrack_ds', 'destro_incin_imp'], races: ['orc'], vs: [['gearBuilder', { on: true, slots: {} }]], has: ['vsDiff'] }),
  S('v283 Legwraps of Gathering Flame, a 5 s move every 30 s', [['gearBuilder', { on: true, slots: { legs: { id: 278970 } } }], ['fight.moveEvery', 30], ['fight.moveDuration', 5]],
    { builds: ['wrack_ds', 'aff_succ_sb'], races: ['human'], vs: [['gearBuilder', { on: true, slots: {} }]], has: ['vsDiff'] }),
  S('v283 Legwraps of Gathering Flame, never still for 5 s: nothing', [['gearBuilder', { on: true, slots: { legs: { id: 278970 } } }], ['fight.moveEvery', 8], ['fight.moveDuration', 4]],
    { builds: ['wrack_ds'], races: ['human'], vs: [['gearBuilder', { on: true, slots: {} }]], has: ['vsSame'] }),
  S('v283 Moonwoven Leggings at night', [['gearBuilder', { on: true, slots: { legs: { id: 278203 } } }], ['fight.timeOfDay', 'night']],
    { builds: ['wrack_ds', 'demo_pact_fire'], races: ['troll'], vs: [['fight.timeOfDay', 'day']], has: ['vsDiff'] }),
  S('v283 Fang of the Forlorn in a Snowy area', [['gearBuilder', { on: true, slots: { mainHand: { id: 278223 } } }], ['fight.zone', 'snowy']],
    { builds: ['wrack_ds'], races: ['orc'], vs: [['fight.zone', 'city']], has: ['vsDiff'] }),
  S('v283 Black Horn Necklace in a city', [['gearBuilder', { on: true, slots: { neck: { id: 279863 } } }], ['fight.zone', 'city']],
    { builds: ['demo_pact_succ_sb'], races: ['orc'], vs: [['fight.zone', '']], has: ['vsDiff'] }),
  S("v283 Darlissa's Embrace against a Demon", [['gearBuilder', { on: true, slots: { chest: { id: 278964 } } }], ['fight.bossType', 'demon']],
    { builds: ['destro_incin_imp'], races: ['gnome'], vs: [['fight.bossType', '']], has: ['vsDiff'] }),
  // sim v285: the PvP sets' "Immolate casts 0.2 s faster" (WL.SET_FX castAt, WL.gearCastRed): 3 epic / 4 blue pieces, on top of
  // Bane, before haste; vs: one piece less. Without Bane every cast is shorter; with Bane 5/5 it is below the global cooldown.
  S("v285 Warlord's Threads 3, no Bane", [['gearBuilder', V285_SET(391, 3)]],
    { builds: ['destro_incin_succ', 'demo_pact_fire', 'destro_incin_imp'], races: ['orc', 'troll'], mod: b => { b.talents.bane = 0; }, vs: [['gearBuilder', V285_SET(391, 2)]], has: ['vsDiff', 'row:immolate'] }),
  S("v285 Champion's Threads 4 (blue), Bane 2/5", [['gearBuilder', V285_SET(345, 4)]],
    { builds: ['destro_incin_ds', 'demo_pact_fire'], races: ['undead'], mod: b => { b.talents.bane = 2; }, vs: [['gearBuilder', V285_SET(345, 3)]], has: ['vsDiff', 'row:immolate'] }),
  S("v285 Field Marshal's Threads 6, the builds' own Bane", [['gearBuilder', V285_SET(392, 6)]],
    { builds: ['destro_incin_imp', 'destro_incin_succ', 'demo_pact_fire'], races: ['human', 'gnome'], has: ['row:immolate'] }),
  S("v285 Lieutenant Commander's Threads 3 (blue): nothing yet", [['gearBuilder', V285_SET(346, 3)]],
    { builds: ['destro_incin_imp'], races: ['human'], mod: b => { b.talents.bane = 0; }, vs: [['gearBuilder', { on: true, slots: {} }]], has: ['vsSame', 'row:immolate'] }),
  S("v285 the older Warlord's Threads 3, multi-DoT on 3 targets", [['gearBuilder', V285_SET(1734, 3)], ['fight.targets', 3], ['fight.multiDot', true]],
    { builds: ['destro_incin_ds', 'demo_pact_fire'], races: ['orc'], mod: b => { b.talents.bane = 0; }, vs: [['gearBuilder', V285_SET(1734, 2)]], has: ['vsDiff', 'row:immolate'] }),
  // sim v257: Count item summons (cfg.itemSummons, off by default) - the items whose use summons a creature (Book of the Dead and
  // Ancient Cornerstone Grimoire: Summoned Skeleton; Zarla's Snack Pouch: Black Dragon Whelp; Cannonball Runner: Scarlet Cannon)
  // only use it with it on. Off: the same fights with it on differ (vsDiff), no summon row; on: the rows are there.
  S('v257 item summons off: Book of the Dead and Zarlas Snack Pouch, differs from on', [['gearBuilder', { on: true, slots: { offHand: { id: 13353 }, trinket1: { id: 276744 } } }],
    ['options.trinketUse', { trinket1: 'ready', offHand: 'ready' }], ['itemSummons', false]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_imp'], races: ['orc', 'human'], vs: [['itemSummons', true]], has: ['vsDiff'], hasNot: ['row:trinket:13353', 'row:trinket:276744'] }),
  S('v257 item summons off: Cannonball Runner vs undead, Activate trinket', [['gearBuilder', { on: true, slots: { trinket1: { id: 13382 }, trinket2: { id: 18820 } } }], ['fight.bossType', 'undead'], ['itemSummons', false]],
    { vs: [['itemSummons', true]], has: ['vsDiff', 'use:Talisman of Ephemeral Power'], hasNot: ['row:trinket:13382'] }),
  S('v257 item summons on: Ancient Cornerstone Grimoire, Cannonball Runner', [['gearBuilder', { on: true, slots: { offHand: { id: 17067 }, trinket1: { id: 13382 } } }], ['itemSummons', true]],
    { has: ['row:trinket:17067', 'row:trinket:13382'] }),
  S('v257 item summons off: Ancient Cornerstone Grimoire', [['gearBuilder', { on: true, slots: { offHand: { id: 17067 } } }], ['itemSummons', false]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds'], vs: [['itemSummons', true]], has: ['vsDiff'], hasNot: ['row:trinket:17067'] }),
  // sim v263: Headmaster's Charge (party member) (buffs.headmastersCharge, off by default, samePrepull 13937): +20 Intellect as
  // a raid buff, worn staff or not; with the staff worn its own Use adds nothing (WL.prepullReplaced): the same fights as the
  // staff alone (vsSame), no pre-pull buff. Without the staff: +20 (vsDiff against it off). The staff without it: as before.
  S('v263 Headmaster\'s Charge (party member) with the staff worn: the Use adds nothing', [['buffs.headmastersCharge.on', true], ['gearBuilder', { on: true, slots: { mainHand: { id: 13937 } } }]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds', 'destro_incin_imp'], races: ['orc', 'gnome'], stats: true, vs: [['buffs.headmastersCharge.on', false]], has: ['vsSame'], hasNot: ['prepull', 'vsDiff'] }),
  S('v263 Headmaster\'s Charge (party member), the staff, Kings, Arcane Intellect, Elixir of the Owl', [['buffs.headmastersCharge.on', true], ['buffs.blessingOfKings.on', true], ['buffs.arcaneIntellect.on', true],
    ['consumables.elixirOwl.on', true], ['gearBuilder', { on: true, slots: { mainHand: { custom: { id: 13937, name: "Headmaster's Charge", slot: 'twoHand', stats: {} } }, trinket1: { id: 18820 } } }]],
    { builds: ['sm_ruin_classic'], races: RACES_ALL, stats: true, vs: [['buffs.headmastersCharge.on', false]], has: ['vsSame'], hasNot: ['prepull', 'vsDiff'] }),
  S('v263 Headmaster\'s Charge (party member) without the staff: +20 Intellect', [['buffs.headmastersCharge.on', true], ['gearBuilder', { on: true, slots: { mainHand: { id: 20220 } } }]],
    { builds: ['demo_pact_succ_sb', 'wrack_ds'], races: ['human', 'troll'], stats: true, vs: [['buffs.headmastersCharge.on', false]], has: ['vsDiff'], hasNot: ['prepull'] }),
  S('v263 Headmaster\'s Charge (party member), the worn items off', [['buffs.*.on', false], ['buffs.headmastersCharge.on', true], ['gearBuilder', { on: false, slots: { mainHand: { id: 13937 } } }]],
    { builds: ['destro_incin_succ'], races: RACES_ALL, statsOnly: true, stats: true, hasNot: ['prepull'] }),
  S('v263 the staff without Headmaster\'s Charge (party member): its Use as before', [['buffs.headmastersCharge.on', false], ['gearBuilder', { on: true, slots: { mainHand: { id: 13937 } } }]],
    { builds: ['wrack_ds', 'destro_incin_ds'], races: ['undead'], stats: true, vs: [['buffs.headmastersCharge.on', true]], has: ['prepull', 'vsSame'], hasNot: ['vsDiff'] }),
  // sim v268: Spell Pierce beyond the resistance gives binary spells (Immolate, Incinerate, Shadowburn, Death Coil, Bane of
  // Agony, Drain Soul) +1/6% hit a point, up to the hit cap; its expected value (DoT / cast checks) too. Demons: none.
  S('v268 binary pierce hit: 30 Pierce, level resistance, no curse', [['gear.pierce', 30], ['gear.hitPct', 2], ['options.useCurseOfElements', false]],
    { builds: ['destro_incin_succ', 'destro_incin_imp', 'wrack_ds', 'sm_ruin_classic', 'demo_pact_fire'], stats: true, has: ['row:immolate', 'row:pet:firebolt'] }),
  S('v268 binary pierce hit: 30 Pierce with the curse', [['gear.pierce', 30], ['gear.hitPct', 2]], { builds: ['destro_incin_succ', 'wrack_ds', 'sm_ruin_classic', 'demo_pact_fire'] }),
  S('v268 binary pierce hit: no level resistance, 5 Pierce (under the 1% cut)', [['combat.levelResist.on', false], ['gear.pierce', 5], ['gear.hitPct', 0]],
    { builds: ['destro_incin_succ', 'wrack_ds', 'destro_incin_ds'] }),
  S('v268 binary pierce hit: the hit cap', [['gear.hitPct', 15], ['gear.pierce', 60]], { builds: ['destro_incin_succ', 'wrack_ds', 'sm_ruin_classic'] }),
  S('v268 binary pierce hit: resistance over the Pierce, Spell Penetration', [['combat.targetResist.fire', 40], ['combat.targetResist.shadow', 15], ['gear.pierce', 20], ['gear.spellPen', 30]],
    { builds: ['destro_incin_succ', 'wrack_ds', 'demo_pact_fire'] }),
  S('v268 binary pierce hit: 3 targets multi-DoT, Eye of Moam', [['fight.targets', 3], ['fight.multiDot', true], ['gear.pierce', 25], ['gear.hitPct', 3],
    ['gearBuilder', { on: true, slots: { trinket1: { id: 21473 } } }]], { builds: ['wrack_ds', 'destro_incin_succ'] }),
  // sim v268: your demon's Firebolt cast and swings follow your Berserking (Troll) and the world buff; v302: your haste as well
  S('v268 demon speed: Berserking', [['gear.hastePct', 5]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_succubus', 'sm_ruin_classic'], races: ['troll', 'human'],
    has: ['use:Berserking', 'row:pet:firebolt', 'row:pet:melee'] }),
  // sim v307: a demon picks its next spell on 0.81 s steps only (vsFx: without the steps), Firebolt just over and under two steps
  S('v307 demon steps: no haste, 150 s', [['gear.hastePct', 0], ['fight.duration', 150]], { builds: ['destro_incin_imp', 'demo_pact_fire', 'demo_pact_succ_sb'], races: ['human', 'troll'], vsFx: V307_STEPS, has: ['vsDiff', 'row:pet:firebolt', 'row:pet:lashOfPain'] }),
  S('v307 demon steps: 23.4% haste, just short of the faster Firebolt', [['gear.hastePct', 23.4]], { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['human', 'troll'], vsFx: V307_STEPS, has: ['vsDiff'] }),
  S('v307 demon steps: 23.6% haste, out of mana', [['gear.hastePct', 23.6], ['pets.imp.mana', 300], ['fight.duration', 240]], { builds: ['destro_incin_imp', 'demo_pact_fire'], races: ['orc', 'troll'], vsFx: V307_STEPS, has: ['vsDiff'] }),
  // sim v307: the demon gets its share of a whole Life Tap, also of what your full bar wasted (taps while moving, a demon short of mana)
  S('v307 Demonic Energies: Life Taps into a full mana bar', [['fight.moveEvery', 12], ['fight.moveDuration', 4], ['fight.lifeTapWhileMoving', true], ['pets.imp.mana', 300], ['pets.imp.mp5PerOwnerInt', 0.1], ['fight.duration', 200]],
    { builds: ['demo_pact_fire'], races: ['human', 'orc', 'undead'], fights: 8, mod: b => { b.ranks = null; b.talents.demonicEnergies = 2; }, has: ['petOom'] }),
  // sim v307: Bane of Havoc's copy by the enemy's level (vsFx: the full copy)
  S('v307 Bane of Havoc: level 61', [['fight.targets', 2], ['combat.levelResist.levelDiff', 1]], { mod: b => { b.talents.baneOfHavoc = 1; }, builds: ['destro_incin_ds', 'destro_incin_succ'], vsFx: V307_COPY, has: ['vsDiff', 'row:baneOfHavoc'] }),
  S('v307 Bane of Havoc: level 62, 3 targets', [['fight.targets', 3], ['combat.levelResist.levelDiff', 2]], { mod: b => { b.talents.baneOfHavoc = 1; }, builds: ['destro_incin_ds', 'destro_incin_succ'], vsFx: V307_COPY, has: ['vsDiff', 'row:baneOfHavoc'] }),
  S('v307 Bane of Havoc: level 60', [['fight.targets', 2], ['combat.levelResist.levelDiff', 0]], { mod: b => { b.talents.baneOfHavoc = 1; }, builds: ['destro_incin_ds', 'destro_incin_succ'], vsFx: V307_COPY, has: ['vsSame', 'row:baneOfHavoc'], hasNot: ['vsDiff'] }),
  // sim v307: Spire of Hakkar rolls neither on a curse nor on Rain of Fire's cast (vsFx: it does)
  S('v307 Spire of Hakkar: Curse of the Elements on 3 enemies, Bane of Havoc', [['gearBuilder', { on: true, slots: { mainHand: { id: 10844 } } }], ['options.useCurseOfElements', true], ['fight.targets', 3], ['fight.multiDot', true]],
    { mod: b => { b.talents.baneOfHavoc = 1; }, builds: ['destro_incin_ds', 'destro_incin_succ'], fights: 12, vsFx: V307_DMGONLY, has: ['vsDiff', 'row:trinket:10844'] }),
  S('v307 Spire of Hakkar: Rain of Fire on 3 enemies', [['gearBuilder', { on: true, slots: { mainHand: { id: 10844 } } }], ['fight.targets', 3]],
    { builds: ['destro_incin_succ', 'demo_pact_fire'], fights: 12, rotation: r => r.slice(0, -1).concat(['rainOfFire', r[r.length - 1]]), vsFx: V307_DMGONLY, has: ['vsDiff', 'row:trinket:10844'] }),
  // sim v307: resistance left resists along a line, up to everything; the Spell Pierce bonus keeps its curve
  S('v307 resistance: 75 and 400 at level 60', [['combat.targetResist.shadow', 75], ['combat.targetResist.fire', 400]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_ds'] }),
  // sim v302: your haste reaches your demon: Firebolt takes all of it, swings what is attack speed (not the Spellstone's 2%)
  S('v302 demon haste: 20% and a Spellstone', [['gear.hastePct', 20], ['consumables.majorSpellstone.on', true]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_succubus', 'demo_pact_fire'], races: ['troll', 'human'],
    stats: true, has: ['row:pet:firebolt', 'row:pet:melee'] }),
  S('v302 demon haste: only a Spellstone', [['gear.hastePct', 0], ['consumables.majorSpellstone.on', true]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb'], races: ['orc', 'troll'], stats: true, has: ['row:pet:firebolt', 'row:pet:melee'] }),
  S('v302 demon haste: flask, world buff, a swap in the fight', [['gear.hastePct', 3], ['consumables.flaskNaturalSwiftness.on', true], ['consumables.worldBuff.on', true]],
    { builds: ['demo_pact_fire', 'demo_pact_succ_sb'], races: ['troll', 'human'], stats: true, rotation: r => ['swapToSuccubus'].concat(r), has: ['row:pet:melee'] }),
  // sim v268: the world buff (Warchief's Blessing / Might of Stormwind): 15% cast speed of its own (GCD too), +300 health, 10 mp5
  S('v268 world buff', [['consumables.worldBuff.on', true]], { builds: ['destro_incin_imp', 'demo_pact_succ_sb', 'wrack_ds', 'sm_ruin_classic', 'destro_incin_succ'],
    races: ['troll', 'orc'], stats: true, has: ['row:pet:firebolt', 'row:pet:melee'] }),
  S('v268 world buff: no buffs, gear haste, long fight, pushback', [['buffs.*.on', false], ['consumables.worldBuff.on', true], ['gear.hastePct', 4], ['fight.duration', 240], ['fight.hitEvery', 2]],
    { builds: ['wrack_succubus', 'demo_pact_fire', 'destro_incin_ds'], races: ['troll', 'gnome'], stats: true }),
  S('v268 world buff: stats only, every race', [['consumables.worldBuff.on', true], ['consumables.majorSpellstone.on', true]], { builds: ['destro_incin_succ'], races: RACES_ALL, statsOnly: true, stats: true }),
  // The demon's Demonic Brand after a pet swap in the fight: Fire with the Imp, Shadow with the Succubus - each against its
  // own resistance (v0.19.27 kept the first demon's)
  S('Demonic Brand after a swap Imp -> Succubus: Shadow resistance 150, no Fire resistance', [['combat.targetResist.shadow', 150], ['combat.targetResist.fire', 0]],
    { builds: ['demo_pact_fire'], races: ['orc', 'human'], rotation: r => ['swapToSuccubus'].concat(r), unlike: b => { b.rotation = b.rotation.filter(k => k !== 'swapToSuccubus'); return b; },
      has: ['unlike', 'row:pet:brand', 'row:pet:firebolt', 'row:pet:melee'] }),
  // A rule of the build's own that casts Health Funnel (it has no damage ticks) below a DoT: the end-of-fight DoT check
  // asks what it would do instead
  S('rules: Health Funnel below the DoTs', [['fight.petDmgTaken', 120]], { builds: ['demo_pact_succ_sb', 'demo_pact_fire'], races: ['orc'], has: ['funnel'],
    mod: b => { b.rules = [{ spell: 'healthFunnel', when: { t: 'petHp', op: '<', v: 90 } }]; b.rotation.splice(-1, 0, 'rule:0'); } }),
  S('rules: Health Funnel without a condition, a rule for every spell', [['fight.petDmgTaken', 120], ['fight.targets', 2]], { builds: ['demo_pact_fire', 'wrack_succubus'], races: ['undead'],
    mod: b => { b.rules = WL.RULE_SPELLS.map((spell, i) => ({ spell, when: { t: 'fight', what: 'elapsed', op: '>', v: 3 * i } })).concat([{ spell: 'healthFunnel' }]);
      b.rotation = ['bane', 'corruption', 'immolate'].concat(b.rules.map((r, i) => 'rule:' + (b.rules.length - 1 - i)), ['shadowBolt']); } }),
].concat(
  // ---- what no scene above has: each must change the fight (unlike / vsDiff) ----
  // priority actions
  [['conflagrateExpire', ['destro_incin_succ'], b => { b.rotation = b.rotation.filter(k => k !== 'conflagrate'); }],
    ['shadowburnSnF', ['destro_incin_succ']], ['conflagrateSnF', ['destro_incin_ds']],
    ['multiDot', ['wrack_ds', 'destro_incin_succ'], null, [['fight.targets', 3]]],
    ['isbUpkeep', ['demo_pact_succ_sb'], b => { b.rotation = b.rotation.slice(0, -1).concat(['searingPain']); }],
    ['deathCoil', ['wrack_ds']], ['swapToSuccubus', ['demo_pact_fire']],
    ['searingPainDecimation', ['demo_pact_succ_sb'], b => { b.rotation = ['soulFire'].concat(b.rotation); }],
  ].map(x => S('action: ' + x[0], x[3] || [], { builds: x[1], races: ['orc'], has: ['unlike'],
    mod: b => { if (x[2]) x[2](b); b.rotation = [b.rotation[0], x[0]].concat(b.rotation.slice(1)); }, unlike: b => { b.rotation = b.rotation.filter(k => k !== x[0]); return b; } })),
  // Demonic Sacrifice of the other two demons
  ['voidwalker', 'felhunter'].map(p => S('sacrifice: ' + p, [['gear.int', 20], ['gear.spi', 0], ['fight.duration', 200]], { builds: ['wrack_ds', 'demo_pact_fire'], races: ['human'], has: ['unlike'],
    mod: b => { b.sacrifice = p; }, unlike: b => { b.sacrifice = 'succubus'; return b; } })),
  [S('talent: Molten Skin 5 (Hellfire, hits taken)', [['fight.hitEvery', 3], ['gear.sta', 0]], { builds: ['destro_incin_succ'], races: ['gnome'], rotation: r => r.slice(0, -1).concat(['hellfire']),
    mod: b => { b.talents.moltenSkin = 5; }, unlike: b => { delete b.talents.moltenSkin; return b; }, has: ['unlike', 'row:hellfire'] })],
  // trinkets and other worn gear, each where its condition holds; vs: the same fights without it
  [744, 219345, 270276, 271905, 272059, 272061].map(id => GEAR_SCENE(id, 'trinket1', WL.TRINKET_FX[id])),
  [2169, 4771, 6695, 18346, 23084, 278454, 278541, 278659, 278976, 279833, 279835, 286552, 287035].map(id => GEAR_SCENE(id, WL.ITEM_FX[id].slot, WL.ITEM_FX[id])),
  // the older Lieutenant Commander's Threads 4 (blue) and Field Marshal's Threads 3; vs: one piece less
  [[346, 4], [1746, 3]].map(x => S('set ' + x[0] + ' at ' + x[1] + ' pieces', [['gearBuilder', V285_SET(x[0], x[1])]], { builds: ['demo_pact_fire'], races: ['orc'], stats: true,
    mod: b => { b.talents.bane = 0; }, vs: [['gearBuilder', V285_SET(x[0], x[1] - 1)]], has: ['vsDiff', 'row:immolate'] })),
  // consumables: only this one, against none
  ['flaskNaturalAccuracy', 'flaskNaturalAggression', 'flaskNaturalSwiftness', 'hotSmokedBass', 'kreegsStout', 'majorFirestone', 'restoredManaPotion']
    .map(k => S('consumable: ' + k, [['consumables.*.on', false], ['consumables.' + k + '.on', true], ['gear.int', 20], ['gear.hitPct', 4]],
      { builds: [k === 'majorFirestone' ? 'destro_incin_ds' : 'wrack_ds'], races: ['orc'], stats: true, vs: [['consumables.' + k + '.on', false]], has: ['vsDiff'] })),
);
// sim v257: every older scene that wears a summon item (and does not set the switch itself) is played once more with Count item
// summons on, so that the summons keep their coverage; the scene itself (off, the default) must not show their rows.
{
  const SUMMON_IDS = [13353, 17067, 13382, 276744];
  const worn = sc => { const gb = (sc.patch.find(p => p[0] === 'gearBuilder') || [])[1]; if (!gb || !gb.on) return [];
    return Object.keys(gb.slots || {}).map(k => { const e = gb.slots[k]; return e.id != null ? e.id : e.custom && e.custom.id; }).filter(id => SUMMON_IDS.indexOf(id) >= 0); };
  scenes.slice().forEach(sc => {
    const ids = worn(sc);
    if (!ids.length || sc.patch.some(p => p[0] === 'itemSummons')) return;
    if (!sc.noRow) sc.hasNot = (sc.hasNot || []).concat(ids.map(id => 'row:trinket:' + id));
    scenes.push(Object.assign({}, sc, { name: sc.name + ' (item summons on)', patch: sc.patch.concat([['itemSummons', true]]), hasNot: (sc.hasNot || []).filter(k => !/^row:trinket:/.test(k) || ids.indexOf(+k.slice(12)) < 0) }));
  });
}
// sim v251: the Undead gear (neck, feet, main hand); Demonheart Raiment with n pieces (head, shoulder, chest, hands, legs, feet)
function V251_UN() { return { on: true, slots: { neck: { id: 278504 }, feet: { id: 278254 }, mainHand: { id: 278221 } } }; }
function V251_DH(n) { const s = {}; [['head', 280887], ['shoulder', 280882], ['chest', 280883], ['hands', 280888], ['legs', 280886], ['feet', 280889]].slice(0, n).forEach(x => { s[x[0]] = { id: x[1] }; }); return { on: true, slots: s }; }
// one worn item with an effect, against the boss type / in the zone its effect names first; vs: the same fights without it
function GEAR_SCENE(id, slot, fx) {
  const e = fx.equip || fx.use, typ = Object.keys(e.vs || {})[0] || '', zone = Object.keys(e.zones || {})[0] || '';
  return S('item ' + id + (typ && ' vs ' + typ) + (zone && ' in ' + zone), [['gearBuilder', { on: true, slots: { [slot]: { id } } }], ['fight.bossType', typ], ['fight.zone', zone], ['gear.int', 20]],
    { builds: ['wrack_ds'], races: ['human'], stats: true, vs: [['gearBuilder', { on: false }]], has: ['vsDiff'].concat(fx.use ? ['row:trinket:' + id] : []) });
}
// sim v285: the first n pieces of a PvP set, each in a slot of its own (the bonus counts pieces wherever they are)
function V285_SET(sid, n) { const s = {}; WL.SET_FX[sid].pieces.slice(0, n).forEach((id, i) => { s[['head', 'shoulder', 'chest', 'hands', 'legs', 'feet'][i]] = { id }; }); return { on: true, slots: s }; }
// sim v250: switch the Draconic Infused Emblem's oneBuff in the sim's data (vsFx); returns the undo
function emblemOneBuff() { const p = WL.TRINKET_FX[22268].proc, was = p.oneBuff; p.oneBuff = !was; return () => { p.oneBuff = was; }; }
// sim v307: switch one of its rules off in the sim (vsFx); each returns the undo
function V307_STEPS() { const was = WL.PET_STEP_S; WL.PET_STEP_S = 0; return () => { WL.PET_STEP_S = was; }; }
function V307_COPY() { const was = WL.LEVEL_COPY; WL.LEVEL_COPY = [1, 1, 1, 1]; return () => { WL.LEVEL_COPY = was; }; }
function V307_DMGONLY() { const p = WL.ITEM_FX[10844].proc; p.dmgOnly = false; return () => { p.dmgOnly = true; }; }

const builds = WL.BUILDS.slice();
(WL.RETIRED_BUILDS || []).forEach(b => builds.push(b));
const RACES = RACES_ALL;

function setPath(obj, p, v) {
  const parts = p.split('.');
  (function walk(o, i) {
    if (i === parts.length - 1) { if (parts[i] === '*') Object.keys(o).forEach(k => { o[k] = v; }); else o[parts[i]] = v; return; }
    if (parts[i] === '*') Object.keys(o).forEach(k => walk(o[k], i + 1)); else walk(o[parts[i]], i + 1);
  })(obj, 0);
}
function near(a, b) { return a === b || Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b)); }

// The racial, trinkets, Spellblasting potion and Power Infusion of one fight's log: used at all, and well before the first
// Bane of Doom explosion (sim v234: a cooldown that would lose too much by waiting for it).
const ACTIVE_NAMES = {};
Object.keys(WL.DEFAULT_CONFIG.buffs).forEach(k => { const x = WL.DEFAULT_CONFIG.buffs[k]; if (x.spellDmgPct) ACTIVE_NAMES[x.name] = true; });
Object.keys(WL.DEFAULT_CONFIG.consumables).forEach(k => { const x = WL.DEFAULT_CONFIG.consumables[k]; if (x.spPotion) ACTIVE_NAMES[x.name] = true; });
const isActive = e => e.type === 'racial' || e.type === 'trinket' || ((e.type === 'buff' || e.type === 'consumable') && ACTIVE_NAMES[e.spell]);
function noteUses(seen, log) {
  const boom = log.filter(e => e.type === 'tick' && e.spell === 'baneOfDoom')[0];
  log.filter(isActive).forEach(e => {
    seen['use:' + e.spell] = (seen['use:' + e.spell] || 0) + 1;
    if (boom && e.t < boom.t - 10) seen['early:' + e.spell] = (seen['early:' + e.spell] || 0) + 1;
  });
}
// sim v237: what the new rules did in one fight's log (has / hasNot keys):
//   'boomPop:Name'  a cooldown used right before a Life Tap or a curse whose GCD holds the first Doom explosion (popForBoom);
//                   'boomPopTap:Name' / 'boomPopCurse:Name' the same before a Life Tap / a curse
//   'buffX:Name'    a buff gained right after a hit / DoT landed on an extra target (Insight, Draconic Infused Emblem per target)
//   'manaCast:key'  a mana-costing-cast set proc (Magister's / Devout 5) right before the cast of key (curses, Havoc, summons,
//                   the precast, misses)
//   'rofProc:key'   an item proc (Blade of Eternal Darkness, Kindling Stave) on a Rain of Fire cast
//   'brandFury'     a Demonic Brand hit while Blood Fury is up
//   'coeRefresh' / 'coeRefreshX'  Curse of the Elements cast on the boss / an extra target while the last one still lasted
const SET_MANA_NAMES = {};
Object.keys(WL.SET_FX || {}).forEach(k => { const s = WL.SET_FX[k]; Object.keys(s.at).forEach(n => { if (s.at[n].onManaCast) SET_MANA_NAMES[s.name] = true; }); });
const BF_DUR = (() => { let d = 0; Object.keys(WL.RACES).forEach(r => (WL.RACES[r].racials || []).forEach(x => { if (x.name === 'Blood Fury') d = x.duration; })); return d; })();
const COE_DUR = WL.SPELLS.curseOfElements.duration;
const isX = s => /^x\d:/.test(s || '');
function noteRules(seen, log) {
  const add = k => { seen[k] = (seen[k] || 0) + 1; };
  const boom = log.filter(e => e.type === 'tick' && e.spell === 'baneOfDoom')[0];
  let bfUntil = -1, lastCast = null;
  const coeAt = {};
  log.forEach((e, i) => {
    if (e.type === 'racial' && e.spell === 'Blood Fury') bfUntil = e.t + BF_DUR;
    if (e.type === 'pet' && e.spell === 'pet:brand' && e.t < bfUntil - 1e-6) add('brandFury');
    const nextCast = () => { for (let j = i + 1; j < log.length && log[j].t === e.t; j++) if (log[j].type === 'cast') return log[j]; return null; };
    if (boom && isActive(e) && boom.t >= e.t && boom.t - e.t <= 1.5 + 1e-6) {
      const c = nextCast();
      if (c && (c.spell === 'lifeTap' || (WL.SPELLS[c.spell.replace(/^x\d:/, '')] || {}).kind === 'utility')) add('boomPop:' + e.spell);
      if (c && c.spell === 'lifeTap') add('boomPopTap:' + e.spell);
      else if (c && (WL.SPELLS[c.spell.replace(/^x\d:/, '')] || {}).kind === 'utility') add('boomPopCurse:' + e.spell);
    }
    if (e.type === 'buff' && i > 0 && (log[i - 1].type === 'hit' || log[i - 1].type === 'apply') && isX(log[i - 1].spell)) add('buffX:' + e.spell);
    if (e.type === 'buff' && SET_MANA_NAMES[e.spell]) { const c = nextCast(); if (c) add('manaCast:' + (c.precast !== undefined ? 'precast' : c.spell.replace(/^x\d:/, ''))); }
    // sim v289: a Life Tap right before Bane of Havoc; a timeline entry skipped for want of health
    if (e.type === 'cast' && e.spell === 'baneOfHavoc' && lastCast && lastCast.spell === 'lifeTap') add('havocTap');
    if (e.type === 'skip' && e.health) add('tlSkip:' + e.spell);
    if (e.type === 'cast') lastCast = e;
    if ((e.type === 'hit' || e.type === 'miss') && /^trinket:/.test(e.spell) && lastCast && lastCast.spell === 'rainOfFire' && lastCast.t === e.t) add('rofProc:' + e.spell);
    if (e.type === 'cast' && /(^|:)curseOfElements$/.test(e.spell)) {
      const tk = isX(e.spell) ? e.spell.slice(0, 2) : 'boss';
      if (coeAt[tk] !== undefined && e.t < coeAt[tk] + COE_DUR - 1e-6) add(tk === 'boss' ? 'coeRefresh' : 'coeRefreshX');
    }
    if (e.type === 'debuff' && /(^|:)curseOfElements$/.test(e.spell)) coeAt[isX(e.spell) ? e.spell.slice(0, 2) : 'boss'] = e.t;
    // sim v238: a cast at a picked rank ('rank'), a Shadow Trance cast at the build's Nightfall rank ('tranceRank'); a worn
    // item's hit rolled by a curse - Curse of the Elements on the boss / an extra target ('curseHit' / 'curseHitX'), Bane of
    // Havoc's cast ('havocHit')
    if (e.type === 'cast' && e.rank !== undefined) { add('rank'); if (e.trance) add('tranceRank'); }
    if ((e.type === 'hit' || e.type === 'miss') && /^trinket:/.test(e.spell) && i > 0) {
      const pv = log[i - 1];
      if (pv.type === 'debuff' && /(^|:)curseOfElements$/.test(pv.spell)) add(isX(pv.spell) ? 'curseHitX' : 'curseHit');
      if (pv.type === 'cast' && pv.spell === 'baneOfHavoc') add('havocHit');
    }
  });
}
// sim v248: the new result fields compared fight by fight, and what happened (has / hasNot keys): 'petDeath', 'resummon',
// 'sacrifice', 'absorbed', 'pushShielded', 'link' (Soul Link's share), 'energies', 'funnel' (Health Funnel healed), 'devour',
// 'petThreat', 'harvest' (a Soul Harvest), 'daze', 'stun', 'stunImmune', 'fireShieldCast' (cast in the fight), 'coex' (Curse of
// Exhaustion cast), 'petUtil' (a utility autocast row)
const PH_KEYS = ['max', 'min', 'end', 'taken', 'link', 'energies', 'funnel', 'devour', 'deaths', 'sacrifices', 'resummons', 'deadTime', 'absorbed', 'pushShielded', 'threat'];
const V248 = PH_KEYS.map(k => 'petHealth.' + k).concat(['petHealth.firstDeath', 'health.funnel', 'harvestCasts', 'harvests', 'manaFromHarvest', 'manaFromSpirit', 'cc.dazes', 'cc.stuns', 'cc.stunImmune', 'fireShieldCasts', 'petOomTime']);
function v248Of(r) {
  const p = r.petHealth || {}, cc = r.cc || {};
  return PH_KEYS.map(k => p[k]).concat([p.firstDeath, r.health.funnel, r.harvestCasts, r.harvests, r.manaFromHarvest, r.manaFromSpirit, cc.dazes, cc.stuns, cc.stunImmune, r.fireShieldCasts, r.petOomTime])
    .map(x => x == null ? null : x);
}
function noteV248(seen, r) {
  const add = (k, n) => { if (n > 0) seen[k] = (seen[k] || 0) + 1; }, p = r.petHealth || {}, cc = r.cc || {}, b = r.bySpell;
  add('petDeath', p.deaths); add('resummon', p.resummons); add('sacrifice', p.sacrifices); add('absorbed', p.absorbed); add('pushShielded', p.pushShielded);
  add('link', p.link); add('energies', p.energies); add('funnel', p.funnel); add('devour', p.devour); add('petThreat', p.threat); add('harvest', r.harvests);
  add('daze', cc.dazes); add('stun', cc.stuns); add('stunImmune', cc.stunImmune); add('fireShieldCast', r.fireShieldCasts);
  add('coex', b.curseOfExhaustion && b.curseOfExhaustion.casts);
  add('petOom', r.petOomTime > 1 ? 1 : 0);                 // sim v294: the demon waited for its mana
  add('petUtil', ['torment', 'suffering', 'taintedBlood', 'devourMagic', 'spellLock', 'soothingKiss'].reduce((n, k) => n + ((b['pet:' + k] || {}).casts || 0), 0));
}
const LOG_KEYS = /^(early|use|tlSkip|boomPop|boomPopTap|boomPopCurse|buffX|manaCast|rofProc):|^(havocTap|brandFury|coeRefresh|coeRefreshX|rank|tranceRank|curseHit|curseHitX|havocHit)$/;
// How many values of a character's stats and spell table differ (sim / addon).
const STAT_KEYS = ['int', 'spi', 'sta', 'maxMana', 'maxHealth', 'sp', 'hitPct', 'critPct', 'hastePct', 'attackHastePct', 'speedMult', 'mp5', 'pierce', 'spellPen', 'mp5Tick', 'gearCritPct', 'sacPct'];
function tableDiffs(who, stats, table, o) {
  let n = 0;
  const note = s => { n++; if (!firstBad) firstBad = s; };
  STAT_KEYS.forEach(k => { if (!near(stats[k], o.stats[k])) note('stats ' + who + ' ' + k + ': sim ' + stats[k] + ' addon ' + o.stats[k]); });
  Object.keys(table).forEach(k => ['cast', 'cd', 'range', 'reach', 'cost', 'sp', 'critPct', 'critMult', 'directMult', 'periodicMult', 'ticks', 'costRed', 'op0', 'op22', 'ownDot', 'ownHit'].forEach(f => {
    const a = table[k][f], bb = o.table[k] && o.table[k][f];
    if (a !== undefined && !near(a, bb)) note('spell table ' + who + ' ' + k + '.' + f + ': sim ' + a + ' addon ' + bb);
  }));
  if (Object.keys(table).length !== Object.keys(o.table).length) note('spell table ' + who + ': different spells');
  return n;
}

let fights = 0, bad = 0, firstBad = null, t0 = Date.now(), luaMs = 0, jsMs = 0;
scenes.filter((s, si) => (!ONLY || s.name.indexOf(ONLY) >= 0) && si % SHARD[1] === SHARD[0]).forEach(sc => {
  const cfg = JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG));
  sc.patch.forEach(p => setPath(cfg, p[0], p[1]));
  // sim v249: opt.vs - the same fights in the sim with these changes on top (vsSame / vsDiff)
  // sim v250: opt.vsFx - a change of the sim's data (a function that makes it and returns its undo) for those fights
  const cfgVs = sc.vs || sc.vsFx ? JSON.parse(JSON.stringify(cfg)) : null;
  if (sc.vs) sc.vs.forEach(p => setPath(cfgVs, p[0], p[1]));
  host.run('CHK.setScene(' + toLua(sc.patch) + ')');
  let sceneFights = 0, sceneBad = 0;
  const seen = {};                                        // what the sim's fights of this scene had (sc.has: it must have had some)
  builds.filter(b => !sc.builds || sc.builds.indexOf(b.key) >= 0).forEach((b0, bi) => {
    const b = JSON.parse(JSON.stringify(b0));
    if (sc.rotation) b.rotation = sc.rotation(b.rotation);
    if (sc.timeline) b.timeline = sc.timeline;
    if (sc.mod) sc.mod(b);
    host.run('CHK.setBuild(' + toLua(b) + ')');
    const races = sc.races ? sc.races : sc.builds ? RACES : [RACES[(bi + scenes.indexOf(sc)) % RACES.length], RACES[(bi + scenes.indexOf(sc) + 3) % RACES.length]];
    if (sc.problems !== undefined) {
      const pj = WL.validateBuild(b).length, pl = Number(host.eval('return CHK.problems()'));
      if (pj !== pl || (sc.problems === true ? !pj : pj !== sc.problems)) { bad++; sceneBad++; if (!firstBad) firstBad = sc.name + ' / ' + b.key + ': problems of the build: sim ' + pj + ' addon ' + pl + ', expected ' + sc.problems; }
    }
    const npp = WL.prepullFx(cfg).length;
    if (npp !== Number(host.eval('return CHK.prepull()'))) { bad++; sceneBad++; if (!firstBad) firstBad = sc.name + ': pre-pull buffs differ'; }
    seen.prepull = (seen.prepull || 0) + npp;
    const other = sc.unlike ? sc.unlike(JSON.parse(JSON.stringify(b))) : null;
    races.forEach(race => {
      const stats = WL.computeStats(b, race, cfg), table = WL.buildSpellTable(b, stats, cfg);
      if (sc.stats) {
        const d = tableDiffs(sc.name + ' ' + b.key + ' ' + race, stats, table, JSON.parse(host.eval('return CHK.table("' + race + '")')));
        if (d) { bad += d; sceneBad += d; }
      }
      for (let i = 0; i < (sc.statsOnly ? 0 : Math.max(FIGHTS, sc.fights || 0)); i++) {
        const fp = WL.fightParams(cfg, i);
        let t = Date.now();
        const r = WL.simulateOnce(b, race, cfg, { stats, table, seed: fp.seed, duration: fp.duration, log: false });
        jsMs += Date.now() - t;
        if (other && WL.simulateOnce(other, race, cfg, { seed: fp.seed, duration: fp.duration, log: false }).total !== r.total) seen.unlike = (seen.unlike || 0) + 1;
        if (process.env.CHECK_SEEN || (sc.has || []).concat(sc.hasNot || []).some(k => LOG_KEYS.test(k))) {
          const lg = WL.simulateOnce(b, race, cfg, { stats, table, seed: fp.seed, duration: fp.duration, log: true }).log;
          noteUses(seen, lg); noteRules(seen, lg);
        }
        if (fp.duration === 1) seen.durClamp = (seen.durClamp || 0) + 1;   // sim v237: a +- seconds draw below 1 s (Math.max(1, ...))
        t = Date.now();
        const out = host.eval('return CHK.fight("' + race + '", ' + i + ')');
        luaMs += Date.now() - t;
        const o = JSON.parse(out);
        const diffs = [];
        const cmp = (name, a, bb) => { if (!near(a, bb)) diffs.push(name + ': sim ' + a + ' addon ' + bb); };
        cmp('seed', fp.seed, o.seed); cmp('duration', fp.duration, o.duration);
        cmp('total', r.total, o.total); cmp('endMana', r.endMana, o.endMana); cmp('minMana', r.minMana, o.minMana);
        cmp('health.min', r.health.min, o.healthMin); cmp('health.end', r.health.end, o.healthEnd);
        // sim v238: health regeneration ticks, leeched health (x fight.leechFactor), the healing setting
        cmp('health.regen', r.health.regen, o.healthRegen); cmp('health.leech', r.health.leech, o.healthLeech); cmp('health.healed', r.health.healed, o.healthHealed);
        ['regen', 'leech'].forEach(k => { if (r.health[k] > 0) seen[k] = (seen[k] || 0) + 1; });
        Object.keys(r.bySpell).forEach(k => { if (r.bySpell[k].dmg > 0) seen['row:' + k] = (seen['row:' + k] || 0) + 1; });
        Object.keys(r.bySpell).forEach(k => { if (r.bySpell[k].crits > 0) seen['crit:' + k] = (seen['crit:' + k] || 0) + 1; });   // sim v267: 'crit:key' (a row with a crit)
        cmp('lifeTaps', r.lifeTaps, o.lifeTaps); cmp('threat', r.threat, o.threat); cmp('idle', r.idle, o.idle); cmp('clipped', r.clipped, o.clipped);
        cmp('exDmg', r.exDmg, o.exDmg); cmp('pushbacks', r.pushbacks, o.pushbacks);
        ['chanEnds', 'chanDelay', 'chanPushEnds', 'chanRecasts'].forEach(k => { cmp(k, r[k], o[k]); seen[k] = (seen[k] || 0) + (r[k] || 0); });
        seen.clipped = (seen.clipped || 0) + r.clipped;
        cmp('petRegen', r.petRegen == null ? null : r.petRegen, o.petRegen);
        // sim v248: demon health, Health Funnel, Soul Harvesting, dazes / stuns, Fire Shield (V248 names, check-engine.lua CHK.v248)
        v248Of(r).forEach((x, j) => cmp(V248[j], x, o.v248[j] == null ? null : o.v248[j]));
        noteV248(seen, r);
        // sim v250: Spirit at or under / over the low-Spirit line, mana from the 5-second rule, from Innervate's ticks
        seen[stats.spi <= (cfg.combat.spiritRegenLowSpi || 0) ? 'spiLow' : 'spiHigh'] = 1;
        if (r.manaFromSpirit > 0) seen.spiritMana = (seen.spiritMana || 0) + 1;
        if (r.manaFromBuffs > 0) seen.innervate = (seen.innervate || 0) + 1;
        if (cfgVs) { const undo = sc.vsFx ? sc.vsFx() : null, rv = WL.simulateOnce(b, race, cfgVs, { seed: fp.seed, duration: fp.duration, log: false }); if (undo) undo(); const kv = rv.total === r.total ? 'vsSame' : 'vsDiff'; seen[kv] = (seen[kv] || 0) + 1; }
        if (!Object.keys(r.bySpell).some(k => WL.SPELLS[k] && k !== 'lifeTap' && r.bySpell[k].casts > 0)) seen.noSpell = (seen.noSpell || 0) + 1;   // sim v249
        const keys = Object.keys(r.bySpell).filter(k => { const x = r.bySpell[k]; return x.casts || x.dmg || x.misses; });
        const okeys = Object.keys(o.rows).filter(k => { const x = o.rows[k]; return x[0] || x[1] || x[2]; });
        if (sc.noRow && ((r.bySpell[sc.noRow] && (r.bySpell[sc.noRow].casts || r.bySpell[sc.noRow].dmg)) || (o.rows[sc.noRow] && (o.rows[sc.noRow][0] || o.rows[sc.noRow][1])))) diffs.push(sc.noRow + ' plays: it must not');
        if (keys.slice().sort().join() !== okeys.slice().sort().join()) diffs.push('rows: sim [' + keys.sort().join() + '] addon [' + okeys.sort().join() + ']');
        else keys.forEach(k => { const x = r.bySpell[k], y = o.rows[k]; cmp(k + '.casts', x.casts, y[0]); cmp(k + '.dmg', x.dmg, y[1]); cmp(k + '.misses', x.misses, y[2]); cmp(k + '.crits', x.crits + x.tickCrits, y[3]); cmp(k + '.castTime', x.castTime, y[4]); });
        fights++; sceneFights++;
        if (diffs.length) { bad++; sceneBad++; if (!firstBad) firstBad = sc.name + ' / ' + b.key + ' / ' + race + ' / fight ' + i + '\n    ' + diffs.slice(0, 12).join('\n    '); }
      }
    });
  });
  if (process.env.CHECK_SEEN) console.log('     ' + JSON.stringify(seen));
  (sc.hasNot || []).filter(k => seen[k] > 0).forEach(k => { bad++; sceneBad++; if (!firstBad) firstBad = sc.name + ': ' + k + ' happened, it must not'; });
  (sc.has || []).filter(k => !(seen[k] > 0)).forEach(k => { bad++; sceneBad++; if (!firstBad) firstBad = sc.name + ': no ' + k + ' in any fight, the scene tests nothing'; });
  console.log((sceneBad ? 'FAIL ' : 'ok   ') + sc.name + ': ' + sceneFights + ' fights' + (sceneBad ? ', ' + sceneBad + ' differ' : ''));
});

// stats and spell tables for every build and race at the defaults
let tableBad = 0;
if (SHARD[0] === 0) {
host.run('CHK.setScene({})');
// plus one character with both range talents (Destructive Reach: Destruction spells, Grim Reach: Affliction spells)
const reach = Object.assign({}, builds[0], { key: 'both_reach_talents', talents: Object.assign({}, builds[0].talents, { destructiveReach: 2, grimReach: 2 }) });
builds.concat([reach]).forEach(b => {
  host.run('CHK.setBuild(' + toLua(b) + ')');
  RACES.forEach(race => {
    const stats = WL.computeStats(b, race, WL.DEFAULT_CONFIG), table = WL.buildSpellTable(b, stats, WL.DEFAULT_CONFIG);
    const o = JSON.parse(host.eval('return CHK.table("' + race + '")'));
    tableBad += tableDiffs(b.key + ' ' + race, stats, table, o);
  });
});
}
if (SHARD[0] === 0) console.log((tableBad ? 'FAIL ' : 'ok   ') + 'stats and spell tables: ' + (builds.length + 1) * RACES.length + ' characters' + (tableBad ? ', ' + tableBad + ' values differ' : ''));

// sim v288: the stat weight of hit is measured over the room to the cap (WL.weightStep): far from it +2%, under 2% of room exactly
// the room, under 0.5% 2% less, at or over the cap +2%. The same step, runs and weights in both engines for every ready build.
let weightBad = 0, weightRuns = 0;
if (SHARD[0] === 0) {
const N = 4, KEYS = ['sp', 'hitPct', 'critPct'];
WL.BUILDS.forEach((b, bi) => {
  const race = RACES[bi % RACES.length], hitCfg = hit => { const c = JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG)); c.gear.hitPct = hit; return c; };
  const free = WL.DEFAULT_CONFIG.combat.maxHitPct - WL.computeStats(b, race, hitCfg(0)).hitPctUncapped;
  host.run('CHK.setBuild(' + toLua(b) + ')');
  [[6, 2], [2.1, 2], [1.3, 1.3], [0.6, 0.6], [0.3, -2], [0.01, -2], [0, 2], [-3, 2]].forEach(([room, want]) => {
    const cfg = hitCfg(free - room), base = WL.statWeightRun(b, race, cfg, N, null), by = {}, who = 'hit weight ' + b.key + ' ' + race + ', ' + room + '% to the cap: ';
    KEYS.forEach(k => { by[k] = WL.statWeightRun(b, race, cfg, N, k); });
    const w = WL.combineWeights(cfg, base, by, b, race), note = s => { weightBad++; if (!firstBad) firstBad = who + s; };
    host.run('CHK.setScene(' + toLua([['gear.hitPct', free - room]]) + ')');
    const o = JSON.parse(host.eval('return CHK.weights("' + race + '", ' + N + ', {"' + KEYS.join('","') + '"})'));
    if (Math.abs(WL.weightStep(b, race, cfg, 'hitPct') - want) > 1e-9) note('the sim\'s step is ' + WL.weightStep(b, race, cfg, 'hitPct') + ', expected ' + want);
    if (!near(base, o.base)) note('base: sim ' + base + ' addon ' + o.base);
    KEYS.forEach(k => { const st = WL.weightStep(b, race, cfg, k); if (!near(st, o.step[k])) note('step of ' + k + ': sim ' + st + ' addon ' + o.step[k]); if (!near(w[k], o.w[k])) note('weight of ' + k + ': sim ' + w[k] + ' addon ' + o.w[k]); weightRuns++; });
  });
});
console.log((weightBad ? 'FAIL ' : 'ok   ') + 'stat weights near the hit cap: ' + weightRuns + ' weights' + (weightBad ? ', ' + weightBad + ' values differ' : ''));
}

console.log('');
console.log(host.limits());
console.log(fights + ' fights compared in ' + ((Date.now() - t0) / 1000).toFixed(1) + ' s (sim ' + (jsMs / fights).toFixed(2) + ' ms a fight, addon in the test runner ' + (luaMs / fights).toFixed(1) + ' ms), ' + scenes.length + ' scenes in the list');
if (bad || tableBad || weightBad) { console.log('FAIL: ' + bad + ' fights differ. First:\n  ' + firstBad); process.exit(1); }
console.log('OK: the addon\'s engine and the sim\'s engine agree in all ' + fights + ' fights');
