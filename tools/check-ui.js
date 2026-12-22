// Runs the whole addon against a stand-in for the game (tools/wow-mock.lua): start-up, reading a character, a sim with
// stat weights, the ranking, every page, the codes, the self-test and the dump. It proves that no line of the addon's own
// code fails on the way - not that the window looks right; that is seen in the game only.
//   node tools/check-ui.js          every step
//   node tools/check-ui.js 1 (or 2)  half of them: tools/check-all.js runs both at the same time and looks that no step is missing.
// The steps before the first "part = 1" are played in both halves (the others need them), then those of "part = 1" in the first,
// of "part = 2" in the second half: a step of part 2 cannot use what a step of part 1 has left behind, nor the other way round.
const fs = require('fs'), path = require('path'), assert = require('assert');
const ROOT = path.join(__dirname, '..');
const SIM = require('./sim-dir.js').simDir();               // the sim at the commit the addon is at
const WL = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM, ['engine/settings-code.js']);
const { newLua } = require('./lua-host.js');
const { toLua } = require('./lua-ser.js');
const HALF = +process.argv[2] || 0, played = [];
let part = 0, stepNo = 0;
const host = newLua();
host.run(fs.readFileSync(path.join(__dirname, 'wow-mock.lua'), 'utf8'), '@wow-mock.lua');

const toc = fs.readFileSync(path.join(ROOT, 'WarlockSim', 'WarlockSim.toc'), 'utf8').split(/\r?\n/).map(l => l.trim()).filter(l => l && l[0] !== '#');
toc.forEach(f => assert(fs.existsSync(path.join(ROOT, 'WarlockSim', f)), 'the .toc lists a file that does not exist: ' + f));
fs.readdirSync(path.join(ROOT, 'WarlockSim')).filter(f => f.endsWith('.lua')).forEach(f => assert(toc.includes(f), f + ' is not in the .toc'));
host.run('MOCK.loaded = {}; C_Item.RequestLoadItemDataByID = function(id) MOCK.loaded[id] = (MOCK.loaded[id] or 0) + 1 end', '@asked');
host.loadAddon(toc);
// a Mage logs in: nothing of the addon loads but Class.lua; a line in chat at login, /wsim and the key bindings say why
if (HALF !== 2) {
  const mage = newLua();
  mage.run(fs.readFileSync(path.join(__dirname, 'wow-mock.lua'), 'utf8'), '@wow-mock.lua');
  const before = mage.eval('MOCK.class = "MAGE"; return #MOCK.frames');
  mage.loadAddon(toc);
  const r = mage.eval('local ok, e = xpcall(function() MOCK.fire("ADDON_LOADED", "WarlockSim"); MOCK.fire("PLAYER_LOGIN"); for i = 1, 30 do MOCK.frame() end\n' +
    'assert(#MOCK.chat == 1 and MOCK.chat[1]:find("cannot be used on other classes", 1, true), "no line at login: " .. table.concat(MOCK.chat, " | "))\n' +
    'assert(#MOCK.frames == ' + before + ' + 1, "frames made on a Mage: " .. (#MOCK.frames - ' + before + '))\n' +
    'assert(WLX.notWarlock and WLX.BUILDS == nil and WLX.simulate == nil and WarlockSimFrame == nil and WarlockSimDB == nil, "something loaded")\n' +
    'SlashCmdList.WARLOCKSIM(""); WarlockSim_Toggle(); WarlockSim_SimCharacter(); assert(#MOCK.chat == 4, "/wsim and the key bindings")\n' +
    'end, debug.traceback); return ok and "ok" or tostring(e)');
  if (r !== 'ok') { console.log('FAIL a Mage logs in\n' + r); process.exit(1); }
  console.log('ok   a Mage logs in: only the line in chat, nothing else loads');
}

const lua = code => host.eval(code);
const step = (name, code) => { stepNo++; if (HALF && part && part !== HALF) return null; played.push(stepNo); const r = lua('local ok, e = xpcall(function() ' + code + ' end, debug.traceback); if not ok then return "ERR " .. tostring(e) end; return e'); if (typeof r === 'string' && r.indexOf('ERR ') === 0) { console.log('FAIL at "' + name + '":\n' + r.slice(4)); process.exit(1); } console.log('ok   ' + name + (r !== null && r !== undefined && r !== true ? ': ' + r : '')); return r; };
const pump = 'local n = 0; while WLX.jobRunning() do MOCK.frame(); n = n + 1; if n > 2000000 then error("the job never ends") end end';
const build = WL.BUILDS.filter(b => b.key === 'destro_incin_succ')[0];   // Incinerate Pandemic (by key: the list order changes)

step('start-up', 'MOCK.talents = ' + toLua(build.talents) + '; MOCK.fire("ADDON_LOADED", "SomethingElse"); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db and WLX.cfg); MOCK.fire("PLAYER_LOGIN"); assert(#MOCK.chat == 1, "no hello line"); WLX.db.options.fights = 10');
step('open the window (in combat: nothing is read)', 'MOCK.combat = true; SlashCmdList.WARLOCKSIM(""); MOCK.combat = false; assert(WarlockSimFrame and WarlockSimFrame:IsShown()); assert(WLX.char == nil, "read in combat"); return MOCK.find("FontString", "No result yet") and "empty result shown"');
step('Sim in combat without a character says so', 'MOCK.combat = true; MOCK.click("Sim"); MOCK.combat = false; assert(not WLX.jobRunning() and WLX.char == nil); assert(MOCK.findLike("FontString", "^|cffff6060Your character is read when you press Sim, out of combat"), "no word why")');
step('read in combat is refused', 'MOCK.combat = true; SlashCmdList.WARLOCKSIM("read"); MOCK.combat = false; assert(WLX.char == nil)');
step('not a Warlock is refused', 'MOCK.class = "MAGE"; SlashCmdList.WARLOCKSIM("read"); MOCK.class = nil; assert(WLX.char == nil)');
step('read the character', `SlashCmdList.WARLOCKSIM("read"); local c = WLX.char; assert(c, "no character")
  assert(c.raceKey == "orc" and c.pet == "imp" and c.sacrifice == "succubus", "race / pet / sacrifice: " .. tostring(c.raceKey) .. " " .. tostring(c.pet) .. " " .. tostring(c.sacrifice))
  local n = 0; for k, v in pairs(c.talents) do n = n + v end; assert(n == 51, "talent points " .. n)
  assert(c.buffsOnYou.arcaneIntellect and c.buffsOnYou.blessingOfKings, "buffs on you")
  assert(#c.otherAuras == 1 and c.otherAuras[1] == "Demon Armor", "other auras")
  assert(c.sheet.sp == 712 and c.sheet.spShadow == 733 and c.sheet.crit == 18.4 and c.sheet.hit == 9 and c.sheet.mp5 == 40)
  return string.format("gear: SP %s, Int %s, Sta %s, crit %s, hit %s, shadow +%s; template %s", c.gear.sp, c.gear.int, c.gear.sta, c.gear.critPct, c.gear.hitPct, c.gear.shadowSp, WLX.bestTemplate(c.talents, WLX.templates(), c.pet))`);
step('the sacrificed demon by its buff: the Imp is Burning Shadow 18789 (as in the game), a name alone only when seen in Forever', `local keep
  for i, a in ipairs(MOCK.auras) do if a.spellId == 18791 then keep = i end end; assert(keep, 'the mock sacrifice aura')
  local was = MOCK.auras[keep]
  MOCK.auras[keep] = { name = 'Burning Shadow', spellId = 18789 }; SlashCmdList.WARLOCKSIM('read'); assert(WLX.char.sacrifice == 'imp' and WLX.char.sacrificeAura.id == 18789, 'Burning Shadow: ' .. tostring(WLX.char.sacrifice))
  MOCK.auras[keep] = { name = 'Fel Stamina', spellId = 1300001 }; SlashCmdList.WARLOCKSIM('read'); assert(WLX.char.sacrifice == 'felhunter', 'Fel Stamina by name: ' .. tostring(WLX.char.sacrifice))
  MOCK.auras[keep] = { name = 'Touch of Fire', spellId = 1300003 }; SlashCmdList.WARLOCKSIM('read'); assert(WLX.char.sacrifice == 'succubus', 'Touch of Fire by name: ' .. tostring(WLX.char.sacrifice))
  MOCK.auras[keep] = { name = 'Touch of Shadow', spellId = 1300002 }; SlashCmdList.WARLOCKSIM('read'); assert(WLX.char.sacrifice == nil, 'a classic name is not a demon: ' .. tostring(WLX.char.sacrifice))
  MOCK.auras[keep] = was; SlashCmdList.WARLOCKSIM('read'); assert(WLX.char.sacrifice == 'succubus', 'back: ' .. tostring(WLX.char.sacrifice))`);
step('Demonic Sacrifice talented: a warning when nothing (or another demon) is sacrificed', `local c = WLX.char; local keep, keepT, keepP, keepTpl = c.sacrifice, c.talents.demonicSacrifice, c.pet, WLX.db.options.template
  local tk; for _, b in ipairs(WLX.BUILDS) do if b.sacrifice == "succubus" and not tk then tk = b.key end end; assert(tk, "a build that sacrifices the Succubus")
  c.talents.demonicSacrifice = 1; c.pet = nil; c.sacrifice = "succubus"; WLX.db.options.template = tk
  local _, n0 = WLX.characterBuildNow(); for _, x in ipairs(n0) do assert(not x:find('Demonic Sacrifice', 1, true) and not x:find('You sacrificed', 1, true), 'warned with the right demon: ' .. x) end
  c.sacrifice = nil; local _, n1 = WLX.characterBuildNow(); assert(n1[#n1] and n1[#n1]:find('no sacrificed demon was found', 1, true) and n1[#n1]:find('sacrifices the Succubus', 1, true), 'nothing sacrificed: ' .. tostring(n1[#n1]))
  WLX.refresh(); assert(MOCK.findLike('FontString', 'No sacrificed demon found: hover here'), 'not on My DPS')
  c.sacrifice = 'felhunter'; local _, n2 = WLX.characterBuildNow(); assert(n2[#n2] and n2[#n2]:find('You sacrificed the Felhunter', 1, true), 'another demon: ' .. tostring(n2[#n2]))
  c.sacrifice, c.talents.demonicSacrifice, c.pet, WLX.db.options.template = keep, keepT, keepP, keepTpl; WLX.refresh(); return n1[#n1]`);
step('the sim\'s totals equal the sheet', `local b = WLX.characterBuildNow(); local cfg = WLX.copy(WLX.DEFAULT_CONFIG)
  for k, x in pairs(cfg.buffs) do x.on = WLX.char.buffsOnYou[k] and true or false end; for _, x in pairs(cfg.consumables) do x.on = false end
  cfg.gear = WLX.copy(WLX.char.gear); local s = WLX.computeStats(b, "orc", cfg)
  assert(math.abs(s.int - 420) < 0.01 and math.abs(s.sta - 430) < 0.01 and math.abs(s.spi - 260) < 0.01 and math.abs(s.sp - 712) < 0.01 and math.abs(s.critPct - 18.4) < 0.01, "totals " .. s.int .. " " .. s.sta .. " " .. s.spi .. " " .. s.sp .. " " .. s.critPct)`);
step('Sim with stat weights (it reads the character first)', 'local before = WLX.char; MOCK.click("Sim"); assert(WLX.char ~= before, "not read again"); assert(WLX.jobRunning(), "no job started"); ' +
  'assert(MOCK.find("FontString", "Sheet") and MOCK.find("FontString", "712") and MOCK.find("FontString", "733") and MOCK.find("FontString", "Shadow") and MOCK.find("FontString", "As gear"), "the numbers table"); ' + pump + '; assert(MOCK.find("FontString", "in spell power"), "the stat weights table")' + '; local r = WLX.lastResult; assert(r and r.kind == "single" and r.res.dps > 200, "no result"); assert(r.weights and r.weights.sp ~= nil); return string.format("%.1f DPS, 1 SP = %.2f DPS, %d fights", r.res.dps, r.weights.sp, r.fights)');
step('the window: eight pages, the last one opened comes back, made bigger and smaller', `assert(WLX.db.options.whatifOwn == true, "What if: your own change is open by default")
  local keys = { "dps", "whatif", "items", "builds", "history", "raid", "codes", "options" }
  for _, k in ipairs(keys) do WLX.selectPage(k); assert(WLX.db.options.page == k, "page " .. k) end
  WLX.selectPage("nonsense"); assert(WLX.db.options.page == "dps", "an unknown page opens My DPS")
  local f = WarlockSimFrame; f.scripts.OnSizeChanged(f, 1200, 1000); f.scripts.OnSizeChanged(f, 600, 470)
  WLX.db.options.dpsMore = true; WLX.db.options.whatifOwn = true; f.scripts.OnSizeChanged(f, 600, 470); WLX.db.options.dpsMore = false; WLX.db.options.whatifOwn = false; f.scripts.OnSizeChanged(f, 600, 470); WLX.db.options.whatifOwn = true; f.scripts.OnSizeChanged(f, 660, 520)
  local grip; for _, b in ipairs(MOCK.frames) do if b.__kind == "Button" and b.scripts.OnMouseDown and b.scripts.OnMouseUp and b.parent == f then grip = b end end
  assert(grip, "no corner to drag"); grip.scripts.OnMouseDown(grip); grip.scripts.OnMouseUp(grip); assert(WLX.db.size and WLX.db.size[1] == 660 and WLX.db.size[2] == 520, "the size is not kept")
  WLX.selectPage("dps")`);
step('every tooltip', `local tips = 0
  for _, f in ipairs(MOCK.frames) do if f.scripts.OnEnter then f.scripts.OnEnter(f); tips = tips + 1; if f.scripts.OnLeave then f.scripts.OnLeave(f) end end end
  return tips .. " tooltips"`);
step('how many Druids and Priests', `local boxes = {}
  for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.width == 28 and f.scripts.OnEnterPressed then boxes[#boxes + 1] = f end end
  assert(#boxes == 2, "count boxes: " .. #boxes)
  boxes[1]:SetText("3"); boxes[1].scripts.OnEnterPressed(boxes[1]); boxes[2]:SetText("9"); boxes[2].scripts.OnEnterPressed(boxes[2])
  local b = WLX.cfg.buffs
  assert(b.innervate.count == 3 and b.powerInfusion.count == 5, "counts " .. tostring(b.innervate.count) .. " " .. tostring(b.powerInfusion.count))
  b.innervate.on = true; b.powerInfusion.on = true
  local snap = WLX.settingsSnapshot(WLX.cfg); assert(snap.counts and snap.counts.innervate == 3 and snap.counts.powerInfusion == 5, "not in the settings")
  MOCK.click("Full buffs"); assert(b.innervate.count == 3, "a preset keeps the counts")
  MOCK.click("Back to the sim's settings"); assert(WLX.cfg.buffs.innervate.count == 1 and WLX.cfg.buffs.powerInfusion.count == 1, "the sim's settings set 1")
  return "Innervate 3, Power Infusion 9 -> 5, a preset keeps them, the sim's settings set 1"`);
step('More fight settings: the channel end delay and the reaction before a clip', `local F = function() return WLX.cfg.fight end
  assert(F().channelEndDelayMs == 150 and F().clipReaction == true, "the sim's settings: " .. tostring(F().channelEndDelayMs) .. " " .. tostring(F().clipReaction))
  local dl, cl = MOCK.find("FontString", "Channel end delay (ms)"), MOCK.find("FontString", "Reaction before cutting a channel short")
  local e, c; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.parent == dl.parent then e = f elseif f.__kind == "CheckButton" and f.parent == cl.parent then c = f end end
  assert(e and c, "no box / check box"); WLX.refresh(); assert(e.text == "150" and c.checked == true, "shown: " .. e.text .. " " .. tostring(c.checked))
  e:SetText("220"); e.scripts.OnEnterPressed(e); assert(F().channelEndDelayMs == 220, "typed"); e:SetText("9999"); e.scripts.OnEnterPressed(e); assert(F().channelEndDelayMs == 2000, "at most 2000")
  e:SetText("-5"); e.scripts.OnEnterPressed(e); assert(F().channelEndDelayMs == 0 and e.text == "0", "at least 0"); e:SetText("abc"); e.scripts.OnEnterPressed(e); assert(F().channelEndDelayMs == 0, "no number: no change")
  c:SetChecked(false); c.scripts.OnClick(c); assert(F().clipReaction == false, "off"); WLX.refresh(); assert(c.checked == false and e.text == "0", "shown after")
  assert(WLX.characterConfig().fight.channelEndDelayMs == 0 and WLX.characterConfig().fight.clipReaction == false, "your character is simmed with it")
  MOCK.click("Full buffs"); assert(F().channelEndDelayMs == 0 and F().clipReaction == false, "a buff preset leaves the fight alone")
  WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(F().channelEndDelayMs == 0 and F().clipReaction == false, "kept over a reload")
  MOCK.click("Back to the sim's settings"); assert(F().channelEndDelayMs == 150 and F().clipReaction == true, "back to the sim's settings"); assert(e.text == "150" and c.checked == true, "shown after the reset")
  local tips = {}; for i, w in ipairs({ e, c }) do w.scripts.OnEnter(w); tips[i] = GameTooltip.text; w.scripts.OnLeave(w) end
  assert(tips[1]:find("after a channel", 1, true) and tips[2]:find("exactly on the tick", 1, true), "tooltips")
  -- each in a row of its own, nothing over another, inside the page at the window's smallest width (a letter counted as 6 wide)
  local function x(o) return o.points[1][4] end
  assert(dl.parent ~= cl.parent and dl.parent.height == 24 and cl.parent.height == 24, "rows of their own")
  assert(x(dl) + #dl.text * 6 <= x(e) - 5, "the box over its label"); local right = math.max(x(e) + e.width, x(c) + c.width + 2 + #cl.text * 6); assert(right <= 620 - 118 - 3 * 12 - 28, "wider than the page: " .. right)
  return "220; 9999 -> 2000; -5 -> 0; off and on; rows up to " .. right .. " wide"`);
step('Raid setup: the length varies by 5 s by default; in seconds or in % of the length, one box for the one chosen', `local F = function() return WLX.cfg.fight end
  assert(F().durationVarMode == "sec" and F().durationVarSec == 5 and F().durationVarPct == 10, "the sim's settings: " .. tostring(F().durationVarMode) .. " " .. tostring(F().durationVarSec))
  local lab = MOCK.find("FontString", "Give or take"); local e, d
  for _, f in ipairs(MOCK.frames) do if f.parent == lab.parent then if f.__kind == "EditBox" then e = f elseif f.__kind == "Button" and type(f.text) == "table" then d = f end end end
  assert(e and d, "no box / choice beside Give or take"); WLX.refresh()
  local foot = function() return MOCK.findLike("FontString", "^%d+ fights, ").text end
  assert(e.text == "5" and d.text.text == "seconds", "shown: " .. e.text .. " " .. d.text.text); assert(foot() == "10 fights, 175-185 s", "the bottom line: " .. foot())
  e:SetText("8"); e.scripts.OnEnterPressed(e); assert(F().durationVarSec == 8 and F().durationVarPct == 10, "typed seconds"); assert(foot() == "10 fights, 172-188 s", foot())
  e:SetText("900"); e.scripts.OnEnterPressed(e); assert(F().durationVarSec == 600, "at most 600 s"); assert(foot() == "10 fights, 1-359 s", "never below 1 s: " .. foot())
  e:SetText("-3"); e.scripts.OnEnterPressed(e); assert(F().durationVarSec == 0 and foot() == "10 fights, 180 s each", "0: " .. foot())
  e:SetText("8"); e.scripts.OnEnterPressed(e)
  e.scripts.OnEnter(e); local tipSec = GameTooltip.text; e.scripts.OnLeave(e)
  d.scripts.OnClick(d); local pick; for _, f in ipairs(MOCK.frames) do if f.__kind == "FontString" and f.text == "% of the length" and f.parent ~= d and f.parent.shown and f.parent.scripts.OnClick then pick = f.parent end end
  assert(pick, "no % in the list"); pick.scripts.OnClick(pick)
  assert(F().durationVarMode == "pct" and e.text == "10" and d.text.text == "% of the length", "the % way: " .. tostring(F().durationVarMode) .. " " .. e.text .. " " .. d.text.text)
  assert(foot() == "10 fights, 162-198 s", foot())
  e:SetText("20"); e.scripts.OnEnterPressed(e); assert(F().durationVarPct == 20 and F().durationVarSec == 8, "typed %: only the % changes")
  e:SetText("80"); e.scripts.OnEnterPressed(e); assert(F().durationVarPct == 50, "at most 50%"); e:SetText("20"); e.scripts.OnEnterPressed(e)
  e.scripts.OnEnter(e); local tipPct = GameTooltip.text; e.scripts.OnLeave(e)
  assert(tipSec:find("seconds", 1, true) and tipPct:find("percent", 1, true) and tipPct ~= tipSec, "tooltips: " .. tipSec .. " / " .. tipPct)
  d.scripts.OnEnter(d); local tipD = GameTooltip.text; d.scripts.OnLeave(d); assert(tipD:find("Only the one chosen is used", 1, true), tipD)
  local c = WLX.characterConfig(); assert(c.fight.durationVarMode == "pct" and c.fight.durationVarPct == 20, "your character is simmed with it")
  WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(F().durationVarMode == "pct" and F().durationVarPct == 20 and F().durationVarSec == 8, "kept over a reload")
  MOCK.click("Back to the sim's settings"); WLX.refresh(); assert(F().durationVarMode == "sec" and F().durationVarSec == 5 and e.text == "5" and d.text.text == "seconds", "back to the sim's settings")
  local function x(o) return o.points[1][4] end
  assert(x(lab) + #lab.text * 6 <= x(e) - 5, "the box over its label"); assert(x(e) + e.width <= x(d) - 4, "the box over the choice")
  for _, it in ipairs({ "seconds", "% of the length" }) do assert(6 + #it * 6 + 14 <= d.width, it .. " wider than its box") end
  local right = x(d) + d.width; assert(right <= 620 - 118 - 3 * 12 - 28, "wider than the page: " .. right)
  return "5 s; 8 s; 600 at most; 20%; kept; back to 5 s; the row " .. right .. " wide"`);
step('sim builds with your gear', 'WLX.db.options.weights = false; MOCK.click("Rank builds"); ' + pump + '; local r = WLX.lastResult; WLX.lastRank = r; assert(r.kind == "rank" and #r.rows == #WLX.BUILDS + 1, "rows " .. tostring(r.rows and #r.rows)); return r.rows[1].build.short .. " first with " .. string.format("%.1f", r.rows[1].res.dps) .. ", my character at place " .. (function() for i = 1, #r.rows do if r.rows[i].build.key == "character" then return i end end end)()');
step('click a ranking row and go back', `local row; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.onClick and f.shown then row = f; break end end
  assert(row, "no clickable row"); row.scripts.OnClick(row); assert(MOCK.findLike("FontString", "back to the ranking"), "no way back shown")
  local subs = 0; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.scripts.OnClick and f.height == 14 then subs = subs + 1; f.scripts.OnClick(f) end end
  assert(subs == 3, "a line under each page's result: " .. subs); assert(MOCK.findLike("FontString", "^Best with your gear: "), "ranking not shown again")
  local use = MOCK.find("Button", "Use this rotation"); assert(not use:IsShown(), "the ranking itself has no rotation to use")
  local pick; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.onClick and f.shown and not f.label.text:find("(you)", 1, true) then pick = f; break end end
  pick.scripts.OnClick(pick); assert(use:IsShown(), "a build from the ranking can be your rotation"); use.scripts.OnClick(use)
  assert(WLX.findTemplate(WLX.db.options.template) and MOCK.findLike("FontString", "Your rotation is now "), "not your rotation"); WLX.db.options.template = nil
  WLX.showResult(WLX.lastRank)`);
const settingsCode = 'WFS1:' + Buffer.from(JSON.stringify(JSON.parse(JSON.stringify(WL.settingsSnapshot(Object.assign(JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG)), {})))))).toString('base64');
const b2 = JSON.parse(JSON.stringify(WL.BUILDS[WL.BUILDS.length - 1]));   // the last ready build
const buildCode = 'WFB1:' + Buffer.from(JSON.stringify({ v: 1, short: 'My web build', talents: b2.talents, pet: b2.pet, sacrifice: b2.sacrifice || null, oil: b2.oil, rotation: b2.rotation, p: b2.params, aw: b2.actWhen, rules: b2.rules })).toString('base64');
step('codes: load settings, load a build, make both codes', `local box; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and not f.template then box = f end end; assert(box, "no code box")
  box:SetText(${JSON.stringify(settingsCode)}); MOCK.click("Load the code")
  box:SetText(${JSON.stringify(buildCode)}); MOCK.click("Load the code"); assert(#WLX.imported == 1 and WLX.db.options.template == "import1", "build not imported")
  box:SetText("nonsense"); MOCK.click("Load the code")
  MOCK.click("My settings"); assert(box:GetText():sub(1, 5) == "WFS1:"); local o = WLX.decodeSettings(box:GetText()); assert(o.gear.sp == WLX.char.gear.sp, "the code carries the character's gear")
  MOCK.click("My build"); assert(box:GetText():sub(1, 5) == "WFB1:"); local b = WLX.decodeBuild(box:GetText()); assert(b.pet == "imp")
  return "imported: " .. WLX.imported[1].short`);
step('the website\'s presets; settings widgets write through; a loaded build removed', `MOCK.click("Self-buffed"); for k, b in pairs(WLX.cfg.buffs) do assert(not b.on, k) end
  assert(WLX.cfg.debuffs.sunderArmor.on and WLX.cfg.debuffs.faerieFire.on and not WLX.cfg.debuffs.judgementOfWisdom.on, "Self-buffed: Sunder Armor and Faerie Fire only")
  WLX.refresh(); assert(MOCK.findLike("FontString", "^Now: Self%-buffed"), "the preset is named")
  -- Xn 2026-12-18: a None button (nothing ticked) and the In the fight row on My DPS (your numbers with the Raid setup)
  MOCK.click("None"); for _, g in ipairs({ "buffs", "debuffs", "consumables" }) do for k, x in pairs(WLX.cfg[g]) do assert(not x.on, "None: " .. g .. "." .. k) end end
  WLX.refresh(); assert(WLX.presetNow().key == "none" and MOCK.findLike("FontString", "^Now: None"), "None is named")
  local none = WLX.fightStats(); assert(none and MOCK.findLike("FontString", "^In fight"), "the In fight row")
  MOCK.click("Default"); assert(WLX.cfg.buffs.arcaneIntellect.on and WLX.cfg.consumables.flaskSupremePower.on and WLX.presetNow().key == "default", "Default")
  local def = WLX.fightStats(); assert(def.int > none.int and def.sp > none.sp, "Default adds to the In fight numbers: " .. none.int .. " / " .. def.int .. ", " .. none.sp .. " / " .. def.sp)
  assert(type(WLX.fightStatsTip(def)) == "string" and WLX.fightStatsTip(def):find("Arcane Intellect", 1, true), "its tooltip names the buffs")
  MOCK.click("Full buffs"); assert(WLX.cfg.buffs.powerInfusion.on and WLX.cfg.consumables.wizardOil.on and not WLX.cfg.consumables.brilliantWizardOil.on and not WLX.cfg.consumables.spiritOfZanza.on and WLX.presetNow().key == "full", "Full buffs (sim v261: Wizard Oil, no Brilliant Wizard Oil, no Spirit of Zanza)")
  -- sim v263: Headmaster's Charge (party member) is never part of the "max" buffs; its own Raid setup row, with its words
  assert(not WLX.cfg.buffs.headmastersCharge.on, "Full buffs leaves Headmaster's Charge (party member) off")
  local hm; for _, f in ipairs(MOCK.frames) do if f.__kind == "CheckButton" and type(f.label) == "table" and f.label.text == "Headmaster's Charge (party member)" then hm = f end end
  assert(hm and hm.scripts.OnEnter, "its Raid setup row"); hm.scripts.OnEnter(hm)
  assert(GameTooltip.text:find("your own Headmaster's Charge Use then adds nothing: it does not stack", 1, true), "its tooltip: " .. tostring(GameTooltip.text))
  hm:SetChecked(true); hm.scripts.OnClick(hm); assert(WLX.cfg.buffs.headmastersCharge.on and WLX.cfg.buffs.arcaneIntellect.on and WLX.presetNow() == nil, "ticked: beside the other buffs, no preset any more")
  local o = WLX.decodeSettings(WLX.encodeSettings(WLX.cfg)); local seen = false; for _, k in ipairs(o.buffs) do if k == "headmastersCharge" then seen = true end end; assert(seen, "a settings code carries it")
  hm:SetChecked(false); hm.scripts.OnClick(hm); assert(not WLX.cfg.buffs.headmastersCharge.on and WLX.presetNow().key == "full", "unticked: Full buffs again")
  WLX.cfg.buffs.powerInfusion.on = false; WLX.refresh(); assert(WLX.presetNow() == nil and MOCK.findLike("FontString", "^Now: your own choice"), "a change of yours")
  local folds = 0; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.icon and type(f.text) == "table" and f.scripts.OnClick and f.parent and f.parent.parent then folds = folds + 1; f.scripts.OnClick(f); f.scripts.OnClick(f) end end
  assert(folds >= 5, "the lists open and close: " .. folds)
  MOCK.click("Back to the sim's settings")
  local rm; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.text == "Remove" and f.build then rm = f end end
  assert(rm and #WLX.imported == 1, "the loaded build is listed"); WLX.db.options.template = rm.build.key; rm.scripts.OnClick(rm)
  assert(#WLX.imported == 0 and #WLX.db.builds == 0 and WLX.db.options.template == nil, "removed, and no longer the rotation")
  WLX.addImportedBuild(WLX.encodeBuild(WLX.BUILDS[1])); WLX.addImportedBuild(WLX.encodeBuild(WLX.BUILDS[2])); WLX.addImportedBuild(WLX.encodeBuild(WLX.BUILDS[3]))
  WLX.db.options.template = "import3"; assert(WLX.removeImportedBuild(1) and WLX.db.options.template == "import2" and WLX.imported[2].key == "import2" and #WLX.db.builds == 2, "the builds after it move up")
  WLX.removeImportedBuild(1); WLX.removeImportedBuild(1); assert(#WLX.imported == 0); WLX.db.options.template = nil`);
step('My DPS: the In fight row with None and with Full buffs', `MOCK.click("None"); local a = WLX.fightStats()
  MOCK.click("Full buffs"); local b = WLX.fightStats(); local t = WLX.fightStatsTip(b)
  assert(b.int > a.int and b.sp > a.sp and b.critPct > a.critPct, "Full buffs adds")
  assert(WLX.fightStatsTip(a) and not t:find("nothing the sim counts", 1, true), "no empty lines")
  MOCK.click("Default")
  return string.format("None: %d SP, %d Int, %.1f%% crit; Full buffs: %d SP, %d Int, %.1f%% crit; tooltip %d lines: %s", a.sp, a.int, a.critPct, b.sp, b.int, b.critPct, select(2, t:gsub("\\n", "")) + 1, (t:gsub("\\n", " | ")):sub(1, 400))`);
step('Raid setup: the stone (Auto, Spellstone, Firestone; one at a time), Hot Smoked Bass a food; a read character\'s stone counts once', `local C, o = WLX.cfg.consumables, WLX.db.options
  local function box(name) for i, f in ipairs(MOCK.frames) do if f.__kind == "CheckButton" and f.label and f.label.text == name then return f, i end end; error("no check box " .. name) end
  local function tick(cb) cb:SetChecked(true); cb.scripts.OnClick(cb) end
  local auto, ia = box(C.buildOil.name); local ss, is = box(C.majorSpellstone.name); local fs, iff = box(C.majorFirestone.name)
  assert(ia < is and is < iff, "the order: auto, Spellstone, Firestone")
  assert(C.buildOil.on and not C.majorSpellstone.on and not C.majorFirestone.on, "auto by default")
  tick(fs); assert(C.majorFirestone.on and not C.buildOil.on and not C.majorSpellstone.on, "Firestone alone")
  tick(ss); assert(C.majorSpellstone.on and not C.majorFirestone.on and not C.buildOil.on, "Spellstone alone")
  C.bakedSalmon.on = true; tick(box(C.hotSmokedBass.name)); assert(C.hotSmokedBass.on and not C.bakedSalmon.on, "one food")
  local function stones(b, cfg) local n = 0; for _, e in ipairs(WLX.weaponEffects(b, cfg)) do if e == WLX.OILS.spellstone or e == WLX.OILS.firestone then n = n + 1 end end; return n end
  local keep, own = o.stone, nil; for _, b in ipairs(WLX.BUILDS) do if b.oil == "firestone" then own = b end end; assert(own, "a ready build with a Firestone")
  o.stone = "sheet"; local b, cfg = WLX.characterBuildNow(), WLX.characterConfig()
  assert(WLX.stoneKey(b, cfg) == "none" and WLX.stoneKey(own, cfg) == "none" and stones(b, cfg) == 0, "already in my numbers: no stone added")
  o.stone = "firestone"; b, cfg = WLX.characterBuildNow(), WLX.characterConfig()
  assert(WLX.stoneKey(b, cfg) == "spellstone" and WLX.stoneKey(own, cfg) == "spellstone" and stones(b, cfg) == 1, "Raid setup's single stone for every build, one stone")
  tick(auto); b, cfg = WLX.characterBuildNow(), WLX.characterConfig()
  assert(WLX.stoneKey(b, cfg) == "firestone" and stones(b, cfg) == 1, "auto: the stone picked for the character")
  o.stone = keep; MOCK.click("Back to the sim's settings"); assert(WLX.cfg.consumables.buildOil.on and not WLX.cfg.consumables.hotSmokedBass.on, "back to the sim's settings")
  return "order and one-of-a-group ok; sheet: none, add Firestone + Raid Spellstone: Spellstone, + Auto: Firestone"`);
step('stop a running sim','WLX.db.options.fights = 5000; MOCK.click("Sim"); MOCK.frame(); assert(WLX.jobRunning()); MOCK.click("Stop"); assert(not WLX.jobRunning()); WLX.db.options.fights = 10');
part = 1;
const frames = 'for i = 1, 16 do MOCK.frame() end';
step('item link window: a ring against both rings', `MOCK.refItem = 1001; ItemRefTooltip.shown = true; ${frames}
  assert(WarlockSimItemPanel and WarlockSimItemPanel:IsShown(), "no panel under the item window"); MOCK.click("Sim this item"); assert(WLX.jobRunning(), "no item sim started"); ${pump}; ${frames}
  local t = WarlockSimItemPanel.text.text
  assert(t:find("Instead of Old Band", 1, true) and t:find("Instead of Plain Loop", 1, true), "both rings: " .. t)
  assert(t:find("Change: +8 spell power, +1% hit, +10 Intellect, -8 Stamina", 1, true), "difference to Old Band: " .. t)
  assert(t:find("Change: +20 spell power, +1% hit, +10 Intellect, -3 Spirit", 1, true), "difference to Plain Loop: " .. t)
  assert(t:find("Enchant ignored: +30 Spell Power on Old Band. Both sides are simmed without it.", 1, true), "Old Band's enchant is left out and named: " .. t)
  local _, ignored = t:gsub("Enchant ignored", ""); assert(ignored == 1, "Plain Loop has no enchant: " .. t)
  assert(t:find("DPS as you are. ", 1, true), "Plain Loop's side is as you are: " .. t)
  assert(WLX.db.lastItem.against[2].unknown[1]:find("Summons a cat") and t:find("Not counted on Plain Loop: Use: Summons a cat", 1, true), "the Use line is noted as not counted: " .. t)
  return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("%c", " / "))`);
step('item link window: second click reuses the run as you are', `MOCK.refItem = 1003; ${frames}; MOCK.click("Sim this item"); local _, total = WLX.jobProgress(); assert(total == 150, "fights planned: " .. tostring(total)); ${pump}; ${frames}
  assert(WarlockSimItemPanel.text.text:find("Instead of Old Band", 1, true)); assert(WarlockSimItemPanel.text.text:find("You wear one of these already", 1, true))`);
step('item link window: unique rings (sim v237: Don Julio\'s and Don Rodrigo\'s Band, one of the two) only in the place of the one they clash with', `MOCK.items[19325] = { name = "Don Julio's Band", loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_STAMINA_SHORT = 10 }, lines = { "Don Julio's Band", 'Unique', '+10 Stamina' } }
  MOCK.items[21563] = { name = "Don Rodrigo's Band", loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_STAMINA_SHORT = 6 }, lines = { "Don Rodrigo's Band", 'Unique', '+6 Stamina' } }
  MOCK.items[1030] = { name = 'Rune Ring', loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_STAMINA_SHORT = 4 }, lines = { 'Rune Ring', 'Unique-Equipped: Rune of Tests (1)', '+4 Stamina' } }
  MOCK.items[1031] = { name = 'Other Rune Ring', loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_STAMINA_SHORT = 5 }, lines = { 'Other Rune Ring', 'Unique-Equipped: Rune of Tests (1)', '+5 Stamina' } }
  local function sim(id) MOCK.refItem = id; ${frames}; MOCK.click("Sim this item"); ${pump}; ${frames}; return WarlockSimItemPanel.text.text end
  MOCK.equipped[12] = 19325; local t = sim(21563)
  assert(t:find("Instead of Don Julio's Band", 1, true) and not t:find("Instead of Old Band", 1, true), "only in the place of Don Julio's Band: " .. t)
  assert(t:find('Only one of "Don\\'s Band" can be worn', 1, true), "says why: " .. t)
  t = sim(19325); assert(t:find("You are wearing this. It is worth", 1, true), "a unique ring you wear is not put in your other slot: " .. t)
  MOCK.equipped[12] = 1030; t = sim(1031); assert(t:find("Instead of Rune Ring", 1, true) and not t:find("Instead of Old Band", 1, true) and t:find('Only one of "Rune of Tests"', 1, true), "a category of the tooltip: " .. t)
  t = sim(19325); assert(t:find("Instead of Old Band", 1, true) and t:find("Instead of Rune Ring", 1, true) and not t:find("Only one of", 1, true), "no clash: both rings: " .. t)
  MOCK.equipped[12] = 1003; ItemRefTooltip.shown = true
  return "Don Rodrigo's Band in the place of Don Julio's Band only; a worn unique ring: its worth; a tooltip category"`);
step('item link window: two-hand weapon, off-hand, worn item, not wearable, switched off',`MOCK.refItem = 1004; ${frames}; MOCK.click("Sim this item"); ${pump}; ${frames}
  assert(WarlockSimItemPanel.text.text:find("Instead of Short Blade and Orb", 1, true), WarlockSimItemPanel.text.text)
  assert(WarlockSimItemPanel.text.text:find("+15 spell power, +1% crit", 1, true), WarlockSimItemPanel.text.text)
  assert(WarlockSimItemPanel.text.text:find("Enchant ignored: +8 Intellect on Orb.", 1, true) and WarlockSimItemPanel.text.text:find("as you are (without the enchant)", 1, true), "the Orb's enchant: " .. WarlockSimItemPanel.text.text)
  MOCK.equipped[16] = 1004; MOCK.equipped[17] = nil; MOCK.refItem = 1006; ${frames}; MOCK.click("Sim this item"); assert(not WLX.jobRunning()); assert(WarlockSimItemPanel.text.text:find("two-hand weapon", 1, true))
  MOCK.refItem = 1004; ${frames}; MOCK.click("Sim this item"); assert(WLX.jobRunning(), "a worn item is simmed against an empty slot"); ${pump}; ${frames}
  assert(WarlockSimItemPanel.text.text:find("You are wearing this. It is worth", 1, true) and WarlockSimItemPanel.text.text:find("It gives: 60 spell power, 1% crit", 1, true), WarlockSimItemPanel.text.text)
  MOCK.refItem = 1007; ${frames}; assert(not WarlockSimItemPanel:IsShown(), "bread gets no button")
  MOCK.refItem = 1001; ${frames}; assert(WarlockSimItemPanel:IsShown()); WLX.db.options.itemClick = "off"; ${frames}; assert(not WarlockSimItemPanel:IsShown()); WLX.db.options.itemClick = "shift-right"
  ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}; assert(not WarlockSimItemPanel:IsShown()); MOCK.equipped[16] = 1005; MOCK.equipped[17] = 1006`);
step('Shift+right-click an item in a bag: the panel opens at the mouse and the sim starts', `MOCK.keys = { shift = true }; MOCK.button = "RightButton"; HandleModifiedItemClick(MOCK.link(1001), MOCK.bagLocation()); MOCK.keys = {}
  assert(WarlockSimItemPanel:IsShown() and WLX.jobRunning(), "no panel or no sim after the click"); assert(WarlockSimItemPanel.title.text == "Ring of Tests" and WarlockSimItemPanel.title:IsShown(), "title")
  ${pump}; ${frames}; assert(WarlockSimItemPanel.text.text:find("Instead of Old Band", 1, true) and WarlockSimItemPanel.text.text:find("Instead of Plain Loop", 1, true), WarlockSimItemPanel.text.text)
  WarlockSimItemPanel.close.scripts.OnClick(WarlockSimItemPanel.close); assert(not WarlockSimItemPanel:IsShown(), "the close button hides it")`);
step('Shift+right-click a slot of the character sheet: what the worn item is worth', `MOCK.keys = { shift = true }; MOCK.button = "RightButton"; PaperDollItemSlotButton_OnModifiedClick(MOCK.slot(11), "RightButton"); MOCK.keys = {}
  assert(WLX.jobRunning(), "no sim: the game ends this click before its general item handler, the slot hook must catch it"); ${pump}; ${frames}
  assert(WarlockSimItemPanel.text.text:find("You are wearing this. It is worth", 1, true) and WarlockSimItemPanel.text.text:find("It gives: 12 spell power, 8 Stamina", 1, true), WarlockSimItemPanel.text.text)
  assert(WarlockSimItemPanel.text.text:find("Enchant ignored: +30 Spell Power on Old Band.", 1, true), "a worn item's own enchant: " .. WarlockSimItemPanel.text.text)
  local worth = tonumber((WarlockSimItemPanel.text.text:gsub("|c%x%x%x%x%x%x%x%x", ""):match("worth:%c([%d%.]+) DPS"))); assert(worth and worth > 0, "worth is a positive number: " .. WarlockSimItemPanel.text.text); return worth .. " DPS"`);
step('other clicks are left alone', `WarlockSimItemPanel:Hide(); MOCK.button = "RightButton"; local bag = MOCK.bagLocation()
  MOCK.keys = { alt = true, shift = true }; HandleModifiedItemClick(MOCK.link(1001), bag); assert(not WarlockSimItemPanel:IsShown() and not WLX.jobRunning(), "Shift+Alt+right")
  MOCK.keys = { alt = true }; HandleModifiedItemClick(MOCK.link(1001), bag); assert(not WarlockSimItemPanel:IsShown(), "Alt+right is no longer the click")
  MOCK.keys = { shift = true }; MOCK.button = "LeftButton"; HandleModifiedItemClick(MOCK.link(1001), bag); assert(not WarlockSimItemPanel:IsShown(), "Shift+left (the chat link click)")
  MOCK.button = "RightButton"; HandleModifiedItemClick(MOCK.link(1007), bag); assert(not WarlockSimItemPanel:IsShown(), "bread")
  HandleModifiedItemClick(nil, nil); PaperDollItemSlotButton_OnModifiedClick(MOCK.slot(5), "RightButton"); assert(not WarlockSimItemPanel:IsShown(), "an empty slot")
  WLX.db.options.itemClick = "off"; HandleModifiedItemClick(MOCK.link(1001), bag); PaperDollItemSlotButton_OnModifiedClick(MOCK.slot(11), "RightButton"); assert(not WarlockSimItemPanel:IsShown(), "switched off")
  WLX.db.options.itemClick = "shift-right"; MOCK.keys = {}`);
step('a loot roll popup: a Sim button beside it sims the item', `GroupLootFrame1 = CreateFrame('Frame', 'GroupLootFrame1'); GroupLootFrame1.rollID = 7
  MOCK.rolls = { [7] = 1001 }; function GetLootRollItemLink(id) local it = MOCK.rolls[id]; return it and MOCK.link(it) or nil end
  MOCK.fire("START_LOOT_ROLL", 7, 60000)   -- the roll begins: the Sim buttons are looked for from now on
  ${frames}; local b; for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.text == 'Sim' then b = f end end
  assert(b and b:IsShown() and b.anchor == GroupLootFrame1, 'no Sim button beside the roll popup')
  b.scripts.OnClick(b, 'LeftButton'); assert(WarlockSimItemPanel:IsShown() and WLX.jobRunning(), 'no panel or no sim after the click'); assert(WarlockSimItemPanel.title.text == 'Ring of Tests', 'title')
  ${pump}; ${frames}; assert(WarlockSimItemPanel.text.text:find('Instead of Old Band', 1, true), WarlockSimItemPanel.text.text); WarlockSimItemPanel:Hide()
  MOCK.rolls[7] = 1007; ${frames}; assert(not b:IsShown(), 'bread (not wearable): no button')
  MOCK.rolls[7] = 1001; ${frames}; assert(b:IsShown(), 'back'); WLX.db.options.itemClick = 'off'; ${frames}; assert(not b:IsShown(), 'off together with item sims')
  WLX.db.options.itemClick = 'shift-right'; GroupLootFrame1:Hide(); ${frames}; assert(not b:IsShown(), 'gone with the popup')`);
step('EllesmereUI loot rolls: each live gear row gets its own Sim button', `
  local anchor = CreateFrame('Frame', 'EllesmereUILootRolls', UIParent)
  local ring, staff, bread, preview = CreateFrame('Frame', nil, anchor), CreateFrame('Frame', nil, anchor),
    CreateFrame('Frame', nil, anchor), CreateFrame('Frame', nil, anchor)
  ring.data = { rollID = 10, link = MOCK.link(1001) }; staff.data = { rollID = 11, link = MOCK.link(1004) }
  bread.data = { rollID = 12, link = MOCK.link(1007) }; preview.data = { link = MOCK.link(1001) }
  local function button(row)
    local found
    for _, f in ipairs(MOCK.frames) do
      if f.__kind == 'Button' and f.text == 'Sim' and f.anchor == row and f:IsVisible() then
        assert(not found, 'duplicate Sim button'); found = f
      end
    end
    return found
  end
  MOCK.fire("START_LOOT_ROLL", 10, 60000); ${frames}; ${frames}; local a, b = button(ring), button(staff)
  assert(a and b, 'no Sim buttons beside the EllesmereUI rows')
  assert(not button(bread) and not button(preview), 'bread or preview got a Sim button')
  assert(a:GetPoint() == 'RIGHT', 'Sim normally sits to the left of the row')
  ring.GetLeft = function() return 10 end; ${frames}
  local side, relative, edge, offset = a:GetPoint()
  assert(side == 'LEFT' and relative == ring and edge == 'RIGHT' and offset > 0, 'Sim stays beside a left-docked row')
  ring.GetLeft = function() return 200 end; ${frames}; assert(a:GetPoint() == 'RIGHT', 'Sim returns to the left')
  bread.data = { rollID = 15 }; ${frames}; assert(not button(bread), 'no Sim before the gear link is available')
  MOCK.rolls[15] = 1004; ${frames}; assert(button(bread), 'an initially missing link can arrive later'); MOCK.rolls[15] = nil
  a.scripts.OnClick(a, 'LeftButton'); assert(WLX.jobRunning() and WarlockSimItemPanel.title.text == 'Ring of Tests')
  ${pump}; ${frames}; assert(WarlockSimItemPanel.text.text:find('Instead of Old Band', 1, true)); WarlockSimItemPanel:Hide()
  staff.data.done = true; b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'finished roll can be clicked')
  ${frames}; assert(not b:IsVisible(), 'finished roll still has a Sim button')
  ring.data.closed = true; ${frames}; assert(not a:IsVisible(), 'closed roll still has a Sim button')
  staff:Hide(); staff.data = nil; staff.data = { rollID = 13, link = MOCK.link(1004) }; staff:Show()
  ${frames}; assert(button(staff) == b, 'a pooled row needs only one button')
  staff:Hide(); staff.data = nil; assert(not b:IsVisible(), 'released row still shows its button')
  staff.data = { rollID = 14, link = MOCK.link(1001) }; staff:Show()
  b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'click while the row is being reused')
  ${frames}; assert(button(staff) == b); b.scripts.OnClick(b, 'LeftButton')
  assert(WLX.jobRunning() and WarlockSimItemPanel.title.text == 'Ring of Tests', 'the reused row sims its new item')
  WLX.cancelJob(); WarlockSimItemPanel:Hide()
  WLX.db.options.itemClick = 'off'; b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'off before the next update')
  ${frames}; assert(not b:IsVisible(), 'off hides the button'); WLX.db.options.itemClick = 'shift-right'
  ${frames}; assert(button(staff) == b); anchor:Hide(); assert(not b:IsVisible(), 'hiding the anchor hides Sim immediately')
  b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'hidden ancestor blocks clicks')`);
step('ElvUI loot rolls: queued bars, compact rows and the item icon', `
  local parent = CreateFrame('Frame', 'ElvUIParent', UIParent); parent:SetScale(0.8)
  local bar
  for i = 1, 9 do bar = CreateFrame('Frame', 'ElvUI_LootRollFrame' .. i, parent) end
  local icon = CreateFrame('Button', nil, bar); bar.button = icon
  icon.questIcon = icon:CreateTexture(nil, 'OVERLAY'); icon.questIcon:Hide()
  bar.rollID, icon.rollID, icon.link = 20, 20, MOCK.link(1001)
  bar.GetRight = function() return 1100 end; UIParent.GetRight = function() return 1000 end
  MOCK.fire("START_LOOT_ROLL", 20, 60000); ${frames}; local b
  for _, f in ipairs(MOCK.frames) do
    if f.__kind == 'Button' and f.text == 'Sim' and f.parent == bar and f:IsVisible() then b = f end
  end
  assert(b, 'no Sim button on the ninth ElvUI roll bar')
  local side, relative, edge = b:GetPoint()
  assert(side == 'LEFT' and relative == bar and edge == 'RIGHT', 'Sim avoids the item icon on the left')
  bar.pass = CreateFrame('Button', nil, bar); bar.pass.GetRight = function() return 1130 end
  ${frames}; assert(select(2, b:GetPoint()) == bar.pass, 'Sim clears Pass when the controls extend right of the bar')
  bar.pass.GetRight = function() return 1095 end
  bar.GetRight = function() return 1240 end; ${frames}; side, relative, edge = b:GetPoint()
  assert(side == 'RIGHT' and relative == icon and edge == 'LEFT', 'Sim fits to the left of the icon at the screen edge')
  icon.questIcon:Show(); ${frames}; assert(select(2, b:GetPoint()) == icon.questIcon, 'Sim makes room for the quest icon')
  icon.questIcon:Hide(); ${frames}; assert(select(2, b:GetPoint()) == icon, 'Sim returns next to the item icon')
  bar.need = CreateFrame('Button', nil, bar); bar.need.GetLeft = function() return 1000 end; icon.GetLeft = function() return 1100 end
  ${frames}; assert(select(2, b:GetPoint()) == bar.need, 'Sim clears Need when the controls extend left of the icon')
  bar.GetCenter = function() return 1200, 250 end; bar.need.GetCenter = function() return 1020, 279 end
  bar:SetHeight(14); ${frames}
  assert(b:GetHeight() * b:GetEffectiveScale() <= bar:GetHeight() * bar:GetEffectiveScale() + 0.001, 'compact rolls do not overlap')
  local _, _, _, _, y = b:GetPoint()
  assert(math.abs(279 + y * b:GetEffectiveScale() / bar:GetEffectiveScale() - 250) < 0.001, 'Sim stays vertically centered on the bar')
  bar.rollID = nil; b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'cancel leaves a stale link on the icon')
  bar.rollID, icon.rollID = 21, 21; b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'same link on a queued roll still needs a refresh')
  ${frames}; b.scripts.OnClick(b, 'LeftButton')
  assert(WLX.jobRunning() and WarlockSimItemPanel.title.text == 'Ring of Tests', 'the queued roll starts the matching item sim')
  WLX.cancelJob(); WarlockSimItemPanel:Hide()
  bar.rollID, icon.rollID, icon.link = 22, 22, MOCK.link(1007); ${frames}; assert(not b:IsVisible(), 'bread has no Sim button')
  bar.rollID, icon.rollID, icon.link = 23, 23, MOCK.link(1001); ${frames}; assert(b:IsVisible(), 'back')
  bar.button = 5; ${frames}; assert(not b:IsVisible(), 'a row that looks different keeps its button')
  b.link, b.rollID = MOCK.link(1001), 23; b:Show(); b.scripts.OnClick(b, 'LeftButton'); assert(not WLX.jobRunning(), 'a click on it sims')
  local other = EllesmereUILootRolls; EllesmereUILootRolls = 5; GroupLootFrame1.rollID = 7; MOCK.rolls[7] = 1001; GroupLootFrame1:Show(); ${frames}
  local blizz; for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.text == 'Sim' and f.anchor == GroupLootFrame1 and f:IsVisible() then blizz = f end end
  assert(blizz, 'the standard popup lost its button'); GroupLootFrame1:Hide(); EllesmereUILootRolls = other; ${frames}; assert(not blizz:IsVisible(), 'gone with the popup')
  bar.button = icon; ${frames}; assert(b:IsVisible(), 'back when the row is as before')
  parent:Hide(); UIParent.GetRight = nil`);
// --- loot rolls cost nothing while there is none (ItemUI.lua) ---
step('loot rolls: looked at only around a roll, and in a group once a second', `local looks, keep = 0, GroupLootFrame1
  assert(getmetatable(_G) == nil, "the stand-in game has a metatable on _G")
  GroupLootFrame1 = nil; setmetatable(_G, { __index = function(_, k) if k == "GroupLootFrame1" then looks = looks + 1 end end })
  local ok, err = pcall(function()
    for i = 1, 400 do MOCK.frame() end                       -- 6.4 s: the looks after the last roll are over
    looks = 0; for i = 1, 300 do MOCK.frame() end; assert(looks == 0, "roll popups looked for " .. looks .. " times with no roll")
    MOCK.fire("START_LOOT_ROLL", 7, 60000); ${frames}; assert(looks > 0, "not looked for after a roll began")
    for i = 1, 400 do MOCK.frame() end; looks = 0; for i = 1, 300 do MOCK.frame() end; assert(looks == 0, "still looked for after the roll: " .. looks)
    IsInGroup = function() return true end; MOCK.fire("GROUP_ROSTER_UPDATE"); looks = 0; for i = 1, 300 do MOCK.frame() end
    assert(looks >= 3 and looks <= 6, "in a group: once a second, but " .. looks .. " times in 4.8 s")
    IsInGroup = nil; MOCK.fire("GROUP_ROSTER_UPDATE"); looks = 0; for i = 1, 300 do MOCK.frame() end; assert(looks == 0, "out of the group: " .. looks)
  end)
  setmetatable(_G, nil); GroupLootFrame1, IsInGroup = keep, nil
  if not ok then error(err, 0) end
  -- in a group, a popup whose event was not seen: its Sim button within about a second
  IsInGroup = function() return true end; MOCK.fire("GROUP_ROSTER_UPDATE"); GroupLootFrame1.rollID = 7; MOCK.rolls[7] = 1001; GroupLootFrame1:Show()
  for i = 1, 80 do MOCK.frame() end
  local b; for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.text == 'Sim' and f.anchor == GroupLootFrame1 and f:IsVisible() then b = f end end
  assert(b, "no Sim button for a popup whose event was not seen")
  GroupLootFrame1:Hide(); ${frames}; assert(not b:IsVisible(), "gone with the popup"); IsInGroup = nil; MOCK.fire("GROUP_ROSTER_UPDATE")`);
step('the click can be chosen; the tip names it', `local bag = MOCK.bagLocation()
  assert(MOCK.findLike("FontString", "Shift %+ right%-click any item"), "the tip line names Shift + right-click")
  WLX.db.options.itemClick = "alt-right"; WLX.refresh(); assert(MOCK.findLike("FontString", "Alt %+ right%-click any item"), "the tip follows the choice")
  MOCK.keys = { shift = true }; MOCK.button = "RightButton"; HandleModifiedItemClick(MOCK.link(1001), bag); assert(not WarlockSimItemPanel:IsShown(), "Shift+right no longer")
  MOCK.keys = { alt = true }; PaperDollItemSlotButton_OnModifiedClick(MOCK.slot(12), "RightButton"); assert(WarlockSimItemPanel:IsShown() and WLX.jobRunning(), "Alt+right on a slot once chosen")
  local _, total = WLX.jobProgress(); assert(total == 150, "one sim, not two (both hooks saw the click): " .. tostring(total)); WLX.cancelJob(); WarlockSimItemPanel:Hide()
  WLX.db.options.itemClick = "alt-left"; MOCK.button = "LeftButton"; HandleModifiedItemClick(MOCK.link(1001), bag); assert(WarlockSimItemPanel:IsShown(), "Alt+left once chosen"); WLX.cancelJob(); WarlockSimItemPanel:Hide()
  WLX.db.options.itemClick = "off"; WLX.refresh(); assert(MOCK.findLike("FontString", "Item sims are switched off"), "the tip says when it is off")
  WLX.db.options.itemClick = "shift-right"; MOCK.keys = {}; MOCK.button = nil; WLX.refresh(); WLX.cancelJob()`);
step('a saved Alt + right-click from the version before moves to the new default once', `local o = WarlockSimDB.options
  o.itemClick = "alt-right"; o.itemClickDefault = nil; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db.options.itemClick == "shift-right", "moved over")
  WLX.db.options.itemClick = "alt-right"; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db.options.itemClick == "alt-right", "a choice made afterwards stays"); WLX.db.options.itemClick = "shift-right"`);
step('Items: the last 10 item sims, newest first; a click sims one again', `local list = WLX.itemHistory(); assert(#list >= 3 and #list <= 10, "item sims kept: " .. #list)
  local seen = {}; for _, h in ipairs(list) do local k = h.link .. tostring(h.worn); assert(not seen[k], "twice: " .. h.link); seen[k] = true; assert(h.text:find("DPS", 1, true), h.text) end
  local e = WarlockSimDB.chars["Tester"]; for i = 1, 10 do table.insert(e.items, 1, { link = "|cffffffff|Hitem:" .. (5000 + i) .. "::::::::60:::::|h[Filler " .. i .. "]|h|r", text = "+1.0 DPS" }) end
  MOCK.keys = { shift = true }; MOCK.button = "RightButton"; HandleModifiedItemClick(MOCK.link(1002), MOCK.bagLocation()); MOCK.keys = {}; ${pump}; for i = 1, 16 do MOCK.frame() end
  list = WLX.itemHistory(); assert(#list == 10 and list[1].link == MOCK.link(1002), "10 kept, the newest first: " .. #list)
  WarlockSimItemPanel:Hide(); WLX.selectPage("items"); WLX.refresh()
  local row; for _, f in ipairs(MOCK.frames) do if f.__kind == "Button" and f.index == 1 and f.link then row = f end end
  assert(row and row.shown and row.name.text:find("Band", 1, true), "the newest is the first row"); row.scripts.OnEnter(row); row.scripts.OnLeave(row)
  row.scripts.OnClick(row); assert(WarlockSimItemPanel:IsShown(), "a click opens the panel"); ${pump}; for i = 1, 16 do MOCK.frame() end; WarlockSimItemPanel:Hide()
  for i = #e.items, 1, -1 do if e.items[i].link:find("Filler", 1, true) then table.remove(e.items, i) end end; WLX.selectPage("dps")
  return "10 kept, the newest first; a click sims it again"`);
step('my character stands out in the list of builds', `WLX.showResult(WLX.lastRank); local row = MOCK.findLike("FontString", "%(you%)"); assert(row and row.text:find("|cffffd100", 1, true), "no gold row for the character")`);
const bg = 'local n = 0; repeat MOCK.frame(); n = n + 1 until (n > 40 and not WLX.backgroundRunning() and not WLX.jobRunning()) or n > 3000000; for i = 1, 25 do MOCK.frame() end';
part = 2;
step('character sheet: a number over every worn item, the total over the character', `WLX.db.options.itemFights = 40; PaperDollFrame.shown = true; ${bg}
  local ring, loop, blade, orb = tonumber(MOCK.sheetText(11)), tonumber(MOCK.sheetText(12)), tonumber(MOCK.sheetText(16)), tonumber(MOCK.sheetText(17))
  assert(ring and loop and blade and orb, "a number on each worn item: " .. tostring(MOCK.sheetText(11)) .. " / " .. tostring(MOCK.sheetText(12)) .. " / " .. tostring(MOCK.sheetText(16)) .. " / " .. tostring(MOCK.sheetText(17)))
  assert(blade > orb and orb > 0, "30 spell power is worth more than 15: " .. blade .. " against " .. orb)
  assert(MOCK.sheetText(1) == "", "an empty slot has no number")
  local t = MOCK.findLike("FontString", "%d DPS|r$"); assert(t, "no total over the character"); local s = WLX.sheetState(); assert(s.base > 500 and s.n == 40)
  return "ring " .. ring .. ", loop " .. loop .. ", main hand " .. blade .. ", off-hand " .. orb .. " of " .. string.format("%.0f", s.base) .. " DPS"`);
step('character sheet: nothing is simmed again while nothing changes', `local before = WLX.sheetState().base; for i = 1, 60 do MOCK.frame() end; assert(not WLX.backgroundRunning() and WLX.sheetState().base == before)`);
step('character sheet: a new item starts the work again; a sim of yours goes first', `MOCK.equipped[11] = 1001; for i = 1, 25 do MOCK.frame() end
  assert(WLX.backgroundRunning(), "the background work did not start for the new item"); assert(not WLX.jobRunning(), "background work does not count as a sim of yours")
  MOCK.click("Sim"); assert(WLX.jobRunning() and not WLX.backgroundRunning(), "your own sim takes over")
  ${pump}; ${bg}
  local ring = tonumber(MOCK.sheetText(11)); assert(ring and ring > 0, "the new ring has its number after the work was taken up again: " .. tostring(MOCK.sheetText(11)))
  assert(WLX.sheetState().worth[11].link == MOCK.link(1001)); MOCK.equipped[11] = 1002`);
step('character sheet: switched off and on; not while fighting', `WLX.db.options.sheetNumbers = false; for i = 1, 25 do MOCK.frame() end; assert(not WLX.backgroundRunning(), "off: no work")
  WLX.db.options.sheetNumbers = true; MOCK.combat = true; for i = 1, 25 do MOCK.frame() end; assert(not WLX.backgroundRunning(), "no work is started in combat")
  MOCK.combat = false; ${bg}; assert(tonumber(MOCK.sheetText(11)), "numbers are back after the fight")
  PaperDollFrame.shown = false; WLX.db.options.itemFights = 150`);
step('character sheet: the numbers over the items switched off, the total stays', `WLX.db.options.sheetItems = false; PaperDollFrame.shown = true; MOCK.equipped[11] = 1001; ${bg}
  assert(MOCK.sheetText(11) == '' and MOCK.sheetText(16) == '', 'no number over an item: ' .. tostring(MOCK.sheetText(11)))
  assert(MOCK.findLike('FontString', '%d DPS|r$'), 'the total stays'); assert(WLX.sheetState().worth[11] == nil or WLX.sheetState().worth[11].link ~= MOCK.link(1001), 'an item was simmed although switched off')
  WLX.db.options.sheetItems = true; ${bg}; assert(tonumber(MOCK.sheetText(11)), 'back on: the number is worked out'); MOCK.equipped[11] = 1002; ${bg}; PaperDollFrame.shown = false`);
step('character sheet: the numbers are kept over a reload, nothing is simmed again', `PaperDollFrame.shown = true; ${bg}; local before = WLX.sheetState().base
  MOCK.fire("PLAYER_LOGOUT"); local e = WarlockSimDB.chars["Tester"]; assert(e and e.sheet and e.sheet.base == before, "not saved at logout")
  e.sheet.base = 1234.4; MOCK.fire("PLAYER_LOGIN"); assert(WLX.sheetState().base == 1234.4, "not put back at login")
  for i = 1, 25 do MOCK.frame() end; assert(not WLX.backgroundRunning(), "simmed again although nothing changed"); assert(MOCK.findLike("FontString", "1234 DPS"), "the kept total is shown")
  MOCK.equipped[11] = 1001; ${bg}; assert(WLX.sheetState().base ~= 1234.4, "a changed item works it out again"); MOCK.equipped[11] = 1002; ${bg}; PaperDollFrame.shown = false`);
step('character sheet: the work rests while the sheet is closed or you fight, and goes on where it was', `WLX.db.options.itemFights = 40; PaperDollFrame.shown = true; ${bg}
  local resumes, reads, resume, read = 0, 0, coroutine.resume, WLX.doReadCharacter
  coroutine.resume = function(...) resumes = resumes + 1; return resume(...) end
  WLX.doReadCharacter = function(...) reads = reads + 1; return read(...) end
  local ok, err = pcall(function()
    MOCK.equipped[11] = 1001; local n = 0; repeat MOCK.frame(); n = n + 1 until WLX.backgroundRunning() or n > 100
    assert(WLX.backgroundRunning(), "the work did not start for the new item")
    PaperDollFrame.shown = false; resumes, reads = 0, 0
    local function seen() local s = WLX.sheetState(); return tostring(s.base) .. tostring(s.worth[11] and s.worth[11].link) end
    local had = seen(); for i = 1, 300 do MOCK.frame() end
    assert(WLX.backgroundRunning(), "the work did not rest while the sheet was closed (dropped or finished)"); assert(resumes == 0, "fed while the sheet is closed: " .. resumes); assert(seen() == had, "it went on while the sheet was closed")
    PaperDollFrame.shown = true; MOCK.combat = true; for i = 1, 300 do MOCK.frame() end
    assert(WLX.backgroundRunning(), "the work was dropped in combat"); assert(resumes == 0, "fed in combat: " .. resumes); assert(seen() == had, "it went on in combat")
    MOCK.combat = false; ${bg}
    assert(resumes > 0 and reads == 0, "not taken up where it was (fed " .. resumes .. " times, started again " .. reads .. " times)")
    local ring = tonumber(MOCK.sheetText(11)); assert(ring and WLX.sheetState().worth[11].link == MOCK.link(1001), "the new ring has no number: " .. tostring(MOCK.sheetText(11)))
  end)
  coroutine.resume, WLX.doReadCharacter, MOCK.combat = resume, read, false
  if not ok then error(err, 0) end
  MOCK.equipped[11] = 1002; ${bg}; PaperDollFrame.shown = false`);
step('character sheet: the "sim: on / off" button on the sheet turns the numbers off and on', `PaperDollFrame.shown = true; ${bg}
  local label = MOCK.findLike("FontString", "^sim: on$"); assert(label and label.parent and label.parent.__kind == "Button", "no on / off button on the sheet")
  local b, fs = label.parent; assert(b.parent == PaperDollFrame, "the button is not a frame of its own on the sheet")
  for _, f in ipairs(MOCK.frames) do if f.__kind == "FontString" and f.anchor == CharacterFinger0Slot then fs = f end end
  local box; for _, f in ipairs(MOCK.frames) do if f.__kind == "CheckButton" and f.label and f.label.text:find("^Numbers on your character sheet") then box = f end end
  assert(box, "no box on the Items page")
  b.scripts.OnEnter(b); b.scripts.OnClick(b, "LeftButton"); b.scripts.OnLeave(b)
  assert(WLX.db.options.sheetNumbers == false and label.text == "sim: off", "not turned off"); assert(box.checked == false, "the Items page's box does not follow")
  for i = 1, 40 do MOCK.frame() end
  assert(not fs.parent.shown, "the numbers still show"); assert(not WLX.backgroundRunning(), "work while off"); assert(b:IsVisible() and label.text == "sim: off", "the button is gone: nothing to turn them on with")
  b.scripts.OnClick(b, "LeftButton"); assert(WLX.db.options.sheetNumbers == true and label.text == "sim: on" and box.checked == true, "not turned on again")
  ${bg}; assert(fs.parent.shown and tonumber(MOCK.sheetText(11)), "the numbers are not back")
  box:SetChecked(false); box.scripts.OnClick(box); for i = 1, 25 do MOCK.frame() end; assert(label.text == "sim: off", "the button does not follow the Items page")
  box:SetChecked(true); box.scripts.OnClick(box); ${bg}; assert(label.text == "sim: on" and tonumber(MOCK.sheetText(11)), "back on from the Items page"); PaperDollFrame.shown = false`);
step('character sheet: your demon away (dead, sent away) starts no new sim; the numbers stay', `PaperDollFrame.shown = true; ${bg}
  local s = WLX.sheetState(); assert(s.pet or s.sacrifice, "the demon the numbers were worked out with is not kept"); local before = s.base
  local pet, k = MOCK.pet; for i, a in ipairs(MOCK.auras) do if a.spellId == 18791 then k = i end end; local aura = table.remove(MOCK.auras, k)
  local ok, err = pcall(function()
    MOCK.pet = nil; SlashCmdList.WARLOCKSIM("read"); assert(WLX.char.pet == nil and WLX.char.sacrifice == nil, "the demon is still read")
    for i = 1, 60 do MOCK.frame() end
    assert(not WLX.backgroundRunning(), "simmed again because the demon is away"); assert(WLX.sheetState().base == before, "other numbers")
    assert(MOCK.findLike("FontString", "%d DPS|r$") and MOCK.findLike("FontString", "with your demon"), "the total, and the line under it saying it is with your demon")
    -- a number not done yet (the work gave way to a sim of yours): it waits for the demon; then only that one is worked out
    WLX.sheetState().worth[11] = nil; MOCK.time = 1000; for i = 1, 60 do MOCK.frame() end
    assert(not WLX.backgroundRunning(), "the missing number was started without the demon")
    MOCK.pet = pet; table.insert(MOCK.auras, k, aura); for i = 1, 60 do MOCK.frame() end
    assert(not WLX.backgroundRunning(), "the character was read again sooner than every 5 s")
    MOCK.time = 1006; local n = 0; repeat MOCK.frame(); n = n + 1 until WLX.backgroundRunning() or n > 100
    assert(WLX.backgroundRunning(), "the demon is back, the missing number is not worked out"); ${bg}
    assert(tonumber(MOCK.sheetText(11)) and WLX.sheetState().base == before, "the missing number with the same total")
    SlashCmdList.WARLOCKSIM("read"); for i = 1, 60 do MOCK.frame() end; assert(not WLX.backgroundRunning() and WLX.sheetState().base == before, "simmed again with the demon back")
    -- the demon away and an item changed too: the work is done as you are now
    MOCK.pet = nil; table.remove(MOCK.auras, k); SlashCmdList.WARLOCKSIM("read"); MOCK.equipped[11] = 1001; ${bg}
    s = WLX.sheetState(); assert(s.pet == nil and s.sacrifice == nil and s.worth[11].link == MOCK.link(1001), "not worked out as you are")
  end)
  MOCK.pet, MOCK.time = pet, nil; local has; for _, a in ipairs(MOCK.auras) do if a.spellId == 18791 then has = true end end; if not has then table.insert(MOCK.auras, k, aura) end
  if not ok then error(err, 0) end
  SlashCmdList.WARLOCKSIM("read"); MOCK.equipped[11] = 1002; ${bg}; PaperDollFrame.shown = false; WLX.db.options.itemFights = 150`);
// --- the character sheet's numbers cost next to nothing while nothing happens (SheetUI.lua) ---
step('character sheet: nothing runs while it is closed; opened, the key is made once, then only after a change', `PaperDollFrame.shown = true; ${bg}
  local w; for _, f in ipairs(MOCK.frames) do if f.parent == PaperDollFrame and f.scripts.OnUpdate and f.scripts.OnShow then w = f end end
  assert(w, "no watcher of the addon's own on the sheet")
  local reads, gil = 0, GetInventoryItemLink
  GetInventoryItemLink = function(...) reads = reads + 1; return gil(...) end
  local ok, err = pcall(function()
    MOCK.time = 3000; PaperDollFrame.shown = false; for i = 1, 30 do MOCK.frame() end; reads = 0; collectgarbage("collect"); local closed = collectgarbage("count"); for i = 1, 300 do MOCK.frame() end; closed = collectgarbage("count") - closed
    assert(reads == 0, "the sheet is closed, yet the items were read " .. reads .. " times")
    PaperDollFrame.shown = true; w.scripts.OnShow(w); local made = WLX.sheetKeyBuilds
    collectgarbage("collect"); local kb = collectgarbage("count")
    for i = 1, 300 do MOCK.frame() end
    local grown = collectgarbage("count") - kb
    assert(WLX.sheetKeyBuilds == made + 1, "the key was made " .. (WLX.sheetKeyBuilds - made) .. " times in 5 s with nothing changed (once for the opening)")
    assert(reads > 0 and not WLX.backgroundRunning(), "the open sheet is not looked at, or simmed again")
    MOCK.time = 3006; for i = 1, 20 do MOCK.frame() end; assert(WLX.sheetKeyBuilds == made + 2, "not made again after 5 s")
    MOCK.fire("PLAYER_EQUIPMENT_CHANGED", 11, false); for i = 1, 20 do MOCK.frame() end; assert(WLX.sheetKeyBuilds == made + 3, "not made again after an item change")
    MOCK.fire("UNIT_PET", "party1"); for i = 1, 20 do MOCK.frame() end; assert(WLX.sheetKeyBuilds == made + 3, "made again for somebody else's demon")
    MOCK.fire("UNIT_PET", "player"); for i = 1, 20 do MOCK.frame() end; assert(WLX.sheetKeyBuilds == made + 4, "not made again when your demon changed")
    assert(not WLX.backgroundRunning(), "simmed again although nothing changed")
    return string.format("garbage in 300 frames (4.8 s) of the whole stand-in game: %.1f KB with the sheet open, %.1f KB with it closed", grown, closed)
  end)
  GetInventoryItemLink, MOCK.time = gil, nil
  if not ok then error(err, 0) end
  PaperDollFrame.shown = false; return err`);
step('character sheet: after an item change the numbers of before stay in grey, and the new item is worked out first', `WLX.db.options.itemFights = 40; PaperDollFrame.shown = true; ${bg}
  local function raw(id) for _, f in ipairs(MOCK.frames) do if f.__kind == "FontString" and f.anchor == _G[MOCK.slotName(id)] then return f.text end end end
  local loop, base, rawLoop = MOCK.sheetText(12), WLX.sheetState().base, raw(12)
  assert(tonumber(loop), "no number over the other ring")
  MOCK.equipped[11] = 1001; local n = 0; repeat MOCK.frame(); n = n + 1 until WLX.backgroundRunning() or n > 100
  assert(WLX.backgroundRunning(), "no work for the new ring")
  assert(raw(12) == "|cff999999" .. loop .. "|r", "the other ring's number of before is not shown in grey: " .. tostring(raw(12)) .. " (was " .. tostring(rawLoop) .. ")")
  assert(MOCK.sheetText(11) == "..", "the new ring shows a number of before: " .. tostring(MOCK.sheetText(11)))
  assert(MOCK.findLike("FontString", "^|cff999999" .. string.format("%.0f", base) .. " DPS|r$"), "the total of before is not shown in grey")
  assert(MOCK.findLike("FontString", "^simming the new numbers$"), "no line saying the new numbers are on their way")
  local first; repeat MOCK.frame(); local w = WLX.sheetState().worth; if next(w) then first = w end until first or not WLX.backgroundRunning()
  assert(first and first[11] and first[11].link == MOCK.link(1001), "the new ring was not the first item worked out")
  ${bg}; assert(tonumber(MOCK.sheetText(11)) and not MOCK.findLike("FontString", "^simming the new numbers$") and MOCK.findLike("FontString", "^|cffffd100%d+ DPS|r$"), "the new numbers")
  MOCK.equipped[11] = 1002; ${bg}; PaperDollFrame.shown = false; WLX.db.options.itemFights = 150`);
step('the run as you are is played once for the sheet and the item sims', `local sim, runs = WLX.simulate, 0
  WLX.simulate = function(b, r, c, o) if not (o and o.stop) then runs = runs + 1 end; return sim(b, r, c, o) end
  local ok, err = pcall(function()
    assert(WLX.stopEarly(), "stop early is on: only a run as you are plays without a stop")
    -- the sheet first: an item sim after it plays no plain run as you are of its own
    WLX.db.options.itemFights = 41; PaperDollFrame.shown = true; runs = 0; ${bg}
    assert(runs == 1, "the sheet played its run as you are " .. runs .. " times"); PaperDollFrame.shown = false
    local sheet = WLX.sheetState().base
    MOCK.refItem = 1001; ItemRefTooltip.shown = true; ${frames}; runs = 0; MOCK.click("Sim this item")
    local _, total = WLX.jobProgress(); ${pump}; ${frames}
    assert(total == 3 * 41, "fights planned: " .. tostring(total) .. " (two rings and the run without Old Band's enchant)")
    assert(runs == 1, "runs as you are the item sim played: " .. runs)
    assert(WarlockSimItemPanel.text.text:find(string.format("%.1f DPS as you are. ", sheet), 1, true), "not the sheet's number: " .. WarlockSimItemPanel.text.text)
    -- an item sim first: the sheet then plays no run as you are of its own
    WLX.db.options.itemFights = 42; runs = 0; MOCK.click("Sim this item"); ${pump}; ${frames}
    assert(runs == 2, "the item sim's runs as you are: " .. runs)
    local text = WarlockSimItemPanel.text.text
    ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}
    runs = 0; PaperDollFrame.shown = true; ${bg}
    assert(runs == 0, "the sheet played the run as you are again: " .. runs)
    assert(text:find(string.format("%.1f DPS as you are. ", WLX.sheetState().base), 1, true) and tonumber(MOCK.sheetText(11)), "the sheet's numbers with the item sim's run")
  end)
  WLX.simulate = sim; ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}
  if not ok then error(err, 0) end
  PaperDollFrame.shown = false; WLX.db.options.itemFights = 150; return "a run of 41 and one of 42 fights saved"`);
if (HALF === 2) return done();
part = 1;
step('the character is kept over a reload', `local e = WarlockSimDB.chars["Tester"]; assert(e and e.char and e.char.raw == nil, "the character is saved without the raw game data")
  local gear = WLX.char.gear.sp; WLX.char = nil; MOCK.fire("PLAYER_LOGIN"); assert(WLX.char and WLX.char.restored, "not put back"); assert(WLX.char.gear.sp == gear, "other gear numbers")
  WLX.refresh(); assert(MOCK.findLike("FontString", "kept over the reload"), "My DPS does not say so")
  WarlockSimDB.chars["Tester"].char.talents = "broken"; WLX.char = nil; MOCK.fire("PLAYER_LOGIN"); assert(WLX.char == nil and WarlockSimDB.chars["Tester"].char == nil, "a broken saved character is dropped")
  SlashCmdList.WARLOCKSIM("read"); assert(WLX.char and not WLX.char.restored and WarlockSimDB.chars["Tester"].char)
  WarlockSimDB.chars["Tester"].char.simCommit = "old"; WLX.char = nil; MOCK.fire("PLAYER_LOGIN"); assert(WLX.char == nil and WarlockSimDB.chars["Tester"].char == nil, "a character read under older game rules is kept")
  SlashCmdList.WARLOCKSIM("read"); assert(WLX.char and WarlockSimDB.chars["Tester"].char.simCommit == WLX.SIM_COMMIT)
  WarlockSimDB.chars["Tester"].char.version = "old"; WLX.char = nil; MOCK.fire("PLAYER_LOGIN"); assert(WLX.char == nil, "a character read by an older version of the addon is kept")
  SlashCmdList.WARLOCKSIM("read"); assert(WLX.char and WarlockSimDB.chars["Tester"].char.version == WLX.VERSION)`);
step('consumables on you when you are read count once', `assert(MOCK.loaded[13512] and MOCK.loaded[250337] and MOCK.loaded[13452] and not MOCK.loaded[13444] and not MOCK.loaded[13603], "asked the game for the items")
  local W, C, o = WLX, WLX.cfg.consumables, WLX.db.options
  local keep = { MOCK.auras, GetSpellBonusDamage, UnitStat, GetSpellCritChance, C_Item.GetWeaponEnchantInfo, W.copy(C), W.copy(W.cfg.buffs), o.stone, MOCK.itemSpells }
  local add = { sp = 0, int = 0, spi = 0, crit = 0 }
  GetSpellBonusDamage = function(s) return keep[2](s) + add.sp end
  GetSpellCritChance = function(s) return keep[4](s) + add.crit end
  UnitStat = function(u, i) local b, e, x, y = keep[3](u, i); local a = i == 4 and add.int or i == 5 and add.spi or 0; return b + a, e + a, x, y end
  local enchant; C_Item.GetWeaponEnchantInfo = function() return enchant ~= nil, 1000, 0, enchant end
  -- the buffs on you and what they give on the sheet; the ticked consumables
  local function on(auras, sheet) MOCK.auras = W.copy(keep[1]); for _, a in ipairs(auras) do table.insert(MOCK.auras, a) end; for k in pairs(add) do add[k] = sheet and sheet[k] or 0 end end
  local function tick(...) for _, x in pairs(C) do x.on = false end; for _, k in ipairs({ ... }) do C[k].on = true end end
  local function sim() assert(W.doReadCharacter()); local b, notes = W.characterBuildNow(); local cfg = W.characterConfig(); return W.computeStats(b, W.raceKey(), cfg), cfg, notes end
  local function has(notes, what) for _, x in ipairs(notes) do if x:find(what, 1, true) then return true end end return false end
  local function plain(notes) assert(not has(notes, 'on you when you were read'), table.concat(notes, ' ')) end
  local function same(a, b, what) assert(math.abs(a - b) < 0.001, what .. ': ' .. a .. ' instead of ' .. b) end
  for k, b in pairs(W.cfg.buffs) do b.on = W.char.buffsOnYou[k] and true or false end; o.stone = 'sheet'
  local flask, AGAIN, KIND = { name = 'Supreme Power', spellId = 17628 }, 'Already on you when you were read, so not added again: ', 'Not added, because another one of its kind was on you when you were read: '
  -- nothing on you: as before
  on({}); tick('flaskSupremePower', 'bakedSalmon', 'wizardOil', 'elixirOwl', 'buildOil')
  local s, cfg, notes = sim(); plain(notes); assert(#W.char.cons == 0 and next(W.char.state.consumables) == nil)
  local want = W.copy(W.cfg); want.gear = W.copy(W.char.gear); want.gearBuilder = W.wornGearBuilder(W.char.worn); want.consumables.buildOil.on = false
  assert(W.jsonEncode(W.settingsSnapshot(cfg)) == W.jsonEncode(W.settingsSnapshot(want)) and cfg.consumables.flaskSupremePower.on and cfg.consumables.elixirOwl.on, 'nothing on you: the settings as they are')
  tick(); local sp0 = sim().sp; same(sp0, 712, 'nothing ticked'); local h0 = sim().hastePct
  tick('flaskSupremePower'); same(sim().sp, 862, 'ticked, not on you')
  -- a flask on you (the game does not know the item yet: by its buff)
  on({ flask }, { sp = 150 }); s, cfg, notes = sim(); same(s.sp, 862, 'ticked and on you'); assert(W.char.cons[1] == 'flaskSupremePower' and #W.char.cons == 1 and next(W.char.state.consumables) == nil and W.char.gear.sp > 800)
  assert(has(notes, AGAIN .. 'Flask of Supreme Power.') and not has(notes, KIND), table.concat(notes, ' | '))
  same(W.helper.context().stats.sp, 862, 'the helper'); local code = W.decodeSettings(W.encodeSettings(W.characterConfig())); for _, k in ipairs(code.cons) do assert(k ~= 'flaskSupremePower', 'the settings code adds it again') end
  o.fights = 10; MOCK.click('Sim'); ${pump}; assert(has(W.lastResult.notes, AGAIN) and MOCK.findLike('FontString', AGAIN), 'the sentence under the result')
  tick(); s, cfg, notes = sim(); same(s.sp, 862, 'on you, not ticked'); plain(notes); MOCK.click('Sim'); ${pump}; assert(not has(W.lastResult.notes, AGAIN), 'the sentence of the run before')
  tick('flaskNaturalSwiftness'); s, cfg, notes = sim(); same(s.sp, 862, 'another flask ticked'); same(s.hastePct, h0, 'another flask added'); assert(not cfg.consumables.flaskNaturalSwiftness.on and W.cfg.consumables.flaskNaturalSwiftness.on and has(notes, KIND .. 'Flask of Natural Swiftness.') and not has(notes, AGAIN))
  tick('flaskSupremePower', 'greaterArcaneElixir'); s = sim(); same(s.sp, 897, 'the elixir that is not on you is added')
  -- by the item's spell, when the game knows it (Forever can have other ids); in other words: by its name
  MOCK.itemSpells = { [13454] = { 'Arkanes', 991 }, [13512] = { 'Hoechste Macht', 992 }, [250337] = { 'Elixir of the Owl', 993 }, [250338] = { 'Elixir of Sages', 994 }, [13452] = { 'Elixir of the Mongoose', 995 } }
  on({ { name = 'Arkanes', spellId = 5 }, { name = 'x', spellId = 992 } }, { sp = 185 }); s, cfg, notes = sim(); same(s.sp, 897, 'both on you'); assert(has(notes, AGAIN .. 'Flask of Supreme Power, Greater Arcane Elixir.'), table.concat(notes, ' '))
  -- food: which one cannot be seen
  for _, k in ipairs({ 'bakedSalmon', 'soaringPamplona', 'hotSmokedBass' }) do
    on({ { name = 'Well Fed', spellId = 24870 } }, { sp = 28 }); tick(k); s, cfg, notes = sim(); same(s.sp, 740, k); assert(not cfg.consumables[k].on and has(notes, AGAIN .. 'food.') and not has(notes, KIND), table.concat(notes, ' '))
  end
  tick(); s, cfg, notes = sim(); same(s.sp, 740, 'food on you, none ticked'); plain(notes)
  on({}); tick('bakedSalmon'); same(sim().sp, 740, 'food ticked, not on you')
  -- weapon oil: never together with another one; one against some bosses only is not on the sheet; the stone is left alone
  on({}, { sp = 24 }); enchant = 2627; tick('wizardOil'); s, cfg, notes = sim(); same(s.sp, 736, 'Wizard Oil'); assert(has(notes, AGAIN .. 'Wizard Oil.'))
  tick('brilliantWizardOil', 'buildOil'); o.stone = 'firestone'; s, cfg, notes = sim(); same(s.sp, 736, 'Brilliant Wizard Oil ticked, Wizard Oil on you'); assert(has(notes, KIND .. 'Brilliant Wizard Oil.') and cfg.consumables.buildOil.on, 'the stone'); o.stone = 'sheet'
  on({}); enchant = 2685; tick('blessedWizardOil'); s, cfg, notes = sim(); assert(#W.char.cons == 0 and cfg.consumables.blessedWizardOil.on); plain(notes); enchant = nil
  -- elixirs with rules of their own are taken off and added by the sim, ticked or not
  local owl, sages = { name = 'Elixir of the Owl', spellId = 993 }, { name = 'Elixir of Sages', spellId = 994 }
  on({}); tick(); local none = sim()
  on({ owl }, { crit = 2 }); s, cfg, notes = sim(); plain(notes); assert(W.char.state.consumables.elixirOwl and cfg.consumables.elixirOwl.on and not W.cfg.consumables.elixirOwl.on); same(s.int, none.int, 'the Owl under Arcane Intellect'); same(s.critPct, none.critPct + 2, 'the crit of the Owl')
  tick('elixirOwl'); s, cfg, notes = sim(); plain(notes); same(s.critPct, none.critPct + 2, 'the Owl ticked and on you')
  -- sim v260: Owl, Sages and Mongoose are one slot (crit elixir): Sages ticked while the Owl is on you is another of its kind
  tick('elixirSages'); s, cfg, notes = sim(); same(s.critPct, none.critPct + 2, 'the Owl on you, Sages ticked: one crit bonus'); same(s.spi, none.spi, 'Sages ticked, the Owl on you: not added')
  assert(not cfg.consumables.elixirSages.on and has(notes, KIND .. 'Elixir of Sages.'), table.concat(notes, ' '))
  tick(); W.cfg.buffs.arcaneIntellect.on = false; same(sim().int, none.int - 31 * 1.1 + 25 * 1.1, 'Arcane Intellect not ticked: the Owl counts'); W.cfg.buffs.arcaneIntellect.on = true
  on({ owl, sages }, { crit = 2, spi = 27.5 }); s = sim(); same(s.critPct, none.critPct + 2, 'both on you'); same(s.spi, none.spi + 27.5, 'Sages on you')
  -- Elixir of the Mongoose: its crit is taken off the sheet and added by the sim; its Agility is not on a Warlock's spell crit
  local mongoose = { name = 'Elixir of the Mongoose', spellId = 995 }
  on({ mongoose }, { crit = 2 }); tick(); s, cfg, notes = sim(); plain(notes); assert(W.char.state.consumables.elixirMongoose and cfg.consumables.elixirMongoose.on and not W.cfg.consumables.elixirMongoose.on); same(s.critPct, none.critPct + 2, 'the crit of the Mongoose'); same(s.int, none.int, 'the Mongoose: no Intellect'); same(s.spi, none.spi, 'the Mongoose: no Spirit')
  tick('elixirMongoose'); s, cfg, notes = sim(); plain(notes); same(s.critPct, none.critPct + 2, 'the Mongoose ticked and on you')
  tick('elixirOwl'); s, cfg, notes = sim(); same(s.critPct, none.critPct + 2, 'the Mongoose on you, the Owl ticked: one crit bonus'); assert(not cfg.consumables.elixirOwl.on and has(notes, KIND .. 'Elixir of the Owl.'), table.concat(notes, ' '))
  on({ { name = 'x', spellId = 17538 } }, { crit = 2 }); MOCK.itemSpells[13452] = nil; tick(); s = sim(); assert(W.char.cons[1] == 'elixirMongoose', 'the Mongoose by its buff'); same(s.critPct, none.critPct + 2, 'the Mongoose by its buff'); MOCK.itemSpells[13452] = { 'Elixir of the Mongoose', 995 }
  MOCK.itemSpells = nil
  -- what the game hides, what is not there
  on({ { name = MOCK.secret(), spellId = 17628 }, { name = 'Supreme Power', spellId = MOCK.secret() } }); C_Item.GetItemSpell, keep.spell = function() return 'x', MOCK.secret() end, C_Item.GetItemSpell; C_Item.GetWeaponEnchantInfo, keep.info = function() return true, 1, 1, MOCK.secret() end, C_Item.GetWeaponEnchantInfo
  sim(); C_Item.GetItemSpell = function() error('no') end; sim(); C_Item.GetItemSpell, C_Item.GetWeaponEnchantInfo = nil, nil; sim(); C_Item.GetItemSpell, C_Item.GetWeaponEnchantInfo = keep.spell, keep.info
  assert(#W.consumablesOnYou(nil) == 0 and #W.consumablesOnYou('x') == 0 and #W.consumablesOnYou({ 5, {}, { name = 5, id = 'x' } }, false) == 0)
  -- kept over a reload; saved by a version before: worked out from the names; rubbish in the saved settings
  local chars = W.db.chars[W.charKey()]
  local function login(change) W.doReadCharacter(); change(chars.char); W.char = nil; MOCK.fire('PLAYER_LOGIN'); assert(W.char and W.char.restored, 'not put back'); local b, n = W.characterBuildNow(); local cfg = W.characterConfig(); return W.computeStats(b, W.raceKey(), cfg), cfg, n end
  MOCK.spellNames[17628] = 'Supreme Power'; MOCK.itemSpells = { [250337] = { 'Elixir of the Owl', 993 } }
  on({ flask, owl }, { sp = 150, crit = 2 }); tick('flaskSupremePower', 'elixirOwl')
  s, cfg, notes = login(function() end); same(s.sp, 862, 'after a reload'); same(s.critPct, none.critPct + 2, 'after a reload: the Owl'); assert(cfg.consumables.elixirOwl.on and has(notes, AGAIN .. 'Flask of Supreme Power.'))
  s, cfg, notes = login(function(c) c.cons = nil; c.state.consumables = nil end); same(s.sp, 862, 'saved before'); same(s.critPct, none.critPct + 2, 'saved before: the Owl'); assert(W.char.state.consumables == nil and not cfg.consumables.elixirOwl.on and has(notes, AGAIN .. 'Flask of Supreme Power, Elixir of the Owl.'), table.concat(notes, ' '))
  s = login(function(c) c.cons = { 5, 'nonsense', {}, 'flaskSupremePower', 'majorSpellstone' }; c.state.consumables = { flaskSupremePower = 'x', nonsense = true, elixirOwl = true } end); same(s.sp, 862, 'rubbish'); assert(#W.char.cons == 2 and next(W.char.state.consumables) == nil)
  for _, x in ipairs({ 'x', 7, true }) do s = login(function(c) c.cons = x; c.state.consumables = x; c.otherAuras = x end); same(s.sp, 1012, 'nothing known') end
  W.char.cons = 'x'; W.characterConfig(); W.characterBuildNow(); W.char.cons = { {}, 'x', 3 }; W.char.state.consumables = 5; W.characterConfig(); W.characterBuildNow()
  MOCK.auras, GetSpellBonusDamage, UnitStat, GetSpellCritChance, C_Item.GetWeaponEnchantInfo, o.stone, MOCK.itemSpells = keep[1], keep[2], keep[3], keep[4], keep[5], keep[8], keep[9]; MOCK.spellNames[17628] = nil
  for k, x in pairs(keep[6]) do C[k].on = x.on end; for k, x in pairs(keep[7]) do W.cfg.buffs[k].on = x.on end; W.doReadCharacter(); W.refresh()`);
step('sim v238: Blasted Lands items and Rumsey Rums on you are seen (by the buff of the item, by name), stay in your numbers, and keep the others of their slot out', `local W, C = WLX, WLX.cfg.consumables
  local keepA, keepOn = MOCK.auras, W.copy(C)
  local function read(auras) MOCK.auras = W.copy(keepA); for _, a in ipairs(auras) do table.insert(MOCK.auras, a) end; assert(W.doReadCharacter()); local b, notes = W.characterBuildNow(); return W.char, notes, W.characterConfig() end
  local function has(list, k) for _, x in ipairs(list) do if x == k then return true end end return false end
  for _, x in pairs(C) do x.on = false end
  local ch = read({ { name = 'Spiritual Domination' }, { name = 'Rumsey Rum Black Label', spellId = 1400001 } })
  assert(has(ch.cons, 'gizzardGum') and has(ch.cons, 'rumseyRumBlackLabel') and not has(ch.cons, 'cerebralCortex'), 'seen: ' .. table.concat(ch.cons, ','))
  assert(next(ch.state.consumables) == nil, 'nothing taken off')
  ch = read({ { name = 'Infallible Mind', spellId = 10692 }, { name = 'Spirit of Boar' } })
  assert(has(ch.cons, 'cerebralCortex') and has(ch.cons, 'lungJuiceCocktail'), 'by id and name: ' .. table.concat(ch.cons, ','))
  assert(not ch.state.consumables.cerebralCortex, 'the Cortex stays in your numbers (it adds up with everything since sim v238)')
  C.gizzardGum.on = true; C.rumseyRumDark.on = true
  local _, notes, cfg = read({ { name = 'Infallible Mind', spellId = 10692 } })
  assert(not cfg.consumables.gizzardGum.on and cfg.consumables.rumseyRumDark.on, 'Gizzard Gum not added beside the Cortex on you; the rum is')
  local said = false; for _, x in ipairs(notes) do if x:find('another one of its kind was on you', 1, true) and x:find('Gizzard Gum', 1, true) then said = true end end
  assert(said, 'said why: ' .. table.concat(notes, ' | '))
  MOCK.auras = keepA; for k, x in pairs(keepOn) do C[k].on = x.on end; W.doReadCharacter(); W.refresh()`);
step('sim v268: the world buff - its Raid setup row (off by default), a settings code; on you while read: taken off, counted only when ticked, and once', `local W, C = WLX, WLX.cfg.consumables
  local keepA, keepOn, keepH, keepR = MOCK.auras, W.copy(C), UnitSpellHaste, GetManaRegen
  MOCK.zoneType = 'none'                                       -- not in a raid: there it does nothing
  local function same(a, b, what) assert(math.abs(a - b) < 0.001, what .. ': ' .. tostring(a) .. ' instead of ' .. tostring(b)) end
  local function has(list, k) for _, x in ipairs(list) do if x == k then return true end end return false end
  -- haste: the sheet's haste; mp5: what it adds to the mana regeneration while casting
  local function read(auras, haste, mp5)
    MOCK.auras = W.copy(keepA); for _, a in ipairs(auras) do table.insert(MOCK.auras, a) end
    UnitSpellHaste = function() return haste end; GetManaRegen = function() local a, b = keepR(); return a, b + (mp5 or 0) / 5 end
    assert(W.doReadCharacter()); local b = W.characterBuildNow(); local cfg = W.characterConfig(); return W.char, W.computeStats(b, W.raceKey(), cfg), cfg
  end
  assert(not MOCK.loaded[16609] and not MOCK.loaded[460939], 'the world buff is no item: the game is not asked for it')
  local box; for _, f in ipairs(MOCK.frames) do if f.__kind == 'CheckButton' and type(f.label) == 'table' and f.label.text == C.worldBuff.name then box = f end end
  assert(box and C.worldBuff.name == "Warchief's Blessing / Might of Stormwind" and not W.DEFAULT_CONFIG.consumables.worldBuff.on, 'its Raid setup row, off by default')
  box.scripts.OnEnter(box); assert(GameTooltip.text:find('15% cast speed', 1, true) and GameTooltip.text:find('no effect in a raid instance', 1, true), GameTooltip.text); box.scripts.OnLeave(box)
  for _, x in pairs(C) do x.on = false end
  box:SetChecked(true); box.scripts.OnClick(box); assert(C.worldBuff.on, 'ticked')
  local o = W.decodeSettings(W.encodeSettings(W.cfg)); assert(has(o.cons, 'worldBuff'), 'a settings code carries it')
  C.worldBuff.on = false
  -- not on you: ticked, the sim adds 15% speed (a factor of its own, not haste), 10 mana per 5 s, 300 health
  local ch, s0, cfg = read({}, 2, 0); local g0 = W.copy(ch.gear)
  assert(not has(ch.cons, 'worldBuff') and not cfg.consumables.worldBuff.on and s0.speedMult == 1, 'not on you, not ticked')
  C.worldBuff.on = true; local _, s1 = read({}, 2, 0)
  same(s1.speedMult, 1.15, 'ticked: 15% speed'); same(s1.hastePct, s0.hastePct, 'ticked: not in haste'); same(s1.mp5, s0.mp5 + 10, 'ticked: 10 mp5'); same(s1.maxHealth, s0.maxHealth + 300, 'ticked: +300 health')
  -- on you: its 15% is in the sheet's haste (times your own) and its mana per 5 s too: taken off; the sim adds it when it is ticked, and only then (Xn, 2026-12-22)
  for _, tk in ipairs({ false, true }) do
    for _, aura in ipairs({ { name = "Warchief's Blessing", spellId = 16609 }, { name = 'x', spellId = 1304594 }, { name = 'Might of Stormwind' }, { name = 'y', spellId = 460939 } }) do
      C.worldBuff.on = tk
      local ch2, s2, cfg2 = read({ aura }, (1.02 * 1.15 - 1) * 100, 10)
      assert(has(ch2.cons, 'worldBuff') and ch2.state.consumables.worldBuff and cfg2.consumables.worldBuff.on == tk, 'seen, and as ticked: ' .. tostring(aura.name))
      assert(table.concat(ch2.notes, ' '):find('was taken off your numbers. It counts only when you tick it in Raid setup (World buff)', 1, true), 'said so: ' .. table.concat(ch2.notes, ' | '))
      same(ch2.gear.hastePct, g0.hastePct, 'your haste without it'); same(ch2.gear.mp5, g0.mp5, 'your mana per 5 s without it')
      same(s2.speedMult, tk and 1.15 or 1, 'its speed once, or not at all'); same(s2.hastePct, s0.hastePct, 'not in haste a second time'); same(s2.mp5, s0.mp5 + (tk and 10 or 0), 'its mana per 5 s once, or not at all')
    end
  end
  -- its aura on you, but its 15% not in your haste (no effect in a raid instance): not on you, nothing taken off
  C.worldBuff.on = false
  local ch3, s3, cfg3 = read({ { name = "Warchief's Blessing", spellId = 16609 } }, 2, 0)
  assert(not has(ch3.cons, 'worldBuff') and not cfg3.consumables.worldBuff.on, 'no effect: not counted'); same(ch3.gear.hastePct, g0.hastePct, 'no effect: haste as read'); same(s3.speedMult, 1, 'no effect: no speed')
  -- in a raid only its hidden aura counts as on you
  MOCK.zoneType = nil
  local ch4 = read({ { name = "Warchief's Blessing", spellId = 16609 } }, 20, 0); assert(not has(ch4.cons, 'worldBuff'), 'in a raid: your haste is your own'); same(ch4.gear.hastePct, 20, 'in a raid: haste as read')
  assert(table.concat(ch4.notes, ' '):find("do nothing in a raid, so nothing was taken off: Warchief's Blessing", 1, true), table.concat(ch4.notes, ' | '))
  local ch5 = read({ { name = 'x', spellId = 1304678 } }, (1.02 * 1.15 - 1) * 100, 10); assert(has(ch5.cons, 'worldBuff'), 'its hidden aura in a raid'); same(ch5.gear.hastePct, g0.hastePct, 'taken off in a raid too')
  UnitSpellHaste, GetManaRegen, MOCK.auras = keepH, keepR, keepA; for k, x in pairs(keepOn) do C[k].on = x.on end; W.doReadCharacter(); W.refresh()`);
step('sim v238: the spell ranks you know - the sim casts no higher one (level 60), says so, and the code carries it', `local W = WLX
  local b0 = W.characterBuildNow(); local list = W.rankableSpells(b0); local k
  for _, x in ipairs(list) do if x ~= 'lifeTap' and x ~= 'nightfall' and not k then k = x end end
  assert(k, 'a spell with ranks in ' .. tostring(b0.template))
  local cfg = W.characterConfig(); local hi = W.highestRank(k, cfg).rank
  assert(W.char.spellRanks and W.char.spellRanks[k] and W.char.spellRanks[k] >= hi and b0.ranks == nil, 'every rank known: nothing changes')
  MOCK.knownSpells = {}
  for key, l in pairs(W.SPELL_RANKS) do for _, r in ipairs(l) do if key ~= k or r.rank < hi then MOCK.knownSpells[r.id] = true end end end
  assert(W.doReadCharacter()); assert(W.char.spellRanks[k] == hi - 1, 'read: ' .. tostring(W.char.spellRanks[k]))
  local b, notes = W.characterBuildNow()
  assert(b.ranks and b.ranks[k] == hi - 1, 'cast at the known rank: ' .. W.jsonEncode(b.ranks or {}))
  local said; for _, x in ipairs(notes) do if x:find('highest rank you know', 1, true) then said = x end end
  assert(said and said:find(W.SPELLS[k].name .. ' Rank ' .. (hi - 1), 1, true), 'said: ' .. table.concat(notes, ' | '))
  assert(#W.validateBuild(b, true) == 0, 'legal')
  local box; for _, f in ipairs(MOCK.frames) do if f.__kind == 'EditBox' and not f.template then box = f end end; assert(box, 'no code box')
  MOCK.click('My build'); local d = W.decodeBuild(box:GetText())
  assert(d and d.ranks and d.ranks[k] == hi - 1, 'the build code carries the rank')
  -- kept over a reload, in the dump; below level 60 nothing changes; the spell book failing or empty: nothing changes
  W.char = nil; MOCK.fire('PLAYER_LOGIN'); assert(W.char and W.char.restored and W.char.spellRanks[k] == hi - 1 and W.characterBuildNow().ranks[k] == hi - 1, 'after a reload')
  assert(W.dump().character.spellRanks[k] == hi - 1, 'in the dump')
  MOCK.level = 50; assert(W.doReadCharacter()); assert(W.characterBuildNow().ranks == nil, 'level 50: the level 60 spells'); MOCK.level = nil
  MOCK.spellBookBroken = true; assert(W.doReadCharacter()); assert(W.char.spellRanks == nil and W.characterBuildNow().ranks == nil, 'the spell book fails'); MOCK.spellBookBroken = nil
  MOCK.knownSpells = {}; assert(W.doReadCharacter()); assert(W.char.spellRanks == nil and W.characterBuildNow().ranks == nil, 'no rank known: the game said nothing')
  MOCK.knownSpells = nil; assert(W.doReadCharacter()); assert(W.characterBuildNow().ranks == nil, 'back'); W.refresh()
  -- a build code with ranks: loading it names them
  local t = W.copy(W.BUILDS[1]); t.ranks = { shadowBolt = 3, nightfall = 2 }; t.short = 'Ranked'
  W.selectPage('codes'); box:SetText(W.encodeBuild(t)); MOCK.click('Load the code')
  assert(MOCK.findLike('FontString', 'Spell ranks: Shadow Bolt Rank 3, Shadow Bolt on Shadow Trance Rank 2%.'), 'the loaded ranks named')
  local slot = W.imported[#W.imported].slot; W.removeImportedBuild(slot); W.db.options.template = nil; W.refresh()`);
step('sim v260: Raid setup - one crit elixir slot (Owl, Sages, Mongoose), the Mongoose in the presets; old settings with Owl and Sages', `local W = WLX
  local C = W.cfg.consumables; local keep = W.copy(C)
  local D = W.DEFAULT_CONFIG.consumables
  assert(W.consumableGroupText('elixirMongoose'):find('Crit elixir: one at a time. Ticking it unticks Elixir of the Owl and Elixir of Sages.', 1, true), W.consumableGroupText('elixirMongoose'))
  assert(W.consumableGroupText('elixirOwl'):find('Crit elixir: one at a time. Ticking it unticks Elixir of Sages and Elixir of the Mongoose.', 1, true), W.consumableGroupText('elixirOwl'))
  local function box(name) for _, f in ipairs(MOCK.frames) do if f.__kind == 'CheckButton' and f.label and f.label.text == name then return f end end; error('no check box ' .. name) end
  local fold = W.db.options.fold.consumables; W.selectPage('raid'); W.db.options.fold.consumables = false; W.refresh()
  local owl, sages, mon = box(D.elixirOwl.name), box(D.elixirSages.name), box(D.elixirMongoose.name)
  -- settings from before (saved, or a code): Owl and Sages both on. The fight counts the Owl (the first), as the website
  -- does; the list shows only the Owl ticked; the settings keep both, as the website's codes do
  for k in pairs(C) do C[k].on = false end
  local unknown = W.applySettings(W.cfg, { cons = { 'elixirOwl', 'elixirSages' } }); assert(#unknown == 0)
  assert(C.elixirOwl.on and C.elixirSages.on and not C.elixirMongoose.on, 'applied as they are')
  local n = 0; for _, c in ipairs(W.activeConsumables(W.cfg)) do if c.group == 'critElixir' then n = n + 1; assert(c.key == 'elixirOwl') end end; assert(n == 1, 'one crit elixir counts')
  W.refresh(); assert(owl:GetChecked() and not sages:GetChecked() and not mon:GetChecked(), 'shown: the Owl alone')
  local code = W.decodeSettings(W.encodeSettings(W.cfg)); local has = {}; for _, k in ipairs(code.cons) do has[k] = true end
  assert(has.elixirOwl and has.elixirSages, 'the code holds what the settings hold')
  owl:SetChecked(false); owl.scripts.OnClick(owl); assert(not C.elixirOwl.on and not C.elixirSages.on and not C.elixirMongoose.on, 'unticked: none of the slot left')
  assert(not owl:GetChecked() and not sages:GetChecked(), 'none shown')
  C.elixirOwl.on, C.elixirSages.on = true, true; mon:SetChecked(true); mon.scripts.OnClick(mon)
  assert(C.elixirMongoose.on and not C.elixirOwl.on and not C.elixirSages.on and mon:GetChecked() and not owl:GetChecked(), 'the Mongoose ticked: the others off')
  sages:SetChecked(true); sages.scripts.OnClick(sages); assert(C.elixirSages.on and not C.elixirMongoose.on and not C.elixirOwl.on, 'Sages ticked: the others off')
  MOCK.click('Full buffs'); assert(C.elixirMongoose.on and not C.elixirOwl.on and not C.elixirSages.on, 'Full buffs: the Mongoose')
  C.elixirOwl.on = true; MOCK.click('Default'); assert(C.elixirMongoose.on and not C.elixirOwl.on and not C.elixirSages.on, 'Default: the Mongoose')
  for k, x in pairs(keep) do C[k].on = x.on end; W.db.options.fold.consumables = fold; W.refresh()`);
step('sim v238: Raid setup - a consumable names the others of its slot; the leech setting', `local W = WLX
  local t = W.consumableGroupText('cerebralCortex')
  assert(t:find('Blasted Lands: one at a time. Ticking it unticks Gizzard Gum and Lung Juice Cocktail.', 1, true), t)
  assert(W.consumableGroupText('rumseyRum'):find('Rumsey Rum: one at a time. Ticking it unticks Rumsey Rum Black Label, Rumsey Rum Dark and Rumsey Rum Light.', 1, true), W.consumableGroupText('rumseyRum'))
  assert(W.consumableGroupText('spiritOfZanza') == '' and W.consumableGroupText('nothing') == '', 'alone in its slot: nothing')
  local function box(name) for _, f in ipairs(MOCK.frames) do if f.__kind == 'CheckButton' and f.label and f.label.text == name then return f end end; error('no check box ' .. name) end
  local C = W.cfg.consumables; local keep = W.copy(C)
  local cb = box(C.gizzardGum.name); cb.scripts.OnEnter(cb); assert(GameTooltip.text:find('Ticking it unticks Cerebral Cortex Compound and Lung Juice Cocktail', 1, true), GameTooltip.text); cb.scripts.OnLeave(cb)
  C.cerebralCortex.on = true; cb:SetChecked(true); cb.scripts.OnClick(cb); assert(C.gizzardGum.on and not C.cerebralCortex.on, 'one of the Blasted Lands at a time')
  local rum = box(C.rumseyRumLight.name); C.kreegsStout.on = true; C.rumseyRumBlackLabel.on = true; rum:SetChecked(true); rum.scripts.OnClick(rum)
  assert(C.rumseyRumLight.on and not C.rumseyRumBlackLabel.on and C.kreegsStout.on, 'one rum, beside the stout')
  for k, x in pairs(keep) do C[k].on = x.on end
  -- the Max preset turns on Rumsey Rum Black Label and the Cortex
  MOCK.click('Full buffs'); assert(C.rumseyRumBlackLabel.on and C.cerebralCortex.on and not C.gizzardGum.on, 'Full buffs: the best rum and the Cortex')
  for k, x in pairs(keep) do C[k].on = x.on end
  W.selectPage('raid'); W.db.options.fold.fightMore = false; W.refresh()
  local lab = MOCK.find('FontString', 'Leech heals (x damage)'); local e
  for _, f in ipairs(MOCK.frames) do if f.parent == lab.parent and f.__kind == 'EditBox' then e = f end end
  assert(e and e.text == '1', 'shown: ' .. tostring(e and e.text))
  e:SetText('0,6'); e.scripts.OnEnterPressed(e); assert(W.cfg.fight.leechFactor == 0.6, 'typed')
  e:SetText('5'); e.scripts.OnEnterPressed(e); assert(W.cfg.fight.leechFactor == 2, 'at most 2')
  e:SetText('-1'); e.scripts.OnEnterPressed(e); assert(W.cfg.fight.leechFactor == 0, 'at least 0')
  e.scripts.OnEnter(e); assert(GameTooltip.text:find('Drain Life, Siphon Life, Death Coil and Touch of the Grave heal you', 1, true), GameTooltip.text); e.scripts.OnLeave(e)
  local snap = W.settingsSnapshot(W.cfg); assert(snap.fight.leechFactor == 0, 'in the settings code')
  e:SetText('1'); e.scripts.OnEnterPressed(e); assert(W.cfg.fight.leechFactor == 1)`);
step('sim v248: Raid setup - Fire Shield on the tank, adds for Soul Harvesting, Demon Armor, and "Your demon" (folded at first)', `local W = WLX
  local F = function() return W.cfg.fight end
  W.selectPage('raid'); W.db.options.fold.fightMore = false; W.refresh()
  assert(W.db.options.fold.fightPet == true, '"Your demon" starts folded')
  local function x(o) return o.points[1][4] end
  local function widget(text, kind) local l = MOCK.find('FontString', text); for _, f in ipairs(MOCK.frames) do if f.parent == l.parent and f.__kind == kind then return f, l end end; error('no ' .. kind .. ' beside ' .. text) end
  local function tipOf(w) w.scripts.OnEnter(w); local t = GameTooltip.text; w.scripts.OnLeave(w); return t end
  local widest = 0
  local function fits(w, l) if w.__kind == 'CheckButton' then widest = math.max(widest, x(w) + w.width + 2 + #l.text * 6) else assert(x(l) + #l.text * 6 <= x(w) - 5, 'the box over its label: ' .. l.text); widest = math.max(widest, x(w) + w.width) end end
  local edits = { { 'Boss hits the tank every', 'tankHitEvery', '3', -1, 0 }, { 'Add dies under Drain Soul every', 'soulHarvestEvery', '0', 20, 20 },
    { 'Damage it takes a second', 'petDmgTaken', '0', 150, 150 }, { 'Voidwalker: Sacrifice below (%)', 'petSacrificeBelow', '0', 150, 100 }, { 'Felhunter: Devour Magic a minute', 'petDevourPerMin', '0', 99, 30 } }
  local checks = { { "Imp's Fire Shield on the tank", 'fireShield', false }, { 'Demon Armor (yours)', 'demonArmor', true }, { 'Summon a dead demon again', 'petResummon', true },
    { 'Voidwalker: Torment and Suffering', 'petTaunt', false }, { 'Felhunter: Tainted Blood', 'petTaintedBlood', false }, { 'Felhunter: Spell Lock on cooldown', 'petSpellLock', false }, { 'Succubus: Soothing Kiss on cooldown', 'petSoothingKiss', false } }
  local demonRow = MOCK.find('FontString', 'Damage it takes a second').parent
  assert(not demonRow.shown, 'folded: the demon rows are hidden')
  local fold = MOCK.find('FontString', 'Your demon').parent; fold.scripts.OnClick(fold)
  assert(W.db.options.fold.fightPet == false and demonRow.shown, 'opened: the demon rows are shown')
  assert(tipOf(fold):find("Soul Link's share of yours", 1, true), 'the fold has a tip')
  for _, c in ipairs(edits) do local e, l = widget(c[1], 'EditBox'); fits(e, l); assert(e.text == c[3], c[1] .. ' shows ' .. tostring(e.text))
    e:SetText(tostring(c[4])); e.scripts.OnEnterPressed(e); assert(F()[c[2]] == c[5], c[1] .. ': ' .. tostring(F()[c[2]]))
    assert(not tipOf(e):find('%[A%d'), 'no internal ids') end
  for _, c in ipairs(checks) do local b, l = widget(c[1], 'CheckButton'); fits(b, l); assert(b.checked == c[3], c[1] .. ' shows ' .. tostring(b.checked))
    b:SetChecked(not c[3]); b.scripts.OnClick(b); assert(F()[c[2]] == not c[3], c[1]); assert(#tipOf(b) > 40, c[1] .. ': a tip') end
  assert(widest <= 620 - 118 - 3 * 12 - 28, 'wider than the page: ' .. widest)
  local cc = W.characterConfig().fight; assert(cc.fireShield == true and cc.demonArmor == false and cc.petSacrificeBelow == 100 and cc.soulHarvestEvery == 20, 'your character is simmed with them')
  W.saveSettings(); MOCK.fire('ADDON_LOADED', 'WarlockSim'); assert(F().petDevourPerMin == 30 and F().petResummon == false, 'kept over a reload')
  MOCK.click("Back to the sim's settings"); local d = W.DEFAULT_CONFIG.fight
  for _, c in ipairs(edits) do assert(F()[c[2]] == d[c[2]], c[2] .. ' back') end
  for _, c in ipairs(checks) do assert(F()[c[2]] == c[3], c[2] .. ' back') end
  fold.scripts.OnClick(fold); assert(not demonRow.shown and W.db.options.fold.fightPet == true, 'folded again')
  return 'rows up to ' .. widest .. ' wide'`);
step('sim v249: Raid setup - your distance to the boss (after Precast, before Move every)', `local W = WLX
  local F = function() return W.cfg.fight end
  W.selectPage('raid'); W.db.options.fold.fightMore = false; W.refresh()
  local l = MOCK.find('FontString', 'Distance to the boss (yd)'); local e
  for _, f in ipairs(MOCK.frames) do if f.parent == l.parent and f.__kind == 'EditBox' then e = f end end
  assert(e and e.text == '0', 'shows the sim\\'s 0: ' .. tostring(e and e.text))
  local x = function(o) return o.points[1][4] end
  assert(x(l) + #l.text * 6 <= x(e) - 5, 'the box over its label')
  local function rowOf(text) return MOCK.find('FontString', text).parent end
  local function y(o) return o.points[1][5] end
  assert(y(rowOf('Precast')) > y(l.parent) and y(l.parent) > y(rowOf('Move every')), 'between Precast and Move every: ' .. tostring(y(rowOf('Precast'))) .. ' ' .. tostring(y(l.parent)) .. ' ' .. tostring(y(rowOf('Move every'))))
  e:SetText('33'); e.scripts.OnEnterPressed(e); assert(F().distance == 33, 'typed: ' .. tostring(F().distance))
  e:SetText('-5'); e.scripts.OnEnterPressed(e); assert(F().distance == 0, 'at least 0')
  e:SetText('20'); e.scripts.OnEnterPressed(e)
  e.scripts.OnEnter(e); local tip = GameTooltip.text; e.scripts.OnLeave(e)
  assert(tip:find('A spell that does not reach that far is never cast', 1, true) and tip:find('Grim Reach', 1, true) and tip:find('Destructive Reach', 1, true), tip)
  assert(not tip:find('%[A%d') and not tip:find('round %d') and not tip:find('%.js') and not tip:find('%.lua'), 'nothing internal: ' .. tip)
  assert(W.characterConfig().fight.distance == 20, 'your character is simmed with it')
  assert(W.settingsSnapshot(W.cfg).fight.distance == 20, 'in the settings code')
  W.saveSettings(); MOCK.fire('ADDON_LOADED', 'WarlockSim'); assert(F().distance == 20, 'kept over a reload')
  MOCK.click("Back to the sim's settings"); assert(F().distance == 0, 'back to 0')
  return 'distance row ok'`);
step('sim v257: Raid setup - Count item summons (after Keep Curse of the Elements up), saved settings, codes, the worn-effect texts', `local W = WLX
  W.selectPage('raid'); W.refresh()
  local l = MOCK.find('FontString', "Count item summons (Book of the Dead, Zarla's Snack Pouch)"); local b
  for _, f in ipairs(MOCK.frames) do if f.parent == l.parent and f.__kind == 'CheckButton' then b = f end end
  assert(b, 'no check box'); assert(b.checked == false and W.cfg.itemSummons == false, 'off at first (the sim\\'s setting)')
  local function y(o) return o.points[1][5] end
  local coe = MOCK.find('FontString', 'Keep Curse of the Elements up').parent
  assert(y(coe) > y(l.parent), 'below Keep Curse of the Elements up')
  b.scripts.OnEnter(b); local tip = GameTooltip.text; b.scripts.OnLeave(b)
  for _, n in ipairs({ 'Book of the Dead', 'Ancient Cornerstone Grimoire', "Zarla's Snack Pouch", 'Cannonball Runner' }) do assert(tip:find(n, 1, true), 'the tip names ' .. n .. ': ' .. tip) end
  assert(not tip:find('%[A%d') and not tip:find('round %d') and not tip:find('%.js') and not tip:find('%.lua') and not tip:find('itemSummons', 1, true), 'nothing internal: ' .. tip)
  b:SetChecked(true); b.scripts.OnClick(b); assert(W.cfg.itemSummons == true, 'ticked')
  assert(W.characterConfig().itemSummons == true, 'your character is simmed with it')
  assert(W.settingsSnapshot(W.cfg).itemSummons == true, 'in the settings code')
  W.saveSettings(); MOCK.fire('ADDON_LOADED', 'WarlockSim'); assert(W.cfg.itemSummons == true, 'kept over a reload')
  W.db.settings.itemSummons = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); assert(W.cfg.itemSummons == false, 'settings saved before it: the default (off)')
  local snap = W.settingsSnapshot(W.cfg); snap.itemSummons = nil; W.applySettings(W.cfg, snap); assert(W.cfg.itemSummons == true, 'a website code from before it: on')
  snap.itemSummons = false; W.applySettings(W.cfg, snap); assert(W.cfg.itemSummons == false, 'a code with it off')
  -- what the character page and the item panel say about a summon
  local worn = { offHand = 13353, trinket1 = 276744 }
  local on, off = W.wornEffectNames(worn, true, W.cfg)
  assert(#on == 0 and #off == 2 and table.concat(off, ','):find("Book of the Dead's Summoned Skeleton", 1, true), 'off: not in what counts: ' .. table.concat(on, ',') .. ' / ' .. table.concat(off, ','))
  local t = W.fxCountedText(W.ITEM_FX[13353], W.cfg); assert(t:find('not counted', 1, true) and t:find('12 DPS', 1, true), t)
  W.cfg.itemSummons = true
  on, off = W.wornEffectNames(worn, true, W.cfg); assert(#on == 2 and #off == 0, 'on: counted')
  assert(#W.wornEffectNames(worn) == 2, 'the sheet numbers still see both items')
  local t2 = W.fxCountedText(W.TRINKET_FX[276744], W.cfg); assert(t2:find('played in the fight', 1, true) and t2:find('Black Dragon Whelp', 1, true), t2)
  MOCK.click("Back to the sim's settings"); assert(W.cfg.itemSummons == false and b.checked == false, 'back to off')
  return 'item summons row ok; ' .. t`);
step('what if: +10 spell power gains, a typed change, nothing entered', `WLX.db.options.fights = 30; MOCK.click("+10 SP"); assert(WLX.jobRunning(), "no sim"); ${pump}
  local r = WLX.lastResult; assert(r.kind == "whatif" and r.diff > 0 and r.err >= 0, "kind / diff: " .. tostring(r.kind) .. " " .. tostring(r.diff))
  assert(MOCK.findLike("FontString", "What if %+10 spell power"), "what changed is shown"); assert(MOCK.findLike("FontString", "DPS for each 1 spell power"), "per point")
  for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.template == "InputBoxTemplate" and f.text == "10" then f:SetText("0") end end
  MOCK.click("Clear"); MOCK.click("Sim this change"); assert(not WLX.jobRunning(), "nothing entered: no sim"); assert(MOCK.findLike("FontString", "Enter a change first"), "says why")
  local n = 0; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.template == "InputBoxTemplate" and f.text == "0" then n = n + 1; if n == 4 then f:SetText("-2") end end end
  MOCK.click("Sim this change"); ${pump}; local r2 = WLX.lastResult; assert(r2.kind == "whatif" and r2.delta.hit == -2 and r2.diff < 0, "-2% hit loses: " .. tostring(r2.delta.hit) .. " " .. tostring(r2.diff))
  MOCK.click("Clear"); n = 0; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.template == "InputBoxTemplate" and f.text == "0" then n = n + 1; if n == 2 then f:SetText("20") end end end
  MOCK.click("Sim this change"); ${pump}; local r3 = WLX.lastResult; assert(r3.kind == "whatif" and r3.delta.shadowSp == 20 and r3.delta.sp == 0 and r3.diff > 0, "+20 Shadow power gains: " .. tostring(r3.delta.shadowSp) .. " " .. tostring(r3.diff))
  assert(MOCK.findLike("FontString", "What if %+20 Shadow power"), "Shadow power is shown")
  MOCK.click("Clear"); n = 0; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.template == "InputBoxTemplate" and f.text == "0" then n = n + 1; if n == 3 then f:SetText("20") end end end
  MOCK.click("Sim this change"); ${pump}; local r4 = WLX.lastResult; assert(r4.kind == "whatif" and r4.delta.fireSp == 20 and r4.diff >= 0, "+20 Fire power: " .. tostring(r4.delta.fireSp) .. " " .. tostring(r4.diff))
  MOCK.click("Clear")
  WLX.db.options.fights = 10; return string.format("+10 SP: %+.1f DPS +- %.1f; -2%% hit: %+.1f DPS; +20 Shadow power: %+.1f; +20 Fire power: %+.1f", r.diff, r.err, r2.diff, r3.diff, r4.diff)`);
step('item sim fights box; minimap button, its clicks, hiding it', `local box; local lab = MOCK.find("FontString", "Fights per item sim"); for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and f.text == "150" and f.parent == lab.parent then box = f end end; assert(box, "no item fights box")
  box:SetText("400"); box.scripts.OnEnterPressed(box); assert(WLX.db.options.itemFights == 400, "item fights: " .. tostring(WLX.db.options.itemFights)); box:SetText("5"); box.scripts.OnEnterPressed(box); assert(WLX.db.options.itemFights == 20, "at least 20"); WLX.db.options.itemFights = 150
  local b = WarlockSimMinimapButton; assert(b and b.shown, "no minimap button"); local was = WarlockSimFrame:IsShown()
  b.scripts.OnClick(b, "LeftButton"); assert(WarlockSimFrame:IsShown() ~= was, "a click opens / closes the window"); b.scripts.OnClick(b, "LeftButton")
  b.scripts.OnEnter(b); b.scripts.OnLeave(b); b.scripts.OnDragStart(b); b.scripts.OnUpdate(b, 0.016); b.scripts.OnDragStop(b); assert(WLX.db.options.minimapAngle ~= 200, "dragging moves it")
  WarlockSimFrame:Hide(); WLX.db.options.fights = 12; b.scripts.OnClick(b, "RightButton"); assert(WarlockSimFrame:IsShown() and WLX.jobRunning(), "right-click opens the window and sims"); WLX.cancelJob(); WLX.db.options.fights = 10
  WarlockSim_Toggle(); assert(not WarlockSimFrame:IsShown(), "the key binding closes it"); WarlockSim_Toggle()
  SlashCmdList.WARLOCKSIM("minimap"); assert(not b.shown and WLX.db.options.minimapButton == false, "/wsim minimap hides it"); SlashCmdList.WARLOCKSIM("minimap"); assert(b.shown, "and shows it again")`);
step('opening the window reads the character (out of combat), and only then', `WarlockSimFrame:Hide(); local before = WLX.char; WLX.char = nil
  WLX.toggleWindow(); assert(WarlockSimFrame:IsShown() and WLX.char and not WLX.char.restored, "not read on opening")
  local c = WLX.char; WLX.refresh(); assert(WLX.char == c, "read again while open"); WLX.toggleWindow(); assert(not WarlockSimFrame:IsShown() and WLX.char == c, "read on closing")
  MOCK.combat = true; WLX.toggleWindow(); MOCK.combat = false; assert(WLX.char == c, "read in combat"); WLX.toggleWindow(); WLX.toggleWindow()`);
step('stop early: the rules', `local st = WLX.singleStop(); local i = 0; repeat i = i + 1 until st(i, 900) or i > 500; assert(i == 40, "a steady DPS stops at the 40th fight: " .. i)
  local base = {}; for f = 1, 200 do base[f] = 900 + (f % 7) * 30 end
  local ps = WLX.pairedStop(base); i = 0; repeat i = i + 1 until ps(i, base[i] + 5) or i > 500; assert(i == 40, "a steady difference stops at 40: " .. i)
  local noisy = WLX.pairedStop(base); i = 0; repeat i = i + 1 until noisy(i, base[i] + ((i % 2 == 0) and 40 or -40)) or i > 500; assert(i == 200, "a difference lost in noise plays every fight of the base run: " .. i)
  local m, e, n = WLX.pairedDiff(base, { base[1] + 2, base[2] + 2 }); assert(n == 2 and math.abs(m - 2) < 1e-9 and e == 0, "pairedDiff over the fights both played")
  WLX.db.options.stopEarly = false; assert(WLX.singleStop() == nil and WLX.pairedStop(base) == nil, "switched off"); WLX.db.options.stopEarly = true`);
step('stop early: What if and an item stop long before the fights set; switched off, they play every fight', `WLX.db.options.fights = 300; MOCK.click("+10 SP"); ${pump}
  local r = WLX.lastResult; assert(r.kind == "whatif" and r.res.iterations < 300 and r.res.iterations >= 40 and r.base.iterations == r.res.iterations, "fights: " .. r.res.iterations)
  local early = r.res.iterations
  WLX.db.options.stopEarly = false; WLX.db.options.fights = 60; MOCK.click("+10 SP"); ${pump}; assert(WLX.lastResult.res.iterations == 60, "off: every fight")
  WLX.db.options.stopEarly = true; WLX.db.options.fights = 10
  MOCK.keys = { shift = true }; MOCK.button = "RightButton"; HandleModifiedItemClick(MOCK.link(1003), MOCK.bagLocation()); MOCK.keys = {}; ${pump}; for i = 1, 16 do MOCK.frame() end
  local t = WarlockSimItemPanel.text.text; WarlockSimItemPanel:Hide()
  return "What if +10 SP: exact enough after " .. early .. " of 300 fights; item: " .. (t:match("Exact enough after %d+ of %d+ fights") or "all fights")`);
const gearCode = step('gear code: what you wear, for the website\'s gear builder', `MOCK.equipped[1] = 1009; MOCK.equipped[5] = 1008
  MOCK.combat = true; MOCK.click("My gear"); MOCK.combat = false; assert(MOCK.findLike("FontString", "You are in combat"), "refused in combat")
  MOCK.click("My gear"); local box; for _, f in ipairs(MOCK.frames) do if f.__kind == "EditBox" and not f.template then box = f end end
  assert(box:GetText():sub(1, 5) == "WFG1:", "no gear code in the box"); assert(MOCK.findLike("FontString", "Gear code made: 6 items, 3 enchants%."), "the count")
  local o = WLX.jsonDecode(WLX.base64Decode(box:GetText():sub(6)))
  local h = o.items.head
  assert(h.ilvl == 83 and h.req == 60 and h.iconId == 133136 and h.set == 211, "level, required level, icon, set: " .. tostring(h.ilvl) .. " " .. tostring(h.req) .. " " .. tostring(h.iconId) .. " " .. tostring(h.set))
  assert(h.raw.ITEM_MOD_SPELL_POWER == 35 and h.raw.ITEM_MOD_HIT_RATING == 10 and h.raw.ITEM_MOD_SPELL_PENETRATION == 13, "raw: the game's own stats")
  assert(h.stats.pierce == 13 and h.stats.spellPen == nil, "the game's Spell Piercing goes as pierce")
  assert(o.items.finger1.stats.spellPen == 10 and o.items.finger1.stats.pierce == nil, "a Spell Penetration line goes as spellPen")
  assert(o.items.chest.set == nil and o.items.chest.req == nil and o.items.chest.ilvl == 60, "no set, no required level")
  assert(o.enchants.offHand and o.enchants.offHand.id == 2650 and o.enchants.offHand.stats.int == 8, "the off-hand enchant")
  assert(o.bag == nil, "no bags unless asked for")
  local cb; for _, f in ipairs(MOCK.frames) do if f.label and f.label.text == "Bags too" then cb = f end end; assert(cb, "the Bags too box")
  cb:SetChecked(true); cb:GetScript("OnClick")(cb); assert(WLX.db.options.gearBags == true, "the box sets the option")
  MOCK.click("My gear"); assert(MOCK.findLike("FontString", "Gear code made: 6 items, 3 enchants, 2 from your bags%."), "the count with bags")
  local ob = WLX.jsonDecode(WLX.base64Decode(box:GetText():sub(6)))
  assert(#ob.bag == 2 and ob.bag[1].id == 1004 and ob.bag[1].slot == "twoHand" and ob.bag[1].stats.sp == 60 and ob.bag[2].id == 1002, "the bags: the staff and the band, not the bread")
  cb:SetChecked(false); cb:GetScript("OnClick")(cb); MOCK.click("My gear")
  assert(MOCK.findLike("FontString", "Enchant not understood, counted as 0: %+18 Spell Damage and Healing / %+1%% Spell Hit / Minor Glow"), "the enchant part it cannot read is named")
  local code = box:GetText(); box:SetText(code); MOCK.click("Load the code"); assert(MOCK.findLike("FontString", "That is a gear code"), "loading a gear code says what it is for")
  assert(WLX.db.lastGear.chest.understood == true and WLX.db.lastGear.head.understood == false, "kept for the dump")
  MOCK.equipped[1] = nil; MOCK.equipped[5] = nil; return code`);
{
  // the website's own reader takes the code (app/gear-builder.js, run with the browser helpers it expects)
  const vm = require('vm');
  const WG = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM, ['engine/settings-code.js', 'data/items.js']);
  const ctx = { WL: WG, atob: s => Buffer.from(s, 'base64').toString('latin1'), btoa: s => Buffer.from(s, 'latin1').toString('base64'), escape, unescape };
  ctx.window = ctx; vm.createContext(ctx);
  vm.runInContext(fs.readFileSync(path.join(SIM, 'app', 'gear-builder.js'), 'utf8'), ctx);
  const g = ctx.WL.decodeGear(gearCode);
  const head = g.slots.head.custom, chest = g.slots.chest.custom, main = g.slots.mainHand.custom;
  assert.strictEqual(Object.keys(g.slots).sort().join(','), 'chest,finger1,finger2,head,mainHand,offHand', 'the items');
  assert.strictEqual(head.name, 'Mish’undare, Circlet of the Mind Flayer', 'a name that is not plain ASCII');
  assert.strictEqual(head.id, 1009); assert.strictEqual(head.quality, '4' === '4' ? 'epic' : '', 'quality');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(chest)), { name: 'Robe of Tests', slot: 'chest', stats: { int: 20, hitPct: 1 }, id: 1008, quality: 'epic' }, 'a robe: chest, its own stats without the enchant');
  assert.strictEqual(main.weapon, 'sword'); assert.strictEqual(main.slot, 'mainHand');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.enchants.chest.custom)), { name: '+4 All Stats', stats: { int: 4, spi: 4, sta: 4 }, id: 1891 }, 'the robe\'s enchant');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.enchants.head.custom.stats)), { sp: 18, hitPct: 1 }, 'the head enchant: what could be read');
  assert(!g.enchants.finger1, 'a ring enchant is not sent (rings take none on the website)');
  assert.deepStrictEqual(JSON.parse(JSON.stringify(g.enchants.offHand.custom)), { name: '+8 Intellect', stats: { int: 8 }, id: 2650 }, 'the off-hand enchant');
  assert.strictEqual(head.stats.pierce, 13, 'Spell Piercing reaches the website as pierce');
  assert.strictEqual(g.slots.finger1.custom.stats.spellPen, 10, 'Spell Penetration reaches the website as spellPen');
  assert.strictEqual(g.ignored.length, 0, 'the website ignores nothing: ' + g.ignored.join(', '));
  console.log('ok   gear code: the website\'s gear builder reads it: ' + Object.keys(g.slots).length + ' items, ' + Object.keys(g.enchants).length + ' enchants, the new fields (level, icon, set, raw stats, bags) are left to it');
}
step('Escape closes the window (the list the game walks), and the game\'s own Escape handlers are left alone', `assert(#MOCK.escHandlers == 0, "an entry of the addon's in the game's Escape handlers taints every Escape")
  local n = 0; for _, name in ipairs(UISpecialFrames) do if name == "WarlockSimFrame" then n = n + 1 end end; assert(n == 1, "on the list of windows Escape closes: " .. n .. " times")
  if not WarlockSimFrame:IsShown() then WLX.toggleWindow() end; assert(MOCK.closeSpecialWindows() and not WarlockSimFrame:IsShown(), "Escape's list does not close it"); WLX.toggleWindow()`);
step('the watcher notes actions of this addon the game blocks, and only those', `local chat = #MOCK.chat
  MOCK.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "ClearTarget()"); assert(WLX.db.blocked == nil, "another addon's block was noted")
  MOCK.combat = true; MOCK.fire("ADDON_ACTION_BLOCKED", "WarlockSim", "ClearTarget()"); MOCK.fire("ADDON_ACTION_BLOCKED", "WarlockSim", "ClearTarget()"); MOCK.combat = false
  MOCK.fire("ADDON_ACTION_FORBIDDEN", "WarlockSim", "UNKNOWN()")
  local b = WLX.db.blocked; assert(b and #b == 3 and b[1].action == "UNKNOWN()" and b[1].event == "ADDON_ACTION_FORBIDDEN" and b[3].combat == true, "the list")
  assert(#MOCK.chat == chat + 2, "one chat line per action, not per block: " .. (#MOCK.chat - chat))
  for i = 1, 30 do MOCK.fire("ADDON_ACTION_BLOCKED", "WarlockSim", "X" .. i .. "()") end; assert(#WLX.db.blocked == 20, "the last 20 only")
  SlashCmdList.WARLOCKSIM("blocked"); assert(MOCK.chat[#MOCK.chat]:find("blocked", 1, true)); SlashCmdList.WARLOCKSIM("dump"); assert(WLX.db.dump.blocked == WLX.db.blocked)
  WLX.db.blocked = nil; SlashCmdList.WARLOCKSIM("blocked"); assert(MOCK.chat[#MOCK.chat]:find("has not blocked anything", 1, true))`);
step('Sim: the DPS is on screen before the stat weights are done', `WLX.db.options.weights = true; WLX.db.options.fights = 12; MOCK.click("Sim"); assert(WLX.jobRunning(), "no sim started")
  local seen = false; local n = 0
  while WLX.jobRunning() do MOCK.frame(); n = n + 1; if not seen and MOCK.findLike("FontString", "Stat weights: still simming") then seen = true; assert(MOCK.findLike("FontString", "^%d+%.%d DPS"), "DPS shown with the note") end; if n > 3000000 then error("never ends") end end
  assert(seen, "the DPS was not shown before the stat weights"); assert(not MOCK.findLike("FontString", "Stat weights: still simming"), "the note is gone at the end")
  assert(MOCK.find("FontString", "in spell power"), "stat weights shown at the end")`);
step('Sim again with nothing changed: the result is there at once', `local before = WLX.lastResult.res.dps; MOCK.click("Sim"); assert(not WLX.jobRunning(), "it simmed again")
  assert(WLX.lastResult.remembered and WLX.lastResult.res.dps == before, "not the remembered result"); assert(MOCK.findLike("FontString", "Nothing has changed since this was simmed"), "no word about it")
  local F = WLX.cfg.fight; F.channelEndDelayMs = 200; MOCK.click("Sim"); assert(WLX.jobRunning(), "another channel end delay is another sim"); WLX.cancelJob(); F.channelEndDelayMs = 150
  F.clipReaction = false; MOCK.click("Sim"); assert(WLX.jobRunning(), "no reaction before a clip is another sim"); WLX.cancelJob(); F.clipReaction = true
  MOCK.click("Sim"); assert(not WLX.jobRunning() and WLX.lastResult.remembered, "set back: the remembered result")
  WLX.db.options.fights = 13; MOCK.click("Sim"); assert(WLX.jobRunning(), "another number of fights is another sim"); WLX.cancelJob(); WLX.db.options.fights = 10; WLX.db.options.weights = false`);
// sim v281: Undead (Touch of the Grave hits by maximum health) get a Stamina weight too, other races not
step('Stat weights: Stamina for an Undead, not for an Orc', `WLX.db.options.weights = true; WLX.db.options.fights = 6
  local function run(race) WLX.simBuild((WLX.characterBuildNow()), race, WLX.characterConfig(), 'Test ' .. race); local n = 0; while WLX.jobRunning() do MOCK.frame(); n = n + 1; if n > 3000000 then error("never ends") end end; return WLX.lastResult end
  local u = run('undead'); assert(u.weights and u.weights.sta ~= nil and u.weights.sp ~= nil, "no Stamina weight for an Undead"); assert(MOCK.findLike("FontString", "10 Stamina = "), "no Stamina line")
  local o = run('orc'); assert(o.weights and o.weights.sta == nil, "an Orc got a Stamina weight"); assert(not MOCK.findLike("FontString", "10 Stamina = "), "the Stamina line stayed")
  print("    Undead: 10 Stamina = " .. string.format("%.2f", u.weights.sta * 10 / u.weights.sp) .. " spell power")
  WLX.db.options.fights = 10; WLX.db.options.weights = false`);
// sim v283: spell power that is on you only while it holds (standing still, an area, at night) is taken off what was read
step('a situational bonus on you while reading is noted, and only then', `local was7, day = MOCK.equipped[7], C_DateAndTime
  MOCK.items[278970] = { name = 'Legwraps of Gathering Flame', loc = 'INVTYPE_LEGS', class = 4, sub = 1, api = { ITEM_MOD_STAMINA_SHORT = 25, ITEM_MOD_INTELLECT_SHORT = 17, ITEM_MOD_SPELL_POWER_SHORT = 30 }, lines = { 'Legwraps of Gathering Flame', '+25 Stamina', '+17 Intellect' } }
  MOCK.items[278203] = { name = 'Moonwoven Leggings', loc = 'INVTYPE_LEGS', class = 4, sub = 1, api = { ITEM_MOD_STAMINA_SHORT = 22 }, lines = { 'Moonwoven Leggings', '+22 Stamina' } }
  local function read(id, isDay) MOCK.equipped[7] = id; C_DateAndTime = { IsDayTime = function() return isDay end }; local c = assert(WLX.doReadCharacter()); return c end
  local moving = read(278970, true); assert(moving.state.situSp == nil, 'no buff: ' .. tostring(moving.state.situSp))
  MOCK.auras[#MOCK.auras + 1] = { name = 'Legwraps of Gathering Flame', spellId = 1309243 }
  local c = read(278970, true); assert(c.state.situSp == 15 and math.abs(moving.gear.sp - c.gear.sp - 15) < 0.01, 'standing still: ' .. tostring(c.state.situSp))
  for _, n in ipairs(c.otherAuras) do assert(n ~= 'Legwraps of Gathering Flame', 'named as an unknown buff') end
  MOCK.auras[#MOCK.auras] = nil
  assert(read(278203, false).state.situSp == 7, 'at night'); assert(read(278203, true).state.situSp == nil, 'by day')
  MOCK.auras[#MOCK.auras + 1] = { name = 'Leader of the Pack', spellId = 24932 }; assert(read(278203, true).buffsOnYou.moonkinAura, 'the Feral aura is the Druid aura'); MOCK.auras[#MOCK.auras] = nil
  MOCK.equipped[7], C_DateAndTime = was7, day; WLX.doReadCharacter()`);
step('the builds appear one by one; asked again, they are there at once',`WLX.db.options.fights = 11; MOCK.click("Rank builds"); assert(WLX.jobRunning(), "another number of fights: a new sim"); local seen = false; local n = 0
  while WLX.jobRunning() do MOCK.frame(); n = n + 1; if not seen and MOCK.findLike("FontString", "more to come") then seen = true end; if n > 3000000 then error("never ends") end end
  assert(seen, "no list before the last build was done"); assert(not MOCK.findLike("FontString", "more to come"), "the note is gone at the end")
  MOCK.click("Rank builds"); assert(not WLX.jobRunning() and WLX.lastResult.remembered and WLX.lastResult.kind == "rank", "the list was not remembered"); WLX.db.options.fights = 10`);
step('the speed: automatic by default, a saved "stay smooth" of the version before moves over once', `assert(WLX.db.options.speed == "auto", "default speed: " .. tostring(WLX.db.options.speed))
  local o = WarlockSimDB.options; o.speed = "smooth"; o.speedDefault = nil; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db.options.speed == "auto", "moved over")
  WLX.db.options.speed = "smooth"; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db.options.speed == "smooth", "a choice made afterwards stays"); WLX.db.options.speed = "auto"`);
// -- the pace of the jobs: "Automatic" follows the game's frame time; a job that waits sleeps (Core.lua)
step('the speed "Automatic": what is left of a 33 ms frame out of combat (4-30 ms), a quarter of the game\'s share in combat (2-8 ms); the other speeds stay fixed', `local A = WLX.autoBudget
  for _, ms in ipairs({ 0, 3, 10, 16, 25, 33, 50, 100, 500 }) do local o, c = A(ms, false), A(ms, true); assert(o >= 4 and o <= 30 and c >= 2 and c <= 8, ms .. ' ms: ' .. o .. ' / ' .. c) end
  assert(A(10, false) == 23 and A(0, false) == 30 and A(40, false) == 4 and A(20, true) == 5 and A(100, true) == 8 and A(4, true) == 2, 'the rule')
  local o, keep, seen = WLX.db.options, WLX.onItemResult, {}; WLX.onItemResult = nil; WLX.selectPage('dps'); WLX.cancelBackground()
  assert(WLX.startJob('Pace', 1e9, function(j) while true do j.done = j.done + 1; WLX.onTick() end end), 'no job')
  local ok, err = pcall(function()
    for _, combat in ipairs({ false, true }) do
      MOCK.combat = combat
      for _, e in ipairs({ 0.004, 0.016, 0.033, 0.05, 0.1, 1 }) do
        MOCK.elapsed = e
        for i = 1, 5 do MOCK.frame(); local b = WLX.jobPace(); assert(b >= (combat and 2 or 4) and b <= (combat and 8 or 30), e .. ' s frames' .. (combat and ' in combat' or '') .. ': ' .. b .. ' ms') end
        local b = WLX.jobPace(); seen[#seen + 1] = string.format('%s%d:%g', combat and 'c' or '', e * 1000, math.floor(b * 10 + 0.5) / 10)
        if e >= 0.1 then assert(b == (combat and 8 or 4), 'slow frames: ' .. b) end
        if e <= 0.004 then assert(b == (combat and 2 or 30), 'fast frames: ' .. b) end
      end
    end
    MOCK.combat = false; MOCK.elapsed = 0.1
    for k, v in pairs({ smooth = 8, fast = 30, fastest = 100 }) do o.speed = k; MOCK.frame(); assert(WLX.jobPace() == v, k .. ': ' .. tostring(WLX.jobPace())) end
  end)
  o.speed, MOCK.elapsed, MOCK.combat = 'auto', nil, false; WLX.cancelJob(); WLX.onItemResult = keep
  if not ok then error(err, 0) end
  return 'frame ms:budget ' .. table.concat(seen, ' ')`);
step('a job that waits: the driver is hidden (no work each frame); WL.wakeJobs, the end of a fight and a timer once a second wake it; it gives way to a sim you start', `WLX.selectPage('dps'); WLX.cancelBackground(); MOCK.frame()
  local keep, dropWas = WLX.onItemResult, WLX.onJobDropped; WLX.onItemResult = nil
  local cands, before = {}, {}
  for _, f in ipairs(MOCK.frames) do if f.events.PLAYER_REGEN_ENABLED and f.scripts.OnUpdate and f.scripts.OnEvent and not f.parent then cands[#cands + 1] = f; before[f] = f.shown end end
  local timers, hold, fed, dropped, d, run = MOCK.liveTimers(), true, 0, 0
  WLX.onJobDropped = function(...) dropped = dropped + 1; if dropWas then dropWas(...) end end
  local ok, err = pcall(function()
    assert(WLX.startJob('Waits', 3, function(j) for i = 1, 3 do fed = fed + 1; j.done = i; coroutine.yield() end; j.result.kind = 'item' end, false, function() return hold end), 'not started')
    for _, f in ipairs(cands) do if f.shown and not before[f] then d = f end end; assert(d, 'the driver')
    assert(WLX.jobPaused() and not WLX.jobRunning(), 'a job that waits counts as running')
    local calls = 0; run = d.scripts.OnUpdate; d.scripts.OnUpdate = function(...) calls = calls + 1; return run(...) end
    MOCK.frame(); assert(not d.shown and fed == 0 and MOCK.liveTimers() == timers + 1, 'asleep with its timer')
    calls = 0; for i = 1, 30 do MOCK.frame() end; assert(calls == 0 and fed == 0, 'looked every frame: ' .. calls)
    WLX.wakeJobs(); assert(d.shown, 'WL.wakeJobs'); MOCK.frame(); assert(not d.shown and fed == 0, 'woken while it still waits: not back to sleep')
    hold = false; WLX.wakeJobs(); MOCK.frame(); assert(fed == 1 and d.shown and MOCK.liveTimers() <= timers + 1, 'woken: fed')
    hold = true; MOCK.frame(); assert(not d.shown and fed == 1)
    hold = false; MOCK.fire('PLAYER_REGEN_ENABLED'); assert(d.shown, 'the end of a fight'); MOCK.frame(); assert(fed == 2)
    hold = true; MOCK.frame(); assert(not d.shown); hold = false; calls = 0; local n = 0
    repeat MOCK.frame(); n = n + 1 until fed == 3 or n > 200
    assert(fed == 3 and n <= 64 and calls <= 2, 'the timer: after ' .. n .. ' frames, ' .. calls .. ' looks')
    n = 0; while WLX.jobRunning() or WLX.jobPaused() do MOCK.frame(); n = n + 1; assert(n < 10) end
    for i = 1, 70 do MOCK.frame() end; assert(not d.shown and MOCK.liveTimers() == timers, 'done: hidden, no timer left')
    -- a job without a wait never waits, also in combat
    MOCK.combat = true; fed = 0; assert(WLX.startJob('Mine', 3, function(j) for i = 1, 3 do fed = fed + 1; j.done = i; coroutine.yield() end; j.result.kind = 'item' end))
    assert(WLX.jobRunning()); MOCK.frame(); assert(fed == 1, 'a job without a wait waited'); WLX.cancelJob(); MOCK.combat = false
    -- giving way: one that waits, to a sim you start; one with a wait that runs, to yours but not to background work
    hold = true; assert(WLX.startJob('Waits', 3, function() coroutine.yield() end, false, function() return hold end)); MOCK.frame()
    assert(WLX.startJob('Mine', 3, function() coroutine.yield() end) and dropped == 1 and select(3, WLX.jobProgress()) == 'Mine', 'a job that waits is in the way'); WLX.cancelJob()
    hold = false; assert(WLX.startJob('Waits', 3, function() coroutine.yield() end, false, function() return hold end)); MOCK.frame()
    assert(WLX.startJob('Sheet', 3, function() end, true) == false, 'background work took the place of a job of yours')
    assert(WLX.startJob('Mine', 3, function() coroutine.yield() end) and dropped == 2, 'a job with a wait does not give way to yours'); WLX.cancelJob()
  end)
  if d and run then d.scripts.OnUpdate = run end
  WLX.onJobDropped, WLX.onItemResult, MOCK.combat = dropWas, keep, false; if WLX.jobRunning() or WLX.jobPaused() then WLX.cancelJob() end
  if not ok then error(err, 0) end`);
step('the fight: 180 s by default, a saved 120 s of the versions before moves over once', `assert(WLX.cfg.fight.duration == 180, "default fight: " .. tostring(WLX.cfg.fight.duration))
  WLX.cfg.fight.duration = 120; WLX.saveSettings(); WarlockSimDB.options.fightDefault = nil; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.fight.duration == 180, "moved over: " .. tostring(WLX.cfg.fight.duration))
  WLX.cfg.fight.duration = 120; WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.fight.duration == 120, "a choice made afterwards stays")
  WLX.cfg.fight.duration = 180; WLX.saveSettings()`);
step('the boss\'s level resistance: off by default, a saved "on" of the versions before moves over once', `assert(WLX.cfg.combat.levelResist.on == false, "default: on")
  WLX.cfg.combat.levelResist.on = true; WLX.saveSettings(); assert(WarlockSimDB.settings.levelResist == true, "saved on")
  WarlockSimDB.options.levelResistDefault = nil; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.combat.levelResist.on == false, "moved over")
  WLX.cfg.combat.levelResist.on = true; WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.combat.levelResist.on == true, "a code's choice made afterwards stays")
  WLX.cfg.combat.levelResist.on = false; WLX.saveSettings()`);
step('saved settings of the versions before get the new fight settings at their defaults', `WLX.cfg.fight.latencyMs = 80; WLX.cfg.fight.channelEndDelayMs = 0; WLX.cfg.fight.clipReaction = false; WLX.saveSettings()
  local s = WarlockSimDB.settings.fight; assert(s.latencyMs == 80 and s.channelEndDelayMs == 0 and s.clipReaction == false, "saved")
  MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.fight.channelEndDelayMs == 0 and WLX.cfg.fight.clipReaction == false, "a choice of yours stays")
  s = WarlockSimDB.settings.fight; s.channelEndDelayMs = nil; s.clipReaction = nil   -- saved by a version without them
  MOCK.fire("ADDON_LOADED", "WarlockSim"); local f = WLX.cfg.fight; assert(f.latencyMs == 80 and f.channelEndDelayMs == 150 and f.clipReaction == true, "old settings: " .. tostring(f.latencyMs) .. " " .. tostring(f.channelEndDelayMs) .. " " .. tostring(f.clipReaction))
  f.latencyMs = 0; WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); WLX.refresh()`);
step('saved settings from before the length variation in seconds: a saved 10% (the old default) moves to 5 s once, another % stays', `local s, f
  WLX.cfg = WLX.newConfig(); WLX.saveSettings(); s = WarlockSimDB.settings.fight; s.durationVarMode = nil; s.durationVarSec = nil
  MOCK.fire("ADDON_LOADED", "WarlockSim"); f = WLX.cfg.fight; assert(f.durationVarMode == "sec" and f.durationVarSec == 5 and f.durationVarPct == 10, "moved over: " .. tostring(f.durationVarMode))
  WLX.saveSettings(); assert(WarlockSimDB.settings.fight.durationVarMode == "sec", "saved with the mode")
  f.durationVarMode = "pct"; WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.cfg.fight.durationVarMode == "pct", "a choice made afterwards stays")
  s = WarlockSimDB.settings.fight; s.durationVarMode = nil; s.durationVarSec = nil; s.durationVarPct = 15
  MOCK.fire("ADDON_LOADED", "WarlockSim"); f = WLX.cfg.fight; assert(f.durationVarMode == "pct" and f.durationVarPct == 15, "a % from a code stays: " .. tostring(f.durationVarMode))
  WLX.cfg = WLX.newConfig(); WLX.saveSettings(); MOCK.fire("ADDON_LOADED", "WarlockSim"); WLX.refresh(); assert(WLX.cfg.fight.durationVarMode == "sec")`);
step('the tip fits on one line', `WLX.refresh(); local t = MOCK.findLike("FontString", "^|cff9482c9Tip:|r "); assert(t, "no tip"); local plain = t.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  assert(#plain <= 60, "the tip is " .. #plain .. " characters: " .. plain); return plain`);
step('a worn trinket and main-hand enchant with an effect count in the fight, and go with the item in an item sim', `MOCK.items[18820] = { name = 'Talisman of Ephemeral Power', loc = 'INVTYPE_TRINKET', class = 4, sub = 0, api = {},
    lines = { 'Talisman of Ephemeral Power', 'Use: Increases damage and healing done by magical spells and effects by up to 175 for 15 sec. (1 Min, 30 Sec Cooldown)' } }
  MOCK.equipped[13] = 18820; MOCK.items[1005].ench = 8217; WLX.doReadCharacter()
  local w = WLX.char.worn; assert(w.trinket1 == 18820 and w.mainHand == 1005 and w.mainEnchant == 8217, 'worn: ' .. tostring(w.trinket1) .. ' ' .. tostring(w.mainEnchant))
  local cfg = WLX.characterConfig(); assert(cfg.gearBuilder and #WLX.equippedTrinkets(cfg) == 1 and #WLX.equippedEnchantFx(cfg) == 1, 'not in the fight')
  WLX.refresh(); local named = false
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.height == 14 and f.scripts.OnEnter and not f.scripts.OnClick then f.scripts.OnEnter(f); if GameTooltip.text:find('What these do counts in the fight: Talisman of Ephemeral Power, Revelation', 1, true) then named = true end end end
  assert(named, 'not named on My DPS (hover)')
  MOCK.refItem = 18820; ItemRefTooltip.shown = true; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  local t = WarlockSimItemPanel.text.text
  local dps = tonumber(t:match('|cff40ff40%+?([%-%d%.]+) DPS'))
  assert(dps and dps > 5, 'the trinket is worth its use effect: ' .. t); assert(not t:find('Not counted on Talisman', 1, true), 'its effect is counted: ' .. t)
  assert(not t:find('175 spell power', 1, true), 'its Use: line is no stat: ' .. t)
  assert(not t:find('Enchant ignored', 1, true), 'a trinket takes no enchant off: ' .. t)
  local plainBase = tonumber((t:gsub('|c%x%x%x%x%x%x%x%x', ''):match('([%d%.]+) DPS as you are%. ')))
  -- a new main hand against the worn one with Revelation: the enchant's effect is left out of both sides
  MOCK.items[1010] = { name = 'Other Blade', loc = 'INVTYPE_WEAPONMAINHAND', class = 2, sub = 7, api = { ITEM_MOD_SPELL_POWER_SHORT = 30 }, lines = { 'Other Blade' } }
  MOCK.refItem = 1010; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  local t2 = WarlockSimItemPanel.text.text
  assert(t2:find('Enchant ignored: Revelation on Short Blade.', 1, true), 'Revelation named: ' .. t2)
  local noEnch = tonumber((t2:gsub('|c%x%x%x%x%x%x%x%x', ''):match('([%d%.]+) DPS as you are %(without the enchant%)')))
  assert(plainBase and noEnch and noEnch < plainBase, 'without Revelation the run as you are is lower: ' .. tostring(plainBase) .. ' / ' .. tostring(noEnch))
  assert(t2:find('about the same', 1, true), 'the same stats, the enchant on neither side: ' .. t2)
  ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}; MOCK.equipped[13] = nil; MOCK.items[1005].ench = nil; WLX.doReadCharacter(); ${pump}
  assert(WLX.characterConfig().gearBuilder == nil, 'gone again')
  return 'a second Talisman of Ephemeral Power in the empty trinket slot: +' .. dps .. ' DPS; as you are ' .. plainBase .. ', without Revelation ' .. noEnch`);
step("sim v238: Lord Sakrasis' Scepter (off hand), Scented Runewood Brooch and an item with health per 5 sec. are counted, not reported as not counted", `local W = WLX
  local hp5id = next(W.ITEM_HP5)
  MOCK.items[5028] = { name = "Lord Sakrasis' Scepter", loc = 'INVTYPE_HOLDABLE', class = 4, sub = 0, api = { ITEM_MOD_INTELLECT_SHORT = 6 },
    lines = { "Lord Sakrasis' Scepter", 'Held In Off-hand', '+6 Intellect', 'Chance on hit: Smite your target with the power of the holy spring, inflicting 56 Holy damage.' } }
  MOCK.items[269741] = { name = 'Scented Runewood Brooch', loc = 'INVTYPE_TRINKET', class = 4, sub = 0, api = {},
    lines = { 'Scented Runewood Brooch', 'Equip: Harmful spell casts and attacks against Furbolg have a chance to deal 84 to 126 Nature damage.' } }
  MOCK.items[hp5id] = { name = 'Healthy Band', loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_STAMINA_SHORT = 5 },
    lines = { 'Healthy Band', '+5 Stamina', 'Equip: Restores 10 health per 5 sec.' } }
  local function sim(id) MOCK.refItem = id; ItemRefTooltip.shown = true; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}; return WarlockSimItemPanel.text.text end
  local t = sim(5028)
  assert(t:find("Counted on Lord Sakrasis' Scepter: what it does is played in the fight", 1, true) and not t:find('Not counted on Lord', 1, true), 'the Scepter: ' .. t)
  assert(W.db.lastItem and t:find('Instead of', 1, true), 'simmed against the off hand: ' .. t)
  t = sim(269741)
  assert(t:find('Counted on Scented Runewood Brooch: what it does is played in the fight, only against Furbolg (Boss type in Raid setup): the boss type set now is not that, so it adds nothing', 1, true) and not t:find('Not counted on Scented', 1, true), 'the Brooch: ' .. t)
  t = sim(hp5id)
  assert(not t:find('Not counted on Healthy Band', 1, true), 'health per 5 sec.: ' .. t)
  MOCK.items[1099] = { name = 'Unlisted Band', loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = {}, lines = { 'Unlisted Band', 'Equip: Restores 10 health per 5 sec.' } }
  t = sim(1099); assert(t:find('Not counted on Unlisted Band', 1, true), 'an item the sim does not list stays not counted: ' .. t)
  -- worn: named on My DPS
  MOCK.equipped[17] = 5028; W.doReadCharacter(); W.refresh(); local named = false
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.height == 14 and f.scripts.OnEnter and not f.scripts.OnClick then f.scripts.OnEnter(f); if GameTooltip.text:find("What these do counts in the fight: Lord Sakrasis' Scepter", 1, true) then named = true end end end
  assert(named, 'the worn Scepter named on My DPS')
  ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}; MOCK.equipped[17] = 1006; W.doReadCharacter(); ${pump}`);
step("Headmaster's Charge: its buff on you while you are read counts once, kept over a reload; an item sim with it in and out", `local keep16, keep17, keepA = MOCK.equipped[16], MOCK.equipped[17], WLX.copy(MOCK.auras)
  MOCK.items[13937] = { name = "Headmaster's Charge", loc = 'INVTYPE_2HWEAPON', class = 2, sub = 10, api = { ITEM_MOD_INTELLECT_SHORT = 20 }, lines = { "Headmaster's Charge", 'Use: Gives 20 additional intellect to party members within 30 yards. (10 Min Cooldown)' } }
  MOCK.items[1011] = { name = 'Bare Staff', loc = 'INVTYPE_2HWEAPON', class = 2, sub = 10, api = { ITEM_MOD_INTELLECT_SHORT = 20 }, lines = { 'Bare Staff' } }
  local function aura(x) MOCK.auras = WLX.copy(keepA); if x then table.insert(MOCK.auras, x) end; WLX.doReadCharacter(); return WLX.char.gear.int end
  local ON, BYNAME = { name = "Headmaster's Charge", spellId = 18264 }, { name = 'Spell 18264', spellId = 1300099 }
  -- every run's Intellect, as played: the last two of an item sim are you as you are (unless it was kept) and with the item
  local simulate, ints = WLX.simulate, {}; WLX.simulate = function(b, race, c, ...) ints[#ints + 1] = WLX.computeStats(b, race, c).int; return simulate(b, race, c, ...) end
  local use = 20 * (WLX.cfg.buffs.blessingOfKings.on and 1.1 or 1)
  local function change() local me = WLX.computeStats(WLX.characterBuildNow(), 'orc', WLX.characterConfig()).int; return math.floor((ints[#ints] - me) * 100 / use + 0.5) end
  MOCK.equipped[16], MOCK.equipped[17] = 1011, nil
  local other = aura(); assert(WLX.char.state.prepull == nil, 'nothing on you')
  -- somebody else's (the staff not worn): since sim v263 the sim has it as a raid buff, Headmaster's Charge (party member):
  -- taken off your numbers like Arcane Intellect, Raid setup decides
  local party = aura(ON)
  assert(math.abs(other - party - 20) < 0.01 and WLX.char.state.prepull == nil and WLX.char.buffsOnYou.headmastersCharge == true and WLX.char.state.buffs.headmastersCharge == true and WLX.characterConfig().gearBuilder == nil, "somebody else's: taken off like a raid buff " .. other .. ' ' .. party)
  for _, x in ipairs(WLX.char.otherAuras) do assert(x ~= ON.name, 'not among the unknown buffs') end
  WLX.refresh(); local told = false
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.height == 14 and f.scripts.OnEnter and not f.scripts.OnClick then f.scripts.OnEnter(f); if GameTooltip.text:find("Taken off your numbers %(Raid setup decides%): [^%.]*Headmaster's Charge %(party member%)") then told = true end end end
  assert(told, 'named on My DPS as taken off')
  -- the staff put on in an item sim: its use counts (the party member's buff is not ticked)
  ItemRefTooltip.shown = true; MOCK.refItem = 13937; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  local t = WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')
  local d = change(); assert(d == 100, 'its use, the party buff not ticked: ' .. d .. ' ' .. t)
  assert(not t:find('Not counted', 1, true) and t:find("Counted on Headmaster's Charge: +20 Intellect, used before the pull", 1, true) and not t:find('adds nothing', 1, true), 'its words: ' .. t)
  -- the party member's buff ticked: +20 from it, the staff's use adds nothing, and the panel says so
  WLX.cfg.buffs.headmastersCharge.on = true; MOCK.click('Sim this item'); ${pump}; ${frames}
  t = WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')
  d = change(); assert(d == 0, 'its use with the party buff ticked: ' .. d .. ' ' .. t)
  assert(t:find("but not with the same buff from Headmaster's Charge (party member), which is on (Raid setup): your own Use adds nothing", 1, true), 'its words, ticked: ' .. t)
  WLX.cfg.buffs.headmastersCharge.on = false
  aura(); ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  t = WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')
  local up = change(); assert(up == 100, 'without the buff its use counts: ' .. t)
  -- worn
  MOCK.equipped[16] = 13937
  local off = aura(); assert(off == other and WLX.char.state.prepull == nil and #WLX.prepullFx(WLX.characterConfig()) == 1, 'worn, the buff not on you')
  local on = aura(ON); assert(math.abs(off - on - 20) < 0.01 and WLX.char.state.prepull == true, 'worn, the buff on you: taken off the numbers ' .. off .. ' ' .. on)
  assert(aura(BYNAME) == on, 'by its name')
  for _, x in ipairs(WLX.char.otherAuras) do assert(x ~= BYNAME.name, 'it is no unknown buff then') end
  local cfg = WLX.characterConfig(); for k, x in pairs(cfg.buffs) do x.on = WLX.char.buffsOnYou[k] and true or false end; for _, x in pairs(cfg.consumables) do x.on = false end
  assert(math.abs(WLX.computeStats(WLX.characterBuildNow(), 'orc', cfg).int - 420) < 0.01, 'the sim plays the Intellect of the sheet')
  WLX.refresh(); local said = false
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.height == 14 and f.scripts.OnEnter and not f.scripts.OnClick then f.scripts.OnEnter(f); if GameTooltip.text:find("Headmaster's Charge: +20 Intellect, used before the pull, up the whole fight. It was on you while you were read", 1, true) then said = true end end end
  assert(said, 'not told on My DPS (hover)')
  -- worn, the buff on you, the party member's buff ticked as well: +20 once
  local function myInt() return WLX.computeStats(WLX.characterBuildNow(), 'orc', WLX.characterConfig()).int end
  local i0 = myInt(); WLX.cfg.buffs.headmastersCharge.on = true; local i1 = myInt()
  assert(math.abs(i0 - i1) < 1e-6 and #WLX.prepullFx(WLX.characterConfig()) == 0 and WLX.char.buffsOnYou.headmastersCharge == nil, 'worn and ticked: +20 once ' .. i0 .. ' ' .. i1)
  WLX.refresh(); said = false
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.height == 14 and f.scripts.OnEnter and not f.scripts.OnClick then f.scripts.OnEnter(f); if GameTooltip.text:find("Headmaster's Charge (party member) is on (Raid setup), so your own Use adds nothing: the two do not stack.", 1, true) then said = true end end end
  assert(said, 'worn and ticked: not told on My DPS (hover)')
  WLX.cfg.buffs.headmastersCharge.on = false
  -- over a reload: the same; without the mark or with rubbish for it: as before it existed
  WLX.char = nil; MOCK.fire('PLAYER_LOGIN'); local c = WLX.char; local store = WLX.charStore(true)
  assert(c and c.restored and c.gear.int == on, 'kept over a reload: ' .. tostring(c and c.gear.int))
  for _, p in ipairs({ 'none', 'yes', 7 }) do
    local st = store.char.state; st.prepull = p ~= 'none' and p or nil
    WLX.char = nil; MOCK.fire('PLAYER_LOGIN'); assert(WLX.char and math.abs(WLX.char.gear.int - off) < 0.01, 'saved with ' .. p .. ': ' .. tostring(WLX.char and WLX.char.gear.int))
  end
  for _, w in ipairs({ 5, 'x', { mainHand = {} } }) do store.char.worn = w; WLX.char = nil; local ok, e = pcall(MOCK.fire, 'PLAYER_LOGIN'); assert(ok, 'rubbish worn: ' .. tostring(e)) end
  -- its worth: the staff against an empty hand, and another staff against it
  WLX.doReadCharacter(); aura(ON); MOCK.refItem = 13937; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  t = WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''); local worth = change()
  MOCK.refItem = 1011; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  t = WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''); local down = change()
  assert(worth == -200 and down == -100, 'worth ' .. tostring(worth) .. ', the other staff ' .. tostring(down) .. ': ' .. t)
  assert(not t:find('Not counted', 1, true) and t:find("Counted on Headmaster's Charge", 1, true), 'on what comes off: ' .. t)
  WLX.simulate = simulate; ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}; MOCK.equipped[16], MOCK.equipped[17], MOCK.auras = keep16, keep17, keepA; WLX.doReadCharacter(); ${pump}
  return 'in % of its use: swapped in ' .. up .. ', another in its place ' .. down .. ', off altogether ' .. worth .. '; gear Intellect ' .. off .. ' / ' .. on`);
step('"Pop cooldowns" as the website says it, the label fits', `WLX.selectPage('raid'); WLX.refresh()
  local l = MOCK.find('FontString', 'When Bane of Doom explodes'); assert(l and l.parent and l.parent.width == 190, 'the choice')
  assert(6 + #l.text * 6 + 14 <= l.parent.width, 'wider than its box')
  l.parent.scripts.OnEnter(l.parent); local t = GameTooltip.text; l.parent.scripts.OnLeave(l.parent)
  assert(t:find('when the first Bane of Doom explodes (earlier if waiting would cost a use)', 1, true) and t:find('Eureka!', 1, true) and t:find('Wrack', 1, true), t)
  WLX.selectPage('dps'); return (t:gsub('%c', ' '))`);
step('Wrack DS as the rotation: its rules are played, coded and taken over from the ranking like any other build', `local o, keepT, keepP, keepS, tpl = WLX.db.options, WLX.char.talents, WLX.char.pet, WLX.char.sacrifice, WLX.db.options.template
  local w = WLX.BUILD_BY_KEY.wrack_ds; WLX.char.talents, WLX.char.pet, WLX.char.sacrifice, o.template = WLX.copy(w.talents), nil, 'imp', nil
  local b, notes, from = WLX.characterBuildNow(); assert(from == w and #b.rules == 2 and #WLX.validateBuild(b, true) == 0, 'not Wrack DS: ' .. tostring(from and from.key))
  local back = WLX.decodeBuild(WLX.encodeBuild(b)); assert(#back.rules == 2 and table.concat(back.rotation, ',') == table.concat(w.rotation, ','), 'its code')
  WLX.char.talents.siphonLife = nil; b, notes = WLX.characterBuildNow(); assert(#b.rules == 1 and #WLX.validateBuild(b, true) == 0 and table.concat(notes, ' '):find('Siphon Life if missing', 1, true) and not table.concat(notes, ' '):find('loaded build', 1, true), table.concat(notes, ' '))
  WLX.char.talents = keepT; o.template = 'wrack_ds'; b = WLX.characterBuildNow(); assert(#WLX.validateBuild(b, true) == 0, 'with other talents')
  WLX.char.pet, WLX.char.sacrifice, o.template = keepP, keepS, tpl; return table.concat(notes, ' ')`);
step('an item that completes a set bonus: the item, the set bonus and the total', `local keep = { MOCK.equipped[1], MOCK.equipped[5], MOCK.equipped[7] }
  MOCK.items[16686] = { name = 'Magister\\'s Crown', loc = 'INVTYPE_HEAD', class = 4, sub = 1, api = { ITEM_MOD_INTELLECT_SHORT = 10 }, lines = { 'Magister\\'s Crown' } }
  MOCK.items[16688] = { name = 'Magister\\'s Robes', loc = 'INVTYPE_ROBE', class = 4, sub = 1, api = { ITEM_MOD_INTELLECT_SHORT = 10 }, lines = { 'Magister\\'s Robes' } }
  MOCK.items[16687] = { name = 'Magister\\'s Leggings', loc = 'INVTYPE_LEGS', class = 4, sub = 1, api = { ITEM_MOD_INTELLECT_SHORT = 10 }, lines = { 'Magister\\'s Leggings' } }
  MOCK.items[1020] = { name = 'Plain Leggings', loc = 'INVTYPE_LEGS', class = 4, sub = 1, api = { ITEM_MOD_INTELLECT_SHORT = 10 }, lines = { 'Plain Leggings' } }
  MOCK.equipped[1], MOCK.equipped[5], MOCK.equipped[7] = 16686, 16688, 1020; WLX.doReadCharacter()
  assert(WLX.char.worn.items[1] == 16686 and WLX.char.worn.items[7] == 1020, 'every worn item is read')
  assert(WLX.char.level and WLX.characterConfig().combat.casterLevel == WLX.char.level, 'resistances at your level: ' .. tostring(WLX.characterConfig().combat.casterLevel))
  MOCK.refItem = 16687; ItemRefTooltip.shown = true; ${frames}; MOCK.click('Sim this item'); ${pump}; ${frames}
  local t = WarlockSimItemPanel.text.text
  local plain = t:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')
  local total = tonumber(plain:match('Total: ([%+%-][%d%.]+) DPS'))
  local it, st = plain:match('Item: ([%+%-][%d%.]+) DPS.-Set bonus: ([%+%-][%d%.]+) DPS')
  it, st = tonumber(it), tonumber(st)
  assert(total and it and st, 'three numbers: ' .. plain)
  assert(math.abs(it) < 0.05 and st > 1 and math.abs(it + st - total) < 0.11, 'the same stats, the set bonus is the gain: ' .. plain)
  assert(plain:find("Set: Magister's Regalia 2 -> 3 of 8 (+18 spell power)", 1, true), 'the set named: ' .. plain)
  assert(not plain:find('set bonuses are not counted', 1, true), 'old footer: ' .. plain)
  ItemRefTooltip.shown = false; MOCK.refItem = nil; ${frames}
  MOCK.equipped[1], MOCK.equipped[5], MOCK.equipped[7] = keep[1], keep[2], keep[3]; WLX.doReadCharacter(); ${pump}
  return string.format('a third Magister piece: item %+.1f, set bonus %+.1f, total %+.1f DPS', it, st, total)`);
// ---- reading the character and the item sims (2026-12-22): one block ----
lua(`IT = {}
  function IT.plain() return (WarlockSimItemPanel.text.text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')) end
  function IT.item(id, name, loc, api, lines) MOCK.items[id] = { name = name, loc = loc, class = 4, sub = 1, api = api or {}, lines = lines or { name } } end
  function IT.open(id) ItemRefTooltip.shown = true; MOCK.refItem = id; for i = 1, 16 do MOCK.frame() end end
  function IT.close() ItemRefTooltip.shown = false; MOCK.refItem = nil; for i = 1, 16 do MOCK.frame() end end
  function IT.finish() local n = 0; while WLX.jobRunning() do MOCK.frame(); n = n + 1; assert(n < 2000000, 'the job never ends') end end
  function IT.sim(id) IT.open(id); MOCK.click('Sim this item'); IT.finish(); for i = 1, 16 do MOCK.frame() end; return IT.plain() end
  -- the gear builders of every run from here on, until IT.stopLog()
  function IT.log() IT.real, IT.runs = WLX.simulate, {}; WLX.simulate = function(b, r, c, o) IT.runs[#IT.runs + 1] = c; return IT.real(b, r, c, o) end end
  function IT.stopLog() WLX.simulate = IT.real; return IT.runs end
  function IT.note(ch, text) for _, x in ipairs(ch.notes) do if x:find(text, 1, true) then return x end end end
  -- the character read again with these buffs besides (id, name, ...); zone: 'none' = outside, nil = in a raid
  function IT.read(list, zone, more)
    local keep, h = MOCK.auras, { UnitStat, GetSpellBonusDamage, GetSpellCritChance }
    MOCK.auras = WLX.copy(keep); for _, a in ipairs(list) do table.insert(MOCK.auras, a) end
    MOCK.zoneType = zone
    more = more or {}
    UnitStat = function(u, i) local a, b, c, d = h[1](u, i); b = b * ((more.mult or {})[i] or 1) + ((more.add or {})[i] or 0); return b - c + d, b, c, d end
    GetSpellBonusDamage = function(s) return h[2](s) + (more.sp or 0) end
    GetSpellCritChance = function(s) return h[3](s) + (more.crit or 0) end
    local ok, ch = pcall(WLX.doReadCharacter)
    MOCK.auras, MOCK.zoneType, UnitStat, GetSpellBonusDamage, GetSpellCritChance = keep, nil, h[1], h[2], h[3]
    assert(ok and ch, 'read: ' .. tostring(ch)); return ch
  end`);
step('an item\'s effect goes with it in every slot: a neck against Undead, a ring with health per 5 sec., on the panel and on the character sheet', `local W, keep = WLX, WLX.copy(MOCK.equipped)
  local boss, hp = W.cfg.fight.bossType, 285348
  assert(W.ITEM_FX[278504].slot == 'neck' and W.ITEM_HP5[279853] and W.ITEM_HP5[hp], 'the items of this check')
  IT.item(278504, "Gharalis' Nightmare", 'INVTYPE_NECK', { ITEM_MOD_STAMINA_SHORT = 5 }); IT.item(1201, 'Plain Pendant', 'INVTYPE_NECK', { ITEM_MOD_STAMINA_SHORT = 5 })
  IT.item(279853, 'Mending Ring', 'INVTYPE_FINGER'); IT.item(1202, 'Empty Loop', 'INVTYPE_FINGER')
  W.cfg.fight.bossType = 'undead'; MOCK.equipped[2], MOCK.equipped[11] = 1201, 1202; W.doReadCharacter()
  -- the new neck's effect is in, and only then
  local t = IT.sim(278504); local up = tonumber(t:match(':%s*([%+%-][%d%.]+) DPS')); assert(up and up > 3, 'the neck put on: ' .. t)
  assert(t:find("Counted on Gharalis' Nightmare", 1, true) and t:find('Change: no plain stats, only its effect (below)', 1, true), 'its words: ' .. t)
  -- the worn one's is out: against a plain one, and against the empty slot; the gear builder is really gone, not the one of before
  MOCK.equipped[2] = 278504; W.doReadCharacter(); assert(W.characterConfig().gearBuilder.slots.neck.id == 278504, 'worn')
  IT.log(); t = IT.sim(1201); local runs = IT.stopLog(); local down = tonumber(t:match(':%s*([%+%-][%d%.]+) DPS')); assert(down and down < -3, 'the neck taken off: ' .. t)
  assert(runs[#runs].gearBuilder == nil, 'nothing worn has an effect any more')
  PaperDollFrame.shown = true; ${bg}; local neck = tonumber(MOCK.sheetText(2)); assert(neck and neck > 3, 'the number over the neck: ' .. tostring(MOCK.sheetText(2)))
  -- a ring with nothing but health per 5 sec.: worked out, in either ring slot
  local n5 = {}
  for _, slot in ipairs({ 11, 12 }) do
    MOCK.equipped[11], MOCK.equipped[12] = 1202, 1202; MOCK.equipped[slot] = 279853
    IT.log(); ${bg}; runs = IT.stopLog(); n5[slot] = 0
    for _, c in ipairs(runs) do if W.gearHp5(c) == 0 then n5[slot] = n5[slot] + 1 end end
    assert(n5[slot] == 1, 'slot ' .. slot .. ': fights without the ring: ' .. n5[slot])
  end
  PaperDollFrame.shown = false; MOCK.equipped[11], MOCK.equipped[12] = 1202, 1202; W.doReadCharacter()
  t = IT.sim(279853); assert(t:find('Counted on Mending Ring: its ' .. W.ITEM_HP5[279853] .. ' health per 5 sec., played in the fight', 1, true) and not t:find('nothing the sim counts', 1, true), 'the ring in words: ' .. t)
  -- a two-hander takes the off hand's effect with it
  MOCK.equipped[17] = 5028; W.doReadCharacter(); IT.log(); IT.sim(1004); runs = IT.stopLog(); local gb = runs[#runs].gearBuilder; assert(not (gb and gb.slots.offHand), 'the off hand comes off')
  IT.close(); W.cfg.fight.bossType = boss; MOCK.equipped = keep; W.doReadCharacter()
  return string.format('neck %+.1f / %+.1f DPS, over the slot %s', up, down, neck)`);
step('an item that has an effect and starts a set bonus: its effect is in "Item", the bonus in "Set bonus"', `local W, keep = WLX, WLX.copy(MOCK.equipped)
  IT.item(17064, 'Shard of the Scale', 'INVTYPE_TRINKET'); IT.item(278476, 'Bark of the Scale', 'INVTYPE_TRINKET')
  MOCK.equipped[13], MOCK.equipped[14] = 17064, 17064; W.doReadCharacter(); IT.log(); local t = IT.sim(278476); local runs = IT.stopLog()
  local alone, all; for _, c in ipairs(runs) do local gb = c.gearBuilder; if gb and gb.slots.trinket1.id == 278476 then if gb.sets then alone = c else all = c end end end
  assert(alone and all, 'both runs: ' .. #runs)
  local function n(c, id) local k = 0; for _, x in ipairs(W.equippedTrinkets(c)) do if x.id == id then k = k + 1 end end; return k end
  assert(n(alone, 278476) == n(all, 278476) and #W.equippedTrinkets(alone) == #W.equippedTrinkets(all), 'the new trinket in both')
  assert(#W.setEquipFx(alone) + #W.equippedSetFx(alone) < #W.setEquipFx(all) + #W.equippedSetFx(all), 'the set bonus only in the second')
  assert(t:find('Item: ', 1, true) and t:find('Set bonus: ', 1, true), t)
  IT.close(); MOCK.equipped = keep; W.doReadCharacter()`);
step('zone trinkets: the bonus of the zone you are read in comes off your numbers, by its own buff', `local W, keep = WLX, WLX.copy(MOCK.equipped)
  IT.item(12930, 'Briarwood Reed', 'INVTYPE_TRINKET'); IT.item(21565, 'Rune of Perfection', 'INVTYPE_TRINKET'); IT.item(272061, 'Darkspear Voodoo Seal', 'INVTYPE_TRINKET')
  for _, x in ipairs({ { 12930, 1318327, 'situSp', 'sp', 'sp' }, { 21565, 1317444, 'situPierce', 'pierce', 'pierce' }, { 272061, 1318125, 'situMp5', 'mp5', 'mp5' } }) do
    MOCK.equipped[13] = x[1]; local v = W.TRINKET_FX[x[1]].equip[x[4]]; assert(v and v > 0, 'data of ' .. x[1])
    local a = IT.read({}); assert(a.state[x[3]] == nil, 'its buff not on you'); local g = a.gear[x[5]]
    local b = IT.read({ { name = 'Zone', spellId = x[2] } }); assert(b.state[x[3]] == v and math.abs(g - b.gear[x[5]] - v) < 0.01, x[3] .. ': ' .. tostring(b.state[x[3]]) .. ' ' .. g .. ' ' .. b.gear[x[5]])
  end
  MOCK.equipped[13] = 12930; assert(IT.read({ { name = 'Briarwood Reed', spellId = 1318326 } }).state.situSp == nil, 'the part that always counts stays')
  MOCK.equipped = keep; W.doReadCharacter()`);
step('world buffs on you are taken off and not added back: by id, by name, both spells once, in a raid, several at once, Songflower with Blessing of Kings', `local W = WLX
  local cpi = W.DEFAULT_CONFIG.combat.critPerInt
  local g0 = W.copy(IT.read({}, 'none').gear)
  local function near(ch, what) for _, k in ipairs({ 'sp', 'int', 'spi', 'sta', 'critPct', 'shadowSp' }) do assert(math.abs(ch.gear[k] - g0[k]) < 0.002, what .. ': ' .. k .. ' ' .. ch.gear[k] .. ' instead of ' .. g0[k]) end end
  local RC, INNER = { name = 'Rallying Cry of the Dragonslayer', spellId = 22888 }, { name = 'Rallying Cry of the Dragonslayer', spellId = 1304452 }
  local up = { sp = 80, crit = 10 }
  local ch = IT.read({ RC }, 'none', up); near(ch, 'Rallying Cry')
  assert(IT.note(ch, 'taken off your numbers and not counted: Rallying Cry of the Dragonslayer (80 spell power, 10% crit).'), table.concat(ch.notes, ' | '))
  for _, x in ipairs(ch.otherAuras) do assert(x ~= RC.name, 'not among the unknown buffs') end
  near(IT.read({ RC, INNER }, 'none', up), 'both spells once'); near(IT.read({ { name = RC.name } }, 'none', up), 'by name')
  ch = IT.read({ RC }, nil); near(ch, 'in a raid: nothing of it is on the sheet'); assert(ch.state.world == nil and IT.note(ch, 'do nothing in a raid, so nothing was taken off: Rallying Cry'), 'said so')
  near(IT.read({ RC, INNER }, nil, up), 'in a raid with its hidden aura')
  near(IT.read({ { name = 'x', spellId = 355363 } }, nil, { crit = 10 }), 'the other Rallying Cry: crit only')
  near(IT.read({ { name = 'Spirit of Zandalar', spellId = 24425 } }, nil, { mult = { [3] = 1.15, [4] = 1.15, [5] = 1.15 }, crit = 420 * 0.15 * cpi }), 'Zandalar, in a raid too')
  -- the stats are read with Blessing of Kings on you (the mock's buffs): Songflower's 15 are 16.5 on the sheet
  local k = 1.1; local add = 15 * k
  near(IT.read({ { name = 'Songflower Serenade', spellId = 15366 } }, 'none', { add = { [3] = add, [4] = add, [5] = add }, crit = 5 + add * cpi }), 'Songflower with Blessing of Kings')
  local z = 1.15; local int = (420 + add) * z
  ch = IT.read({ RC, { name = "Fengus' Ferocity", spellId = 22817 }, { name = 'Songflower Serenade', spellId = 15366 }, { name = "Slip'kik's Savvy", spellId = 22820 }, { name = "Mol'dar's Moxie", spellId = 22818 },
    { name = 'Spirit of Zandalar', spellId = 24425 }, { name = "Sayge's Dark Fortune of Damage", spellId = 23768 } }, 'none',
    { sp = 195, mult = { [3] = z * z, [4] = z, [5] = z }, add = { [3] = add * z * z, [4] = add * z, [5] = add * z }, crit = 18 + (int - 420) * cpi })
  near(ch, 'seven at once'); assert(IT.note(ch, "Sayge's Dark Fortune of Damage is on you: its 10% damage is in none of your numbers"), table.concat(ch.notes, ' | '))
  -- kept over a reload, and nothing the sim adds
  local cfg = W.characterConfig(); assert(not cfg.consumables.worldBuff.on and math.abs(cfg.gear.sp - g0.sp) < 0.002, 'not added'); near({ gear = W.gearFromSheet(ch.sheet, W.copy(ch.state), ch.worn) }, 'from the saved numbers')
  W.doReadCharacter()`);
step('raid buffs are known by the ids of their group versions; a buff whose name the game hides is said', `local W, keep = WLX, MOCK.auras
  local ids = { arcaneIntellect = { 23028 }, markOfTheWild = { 21849, 21850 }, fortitude = { 21562, 21564 }, divineSpirit = { 27681 }, blessingOfKings = { 25898 }, blessingOfWisdom = { 25894, 25918 }, manaSpring = { 10497, 10494 }, moonkinAura = { 24907, 24932 } }
  for key, list in pairs(ids) do for _, id in ipairs(list) do
    MOCK.auras = {}; local ch = IT.read({ { name = 'Autre langue', spellId = id } }); assert(ch.buffsOnYou[key], key .. ' by ' .. id); assert(#ch.otherAuras == 0 and not IT.note(ch, 'could not be read'), 'known')
  end end
  MOCK.spellNames[23028] = 'Illumination des arcanes'; MOCK.auras = {}; assert(IT.read({ { name = 'Illumination des arcanes' } }).buffsOnYou.arcaneIntellect, 'by its name in the game\\'s language'); MOCK.spellNames[23028] = nil
  MOCK.auras = {}
  assert(IT.note(IT.read({ { name = MOCK.secret(), spellId = MOCK.secret() } }), 'Some of the buffs on you could not be read'), 'a hidden buff')
  assert(IT.note(IT.read({ { name = MOCK.secret(), spellId = 999 } }), 'Some of the buffs on you could not be read'), 'a hidden name the sim does not know')
  local ch = IT.read({ { name = MOCK.secret(), spellId = 23028 } }); assert(ch.buffsOnYou.arcaneIntellect and not IT.note(ch, 'could not be read'), 'a hidden name, but a known id')
  MOCK.auras = keep; assert(not IT.note(IT.read({}), 'could not be read'), 'nothing hidden')`);
step('an item the game has not loaded yet: waited for, never simmed without its stats, on the panel and on the character sheet', `local W, keep = WLX, WLX.copy(MOCK.equipped)
  IT.item(1210, 'Late Ring', 'INVTYPE_FINGER', { ITEM_MOD_SPELL_POWER_SHORT = 40 })
  local info, asked, loaded = C_Item.GetItemInfo, 0, false
  local function late(x) return not loaded and tostring(x):find('1210', 1, true) ~= nil end
  C_Item.IsItemDataCachedByID = function(id) return not late(id) end
  C_Item.RequestLoadItemDataByID = function(id) assert(id == 1210, 'only the missing one'); asked = asked + 1 end
  C_Item.GetItemInfo = function(x) if late(x) then return nil end; return info(x) end
  IT.open(1210); MOCK.click('Sim this item'); assert(not W.jobRunning() and asked >= 1 and IT.plain() == 'The game is still loading this item...', IT.plain())
  loaded = true; for i = 1, 40 do if W.jobRunning() then break end; MOCK.frame() end; assert(W.jobRunning(), 'it starts by itself'); IT.finish(); assert(IT.plain():find('40 spell power', 1, true) or IT.plain():find('+28 spell power', 1, true), IT.plain())
  -- it never comes: said, and nothing kept
  loaded = false; IT.close(); IT.item(1210, 'Later Ring', 'INVTYPE_FINGER', { ITEM_MOD_SPELL_POWER_SHORT = 40 }); IT.open(1210); MOCK.click('Sim this item'); for i = 1, 400 do MOCK.frame() end
  assert(not W.jobRunning() and IT.plain():find('has not loaded this item yet', 1, true), IT.plain())
  -- the character sheet: no number until it is there, then the right one
  IT.close(); MOCK.equipped[11] = 1210; PaperDollFrame.shown = true; ${bg}
  assert(MOCK.sheetText(11) == '..' and tonumber(MOCK.sheetText(16)) and not W.sheetState().worth[11], 'not loaded: ' .. tostring(MOCK.sheetText(11)))
  loaded = true; ${bg}; assert((tonumber(MOCK.sheetText(11)) or 0) > 5, 'loaded: ' .. tostring(MOCK.sheetText(11)))
  PaperDollFrame.shown = false; C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID, C_Item.GetItemInfo = nil, nil, info; MOCK.equipped = keep; W.doReadCharacter()`);
step('an item\'s answer is shown only while your gear and settings are those it was simmed with', `local W, keep = WLX, WLX.copy(MOCK.equipped)
  local t = IT.sim(1001); assert(t:find(' DPS', 1, true), t); IT.close(); IT.open(1001); assert(IT.plain() == t, 'opened again: ' .. IT.plain())
  local dur = W.cfg.fight.duration
  W.cfg.fight.duration = dur + 60; W.saveSettings(); for i = 1, 16 do MOCK.frame() end; assert(IT.plain():find('have changed since this item was simmed', 1, true), 'another fight length: ' .. IT.plain())
  W.cfg.fight.duration = dur; W.saveSettings()
  t = IT.sim(1001); IT.close(); MOCK.equipped[12] = 1001; IT.open(1001); assert(IT.plain():find('have changed since this item was simmed', 1, true), 'another ring worn: ' .. IT.plain())
  IT.close(); MOCK.equipped = keep; W.doReadCharacter()`);
step('an item clicked while a sim runs waits its turn: the newest one, its text goes, Stop forgets it', `local W = WLX
  local early = W.db.options.stopEarly; W.db.options.fights, W.db.options.stopEarly = 600, false; MOCK.click('+10 SP'); assert(W.jobRunning(), 'a sim runs')
  IT.open(1001); MOCK.click('Sim this item'); assert(IT.plain() == 'Its turn comes after the sim that is running.', IT.plain())
  IT.close(); IT.open(1004); MOCK.click('Sim this item'); assert(IT.plain() == 'Its turn comes after the sim that is running.', IT.plain())
  local starts, simItem = {}, W.simItem; W.simItem = function(l, w) local ok, a, b = simItem(l, w); if ok then starts[#starts + 1] = l end; return ok, a, b end
  IT.finish(); assert(W.lastResult.kind == 'whatif', 'the running one ends first'); for i = 1, 40 do if #starts > 0 then break end; MOCK.frame() end; assert(#starts == 1, 'its turn'); IT.finish(); for i = 1, 40 do MOCK.frame() end
  assert(#starts == 1 and starts[1] == MOCK.link(1004) and not W.jobRunning(), 'only the newest: ' .. #starts); assert(IT.plain():find('Instead of', 1, true), IT.plain())
  -- /wsim stop: the running one and the waiting one
  W.db.options.fights = W.db.options.fights + 1; MOCK.click('+10 SP'); assert(W.jobRunning(), 'a sim runs again'); IT.close(); IT.open(1001); MOCK.click('Sim this item'); SlashCmdList.WARLOCKSIM('stop'); for i = 1, 40 do MOCK.frame() end
  assert(not W.jobRunning() and #starts == 1 and IT.plain() == 'Stopped.', 'nothing starts after Stop: ' .. #starts .. ' ' .. IT.plain())
  -- its link window closed: it is not simmed for nobody
  W.db.options.fights = W.db.options.fights + 1; MOCK.click('+10 SP'); assert(W.jobRunning(), 'a sim runs again'); MOCK.click('Sim this item'); IT.close(); IT.finish(); for i = 1, 40 do MOCK.frame() end; assert(#starts == 1 and not W.jobRunning(), 'closed: it does not start')
  W.simItem = simItem; W.db.options.fights, W.db.options.stopEarly = 10, early; W.doReadCharacter()`);
// The History page, against made-up kills (the real ones come from History.lua, which has its own check).
lua('HT = {}; local real = WLX.history; HT.real = real; HT.page = WLX.db.options.page\n' + `
  local function find(kind, text, parent) for _, f in ipairs(MOCK.frames) do if f.__kind == kind and f.text == text and (not parent or f.parent == parent) then return f end end; error('no ' .. kind .. ' "' .. text .. '"') end
  HT.back = find('Button', '< All bosses'); HT.p = HT.back.parent; HT.find = find
  function HT.plain(t) return (tostring(t):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')) end
  -- is it (and everything it is in) shown?
  function HT.on(f) while f do if f.shown == false then return false end; f = f.parent end; return true end
  function HT.see(pattern) for _, f in ipairs(MOCK.frames) do if f.__kind == 'FontString' and HT.on(f) and HT.plain(f.text):find(pattern) then
    local q = f; while q do if q == HT.p then return f end; q = q.parent end end end end
  function HT.row(i) local r = HT.p.rows[i]; local t = {}; for c = 1, #r.cells do t[c] = HT.plain(r.cells[c].text) end; return t, r end
  function HT.stub(list, view, pending, start)
    WLX.history = { list = function() return list end, view = view or function() end, pending = function() return pending or 0 end, start = start or function() return false, 'no start' end }
    return WLX.history
  end
  -- nothing over another, nothing outside: the texts of each row, the rows under each other, all inside the page
  function HT.rowOk(r, w, what)
    local last = 0
    local cells = {}; for _, c in ipairs(r.cells) do if c.shown then cells[#cells + 1] = c end end
    table.sort(cells, function(a, b) return a.points[1][4] < b.points[1][4] end)
    for _, c in ipairs(cells) do
      local x = c.points[1][4]; assert(#c.points == 1 and x >= last, what .. ': "' .. c.text .. '" over another, from ' .. x .. ' (' .. last .. ')')
      last = x + c.width; assert(c.width > 8 and last <= w, what .. ': "' .. c.text .. '" ends at ' .. last .. ' of ' .. w)
    end
    if r.back.shown and r.back.wSet then assert(r.back.width <= w, what .. ': bar') end
  end
  function HT.geometry(ww, wh)
    local f = WarlockSimFrame; f.scripts.OnSizeChanged(f, ww, wh)
    local p, w, h = HT.p, ww - 118 - 4 * 12 + 4, wh - 34 - 50 - 8
    assert(p.pw - 8 == w and p.ph == h, 'page size ' .. p.pw .. ' ' .. w)
    if p.list.shown then
      HT.rowOk(p.listHead, w, 'list head'); local bottom = 28
      for i, r in ipairs(p.rows) do if r.shown then HT.rowOk(r, w, 'row ' .. i); local y = 28 - r.points[1][5]; assert(y >= bottom, 'rows'); bottom = y + r.height end end
      assert(bottom <= h, 'the list ends at ' .. bottom .. ' of ' .. h)
    end
    if p.scroll.shown then
      local inner, blocks = w - 24, {}
      assert(p.child.width <= inner, 'wider than the scroll frame: ' .. p.child.width)
      for _, l in ipairs(p.lines) do assert(l.points[1][4] + l.width <= inner, 'headline') end
      assert(p.lines[1].points[1][4] >= p.big.width, 'the headline over the big number')
      blocks[1] = { 0, p.top.height }
      for _, pool in ipairs({ p.rowPool, p.headPool, p.parPool }) do for _, r in ipairs(pool) do if r.shown then
        blocks[#blocks + 1] = { -r.points[1][5], r.h or r.height }
        if r.cells then HT.rowOk(r, p.child.width, 'detail'); assert(r.width <= p.child.width) else assert(r.points[1][4] + r.width <= p.child.width, 'a sentence too wide') end
      end end end
      table.sort(blocks, function(a, b) return a[1] < b[1] end)
      for i = 2, #blocks do assert(blocks[i][1] >= blocks[i - 1][1] + blocks[i - 1][2], 'one over another at ' .. blocks[i][1]) end
      local e = blocks[#blocks]; assert(e[1] + e[2] <= p.child.height, 'below the end of the page'); return p.child.height
    end
  end
  HT.sizes = function() HT.geometry(620, 470); HT.geometry(1200, 1000); return HT.geometry(620, 470) end
  -- ten kills: every colour, no meter numbers, not simmed, next to nothing known
  local t = time()
  HT.kills = {
    { name = 'Ragnaros', zone = 'Molten Core', at = t, seconds = 161.4, dps = 612.3, simDps = 728.1, pct = 84.1 },
    { name = 'Majordomo Executus the Very Long Named', zone = 'Molten Core', at = t - 86400 * 2, seconds = 59.6, dps = 700, simDps = 735, pct = 95.2 },
    { name = 'Golemagg', zone = 'Molten Core', at = t - 86400 * 3, seconds = 3601, dps = 640, simDps = 749, pct = 85.4 },
    { name = 'Shazzrah', at = t - 86400 * 4, seconds = 80, simDps = 702 },
    { name = 'Geddon', at = t - 86400 * 5, seconds = 80, dps = 577 },
    { name = 'Garr', at = t - 86400 * 6, seconds = 80 },
    {}, { name = 'Magmadar', dps = 1234.5, simDps = 1111, pct = 111.1 }, { name = 'Lucifron', pct = 94.6, dps = 1, simDps = 1 }, { name = 'Last', at = 'x', seconds = 'y', dps = 'z' } }
  HT.detail = { title = 'Ragnaros', sub = 'Molten Core, 29 Nov 20:14, 2:41', dps = 612.3, simDps = 728.1, simErr = 4.2, pct = 84.1, better = 6, build = 'Wrack DS',
    costs = { { what = 'Time not casting', detail = '12.4 s of the fight you cast nothing while you could have; the sim: 1.0 s on average', dps = 31.5 }, { what = 'Corruption not up', detail = 'up 81%; the sim: 97%', dps = 14.2 },
      { what = 'Too many Life Taps by a very long sentence', dps = 3.14 }, { what = 'No number' }, {} },
    costNote = 'The rest is luck and the order of your casts.',
    facts = { { label = 'Not casting', you = '12.4 s (8%)', sim = '1.0 s', behind = true }, { label = 'Life Taps', you = '4', sim = '3.2' }, { label = 'Only a label' }, {} },
    spells = { { key = 'shadowBolt', name = 'Shadow Bolt', spellId = 11661, casts = 34, simCasts = 38.2, dmg = 41200, simDmg = 47000, diff = -5800, behind = true },
      { key = 'corruption', name = 'Corruption of a very long name indeed, rank seven', casts = 8, simCasts = 9, dmg = 9120, simDmg = 9999, diff = 879 }, { key = 'soulFire' }, {} },
    notes = { 'Your gear was read two minutes before the pull; a change since then does not count in the sim of this fight, and that is a sentence over more than one line.' } }
`);
step('History: empty, and with nothing behind it', `local f = WarlockSimFrame; if not f:IsShown() then WLX.toggleWindow() end
  for _, h in ipairs({ 'none', 'empty', 'nils', 'errors', 'ten' }) do
    if h == 'none' then WLX.history = nil elseif h == 'empty' then HT.stub({}) elseif h == 'nils' then WLX.history = { list = function() end, view = function() end, pending = function() end, start = function() end }
    elseif h == 'errors' then local function bad() error('broken') end; WLX.history = { list = bad, view = bad, pending = bad, start = bad } end
    if h ~= 'ten' then
      WLX.selectPage('history'); HT.sizes(); assert(HT.see('^No boss kills yet') and HT.see('Wipes are not counted') and HT.see('damage meter'), h .. ': no sentence')
      assert(not HT.p.list.shown and not HT.p.scroll.shown and not HT.p.sim.shown and not HT.p.back.shown and not WLX.jobRunning(), h .. ': more than the sentence')
    end
  end
  WLX.lastError = nil; WLX.history = HT.real; WLX.selectPage('dps'); WLX.selectPage('history'); WLX.refresh()`);
step('History: ten kills (colours, no meter numbers, not simmed), small and big window', `HT.stub(HT.kills); WLX.selectPage('history')
  HT.sizes(); assert(HT.p.list.shown and not HT.p.empty.shown and not HT.p.scroll.shown)
  local a, r1 = HT.row(1); assert(a[1] == '84%' and a[2] == 'Ragnaros' and a[3]:find('^today %d%d:%d%d$') and a[4] == '2:41' and a[5] == '612' and a[6] == '728', table.concat(a, ' | '))
  local function raw(i) return HT.p.rows[i].cells[1].text end
  assert(raw(1):find('ff8040') and raw(2):find('40d040') and raw(3):find('ffd100') and raw(8):find('40d040') and raw(9):find('40d040'), 'colours')
  assert(HT.row(3)[4] == '60:01' and HT.row(2)[4] == '1:00', 'length')
  local s = HT.row(4); assert(s[1] == '-' and s[5] == '-' and s[6] == '702', 'no meter numbers: ' .. table.concat(s, ' | '))
  local g = HT.row(5); assert(g[1] == '-' and g[5] == '577' and g[6] == '-', 'no sim, none waiting')
  assert(HT.row(7)[2] == 'Unknown boss' and HT.row(10)[4] == '-', 'nothing known')
  HT.stub(HT.kills, nil, 2); WLX.refresh(); g = HT.row(5); assert(g[1] == '...' and g[6] == '...' and HT.row(4)[1] == '-', 'waiting for the sim: ' .. table.concat(g, ' | '))
  assert(HT.see('^2 kills not simmed yet') and HT.p.sim.shown, 'the Sim button')
  for i = 1, 10 do local r = HT.p.rows[i]; r.scripts.OnEnter(r); r.scripts.OnLeave(r) end
  r1.scripts.OnEnter(r1); assert(GameTooltip.text:find('Molten Core', 1, true)); HT.p.rows[2].scripts.OnEnter(HT.p.rows[2]); assert(GameTooltip.text:find('Majordomo Executus the Very Long Named', 1, true), 'the long name in the tooltip')
  HT.stub({ HT.kills[1] }); WLX.refresh(); assert(HT.p.rows[1].shown and not HT.p.rows[2].shown, 'one kill')`);
step('History: a kill and back, everything in its order', `HT.stub(HT.kills, function(e) return HT.detail end); WLX.selectPage('history'); local p = HT.p
  p.rows[1].scripts.OnClick(p.rows[1]); assert(p.scroll.shown and p.back.shown and not p.list.shown and not p.about.shown and p.title.text == 'Ragnaros')
  local h = HT.sizes()
  assert(HT.plain(p.big.text) == '84%' and p.big.text:find('ff8040'), p.big.text); assert(HT.plain(p.lines[1].text) == 'of the sim:  you 612.3 DPS,  the sim 728.1 +- 4.2', p.lines[1].text)
  assert(p.lines[2].text == HT.detail.sub and p.lines[3].text == "Better than 6% of the sim's fights. The sim played Wrack DS", p.lines[3].text)
  local function y(pattern) local f = HT.see(pattern); assert(f, 'missing ' .. pattern); while f.parent ~= p.child do f = f.parent end; return -f.points[1][5] end
  local order = { y('^What it cost you$'), y('^Time not casting$'), y('^Corruption not up$'), y('^The rest is luck'), y('^How you played$'), y('^Not casting$'), y('^Spells$'), y('^Shadow Bolt$'), y('^Your gear was read') }
  for i = 2, #order do assert(order[i] > order[i - 1], 'order ' .. i) end
  assert(HT.see('^%-32 DPS$') and HT.see('^%-3.1 DPS$') and HT.see('^34 / 38.2$') and HT.see('^41.2k$') and HT.see('^%-5800$') and HT.see('^%+879$') and HT.see('^9120$'), 'numbers')
  local first = p.rowPool[1]; first.scripts.OnEnter(first); assert(GameTooltip.text:find('12.4 s of the fight you cast nothing', 1, true) and first.cells[3].text:find('ff6060') and first.back.shown, 'the biggest first')
  for _, r in ipairs(p.rowPool) do r.scripts.OnEnter(r); r.scripts.OnLeave(r) end; p.top.scripts.OnEnter(p.top); assert(GameTooltip.text:find('Ragnaros', 1, true))
  HT.back.scripts.OnClick(HT.back); assert(p.list.shown and p.about.shown and not p.scroll.shown and not p.back.shown, 'back')
  p.rows[4].scripts.OnClick(p.rows[4]); WLX.selectPage('raid'); WLX.selectPage('history'); assert(p.list.shown, 'opened again: the list')
  -- the opened kill drops out of the ten, or comes back as another table
  p.rows[2].scripts.OnClick(p.rows[2]); local k2 = {}; for k, v in pairs(HT.kills[2]) do k2[k] = v end; HT.stub({ HT.kills[1], k2 }, function(e) assert(e == k2); return HT.detail end); WLX.refresh(); assert(p.scroll.shown, 'found again')
  HT.stub({ HT.kills[1] }, function() return HT.detail end); WLX.refresh(); assert(p.list.shown and not p.scroll.shown, 'gone: the list')
  return 'the longest kill is ' .. h .. ' high'`);
step('History: a kill with parts missing (each field in turn, no meter, no sim, no costs)', `local p, n = HT.p, 0
  local function try(v, pending, start) HT.stub(HT.kills, function() return v end, pending, start); p.open(HT.kills[1]); HT.sizes(); n = n + 1 end
  local keys = {}; for k in pairs(HT.detail) do keys[#keys + 1] = k end
  for _, k in ipairs(keys) do local v = {}; for a, b in pairs(HT.detail) do if a ~= k then v[a] = b end end; try(v); for _, r in ipairs(p.rowPool) do r.scripts.OnEnter(r) end; p.top.scripts.OnEnter(p.top) end
  for _, list in ipairs({ 'costs', 'facts', 'spells' }) do for _, e in ipairs(HT.detail[list]) do for k in pairs(e) do
    local v, e2 = {}, {}; for a, b in pairs(HT.detail) do v[a] = b end; for a, b in pairs(e) do if a ~= k then e2[a] = b end end; v[list] = { e2 }; try(v) end end end
  try({}); try(nil); assert(HT.see('could not be worked out')); WLX.refresh()
  try({ dps = 600, simDps = 650, pct = 92.3, costs = {} }); assert(HT.see('^Nothing stands out'), 'no mistakes'); assert(p.big.text:find('ffd100'))
  try({ simDps = 650, costs = { { what = 'Time not casting', dps = 5 } } }); assert(HT.plain(p.big.text) == '?' and HT.see('damage meter gave no numbers') and HT.see('^Time not casting$') and HT.see('no DPS of yours,  the sim 650'), 'no meter')
  try({ simDps = 650, costs = {}, notes = { 'The damage meter had nothing.' } }); assert(not HT.see('gave no numbers'), 'said twice')
  try({ dps = 600, facts = HT.detail.facts, spells = { { name = 'Shadow Bolt', casts = 30, dmg = 12000 } } }, 1); assert(HT.plain(p.big.text) == '600' and HT.see('^Not simmed yet: press Sim') and p.sim.shown and HT.see('^Not casting$') and HT.see('^12.0k$'), 'not simmed yet')
  try({ dps = 600, simDps = 650, pct = 92.3, costs = {}, costNote = 'Nothing stands out. What is left is luck.', notes = { 'What is left is luck.', 'Another note. Nothing stands out.' } })
  do local n1, all = 0, {}; for _, t in ipairs(p.parPool) do if t.shown then n1 = n1 + 1; all[n1] = HT.plain(t.text) end end
    assert(table.concat(all, '|') == 'Nothing stands out.|What is left is luck.|Another note.', 'a sentence twice: ' .. table.concat(all, '|')) end
  -- a cost note without costs stands alone: never with "no sim" / "not simmed yet" / the meter, simmed or not, while another kill waits or not
  for _, v in ipairs({ { dps = 600 }, { simDps = 650 }, { dps = 600, simDps = 650 }, {} }) do for wait = 0, 1 do
    v.costNote = 'Too short a fight to judge.'; v.notes = { 'Too short a fight to judge.' }; try(v, wait)
    local n1 = 0; for _, t in ipairs(p.parPool) do if t.shown then n1 = n1 + 1; assert(HT.plain(t.text) == v.costNote and t.text:find('aaaaaa'), t.text) end end; assert(n1 == 1, 'sentences: ' .. n1)
  end end
  -- a loose meter: numbers, but no percentage and no differences
  try({ dps = 612, simDps = 728, costNote = 'Not judged.', spells = { { name = 'Shadow Bolt', casts = 30, simCasts = 31, dmg = 12000, simDmg = 13000 } } })
  assert(HT.plain(p.big.text) == '?' and HT.plain(p.lines[1].text) == 'you 612.0 DPS,  the sim 728.0', p.lines[1].text); do local r; for _, x in ipairs(p.rowPool) do if x.shown then r = x end end; assert(HT.plain(r.cells[5].text) == '-', 'a difference') end
  try({ dps = 612, simDps = 728 }, 1); assert(HT.see('^There are no numbers of this fight') and not HT.see('[Nn]ot simmed yet'), 'simmed, not judged')
  try({ dps = 600 }, 0); assert(HT.see('^There is no sim of this fight') and not p.sim.shown, 'never simmed')
  MOCK.combat = true; try({ dps = 600 }, 1); assert(HT.see('waits until you are out of combat') and p.sim.enabled == false, 'in combat'); MOCK.combat = false; WLX.refresh(); assert(p.sim.enabled)
  HT.stub(HT.kills); WLX.selectPage('history'); return n .. ' variants'`);
step('History: a kill whose character is read once more; a kill that will never be simmed beside one that waits', `local p, starts = HT.p, 0
  local kills = { { name = 'Wait', at = 3, seconds = 60, dps = 500, waiting = true }, { name = 'Never', at = 2, seconds = 60, dps = 400 }, { name = 'Next', at = 1, seconds = 60 } }
  local h = HT.stub(kills, function(e) return { title = e.name, dps = e.dps, simDps = e.simDps, costNote = e.name == 'Never' and 'It could not be simmed.' or nil } end, 0)
  h.start = function() starts = starts + 1; return WLX.startJob('Kills', 1, function(j) j.result.kind = 'history'; h.pending = function() return 0 end; coroutine.yield() end) end
  WLX.selectPage('history'); assert(starts == 0 and not p.sim.shown and HT.row(1)[1] == '...' and HT.row(1)[6] == '...' and HT.row(2)[1] == '-' and HT.row(3)[1] == '-', 'waiting only')
  local r = p.rows[1]; r.scripts.OnEnter(r); assert(GameTooltip.text:find('read once more half a minute', 1, true), 'the tooltip'); p.open(kills[1]); HT.sizes(); assert(HT.see('^Not simmed yet: your character is read once more') and not p.sim.shown, 'the detail'); HT.back.scripts.OnClick(HT.back)
  local real = h.start; h.start = function() starts = starts + 1; return false, 'Not now.' end
  h.pending = function() return 1 end; h.onChange(); assert(starts == 1 and HT.row(1)[1] == '...' and HT.row(2)[1] == '-' and HT.row(3)[1] == '...', 'another kill waits: ' .. HT.row(2)[1]); p.open(kills[2]); assert(HT.see('^It could not be simmed') and not HT.see('[Nn]ot simmed'), 'never'); HT.back.scripts.OnClick(HT.back)
  -- it is ready: in combat it stays, then the page starts the sim; not with the window closed
  kills[1].waiting = nil; h.start = real; starts = 0
  MOCK.combat = true; h.onChange(); assert(starts == 0); MOCK.combat = false; h.onChange(); assert(starts == 1 and WLX.jobRunning(), 'ready: not started'); while WLX.jobRunning() do MOCK.frame() end
  -- closed: nothing of the page runs, whatever happens
  local asked = 0; for _, k in ipairs({ 'list', 'view', 'pending', 'start' }) do local f = h[k]; h[k] = function(...) asked = asked + 1; return f(...) end end
  WLX.toggleWindow(); h.pending = function() asked = asked + 1; return 2 end; asked = 0
  for i = 1, 50 do MOCK.frame() end; MOCK.fire('PLAYER_REGEN_DISABLED'); MOCK.fire('PLAYER_REGEN_ENABLED'); h.onChange(); WLX.refresh(); assert(asked == 0 and starts == 1 and not WLX.jobRunning(), 'asked with the window closed: ' .. asked)
  local up = 0; for _, f in ipairs(MOCK.frames) do if f.scripts.OnUpdate then local q = f; while q do if q == p then up = up + 1 end; q = q.parent end end end; assert(up == 0, 'a timer on the page')
  HT.stub(HT.kills); WLX.toggleWindow(); WLX.selectPage('dps')`);
step('History: the sim of the kills (opens, Stop, closed and opened again, combat, other sims)', `local p, f, starts, pend = HT.p, WarlockSimFrame, 0, 2
  local kills = { { name = 'A', at = 1, seconds = 60, dps = 500 }, { name = 'B', at = 2, seconds = 60, dps = 500 } }
  local h = HT.stub(kills, function(e) return { title = e.name, dps = e.dps, simDps = e.simDps, pct = e.pct, costs = e.simDps and {} or nil } end)
  h.pending = function() local n = 0; for _, e in ipairs(kills) do if not e.simDps then n = n + 1 end end; return n end
  local broken
  h.start = function()
    starts = starts + 1
    return WLX.startJob('Your kills', 10, function(j)
      for _, e in ipairs(kills) do if not e.simDps and not broken then for i = 1, 5 do j.done = j.done + 1; coroutine.yield() end; e.simDps, e.pct = 625, 80; h.onChange() end end
      for i = 1, 3 do coroutine.yield() end
      j.result.kind = 'history'
    end)
  end
  local function pump() local n = 0; while WLX.jobRunning() do MOCK.frame(); n = n + 1; assert(n < 1000) end end
  WLX.selectPage('dps'); local head = MOCK.findLike('FontString', ' DPS  |cffaaaaaa'); local before, last = head and head.text, WLX.lastResult
  for i = 1, 5 do MOCK.frame() end; assert(starts == 0 and not WLX.jobRunning(), 'simmed with the page closed')
  -- in combat nothing starts; it starts when the fight is over
  MOCK.combat = true; WLX.selectPage('history'); p.sim.scripts.OnClick(p.sim); assert(starts == 0 and not WLX.jobRunning() and HT.see('waits until you are out of combat'), 'started in combat')
  WLX.selectPage('dps'); MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED'); assert(starts == 0, 'started on another page')
  MOCK.combat = true; WLX.selectPage('history'); MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED'); assert(starts == 1 and WLX.jobRunning(), 'not started after the fight')
  assert(HT.see('^Simming your kills') and not p.sim.shown and HT.row(1)[1] == '...', 'while it runs')
  p.rows[1].scripts.OnClick(p.rows[1]); assert(HT.see('^Simming%.%.%.$') and HT.plain(p.big.text) == '500', 'the kill while it runs')
  -- Stop: not again by itself, also not by a new kill; the Sim button does
  MOCK.frame(); MOCK.click('Stop'); assert(not WLX.jobRunning() and p.sim.shown and HT.see('press Sim'), 'after Stop')
  h.onChange(); WLX.refresh(); MOCK.fire('PLAYER_REGEN_ENABLED'); assert(starts == 1, 'started again after Stop')
  p.sim.scripts.OnClick(p.sim); assert(starts == 2 and WLX.jobRunning(), 'the Sim button'); MOCK.click('Stop'); assert(starts == 2)
  -- closed and opened again
  WLX.toggleWindow(); assert(not f:IsShown()); h.onChange(); assert(starts == 2 and not WLX.jobRunning(), 'started with the window closed')
  WLX.toggleWindow(); assert(starts == 3 and WLX.jobRunning() and p.list.shown, 'opened again'); pump()
  assert(starts == 3 and HT.row(1)[1] == '80%' and HT.row(2)[6] == '625' and not p.sim.shown and HT.see('^Your last boss kills'), 'the result')
  assert(WLX.lastResult == last and (not head or head.text == before), 'another page was touched'); assert(MOCK.findLike('FontString', 'Your kills are simmed: 10 fights'), 'the line at the bottom')
  -- a new kill while the page is open; one that cannot be simmed does not go round and round
  table.insert(kills, 1, { name = 'C', at = 3, seconds = 60, dps = 450 }); h.onChange(); assert(starts == 4); pump(); assert(HT.row(1)[1] == '80%' and starts == 4)
  broken = true; table.insert(kills, 1, { name = 'D', at = 4, seconds = 60 }); h.onChange(); assert(starts == 5); pump(); for i = 1, 5 do MOCK.frame() end; assert(starts == 5 and not WLX.jobRunning() and p.sim.shown, 'round and round')
  broken = nil
  -- another sim is running: it waits for that one, then sims
  WLX.selectPage('dps'); WLX.startJob('Other', 3, function(j) for i = 1, 3 do coroutine.yield() end; j.result.kind = 'item' end); local keep = WLX.onItemResult; WLX.onItemResult = nil
  WLX.selectPage('history'); assert(starts == 5 and HT.see('another sim is running'), 'while another sim runs'); pump(); assert(starts == 6, 'after the other sim: ' .. starts); WLX.onItemResult = keep
  -- an error in it, a start that is refused, partial results
  table.insert(kills, 1, { name = 'E', at = 5, seconds = 60 }); h.start = function() return false, 'Your character was not read yet.' end; WLX.selectPage('history'); assert(HT.see('Your character was not read yet'), 'why it does not start')
  h.start = function() starts = starts + 1; return WLX.startJob('Your kills', 1, function() error('oops') end) end
  WLX.selectPage('history'); pump(); assert(starts == 7 and p.sim.shown and not WLX.jobRunning(), 'after an error'); WLX.lastError = nil
  WLX.onJobPartial({ kind = 'history' }); WLX.showResult({ kind = 'history' }); assert(WLX.lastResult == last)
  for _, k in ipairs({ 'dps', 'whatif', 'builds', 'items' }) do WLX.selectPage(k) end; assert(not head or head.text == before, 'My DPS was touched')
  WLX.history = HT.real; WLX.selectPage('dps'); WarlockSimFrame.scripts.OnSizeChanged(WarlockSimFrame, 660, 520); return starts .. ' sims started'`);
step('History: the sim of the kills waits in combat and while the page is not shown (it says so), gives way to a sim of yours, and goes on', `local p, f, starts = HT.p, WarlockSimFrame, 0
  local kills = { { name = 'A', at = 3, seconds = 60, dps = 500 }, { name = 'B', at = 2, seconds = 60, dps = 500 }, { name = 'C', at = 1, seconds = 60, dps = 500 } }
  local h = HT.stub(kills, function(e) return { title = e.name, dps = e.dps, simDps = e.simDps, pct = e.pct, costs = e.simDps and {} or nil } end)
  h.pending = function() local n = 0; for _, e in ipairs(kills) do if not e.simDps then n = n + 1 end end; return n end
  h.start = function(wait)
    starts = starts + 1; assert(type(wait) == 'function', 'the page gives no wait')
    return WLX.startJob('Your kills', 12, function(j)
      for _, e in ipairs(kills) do if not e.simDps then for i = 1, 4 do j.done = j.done + 1; coroutine.yield() end; e.simDps, e.pct = 625, 80; h.onChange() end end
      j.result.kind = 'history'
    end, false, wait)
  end
  local bar; for _, x in ipairs(MOCK.frames) do if x.__kind == 'StatusBar' and x.parent == f then bar = x end end; assert(bar, 'the bar at the bottom')
  local function done() return (WLX.jobProgress()) end
  local function pump() local n = 0; while WLX.jobRunning() do MOCK.frame(); n = n + 1; assert(n < 100) end end
  if not f:IsShown() then WLX.toggleWindow() end; WLX.cancelBackground()
  WLX.selectPage('history'); assert(starts == 1 and WLX.jobRunning(), 'not started'); for i = 1, 2 do MOCK.frame() end; assert(done() == 2)
  -- a fight: it waits; the page and the bar say so
  MOCK.combat = true; MOCK.fire('PLAYER_REGEN_DISABLED'); for i = 1, 20 do MOCK.frame() end
  assert(done() == 2 and WLX.jobPaused() and not WLX.jobRunning(), 'fed in combat: ' .. tostring(done()))
  assert(HT.see('simmed after the fight') and not p.sim.shown, 'the page in combat'); assert(bar.shown and MOCK.findLike('FontString', 'goes on after the fight'), 'the bar in combat')
  MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED'); MOCK.frame(); assert(done() == 3 and WLX.jobRunning() and HT.see('^Simming your kills'), 'not taken up after the fight')
  -- another page: it waits, no bar there; back on the page it goes on at once
  WLX.selectPage('dps'); for i = 1, 20 do MOCK.frame() end; assert(done() == 3 and WLX.jobPaused() and not bar.shown, 'fed on another page')
  WLX.selectPage('history'); MOCK.frame(); assert(done() == 4 and starts == 1, 'not taken up on the page')
  -- the window closed: it waits; opened again it goes on
  WLX.toggleWindow(); for i = 1, 20 do MOCK.frame() end; assert(done() == 4 and WLX.jobPaused(), 'fed with the window closed')
  WLX.toggleWindow(); MOCK.frame(); assert(done() == 5 and kills[1].simDps and not kills[2].simDps, 'opened again')
  -- a sim of yours while it waits: yours goes first; the kill simmed stays, the rest when the page is opened again
  WLX.selectPage('dps'); MOCK.frame(); local keep = WLX.onItemResult; WLX.onItemResult = nil
  assert(WLX.startJob('Mine', 3, function(j) for i = 1, 3 do j.done = i; coroutine.yield() end; j.result.kind = 'item' end), 'your sim did not take over')
  MOCK.frame(); assert(WLX.jobRunning() and select(3, WLX.jobProgress()) == 'Mine' and bar.shown, 'yours'); pump(); WLX.onItemResult = keep
  assert(starts == 1 and kills[1].simDps and not kills[2].simDps, 'started again on another page')
  WLX.selectPage('history'); assert(starts == 2 and WLX.jobRunning(), 'not taken up when the page is opened'); pump()
  assert(kills[2].simDps and kills[3].simDps and HT.row(1)[1] == '80%' and not WLX.jobPaused() and starts == 2, 'all simmed')
  WLX.history = HT.real; WLX.selectPage('dps')`);
step('History: a kill played through the real recorder, its real sim, and what the page shows of it (smallest and largest window)', `local p, HI = HT.p, WLX.history; assert(HI == HT.real, 'the real one')
  local store = WLX.charStore(true); local keep = { store.history, MOCK.meter, MOCK.mana }
  store.history = nil; MOCK.units = {}; MOCK.time = 100000; MOCK.mana = 3000; MOCK.meter = { sessions = {} }; WLX.doReadCharacter(); ${pump}; if not WarlockSimFrame:IsShown() then WLX.toggleWindow() end; WLX.selectPage('dps')
  local function wait(s) local to = MOCK.time + s; while MOCK.time < to - 1e-9 do MOCK.time = math.min(to, MOCK.time + 0.1); MOCK.frame() end end
  local guid = 0
  local function ev(e, ...) MOCK.fire('UNIT_SPELLCAST_' .. e, 'player', ...) end
  local function cast(k, len, stop) guid = guid + 1; local g, id = 'Cast-' .. guid, WLX.SPELLS[k].id; ev('SENT', 'Ragnaros', g, id)
    if len then ev('START', g, id); wait(stop or len); ev(stop and 'INTERRUPTED' or 'SUCCEEDED', g, id); ev('STOP', g, id) else ev('SUCCEEDED', g, id); wait(1.5) end end
  -- a kill with mistakes: Corruption once, a Life Tap, a cast stopped, 15 s of nothing; a wipe before it is not kept
  local function fight(kill) local t0 = MOCK.time; MOCK.combat = true; MOCK.fire('ENCOUNTER_START', 672, 'Ragnaros', 9, 40)
    cast('corruption'); cast('immolate', 1.5); for i = 1, 12 do cast('shadowBolt', 2.5) end; cast('lifeTap'); cast('shadowBolt', 2.5, 1.4); wait(15); for i = 1, 6 do cast('shadowBolt', 2.5) end
    MOCK.fire('ENCOUNTER_END', 672, 'Ragnaros', 9, 40, kill)
    table.insert(MOCK.meter.sessions, 1, { id = #MOCK.meter.sessions + 1, name = 'Ragnaros', sec = MOCK.time - t0, total = 41234, boss = 40000,
      spells = { { WLX.SPELLS.shadowBolt.id, 31000 }, { WLX.SPELLS.immolate.id, 4200 }, { WLX.SPELLS.corruption.id, 2034 }, { 11763, 4000, 'Zun' } } })
    MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED'); local T = MOCK.time - t0; wait(3); return T end
  fight(0); assert(#HI.list() == 0 and HI.pending() == 0, 'a wipe was kept')
  local T = fight(1); local e = HI.list()[1]; assert(#HI.list() == 1 and e.total == 41234 and not WLX.jobRunning(), tostring(HI.lastError)); wait(35); assert(HI.pending() == 1 and not e.waiting, 'not ready to be simmed'); assert(not WLX.jobRunning(), 'simmed by itself')
  assert(math.abs(e.seconds - T) < 0.01 and math.abs(e.dps - 41234 / T) < 0.05, 'the length and the DPS'); assert(HI.view(e).simDps == nil)
  -- opening the page sims it; My DPS keeps its result
  local last = WLX.lastResult
  WLX.selectPage('history'); assert(WLX.jobRunning() and HT.see('^Simming your kills'), 'the sim does not start'); ${pump}
  assert(e.simDps and e.pct and HI.pending() == 0 and WLX.lastResult == last and not p.sim.shown, 'simmed'); HT.sizes()
  local function f0(x, d) return string.format('%.' .. (d or 0) .. 'f', x) end
  local function big(x) if x == nil then return '-' end; return math.abs(x) >= 10000 and f0(x / 1000, 1) .. 'k' or f0(x) end
  local l = HT.row(1); assert(l[1] == f0(e.pct) .. '%' and l[2] == 'Ragnaros' and l[5] == f0(e.dps) and l[6] == f0(e.simDps), table.concat(l, ' | '))
  p.rows[1].scripts.OnClick(p.rows[1]); assert(p.scroll.shown and p.title.text == 'Ragnaros')
  -- every row on the screen, from the top down, against HI.view
  local v, heights = HI.view(e), {}; assert(#v.costs >= 2 and #v.facts >= 5 and #v.spells >= 4 and #v.notes >= 1, 'costs ' .. #v.costs .. ' facts ' .. #v.facts .. ' spells ' .. #v.spells)
  local function has(list, f, x) for _, r in ipairs(list) do if r[f] == x then return r end end; error('no ' .. x) end
  assert(has(v.costs, 'what', 'Time not casting') and has(v.costs, 'what', 'Casts you stopped') and has(v.facts, 'label', 'Life Taps').you == '1' and has(v.facts, 'label', 'Not casting').behind and has(v.facts, 'label', 'Mana left').you == '3,000')
  local sb = has(v.spells, 'key', 'shadowBolt'); assert(sb.casts == 18 and sb.dmg == 31000 and has(v.spells, 'key', 'corruption').casts == 1 and has(v.spells, 'key', 'pet:firebolt').dmg == 4000)
  assert(math.abs(v.pct - 100 * v.dps / v.simDps) < 1e-9 and v.pct == e.pct and v.simDps == e.simDps)
  local want = {}
  for _, c in ipairs(v.costs) do want[#want + 1] = { c.what, c.detail, f0(-c.dps, c.dps < 10 and 1 or 0) .. ' DPS' } end
  for _, x in ipairs(v.facts) do want[#want + 1] = { x.label, x.you, x.sim or '-', behind = x.behind, col = 2 } end
  for _, s in ipairs(v.spells) do
    local n, m = s.casts and f0(s.casts) or '-', s.simCasts and f0(s.simCasts, s.simCasts == math.floor(s.simCasts) and 0 or 1) or '-'
    want[#want + 1] = { s.name, (n == '-' and m == '-') and '-' or n .. ' / ' .. m, big(s.dmg), big(s.simDmg), s.diff and (s.diff > 0 and '+' or '') .. big(s.diff) or '-', behind = s.behind, col = 1 }
  end
  for _, size in ipairs({ { 620, 470 }, { 1200, 1000 } }) do
    heights[#heights + 1] = HT.geometry(size[1], size[2]); assert(p.scroll.shown and HT.on(p.child))
    assert(HT.plain(p.big.text) == f0(v.pct) .. '%' and HT.plain(p.lines[1].text) == 'of the sim with your Raid setup:  you ' .. f0(v.dps) .. ',  the sim ' .. f0(v.simDps) and p.lines[2].text == v.sub, p.lines[1].text)
    -- the second number: the same sim with only the buffs that were on you, right under the first
    assert(v.secondPct and HT.plain(p.lines[4].text) == f0(v.secondPct) .. '% with only the buffs you really had:  the sim ' .. f0(v.secondDps) and p.lines[4].points[1][5] > p.lines[2].points[1][5] and p.lines[4].points[1][5] < p.lines[1].points[1][5], tostring(p.lines[4].text))
    p.top.scripts.OnEnter(p.top); assert(GameTooltip.text:find(v.secondSays[1], 1, true) and #p.lines[1].text * 6 < p.lines[1].width + 60, 'the tooltip, or too long a line')
    assert(p.lines[3].text == 'Better than ' .. f0(v.better) .. "% of the sim's fights. The sim played " .. v.build, p.lines[3].text)
    local rows = {}; for _, r in ipairs(p.rowPool) do if r.shown then rows[#rows + 1] = r end end
    table.sort(rows, function(a, b) return a.points[1][5] > b.points[1][5] end); assert(#rows == #want, #rows .. ' rows, ' .. #want .. ' in the view')
    for i, x in ipairs(want) do
      local got = {}; for c, t in ipairs(rows[i].cells) do if t.shown then got[#got + 1] = HT.plain(t.text) end end
      assert(table.concat(got, ' | ') == table.concat(x, ' | '), size[1] .. ', row ' .. i .. ': ' .. table.concat(got, ' | ') .. '  instead of  ' .. table.concat(x, ' | '))
      if x.col then assert((rows[i].cells[x.col].text:find('ff9040') ~= nil) == (x.behind == true), 'the colour of ' .. x[1]) end
      assert(HT.on(rows[i]), 'hidden: ' .. x[1])
    end
    local notes = { v.costNote }; for _, n in ipairs(v.notes) do notes[#notes + 1] = n end
    for _, n in ipairs(notes) do local seen; for _, t in ipairs(p.parPool) do if t.shown and HT.plain(t.text) == n then seen = true end end; assert(seen, 'a sentence is missing: ' .. n) end
  end
  HT.back.scripts.OnClick(HT.back); assert(p.list.shown)
  local said = string.format('%.0f%% of the sim (%.1f / %.1f DPS), %d costs, %d facts, %d spells; the detail is %.0f / %.0f high', v.pct, v.dps, v.simDps, #v.costs, #v.facts, #v.spells, heights[1], heights[2])
  -- at the next start the saved kill is shown as it was
  store.history = WLX.copy(store.history); WLX.selectPage('dps'); WLX.selectPage('history'); assert(not WLX.jobRunning() and HT.row(1)[1] == f0(v.pct) .. '%', 'after a reload')
  store.history, MOCK.meter, MOCK.mana = keep[1], keep[2], keep[3]; MOCK.time = nil; WLX.selectPage('dps'); WarlockSimFrame.scripts.OnSizeChanged(WarlockSimFrame, 660, 520); return said`);
step('the side menu fits at the smallest size', `local b = 0; local n = 0
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.parent == WarlockSimFrame and f.bg and f.width == 114 then n = n + 1; b = math.max(b, -f.points[1][5] + f.height) end end
  assert(n == 8 and b <= 470 - 50, n .. ' entries down to ' .. b); return n .. ' entries, down to ' .. b .. ' of 420'`);
step('/wsim test', 'SlashCmdList.WARLOCKSIM("test"); local t = WLX.db.selfTest; assert(t and t.ok, "self-test failed: " .. table.concat(t and t.lines or {}, " | ")); return t.fights .. " fights match"');
step('/wsim dump, read, help, close', 'WLX.char.raw = {}; SlashCmdList.WARLOCKSIM("dump"); assert(WLX.db.dump.character.raw.nodeCount == #WLX.TALENTS and #WLX.db.dump.character.raw.auras > 0, "the dump reads the character fresh"); local sa = WLX.db.dump.character.sacrificeAura; assert(sa and sa.name == "Burning Fel" and sa.id == 18791, "the sacrifice buff as the game named it"); SlashCmdList.WARLOCKSIM("read"); SlashCmdList.WARLOCKSIM("help"); SlashCmdList.WARLOCKSIM(""); assert(not WarlockSimFrame:IsShown()); MOCK.fire("PLAYER_LOGOUT"); assert(WLX.db.settings.v == 1)');
step('a second session starts from the saved settings', 'local saved = WarlockSimDB; MOCK.fire("ADDON_LOADED", "WarlockSim"); assert(WLX.db == saved and WLX.cfg.fight.duration == 180)');
// ---- saved characters, the choices per character, old results, Stop, dropdowns, the bottom line ----------------------------
host.run(`UT = {}
function UT.pump() ${pump} end
function UT.see(pattern) for _, f in ipairs(MOCK.frames) do if f.__kind == 'FontString' and f.text:find(pattern) and f:IsVisible() then return f end end end
function UT.reload() MOCK.fire('PLAYER_LOGOUT'); WarlockSimDB = WLX.copy(WarlockSimDB); WLX.char = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN') end
-- the closed dropdown whose tooltip has these words, and its list opened: { label = button }
function UT.drop(words) for _, f in ipairs(MOCK.frames) do
  if f.__kind == 'Button' and f.sync and type(f.text) == 'table' and not f.icon and f.scripts.OnEnter then f.scripts.OnEnter(f); if tostring(GameTooltip.text):find(words, 1, true) then return f end end end error('no dropdown: ' .. words) end
function UT.list(d) d.scripts.OnClick(d); local out = {}; for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.parent == WarlockSimMenu and f.shown then out[#out + 1] = f end end return out end
function UT.pick(d, label) for _, b in ipairs(UT.list(d)) do if b.text.text:find(label, 1, true) then b.scripts.OnClick(b); return b.text.text end end error('not in the list: ' .. label) end
function UT.open(page) if not WarlockSimFrame:IsShown() then WLX.toggleWindow() end; WLX.selectPage(page) end
function UT.kill(at, name, sim) return { v = 1, name = name or 'Boss ' .. at, at = at, seconds = 60, dps = 500, spells = {}, notes = {}, sim = sim } end
`, '@ui-tools');
step('a character saved under several names of the server becomes one: nothing lost, once, whatever is in the file', `WLX.db.options.fights, WLX.db.options.weights = 10, false; UT.open('dps'); WLX.doReadCharacter(); UT.reload()
  local db = WarlockSimDB; local keepDB = db; local real = WLX.copy(db.chars.Tester); assert(real and real.char, 'kept by the name alone')
  local function entry(readAt, sp) local c = WLX.copy(real.char); c.readAt = readAt; c.sheet.sp = sp; return { char = c } end
  local simmed = { dps = 600, spells = {}, up = {}, busy = 50, dur = 60 }
  local a, b = entry(100, 500), entry(200, 640)
  a.history, a.items, a.extra = {}, {}, 'kept'; for i = 1, 8 do a.history[i] = UT.kill(1000 - i * 10, nil, i == 2 and simmed or nil); a.items[i] = { link = 'item:' .. i, text = 'a' } end
  b.history = { UT.kill(1005), UT.kill(980, 'Boss 980'), UT.kill(975), UT.kill(5), 'broken', { v = 1, name = 'No time' } }; b.items = { { link = 'item:3', text = 'b' }, { link = 'item:3', worn = true, text = 'b' }, { link = 'item:20', text = 'b' }, 9 }
  b.sheet = { key = 'k', base = 777, n = 40, worth = {} }
  local FULL = 'Tester-CAMWOW EU5 Realm 4 PvP'
  db.chars = { ['Tester-'] = a, [FULL] = b, ['Tester-Odd'] = 7, ['Tester-Empty'] = { char = 'no', history = 3, items = 'x', sheet = 1 }, ['Testerina-'] = { extra = 1 }, ['Test-er'] = { extra = 2 }, ['Test'] = 'odd' }
  db.charsOld = nil; local before = { a = WLX.jsonEncode(a), b = WLX.jsonEncode(b) }
  local function login() WLX.char = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN') end
  -- the game does not know the name yet: nothing is touched
  local name = UnitName; for _, v in ipairs({ 'nil', 'Unknown', '' }) do UNKNOWNOBJECT = 'Unknown'; UnitName = function() if v ~= 'nil' then return v end end; login(); WLX.saveSettings()
    assert(WLX.char == nil and db.chars['Tester-'] == a and db.chars[FULL] == b and db.charsOld == nil and db.chars[v] == nil, 'touched without a name: ' .. v) end
  UnitName, UNKNOWNOBJECT = name, nil; login()
  local e = db.chars.Tester; assert(e and WLX.char and WLX.char.restored and WLX.char.sheet.sp == 640 and e.sheet.base == 777 and WLX.sheetState().base == 777, 'the character read last, with its numbers')
  local ats = {}; for i, h in ipairs(e.history) do ats[i] = h.at end; assert(table.concat(ats, ' ') == '1005 990 980 975 970 960 950 940 930 920', 'the kills: ' .. table.concat(ats, ' ')); assert(e.history[3].sim, 'the simmed one of a double')
  local its = {}; for i, x in ipairs(e.items) do its[i] = x.link:sub(6) .. (x.worn and 'w' or '') .. x.text end; assert(table.concat(its, ' ') == '3b 3wb 20b 1a 2a 4a 5a 6a 7a 8a', 'the items: ' .. table.concat(its, ' '))
  assert(e.extra == 'kept' and #WLX.history.list() == 10 and #WLX.itemHistory() == 10, 'the rest')
  local o = db.charsOld; assert(WLX.jsonEncode(o['Tester-']) == before.a and WLX.jsonEncode(o[FULL]) == before.b and o['Tester-Odd'] == 7 and o['Tester-Empty'].history == 3, 'the entries as they were')
  assert(db.chars['Tester-'] == nil and db.chars[FULL] == nil and db.chars['Testerina-'].extra == 1 and db.chars['Test-er'].extra == 2 and db.chars.Test == 'odd' and o['Testerina-'] == nil, 'only this character')
  -- again: the same; another server name: the same character
  local realm = GetRealmName; GetRealmName = function() return '' end; local n = 0; login(); login(); for _ in pairs(o) do n = n + 1 end; assert(db.chars.Tester == e and db.charsOld == o and n == 4 and #e.history == 10 and WLX.char.sheet.sp == 640, 'joined twice'); GetRealmName = realm
  -- an older version of the addon ran in between: joined too, the first copy stays
  db.chars['Tester-'] = entry(300, 700); login(); assert(WLX.char.sheet.sp == 700 and #db.chars.Tester.history == 10 and WLX.jsonEncode(o['Tester-']) == before.a and o['Tester- (2)'] and o.Tester, 'after an older version')
  db.chars, db.charsOld = { Tester = real }, nil; login(); assert(WLX.char and db.charsOld == nil)`);
step('the rotation: Automatic is the first choice and the default; picked per character, the choice for all moved over once', `UT.open('dps'); local d, o = UT.drop('the priority list'), WLX.db.options; WLX.refresh()
  assert(o.template == nil and d.text.text:find('^Automatic: '), 'the default: ' .. d.text.text)
  local first = UT.list(d)[1].text.text; assert(first:find('^Automatic %(closest: '), first); MOCK.closeSpecialWindows(); UT.open('dps')
  local near = WLX.bestTemplate(WLX.char.talents, WLX.templates(), WLX.char.pet); UT.pick(d, 'Wrack DS'); assert(o.template == 'wrack_ds' and d.text.text == 'Wrack DS' and select(3, WLX.characterBuildNow()).key == 'wrack_ds', 'picked')
  UT.reload(); o = WLX.db.options; assert(o.template == 'wrack_ds', 'kept over a reload')
  UT.pick(d, 'Automatic'); assert(o.template == nil and select(3, WLX.characterBuildNow()).key == near, 'back to automatic')
  -- picked but the talents do not fit it: the helper says that
  o.template = 'wrack_ds'; local C, why = WLX.helper.context(); assert(not C and why:find('the rotation you picked', 1, true), tostring(why))
  o.pet, o.stone = 'succubus', 'firestone'; WLX.refresh()
  -- another Warlock has its own; a new one starts on automatic
  local name = UnitName; UnitName = function() return 'Other' end; UT.reload(); o = WLX.db.options; assert(o.template == nil and o.pet == 'auto' and o.stone == 'sheet', 'a new Warlock: ' .. tostring(o.template)); WLX.doReadCharacter(); o.sacrifice = 'imp'; WLX.refresh()
  UnitName = name; UT.reload(); o = WLX.db.options; assert(o.template == 'wrack_ds' and o.pet == 'succubus' and o.stone == 'firestone' and o.sacrifice == 'auto', 'back on the first')
  -- a loaded build removed on one character: the picks of the others move up too
  for i = 1, 2 do WLX.addImportedBuild(WLX.encodeBuild(WLX.BUILDS[i])) end; WLX.db.chars.Other.choice.template = 'import2'; WLX.removeImportedBuild(1); assert(WLX.db.chars.Other.choice.template == 'import1'); WLX.removeImportedBuild(1); assert(WLX.db.chars.Other.choice.template == nil)
  -- saved before each had its own: one choice for all of them
  local function from(template, chars) UT.reload(); local db = WLX.db; for _, e in pairs(db.chars) do e.choice = nil end; if not chars then db.chars.Other = nil end
    db.choiceShared, db.options.template, db.options.pet = nil, template, 'imp'; WLX.char = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN'); return WLX.db.options.template, WLX.db.options.pet end
  local other = WLX.db.chars.Other; local t, p = from('wrack_ds'); assert(t == 'wrack_ds' and p == 'imp', 'one Warlock keeps its pick: ' .. tostring(t))
  t, p = from(near); assert(t == nil and p == 'imp', 'the closest build is automatic')
  WLX.db.chars.Other = other; t = from('wrack_ds', true); assert(t == nil, 'with several Warlocks: a rotation the talents do not fit was for another one'); assert(WLX.db.choiceShared.template == 'wrack_ds', 'the others still get it')
  WLX.db.chars.Other = nil; WLX.db.options.pet = 'auto'; WLX.refresh(); return 'closest: ' .. near`);
step('a result says when settings or gear changed since; with everything back it counts again', `UT.open('dps'); MOCK.click("Back to the sim's settings"); MOCK.click('Sim'); UT.pump()
  local OLD = 'Settings, gear or buffs changed since: press '; local function old(page, words) UT.open(page); WLX.refresh(); return UT.see(OLD .. words) ~= nil end
  assert(not old('dps', 'Sim'), 'a new result is old'); UT.open('raid'); MOCK.click('None'); assert(old('dps', 'Sim'), 'My DPS: other buffs'); assert(not WLX.jobRunning(), 'nothing is simmed by itself')
  local head = UT.see(' DPS  |cffaaaaaa'); assert(head.alpha < 1, 'greyed'); MOCK.click("Back to the sim's settings"); assert(not old('dps', 'Sim') and head.alpha == 1, 'back to the old settings')
  WLX.db.options.fights = 20; assert(not old('dps', 'Sim'), 'the number of fights does not matter'); WLX.db.options.fights = 10
  WLX.db.options.pet = 'succubus'; assert(old('dps', 'Sim'), 'another demon'); WLX.db.options.pet = 'auto'; WLX.char.sheet.sp = 1; WLX.char.gear.sp = 1; assert(old('dps', 'Sim'), 'other numbers'); WLX.doReadCharacter(); assert(not old('dps', 'Sim'))
  -- another item on while the window is open: said at the next frame, and taken back with the old item on
  local ring = MOCK.equipped[11]; MOCK.frame(); MOCK.equipped[11] = 1001; MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 11, false); MOCK.frame(); assert(UT.see(OLD .. 'Sim'), 'another ring'); MOCK.equipped[11] = ring; MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 11, false); MOCK.frame(); assert(not UT.see(OLD), 'the old ring again')
  UT.open('whatif'); MOCK.click('+10 SP'); UT.pump(); UT.open('builds'); MOCK.click('Rank builds'); UT.pump(); assert(not old('whatif', 'the') and not old('builds', 'Rank') and not old('dps', 'Sim'))
  local len = WLX.cfg.fight.duration; WLX.cfg.fight.duration = 60; assert(old('whatif', 'the change again') and old('builds', 'Rank builds') and old('dps', 'Sim'), 'another length')
  local row; UT.open('builds'); for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.onClick and f.label and f:IsVisible() then row = f; break end end
  row.scripts.OnClick(row); assert(UT.see(OLD .. 'Rank builds') and UT.see('back to the ranking'), 'a build of an old ranking'); WLX.cfg.fight.duration = len; WLX.refresh(); assert(not UT.see(OLD), 'the ranking counts again')
  -- the Raid setup and the length, beside the result: a click opens Raid setup
  assert(UT.see('Starting setup, ' .. len .. ' s'), 'on Builds'); UT.open('raid'); assert(UT.see("^Now: the sim's starting settings"), 'Raid setup before anything is chosen')
  MOCK.click('Full buffs'); assert(UT.see('^Now: Full buffs')); UT.open('dps'); assert(UT.see('Starting setup, '), 'what it was simmed with'); MOCK.click('Sim'); UT.pump(); local t = UT.see('Full buffs, ' .. len .. ' s'); assert(t, 'after Sim')
  assert(#('Starting setup, 1800 s') * 6 <= t.parent.width + 4 and t.parent.width <= 130, 'in the place the heading leaves free'); t.parent.scripts.OnClick(t.parent); assert(WLX.db.options.page == 'raid', 'a click opens Raid setup')
  WLX.cfg.buffs.powerInfusion.on = false; assert(WLX.setupWords():find('^Own setup, ')); MOCK.click("Back to the sim's settings"); UT.open('dps')`);
step('Sim with the same settings answers at once, also while the sim of the kills waits', `UT.open('dps'); MOCK.click('Sim'); UT.pump(); local ends, old = 0, WLX.onJobEnd; WLX.onJobEnd = function(...) ends = ends + 1; return old(...) end
  local waits = true; assert(WLX.startJob('Kills', 10, function(j) j.result.kind = 'history'; coroutine.yield() end, false, function() return waits end)); MOCK.frame(); assert(WLX.jobPaused() and not WLX.jobRunning())
  MOCK.click('Sim'); assert(ends == 1 and WLX.lastResult.remembered and UT.see('Nothing has changed since this was simmed'), 'no answer'); assert(WLX.jobPaused(), 'the kills keep their place')
  local ok, res = WLX.selfTest(); assert(ok, tostring(type(res) == 'table' and 'different' or res)); WLX.cancelJob(); WLX.onJobEnd = old`);
step('Stop in the middle: what is there says that the rest is missing', `local o = WLX.db.options; o.weights = true; WLX.cfg.fight.duration = 61; UT.open('dps'); MOCK.click('Sim'); local n = 0; while not (WLX.lastResult and WLX.lastResult.weightsPending) do MOCK.frame(); n = n + 1; assert(n < 1e6) end
  assert(UT.see('still simming')); MOCK.click('Stop'); UT.open('options'); UT.open('dps'); assert(not UT.see('still simming') and UT.see('Stat weights: not finished'), 'the stat weights')
  o.weights = false; WLX.lastResult = nil; UT.open('builds'); MOCK.click('Rank builds'); while not (WLX.lastResult and WLX.lastResult.pending) do MOCK.frame() end; assert(UT.see('more to come'))
  MOCK.click('Stop'); assert(not UT.see('more to come') and UT.see('The sim was stopped: %d+ builds are missing'), 'the ranking')
  -- an error does the same
  WLX.lastResult = nil; WLX.cfg.fight.duration = 62; local sim, k = WLX.simulate, 0; WLX.simulate = function(...) k = k + 1; if k == 3 then error('oops') end; return sim(...) end
  MOCK.click('Rank builds'); UT.pump(); WLX.simulate = sim; WLX.lastError = nil; assert(not UT.see('more to come') and UT.see('builds are missing'), 'after an error'); WLX.cfg.fight.duration = 180; UT.open('dps')`);
step('while a sim runs: the quick buttons of What if and the items are grey; also when it starts by itself again', `UT.open('whatif'); local q, m = MOCK.find('Button', '+10 SP'), MOCK.find('Button', '+20 Int'); assert(q:IsEnabled() and m:IsEnabled())
  WLX.cfg.fight.duration = 63; MOCK.click('+1% crit'); assert(WLX.jobRunning() and not q:IsEnabled() and not m:IsEnabled(), 'grey'); UT.open('items')
  if #WLX.itemHistory() == 0 then WLX.charStore(true).items = { { link = MOCK.link(1001), text = '+1.0 DPS' } } end; WLX.refresh()
  local row; for _, f in ipairs(MOCK.frames) do if f.__kind == 'Button' and f.index == 1 and f.link then row = f end end; assert(row:IsVisible() and row.alpha < 1, 'the items'); UT.pump(); assert(row.alpha == 1 and q:IsEnabled(), 'free again')
  local waits = false; WLX.startJob('Kills', 10, function(j) j.result.kind = 'history'; while true do coroutine.yield() end end, false, function() return waits end); MOCK.frame(); assert(row.alpha < 1, 'started elsewhere'); waits = true; MOCK.frame(); MOCK.frame(); assert(row.alpha == 1, 'it waits: free'); WLX.cancelJob(); MOCK.frame()
  WLX.cfg.fight.duration = 180; UT.open('dps')`);
step('a long dropdown stays on the screen', `UT.open('raid'); local d = UT.drop('What the boss is.'); local w, h = UIParent.width, UIParent.height; local clamped; local function look(height)
    UIParent.height = height; if WarlockSimMenu:IsShown() then WarlockSimMenu:Hide() end; local list = UT.list(d); local seen, low, right = {}, 0, 0
    for _, b in ipairs(list) do local p = b.points[1]; local k = p[4] .. '/' .. p[5]; assert(not seen[k], 'two in one place'); seen[k] = true; low = math.max(low, -p[5] + b.height); right = math.max(right, p[4] + b.width) end
    assert(low <= WarlockSimMenu.height and right <= WarlockSimMenu.width and WarlockSimMenu.height <= height, height .. ': ' .. low .. ' / ' .. WarlockSimMenu.height); return #list, WarlockSimMenu.height, WarlockSimMenu.width end
  WarlockSimMenu.SetClampedToScreen = function(_, v) clamped = v end
  local n, high, wide = look(768); assert(n == #WLX.BOSS_TYPES and high == n * 18 + 8, 'one column: ' .. high); local _, h2, w2 = look(300); assert(h2 <= 300 and w2 > 1.5 * wide, 'columns on a low screen: ' .. h2)
  UIParent.width, UIParent.height = w, h; WarlockSimMenu:Hide(); UT.open('dps')
  assert(${JSON.stringify(/menu:SetClampedToScreen\(true\)/.test(fs.readFileSync(path.join(ROOT, 'WarlockSim', 'UI.lua'), 'utf8')))}, 'not kept on the screen'); return n .. ' entries ' .. high .. ' high; ' .. h2 .. ' on a screen of 300'`);
step('the bottom line: the whole message on hover, only when it is cut off', `UT.open('raid'); MOCK.click('Self-buffed'); local s = UT.see('^|cff80ff80Self%-buffed: '); assert(s, 'no message'); local hover
  for _, f in ipairs(MOCK.frames) do if f.__kind == 'Frame' and f.parent == WarlockSimFrame and f.scripts.OnEnter and f.height == 20 then hover = f end end; assert(hover and hover:IsVisible(), 'nothing to hover')
  s.width = 200; GameTooltip.text = ''; hover.scripts.OnEnter(hover); assert(GameTooltip.text == s.text, 'cut off'); s.width = 2000; GameTooltip.text = ''; hover.scripts.OnEnter(hover); assert(GameTooltip.text == '', 'not cut off')
  MOCK.click("Back to the sim's settings"); UT.open('dps'); WLX.cfg.fight.duration = 64; MOCK.click('Sim'); assert(not hover:IsVisible(), 'behind the progress bar'); MOCK.click('Stop'); assert(hover:IsVisible()); WLX.cfg.fight.duration = 180; WLX.toggleWindow()`);
// ---- an item that loads late, the reading after an update, the helper and the History page together --------------------------
host.run(`function UT.wait(s) for i = 1, math.floor(s * 10 + 0.5) do MOCK.time = MOCK.time + 0.1; MOCK.frame() end end
-- a login after an update of the addon: the saved character is one of the version before
function UT.update() MOCK.fire('PLAYER_LOGOUT'); WarlockSimDB = WLX.copy(WarlockSimDB); local e = WarlockSimDB.chars.Tester; if e.char then e.char.version = 'old' end
  WLX.char = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN') end`, '@ut2.lua');
step('character sheet: an item that loads late is compared with a run at the numbers of now', `local W, keep, g, info = WLX, WLX.copy(MOCK.equipped), GetSpellBonusDamage, C_Item.GetItemInfo; MOCK.time = 200000; MOCK.elapsed = 0.1; if WarlockSimFrame:IsShown() then W.toggleWindow() end
  MOCK.items[1090] = { name = 'Late Loop', loc = 'INVTYPE_FINGER', class = 4, sub = 0, api = { ITEM_MOD_SPELL_POWER_SHORT = 30 }, lines = { 'Late Loop' } }; local late = true
  C_Item.GetItemInfo = function(l) if late and tostring(l):find('1090') then return nil end; return info(l) end
  C_Item.IsItemDataCachedByID = function(id) return not (late and id == 1090) end; C_Item.RequestLoadItemDataByID = function() end
  local function run() UT.wait(1); local n = 0; while W.backgroundRunning() do MOCK.frame(); n = n + 1; assert(n < 200000) end; UT.wait(1) end
  local ok, err = pcall(function()
    MOCK.equipped[12] = 1090; PaperDollFrame.shown = true; run(); local s = W.sheetState(); assert(s.base and not s.worth[12], 'the ring is not loaded yet'); local before, base = W.jsonEncode(s.worth[1] or {}), s.base
    GetSpellBonusDamage = function(x) return g(x) + 150 end; late = false; run()                    -- a flask meanwhile
    s = W.sheetState(); assert(s.worth[12] and s.worth[12].dps > 0, 'the ring is worth ' .. tostring(s.worth[12] and s.worth[12].dps)); assert(s.base > base and W.jsonEncode(s.worth[1] or {}) == before, 'the rest') end)
  PaperDollFrame.shown = false; GetSpellBonusDamage, C_Item.GetItemInfo, C_Item.IsItemDataCachedByID, C_Item.RequestLoadItemDataByID = g, info, nil, nil; MOCK.equipped = keep; W.doReadCharacter(); assert(ok, err)`);
step('after an update you are read once by itself: alive, out of combat, no sim running, not for a new character; a short buff is not kept', `local W = WLX; local n, real, chat, keepA = 0, W.doReadCharacter, #MOCK.chat, MOCK.auras; MOCK.dead, MOCK.combat = nil, false
  W.doReadCharacter = function(...) n = n + 1; return real(...) end; W.db.options.minimapHint = false; local shown = WarlockSimFrame:IsShown()
  local ok, err = pcall(function() for _, helper in ipairs({ false, true }) do
    W.db.options.helper = helper; real(); n = 0
    UT.update(); assert(W.char == nil); UT.wait(3); assert(W.char == nil and n == 0, 'at once'); UT.wait(4); assert(W.char and n == 1, 'not read: ' .. n); UT.wait(200); assert(n == 1, 'read ' .. n .. ' times')
    UT.reload(); n = 0; UT.wait(20); assert(W.char and n == 0, 'read again without an update')
    -- dead, then in a fight, then a sim: tried again
    MOCK.dead = true; UT.update(); UT.wait(6); assert(not W.char, 'while dead'); MOCK.dead = nil; MOCK.combat = true; UT.wait(6); assert(not W.char, 'in combat'); MOCK.combat = false; UT.wait(15); assert(W.char, 'given up')
    n = 0; MOCK.dead = true; UT.update(); UT.wait(400); assert(not W.char); MOCK.dead = nil; UT.wait(400); assert(not W.char and n == 0, 'tried for ever'); UT.reload(); UT.wait(7); assert(W.char, 'the next login')
    -- nobody was saved before
    MOCK.fire('PLAYER_LOGOUT'); WarlockSimDB = W.copy(WarlockSimDB); WarlockSimDB.chars.Tester.char = nil; W.char = nil; MOCK.fire('ADDON_LOADED', 'WarlockSim'); MOCK.fire('PLAYER_LOGIN'); UT.wait(100); assert(not W.char, 'a new character is read'); real()
    -- a trinket is up at the login: better than none, read once more when it is gone
    local sp, g = W.char.gear.sp, GetSpellBonusDamage; MOCK.auras = W.copy(keepA); MOCK.auras[#MOCK.auras + 1] = { name = 'Ephemeral Power', spellId = 23271, expirationTime = MOCK.time + 15 }; GetSpellBonusDamage = function(x) return g(x) + 175 end
    UT.update(); UT.wait(6); local first = W.char and W.char.gear.sp; UT.wait(9); GetSpellBonusDamage = g; MOCK.auras = keepA; UT.wait(10)
    assert(first == sp + 175 and W.char.gear.sp == sp and not W.char.short, 'the trinket stays in the numbers: ' .. tostring(first) .. ' ' .. tostring(W.char.gear.sp))
  end end)
  W.doReadCharacter = real; MOCK.auras = keepA; W.db.options.helper = false; W.helper.update(); real(); assert(ok, err); assert(#MOCK.chat == chat and WarlockSimFrame:IsShown() == shown, 'a chat line or a window: ' .. tostring(MOCK.chat[#MOCK.chat]))`);
step('the helper and the History page together: a weapon changed in the fight, dead when the boss dies: the kill keeps the sacrifice', `local W, HI = WLX, WLX.history; local keepA, keepT, pet, store = MOCK.auras, MOCK.talents, MOCK.pet, W.charStore(true); local said, meter = {}, MOCK.meter
  local kills = store.history
  local ok, err = pcall(function() for _, helper in ipairs({ false, true }) do
    store.history = nil; MOCK.meter = { sessions = {} }; W.helper.toggle(helper); MOCK.talents = W.BUILD_BY_KEY.wrack_ds.talents; MOCK.pet = nil; MOCK.dead = nil
    MOCK.auras = { { name = 'Burning Shadow', spellId = 18789 } }; W.doReadCharacter(); UT.wait(3); assert(W.char.sacrifice == 'imp' and not W.char.pet)
    MOCK.combat = true; MOCK.fire('PLAYER_REGEN_DISABLED'); MOCK.fire('ENCOUNTER_START', 672, 'Ragnaros', 9, 40)
    for i = 1, 8 do local g, id = 'Cast-H' .. i, W.SPELLS.shadowBolt.id; MOCK.fire('UNIT_SPELLCAST_SENT', 'player', 'Ragnaros', g, id); MOCK.fire('UNIT_SPELLCAST_START', 'player', g, id); UT.wait(2.5); MOCK.fire('UNIT_SPELLCAST_SUCCEEDED', 'player', g, id); MOCK.fire('UNIT_SPELLCAST_STOP', 'player', g, id)
      if i == 3 then MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 16, false) end end
    MOCK.dead = true; MOCK.auras = {}; MOCK.fire('PLAYER_DEAD'); UT.wait(3); MOCK.fire('ENCOUNTER_END', 672, 'Ragnaros', 9, 40, 1)
    table.insert(MOCK.meter.sessions, 1, { id = 1, name = 'Ragnaros', sec = 23, total = 9000, spells = { { W.SPELLS.shadowBolt.id, 9000 } } }); MOCK.combat = false; MOCK.fire('PLAYER_REGEN_ENABLED'); UT.wait(8)
    local e = HI.list()[1]; assert(e and e.snap and e.snap.ch.sacrifice == 'imp', (helper and 'with' or 'without') .. ' the helper: sacrifice ' .. tostring(e and e.snap and e.snap.ch.sacrifice)); assert(W.char.sacrifice == 'imp', 'the character')
    -- alive again: the helper reads the new weapon; the sacrifice stays, as the demon is only not made yet
    MOCK.dead = nil; MOCK.fire('PLAYER_ALIVE'); local old = W.char; UT.wait(5); assert((W.char ~= old) == helper and W.char.sacrifice == 'imp', 'after the fight')
  end end)
  W.helper.toggle(false); store.history = kills; MOCK.meter, MOCK.auras, MOCK.talents, MOCK.pet, MOCK.dead, MOCK.combat = meter, keepA, keepT, pet, nil, false; W.doReadCharacter(); MOCK.time, MOCK.elapsed = nil, nil; assert(ok, err)`);
step('History: "No second number" fits on its line in the smallest window, the reason is among the notes and in the tooltip', `local store, p = WLX.charStore(true), HT.p; local keep = store.history
  store.history = { { v = 1, name = 'Ragnaros', at = 5, seconds = 60, dps = 500, total = 30000, spells = {}, casts = {}, notes = {}, sim = { dps = 600, err = 3, dur = 60, busy = 50, spells = {}, up = {} }, snap = { ch = { sheet = {}, state = {}, talents = {} }, set = {}, o = {} } } }
  if not WarlockSimFrame:IsShown() then WLX.toggleWindow() end; WLX.selectPage('dps'); WLX.selectPage('history'); HT.sizes(); p.rows[1].scripts.OnClick(p.rows[1]); local line = HT.plain(p.lines[4].text)
  local WHY = 'No second number: this kill was saved before the addon noted what was on you.'
  local ok, err = pcall(function() assert(line == 'No second number (the reason is below)' and #line * 6 < p.lines[4].width, line .. ' / ' .. p.lines[4].width); local seen; for _, t in ipairs(p.parPool) do if t.shown and HT.plain(t.text) == WHY then seen = true end end; assert(seen, 'the reason is not on the page')
    p.top.scripts.OnEnter(p.top); assert(GameTooltip.text:find(WHY, 1, true), 'the tooltip') end)
  if HT.back:IsShown() then HT.back.scripts.OnClick(HT.back) end; store.history = keep; WLX.selectPage('dps'); WLX.toggleWindow(); assert(ok, err)`);
step('the tip of the preset None says what stays in your numbers', `local t = WLX.PRESET_NONE.tip; assert(t:find('flask, food or oil', 1, true) and t:find('raid buffs and world buffs are taken off', 1, true), t)`);
done();
function done() {
  console.log('\n' + host.limits());
  console.log('Chat lines the addon printed: ' + lua('return #MOCK.chat'));
  const runs = played.reduce((r, n) => { const l = r[r.length - 1]; if (l && l[1] === n - 1) l[1] = n; else r.push([n, n]); return r; }, []).map(r => r.join('-')).join(', ');
  console.log('OK: the addon runs start to finish against the stand-in game (steps ' + runs + (HALF === 2 ? '' : ' of ' + stepNo) + ')');
}
