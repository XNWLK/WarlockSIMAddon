// Checks how the addon reads an item: from the game's stat list, from tooltip lines in the Forever client's own wording
// (private/ref/GlobalStrings_enUS.lua, if present), from the classic wording, and the gear after a swap.
//   node tools/check-items.js
const fs = require('fs'), path = require('path');
const { newLua } = require('./lua-host.js');
const { toLua } = require('./lua-ser.js');
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua', 'Character.lua', 'Items.lua']);
const ref = path.join(__dirname, '..', 'private', 'ref', 'GlobalStrings_enUS.lua');
const strings = {};
if (fs.existsSync(ref)) {
  fs.readFileSync(ref, 'utf8').split('\n').forEach(l => { const m = l.match(/^(ITEM_MOD_[A-Z0-9_]+|ITEM_SPELL_TRIGGER_[A-Z]+|ITEM_SET_BONUS|ITEM_SET_BONUS_GRAY|ITEM_UNIQUE[A-Z_]*|ITEM_LIMIT_CATEGORY[A-Z_]*) = "(.*)";\s*$/); if (m && !/_SHORT$/.test(m[1])) strings[m[1]] = m[2].replace(/\\"/g, '"'); });
} else console.log('NOTE: private/ref/GlobalStrings_enUS.lua is missing - only the classic wording is checked');
const haveRef = Object.keys(strings).length > 0;
host.run('STRINGS = ' + toLua(strings));
const out = host.eval(`
local WL, bad, n = WLX, {}, 0
local function S(name) return STRINGS[name] end
local function pct(stat, v) return v / 14 end
local function check(name, got, want)
  n = n + 1
  local keys = {}
  for k in pairs(got) do keys[k] = true end
  for k in pairs(want) do keys[k] = true end
  for k in pairs(keys) do
    if math.abs((got[k] or 0) - (want[k] or 0)) > 1e-9 then bad[#bad + 1] = name .. ': ' .. k .. ' = ' .. tostring(got[k]) .. ', expected ' .. tostring(want[k]) end
  end
end
-- the game's stat list alone
check('stat list', (WL.itemStats({ ITEM_MOD_INTELLECT_SHORT = 12, ITEM_MOD_STAMINA_SHORT = 9, ITEM_MOD_SPELL_POWER_SHORT = 30, ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 5, ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = 21,
  ITEM_MOD_HIT_SPELL_RATING_SHORT = 14, ITEM_MOD_CRIT_RATING_SHORT = 28, ITEM_MOD_SPELL_PENETRATION_SHORT = 10, ITEM_MOD_POWER_REGEN0_SHORT = 4, ITEM_MOD_STRENGTH_SHORT = 50 }, {}, S, pct)),
  { int = 12, sta = 9, sp = 35, shadowSp = 21, hit = 1, crit = 2, pierce = 10, mp5 = 4 })
-- the classic wording
local st, unknown = WL.itemStats(nil, { 'Robe of Tests', 'Cloth', '+20 Stamina', '|cff00ff00Equip: Increases damage and healing done by magical spells and effects by up to 40.|r',
  'Equip: Improves your chance to hit with spells by 1%.', 'Equip: Improves your chance to get a critical strike with spells by 2%.', 'Equip: Restores 6 mana per 5 sec.',
  'Equip: Increases damage done by Shadow spells and effects by up to 19.', 'Equip: Decreases the magical resistances of your spell targets by 10.',
  'Use: Does something odd. (2 Min Cooldown)', 'Equip: Increases your pet\\'s happiness.', '"A flavour text."' }, S, pct)
if ${haveRef ? 'true' : 'false'} then check('classic wording', st, { sta = 20, sp = 40, hit = 1, crit = 2, mp5 = 6, shadowSp = 19, spellPen = 10 })
else check('classic wording', st, { sp = 40, hit = 1, crit = 2, mp5 = 6, shadowSp = 19, spellPen = 10 }) end
-- the plain wording without "with spells" (an Emberfury Talisman): counted, and not listed as not understood
local st2, unknown2 = WL.itemStats({ ITEM_MOD_CRIT_RATING_SHORT = 14 }, { 'Equip: Improves your chance to get a critical strike by 1%.', 'Equip: Improves your chance to hit by 2%.' }, S, pct)
check('plain crit and hit wording', st2, { crit = 1, hit = 2 })
n = n + 1; if #unknown2 ~= 0 then bad[#bad + 1] = 'plain wording not understood: ' .. table.concat(unknown2, ' | ') end
-- item sets: a third piece of Magister's Regalia brings its 3-piece bonus (18 spell power), taking it off loses it,
-- the fifth brings its bonus of the fight only; an item of no set, or a second copy of a piece, changes nothing
do
  local m2, m3 = { [1] = 16686, [5] = 16688 }, { [1] = 16686, [5] = 16688, [7] = 16687 }
  local sc = WL.setChange(m2, m3)
  check('a third set piece', sc and sc.gain or {}, { sp = 18 })
  n = n + 1; if not sc or sc.fx or sc.names[1] ~= "Magister's Regalia 2 -> 3 of 8" or sc.delta.sp ~= 18 then bad[#bad + 1] = 'third set piece: ' .. (sc and table.concat(sc.names, ', ') or 'nil') end
  local sc2 = WL.setChange(m3, m2)
  check('a set piece taken off', sc2 and sc2.lose or {}, { sp = 18 })
  n = n + 1; if not sc2 or sc2.delta.sp ~= -18 then bad[#bad + 1] = 'set piece taken off: delta' end
  local m4 = { [1] = 16686, [5] = 16688, [7] = 16687, [10] = 16684 }
  local m5 = { [1] = 16686, [5] = 16688, [7] = 16687, [10] = 16684, [8] = 16682 }
  local sc3 = WL.setChange(m4, m5)
  n = n + 1; if not (sc3 and sc3.fx and next(sc3.gain) == nil and next(sc3.lose) == nil) then bad[#bad + 1] = 'fifth set piece: only its effect in the fight' end
  n = n + 1; if WL.setChange(m2, { [1] = 16686, [5] = 16688, [7] = 12345 }) ~= nil then bad[#bad + 1] = 'an item of no set changed a set' end
  n = n + 1; if WL.setChange(m2, { [1] = 16686, [5] = 16688, [11] = 16688 }) ~= nil then bad[#bad + 1] = 'a second copy of a piece counted' end
end
-- set pieces put on together (WL.setPicks): the same choice as trying every combination, for random gear and bags
do
  local seed = 7
  local function rnd(k) seed = (seed * 16807) % 2147483647; return seed % k + 1 end
  local LOC = { [16686] = { 1 }, [16689] = { 3 }, [16688] = { 5 }, [16685] = { 6 }, [16687] = { 7 }, [16682] = { 8 }, [16683] = { 9 }, [16684] = { 10 },   -- Magister's Regalia
    [17064] = { 13, 14 }, [278476] = { 13, 14 }, [280887] = { 1 }, [273942] = { 3 }, [280882] = { 3 }, [280883] = { 5 }, [280888] = { 10 }, [273940] = { 7 }, [280886] = { 7 }, [280889] = { 8 } }
  local ids = {}; for id in pairs(LOC) do ids[#ids + 1] = id end; table.sort(ids)
  local lines = 0
  for round = 1, 300 do
    local worn, cands, costs = {}, {}, {}                   -- costs: what breaking the set of the piece worn there costs, whatever goes on
    for _, id in ipairs(ids) do if rnd(5) == 1 then worn[LOC[id][rnd(#LOC[id])]] = id end end
    for _, id in ipairs(ids) do if rnd(3) > 1 then
      local c = { id = id, by = {}, lost = {} }
      for _, s in ipairs(LOC[id]) do c.by[s] = rnd(4000) / 100 - 30; if worn[s] and WL.setOf(worn[s]) ~= WL.setOf(id) then costs[s] = costs[s] or -rnd(2000) / 100; c.lost[s] = costs[s] end end
      cands[#cands + 1] = c
    end end
    local got = {}
    for _, p in ipairs(WL.setPicks(worn, cands)) do
      local sum, w = 0, WL.copy(worn)
      local lost = {}
      for _, q in ipairs(p.puts) do
        sum = sum + q.cand.by[q.slot]; w[q.slot] = q.cand.id
        local v = q.cand.lost[q.slot]; if v then local o = WL.setOf(worn[q.slot]); lost[o] = math.min(lost[o] or 0, v) end
      end
      for _, v in pairs(lost) do sum = sum + v end
      local have, seen = 0, {}; for _, id in pairs(w) do if WL.setOf(id) == p.sid and not seen[id] then seen[id] = true; have = have + 1 end end
      n = n + 1; if have ~= p.need then bad[#bad + 1] = 'setPicks: ' .. have .. ' pieces, not ' .. p.need end
      got[p.sid .. '/' .. p.need] = sum; lines = lines + 1
    end
    -- every way to put pieces of one set on
    local want = {}
    for _, sid in ipairs({ 181, 241, 2100 }) do
      local mine, n0, on = {}, 0, {}
      for _, id in pairs(worn) do on[id] = true; if WL.setOf(id) == sid then n0 = n0 + 1 end end
      for _, c in ipairs(cands) do if WL.setOf(c.id) == sid and not on[c.id] then mine[#mine + 1] = c end end
      local best = {}
      local function all(k, taken, m, sum)
        if k > #mine then
          for _, o in ipairs({ 181, 241, 2100 }) do     -- every other set broken: its largest loss once
            local most = 0; for s, c in pairs(taken) do if c.lost[s] and WL.setOf(worn[s]) == o then most = math.min(most, c.lost[s]) end end; sum = sum + most
          end
          if m >= 2 and (not best[m] or sum > best[m]) then best[m] = sum end; return end
        all(k + 1, taken, m, sum)
        for s, d in pairs(mine[k].by) do if not taken[s] and WL.setOf(worn[s] or 0) ~= sid then taken[s] = mine[k]; all(k + 1, taken, m + 1, sum + d); taken[s] = nil end end
      end
      all(1, {}, 0, 0)
      for _, need in ipairs(WL.setNeeds(sid)) do if best[need - n0] then want[sid .. '/' .. need] = best[need - n0] end end
    end
    n = n + 1
    for k, v in pairs(want) do if not got[k] or math.abs(got[k] - v) > 1e-9 then bad[#bad + 1] = 'setPicks ' .. k .. ': ' .. tostring(got[k]) .. ', best ' .. v end end
    for k in pairs(got) do if not want[k] then bad[#bad + 1] = 'setPicks ' .. k .. ': not possible' end end
  end
  n = n + 1; if lines < 200 then bad[#bad + 1] = 'setPicks: only ' .. lines .. ' lines tried' end
  -- two pieces that break the same set you wear lose its bonus once: better than one of them and a third
  local r = WL.setPicks({ [1] = 280887, [5] = 280883 }, { { id = 16686, by = { [1] = -2 }, lost = { [1] = -25 } }, { id = 16688, by = { [5] = -2 }, lost = { [5] = -25 } }, { id = 16687, by = { [7] = -20 } }, { id = 16684, by = { [10] = -26 } } })
  n = n + 1; if not (r[1] and r[1].need == 3 and r[1].puts[1].slot == 1 and r[1].puts[2].slot == 5 and r[1].puts[3].slot == 7) then bad[#bad + 1] = 'setPicks: a set broken by two pieces' end
  -- two trinkets of which only one can be worn
  local u = { cat = 'Scale', max = 1 }
  n = n + 1; if #WL.setPicks({}, { { id = 17064, uniq = u, by = { [13] = 1, [14] = 1 } }, { id = 278476, uniq = u, by = { [13] = 1, [14] = 1 } } }) ~= 0 then bad[#bad + 1] = 'setPicks: two unique trinkets' end
end
-- the set bonus lines under an item (Ironweave Boots in Forever, none of the set worn): not the item's own stats, gray
-- "(n) Set:" or active "Set:"; and Forever's "1.0%" hit is read (it was not understood)
do
  local iw, iwUnknown = WL.itemStats({ ITEM_MOD_STAMINA_SHORT = 17, ITEM_MOD_INTELLECT_SHORT = 11 }, { 'Ironweave Boots', 'Feet', '60 Armor', '+17 Stamina', '+11 Intellect',
    'Equip: Improves your chance to hit by 1.0%.', 'Ironweave Battlesuit (0/8)', 'Ironweave Belt', '(2) Set: +200 Armor.',
    '(3) Set: Decreases the magical resistances of your spell targets by 5.', '(5) Set: Increases damage and healing done by magical spells and effects by up to 23.',
    'Set: Restores 8 mana per 5 sec.', '|cff00ff00Set: Increases damage and healing done by magical spells and effects by up to 12.|r' }, S, pct)
  check('set bonus lines are not the item', iw, { sta = 17, int = 11, hit = 1 })
  n = n + 1; if #iwUnknown ~= 0 then bad[#bad + 1] = 'Ironweave lines not understood: ' .. table.concat(iwUnknown, ' | ') end
  check('set bonus lines without the game texts', (WL.itemStats(nil, { '(5) Set: Increases damage and healing done by magical spells and effects by up to 23.', 'Set: Restores 8 mana per 5 sec.' }, function() return nil end, pct)), {})
end
-- Forever's Spell Pierce wording ("Your spells pierce N Magical Resistance"): Spell Pierce, once with the stat list too
local st3, unknown3 = WL.itemStats(nil, { 'Equip: Your spells pierce 3 Magical Resistance.' }, S, pct)
check('spell pierce wording', st3, { pierce = 3 })
n = n + 1; if #unknown3 ~= 0 then bad[#bad + 1] = 'pierce wording not understood: ' .. table.concat(unknown3, ' | ') end
check('spell pierce wording with the list', (WL.itemStats({ ITEM_MOD_SPELL_PENETRATION_SHORT = 3 }, { 'Equip: Your spells pierce 3 Magical Resistance.' }, S, pct)), { pierce = 3 })
-- by the words: "Spell Penetration" is Spell Penetration, "spell piercing" (the client's ITEM_MOD_SPELL_PENETRATION) Spell Pierce
check('spell penetration wording', (WL.itemStats(nil, { '+13 Spell Penetration', 'Equip: Increases your spell penetration by 7.' }, S, pct)), { spellPen = 20 })
n = n + 1; if #unknown ~= 2 then bad[#bad + 1] = 'lines not understood: ' .. #unknown .. ' (' .. table.concat(unknown, ' | ') .. ')' end
if ${haveRef ? 'true' : 'false'} then
  -- the Forever client's own wording, a percentage in the text is taken as it stands, a bare number as a rating
  check('Forever wording', (WL.itemStats(nil, { '+12 Intellect', '+7 Spirit', '-3 Agility', 'Equip: Increases spell power by 30.', 'Equip: Improves spell hit by 1.5%.',
    'Equip: Improves spell critical strike by 28.', 'Equip: Increases your haste by 2%.', 'Equip: Increases shadow damage done by up to 21.', 'Equip: Increases fire damage done by up to 9.',
    'Equip: Increases spell piercing by 10.', 'Equip: Restores 5 mana per 5 sec.', 'Equip: Increases damage done by magical spells and effects by up to 1,200.' }, S, pct)),
    { int = 12, spi = 7, sp = 1230, hit = 1.5, crit = 2, haste = 2, shadowSp = 21, fireSp = 9, pierce = 10, mp5 = 5 })
  -- both sources say the same thing: counted once; the tooltip's percentage wins over the list's bare number
  check('list and tooltip together', (WL.itemStats({ ITEM_MOD_INTELLECT_SHORT = 12, ITEM_MOD_SPELL_POWER_SHORT = 30, ITEM_MOD_HIT_SPELL_RATING_SHORT = 1 },
    { '+12 Intellect', 'Equip: Increases spell power by 30.', 'Equip: Improves spell hit by 1%.' }, S, pct)), { int = 12, sp = 30, hit = 1 })
end
-- a swap: gear + new - old, Intellect also moves the sheet's crit
local cfg = WL.copy(WL.DEFAULT_CONFIG)
local g, d = WL.gearWithSwap({ sp = 500, shadowSp = 0, fireSp = 0, hitPct = 5, critPct = 10, hastePct = 0, pierce = 0, spellPen = 0, int = 148, spi = 54, sta = 160, mp5 = 0 },
  { sp = 30, int = 12, hit = 1 }, { { sp = 10, sta = 8 }, { crit = 1, int = 6 } }, cfg)
check('gear after a swap', g, { sp = 520, shadowSp = 0, fireSp = 0, hitPct = 6, critPct = 10 - 1 + 6 / 60, hastePct = 0, pierce = 0, spellPen = 0, int = 154, spi = 54, sta = 152, mp5 = 0 })
n = n + 1; local text = WL.describeStats(d, true)
if text ~= '+20 spell power, +1% hit, -1% crit, +6 Intellect, -8 Stamina' then bad[#bad + 1] = 'difference text: ' .. text end
n = n + 1; if WL.describeStats({}, true) ~= 'nothing the sim counts' then bad[#bad + 1] = 'empty difference text' end
-- enchant texts (the gear code): the game's own item wording, then words; hit / crit / haste with a % as they stand
local function ench(name, text, want, wantOk)
  local s, ok = WL.enchantStats(text, S, pct)
  check('enchant ' .. name, s, want)
  n = n + 1; if ok ~= wantOk then bad[#bad + 1] = 'enchant ' .. name .. ': understood = ' .. tostring(ok) end
end
ench('Intellect', '+8 Intellect', { int = 8 }, true)
ench('spell damage', '+30 Spell Damage and Healing', { sp = 30 }, true)
ench('spell power after', 'Spell Power +18', { sp = 18 }, true)
ench('two parts', '+18 Spell Damage and Healing / +1% Spell Hit', { sp = 18, hit = 1 }, true)
ench('mana regen', 'Mana Regen 4 per 5 sec.', { mp5 = 4 }, true)
ench('all stats', '+4 All Stats', { int = 4, spi = 4, sta = 4 }, true)
ench('spell penetration', '+12 Spell Penetration', { spellPen = 12 }, true)
ench('spell piercing', '+8 Spell Piercing', { pierce = 8 }, true)
ench('Arcanum of Rapidity', 'Haste +1%', { haste = 1 }, true)
ench('agility: read, counts as nothing', '+7 Agility', {}, true)
ench('shadow', '+20 Shadow Spell Damage', { shadowSp = 20 }, true)
ench('crit rating', '+14 Spell Critical Strike Rating', { crit = 1 }, true)
ench('healing only', '+24 Healing Spells', {}, false)
ench('nothing to read', 'Fishing Lure', {}, false)
ench('one of two not read', '+10 Stamina, Fishing Lure', { sta = 10 }, false)
-- run speed on the boots (sim v301: Speed, enchant 8737): read, counts as nothing; only when it is nothing else
ench('Speed', 'Speed', {}, true)
ench('Minor Speed', 'Minor Speed Increase', {}, true)
ench('movement speed with a number', 'Movement Speed +8%', {}, true)
ench('speed and a stat', '+10 Stamina, Minor Speed Increase', { sta = 10 }, true)
ench('speed joined to a stat', 'Minor Speed and +9 Stamina', { sta = 9 }, true)
ench('casting speed is not run speed', 'Casting Speed +1%', {}, false)
-- the website's Phase 1 enchants (sim v183), by their names
ench('armor kit', 'Spell Power +6 and Armor +40', { sp = 6 }, true)
ench('bracers +16', '+16 Spell Power', { sp = 16 }, true)
ench('gloves haste', 'Haste +1%', { haste = 1 }, true)
ench('head / legs', 'Healing and Spell Damage +8', { sp = 8 }, true)
ench('colour codes', '|cff00ff00+15 Spirit|r', { spi = 15 }, true)
-- the enchants the website moved to Phase 1 (sim v197), by their names
ench('two-hand +65', '+65 Spell Power', { sp = 65 }, true)
ench('off hand spirit', '+12 Spirit', { spi = 12 }, true)
ench('off hand int and spirit', '+6 Intellect and +5 Spirit', { int = 6, spi = 5 }, true)
ench('arcanum stamina', 'Stamina +8', { sta = 8 }, true)
ench('arcanum intellect', 'Intellect +8', { int = 8 }, true)
ench('arcanum spirit', 'Spirit +8', { spi = 8 }, true)
ench('chest +4', 'All Stats +4', { int = 4, spi = 4, sta = 4 }, true)
ench('bracers +9 Intellect', 'Intellect +9', { int = 9 }, true)
-- Headmaster's Charge in an item sim: its use is no item stat and goes with the gear builder of the swapped state; its words;
-- already in the numbers (somebody else's buff): the whole Intellect and crit of the staff's use cancels out
do
  local STAFF, cfg = 13937, WL.copy(WL.DEFAULT_CONFIG)
  local st, unk = WL.itemStats({ ITEM_MOD_INTELLECT_SHORT = 20, ITEM_MOD_SPELL_POWER_SHORT = 30 }, { "Headmaster's Charge", 'Use: Gives 20 additional intellect to party members within 30 yards. (10 Min Cooldown)' }, S, pct)
  check("Headmaster's Charge, its stats", st, { int = 20, sp = 30 })
  n = n + 1; if #unk ~= 1 then bad[#bad + 1] = 'its use line: ' .. #unk end
  check('its use', WL.prepullStats(WL.ITEM_FX[STAFF]), { int = 20 })
  n = n + 1; if WL.prepullText(WL.ITEM_FX[STAFF]) ~= '+20 Intellect, used before the pull' then bad[#bad + 1] = 'its words: ' .. WL.prepullText(WL.ITEM_FX[STAFF]) end
  n = n + 1; if next(WL.prepullStats(WL.ITEM_FX[13353])) ~= nil or next(WL.prepullStats(nil)) ~= nil then bad[#bad + 1] = 'an item without one' end
  for _, x in pairs(cfg.consumables) do x.on = false end
  cfg.buffs.blessingOfKings.on = true
  local b = WL.copy(WL.BUILD_BY_KEY.wrack_ds)
  local function stats(worn, gear) local c = WL.copy(cfg); c.gear = gear; c.gearBuilder = WL.wornGearBuilder(worn); return WL.computeStats(b, 'gnome', c) end
  local worn = { mainHand = 1, items = { [16] = 1 } }
  local on = WL.wornSwap(worn, 16, STAFF)
  local s0, s1 = stats(worn, cfg.gear), stats(on, cfg.gear)
  check('swapped in', { int = s1.int - s0.int, crit = s1.critPct - s0.critPct }, { int = 22, crit = 22 * cfg.combat.critPerInt })
  check('swapped out', { int = stats(WL.wornSwap(on, 16, 1), cfg.gear).int - s1.int }, { int = -22 })
  local twice = WL.prepullTwice({ state = { prepull = true }, worn = worn }, on)
  local s2 = stats(on, (WL.gearWithSwap(cfg.gear, {}, { twice }, cfg)))
  check('counts once', { int = s2.int - s0.int, crit = s2.critPct - s0.critPct, mana = s2.maxMana - s0.maxMana }, {})
  -- sim v263: with Headmaster's Charge (party member) ticked the staff's Use adds nothing, and the item panel says so
  local fx, off, onc = WL.ITEM_FX[STAFF], WL.copy(cfg), WL.copy(cfg)
  onc.buffs.headmastersCharge.on = true
  n = n + 1; if WL.fxCountedText(fx, off) ~= '+20 Intellect, used before the pull' or WL.fxCountedText(fx, nil) ~= '+20 Intellect, used before the pull' then bad[#bad + 1] = 'its words, the party buff off: ' .. tostring(WL.fxCountedText(fx, off)) end
  n = n + 1; if WL.fxCountedText(fx, onc) ~= "+20 Intellect, used before the pull, but not with the same buff from Headmaster's Charge (party member), which is on (Raid setup): your own Use adds nothing" then bad[#bad + 1] = 'its words, the party buff on: ' .. tostring(WL.fxCountedText(fx, onc)) end
  local function statsOn(worn) local c = WL.copy(onc); c.gearBuilder = WL.wornGearBuilder(worn); return WL.computeStats(b, 'gnome', c) end
  check('the party buff on: swapped in adds nothing', { int = statsOn(on).int - statsOn(worn).int }, {})
end
-- sim v237: unique items. What the tooltip says (the Forever client's words if present, else the English ones built in),
-- Don Julio's Band and Don Rodrigo's Band one category although their tooltips say only "Unique"; which two clash
do
  local function u(lines, id) local x = WL.itemUnique(lines, S, id); return x and ((x.cat or '-') .. '/' .. x.max) or 'nil' end
  local function same(got, want, what) n = n + 1; if got ~= want then bad[#bad + 1] = 'unique: ' .. what .. ': ' .. tostring(got) .. ', expected ' .. tostring(want) end end
  same(u({ 'Rune of Perfection', 'Binds when picked up', 'Unique-Equipped: Rune of Battle (1)', '+8 Stamina' }, 21565), 'Rune of Battle/1', 'a category')
  same(u({ 'X', '|cffffffffUnique-Equipped: Some Gems (3)|r' }, 1), 'Some Gems/3', 'a category of 3, coloured')
  same(u({ 'X', 'Unique: Some Thing (2)' }, 1), 'Some Thing/2', 'Unique: category (2)')
  same(u({ 'X', 'Unique' }, 1), '-/1', 'Unique')
  same(u({ 'X', 'Unique-Equipped' }, 1), '-/1', 'Unique-Equipped')
  same(u({ 'X', 'Unique (5)' }, 1), '-/5', 'Unique (5)')
  same(u({ 'X', '+10 Stamina', 'Equip: Unique powers.' }, 1), 'nil', 'not unique')
  same(u({ "Don Julio's Band", 'Unique', '+10 Stamina' }, 19325), "Don's Band/1", "Don Julio's Band")
  same(u({ "Don Rodrigo's Band", 'Unique' }, 21563), "Don's Band/1", "Don Rodrigo's Band")
  same(u({}, 21563), "Don's Band/1", "Don Rodrigo's Band without its tooltip")
  local function clash(a, ua, b, ub) return tostring(WL.uniqueClash(a, WL.itemUnique(ua, S, a), b, WL.itemUnique(ub, S, b))) end
  same(clash(19325, { 'Unique' }, 21563, { 'Unique' }), 'true', "the two Don's Bands")
  same(clash(21563, {}, 19325, {}), 'true', "the two Don's Bands the other way")
  same(clash(19325, { 'Unique' }, 19325, { 'Unique' }), 'true', 'the same unique ring twice')
  same(clash(1, { 'Unique' }, 1, { 'Unique' }), 'true', 'the same Unique item twice')
  same(clash(1, {}, 1, {}), 'false', 'the same plain item twice')
  same(clash(1, { 'Unique' }, 2, { 'Unique' }), 'false', 'two different Unique items')
  same(clash(21565, { 'Unique-Equipped: Rune of Battle (1)' }, 21566, { 'Unique-Equipped: Rune of Battle (1)' }), 'true', 'two of a category of 1')
  same(clash(5, { 'Unique-Equipped: Gems (2)' }, 6, { 'Unique-Equipped: Gems (2)' }), 'false', 'two of a category of 2')
  same(clash(5, { 'Unique-Equipped: Gems (1)' }, 6, { 'Unique-Equipped: Other (1)' }), 'false', 'two categories')
  same(clash(19325, { 'Unique' }, 1003, {}), 'false', "Don Julio's Band and a plain ring")
  same(clash(19325, { 'Unique' }, nil, nil), 'false', 'an empty slot')
end
-- sim v251: spell power against one kind of enemy. Its line ("Increases damage done to Undead by magical spells ...") is no
-- plain stat (the fight adds it from the item's id, WL.ITEM_FX / WL.TRINKET_FX equip, only with that Boss type): Footwraps of
-- the Fallen Watch have 19 plain and 19 against Undead -> 19 counted once, the Undead line not as a stat; the set's line
-- (Demonheart Raiment 4, against Demons) is the set's; the set changes say when such a bonus starts or ends.
do
  local st, unk = WL.itemStats(nil, { 'Footwraps of the Fallen Watch', '+20 Stamina', '+14 Spirit', 'Equip: Increases damage and healing done by magical spells and effects by up to 19.',
    'Equip: Increases damage done to Undead by magical spells and effects by up to 19.' }, S, pct)
  check('Footwraps: the plain 19 once', { sp = st.sp, spi = st.spi }, { sp = 19, spi = 14 })
  n = n + 1; if #unk ~= 1 or not unk[1]:find('Undead', 1, true) then bad[#bad + 1] = 'Footwraps: the Undead line left to the fight: ' .. table.concat(unk, ' / ') end
  st = WL.itemStats(nil, { "Gharalis' Nightmare", 'Equip: +42 Attack Power against Undead.', 'Equip: Increases damage done to Undead by magical spells and effects by up to 23.' }, S, pct)
  check("Gharalis' Nightmare: no plain stat", st, {})
  st = WL.itemStats(nil, { 'Old Gloomlurker Eye', 'Equip: Increases damage done to Elementals by magical spells and effects by up to 35.' }, S, pct)
  check('Old Gloomlurker Eye: no plain stat', st, {})
  st = WL.itemStats(nil, { 'Demonheart Boots', 'Equip: Increases damage and healing done by magical spells and effects by up to 18.', '(4) Set: Increases damage done by your spells and effects by up to 21 when fighting Demons.',
    '(4) Set: Increases damage and healing done by magical spells and effects by up to 14.', '(5) Set: Your Life Tap generates 20% more Mana at no additional Health cost.' }, S, pct)
  check('Demonheart Boots: the set lines are the set\\'s', st, { sp = 18 })
  local dh = { [1] = 280887, [3] = 280882, [5] = 280883, [10] = 280888 }
  local dh5 = WL.copy(dh); dh5[7] = 280886
  local sc = WL.setChange(dh, dh5)
  n = n + 1; if not (sc and sc.fx and sc.names[1]:find('4 -> 5', 1, true)) then bad[#bad + 1] = 'Demonheart Raiment 4 -> 5 (Life Tap): no set change' end
  sc = WL.setChange({ [13] = 17064 }, { [13] = 17064, [14] = 278476 })
  n = n + 1; if not (sc and sc.fx) then bad[#bad + 1] = 'Scale of the Gods 1 -> 2: no set change' end
  -- sim v285: the PvP sets' faster Immolate starts at 3 epic / 4 blue pieces, no other step before the 6th changes the fight
  for _, x in ipairs({ { 345, 4 }, { 346, 4 }, { 391, 3 }, { 392, 3 }, { 1734, 3 }, { 1746, 3 } }) do
    local function wear(k) local w = {}; for i = 1, k do w[({ 1, 3, 5, 7, 8, 10 })[i]] = WL.SET_FX[x[1]].pieces[i] end; return w end
    for k = 1, 6 do
      sc = WL.setChange(wear(k - 1), wear(k))
      n = n + 1; if (sc and sc.fx or false) ~= (k == x[2]) then bad[#bad + 1] = 'set ' .. x[1] .. ' ' .. (k - 1) .. ' -> ' .. k .. ': faster Immolate ' .. tostring(sc and sc.fx) end
    end
  end
end
-- a comma as decimal point (other client languages), a comma between thousands; "Mana" with a capital; healing and damage in
-- one line: its damage is spell power, once, also beside the game's own stat list, and the line is not "not counted"
do
  local STR = { ITEM_MOD_CRIT_SPELL_RATING = 'Improves spell critical strike by %s.', ITEM_MOD_SPELL_POWER = 'Increases spell power by %s.' }
  local HD = 'Equip: Increases healing done by up to 44 and damage done by up to 15 for all magical spells and effects'
  local PLAIN = 'Equip: Increases damage and healing done by magical spells and effects by up to 20.'
  local function item(what, api, lines, want, left)
    local st, unk = WL.itemStats(api, lines, function(name) return STR[name] or S(name) end, pct)
    check(what, st, want)
    n = n + 1; if table.concat(unk, ' / ') ~= (left or '') then bad[#bad + 1] = what .. ', not counted: ' .. table.concat(unk, ' / ') end
  end
  item('1,3% crit', nil, { 'Equip: Improves spell critical strike by 1,3%.' }, { crit = 1.3 })
  item('1,234 spell power', nil, { 'Equip: Increases spell power by 1,234.' }, { sp = 1234 })
  item('Mana with a capital', nil, { 'Equip: Restores 7 Mana per 5 sec.' }, { mp5 = 7 })
  item('healing and damage', nil, { HD .. '.' }, { sp = 15 })
  item('healing and damage, in the stat list too', { ITEM_MOD_SPELL_POWER_SHORT = 15 }, { HD .. '.' }, { sp = 15 })
  item('healing and damage beside spell power', nil, { PLAIN, HD .. '.' }, { sp = 35 })
  item('both in the stat list', { ITEM_MOD_SPELL_POWER_SHORT = 35 }, { PLAIN, HD .. '.' }, { sp = 35 })
  item('only the other one in the stat list', { ITEM_MOD_SPELL_POWER_SHORT = 20 }, { PLAIN, HD .. '.' }, { sp = 35 })
  item('doubled by day', nil, { HD .. '. This effect is doubled during the Day.' }, { sp = 15 }, 'This effect is doubled during the Day.')
  item('mana only in a zone (Wisdom of Ursol)', nil, { 'Equip: Restores 4 Mana per 5 sec in Forest and Grassland areas.' }, {}, 'Equip: Restores 4 Mana per 5 sec in Forest and Grassland areas.')
  item('mana always, more in a zone (Enriched Seal)', nil, { 'Equip: Restores 5 Mana per 5 sec. Restores an additional 10 Mana per 5 sec in Forest and Grassland areas.' }, { mp5 = 5 })
  item('only in Snowy areas', nil, { HD .. ' while in Snowy areas.' }, {}, HD .. ' while in Snowy areas.')
  item('for a party', nil, { HD .. ' of all party members within 30 yards.' }, {}, HD .. ' of all party members within 30 yards.')
  local st = WL.enchantStats('+1,3% Spell Hit / +10 Spirit', S, pct)
  check('an enchant with a decimal comma', st or {}, { hit = 1.3, spi = 10 })
end
-- what a Warlock can wear, and what makes two links the same item
do
  local function wear(name, want, item, level)
    n = n + 1
    if WL.itemWearable(item, level or 60, S, 'Warlock', 'Orc') ~= want then bad[#bad + 1] = 'can wear ' .. name .. ': expected ' .. tostring(want) end
  end
  wear('a cloth robe', true, { equipLoc = 'INVTYPE_ROBE', classID = 4, subclassID = 1 }); wear('leather', false, { equipLoc = 'INVTYPE_ROBE', classID = 4, subclassID = 2 })
  wear('a ring', true, { equipLoc = 'INVTYPE_FINGER', classID = 4, subclassID = 0 }); wear('a shield', false, { equipLoc = 'INVTYPE_SHIELD', classID = 4, subclassID = 6 })
  wear('an orb', true, { equipLoc = 'INVTYPE_HOLDABLE', classID = 4, subclassID = 0 }); wear('a wand', true, { equipLoc = 'INVTYPE_RANGEDRIGHT', classID = 2, subclassID = 19 })
  wear('a bow', false, { equipLoc = 'INVTYPE_RANGED', classID = 2, subclassID = 2 }); wear('a staff', true, { equipLoc = 'INVTYPE_2HWEAPON', classID = 2, subclassID = 10 })
  wear('a two-hand sword', false, { equipLoc = 'INVTYPE_2HWEAPON', classID = 2, subclassID = 8 }); wear('an off-hand dagger', false, { equipLoc = 'INVTYPE_WEAPONOFFHAND', classID = 2, subclassID = 15 })
  wear('a mace', false, { equipLoc = 'INVTYPE_WEAPON', classID = 2, subclassID = 4 }); wear('a shirt', false, { equipLoc = 'INVTYPE_BODY', classID = 4, subclassID = 0 })
  local function hood(t) t.equipLoc, t.classID, t.subclassID = 'INVTYPE_HEAD', 4, 1; return t end
  wear('level 60 at 59', false, hood({ req = 60 }), 59); wear('level 60 at 60', true, hood({ req = 60 }))
  wear('Classes with you', true, hood({ lines = { 'Classes: |cffff0000Mage|r, Warlock' } })); wear('Classes without you', false, hood({ lines = { 'Hood', 'Classes: Priest' } }))
  wear('Races without you', false, hood({ lines = { 'Races: Undead, Troll' } })); wear('red in the tooltip', false, hood({ cannot = true }))
  -- the names in every form; the colour of the line before the names
  local function mine(name, want, item, class, race) n = n + 1; if WL.itemWearable(hood(item), 60, S, class, race) ~= want then bad[#bad + 1] = 'can wear ' .. name .. ': expected ' .. tostring(want) end end
  local two = { 'Hexenmeisterin', 'Hexenmeister' }
  mine('the other form of your class', true, { lines = { 'Classes: Magier, Hexenmeister' } }, two); mine('neither form', false, { lines = { 'Classes: Magier' } }, two); mine('a part of a name', false, { lines = { 'Classes: Hexe' } }, two)
  mine('the other form of your race', true, { lines = { 'Races: Nachtelf' } }, two, { 'Nachtelfe', 'Nachtelf' }); mine('names not known', true, { lines = { 'Classes: Magier' } }, {}, nil)
  mine('a red line', false, { lines = { 'Hood', 'Classes: Hexenmeister' }, red = { false, true } }, two); mine('a line that is not red', true, { lines = { 'Hood', 'Classes: Hexer' }, red = { false, false } }, two); mine('another line in red', true, { lines = { 'Hood', 'Classes: Hexenmeister' }, red = { true } }, two)
  local function same(name, want, a, b) n = n + 1; if (WL.itemKey(a) == WL.itemKey(b)) ~= want then bad[#bad + 1] = 'same item, ' .. name .. ': ' .. WL.itemKey(a) .. ' / ' .. WL.itemKey(b) end end
  same('an enchant', true, '|Hitem:1001::::::::60:::::|h', '|Hitem:1001:2588:::::::60:::::|h'); same('another level and number', true, '|Hitem:1001:::::::77:60:::::|h', '|Hitem:1001:::::::5:12:::::|h')
  same('a suffix', false, '|Hitem:1001::::::14::60:::::|h', '|Hitem:1001::::::15::60:::::|h'); same('a bonus', false, '|Hitem:1001::::::::60::::1:77|h', '|Hitem:1001::::::::60::::1:78|h')
  same('who made it', true, '|Hitem:1001::::::::60::::1:77:1:28:5:::Player-1-01|h', '|Hitem:1001::::::::60::::1:77:1:28:5:::|h'); same('another item', false, '|Hitem:1001|h', '|Hitem:1002|h')
end
-- every equip location maps to slots that exist
for loc, slots in pairs(WL.ITEM_SLOTS) do n = n + 1; for _, s in ipairs(slots) do if s < 1 or s > 18 then bad[#bad + 1] = loc .. ' slot ' .. s end end end
return n .. '|' .. table.concat(bad, '\\n')
`);
const [n, bad] = out.split('|');
if (bad) { console.log('FAIL\n' + bad); process.exit(1); }
console.log('OK: ' + n + ' item checks (stat list, classic and Forever wording, swaps)');
