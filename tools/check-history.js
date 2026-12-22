// The History page's data (WarlockSim/History.lua) against the stand-in game: which kills are kept, what the damage meter
// and the casts are turned into, the sim of a kill, what it says went wrong.
//   node tools/check-history.js
const fs = require('fs'), path = require('path'), os = require('os');
try { os.setPriority(os.constants.priority.PRIORITY_LOW); } catch (e) { /* not allowed: run as is */ }
const { newLua } = require('./lua-host.js');
const ADDON = path.join(__dirname, '..', 'WarlockSim');
const toc = fs.readFileSync(path.join(ADDON, 'WarlockSim.toc'), 'utf8').split(/\r?\n/).map(l => l.trim()).filter(l => l && l[0] !== '#');
const files = toc.filter(f => ['UI.lua', 'ItemUI.lua', 'SheetUI.lua', 'Minimap.lua', 'Helper.lua'].indexOf(f) < 0);   // the data needs no window
const host = newLua();
host.run(fs.readFileSync(path.join(__dirname, 'wow-mock.lua'), 'utf8'), '@wow-mock.lua');
host.loadAddon(files);

let bad = 0, done = 0;
const step = (name, code) => {
  const r = host.eval('local ok, e = xpcall(function() ' + code + ' end, debug.traceback); if not ok then return "ERR " .. tostring(e) end; return e');
  if (typeof r === 'string' && r.indexOf('ERR ') === 0) { bad++; console.log('FAIL ' + name + '\n' + r.slice(4)); }
  else { done++; console.log('ok   ' + name + (typeof r === 'string' || typeof r === 'number' ? ': ' + r : '')); }
};

host.run(`
WL, HI = WLX, WLX.history
MOCK.time = 1000
time = function() return 1700000000 + math.floor(MOCK.time) end
MOCK.talents = {}; for k, v in pairs(WL.BUILD_BY_KEY.wrack_ds.talents) do MOCK.talents[k] = v end
MOCK.pet = nil
T = {}
local guid = 0
-- time passes: the addon's frames look ten times a second
function T.wait(s) local to = MOCK.time + s; while MOCK.time < to - 1e-9 do MOCK.time = math.min(to, MOCK.time + 0.1); MOCK.frame() end end
function T.ev(e, ...) MOCK.fire('UNIT_SPELLCAST_' .. e, 'player', ...) end
function T.id(k) return WL.SPELLS[k] and WL.SPELLS[k].id or k end
function T.sent(k, target) guid = guid + 1; local g = 'Cast-' .. guid; T.ev('SENT', target or 'Ragnaros', g, T.id(k)); return g end
-- casts that take their time: a cast bar (stop = it is stopped after that many seconds), an instant, a channel
function T.bar(k, len, stop, target)
  local g = T.sent(k, target); T.ev('START', g, T.id(k))
  T.wait(stop or len)
  if stop then T.ev('INTERRUPTED', g, T.id(k)) else T.ev('SUCCEEDED', g, T.id(k)) end
  T.ev('STOP', g, T.id(k))
end
function T.now(k, target) local g = T.sent(k, target); T.ev('SUCCEEDED', g, T.id(k)); T.wait(1.5) end
function T.pull(name) MOCK.combat = true; MOCK.fire('ENCOUNTER_START', 663, name or 'Ragnaros', 9, 40) end
function T.over(kill, name) MOCK.fire('ENCOUNTER_END', 663, name or 'Ragnaros', 9, 40, kill) end
function T.calm() MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED') end
T.sid = 0
function T.meter(name, sec, total, spells, boss) T.sid = T.sid + 1; MOCK.meter = MOCK.meter or { sessions = {} }
  table.insert(MOCK.meter.sessions, 1, { id = T.sid, name = name, sec = sec, total = total, spells = spells or { { T.id('shadowBolt'), total } }, boss = boss }) end
-- a short kill: n Shadow Bolts
function T.kill(name, n, total)
  T.pull(name)
  for i = 1, n or 8 do T.bar('shadowBolt', 2.5, nil, name) end
  T.over(1, name)
  if total then T.meter(name or 'Ragnaros', (n or 8) * 2.5, total) end
  T.calm(); T.wait(3)
end
-- the kills wait for a calm reading of the character, then they are simmed
function T.start() T.wait(35); return HI.start() end
function T.pump() local n = 0; while WL.jobRunning() do MOCK.frame(); n = n + 1; assert(n < 500000, 'the job never ends') end end
function T.has(list, what) for _, x in ipairs(list or {}) do if (x.what or x):find(what, 1, true) then return x end end return nil end
function T.fact(v, label) for _, x in ipairs(v.facts) do if x.label == label then return x end end return nil end
function T.row(v, key) for _, x in ipairs(v.spells) do if x.key == key then return x end end return nil end
function T.clear() WL.charStore(true).history = nil; MOCK.meter = { sessions = {} }; MOCK.combat = false; MOCK.dead = nil; MOCK.units = {} end
function T.names() local o = {}; for i, e in ipairs(HI.list()) do o[i] = e.name end; return table.concat(o, ',') end
MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN')
WL.db.options.fights = 40
WL.onJobEnd = function(res, err) T.result, T.err = res, err end
HI.onChange = function() T.changes = (T.changes or 0) + 1 end
T.clear()
`);

step('a kill is kept, with the numbers of the meter and your casts', `
  WL.doReadCharacter(); T.kill('Ragnaros', 8, 12000)
  local l = HI.list(); assert(#l == 1 and T.changes == 1, 'kept: ' .. #l .. ' ' .. tostring(HI.lastError)); local e = l[1]
  assert(e.name == 'Ragnaros' and e.zone == 'Molten Core' and math.abs(e.seconds - 20) < 0.01, e.seconds)
  assert(math.abs(e.dps - 600) < 0.5 and e.casts.shadowBolt == 8 and e.total == 12000, tostring(e.dps))
  assert(math.abs(e.busy - 20) < 0.01, 'busy ' .. e.busy); assert(e.simDps == nil and e.pct == nil and HI.pending() == 0 and e.waiting)
  local v = HI.view(e); assert(v.costs == nil and v.costNote:find('read once more', 1, true) and v.title == 'Ragnaros' and v.sub:find('Molten Core, ', 1, true) and v.sub:find('0:20', 1, true), v.sub)
  assert(T.row(v, 'shadowBolt').dmg == 12000 and T.row(v, 'shadowBolt').casts == 8 and v.build == 'Wrack DS', tostring(v.build)); T.wait(35); assert(HI.pending() == 1 and not e.waiting and T.changes == 2, 'the calm reading'); return v.sub`);
step('a wipe is thrown away', `T.pull(); T.bar('shadowBolt', 2.5); T.over(0); T.calm(); T.wait(5); assert(#HI.list() == 1)
  T.pull(); T.bar('shadowBolt', 2.5); T.over(MOCK.secret()); T.calm(); T.wait(5); assert(#HI.list() == 1, 'a hidden end is no kill')`);
step('raid bosses only: a dungeon boss is not kept, the raid and world bosses after it are; success = true counts too', `T.clear(); local was, n = WL.readCharacter, 0; WL.readCharacter = function(...) n = n + 1; return was(...) end
  for _, kind in ipairs({ 'party', 'scenario', 'pvp', 'arena' }) do MOCK.zone, MOCK.zoneType = 'Blackrock Depths', kind; T.kill('Emperor', 2, 700) end
  T.wait(100); assert(#HI.list() == 0 and n == 0 and HI.pending() == 0 and HI.start() == false, 'kept: ' .. T.names() .. ', read ' .. n)
  T.pull('Emperor'); T.now('corruption', 'Emperor'); T.bar('shadowBolt', 2.5, nil, 'Ragnaros'); MOCK.zoneType = nil; T.over(1, 'Emperor'); T.wait(1); MOCK.zone = nil
  T.pull('Ragnaros'); T.bar('shadowBolt', 2.5); T.over(true); T.meter('Ragnaros', 2.5, 900); T.calm(); T.wait(3); WL.readCharacter = was
  local e = HI.list()[1]; assert(T.names() == 'Ragnaros' and e.total == 900 and e.casts.shadowBolt == 1 and not e.casts.corruption and n == 1 and e.zone == 'Molten Core', T.names() .. ' ' .. tostring(e and e.casts.shadowBolt) .. ' read ' .. n)
  T.pull('Garr'); T.bar('shadowBolt', 2.5, nil, 'Garr'); MOCK.zoneType = 'party'; T.over(1, 'Garr'); T.meter('Garr', 2.5, 900); T.calm(); T.wait(3); assert(T.names() == 'Garr,Ragnaros', 'where it started decides: ' .. T.names())
  MOCK.zone, MOCK.zoneType = 'Azshara', 'none'; T.kill('Azuregos', 2, 700); assert(T.names() == 'Azuregos,Garr,Ragnaros' and HI.list()[1].zone == 'Azshara', T.names()); MOCK.zone, MOCK.zoneType = nil, nil`);
step('where you are cannot be read: the size of the group decides, then the kind of raid or dungeon, else kept', `T.clear(); local ii, gi, gd = IsInInstance, GetInstanceInfo, GetDifficultyInfo
  local function go(name, ...) MOCK.combat = true; MOCK.fire('ENCOUNTER_START', 663, name, ...); T.bar('shadowBolt', 2.5, nil, name); T.over(1, name); T.meter(name, 2.5, 700); T.calm(); T.wait(3) end
  local function all(way) T.clear(); go('five', 1, 5); go('forty', 9, 40); go('hidden', MOCK.secret(), MOCK.secret()); go('nothing')
    GetDifficultyInfo = function(id) return 'x', id == 1 and 'party' or 'raid' end; go('dungeon', 1, 0); go('raid', 9, 0); GetDifficultyInfo = gd
    assert(T.names() == 'raid,nothing,hidden,forty', way .. ': ' .. T.names()) end
  MOCK.zoneType = MOCK.secret(); all('hidden'); MOCK.zoneType = ''; all('empty'); MOCK.zoneType = nil
  IsInInstance = function() error('made up') end; GetInstanceInfo = IsInInstance; all('error'); IsInInstance, GetInstanceInfo = nil, nil; all('missing')
  GetInstanceInfo = function() return 'Stratholme', 'party' end; T.clear(); go('A', 9, 40); assert(#HI.list() == 0, 'the second way'); GetInstanceInfo = gi; IsInInstance = ii`);
step('no cast of yours and no damage: not kept', `T.clear(); T.pull('Lucifron'); T.wait(30); T.over(1); T.calm(); T.wait(100); assert(#HI.list() == 0, T.names())`);
step('the 11th drops the oldest', `T.clear(); for i = 1, 11 do T.kill('Boss ' .. i, 2, 3000) end
  local l = HI.list(); assert(#l == 10 and l[1].name == 'Boss 11' and l[10].name == 'Boss 2', T.names())`);
step('saved over a reload (plain data), what is broken is dropped', `
  local function plain(v, d) assert(d < 12, 'too deep'); local t = type(v); assert(t == 'table' or t == 'number' or t == 'string' or t == 'boolean', t); if t == 'table' then for k, x in pairs(v) do plain(k, d + 1); plain(x, d + 1) end end end
  local h = WL.charStore(true).history; plain(h, 0)
  local c = {}; for i, e in ipairs(h) do c[i] = WL.copy(e) end
  c[2] = 'rubbish'; c[3] = { v = 1 }; c[4].v = 9; c[5].spells = 'x'; c[6].snap = { ch = 5 }; c[7].sim = { dps = 'a' }; c[8].stopped = nil; c[9].casts = { shadowBolt = 'many', [3] = 1 }; c[10].notes = { 5, 'a note' }
  WL.charStore(true).history = c
  local l = HI.list(); assert(#l == 7, 'kept ' .. #l)
  for _, e in ipairs(l) do local v = HI.view(e); assert(v and v.title == e.name and not T.has(v.notes, 'could not be worked out'), e.name .. ' ' .. tostring(HI.lastError)) end
  WL.charStore(true).history = 'nothing'; assert(#HI.list() == 0)
  WL.db.chars[WL.charKey()] = 7; assert(#HI.list() == 0)`);
step('the meter is off: kept without your damage, no costs', `WL.doReadCharacter(); T.clear(); MOCK.meter = { off = true, sessions = {} }; T.kill('Ragnaros', 8); local e = HI.list()[1]
  assert(e and e.dps == nil and T.has(e.notes, 'damage meter was off'), 'no note'); assert(T.start()); T.pump(); assert(e.simDps and e.pct == nil, tostring(T.err))
  local v = HI.view(e); assert(v.costs == nil and v.costNote:find('Without your damage', 1, true) and v.simDps and T.fact(v, 'Not casting') and T.row(v, 'shadowBolt').casts == 8, 'the detail')
  MOCK.meter = nil; T.kill('Golemagg', 3); assert(HI.list()[1].name == 'Golemagg' and HI.list()[1].dps == nil)`);
step('the meter is hidden for some seconds', `T.clear(); MOCK.meter.hidden = true; T.kill('Ragnaros', 8, 9000); assert(#HI.list() == 0, 'too early'); T.wait(12); MOCK.meter.hidden = nil; T.wait(3)
  assert(HI.list()[1].total == 9000)
  MOCK.meter.hidden = true; T.kill('Garr', 4, 9000); T.wait(70); MOCK.meter.hidden = nil; local e = HI.list()[1]; assert(e.name == 'Garr' and e.dps == nil and T.has(e.notes, 'in time') and not T.has(e.notes, 'turned off'))
  T.clear(); T.kill('Geddon', 4); T.wait(70); assert(T.has(HI.list()[1].notes, 'may be turned off'), 'no fights at all')`);
step('still in combat after the kill: read when it is over', `T.clear(); T.pull(); T.bar('shadowBolt', 2.5); T.over(1); T.meter('Ragnaros', 2.5, 900); T.wait(50); assert(#HI.list() == 0); T.calm(); T.wait(3); assert(HI.list()[1].total == 900)`);
step('the right fight of the meter: not an older one, not the trash after it; a longer one is said', `T.clear()
  T.meter('Ragnaros', 20, 1); T.meter('Firelord', 8, 2); T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1); T.calm(); T.wait(5); assert(#HI.list() == 0, 'took an old one')
  T.meter('Ragnaros', 20, 8000); T.meter('Lava Pack', 12, 5); T.wait(3); assert(HI.list()[1].total == 8000, tostring(HI.list()[1].total))
  T.pull('The Seven'); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1, 'The Seven'); T.meter('Doomrel', 21, 7000); T.calm(); T.wait(3); assert(HI.list()[1].total == 7000, 'no fight with the name')
  T.pull('Sulfuron'); T.bar('shadowBolt', 2.5); T.over(1); T.meter('Sulfuron', 80, 6000); T.calm(); T.wait(3); assert(T.has(HI.list()[1].notes, 'longer fight'))
  T.clear(); T.pull('The Seven'); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1, 'The Seven'); T.calm(); T.wait(1); T.meter('Doomrel', 20, 7000); T.meter('Later Pack', 25, 5); T.wait(3); assert(HI.list()[1].total == 7000, 'a later fight was taken: ' .. HI.list()[1].total)`);
step('hidden spell ids and targets: counted as hidden, no error', `T.clear(); T.pull('Ragnaros'); for i = 1, 6 do T.ev('SENT', MOCK.secret(), MOCK.secret(), MOCK.secret()); T.ev('START', MOCK.secret(), MOCK.secret()); T.wait(2.5); T.ev('SUCCEEDED', MOCK.secret(), MOCK.secret()); T.ev('STOP', MOCK.secret(), MOCK.secret()) end
  T.over(1); T.meter('Ragnaros', 15, 6000); T.calm(); T.wait(3); local e = HI.list()[1]; assert(e.hidden == 6 and next(e.casts) == nil and math.abs(e.busy - 15) < 0.01 and e.stopped.n == 0, e.hidden .. ' ' .. e.busy .. ' ' .. e.stopped.n)
  assert(T.start()); T.pump(); local v = HI.view(e); assert(T.has(v.notes, 'The game hid'), 'no note'); assert(not T.has(v.costs, 'down') and not T.has(v.costs, 'No Bane'))
  T.pull(MOCK.secret()); T.bar('shadowBolt', 2.5); T.over(1); T.calm(); T.wait(70); assert(HI.list()[1].name == 'Boss')`);
step('death', `T.clear(); T.pull(); for i = 1, 4 do T.bar('shadowBolt', 2.5) end; MOCK.dead = true; MOCK.fire('PLAYER_DEAD'); T.wait(3); MOCK.fire('PLAYER_ALIVE'); T.wait(7); T.over(1); T.meter('Ragnaros', 20, 6000); T.calm(); T.wait(3)
  local e = HI.list()[1]; assert(math.abs(e.dead - 10) < 0.01, 'dead ' .. e.dead); assert(e.snap and T.has(e.notes, 'last read'), 'the character as last read')
  assert(T.start()); T.pump(); local v = HI.view(e); assert(T.has(v.costs, 'Dead') and not T.has(v.costs, 'Time not casting') and T.fact(v, 'Dead'), 'costs')
  MOCK.dead = nil; T.pull(); T.bar('shadowBolt', 2.5); MOCK.fire('PLAYER_DEAD'); T.wait(5); MOCK.fire('PLAYER_UNGHOST'); T.bar('shadowBolt', 2.5); T.over(1); T.meter('Ragnaros', 10, 600); T.calm(); T.wait(3); assert(math.abs(HI.list()[1].dead - 5) < 0.01)`);
step('a new pull while the last kill waits: nothing is lost, nothing is worked out in combat', `T.clear(); MOCK.meter.hidden = true; T.pull('Magmadar'); T.bar('shadowBolt', 2.5); T.over(1); T.meter('Magmadar', 2.5, 900); T.calm(); T.wait(4); T.pull('Gehennas')
  T.bar('shadowBolt', 2.5); local g, n = WL.gearFromSheet, 0; WL.gearFromSheet = function(...) n = n + 1; return g(...) end; T.wait(120); T.over(1); T.wait(120); assert(#HI.list() == 0 and n == 0, 'in combat: ' .. #HI.list() .. ' kept, worked out ' .. n); WL.gearFromSheet = g
  T.calm(); T.wait(8); MOCK.combat = true; T.wait(90); MOCK.meter.hidden = nil; MOCK.combat = false; T.meter('Gehennas', 122.5, 950); T.wait(3)
  assert(T.names() == 'Gehennas,Magmadar' and HI.list()[1].total == 950 and HI.list()[2].total == 900, T.names())
  T.pull('Shazzrah'); T.bar('shadowBolt', 2.5); T.over(1); T.calm(); MOCK.fire('PLAYER_LOGOUT'); assert(HI.list()[1].name == 'Shazzrah' and HI.list()[1].dps == nil, 'a reload while it waits')`);
step('two encounters at once are never mixed', `T.clear(); T.pull('A'); for i = 1, 8 do T.bar('shadowBolt', 2.5, nil, 'A') end; MOCK.fire('ENCOUNTER_START', 664, 'B', 9, 40); T.bar('shadowBolt', 2.5, nil, 'B'); MOCK.fire('ENCOUNTER_END', 663, 'A', 9, 40, 1); T.bar('shadowBolt', 2.5, nil, 'B'); MOCK.fire('ENCOUNTER_END', 664, 'B', 9, 40, 0); T.meter('A', 22.5, 9000); T.calm(); T.wait(5)
  local e = HI.list()[1]; assert(#HI.list() == 1 and e.name == 'A' and math.abs(e.seconds - 22.5) < 0.01 and e.casts.shadowBolt == 9, e.name .. ' ' .. e.seconds)
  MOCK.fire('ENCOUNTER_END', 999, 'C', 9, 40, 1); T.wait(5); assert(#HI.list() == 1, 'the end of one that never started')`);
step('no character: kept, never simmed, said', `T.clear(); local keep = WL.char; WL.char = nil; MOCK.class = 'MAGE'; T.kill('Ragnaros', 4, 4000); MOCK.class = nil; WL.char = keep; local e = HI.list()[1]
  assert(e and e.snap == nil and HI.pending() == 0); local ok, why = T.start(); assert(ok == false and why); local v = HI.view(e); assert(v.costNote:find('Read your character first', 1, true) and not T.has(v.notes, 'Read your character first'), 'said once')
  T.clear(); keep = WL.char; WL.char = nil; T.kill('Ragnaros', 4, 4000); assert(HI.list()[1].snap and WL.char == nil, 'read for the kill, the window\\'s character untouched'); WL.char = keep`);
step('consumables that are on you are not added again (also as last read); a weapon oil against one kind of boss stays', `T.clear(); WL.cfg.consumables.flaskSupremePower.on = true; WL.cfg.consumables.greaterArcaneElixir.on = true
  MOCK.itemSpells = { [13512] = { 'Supreme Power', 17628 }, [13454] = { 'Greater Arcane Elixir', 17539 } }; table.insert(MOCK.auras, { name = 'Supreme Power', spellId = 17628 })
  local w = C_Item.GetWeaponEnchantInfo; C_Item.GetWeaponEnchantInfo = function() return true, 1000, 0, 2685 end
  T.kill('Ragnaros', 8, 9000); local e = HI.list()[1]; local function on(e) local c = {}; for _, k in ipairs(e.snap.ch.cons) do c[k] = true end; return c end
  assert(on(e).flaskSupremePower and not on(e).greaterArcaneElixir and not on(e).blessedWizardOil, 'on you: ' .. table.concat(e.snap.ch.cons, ',')); T.wait(35); assert(on(e).flaskSupremePower and not e.waiting, 'after the calm reading')
  -- what it is simmed with; a kill of the version before (its list beside the character, nothing taken off) the same
  local function played(e) local cs, got = WL.computeStats, nil; WL.computeStats = function(b, r, cfg) got = cfg.consumables; return cs(b, r, cfg) end; local ok, err = pcall(HI.view, e); WL.computeStats = cs; assert(ok, err); return got end
  local e1 = WL.copy(e); local p = played(e1); assert(not p.flaskSupremePower.on and p.greaterArcaneElixir.on, 'simmed with')
  local e2 = WL.copy(e); e2.snap.cons, e2.snap.ch.cons, e2.snap.ch.state.consumables = e2.snap.ch.cons, nil, nil; p = played(e2); assert(not p.flaskSupremePower.on and p.greaterArcaneElixir.on, 'a kill of the version before')
  WL.cfg.consumables.flaskSupremePower.on = false; p = played(WL.copy(e)); assert(p.greaterArcaneElixir.on, 'the settings of the kill, not those of now'); WL.cfg.consumables.flaskSupremePower.on = true
  MOCK.itemSpells[250337] = { 'Elixir of the Owl', 993 }; table.insert(MOCK.auras, { name = 'Elixir of the Owl', spellId = 993 }); T.kill('Garr', 8, 9000); table.remove(MOCK.auras); local g = HI.list()[1]
  assert(on(g).elixirOwl and g.snap.ch.state.consumables.elixirOwl and not g.snap.ch.state.consumables.flaskSupremePower and played(WL.copy(g)).elixirOwl.on, 'the Owl is added by the sim')
  C_Item.GetWeaponEnchantInfo = w; WL.doReadCharacter(); MOCK.dead = true; T.kill('Ragnaros', 8, 9000); MOCK.dead = nil; assert(on(HI.list()[1]).flaskSupremePower and not HI.list()[1].waiting, 'as last read')
  table.remove(MOCK.auras); WL.cfg.consumables.flaskSupremePower.on = false; WL.cfg.consumables.greaterArcaneElixir.on = false; MOCK.itemSpells = nil; WL.doReadCharacter()`);
step("Headmaster's Charge at the end of the kill: the buff's Intellect counts once; a kill saved without the mark as before", `T.clear(); local keepE, keepA, keepI = MOCK.equipped[16], MOCK.auras, MOCK.items[13937]
  MOCK.items[13937] = { name = "Headmaster's Charge", loc = 'INVTYPE_2HWEAPON', class = 2, sub = 10, api = {}, lines = { "Headmaster's Charge" } }
  MOCK.equipped[16] = 13937; MOCK.auras = WL.copy(keepA); table.insert(MOCK.auras, { name = "Headmaster's Charge", spellId = 18264 })
  T.kill('Ragnaros', 8, 9000); local e = HI.list()[1]; T.wait(35); assert(e.snap.ch.state.prepull == true and e.snap.ch.worn.mainHand == 13937, 'kept with the kill')
  local function int(e) local cs, got = WL.computeStats, nil; WL.computeStats = function(b, r, cfg) local s = cs(b, r, cfg); if cfg.gearBuilder and cfg.gearBuilder.slots.finger1 then got = cfg.gear.int end; return s end; local ok, err = pcall(HI.view, e); WL.computeStats = cs; assert(ok, err); return got end
  local on = int(WL.copy(e)); local o = WL.copy(e); o.snap.ch.state.prepull = nil; local old = int(o); local x = WL.copy(e); x.snap.ch.state.prepull = 'x'; local y = WL.copy(e); y.snap.ch.worn = 5
  assert(on and old and math.abs(old - on - 20) < 0.01 and int(x) == old, 'gear Intellect ' .. tostring(on) .. ' ' .. tostring(old)); assert(pcall(HI.view, y), 'rubbish worn')
  MOCK.equipped[16], MOCK.auras, MOCK.items[13937] = keepE, keepA, keepI; WL.doReadCharacter()`);
step('sim v238: the spell ranks you knew go with the kill, and the sim of it casts no higher one; a kill kept before: the highest', `T.clear()
  local cr = WL.highestRank('corruption', WL.cfg).rank
  MOCK.knownSpells = {}; for k, l in pairs(WL.SPELL_RANKS) do for _, r in ipairs(l) do if k ~= 'corruption' or r.rank < cr then MOCK.knownSpells[r.id] = true end end end
  T.kill('Ragnaros', 8, 9000); local e = HI.list()[1]; T.wait(35)
  assert(e.snap and e.snap.ch.spellRanks and e.snap.ch.spellRanks.corruption == cr - 1, 'kept: ' .. WL.jsonEncode(e.snap and e.snap.ch.spellRanks or {}))
  local function built(e) local cs, got = WL.computeStats, nil; WL.computeStats = function(b, r, cfg) if b.key == 'character' then got = got or b end; return cs(b, r, cfg) end; local ok, err = pcall(HI.view, e); WL.computeStats = cs; assert(ok, err); return got end
  local b = built(WL.copy(e)); assert(b and b.ranks and b.ranks.corruption == cr - 1, 'simmed at the known rank: ' .. WL.jsonEncode(b and b.ranks or {}))
  local o = WL.copy(e); o.snap.ch.spellRanks = nil; b = built(o); assert(b and b.ranks == nil, 'a kill kept before: the highest')
  MOCK.knownSpells = nil; WL.doReadCharacter()
  return 'Corruption Rank ' .. (cr - 1) .. ' (not ' .. cr .. ')'`);
step('your character without the procs of the fight, then the sim: not before, again after a new pull, five minutes at most, after a reload the first reading', `T.clear(); local sp, h = GetSpellBonusDamage, UnitSpellHaste
  local function proc(on) GetSpellBonusDamage = on and function(s) return sp(s) + 170 end or sp; UnitSpellHaste = on and function() return h() + 10 end or h end
  local function sheet(e) return e.snap.ch.sheet.sp .. '/' .. e.snap.ch.sheet.haste end
  local clean, high = sp(2) .. '/' .. h(), (sp(2) + 170) .. '/' .. (h() + 10)
  proc(true); T.kill('Ragnaros', 8, 9000); local e = HI.list()[1]; assert(sheet(e) == high and e.waiting and HI.pending() == 0, 'the first reading ' .. sheet(e)); local ok, why = HI.start(); assert(ok == false and why, 'simmed with procs')
  assert(HI.view(e).costNote:find('read once more', 1, true)); proc(false); T.wait(20); assert(e.waiting, 'too early'); T.wait(12); assert(not e.waiting and sheet(e) == clean and HI.pending() == 1, 'the calm reading ' .. sheet(e))
  proc(true); UnitSpellHaste = h; GetSpellBonusDamage = function(s) return sp(s) - 50 end; T.kill('Ragnaros', 8, 9000); e = HI.list()[1]; proc(false); T.wait(35); assert(sheet(e) == clean, 'higher afterwards (a debuff) counts too')
  proc(true); T.kill('Ragnaros', 8, 9000); e = HI.list()[1]; proc(false); T.wait(20); MOCK.combat = true; MOCK.fire('PLAYER_REGEN_DISABLED'); T.wait(2); T.calm(); T.wait(25); assert(e.waiting, 'a pull starts the wait again'); T.wait(8); assert(not e.waiting and sheet(e) == clean)
  proc(true); T.kill('Ragnaros', 8, 9000); e = HI.list()[1]; MOCK.combat = true; T.wait(310); MOCK.combat = false; proc(false); assert(not e.waiting and sheet(e) == high and HI.pending() >= 1, 'after five minutes')
  proc(true); T.kill('Ragnaros', 8, 9000); e = HI.list()[1]; MOCK.equipped[11] = 1001; proc(false); T.wait(35); MOCK.equipped[11] = 1002; assert(not e.waiting and sheet(e) == high, 'other gear: the first reading')
  proc(true); T.kill('Ragnaros', 8, 9000); proc(false); WL.charStore(true).history = WL.copy(WL.charStore(true).history); e = HI.list()[1]; assert(not e.waiting and sheet(e) == high, 'after a reload')`);
step('a demon sacrificed during the fight', `T.clear(); local keepT, keepA = MOCK.talents, MOCK.auras; MOCK.auras = {}; MOCK.pet = '416'; T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; MOCK.pet = nil; table.insert(MOCK.auras, { name = 'Burning Shadow', spellId = 18789 }); T.over(1); T.meter('Ragnaros', 20, 9000); T.calm(); T.wait(3)
  local e = HI.list()[1]; assert(e.snap.ch.pet == nil and e.snap.ch.sacrifice == 'imp', tostring(e.snap.ch.pet)); T.wait(35); assert(e.snap.ch.pet == nil and e.snap.ch.sacrifice == 'imp')
  MOCK.auras = {}; MOCK.pet = '1863'; T.pull(); T.bar('shadowBolt', 2.5); MOCK.pet = nil; T.over(1); T.meter('Ragnaros', 2.5, 900); T.calm(); T.wait(3); assert(HI.list()[1].snap.ch.pet == 'succubus', 'it died: it fought with you'); MOCK.auras = keepA; T.wait(40)`);
step('the settings of that moment, whatever is changed later', `T.clear(); T.kill('Ragnaros', 24, 30000); local a = HI.list()[1]; T.kill('Ragnaros', 24, 30000); local b = HI.list()[1]
  assert(T.start()); T.pump(); local d = b.simDps; assert(math.abs(a.simDps - d) < 1e-9, 'the same twice: ' .. a.simDps .. ' ' .. d)
  a.sim, a.simDps = nil, nil
  for _, x in pairs(WL.cfg.buffs) do x.on = false end; WL.cfg.debuffs.coeOther.on = true; WL.cfg.fight.hitEvery = 2; WL.db.options.template = 'destro_incin_succ'; WL.char.sheet.sp = 1; WL.char.gear.sp = 1; WL.db.options.pet = 'succubus'
  assert(T.start()); T.pump(); assert(math.abs(a.simDps - d) < 1e-9, 'changed: ' .. a.simDps .. ' ' .. d)
  WL.cfg = WL.newConfig(); WL.db.options.template = nil; WL.db.options.pet = 'auto'; WL.doReadCharacter(); return string.format('%.1f DPS', d)`);
step('HI.start: not in combat, not while another sim runs, nothing to do; a stored sim is not redone', `T.clear(); T.kill('Ragnaros', 8, 9000); T.wait(35)
  MOCK.combat = true; local ok, why = HI.start(); MOCK.combat = false; assert(ok == false and why:find('combat'), tostring(why))
  assert(WL.simCharacter() ~= false); ok, why = HI.start(); assert(ok == false and why:find('running'), tostring(why)); WL.cancelJob()
  assert(HI.start() == true and WL.jobRunning()); T.pump(); assert(T.result and T.result.kind == 'history' and T.result.count == 1)
  local e = HI.list()[1]; local s = e.sim; ok, why = HI.start(); assert(ok == false and why and e.sim == s); assert(e.pct and e.better ~= nil)`);
step('Stop in the middle leaves the rest waiting', `T.clear(); for i = 1, 3 do T.kill('Boss ' .. i, 20, 20000) end; T.wait(35); assert(HI.pending() == 3); WL.db.options.speed = 'smooth'; assert(HI.start())
  local n = 0; while HI.pending() == 3 do MOCK.frame(); n = n + 1; assert(n < 100000) end; MOCK.frame(); WL.cancelJob(); WL.db.options.speed = 'auto'
  for _, e in ipairs(HI.list()) do assert(not e.noSim) end
  assert(HI.pending() == 2 and HI.list()[1].simDps and not HI.list()[3].simDps and T.err == 'Stopped.', HI.pending()); assert(HI.start()); T.pump(); assert(HI.pending() == 0)`);
step('a sim of the kills with a wait (the page\'s: in combat, the page not shown) rests and keeps its place; a sim you start takes over, the kills simmed so far stay', `T.clear(); for i = 1, 3 do T.kill('Boss ' .. i, 20, 20000) end; T.wait(35); assert(HI.pending() == 3); WL.db.options.speed = 'smooth'
  local hold = false; assert(HI.start(function() return hold or MOCK.combat == true end) == true and WL.jobRunning())
  local n = 0; while HI.pending() == 3 do MOCK.frame(); n = n + 1; assert(n < 100000) end; MOCK.frame()
  local d = (WL.jobProgress()); MOCK.combat = true; for i = 1, 100 do MOCK.frame() end
  assert(WL.jobPaused() and not WL.jobRunning() and (WL.jobProgress()) == d and HI.pending() == 2, 'fed in combat')
  T.calm(); MOCK.frame(); assert(WL.jobRunning() and (WL.jobProgress()) > d, 'not taken up after the fight')
  hold = true; MOCK.frame(); d = (WL.jobProgress()); for i = 1, 100 do MOCK.frame() end; assert((WL.jobProgress()) == d and HI.pending() == 2, 'fed while the page is not shown')
  T.result = nil; assert(WL.simCharacter() ~= false and WL.jobRunning(), 'your sim does not take over'); T.pump(); assert(T.result and T.result.kind ~= 'history', 'yours')
  WL.db.options.speed = 'auto'
  for _, e in ipairs(HI.list()) do assert(not e.noSim) end
  assert(HI.pending() == 2 and HI.list()[1].simDps and not HI.list()[2].simDps, 'kept: ' .. HI.pending()); hold = false; assert(HI.start(function() return hold end)); T.pump(); assert(HI.pending() == 0 and T.result.kind == 'history')`);
step('a sim that stops with an error: said on that kill, the others go on; the same error twice', `T.clear(); for i = 1, 3 do T.kill('Boss ' .. i, 8, 9000) end; T.wait(35); local was, n = WL.simulate, 0
  WL.simulate = function(...) n = n + 1; if n ~= 2 then coroutine.yield(); error('made up', 0) end; return was(...) end; T.result = nil; assert(HI.start()); T.pump(); WL.simulate = was
  local l = HI.list(); assert(HI.pending() == 0 and T.result and n == 4, 'reached ' .. n); assert(l[1].noSim and l[2].simDps and not l[2].noSim and l[3].noSim, 'which'); assert(HI.start() == false)
  assert(l[2].real.why and HI.view(l[2]).second:find('No second number', 1, true), 'the second sim of a kill stopped with an error')
  local v = HI.view(l[1]); assert(v.costNote:find('could not be simmed', 1, true) and not T.has(v.notes, 'could not be simmed') and v.costs == nil)`);
step('spells: other ranks, demons, melee, racial, a trinket, an unknown one', `T.clear(); MOCK.spellNames[99001] = 'Shadow Bolt'; MOCK.spellNames[99002] = 'Firebolt'; MOCK.spellNames[99003] = 'Strange Ray'; MOCK.spellNames[6603] = 'Auto Attack'; MOCK.spellNames[99004] = 'Claw'
  MOCK.itemSpells = { [10577] = { 'Mortar Shot', 13237 } }
  T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1)
  T.meter('Ragnaros', 20, 10000, { { T.id('shadowBolt'), 3000 }, { 99001, 1000 }, { T.id('corruption'), 2000 }, { 11763, 400, 'Zun' }, { 99002, 100, 'Zun' }, { 6603, 500, 'Zun' }, { 99004, 50, 'Zun' }, { 1260201, 300 }, { 13237, 450 }, { 99003, 200 }, { 99005, 2000 } }, 8000); T.calm(); T.wait(3)
  local e = HI.list()[1]; e.snap = WL.copy(e.snap); e.snap.ch.worn = { trinket1 = 10577, items = { [13] = 10577 } }; assert(T.start()); T.pump(); local v = HI.view(e)
  assert(T.row(v, 'shadowBolt').dmg == 4000, 'ranks'); assert(T.row(v, 'corruption').dmg == 2000); assert(T.row(v, 'pet:firebolt').dmg == 500, 'firebolt'); assert(T.row(v, 'pet:melee').dmg == 500, 'melee')
  assert(T.row(v, 'touchOfTheGrave').dmg == 300); assert(T.row(v, 'trinket:10577') and T.row(v, 'trinket:10577').dmg == 450 and T.row(v, 'trinket:10577').simDmg, 'trinket')
  local u = T.row(v, 'id:99003'); assert(u and u.dmg == 200 and u.name == 'Strange Ray' and u.simDmg == nil); local c; for _, r in ipairs(v.spells) do if r.name == 'Claw (Zun)' then c = r end end; assert(c and c.dmg == 50)
  assert(e.petDmg == 1050 and e.boss == 8000 and T.fact(v, 'Your damage on the boss'), e.petDmg); local sum = 0; for _, r in ipairs(v.spells) do sum = sum + (r.dmg or 0) end; assert(sum == 10000, 'sum ' .. sum)
  for i = 2, #v.spells do local a, b = v.spells[i - 1], v.spells[i]; assert((a.dmg or a.simDmg or 0) >= (b.dmg or b.simDmg or 0), 'order') end
  MOCK.itemSpells = nil`);
step('casts: pushback, a cast stopped, presses that failed, an instant with its echo, a clipped channel, off the global cooldown', `T.clear(); MOCK.offGcd = { [20572] = true, [99010] = true }
  T.pull(); local g = T.sent('shadowBolt'); T.ev('START', g, T.id('shadowBolt')); T.wait(1); T.ev('FAILED', 'Cast-x', T.id('shadowBolt')); T.ev('SUCCEEDED', 'Cast-y', 99010); T.wait(2.5); T.ev('SUCCEEDED', g, T.id('shadowBolt')); T.ev('STOP', g, T.id('shadowBolt'))
  T.bar('shadowBolt', 2.5, 1.2); T.ev('INTERRUPTED', 'late', T.id('shadowBolt'))
  local t = T.sent('lifeTap'); T.ev('SUCCEEDED', t, T.id('lifeTap')); T.ev('SUCCEEDED', 'echo', T.id('lifeTap')); T.wait(1.5)
  T.ev('SUCCEEDED', T.sent(20572), 20572)
  T.ev('CHANNEL_START', nil, T.id('wrack')); T.ev('SUCCEEDED', T.sent('wrack'), T.id('wrack')); T.wait(2); T.ev('CHANNEL_STOP', nil, T.id('wrack')); T.ev('CHANNEL_START', nil, T.id('wrack')); T.ev('SUCCEEDED', T.sent('wrack'), T.id('wrack')); T.wait(3); T.ev('CHANNEL_STOP', nil, T.id('wrack'))
  T.wait(5); T.now('corruption'); T.wait(3); T.over(1); T.meter('Ragnaros', 21, 4000); T.calm(); T.wait(3); local e = HI.list()[1]
  assert(e.casts['id:99010'] == nil or e.casts['id:99010'] <= 1); assert(e.casts.shadowBolt == 1 and e.casts.lifeTap == 1 and e.casts.wrack == 2 and e.casts.corruption == 1, 'casts ' .. tostring(e.casts.shadowBolt) .. ' ' .. tostring(e.casts.lifeTap) .. ' ' .. tostring(e.casts.wrack))
  assert(e.stopped.n == 1 and math.abs(e.stopped.s - 1.2) < 0.01, 'stopped ' .. e.stopped.n .. ' ' .. e.stopped.s)
  local gcd = 1.5 / 1.02; assert(math.abs(e.busy - (3.5 + 1.2 + gcd + 5 + gcd)) < 0.06, 'busy ' .. e.busy); assert(math.abs(e.up.corruption - 4.5) < 0.01, 'up ' .. e.up.corruption); MOCK.offGcd = nil`);
step('casts on adds do not count for the DoTs on the boss', `T.clear(); MOCK.units = { boss1 = { name = 'Ragnaros', class = 'worldboss' } }; MOCK.units.target = MOCK.units.boss1
  T.pull(); T.now('corruption', 'Ragnaros'); for i = 1, 4 do T.bar('shadowBolt', 2.5) end; MOCK.units.target = { name = 'Son of Flame', class = 'elite' }; T.now('corruption', 'Son of Flame'); T.wait(20); T.over(1); T.meter('Ragnaros', 33, 4000); T.calm(); T.wait(3)
  local e = HI.list()[1]; assert(math.abs(e.up.corruption - WL.SPELLS.corruption.duration) < 0.1 and e.cut.corruption == nil and e.offBoss == 1, 'up ' .. e.up.corruption .. ' off ' .. e.offBoss); MOCK.units = {}`);

step('several bosses: their DoTs are not judged', `T.clear(); MOCK.units = { boss1 = { name = 'Thane', class = 'worldboss' }, boss2 = { name = 'Mograine', class = 'worldboss' } }; T.pull('The Four Horsemen')
  for i = 1, 4 do MOCK.units.target = MOCK.units.boss1; T.now('corruption', 'Thane'); T.bar('shadowBolt', 2.5, nil, 'Thane'); MOCK.units.target = MOCK.units.boss2; T.now('corruption', 'Mograine'); for j = 1, 3 do T.bar('shadowBolt', 2.5, nil, 'Mograine') end; T.wait(4) end
  T.over(1); T.meter('The Four Horsemen', 68, 15000); T.calm(); MOCK.units = {}; local e = HI.list()[1]; assert(T.start()); T.pump(); e = HI.list()[1]; local v = HI.view(e)
  assert(e.bosses == 2 and T.has(v.notes, '2 different bosses'), tostring(e.bosses)); assert(#v.costs > 0 and T.has(v.costs, 'Time not casting')); for _, w in ipairs({ 'down', 'No Bane', 'too early' }) do assert(not T.has(v.costs, w), w) end; for _, f in ipairs(v.facts) do assert(not (f.label:find('on the boss') and f.behind), f.label) end`);
step('a meter that counted a longer fight: the boss alone or no DPS, no costs, no differences', `T.clear(); T.pull('R'); for i = 1, 24 do T.bar('shadowBolt', 2.5, nil, 'R') end; T.over(1, 'R'); T.wait(60); T.meter('R', 120, 60000, nil, 24000); T.calm(); assert(T.start()); T.pump(); local e = HI.list()[1]; local v = HI.view(e)
  assert(math.abs(e.dps - 400) < 0.1 and math.abs(v.pct - 100 * 400 / v.simDps) < 1, 'dps ' .. tostring(e.dps)); assert(v.costs == nil and v.costNote and T.has(v.notes, 'on the boss alone') and not T.has(v.notes, 'hits on adds')); for _, r in ipairs(v.spells) do assert(r.diff == nil and not r.behind) end; assert(T.row(v, 'shadowBolt').dmg == 60000)
  T.pull('R'); T.bar('shadowBolt', 2.5, nil, 'R'); T.wait(30); T.over(1, 'R'); T.meter('R', 120, 60000); T.calm(); assert(T.start()); T.pump(); e = HI.list()[1]; v = HI.view(e); assert(e.dps == nil and e.pct == nil and e.total == 60000 and v.costs == nil and v.dps == nil and T.has(v.notes, 'not known'))`);
step('no Curse of the Elements at all is only a note', `T.clear(); WL.cfg = WL.newConfig(); T.pull('R'); for i = 1, 24 do T.bar('shadowBolt', 2.5, nil, 'R') end; T.over(1, 'R'); T.meter('R', 60, 40000); T.calm(); assert(T.start()); T.pump(); local v = HI.view(HI.list()[1]); assert(not T.has(v.costs, 'Curse') and not T.fact(v, 'Curse of the Elements on the boss').behind and T.has(v.notes, 'fine if another Warlock'))
  T.pull('R'); T.now('curseOfElements', 'R'); for i = 1, 24 do T.bar('shadowBolt', 2.5, nil, 'R') end; T.over(1, 'R'); T.meter('R', 61.5, 40000); T.calm(); assert(T.start()); T.pump(); v = HI.view(HI.list()[1]); assert(not T.has(v.notes, 'fine if another Warlock'))`);
step('before the pull: trash in front of the boss is not the boss', `T.clear(); MOCK.combat = true; T.now('corruption', 'Firelord'); T.now('baneOfAgony', 'Firelord'); T.pull(); T.bar('shadowBolt', 2.5); T.wait(20); T.over(1); T.meter('Ragnaros', 22.5, 6000); T.calm(); T.wait(3); local e = HI.list()[1]; assert(not e.up.corruption and not e.up.baneOfAgony and not e.casts.corruption, 'trash counted')
  T.now('corruption', 'Ragnaros'); T.pull(); T.bar('shadowBolt', 2.5); T.wait(20); T.over(1); T.meter('Ragnaros', 22.5, 6000); T.calm(); T.wait(3); e = HI.list()[1]; assert(e.casts.corruption == 1 and e.up.corruption > 10, 'the opener counts')`);
step('a cast ends the time you were dead; a proc is no cast', `T.clear(); T.pull(); for i = 1, 4 do T.bar('shadowBolt', 2.5) end; MOCK.dead = true; MOCK.fire('PLAYER_DEAD'); T.wait(3); MOCK.fire('PLAYER_ALIVE'); MOCK.dead = nil; for i = 1, 20 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 63, 6000); T.calm(); T.wait(3); local e = HI.list()[1]; assert(math.abs(e.dead - 3) < 0.05 and math.abs(e.busy - 60) < 0.1, 'dead ' .. e.dead)
  local g = GetSpellBaseCooldown; GetSpellBaseCooldown = function() end; T.pull(); T.bar('shadowBolt', 2.5); for i = 1, 5 do T.wait(4); T.ev('SUCCEEDED', 'p' .. i, 99777) end; T.bar(99778, 2); T.wait(4); T.over(1); T.meter('Ragnaros', 28.5, 6000); T.calm(); T.wait(3); GetSpellBaseCooldown = g; e = HI.list()[1]; assert(math.abs(e.busy - 4.5) < 0.05, 'busy ' .. e.busy)`);
step('a simmed kill whose character cannot be read any more', `T.clear(); T.kill('A', 8, 9000); assert(T.start()); T.pump(); local e = HI.list()[1]; e.snap = nil; local v = HI.view(e); assert(v.costs == nil and v.costNote:find('cannot be read any more', 1, true) and v.simDps)`);

// the sim's own fights played again as casts: a perfect imitation has nothing to answer for
host.run(`
function T.perfect(key, i, T0)
  local b = WL.BUILD_BY_KEY[key]
  MOCK.talents = {}; for k, v in pairs(b.talents) do MOCK.talents[k] = v end
  MOCK.pet = b.pet and ({ imp = '416', succubus = '1863', felhunter = '417', voidwalker = '1860' })[b.pet] or nil
  for j = #MOCK.auras, 1, -1 do if MOCK.auras[j].spellId == 18791 or MOCK.auras[j].spellId == 18789 then table.remove(MOCK.auras, j) end end
  if b.sacrifice then table.insert(MOCK.auras, { name = 'Sacrifice', spellId = b.sacrifice == 'imp' and 18789 or 18791 }) end
  WL.cfg = WL.newConfig()
  WL.doReadCharacter()
  WL.db.options.template = key
  local build, cfg, race = WL.characterBuildNow(), WL.characterConfig(), WL.raceKey()
  cfg.fight.durationVarPct = 0; cfg.fight.durationVarSec = 0; cfg.fight.duration = T0
  local ev, casts, chan = {}, {}, nil
  local function add(t, ...) ev[#ev + 1] = { t = t, n = #ev, ... } end
  local K = { up = {}, busy = 0, fights = 0, endMana = 0 }
  K.see = function(t, S, rows)
    if chan and S.channel ~= chan.c then add(math.min(S.t, chan.c.finish), 'CHANNEL_STOP', nil, chan.k); chan = nil end
    for k, r in pairs(rows) do
      local c = r.casts
      if c > (casts[k] or 0) and (WL.SPELLS[k]) then
        if S.channel and S.channel.key == k then add(S.t, 'CHANNEL_START', nil, k); add(S.t, 'SUCCEEDED', 'g' .. #ev, k); chan = { c = S.channel, k = k }
        elseif S.cast and S.cast.key == k and S.cast.finish > S.t then local g = 'g' .. #ev; add(S.t, 'START', g, k); add(S.cast.finish, 'SUCCEEDED', g, k); add(S.cast.finish, 'STOP', g, k)
        elseif k ~= 'baneOfHavoc' then add(S.t, 'SUCCEEDED', 'g' .. #ev, k) end
      end
      casts[k] = c
    end
  end
  local seed, dur = WL.fightParams(cfg, i)
  local r = WL.simulateOnce(build, race, cfg, { seed = seed, duration = dur, track = K })
  local plain = WL.simulateOnce(build, race, cfg, { seed = seed, duration = dur })
  assert(plain.total == r.total and plain.endMana == r.endMana and plain.idle == r.idle and plain.lifeTaps == r.lifeTaps, 'watching changes the fight')
  table.sort(ev, function(x, y) if x.t ~= y.t then return x.t < y.t end; return x.n < y.n end)
  local t0 = MOCK.time + 100
  MOCK.time = t0
  T.pull('Ragnaros')
  for _, x in ipairs(ev) do if x.t <= dur then MOCK.time = t0 + x.t; T.ev(x[1], x[2], T.id(x[3])) end end
  MOCK.time = t0 + dur; if chan then T.ev('CHANNEL_STOP', nil, T.id(chan.k)) end   -- the fight ends in the middle of a channel
  MOCK.mana = r.endMana; T.over(1); MOCK.mana = nil
  local spells = {}
  for k, x in pairs(r.bySpell) do if x.dmg > 0 then
    if k == 'pet:melee' then spells[#spells + 1] = { 6603, x.dmg, 'Demon' } elseif k:sub(1, 4) == 'pet:' then local id = 99099; for _, p in pairs(WL.DEFAULT_CONFIG.pets) do if p.spell and 'pet:' .. p.spell.key == k then id = p.spell.id end end; spells[#spells + 1] = { id, x.dmg, 'Demon' }
    else spells[#spells + 1] = { k == 'touchOfTheGrave' and 1260201 or T.id(k), x.dmg } end
  end end
  T.meter('Ragnaros', dur, r.total, spells); T.calm(); T.wait(3)
  WL.db.options.template = nil
  local e = HI.list()[1]; assert(e, 'not kept: ' .. tostring(HI.lastError)); assert(math.abs(e.busy - K.busy) < 1, key .. ' busy ' .. e.busy .. ' sim ' .. K.busy)
  assert(T.start()); T.pump()
  return e, r, HI.view(e), K
end
`);
step('a perfect imitation of fights of the sim costs next to nothing (one fight of every ready build; watching a fight does not change it)', `T.clear(); MOCK.spellNames[99099] = 'Demonic Brand'; WL.db.options.fights = 60; local out = {}
  for _, b in ipairs(WL.BUILDS) do
    WL.charStore(true).history = nil
    local e, r, v = T.perfect(b.key, 3, 150)
    local sum, what = 0, {}; for _, c in ipairs(v.costs) do sum = sum + c.dps; what[#what + 1] = c.what .. ' ' .. c.dps .. ' (' .. c.detail .. ')' end
    if #v.costs == 0 then assert(v.costNote:find('^What is left is luck')) end
    out[#out + 1] = string.format('%s %.1f%%', b.key, 100 * sum / v.dps)
    assert(sum <= 0.02 * v.dps, b.key .. ': ' .. table.concat(what, '; '))
    assert(math.abs(e.total - r.total) < 1e-6 * r.total and v.pct > 80 and v.pct < 125, b.key .. ' ' .. tostring(v.pct))
    for _, x in ipairs(v.facts) do assert(x.label ~= 'Not casting' or not x.behind, 'behind: ' .. x.you .. ' ' .. tostring(x.sim)) end
  end
  return table.concat(out, ', ')`);
step('a bad fight: the right mistakes by name', `T.clear(); MOCK.talents = {}; for k, v in pairs(WL.BUILD_BY_KEY.wrack_ds.talents) do MOCK.talents[k] = v end; MOCK.pet = nil; WL.cfg = WL.newConfig(); WL.doReadCharacter()
  T.pull(); T.now('baneOfAgony'); T.now('corruption'); T.now('corruption'); T.bar('shadowBolt', 2.5); T.bar('shadowBolt', 2.5); T.now('corruption')
  T.wait(20); T.bar('shadowBolt', 2.5, 2.2); T.bar('shadowBolt', 2.5, 2.2); for i = 1, 20 do T.bar('shadowBolt', 2.5) end; for i = 1, 12 do T.now('lifeTap') end
  MOCK.mana = 6000; T.over(1); T.meter('Ragnaros', 110, 50000); T.calm(); T.wait(3); local e = HI.list()[1]; assert(T.start()); T.pump(); local v = HI.view(e); local names = {}
  for i, c in ipairs(v.costs) do names[i] = c.what .. ' ' .. c.dps; assert(i == 1 or v.costs[i - 1].dps >= c.dps, 'order'); assert(type(c.detail) == 'string') end
  local all = table.concat(names, '; ') .. string.format(' (sim %.0f, you %.0f)', v.simDps, v.dps); assert(#v.costs <= 6); local sum = 0; for _, c in ipairs(v.costs) do sum = sum + c.dps end; assert(sum <= v.simDps - v.dps + 0.5, 'more than you are behind: ' .. sum .. ' of ' .. (v.simDps - v.dps))
  for _, w in ipairs({ 'Time not casting', 'Casts you stopped', 'No Bane on the boss', 'Corruption down', 'Life Taps you did not need' }) do assert(T.has(v.costs, w), 'missing: ' .. w .. ' in ' .. all) end
  assert(e.cut.corruption and e.cut.corruption.n == 1, 'cut off: one, not the one that followed at once ' .. tostring(e.cut.corruption and e.cut.corruption.n)); assert(T.fact(v, 'Not casting').behind and T.fact(v, 'Bane on the boss').behind); MOCK.mana = nil; return all`);
step('a good half and an idle half: the costs fit the gap', `T.clear(); local over, meter = T.over, T.meter; T.over = function(k) T.wait(100); over(k) end; T.meter = function(n, s, ...) meter(n, s + 100, ...) end
  local ok, e, r, v = pcall(T.perfect, 'wrack_ds', 3, 100); T.over, T.meter = over, meter; assert(ok, e); local sum = 0; for _, c in ipairs(v.costs) do sum = sum + c.dps end; assert(T.has(v.costs, 'Time not casting') and sum > 0 and sum <= v.simDps - v.dps + 0.5, sum); return string.format('%.0f of %.0f', sum, v.simDps - v.dps)`);
step('very short and very long', `T.clear(); T.kill('Short', 2, 3000); assert(T.start()); T.pump(); local v = HI.view(HI.list()[1]); assert(v.costs == nil and v.costNote:find('Too short'))
  WL.db.options.fights = 10; T.pull('Long'); T.bar('shadowBolt', 2.5); MOCK.time = MOCK.time + 2400; T.over(1); T.meter('Long', 2402, 900000); T.calm(); T.wait(3); assert(T.start()); T.pump(); v = HI.view(HI.list()[1])
  assert(HI.list()[1].sim.dur == 1800 and T.has(v.notes, 'very long') and T.row(v, 'corruption').simDmg > 0)`);
step('a kill is simmed at its own length: no length variation, whether Raid setup has it in seconds (the default) or in %', `T.clear(); WL.cfg = WL.newConfig(); WL.db.options.fights = 10
  assert(WL.cfg.fight.durationVarMode == 'sec' and WL.cfg.fight.durationVarSec == 5, 'the default: 5 s')
  local got, sim = {}, WL.simulate
  WL.simulate = function(b, r, cfg, opt) got[#got + 1] = WL.copy(cfg); return sim(b, r, cfg, opt) end
  local ok, err = pcall(function()
    for _, m in ipairs({ { 'sec', 5, 10 }, { 'pct', 7, 20 }, { 'sec', 30, 0 } }) do
      T.clear(); WL.cfg.fight.durationVarMode, WL.cfg.fight.durationVarSec, WL.cfg.fight.durationVarPct = m[1], m[2], m[3]
      T.kill('Ragnaros', 12, 40000); assert(T.start()); T.pump()
    end
  end)
  WL.simulate = sim; WL.cfg = WL.newConfig(); assert(ok, err); assert(#got == 6, 'sims: ' .. #got)   -- two for each kill
  for _, c in ipairs(got) do for i = 0, 9 do
    local _, d = WL.fightParams(c, i); assert(math.abs(d - c.fight.duration) < 1e-9, c.fight.durationVarMode .. ': fight ' .. i .. ' lasts ' .. d .. ' instead of ' .. c.fight.duration)
  end end
  return string.format('%s s every fight', got[1].fight.duration)`);
step('a DoT on an add by mouseover or focus is not on the boss; other bosses, a friend and an unknown one', `T.clear(); local real = UnitName
  UnitName = function(u) if (u == 'mouseover' or u == 'focus') and not MOCK.units[u] then return nil end return real(u) end
  local ok, err = pcall(function()
    -- the encounter has another name than the boss; the add is only under the mouse
    MOCK.units = { target = { name = 'Vek lor', class = 'worldboss' }, mouseover = { name = 'Qiraji Scorpion', class = 'elite' } }
    T.pull('Twin Emperors'); T.bar('shadowBolt', 2.5, nil, 'Vek lor'); T.now('corruption', 'Qiraji Scorpion'); T.now('siphonLife', 'Vek lor')
    MOCK.units.mouseover = nil; MOCK.units.focus = { name = 'Qiraji Scarab', class = 'elite' }; T.now('baneOfAgony', 'Qiraji Scarab')
    MOCK.units.focus = { name = 'Vek nilash', class = 'worldboss' }; T.now('immolate', 'Vek nilash'); MOCK.units.focus = nil; T.bar('shadowBolt', 2.5, nil, 'Vek nilash')
    MOCK.units.Healer = { name = 'Healer' }; T.now(99123, 'Healer')
    for i = 1, 3 do T.bar('shadowBolt', 2.5, nil, 'Vek lor') end
    T.over(1, 'Twin Emperors'); T.meter('Twin Emperors', 20, 9000); T.calm(); T.wait(3)
    local e = HI.list()[1]; assert(e.up.corruption == nil and e.up.baneOfAgony == nil, 'a DoT on an add counts as the boss: ' .. tostring(e.up.corruption) .. ' ' .. tostring(e.up.baneOfAgony))
    assert((e.up.siphonLife or 0) > 5 and (e.up.immolate or 0) > 5 and e.offBoss == 2 and e.bosses == 2, 'off ' .. e.offBoss .. ' bosses ' .. e.bosses)
    -- no boss known yet: as before, it counts
    T.clear(); MOCK.units = {}; T.pull('Twin Emperors'); T.now('corruption', 'Somebody'); T.wait(5); T.over(1, 'Twin Emperors'); T.meter('Twin Emperors', 6, 900); T.calm(); T.wait(3)
    e = HI.list()[1]; assert(e.up.corruption and e.offBoss == 0, 'not known')
  end)
  UnitName = real; MOCK.units = {}; assert(ok, err)`);
step('your character is only read again where the boss died', `T.clear(); local keepA, keepG, sp, now = MOCK.auras, GetInstanceInfo, GetSpellBonusDamage, 0
  GetSpellBonusDamage = function(...) return sp(...) + now end
  local function sheet() return HI.list()[1].snap.ch.sheet.sp end
  local ok, err = pcall(function()
    local at = 409; GetInstanceInfo = function() return 'Raid', MOCK.zoneType or 'raid', 9, '40', 40, 0, false, at end
    local function go(from, id, to, id2) T.clear(); MOCK.zoneType, at, now = from, id, 0; T.kill('Ragnaros', 8, 9000); local first = sheet(); now = 50; MOCK.zoneType, at = to, id2; T.wait(35)
      assert(not HI.list()[1].waiting and HI.pending() == 1, 'still waiting'); return sheet() - first end
    assert(go('raid', 409, 'raid', 409) == 50, 'the same raid'); assert(go('raid', 409, 'none', 1) == 0, 'left the raid'); assert(go('raid', 409, 'raid', 469) == 0, 'another raid')
    assert(go('raid', 409, 'party', 33) == 0, 'a dungeon'); assert(go('none', 0, 'none', 1) == 50, 'a world boss'); assert(go('none', 0, 'raid', 409) == 0, 'from a world boss into a raid')
  end)
  GetInstanceInfo, GetSpellBonusDamage, MOCK.zoneType = keepG, sp, nil; assert(ok, err)`);
step('the second number: only what was really on you', `T.clear(); WL.cfg = WL.newConfig(); local keepA, sim, got = MOCK.auras, WL.simulate, {}
  WL.simulate = function(b, r, cfg, opt) got[#got + 1] = cfg; return sim(b, r, cfg, opt) end
  local C, B = WL.cfg.consumables, WL.cfg.buffs
  for _, c in pairs(C) do c.on = false end; for _, b in pairs(B) do b.on = false end
  C.flaskSupremePower.on, C.bakedSalmon.on, C.majorManaPotion.on, C.demonicRune.on, C.buildOil.on, C.worldBuff.on = true, true, true, true, true, true
  B.arcaneIntellect.on, B.fortitude.on, B.innervate.on = true, true, true
  MOCK.itemSpells = { [13512] = { 'Supreme Power', 17628 }, [13444] = { 'Restore Mana', 17531 }, [12662] = { 'Demonic Rune', 16666 } }
  MOCK.auras = { { name = 'Arcane Intellect', spellId = 10157 }, { name = 'Greater Blessing of Kings', spellId = 25898 }, { name = 'Well Fed', spellId = 24870 } }
  local cd = GetSpellBaseCooldown; GetSpellBaseCooldown = function(id) if id == 17531 or id == 16666 then return 120000, 0 end return cd and cd(id) end
  local function fight(set) T.pull(); T.bar('shadowBolt', 2.5); T.now(17531); for i = 1, 7 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 21.5, 9000); T.calm(); T.wait(3) end
  local ok, err = pcall(function()
    fight(); local e = HI.list()[1]; assert(e.had and not e.had.why, e.had and e.had.why or 'nothing noted')
    table.insert(MOCK.auras, { name = 'Power Word: Fortitude', spellId = 10938 })                 -- put on after the kill: not in the fight
    assert(T.start()); T.pump(); e = HI.list()[1]
    assert(#got == 2 and e.sim and e.real and e.real.dps, 'sims ' .. #got); local one, two = got[1], got[2]
    assert(one.buffs.fortitude.on and one.consumables.flaskSupremePower.on and one.consumables.demonicRune.on, 'the first number is no longer the whole Raid setup')
    assert(two.buffs.arcaneIntellect.on and two.buffs.blessingOfKings.on and not two.buffs.fortitude.on and two.buffs.innervate.on, 'raid buffs')
    local c = two.consumables; assert(not c.flaskSupremePower.on and not c.bakedSalmon.on and c.majorManaPotion.on and not c.demonicRune.on and c.buildOil.on == one.consumables.buildOil.on and not c.worldBuff.on, 'consumables')
    assert(two.fight.duration == one.fight.duration and WL.jsonEncode(two.gear) == WL.jsonEncode(one.gear) and WL.jsonEncode(two.debuffs) == WL.jsonEncode(one.debuffs), 'the rest differs')
    assert(math.abs(e.real.pct - 100 * e.dps / e.real.dps) < 1e-9 and math.abs(e.pct - 100 * e.dps / e.sim.dps) < 1e-9 and HI.pending() == 0)
    assert(table.concat(e.real.missing, ',') == 'Demonic / Dark Rune,Flask of Supreme Power,Power Word: Fortitude' and table.concat(e.real.extra, ',') == 'Blessing of Kings' and table.concat(e.real.open, ',') == 'Innervate',
      table.concat(e.real.missing, ',') .. ' | ' .. table.concat(e.real.extra, ',') .. ' | ' .. table.concat(e.real.open, ','))
    local v = HI.view(e); assert(v.second:find('with only the buffs you really had', 1, true) and v.secondPct == e.real.pct and T.has(v.notes, 'not on you or not used: Demonic / Dark Rune, Flask') and T.has(v.notes, 'cannot be seen and counts as ticked: Innervate') and T.has(v.notes, 'world buff'))
    -- saved and loaded again: the same; one saved before: no second number, and it is not simmed again
    local s = WL.charStore(true); s.history = WL.copy(s.history); e = HI.list()[1]; assert(e.real.pct and HI.pending() == 0 and HI.view(e).secondPct, 'after a reload')
    s.history = WL.copy(s.history); s.history[1].had, s.history[1].real = nil, nil; e = HI.list()[1]; assert(e.simDps and HI.pending() == 0 and HI.view(e).second == 'No second number (the reason is below)' and T.has(HI.view(e).notes, 'No second number: this kill was saved before'), 'an old kill')
    -- a cast the game hid: the rune may have been used, it counts as ticked
    T.clear(); T.pull(); T.ev('SUCCEEDED', 'x', MOCK.secret()); fight(); assert(T.start()); T.pump(); e = HI.list()[1]; assert(e.hidden > 0 and T.has(e.real.open, 'Demonic') and not T.has(e.real.missing, 'Demonic'), 'hidden casts')
    -- all of it on you: one number
    T.clear(); got = {}; B.fortitude.on, B.innervate.on, B.blessingOfKings.on, B.arcaneIntellect.on = true, false, true, true; C.demonicRune.on, C.flaskSupremePower.on, C.worldBuff.on = false, false, false
    fight(); assert(T.start()); T.pump(); e = HI.list()[1]; assert(#got == 1 and e.real.same and HI.view(e).second == 'Everything ticked in your Raid setup was on you.', 'the same: ' .. #got .. ' ' .. tostring(HI.view(e).second) .. WL.jsonEncode(e.real))
    -- not known: died, read too late, buffs hidden
    local function why() T.wait(40); assert(HI.start()); got = {}; T.pump(); e = HI.list()[1]; assert(#got == 1 and e.simDps and not e.real, 'simmed ' .. #got); local v = HI.view(e); assert(v.second == 'No second number (the reason is below)' and v.secondSays[1] == T.has(v.notes, 'No second number: '), 'the reason is not among the notes'); return v.secondSays[1] end
    T.clear(); T.pull(); T.bar('shadowBolt', 2.5); MOCK.fire('PLAYER_DEAD'); T.wait(3); MOCK.fire('PLAYER_ALIVE'); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 26, 9000); T.calm(); T.wait(3); assert(why():find('you died', 1, true), 'died')
    T.clear(); T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 20, 9000); T.wait(60); T.calm(); T.wait(3); assert(why():find('too long after', 1, true), 'late')
    T.clear(); local real = C_UnitAuras.GetAuraDataByIndex; C_UnitAuras.GetAuraDataByIndex = function(u, i, f) local a = real(u, i, f); if a then a = WL.copy(a); a.name = MOCK.secret() end; return a end
    fight(); C_UnitAuras.GetAuraDataByIndex = real; assert(why():find('did not show the buffs', 1, true), 'hidden')
  end)
  WL.simulate = sim; MOCK.auras, MOCK.itemSpells, GetSpellBaseCooldown = keepA, nil, cd; WL.cfg = WL.newConfig(); T.clear(); assert(ok, err)`);
step('another flask of yours than the ticked one, and world buffs no number of the sim counts: said', `T.clear(); WL.cfg = WL.newConfig(); local keepA = MOCK.auras; local C = WL.cfg.consumables
  for _, c in pairs(C) do c.on = false end; for _, b in pairs(WL.cfg.buffs) do b.on = false end
  local flask, cry, bless = { name = 'Flask of Natural Aggression' }, { name = 'Rallying Cry of the Dragonslayer', spellId = 22888 }, { name = "Warchief's Blessing", spellId = 16609 }
  local function kill(auras, dead) T.clear(); MOCK.auras = auras; T.pull(); if dead then MOCK.fire('PLAYER_DEAD'); T.wait(3); MOCK.fire('PLAYER_ALIVE') end
    for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 20, 9000); T.calm(); T.wait(3); assert(T.start()); T.pump(); local e = HI.list()[1]; return HI.view(e), e end
  local WORLD = "World buffs on you that the sim's numbers do not count, while your DPS has them: "
  local ok, err = pcall(function()
    C.flaskSupremePower.on = true
    local v, e = kill({ flask }); assert(e.real.same and not v.second:find('ticked', 1, true) and v.second:find('the same number', 1, true), 'the line: ' .. v.second)
    assert(T.has(v.notes, 'another of its kind was on you, which counts instead: Flask of Supreme Power.') and not T.has(v.notes, WORLD), 'the flask is not said')
    WL.charStore(true).history = WL.copy(WL.charStore(true).history); assert(T.has(HI.view(HI.list()[1]).notes, 'Flask of Supreme Power.'), 'after a reload')
    v = kill({ { name = 'Flask of Supreme Power', spellId = 17628 } }); assert(v.second == 'Everything ticked in your Raid setup was on you.' and not T.has(v.notes, 'another of its kind'), v.second)
    -- a world boss: outside
    C.flaskSupremePower.on = false; MOCK.zoneType = 'none'; local h = UnitSpellHaste; UnitSpellHaste = function() return 17.3 end
    v = kill({ cry, bless }); assert(T.has(v.notes, WORLD .. "Rallying Cry of the Dragonslayer, Warchief's Blessing / Might of Stormwind."), 'not said: ' .. table.concat(v.notes, ' | '))
    v = kill({ cry }, true); assert(T.has(v.notes, 'you died') and T.has(v.notes, WORLD .. 'Rallying Cry of the Dragonslayer.'), 'without a second number')
    C.worldBuff.on = true; v = kill({ cry, bless }); assert(T.has(v.notes, WORLD .. 'Rallying Cry of the Dragonslayer.') and T.has(v.notes, 'The world buff is ticked'), 'ticked: ' .. table.concat(v.notes, ' | '))
    C.worldBuff.on = false; MOCK.zoneType = nil                                      -- in a raid: they do nothing there
    v = kill({ cry, bless }); assert(not T.has(v.notes, 'World buffs on you'), 'in a raid')
    -- read outside with them, dead when the boss died in the raid: only the one that works in a raid
    MOCK.zoneType = 'none'; MOCK.auras = { cry, { name = 'Spirit of Zandalar', spellId = 24425 } }; WL.doReadCharacter(); MOCK.zoneType = nil; MOCK.dead = true
    T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; T.over(1); T.meter('Ragnaros', 20, 9000); T.calm(); T.wait(3); local e = HI.list()[1]; assert(e and e.oldRead, 'read before the raid'); assert(HI.start()); T.pump()
    v = HI.view(e); assert(T.has(v.notes, WORLD .. 'Spirit of Zandalar.'), table.concat(v.notes, ' | ')); UnitSpellHaste = h
  end)
  MOCK.dead, MOCK.zoneType, MOCK.auras = nil, nil, keepA; WL.cfg = WL.newConfig(); WL.doReadCharacter(); T.clear(); assert(ok, err)`);
step('dead when the boss died and no character known: it waits for you to live, up to a minute', `T.clear(); local ch = WL.char
  local function kill() WL.char = nil; T.pull(); for i = 1, 8 do T.bar('shadowBolt', 2.5) end; MOCK.dead = true; MOCK.fire('PLAYER_DEAD'); T.over(1); T.meter('Ragnaros', 20, 9000); T.calm(); T.wait(20) end
  kill(); assert(#HI.list() == 0, 'settled while dead'); local list = MOCK.meter.sessions; MOCK.meter.sessions = {}; MOCK.dead = nil; MOCK.fire('PLAYER_ALIVE'); T.wait(3)
  local e = HI.list()[1]; assert(e and e.snap and not e.noSim and e.dps, 'no character: ' .. tostring(e and e.noSim)); assert(T.start()); T.pump(); assert(e.simDps and HI.view(e).secondSays[1]:find('you died', 1, true), 'not simmed')
  T.clear(); kill(); T.wait(45); e = HI.list()[1]; assert(e and e.noSim and e.noSim:find('Read your character first', 1, true) and e.dps, 'dead for good'); MOCK.dead = nil; WL.char = ch; T.clear()`);
step('many short fights are spread over the frames: the clock is asked once per fight at least; no number changes', `local tick, n = WL.onTick, 0; local cfg = WL.newConfig(); cfg.fight.duration, cfg.fight.durationVarSec, cfg.fight.durationVarPct = 5, 0, 0
  local b = WL.BUILD_BY_KEY.wrack_ds; WL.onTick = function() n = n + 1 end
  local ok, err = pcall(function()
    local one = WL.simulate(b, 'orc', cfg, { iterations = 30 }); assert(n >= 30, 'asked ' .. n .. ' times in 30 fights'); n = 0
    local x, y = WL.pairedRun(b, 'orc', cfg, WL.copy(cfg), 30); assert(n >= x.iterations and n > 0, 'What if: asked ' .. n .. ' times')
    WL.onTick = nil; local two = WL.simulate(b, 'orc', cfg, { iterations = 30 }); local z = WL.pairedRun(b, 'orc', cfg, WL.copy(cfg), 30)
    for i = 1, 30 do assert(one.dpsList[i] == two.dpsList[i]) end; assert(z.dps == x.dps) end)
  WL.onTick = tick; assert(ok, err)
  assert(WL.simulate(b, 'orc', cfg, { iterations = 2 }).dps > 0, 'outside a job')`);
console.log(host.limits());
console.log(bad ? 'FAIL: ' + bad + ' steps failed' : 'OK: ' + done + ' steps of the History page\'s data pass');
process.exit(bad ? 1 : 0);
