-- The helper (off by default; Options, /wsim helper): on anything you fight - a raid boss, a dungeon, the open world - a
-- small bar shows the spell the sim would cast next with your character, the two after it, and how many seconds your
-- target has left to live. Options can keep it to raid bosses only (as it was at first: H.everywhere).
--
-- It plays the sim's own priority list (the build of your character: WL.characterBuildNow) on a copy of the fight as
-- it happens:
--   - your casts: the game reports your own spells, so DoT timers, cooldowns, Life Taps, Curse of the Elements,
--     Decimation and Demonic Brand are followed from them, with the sim's durations;
--   - your mana, your buffs, the boss's debuffs and its health: read from the game (Xn: the player frame, the buff
--     frame and the target frame show them in Forever). Should the game hide one of them from addons ("secret
--     values"), the copy works it out itself (mana from costs and regeneration, debuffs from your casts) and the time
--     to kill falls back to the fight length of the Fight tab (raid bosses) or a guess by the kind of target.
-- The time to kill (H.timeToKill): on a raid boss from how fast its health went down in the last 20 seconds, the first
-- seconds leaning on the fight length (as since the start); on anything else a first guess from its health and your DPS,
-- soon replaced by how fast it really loses health. The priority list uses it as the time left in the fight (DoTs that
-- would not pay off, Death Coil at the end, Life Tap by need) and the target's health for the execute phase. On top of the
-- list, in the helper only (the sim's own rules are not changed): a cast that cannot end before the target dies is
-- skipped, and so are Bane of Doom, Curse of the Elements and Life Tap where a short fight does not pay them back
-- (H.veto, H.finisher).
-- What belongs to one enemy (its health as it went down, your DoTs, the curse, whether the cooldowns wait) is kept for each
-- (by its GUID) while you look at another one (H.retarget). New talents, gear or a level: your character is read again, once
-- and out of combat (H.reread); another demon: only that is taken over.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local H = { view = { keys = {}, extras = {} } }
WL.helper = H
local floor, max, min, huge = math.floor, math.max, math.min, math.huge
local sub = string.sub
local EPS = 1e-6
local WINDOW = 20                  -- seconds of health samples kept (a raid boss: its time to kill comes from all of them)
local TAU = 2.5                    -- not a raid boss: the first guess weighs TAU / (TAU + seconds watched) against what is measured
local TAU_LEARNED = 6              -- the same when the first guess comes from the targets before it (H.learn): trusted longer
local SAFE = 0.85                  -- casts are checked against 85% of the time to kill (the estimate may be a little long)
local JUMP = 5                     -- health that goes UP by more than this (percent) between two looks: another unit, watched anew
local MATCH = 0.8                  -- share of a ready build's talent points your talents must have
local SHADOW_TRANCE = 17941        -- the buff Nightfall gives
local DECIMATION, DECIMATION_TALENT = 440873, 440870   -- the buff Decimation gives (10 s: Soul Fire faster, no shard); the talent's own spell has the same name
local BRAND = 1293696              -- Demonic Brand on its target (10 s, or until its charges are spent)
local SOUL_SHARD = 6265
local DECIMATION_S, ISB_S, SNF_S = 10, 12, 20   -- the sim's durations (Sim.lua, land)
-- Actions that are never "the filler instead" (Sim.lua NOT_ALT)
local NOT_ALT = { bane = 1, baneOfAgony = 1, corruption = 1, siphonLife = 1, immolate = 1, multiDot = 1, curseOfElements = 1, curseOfExhaustion = 1, healthFunnel = 1, lifeTapPet = 1, lifeTapBelow = 1, lifeTapNeed = 1,
                  swapToImp = 1, swapToSuccubus = 1, shadowBoltSpread = 1, isbUpkeep = 1, deathCoilFinisher = 1 }

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) == true end
-- A number from the game, or nil when the call fails or the game hides it.
local function num(fn, ...)
  if type(fn) ~= 'function' then return nil end
  local ok, v = pcall(fn, ...)
  if not ok or v == nil or isSecret(v) or type(v) ~= 'number' then return nil end
  return v
end
-- All results of a call, or nothing when it fails or any result is hidden.
local function checked(ok, ...)
  if not ok then return nil end
  for i = 1, select('#', ...) do if isSecret((select(i, ...))) then return nil end end
  return ...
end
local function call(fn, ...)
  if type(fn) ~= 'function' then return nil end
  return checked(pcall(fn, ...))
end
local function copyT(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end
local function indexOf(t, v) for i = 1, #t do if t[i] == v then return i end end; return nil end
local function spellName(id) local n = call(C_Spell and C_Spell.GetSpellName, id); return type(n) == 'string' and n or nil end
local function up(P, n, t) local e = P.buffs[n]; return e ~= nil and e > (t or P.t) + EPS end

function H.enabled() return WL.db ~= nil and WL.db.options.helper == true end
-- "Helper works": everywhere (the default) or on raid bosses only (Options).
function H.everywhere() return not (WL.db ~= nil and WL.db.options.helperWhere == 'raid') end
-- The look of the bar (Options): its size in percent (60 to 200, in tens), how transparent it is (0 to 80 percent, in tens) and
-- how many spells it shows (1 to 3). Nothing saved, or something broken: 100, 0, 3 - as the bar always looked.
local function step10(v, lo, hi, default)
  if type(v) ~= 'number' or v ~= v then return default end
  return floor(max(lo, min(hi, v)) / 10 + 0.5) * 10
end
function H.look()
  local o = WL.db ~= nil and WL.db.options or {}
  local n = o.helperSpells
  return step10(o.helperSize, 60, 200, 100), step10(o.helperClear, 0, 80, 0), (n == 1 or n == 2) and n or 3
end

-- ---------------------------------------------------------------------------------------------------------------------
-- your character as the sim plays it
-- ---------------------------------------------------------------------------------------------------------------------
-- Do your talents fit the build the priority list comes from? (at least 80% of its points)
function H.match(talents, tpl)
  local total, share = 0, 0
  for k, pts in pairs(tpl and tpl.talents or {}) do total = total + pts; share = share + min(pts, (talents or {})[k] or 0) end
  return total > 0 and share >= MATCH * total - EPS, share, total
end

function H.context()
  if not WL.db or not WL.char then return nil, 'Read your character first (type /wsim).' end
  local build, _, tpl = WL.characterBuildNow()
  if not build or not tpl then return nil, 'Read your character first (type /wsim).' end
  if not H.match(WL.char.talents, tpl) then
    if WL.findTemplate(WL.db.options.template) then return nil, 'Your talents do not fit the rotation you picked (My DPS).' end
    return nil, 'Your talents fit none of the sim\'s builds.'
  end
  local cfg = WL.characterConfig()
  cfg.fight.targets = 1; cfg.fight.multiDot = false            -- one boss
  local useDist = WL.fightDistance(cfg)                         -- Raid setup's distance: only for on-use items with a range of their own (Cloak of Fire)
  cfg.fight.distance = 0                                        -- sim v249: the game does not tell how far you stand; every spell reaches (the game refuses one that does not)
  local race = WL.raceKey()
  local stats = WL.computeStats(build, race, cfg)
  local tbl = WL.buildSpellTable(build, stats, cfg)
  local C = { build = build, tpl = tpl, cfg = cfg, race = race, stats = stats, tbl = tbl, SPELLS = WL.spellsFor(cfg, build),   -- at the build's spell ranks
              title = tpl.short or tpl.key, haste = (1 + stats.hastePct / 100) * (stats.speedMult or 1), byId = {}, byName = {}, items = {} }
  C.useDist = useDist
  C.rot = WL.effectiveRotation(build, cfg)
  C.acts = {}
  for i = 1, #C.rot do C.acts[i] = WL.actionOf(C.rot[i], build) end
  for i = 1, #C.rot do local a = C.acts[i]; if a and (a.filler or a.preFiller) then C.hasFill = true end end   -- the opener rule (sim v212)
  C.tapGain = (C.SPELLS.lifeTap.manaBase + stats.spi) * (1 + (WL.talentValue(build, 'improvedLifeTap', 'manaPct') + WL.gearTapPct(cfg)) / 100)   -- + Demonheart Raiment 5
  C.lat = max(0, (cfg.fight.latencyMs or 0) / 1000)
  local rc = WL.RACES[race] and WL.RACES[race].racials or {}
  for i = 1, #rc do if rc[i].effect == 'cooldown' then C.racial = rc[i] end end
  -- the game's spell ids (and names, for other ranks) -> the sim's spell keys
  for _, list in ipairs({ WL.SPELLS, C.SPELLS }) do
    for k, s in pairs(list) do
      if s.id and k ~= 'shadowBoltMax' then C.byId[s.id] = k; local n = spellName(s.id) or s.name; if n then C.byName[n] = k end end
    end
  end
  for k, list in pairs(WL.SPELL_RANKS or {}) do                -- every rank's own spell id (a build can cast lower ranks)
    for i = 1, #list do if list[i].id and not C.byId[list[i].id] then C.byId[list[i].id] = k end end
  end
  -- sim v289: two ranks of Shadow Bolt in one list (Shadow Demo): each known by its own spell id. The big one is any rank above the
  -- filler's: below level 60 you do not have the sim's highest, and you may have the book's (C.boltIds, highest first).
  C.twoBolts = C.SPELLS.shadowBoltMax ~= nil and C.SPELLS.shadowBoltMax.id ~= C.SPELLS.shadowBolt.id and WL.castsBoltMax(build)
  if C.twoBolts then
    local low, own = C.SPELLS.shadowBolt.rank or 0, type(build.ranks) == 'table' and build.ranks.nightfall or nil
    C.boltIds = {}
    for _, r in ipairs(WL.SPELL_RANKS and WL.SPELL_RANKS.shadowBolt or {}) do
      if r.id and r.rank > low then
        table.insert(C.boltIds, 1, r.id)
        if r.rank ~= own then C.byId[r.id] = 'shadowBoltMax' end   -- a Nightfall rank of its own is the instant one
      end
    end
    C.byId[C.SPELLS.shadowBoltMax.id] = 'shadowBoltMax'
  end
  if C.racial then C.byId[C.racial.id] = 'racial' end
  -- items the sim uses in the fight: mana potion / rune, Spellblasting potion, trinkets with a use effect
  local con = WL.activeConsumables(cfg)
  for i = 1, #con do
    local c = con[i]
    if c.manaRestore or c.spPotion then
      local it = { key = c.key, id = c.id, cdGroup = c.cdGroup, cd = c.cd, mana = c.manaRestore and (c.manaRestore.amount or stats.maxMana * c.manaRestore.pct / 100), sp = c.spPotion ~= nil, spDur = c.spPotion and c.spPotion.duration, name = c.name }
      C.items[#C.items + 1] = it
      local _, sid = call(C_Item and C_Item.GetItemSpell, c.id)
      if type(sid) == 'number' then C.byId[sid] = 'item:' .. #C.items end
    end
  end
  C.trinkets = WL.equippedTrinkets(cfg)
  C.precast = WL.precastOf(build, cfg, tbl)
  C.castsDoom = indexOf(C.rot, 'bane') ~= nil
  local ps = cfg.options.includePetDamage and build.pet and cfg.pets[build.pet] and cfg.pets[build.pet].spell
  C.petCost = ps and ps.cost or nil                             -- mana of your demon's own spell (Life Tap for the demon, as Sim.lua's S.petSpellCost)
  return C
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the copy of the fight
-- ---------------------------------------------------------------------------------------------------------------------
-- F (the fight as it happens) and P (a look ahead) share these fields: t (fight seconds), mana, tapMana, manaStart,
-- dots[key] / cds[key] / buffs[name] = fight second it ends, brandCharges, shards, lastSpend, actOpen, doomSeen, coeMine (the
-- Curse of the Elements on the target is yours), petMana / petMax (your demon's, where the game shows it).
function H.haste(C, P)
  local r = C.racial
  if r and r.hastePct and up(P, 'berserking') then return C.haste * (1 + r.hastePct / 100) end
  return C.haste
end
function H.castTime(C, P, k)
  local e = C.tbl[k]
  if not e then return 0 end
  local c = e.cast
  if k == 'soulFire' and up(P, 'decimation') then c = c * (1 - WL.talentValue(C.build, 'decimation', 'sfCastRedPct') / 100)
  elseif WL.isShadowBolt(k) and up(P, 'shadowTrance') then c = 0 end
  return c / H.haste(C, P)
end
function H.gcd(C, P) local cb = C.cfg.combat; return max(cb.minGcd, cb.gcd / H.haste(C, P)) end
function H.occupies(C, P, k)
  if k == 'lifeTap' then return H.gcd(C, P) end
  local s = C.SPELLS[k]
  if s and s.kind == 'channel' then return s.duration end
  return max(H.castTime(C, P, k), H.gcd(C, P))
end
-- Seconds the boss has left at fight second t, and its health in percent then.
function H.remaining(P, t) return max(0, P.rNow - (t - P.now)) end
function H.hpAt(P, t) return max(0, min(100, P.hpNow + P.slope * (t - P.now))) end

-- What a cast of `k` that completes at fight second t changes (the same rules as the sim's fight; a cast is assumed
-- to land: the game does not tell an addon about misses).
function H.effects(C, P, k, t)
  if k == 'racial' then
    local r = C.racial
    P.cds.racial = t + r.cd
    if r.spPct then P.buffs.bloodFury = t + r.duration end
    if r.hastePct then P.buffs.berserking = t + r.duration end
    if r.dmgPct then P.buffs.eureka = t + r.duration end
    return
  end
  if sub(k, 1, 5) == 'item:' then
    local it = C.items[tonumber(sub(k, 6))]
    if it then
      P.cds['cd:' .. it.cdGroup] = t + it.cd
      if it.mana then P.mana = min(C.stats.maxMana, P.mana + it.mana) end
    end
    return
  end
  local s, e = C.SPELLS[k], C.tbl[k]
  if not s or not e then return end
  if k == 'lifeTap' then
    local before = P.mana
    P.mana = min(C.stats.maxMana, P.mana + C.tapGain); P.tapMana = P.tapMana + (P.mana - before)
    if P.petMana then                                           -- Demonic Energies: your demon gets a share of it
      P.petMana = min(P.petMax, P.petMana + (P.mana - before) * WL.talentValue(C.build, 'demonicEnergies', 'tapPct') / 100)
      P.petManaPct = 100 * P.petMana / P.petMax
    end
    return
  end
  if e.cost > 0 then P.mana = P.mana - e.cost; P.lastSpend = t end
  if e.cd ~= 0 then P.cds[k] = t + e.cd end
  local tv = function(key, f) return WL.talentValue(C.build, key, f) end
  if s.shards and P.shards and not (k == 'soulFire' and up(P, 'decimation', t)) then P.shards = P.shards - s.shards end
  if k == 'soulFire' and up(P, 'decimation', t) then P.buffs.decimation = nil end
  if WL.isShadowBolt(k) and up(P, 'shadowTrance', t) then P.buffs.shadowTrance = nil end
  if s.kind == 'dot' or s.kind == 'hybrid' then
    if s.bane then P.dots.baneOfAgony = nil; P.dots.baneOfDoom = nil end
    P.dots[k] = t + s.duration
    if k == 'baneOfDoom' then P.doomSeen = true end
  end
  -- one curse of yours per target (the sim's DM.curseOn)
  if k == 'curseOfElements' then P.buffs.coe = t + s.duration; P.coeMine = true; P.buffs.coex = nil
  elseif k == 'curseOfExhaustion' then
    P.buffs.coex = t + s.duration
    if P.coeMine then P.buffs.coe = nil; P.coeMine = nil end
  end
  local exec = H.hpAt(P, t) < C.cfg.fight.executePct
  if (WL.isShadowBolt(k) or k == 'searingPain') and exec and tv('decimation') ~= 0 then P.buffs.decimation = t + DECIMATION_S end
  -- Improved Shadow Bolt comes from a Shadow Bolt crit; the game does not say which bolt crit, so every bolt counts.
  if WL.isShadowBolt(k) and tv('improvedShadowBolt') ~= 0 and not P.isbSeen then P.buffs.isb = t + ISB_S end
  if k == 'searingPain' and tv('demonicBrand') ~= 0 and C.build.pet then
    P.buffs.brand = t + C.cfg.demonicBrand.duration; P.brandCharges = tv('demonicBrand', 'charges')
  end
  if k == 'conflagrate' then
    if tv('shadowAndFlame') ~= 0 then P.buffs.snfShadow = t + SNF_S end
    P.dots.immolate = nil
  end
  if k == 'shadowburn' and tv('shadowAndFlame') ~= 0 then P.buffs.snfFire = t + SNF_S end
end

-- Mana that comes by itself once it is missing (a mana potion or rune, a mana trinket), as the sim's "Life Tap by need"
-- counts it. Innervate and Mana Tide from other players cannot be seen and are left out.
function H.freeMana(C, P)
  local lv, mx = 0, C.stats.maxMana
  for i = 1, #C.items do
    local it = C.items[i]
    if it.mana and it.have ~= false and not ((P.cds['cd:' .. it.cdGroup] or 0) > P.t + EPS) then lv = max(lv, mx - it.mana) end
  end
  for i = 1, #C.trinkets do
    local x = C.trinkets[i]
    local u = x.fx.use
    local pol = ((C.cfg.options.trinketUse or {})[x.slot]) or 'cds'
    if u and u.kind == 'mana' and pol ~= 'never' and not ((P.cds['tr:' .. x.slot] or 0) > P.t + EPS) then lv = max(lv, mx - u.amount * WL.fxMult(C.cfg, u)) end
  end
  return lv
end

-- What a hit of spell `key` deals on average for the resistance of the target (the sim's resist rules: a binary spell's
-- chance to land, partial resists, Spell Pierce), with Curse of the Elements on it or not. tick: a DoT or channel tick.
function H.resistMult(C, P, key, tick)
  local s = C.SPELLS[key]
  local r = WL.spellResist(C.cfg, C.stats.pierce or 0, s.school, up(P, 'coe'), C.stats.spellPen or 0, key, tick)
  local a = 0
  for i = 1, #r.dist do a = a + r.dist[i].p * (1 + r.dist[i].pct / 100) end
  return r.landP * r.flat * a
end
local function critMult(C, P, e)
  local crit, l = e.critPct or 0, C.stats.lowCrit
  if l and l[1] then                                         -- sim v283: crit below a share of the boss's health (Blackthorne Boots)
    local hp = H.hpAt(P, P.t)
    for i = 1, #l do if hp < l[i].belowPct then crit = crit + l[i].pct end end
  end
  return 1 + max(0, min(100, crit)) / 100 * ((e.critMult or 1) - 1)
end
-- key (sim v268): a binary spell hits 1/6% more per point of Spell Pierce beyond the target's resistance, up to the hit cap.
local function hitChance(C, P, key)
  local h, st = min(100, C.stats.hitPct or 100), C.stats
  local s, rl = key and C.SPELLS[key], key and WL.RESIST_RULES[key]
  if s and rl and rl.binary and (st.pierce or 0) > 0 then
    local ex = WL.binaryPierceHit(WL.effectiveResist(C.cfg, st.pierce, s.school, up(P, 'coe'), st.spellPen or 0))
    if ex > 0 then h = min(C.cfg.combat.maxHitPct, h + ex) end
  end
  return h / 100
end
-- Expected damage per second of a direct spell or channel cast again and again (hit, crit, resist; with the latency).
function H.rateOf(C, P, k)
  local s, e = C.SPELLS[k], C.tbl[k]
  if not s or not e then return 0 end
  local dmg
  if s.kind == 'channel' then dmg = (e.tickDmg or 0) * (e.ticks or 0) * H.resistMult(C, P, k, true)
  else dmg = (e.directDmg or ((e.tickDmg or 0) * (e.ticks or 0))) * H.resistMult(C, P, k, false) end
  return hitChance(C, P, k) * dmg * critMult(C, P, e) / (H.occupies(C, P, k) + C.lat)
end
-- The spell the build fills with right now (its first filler line that picks one), else Shadow Bolt.
function H.filler(C, P, S)
  for i = 1, #C.rot do
    local a = C.acts[i]
    if a and (a.filler or a.preFiller) then
      local ok, k = pcall(a.pick, S)
      if ok and k and C.tbl[k] and C.SPELLS[k] then return k end
    end
  end
  return C.tbl.shadowBolt and 'shadowBolt' or nil
end

-- Near the end of the fight: is a DoT still worth its cast? A short form of the sim's check (Sim.lua dotValueWorth): the
-- ticks that come before the target dies against the filler's damage in the same time, both with your hit chance, crits
-- and the target's resistance; true at once when the whole DoT ticks before it dies. "Dies": a raid boss at the time to
-- kill (as before), anything else at 85% of it.
function H.dotWorth(C, P, S, key)
  local s, e = C.SPELLS[key], C.tbl[key]
  if not s or not e or not e.tickDmg then return nil end
  local castT, rem = H.castTime(C, P, key), S.remaining * (P.small and SAFE or 1)
  if castT + s.duration <= rem + EPS then return true end
  local f = nil                                                 -- the filler: the first action below that casts a direct spell or channel
  for i = (S.actionIndex or 0) + 1, #C.rot do
    local a = C.acts[i]
    local rs = a and a.rule and C.SPELLS[a.rule.spell]
    if a and not NOT_ALT[C.rot[i]] and not a.deep and not (a.rule and not (rs and (rs.kind == 'direct' or rs.kind == 'channel'))) then
      local ok, k = pcall(a.pick, S)
      local fs = ok and k and C.SPELLS[k]
      if fs and C.tbl[k] and (fs.kind == 'direct' or fs.kind == 'channel') then f = k; break end
    end
  end
  f = f or (C.tbl.shadowBolt and 'shadowBolt')
  -- Wrack as the filler: this DoT ticks more often while Wrack channels (same duration). As the sim guesses before it has seen
  -- 20 s of the fight: Wrack channels 80% of the time, so the ticks come 1 + 80% of the speed-up as often.
  local step = s.tickEvery
  if f == 'wrack' and WL.WRACK_SPEED_SET[key] then step = s.tickEvery / (1 + ((C.SPELLS.wrack.dotSpeedPct or 0) / 100) * 0.8) end
  local ticks, n = 0, 0
  while true do
    local at = (n + 1) * step
    if at > s.duration + 1e-6 or castT + at > rem + EPS then break end
    n = n + 1
    local ri = math.min(e.ticks, math.max(1, math.ceil(at / s.tickEvery - 1e-6)))   -- the ramp by time since the cast
    ticks = ticks + (s.ramp and (s.tickBase * s.ramp[ri] + s.tickCoef * e.sp) / (s.tickBase + s.tickCoef * e.sp) or 1)   -- base damage only (sim v295)
  end
  local value = hitChance(C, P, key) * critMult(C, P, e) * (ticks * e.tickDmg * H.resistMult(C, P, key, true)
                + (s.kind == 'hybrid' and (e.directDmg or 0) * H.resistMult(C, P, key, false) or 0))
  if not (f and C.tbl[f]) then return true end
  return value >= (H.occupies(C, P, key) + C.lat) * H.rateOf(C, P, f)
end

-- The fight state as the sim's priority actions read it (the same names as in Sim.lua), over P.
function H.newS(C, P)
  local S = { cfg = C.cfg, build = C.build, maxMana = C.stats.maxMana, multiTargets = 1, nextTarget = 0, havocTarget = 0, swapped = false }
  S.has = function(k) return C.tbl[k] ~= nil end
  S.table = C.tbl                                              -- the build's own spells (a rule's cast time, Engine.lua ruleCast)
  S.ready = function(k) local c = P.cds[k]; return not c or c <= P.t + EPS end
  S.buff = function(n) return up(P, n) end
  S.dotLeft = function(k) local d = P.dots[k]; return (d and d > P.t + EPS) and d - P.t or 0 end
  S.hasteFactor = function() return H.haste(C, P) end
  S.castTime = function(k) return H.castTime(C, P, k) end
  S.gcd = function() return H.gcd(C, P) end
  S.freeManaLevel = function() return H.freeMana(C, P) end
  S.manaNeedLeft = function() if P.t < 6 then return huge end; return max(0, (P.manaStart - P.mana + P.tapMana) / P.t) * S.remaining end
  S.tapGain = function() return C.tapGain end
  S.petMana = function() return P.petMana or huge end
  S.petSpellCost = function() return C.petCost or huge end
  S.petManaPct = function() return P.petManaPct or 100 end
  S.ownCoe = function() return P.coeMine and up(P, 'coe') or false end
  S.xDotLeft = function() return 0 end
  S.xDebLeft = function() return 0 end
  S.isMoving = function() return false end
  S.dotWorth = function(k) if C.cfg.options.dotEndCheck == false then return nil end; return H.dotWorth(C, P, S, k) end
  return S
end
function H.sync(S, P)
  S.t, S.remaining, S.targetHpPct, S.mana, S.shards, S.brandCharges = P.t, H.remaining(P, P.t), H.hpAt(P, P.t), P.mana, P.shards, P.brandCharges
  S.buffs, S.cds, S.dots = P.buffs, P.cds, P.dots
  S.lastSpend, S.spendAt = P.lastSpend or -huge, nil                -- the plan stands where the cast before has ended
end

-- A rule of the build's own asks only for the talent, the cooldown and its condition, as on the website. Spells the game
-- would refuse right now are not shown: Conflagrate without your Immolate, Shadowburn and Soul Fire without a Soul Shard.
local function refused(S, k)
  if k == 'conflagrate' then return not (S.dotLeft('immolate') > 0) end
  if k == 'shadowburn' then return not (S.shards > 0) end
  if k == 'soulFire' then return not (S.shards > 0 or S.buff('decimation')) end
  return false
end
-- The seconds a cast has before the target dies without it (H.veto, H.finisher): 85% of the time to kill, longer by your
-- own share of the damage (a raid boss: your share is left out, as since the start); alone: no limit.
local function castWindow(P, S)
  local R, sh = SAFE * S.remaining, P.share
  if not sh then return R end
  if sh >= 0.95 then return huge end
  return R / (1 - sh)
end
-- Curse of the Elements outside a raid: only if what it adds to your damage while the target lives (at most its duration)
-- beats the global cooldown it takes from the filler:
--   dmgTakenPct / 100 x filler DPS x min(duration, R)  >  (GCD + latency) x filler DPS,  so  R > 10 x (GCD + latency)
-- (with 10%: about 15 s). Your own filler only - your DoTs, your demon and others in your group are left out: an assumption
-- on the safe side (your sim DPS was tried and let it through on mobs that died in under 10 s).
function H.coeWorth(C, P, S, R)
  local s = C.SPELLS.curseOfElements
  if not s then return false end
  return (s.dmgTakenPct or 10) / 100 * min(s.duration or 300, R) > H.occupies(C, P, 'curseOfElements') + C.lat
end
-- The helper's own checks on top of the priority list (the sim's rules are not changed): true = skip this spell, the list
-- goes on to its next line. R = 85% of the time to kill.
--   - a cast that would end after the target died (a channel: its first tick); only while the time to kill comes from the
--     target's health;
--   - not a raid boss: Bane of Doom only with 60 s or more of R (and of 85% of the first guess, H.prior) and never on a
--     normal mob (it explodes after a minute: a normal mob rarely lives that long), Bane of Agony with 10 s; Curse of the Elements outside a raid only when it pays
--     (H.coeWorth);
--   - not a boss fight: Life Tap from the list never (it comes when the next spell cannot be paid, below in H.decide).
-- P.small (not a raid boss), P.noBoss, P.noRaid, P.unknown: set by H.plan / H.prePull; a fight state made without them is
-- a raid boss with its time to kill known (as before).
function H.veto(C, P, S, k)
  local s = C.SPELLS[k]
  if not s then return false end
  local R = SAFE * S.remaining
  if not P.unknown and k ~= 'lifeTap' then
    local W = castWindow(P, S)
    if s.kind == 'channel' then
      if (s.tickEvery or s.duration or 0) + C.lat > W + EPS then return true end
    else
      local ct = H.castTime(C, P, k)
      if ct > 0 and ct + C.lat > W + EPS then return true end
    end
  end
  if k == 'lifeTap' and P.noBoss then return true end
  if P.small then
    if k == 'baneOfDoom' and (R < 60 or SAFE * (P.prior or huge) < 60 or P.plain) then return true end   -- the first guess too; never on a normal mob
    if k == 'baneOfAgony' and R < 10 then return true end       -- its first ticks are its weakest (the sim's own rule without the end check: 12 s)
    if k == 'curseOfElements' and P.noRaid and not H.coeWorth(C, P, S, R) then return true end
  end
  return false
end
-- The target dies before the filler's cast would end (R below its cast time, a channel's first tick): an instant that still
-- lands - Shadowburn (a Soul Shard), Death Coil, Conflagrate (your Immolate on it) - else a low-rank Shadow Bolt, else Searing Pain if its cast ends in
-- time. Nothing of these: nil, true (the bar says so).
local FINISH = { 'shadowburn', 'deathCoil', 'conflagrate', 'shadowBolt', 'searingPain' }
function H.finisher(C, P, S)
  if P.unknown then return nil end
  local R = castWindow(P, S)
  if R == huge then return nil end
  local f = H.filler(C, P, S)
  local fs = f and C.SPELLS[f]
  if not fs then return nil end
  local need = (fs.kind == 'channel' and (fs.tickEvery or 0) or H.castTime(C, P, f)) + C.lat
  if not (R < need - EPS) then return nil end
  for i = 1, #FINISH do
    local k = FINISH[i]
    local e = C.tbl[k]
    if k == 'shadowBolt' and f ~= 'shadowBoltMax' then e = nil end   -- the shorter low rank below the big one (sim v289)
    if e and S.ready(k) and P.mana >= e.cost and not refused(S, k) and H.castTime(C, P, k) + C.lat <= R + EPS then return k end
  end
  return nil, true
end
-- Bane of Doom skipped by the helper: the "bane" line casts Bane of Agony instead, by the same rule as in the sim.
local function agonyInstead(C, P, S)
  if not S.has('baneOfAgony') or S.dotLeft('baneOfAgony') > 0 then return nil end
  local w = S.dotWorth('baneOfAgony')
  if w == nil then w = S.remaining >= 12 end
  return w and 'baneOfAgony' or nil
end

-- The spell the priority list casts at P.t (as the sim's pickAction and decide): its key and its place in the list (nil
-- for a finisher), and as third value true when nothing lands before the target dies.
-- excludeFrom: only actions above that place (a channel is cut for those).
function H.decide(C, P, S, excludeFrom)
  H.sync(S, P)
  local key, idx
  if not excludeFrom then
    local fin, late = H.finisher(C, P, S)
    if fin then return fin, nil end
    if late then return nil, nil, true end
  end
  for i = 1, #C.rot do
    if excludeFrom and i >= excludeFrom then return nil end
    local a = C.acts[i]
    if a then
      S.nextTarget = 0; S.actionIndex = i
      local ok, k = pcall(a.pick, S)
      if ok and k and sub(k, 1, 5) ~= 'swap:' and C.tbl[k] and not (a.rule and refused(S, k)) then
        if k == 'baneOfDoom' and C.rot[i] == 'bane' and H.veto(C, P, S, k) then k = agonyInstead(C, P, S) end
        if k and not H.veto(C, P, S, k) then key, idx = k, i; break end
      end
    end
  end
  if not key then return nil end
  if key ~= 'lifeTap' and P.mana < C.tbl[key].cost then
    if C.stats.maxMana < C.tbl[key].cost then return nil end
    key = 'lifeTap'                                             -- out of mana for it: Life Tap first, as the sim does
  end
  return key, idx
end

-- "Pop cooldowns": a cooldown timeline of a website code ('custom') goes by the rule for what is not placed, 'doom' (placed
-- uses are not followed here).
local function doomRule(C)
  local pol = C.cfg.options.activesPolicy or 'pull'
  return pol == 'doom' or pol == 'custom'
end
-- When the racial, the Spellblasting potion and "with cooldowns" trinkets may be used ("Pop cooldowns", Raid setup).
-- fill: the spell comes from a filler of the priority (true / false; nil: not known). A build that never casts Bane of Doom
-- opens them right before its first filler, once the DoTs and the curse are up (sim v212). The sim's wait of Blood Fury /
-- Power Infusion for an Amplify Curse Bane of Agony is not followed here (the helper does not track Amplify Curse).
function H.activesOpen(C, P, S, key, fill)
  if P.actOpen then return true end
  local pol = C.cfg.options.activesPolicy or 'pull'
  local open
  if pol == 'execute' then open = S.targetHpPct < C.cfg.fight.executePct
  elseif doomRule(C) and P.small then open = true             -- not a raid boss: Bane of Doom is not cast there, nothing to wait for
  elseif doomRule(C) then
    local d = P.dots.baneOfDoom
    if not d or d <= P.t + EPS then
      if P.doomSeen then open = true
      elseif C.castsDoom then open = (P.dots.baneOfAgony or 0) > P.t + EPS
      else open = fill ~= false end
    else
      local toBoom = d - P.t
      open = toBoom > S.remaining or toBoom <= H.occupies(C, P, key) + EPS
    end
  else open = true end
  if not P.small then P.actOpen = open end                      -- an add opens them for itself only, never for the boss
  return open
end
-- Waiting for Bane of Doom to explode (sim v234): not for a cooldown that would lose more than a quarter of a use before the
-- expected end of the fight. Its first use is then right before the first filler cast. cd / duration: the cooldown's own (no
-- duration: one use counts as 1 s). The expected end: now + the seconds the boss has left (worked out from its health; as long
-- as that is not known, the fight length of Raid setup).
function H.waitLoses(C, P, S, fill, cd, duration)
  if not (doomRule(C) and C.castsDoom) or fill == false or not cd or cd <= 0 then return false end
  local w = (duration and duration ~= 0) and duration or 1
  local E, d = P.t + S.remaining, P.dots.baneOfDoom
  local function upTime(t)
    local s = 0
    while t < E do s = s + min(w, E - t); t = t + cd end
    return s
  end
  return upTime(P.t) - upTime((d and d > P.t + EPS) and d or P.t + C.SPELLS.baneOfDoom.duration) > w / 4 + EPS
end
-- The first Bane of Doom explodes within the global cooldown of the spell now, before the end of the fight, and the
-- cooldowns still wait for it ("Pop cooldowns": "When Bane of Doom explodes"; not with a cooldown timeline of a code). The
-- sim then uses them right before that spell, a Life Tap or a curse too (sim v237: before, they came just after it).
function H.boomInGcd(C, P, S)
  if (C.cfg.options.activesPolicy or 'pull') ~= 'doom' or P.actOpen then return false end
  local d = P.dots.baneOfDoom
  if not d or d <= P.t + EPS then return false end
  local toBoom = d - P.t
  return toBoom <= S.remaining and toBoom <= H.gcd(C, P) + EPS
end
-- What to use together with the next spell: cooldowns before a damaging cast, mana items once their mana is missing.
function H.extras(C, P, S, key, idx)
  local out = {}
  local miss = C.stats.maxMana - P.mana
  for i = 1, #C.items do
    local it = C.items[i]
    if it.mana and it.have ~= false and miss >= it.mana and not ((P.cds['cd:' .. it.cdGroup] or 0) > P.t + EPS) then
      out[#out + 1] = { item = it.id, label = it.name }
    end
  end
  for i = 1, #C.trinkets do
    local x = C.trinkets[i]
    local u = x.fx.use
    if u and u.kind == 'mana' and ((C.cfg.options.trinketUse or {})[x.slot] or 'cds') ~= 'never' and miss >= u.amount * WL.fxMult(C.cfg, u) and not ((P.cds['tr:' .. x.slot] or 0) > P.t + EPS) then
      out[#out + 1] = { item = x.id, label = x.fx.name }
    end
  end
  local s = C.SPELLS[key]
  local fill = nil
  if not s or s.kind == 'utility' or key == 'lifeTap' or P.mana < C.tbl[key].cost then
    -- cooldowns go before damaging casts only, but with "When Bane of Doom explodes" (sim v237) also before a Life Tap or a
    -- curse whose global cooldown the explosion falls in (as no filler: Eureka! still waits for one)
    if not (s and H.boomInGcd(C, P, S)) then return out end
    fill = false
  elseif C.hasFill then local a = idx and C.acts[idx]; fill = (a and (a.filler or a.preFiller)) and true or false end
  local open = H.activesOpen(C, P, S, key, fill)
  local function may(cd, duration) return open or H.waitLoses(C, P, S, fill, cd, duration) end   -- each by its own cooldown
  local r = C.racial
  if r and S.ready('racial') then
    local ok
    if r.dmgPct and doomRule(C) then ok = fill ~= false                                       -- Eureka!: before a filler, not at the Doom explosion
    else ok = may(r.cd, r.duration) or (r.hastePct and doomRule(C) and not C.castsDoom) end   -- Berserking: still on the pull
    if ok and r.dmgPct then local len = s.kind == 'channel' and s.duration or H.castTime(C, P, key); ok = (s.kind == 'direct' or s.kind == 'channel') and len >= 1.4 end
    if ok then out[#out + 1] = { spell = r.id, label = r.name } end
  end
  for i = 1, #C.items do
    local it = C.items[i]
    if it.sp and it.have ~= false and not ((P.cds['cd:' .. it.cdGroup] or 0) > P.t + EPS) and may(it.cd, it.spDur) then out[#out + 1] = { item = it.id, label = it.name } end
  end
  for i = 1, #C.trinkets do
    local x = C.trinkets[i]
    local u = x.fx.use
    local pol = ((C.cfg.options.trinketUse or {})[x.slot]) or 'cds'
    if u and u.kind ~= 'mana' and pol ~= 'never' and not WL.itemSummonOff(C.cfg, u) and WL.fxOn(C.cfg, u) and not (u.range and (C.useDist or 0) > 0 and u.range < C.useDist)
      and not ((P.cds['tr:' .. x.slot] or 0) > P.t + EPS) then   -- as the sim: a summon only with Count item summons on, nothing out of its reach at Raid setup's distance
      local ok = pol == 'ready' or (pol == 'cds' and may(u.cd, u.duration)) or (pol == 'execute' and S.targetHpPct < C.cfg.fight.executePct)
      if ok then out[#out + 1] = { item = x.id, label = x.fx.name } end
    end
  end
  return out
end

-- ---------------------------------------------------------------------------------------------------------------------
-- what the game tells
-- ---------------------------------------------------------------------------------------------------------------------
local function inRaid()
  local inInst, kind = call(IsInInstance)
  return inInst == true and kind == 'raid', kind
end
function H.isBoss(u)
  local e = call(UnitExists, u)
  if not e then return false end
  local dead = call(UnitIsDead, u)
  if dead then return false end
  local c = call(UnitClassification, u)
  if c == 'worldboss' then return true end
  return call(UnitIsBossMob, u) == true
end
-- A unit you can fight: it is there, you can attack it, it is not dead.
function H.attackable(u)
  if not call(UnitExists, u) or call(UnitIsDead, u) then return false end
  return call(UnitCanAttack, 'player', u) == true
end
-- The unit to follow. Everywhere: your target if you can attack it, else the first boss frame unit there is. Raid bosses
-- only (Options): the target if it is a boss, else the first boss frame unit in a raid or boss encounter; nothing in a
-- 5-player dungeon.
function H.targetUnit()
  if H.everywhere() then
    if H.attackable('target') then return 'target' end
    for i = 1, 5 do local u = 'boss' .. i; if H.attackable(u) then return u end end
    return nil
  end
  local raid, kind = inRaid()
  if kind == 'party' then return nil end
  if H.isBoss('target') then return 'target' end
  for i = 1, 5 do local u = 'boss' .. i; if (H.encounter or raid) and call(UnitExists, u) then return u end end
  return nil
end
local function guidOf(u)
  local g = u and call(UnitGUID, u)
  return type(g) == 'string' and g or nil
end

function H.keyOf(spellID)
  local C = H.ctx
  if not C or type(spellID) ~= 'number' or isSecret(spellID) then return nil end
  local k = C.byId[spellID]
  if k then return k end
  local n = spellName(spellID)
  return n and C.byName[n] or nil
end

-- Another unit to follow (or the same one come back at full health): its health is watched anew, and your DoTs, Curse of
-- the Elements and Improved Shadow Bolt are those on it - read from its debuffs at once where the game shows them; if it
-- hides them, those you put on that same unit before (known by its GUID) that still run, else none. On a unit you had before
-- the cooldowns wait or not as they did; a raid boss also keeps its health samples, first look and last good rate (the raid goes
-- on hitting it while you look away; nobody may have touched another mob meanwhile, so that one is watched anew).
-- What the last target showed: the damage per second it took (all of you together), once it was watched 3 s or more and
-- its health is a number. Kept as a running mean per group size (H.prior uses it for the next target).
function H.learn(F, now)
  local f = F.first
  if not (f and F.hpKnown and F.hpAbs and not F.pctOnly and F.hpPct and F.hpPct > EPS) then return end
  local dt, lost = (F.lastHpAt or now) - f.t, f.p - F.hpPct
  if dt < 3 or lost <= 1 then return end
  local dps = lost / 100 * (F.hpAbs * 100 / F.hpPct) / dt
  local n = num(GetNumGroupMembers) or 0
  local L = H.learned
  if L and L.n == n then L.dps = 0.5 * L.dps + 0.5 * dps else H.learned = { n = n, dps = dps } end
end
function H.retarget(F, now, u, guid, fresh)
  H.learn(F, now)
  local b, o = F.buffs, nil
  if F.guid then
    F.dotsBy[F.guid] = { dots = F.dots, sent = F.sent, buffs = { coe = b.coe, coex = b.coex, isb = b.isb, brand = b.brand }, coeMine = F.coeMine, brandCharges = F.brandCharges,
                         watch = F.raidBoss and F.hpPct and { samples = F.samples, first = F.first, seen = F.seen, hpPct = F.hpPct, good = F.good } or nil, actOpen = F.actOpen, doomSeen = F.doomSeen }
  end
  if not fresh then
    o = guid and F.dotsBy[guid] or nil
    if guid then F.actOpen, F.doomSeen = o and o.actOpen, o and o.doomSeen end   -- without a GUID it cannot be told from the last one: as they were
  end
  if guid then F.dotsBy[guid] = nil end                         -- it is the one in F from here on
  local ob = o and o.buffs or {}
  F.dots, F.sent = o and o.dots or {}, o and o.sent or {}
  b.isb, b.coex, b.brand = ob.isb, ob.coex, ob.brand
  if not F.coeOther then b.coe = ob.coe end
  F.coeMine, F.brandCharges = o and o.coeMine, o and o.brandCharges or 0
  local w = o and o.watch or nil
  F.unit, F.guid, F.seen, F.samples, F.first, F.good = u, guid, w and w.seen or now, w and w.samples or {}, w and w.first, w and w.good
  F.hpPct = w and w.hpPct
  F.hpKnown = w ~= nil
end
-- The unit's health, kept as samples over the last 20 seconds, and what kind of fight it is.
function H.sample(F, now)
  local u = H.targetUnit()
  local guid = guidOf(u)
  local same
  if guid and F.guid then same = guid == F.guid else same = u == F.unit and not F.switched end
  if not same then H.retarget(F, now, u, guid) end
  F.unit, F.switched = u, nil                                   -- the same boss can be another unit now (a friend targeted: boss1)
  local raid = inRaid()
  F.inRaid = raid
  F.unitBoss = u ~= nil and H.isBoss(u)
  F.unitClass = u and call(UnitClassification, u) or nil
  F.boss = H.encounter ~= nil or F.unitBoss                     -- a boss fight (Life Tap as the list says)
  -- a raid boss: its time to kill as since the start (the fight length first); no unit to follow in a boss encounter too
  F.raidBoss = (F.unitBoss and (raid or F.unitClass == 'worldboss')) or (u == nil and H.encounter ~= nil and raid)
  local hp, mx = u and num(UnitHealth, u), u and num(UnitHealthMax, u)
  if not (hp and mx and mx > 0) then F.hpKnown = false; return end
  local pct = 100 * hp / mx
  if F.hpKnown and F.hpPct and pct > F.hpPct + JUMP then H.retarget(F, now, u, guid, true) end
  F.hpKnown, F.hpPct, F.hpAbs, F.lastHpAt = true, pct, hp, now
  F.pctOnly = mx == 100                                         -- assumption: a maximum of exactly 100 = the game gives percent only
  local s = F.samples
  if not F.first then F.first = { t = now, p = pct } end
  local last = s[#s]
  if not last or now - last.t >= 0.2 then s[#s + 1] = { t = now, p = pct } end
  while #s > 2 and now - s[1].t > WINDOW do table.remove(s, 1) end
end
-- Health lost per second (least squares over the samples; from: only those from that time on): the slope in percent per
-- second (negative), and the span.
function H.slope(s, from)
  local n, i0 = #s, 1
  if from then while i0 <= n and s[i0].t < from do i0 = i0 + 1 end end
  local m = n - i0 + 1
  if m < 3 then return nil, 0 end
  local mt, mp = 0, 0
  for i = i0, n do mt = mt + s[i].t; mp = mp + s[i].p end
  mt, mp = mt / m, mp / m
  local a, b = 0, 0
  for i = i0, n do local dt = s[i].t - mt; a = a + dt * (s[i].p - mp); b = b + dt * dt end
  if b <= EPS then return nil, 0 end
  return a / b, s[n].t - s[i0].t
end

-- Your DPS as the sim plays your character (two 60-second fights), for the first guess of how long a target lives. Worked
-- out again only when the build, your talents, your demon or your numbers change (a few milliseconds).
function H.dpsOf(C)
  if C.dps ~= nil then return C.dps or nil end
  local st = C.stats
  local key = table.concat({ tostring(C.title), table.concat(C.rot, ','), tostring(C.race), floor(st.sp or 0), floor((st.critPct or 0) * 10),
                             floor((st.hitPct or 0) * 10), floor((st.hastePct or 0) * 10), floor(st.maxMana or 0),
                             WL.buildKey(C.build) }, ':')      -- the talents and the demon (asked once for each H.context)
  local c = H.dpsCache
  if not (c and c.key == key) then
    local sum, n = 0, 0
    for i = 1, 2 do
      local fc = WL.copy(C.cfg); fc.fight.seed = 4242 + i
      local ok, res = pcall(WL.simulateOnce, C.build, C.race, fc, { duration = 60, stats = C.stats, table = C.tbl })
      if ok and type(res) == 'table' and type(res.dps) == 'number' and res.dps > 0 then sum = sum + res.dps; n = n + 1 end
    end
    c = { key = key, dps = n > 0 and sum / n or false }
    H.dpsCache = c
  end
  C.dps = c.dps
  return c.dps or nil
end
-- How many players' worth of damage the target takes (assumption): 1 alone, else 60% of the group (tanks and healers deal
-- little): 3 in a group of 5, 24 in a raid of 40.
function H.groupShare()
  local n = num(GetNumGroupMembers) or 0
  if n <= 1 then return 1 end
  return max(1, 0.6 * n)
end
-- The first guess of the seconds a target has left, before its health has been seen going down (assumptions, not yet
-- seen in the game): with its health as a number, that health / the damage per second the targets before it took in the
-- same group size (H.learn), else / (your DPS from the sim x the group's share); with a
-- percentage only, by its kind, for one player alone - normal 15 s, elite 45 s, rare 30 s, rare elite 90 s, a boss 240 s -
-- divided by the group's share and cut by the health it has left.
local SOLO_S = { normal = 15, minus = 8, trivial = 8, elite = 45, rare = 30, rareelite = 90, worldboss = 240 }
function H.prior(C, F)
  local g = H.groupShare()
  local d, L = H.dpsOf(C), H.learned
  if F.hpKnown and F.hpAbs and not F.pctOnly then
    if L and L.n == (num(GetNumGroupMembers) or 0) and L.dps > 0 then return F.hpAbs / L.dps, true end   -- as fast as the targets before it died
    if d then return F.hpAbs / (d * g) end
  end
  local base = SOLO_S[F.unitClass or 'normal'] or 15
  if F.unitBoss then base = max(base, 240) end
  return base / g * (F.hpKnown and F.hpPct or 100) / 100
end
-- How fast the target loses health, in percent per second: the mean of the rate since it was first seen and the slope of
-- the last clamp(half the time it was watched, 3, 20) seconds (a slope that goes up counts as 0). nil while neither says
-- it goes down (or before a second of it).
function H.rate(F, now, watched)
  local win = max(3, min(WINDOW, 0.5 * watched))
  local sl, span = H.slope(F.samples, now - win)
  local f = F.first
  local since = (f and now - f.t >= 1) and (f.p - F.hpPct) / (now - f.t) or nil
  if not (sl and span >= 1) then return (since and since > 1e-4) and since or nil end
  local r = max(0, -sl)
  if since then r = (r + max(0, since)) / 2 end
  return r > 1e-4 and r or nil
end
-- A raid boss whose health does not tell right now (just targeted, or it stands still): seconds left at the mean rate since you
-- first saw it (6 s or more), else at its last good rate, else what is left of the fight length - never less than its health's
-- share of that length, so a fight that lasts longer than Raid setup says does not count as over. Second result: that mean rate
-- (percent a second; 0: none).
function H.steadyLeft(F, now, dur, t)
  local f = F.first
  local avg = (f and now - f.t >= 6) and max(0, f.p - F.hpPct) / (now - f.t) or 0
  local rate = avg > 1e-3 and avg or F.good
  if rate then return min(3600, F.hpPct / rate), avg end
  return max(dur - t, dur * F.hpPct / 100), avg
end
-- Seconds the target has left, the health now, the slope (percent a second), and whether it comes from the target's health.
-- A raid boss (and a boss encounter with nothing to follow): the slope over the last 20 s, the first 6 s of it leaning on
-- steadyLeft below; without its health only the fight length of the Fight tab is known.
-- Anything else: health / a rate in which the first guess's rate (health / H.prior) weighs TAU / (TAU + seconds watched)
-- and the measured rate (H.rate) the rest; health not going down: the first guess. Without its health: the first guess less the time watched
-- (never below half of it), in grey.
function H.timeToKill(C, F, now)
  if F.raidBoss then
    local dur = C.cfg.fight.duration
    local t = now - F.t0
    if F.hpKnown then
      local steady, avg = H.steadyLeft(F, now, dur, t)
      local sl, span = H.slope(F.samples)
      if sl and sl < -max(1e-4, 0.1 * avg) and span >= 2 then   -- slower than a tenth of its mean: it stands still
        if span >= 6 then F.good = -sl end
        local ttk = min(3600, F.hpPct / -sl)
        local w = min(1, span / 6)
        return w * ttk + (1 - w) * steady, F.hpPct, sl, true
      end
      return steady, F.hpPct, -F.hpPct / max(1, steady), true
    end
    return max(0, dur - t), 100 * (1 - min(t, dur) / dur), -100 / dur, false
  end
  local watched = max(0, now - (F.seen or now))
  local pr, learned = H.prior(C, F)
  F.prior = pr
  if not F.hpKnown then
    local left = max(pr - watched, pr / 2)
    return left, 100 * left / max(EPS, pr), -100 / max(1, pr), false
  end
  local ttk = pr
  local r = H.rate(F, now, watched)
  if r then                                                     -- blended as rates: one slow moment does not make it last forever
    local tau = learned and TAU_LEARNED or TAU
    local w = tau / (tau + watched)
    ttk = F.hpPct / (w * F.hpPct / max(EPS, pr) + (1 - w) * r)
  end
  ttk = min(3600, max(0, ttk))
  return ttk, F.hpPct, -F.hpPct / max(0.1, ttk), true
end

-- The auras of a unit as the game lists them (the list your buff frame and the target frame show): name, spell id, end
-- time, yours or not (mine: true / false; nil when the game does not say who cast it). "From a player or a player's pet" is
-- true for every other Warlock's DoT too, so only its "no" says something. nil only if the game hides them from addons right
-- now (a field comes back hidden).
local function scanAuras(unit, filter)
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return nil end
  local out = {}
  for i = 1, 40 do
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, filter)
    if not ok or isSecret(a) then return nil end
    if type(a) ~= 'table' then break end
    local name, exp, id, src, own = a.name, a.expirationTime, a.spellId, a.sourceUnit, a.isFromPlayerOrPlayerPet
    if isSecret(name) or isSecret(exp) or isSecret(id) then return nil end
    local mine
    if type(src) == 'string' and not isSecret(src) then mine = src == 'player' or src == 'pet'
    elseif not isSecret(own) and own == false then mine = false end
    out[#out + 1] = { name = name, id = id, exp = type(exp) == 'number' and exp or 0, mine = mine }
  end
  return out
end
H.scanAuras = scanAuras
-- Shadow Trance and Decimation among your own buffs: whether the game shows your buffs, then the game time each ends (nil: not on you).
local function ownBuffs(now)
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return false end
  local tn, dn, trance, dec = spellName(SHADOW_TRANCE), spellName(DECIMATION), nil, nil
  for i = 1, 40 do
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, 'player', i, 'HELPFUL')
    if not ok or isSecret(a) then return false end
    if type(a) ~= 'table' then break end
    local name, exp, id = a.name, a.expirationTime, a.spellId
    if isSecret(name) or isSecret(exp) or isSecret(id) then return false end
    local ends = type(exp) == 'number' and exp > 0 and exp or nil
    if id == SHADOW_TRANCE or (tn and name == tn) then trance = ends or now + 10
    elseif id == DECIMATION or (dn and name == dn and ends and id ~= DECIMATION_TALENT) then dec = ends or now + DECIMATION_S end
  end
  return true, trance, dec
end
-- The cast time the game gives for a spell of yours right now (s), or nil.
local function gameCast(C, k)
  local info = call(C_Spell and C_Spell.GetSpellInfo, C.SPELLS[k].id)
  local ct = type(info) == 'table' and info.castTime
  if type(ct) == 'number' and not isSecret(ct) then return ct / 1000 end
  return nil
end

-- Your buffs and the boss's debuffs, read from the game. Only if it hides them does the copy of the fight keep what it
-- worked out from your casts.
function H.readAuras(C, F, now)
  local t0 = F.t0
  -- Shadow Trance and Decimation: your buffs; else the cast time of Shadow Bolt (0 while Shadow Trance is up) and of Soul Fire
  -- (shorter while Decimation is up: a resisted Searing Pain gives none). Decimation is only looked for where it can be up.
  local nf = C.tbl.shadowBolt and WL.talentValue(C.build, 'nightfall') ~= 0
  local dm = C.tbl.soulFire and WL.talentValue(C.build, 'decimation') ~= 0
    and (F.buffs.decimation ~= nil or not F.hpKnown or F.hpPct < C.cfg.fight.executePct)
  if nf or dm then
    local shown, trance, dec = ownBuffs(now)
    if shown then
      if nf then F.buffs.shadowTrance = trance and trance - t0 or nil end
      if dm then F.buffs.decimation = dec and dec - t0 or nil end
    else
      local ct = nf and gameCast(C, 'shadowBolt')
      if ct == 0 then F.buffs.shadowTrance = F.buffs.shadowTrance or (now - t0 + 10) elseif ct then F.buffs.shadowTrance = nil end
      ct = F.buffs.decimation and dm and gameCast(C, 'soulFire')
      if ct and ct > C.tbl.soulFire.cast / H.haste(C, F) * (1 - WL.talentValue(C.build, 'decimation', 'sfCastRedPct') / 200) then F.buffs.decimation = nil end
    end
  end
  -- the boss's debuffs: your DoTs, Improved Shadow Bolt, Curse of the Elements
  local list = F.unit and scanAuras(F.unit, 'HARMFUL')
  F.auraSeen = list ~= nil
  if not list then return end
  -- your DoTs only: another Warlock's do not count. Where the game does not say whose one is, it is yours when it ends as your
  -- own last cast on this target does. Curse of the Elements, Curse of Exhaustion and Improved Shadow Bolt: anyone's.
  local found, isbName, brandName, coeMine = {}, spellName(17800), spellName(BRAND), nil
  for i = 1, #list do
    local a = list[i]
    local k, e = C.byId[a.id] or C.byName[a.name], a.exp - t0
    if a.id == 17800 or (isbName and a.name == isbName) then k = 'isb' elseif a.id == BRAND or (brandName and a.name == brandName) then k = 'brand' end
    if k == 'curseOfElements' or k == 'curseOfExhaustion' or k == 'isb' then
      found[k] = max(e, found[k] or e)
      if k == 'curseOfElements' and a.mine ~= nil then coeMine = coeMine or a.mine end
    elseif k == 'brand' then if a.mine ~= false then found.brand = e end
    elseif k and (a.mine or (a.mine == nil and F.sent[k] and math.abs(F.sent[k] - e) <= 2)) then found[k] = e end
  end
  for k, s in pairs(C.SPELLS) do
    if (s.kind == 'dot' or s.kind == 'hybrid') and C.tbl[k] then F.dots[k] = found[k] end
  end
  if found.curseOfElements then F.buffs.coe = found.curseOfElements elseif not (C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on) then F.buffs.coe = nil end
  if not found.curseOfElements then F.coeMine = nil elseif coeMine ~= nil then F.coeMine = coeMine or nil end
  F.buffs.coex = found.curseOfExhaustion
  if WL.talentValue(C.build, 'improvedShadowBolt') ~= 0 then F.isbSeen = true; F.buffs.isb = found.isb end
  -- Demonic Brand goes when your demon has spent its charges. Its debuff is trusted to be missing once it was seen.
  if found.brand then H.brandShown = true; F.buffs.brand = found.brand; F.brandCharges = max(1, F.brandCharges)
  elseif H.brandShown then F.buffs.brand = nil end
end

function H.readCooldown(F, k, id)
  local cd = id and call(C_Spell and C_Spell.GetSpellCooldown, id)
  if type(cd) ~= 'table' then return end
  local st, d = cd.startTime, cd.duration
  if type(st) == 'number' and type(d) == 'number' and not isSecret(st) and not isSecret(d) then F.cds[k] = (st > 0 and d > 1.5) and st + d - F.t0 or nil end
end
function H.readGame(C, F, now)
  local t = now - F.t0
  local mana = num(UnitPower, 'player', 0)
  if mana then F.mana = mana; F.manaReal = true
  else                                                          -- hidden: regeneration as in the sim (mp5 always, Spirit outside the 5-second rule)
    F.manaReal = false
    local dt = max(0, now - (F.lastRead or now))
    local cb, st = C.cfg.combat, C.stats
    local reg = (st.mp5 or 0) / 5
    if (cb.fsrSeconds or 0) > 0 and t > F.lastSpend + cb.fsrSeconds then reg = reg + WL.spiritRegen2s(cb, st.spi) / 2 end
    F.mana = min(st.maxMana, F.mana + reg * dt)
  end
  F.lastRead = now
  local pm, pmx = num(UnitPower, 'pet', 0), num(UnitPowerMax, 'pet', 0)
  if not (pm and pmx and pmx > 0) then pm, pmx = nil, nil end   -- hidden, or no demon out
  F.petMana, F.petMax, F.petManaPct = pm, pmx, pm and 100 * pm / pmx or nil
  F.shards = num(C_Item and C_Item.GetItemCount, SOUL_SHARD) or huge
  for i = 1, #C.items do
    local it = C.items[i]
    local n = num(C_Item and C_Item.GetItemCount, it.id)
    if n ~= nil then it.have = n > 0 end
    local st, d = call(C_Container and C_Container.GetItemCooldown, it.id)
    if type(st) == 'number' and type(d) == 'number' then F.cds['cd:' .. it.cdGroup] = (st > 0 and d > 1.5) and st + d - F.t0 or nil end
  end
  for i = 1, #C.trinkets do
    local x = C.trinkets[i]
    local inv = WL.useSlotInv(x.slot)                           -- a trinket, or other worn gear with a use (Book of the Dead, Cloak of Fire)
    local st, d
    if inv then st, d = call(GetInventoryItemCooldown, 'player', inv) end
    if type(st) == 'number' and type(d) == 'number' then F.cds['tr:' .. x.slot] = (st > 0 and d > 1.5) and st + d - F.t0 or nil end
  end
  -- your spells' own cooldowns (Death Coil, Shadowburn, Conflagrate, Soul Fire, the racial), where the game shows them; the
  -- global cooldown (1.5 s or less) is not one
  for k, e in pairs(C.tbl) do
    if e.cd and e.cd > 0 then H.readCooldown(F, k, C.SPELLS[k] and C.SPELLS[k].id) end
  end
  if C.racial then H.readCooldown(F, 'racial', C.racial.id) end
  H.sample(F, now)                                              -- first: on another target its debuffs are read at once
  H.readAuras(C, F, now)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the fight: start, your casts, the plan
-- ---------------------------------------------------------------------------------------------------------------------
function H.startFight(now, t0)
  local C, err = H.context()
  H.ctx, H.err = C, err
  local dur = C and C.cfg.fight.duration or 180
  local F = { t0 = t0 or now, dots = {}, sent = {}, cds = {}, buffs = {}, samples = {}, tapMana = 0, lastSpend = -huge, gcdUntil = 0, brandCharges = 0, shards = huge,
              t = 0, now = 0, rNow = dur, hpNow = 100, slope = -100 / dur }
  F.t = now - F.t0
  F.mana = (C and num(UnitPower, 'player', 0)) or (C and C.stats.maxMana) or 0
  F.manaStart = F.mana                                          -- what you really start with (Life Tap by need)
  if C and C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on then F.buffs.coe = huge; F.coeOther = true end
  F.dotsBy, F.seen = {}, now                                    -- what belongs to each unit you had as a target (by GUID: H.retarget)
  for k, t in pairs(H.keptCds or {}) do if t > now then F.cds[k] = t - F.t0 end end
  F.unit = H.targetUnit(); F.guid = guidOf(F.unit)
  H.F = F
  H.casts = {}
  return F
end
-- A boss is pulled while you still fight something else (its trash): a new fight from here on - its time, the health samples,
-- the mana you start with, the cooldowns that wait. What is still true stays: your DoTs, buffs, curses and spell cooldowns
-- (fight seconds: moved to the new start), and the cast that runs.
function H.restart(F, now)
  local d = now - F.t0
  local function shift(t) for k, e in pairs(t) do t[k] = e - d end end
  shift(F.dots); shift(F.sent); shift(F.buffs); shift(F.cds)
  for _, o in pairs(F.dotsBy) do
    shift(o.dots); shift(o.sent); shift(o.buffs)
    o.watch, o.actOpen, o.doomSeen = nil, nil, nil
  end
  F.t0, F.t, F.lastSpend = now, 0, F.lastSpend - d
  F.samples, F.first, F.good, F.seen = {}, nil, nil, now
  F.tapMana, F.manaStart = 0, F.mana
  F.actOpen, F.doomSeen = nil, (F.dots.baneOfDoom or 0) > 0 or nil
  H.casts = {}
end
-- Cooldowns stay over the end of a fight (the next pack of trash): kept as game time.
function H.endFight()
  local F = H.F
  if F then
    H.learn(F, GetTime())
    local keep = {}
    for k, t in pairs(F.cds) do if t ~= huge then keep[k] = t + F.t0 end end
    H.keptCds = keep
  end
  H.F = nil
end

-- The place in the list of the channel you just started: what stands above it may cut it. A rule of the build's own has
-- no key of its own spell: it is the line the bar showed if that is a rule for this channel, else the action named like
-- the spell, else the lowest rule that casts it. (A line's "cast again on itself after its tick N" is not followed by the
-- helper - as for the Wrack action's own number: it lets a channel run out unless something above it is ready.)
function H.channelLine(C, k)
  local i = H.view and H.view.idx
  local a = i and C.acts[i]
  if a and a.rule and a.rule.spell == k and H.view.keys[1] == k then return i end
  i = indexOf(C.rot, k)
  if i then return i end
  for j = #C.rot, 1, -1 do a = C.acts[j]; if a and a.rule and a.rule.spell == k then return j end end
  return #C.rot + 1
end

function H.onCast(event, unit, castGUID, spellID)
  if unit ~= 'player' then return end
  local now = GetTime()
  -- The opener comes before the game says you are in combat: a spell of yours that lands on what the helper follows
  -- (anything you can attack; with "raid bosses only", a raid boss) starts the fight.
  if not H.F and event == 'UNIT_SPELLCAST_SUCCEEDED' and H.enabled() and H.ctx and H.keyOf(spellID) and H.targetUnit() then H.startFight(now) end
  local F, C = H.F, H.ctx
  if not F or not C then return end
  F.t = now - F.t0
  local k = H.keyOf(spellID)
  if event == 'UNIT_SPELLCAST_START' then
    if not k then return end
    local _, _, _, _, endMs = call(UnitCastingInfo, 'player')
    F.cast = { key = k, guid = castGUID, finish = type(endMs) == 'number' and endMs / 1000 or now + H.castTime(C, F, k) }
    F.gcdUntil = now + H.gcd(C, F)
  elseif event == 'UNIT_SPELLCAST_CHANNEL_START' then
    if not k then return end
    local _, _, _, _, endMs = call(UnitChannelInfo, 'player')
    local s = C.SPELLS[k]
    F.channel = { key = k, finish = type(endMs) == 'number' and endMs / 1000 or now + (s and s.duration or 0), idx = H.channelLine(C, k) }
  elseif event == 'UNIT_SPELLCAST_CHANNEL_STOP' then
    F.channel = nil
  elseif event == 'UNIT_SPELLCAST_DELAYED' then                 -- pushed back by a hit: the cast ends later
    local _, _, _, _, endMs = call(UnitCastingInfo, 'player')
    if F.cast and type(endMs) == 'number' then F.cast.finish = endMs / 1000 end
  elseif event == 'UNIT_SPELLCAST_CHANNEL_UPDATE' then          -- a channel that was hit ends sooner
    local _, _, _, _, endMs = call(UnitChannelInfo, 'player')
    if F.channel and type(endMs) == 'number' then F.channel.finish = endMs / 1000 end
  elseif event == 'UNIT_SPELLCAST_STOP' or event == 'UNIT_SPELLCAST_FAILED' or event == 'UNIT_SPELLCAST_INTERRUPTED' then
    if F.cast and (castGUID == nil or F.cast.guid == nil or F.cast.guid == castGUID) then F.cast = nil end
  elseif event == 'UNIT_SPELLCAST_SUCCEEDED' then
    if not k then return end
    local wasCast = F.cast ~= nil and F.cast.key == k
    if wasCast then F.cast = nil
    elseif C.SPELLS[k] then F.gcdUntil = now + H.gcd(C, F) end    -- an instant (or a channel) starts the GCD now
    H.effects(C, F, k, now - F.t0)
    local s = C.SPELLS[k]
    if s and (s.kind == 'dot' or s.kind == 'hybrid') then       -- what your own casts say (H.readAuras)
      if s.bane then F.sent.baneOfAgony, F.sent.baneOfDoom = nil, nil end
      F.sent[k] = F.dots[k]
    end
    H.casts[#H.casts + 1] = { t = now - F.t0, key = k }
  end
end

-- The plan at `now`: the next spell, the two after it, what to use with it, and the time to kill.
function H.plan(now)
  local C, F = H.ctx, H.F
  local v = { keys = {}, extras = {}, title = C.title }
  local tNow = now - F.t0
  H.readGame(C, F, now)
  if not F.unit and not H.encounter then v.hint = 'Next target'; return v end   -- your target died (or is a friend): nothing to plan for
  local rNow, hpNow, slope, known = H.timeToKill(C, F, now)
  v.ttk, v.ttkKnown, v.hp, v.raidBoss = rNow, known, hpNow, F.raidBoss
  F.t, F.now, F.rNow, F.hpNow, F.slope = tNow, tNow, rNow, hpNow, slope
  local P = { t = tNow, now = tNow, rNow = rNow, hpNow = hpNow, slope = slope, mana = F.mana, tapMana = F.tapMana, manaStart = F.manaStart,
              dots = copyT(F.dots), cds = copyT(F.cds), buffs = copyT(F.buffs), brandCharges = F.brandCharges, shards = F.shards,
              lastSpend = F.lastSpend, actOpen = F.actOpen, doomSeen = F.doomSeen, isbSeen = F.isbSeen, coeMine = F.coeMine,
              petMana = C.petCost and F.petMana or nil, petMax = F.petMax, petManaPct = F.petManaPct }
  H.kindOf(P, F, known)
  local S = H.newS(C, P)
  P.share = H.ownShare(C, F, P, S)
  local free = max(tNow, F.gcdUntil - F.t0)
  if F.cast and F.cast.finish > now then                        -- the spell you are casting: counted as done when it ends
    local fin = F.cast.finish - F.t0
    P.t = fin; H.effects(C, P, F.cast.key, fin)
    free = max(free, fin)
  end
  if F.channel and F.channel.finish > now then                  -- a channel is cut when something above it is ready
    P.t = free
    local k = H.decide(C, P, S, F.channel.idx)
    if k then v.clip = true else free = max(free, F.channel.finish - F.t0) end
  end
  P.t = free
  v.wait = max(0, free - tNow)
  -- Nothing runs, you only have not pressed yet: for the list ("right after a cast", by the time since you last spent mana)
  -- that is the moment the global cooldown ended, not a running Wrack. Once the 5-second rule is over the real time counts.
  if v.wait <= 0 and not v.clip and tNow - P.lastSpend < (C.cfg.combat.fsrSeconds or 0) then P.lastSpend = max(P.lastSpend, tNow - H.gcd(C, P)) end
  local _, _, count = H.look()                                  -- no plan for spells the bar does not show
  for n = 1, count do
    local k, ki, late = H.decide(C, P, S)
    if not k then
      if n == 1 and late then v.hint = P.noBoss and 'Too late for a cast: next target' or 'Too late for a cast' end
      break
    end
    v.keys[n] = k
    if n == 1 then v.idx = ki; v.extras = H.extras(C, P, S, k, ki); F.actOpen = P.actOpen or F.actOpen end
    local s = C.SPELLS[k]
    local done = (k == 'lifeTap' or (s and s.kind == 'channel')) and P.t or P.t + H.castTime(C, P, k)
    local nextT = P.t + H.occupies(C, P, k) + C.lat
    H.effects(C, P, k, done)
    P.t = nextT
    if H.remaining(P, P.t) <= 0 then break end
  end
  return v
end

-- What kind of fight the plan is for (H.veto, H.dotWorth): not a raid boss, not a boss fight, outside a raid, the time to
-- kill not from the target's health.
function H.kindOf(P, F, known)
  P.small = not F.raidBoss or nil
  P.noBoss = not F.boss or nil
  P.noRaid = not F.inRaid or nil
  P.unknown = not known or nil
  P.prior = not F.raidBoss and F.prior or nil
  local c = F.unitClass
  P.plain = (not F.raidBoss and not F.unitBoss and (c == nil or c == 'normal' or c == 'minus' or c == 'trivial')) or nil
end
-- Your own share of the damage the target takes now (not a raid boss): your filler's damage per second against all it
-- loses; with its health in percent only, 1 / the group's share. A cast is only lost when the others (and your DoTs) kill
-- the target before it lands - alone, never: 1.
function H.ownShare(C, F, P, S)
  if F.raidBoss then return nil end
  local g = H.groupShare()
  if g <= 1 then return 1 end
  local rate = (F.hpPct or 100) / max(EPS, P.rNow)
  local mine
  if F.hpKnown and F.hpAbs and not F.pctOnly and F.hpPct > EPS then
    H.sync(S, P)
    local f = H.filler(C, P, S)
    mine = f and H.rateOf(C, P, f) * F.hpPct / F.hpAbs
  end
  return min(1, (mine or rate / g) / max(EPS, rate))
end
-- Before the pull: the precast spell (Fight tab), else the first spell of the fight - for the time your target is
-- expected to live (a raid boss: the fight length).
function H.prePull(now)
  local C = H.ctx
  local F = { t0 = now, dots = {}, sent = {}, cds = {}, buffs = {}, samples = {}, dotsBy = {}, tapMana = 0, lastSpend = -huge, gcdUntil = 0, brandCharges = 0, shards = huge,
              mana = num(UnitPower, 'player', 0) or C.stats.maxMana }
  F.manaStart = F.mana
  if C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on then F.buffs.coe = huge; F.coeOther = true end
  H.sample(F, now)
  local rNow, hpNow, slope, known = H.timeToKill(C, F, now)
  local v = { keys = {}, extras = {}, title = C.title, pre = true, ttk = rNow, ttkKnown = false, hp = hpNow }
  if C.precast then v.keys[1] = C.precast; return v end
  local P = { t = 0, now = 0, rNow = rNow, hpNow = hpNow, slope = slope, mana = F.mana, tapMana = 0, manaStart = F.manaStart,
              dots = F.dots, cds = F.cds, buffs = F.buffs, brandCharges = 0, shards = huge, lastSpend = -huge }
  H.kindOf(P, F, known)
  local S = H.newS(C, P)
  P.share = H.ownShare(C, F, P, S)
  local k = H.decide(C, P, S)
  v.keys[1] = k
  return v
end

-- ---------------------------------------------------------------------------------------------------------------------
-- watching: fights start and end, every tenth of a second a new plan
-- ---------------------------------------------------------------------------------------------------------------------
local function inCombat()
  local a = call(InCombatLockdown)
  if a then return true end
  return call(UnitAffectingCombat, 'player') == true
end

-- Your talents, gear or level changed (H.stale: when the game last said so): the helper plays the character as it was last read,
-- so it is read again - once, a second after the last of these reports (they come in bursts), never in combat, never while
-- you are dead, and not while a short buff is in your numbers (WL.waitToRead). Without a character nothing is read here
-- (Core.lua reads you after an update of the addon).
function H.reread()
  H.stale, H.askAt = nil, nil
  if WL.char and WL.doReadCharacter then pcall(WL.doReadCharacter, true) end
  H.preAt = nil                                                 -- the plan before the pull is made from it at once
end
-- Your demon came or went (H.demonAt: when to look): only the demon and the sacrifice are taken over, so no short buff is in
-- the way. With Demonic Sacrifice one that is out may be there to be sacrificed: it gets some seconds for that.
local SACRIFICE_S = 10
function H.petChanged(now)
  local ch = WL.char
  if not ch then return end
  local out, sacrifices = WL.demonOut(), ((ch.talents or {}).demonicSacrifice or 0) > 0
  if sacrifices then H.demonAt = now + (out and SACRIFICE_S or 1)
  elseif out and out ~= ch.pet then H.demonAt = now + 1 end     -- none out: away for a moment (you ride, it died)
end
-- What waits to be read, out of combat and alive.
function H.readings(now)
  H.outAt = H.outAt or now                                      -- out of combat since
  if not (H.stale or H.demonAt) or call(UnitIsDeadOrGhost, 'player') == true then return end
  if H.stale and now - H.stale >= 1 and now >= (H.askAt or 0) then
    if WL.waitToRead(now - H.outAt, now - max(H.outAt, H.stale)) <= 0 then H.reread() else H.askAt = now + 1 end
  end
  if H.demonAt and now >= H.demonAt then
    H.demonAt = nil
    local ok, new = pcall(WL.readDemon)
    if ok and new then H.preAt = nil end
  end
end

-- One look at the game: called ten times a second while the helper is on.
function H.tick(now)
  if not H.enabled() then H.F = nil; H.view = { keys = {}, extras = {} }; return H.view end
  local fighting = inCombat()
  if fighting or H.encounter then H.outAt = nil else H.readings(now) end
  local boss = H.encounter ~= nil or H.targetUnit() ~= nil      -- something to fight: any target you can attack (or a raid boss only)
  if H.F and not fighting and not H.encounter then H.endFight() end
  if not H.F and fighting and boss then H.startFight(now, H.encounter and H.encounter.start or nil) end
  local v
  if H.F then
    if H.ctx then v = H.plan(now) else v = { keys = {}, extras = {}, msg = H.err } end
    v.active = true
  elseif boss and not fighting then
    if not H.ctx or not H.preAt or now - H.preAt > 2 then H.ctx, H.err = H.context(); H.preAt = now end
    v = H.ctx and H.prePull(now) or { keys = {}, extras = {}, msg = H.err }
    v.active = true
  else
    v = { keys = {}, extras = {} }
  end
  H.view = v
  return v
end

-- ---------------------------------------------------------------------------------------------------------------------
-- key bindings: which key casts a spell (from your action bars), read out of combat
-- ---------------------------------------------------------------------------------------------------------------------
local BARS = { { 1, 'ACTIONBUTTON' }, { 61, 'MULTIACTIONBAR1BUTTON' }, { 49, 'MULTIACTIONBAR2BUTTON' }, { 25, 'MULTIACTIONBAR3BUTTON' },
               { 37, 'MULTIACTIONBAR4BUTTON' }, { 145, 'MULTIACTIONBAR5BUTTON' }, { 157, 'MULTIACTIONBAR6BUTTON' }, { 169, 'MULTIACTIONBAR7BUTTON' } }
local function shortKey(k)
  return (k:gsub('SHIFT%-', 'S'):gsub('CTRL%-', 'C'):gsub('ALT%-', 'A'):gsub('NUMPAD', 'N'):gsub('BUTTON', 'M'):gsub('MOUSEWHEELUP', 'WU'):gsub('MOUSEWHEELDOWN', 'WD'))
end
function H.readBindings()
  local map = {}
  if type(GetActionInfo) ~= 'function' or type(GetBindingKey) ~= 'function' then H.keys = map; return end
  for b = 1, #BARS do
    for i = 1, 12 do
      local slot = BARS[b][1] + i - 1
      local kind, id = call(GetActionInfo, slot)
      local name, sid
      if kind == 'spell' then name, sid = spellName(id), id
      elseif kind == 'macro' and type(GetMacroSpell) == 'function' then sid = call(GetMacroSpell, id); name = sid and spellName(sid)
      elseif kind == 'item' then name = 'item:' .. tostring(id) end
      local key = name and call(GetBindingKey, BARS[b][2] .. i)
      if name and type(key) == 'string' then
        if not map[name] then map[name] = shortKey(key) end
        if sid and not map[sid] then map[sid] = shortKey(key) end   -- by its spell id: every rank of a spell has its own
      end
    end
  end
  H.keys = map
end
function H.keyText(e)
  local map = H.keys or {}
  if e.item then return map['item:' .. tostring(e.item)] or '' end
  local id = e.spell
  if id and map[id] then return map[id] end
  if e.ids then for i = 1, #e.ids do if map[e.ids[i]] then return map[e.ids[i]] end end end   -- the highest rank you have on a bar
  if e.oneRank then return '' end                              -- the key of another rank would cast the wrong Shadow Bolt
  local n = id and spellName(id)
  return (n and map[n]) or ''
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the bar
-- ---------------------------------------------------------------------------------------------------------------------
local BAR
local function icon(e)
  if e.item then return call(C_Item and C_Item.GetItemIconByID, e.item) end
  return call(C_Spell and C_Spell.GetSpellTexture, e.spell)
end
-- trance: Shadow Trance is up, so a Shadow Bolt is cast at the build's Nightfall rank. The label names the rank when the
-- build casts another one than the highest (sim v238), so you know which one to press.
local function entryOf(C, k, trance)
  local s = C and C.SPELLS[k]
  if s and trance and s.nf then s = s.nf end
  local rank = (s and s.rankPicked and s.rank) and (' (Rank ' .. s.rank .. ')') or ''
  local two = C and C.twoBolts and WL.isShadowBolt(k) or nil
  return { spell = s and s.id, label = s and (s.name .. rank) or k, oneRank = two, ids = two and s and s.id == C.SPELLS.shadowBoltMax.id and C.boltIds or nil }
end
H.entryOf = entryOf
-- The size, the place, the transparency and the room for the spells shown (H.look). The bar is a plain frame of the addon's own,
-- nothing protected is in it or hangs on it, so all of this works in combat too.
-- options.helperPos = { point, x, y }: how far that point of the bar is from the same point of the screen, in the screen's own
-- units, whatever the size of the bar. A scaled frame counts its offsets in its own units, so they are divided by the size
-- here and multiplied by it when it was dragged. That point stays where it is when the size changes; the game picks the one
-- nearest to where the bar was dropped, so a bar at the edge grows away from it, and SetClampedToScreen does the rest.
local POINTS = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 1, CENTER = 1, RIGHT = 1, BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1 }
local ROOM = { { 184, 58 }, { 204, 94 }, { 236, 126 } }          -- spells shown -> width of the bar, where the cooldowns to use start
local function applyLook(f)
  local size, clear, count = H.look()
  local s, pos = size / 100, WL.db and WL.db.options.helperPos
  f:SetScale(s)
  f:SetAlpha(1 - clear / 100)
  f:ClearAllPoints()
  if type(pos) == 'table' and POINTS[pos[1]] then f:SetPoint(pos[1], UIParent, pos[1], (tonumber(pos[2]) or 0) / s, (tonumber(pos[3]) or 0) / s)
  else f:SetPoint('CENTER', UIParent, 'CENTER', 0, -180 / s) end
  local width, x = ROOM[count][1], ROOM[count][2]
  f:SetSize(width, 70)
  f.build:SetWidth(width - 12)
  f.extra1:ClearAllPoints(); f.extra1:SetPoint('TOPLEFT', f, 'TOPLEFT', x, -8)
  f.extra2:ClearAllPoints(); f.extra2:SetPoint('TOPLEFT', f, 'TOPLEFT', x + 24, -8)
end
-- Changes the look (Options), at once: key = 'helperSize' / 'helperClear' / 'helperSpells'. No key: back to the default look
-- (the place of the bar stays).
function H.setLook(key, v)
  local o = WL.db.options
  if key then o[key] = v else o.helperSize, o.helperClear, o.helperSpells = nil, nil, nil end
  if not BAR then return end
  applyLook(BAR)
  if H.enabled() then H.render(H.view) end
end
local function makeIcon(parent, size)
  local f = CreateFrame('Frame', nil, parent)
  f:SetSize(size, size)
  f.tex = f:CreateTexture(nil, 'ARTWORK'); f.tex:SetAllPoints(f); f.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  f.key = f:CreateFontString(nil, 'OVERLAY', size > 32 and 'NumberFontNormal' or 'NumberFontNormalSmall')
  f.key:SetPoint('TOPRIGHT', f, 'TOPRIGHT', -1, -2); f.key:SetText('')
  return f
end
local function setIcon(f, e)
  if not e then f:Hide(); return end
  f.tex:SetTexture(icon(e) or 134400)
  f.key:SetText(H.keyText(e))
  f:Show()
end

function H.createBar()
  if BAR then return BAR end
  local f = CreateFrame('Frame', 'WarlockSimHelperBar', UIParent)
  f:SetFrameStrata('MEDIUM')
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:RegisterForDrag('LeftButton')
  f:SetScript('OnDragStart', function(self) if H.unlocked then self:StartMoving() end end)
  f:SetScript('OnDragStop', function(self)
    self:StopMovingOrSizing()
    local p, _, _, x, y = self:GetPoint()
    local s = H.look() / 100                                    -- offsets in the bar's own units -> the screen's (applyLook)
    if WL.db and type(p) == 'string' then WL.db.options.helperPos = { p, floor((x or 0) * s + 0.5), floor((y or 0) * s + 0.5) } end
  end)
  f:EnableMouse(false)
  f.bg = f:CreateTexture(nil, 'BACKGROUND'); f.bg:SetAllPoints(f); f.bg:SetColorTexture(0.05, 0.03, 0.08, 0.72)
  f.edge = f:CreateTexture(nil, 'BORDER'); f.edge:SetPoint('TOPLEFT', f, 'TOPLEFT', 0, 0); f.edge:SetPoint('TOPRIGHT', f, 'TOPRIGHT', 0, 0); f.edge:SetHeight(2)
  f.edge:SetColorTexture(0.58, 0.51, 0.79, 0.9)
  f.main = makeIcon(f, 46); f.main:SetPoint('TOPLEFT', f, 'TOPLEFT', 6, -8)
  f.next1 = makeIcon(f, 28); f.next1:SetPoint('TOPLEFT', f, 'TOPLEFT', 58, -8)
  f.next2 = makeIcon(f, 28); f.next2:SetPoint('TOPLEFT', f, 'TOPLEFT', 90, -8)
  f.next1:SetAlpha(0.8); f.next2:SetAlpha(0.6)
  f.extra1 = makeIcon(f, 22); f.extra1:SetPoint('TOPLEFT', f, 'TOPLEFT', 126, -8)
  f.extra2 = makeIcon(f, 22); f.extra2:SetPoint('TOPLEFT', f, 'TOPLEFT', 150, -8)
  f.name = f:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
  f.name:SetPoint('TOPLEFT', f, 'TOPLEFT', 58, -40); f.name:SetWidth(120); f.name:SetJustifyH('LEFT'); f.name:SetText('')
  f.ttk = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
  f.ttk:SetPoint('TOPRIGHT', f, 'TOPRIGHT', -8, -8); f.ttk:SetJustifyH('RIGHT'); f.ttk:SetText('')
  f.ttkLabel = f:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
  f.ttkLabel:SetPoint('TOPRIGHT', f, 'TOPRIGHT', -8, -30); f.ttkLabel:SetJustifyH('RIGHT'); f.ttkLabel:SetText('')
  f.build = f:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
  f.build:SetPoint('BOTTOMLEFT', f, 'BOTTOMLEFT', 6, 4); f.build:SetJustifyH('LEFT'); f.build:SetText('')
  applyLook(f)
  f:Hide()
  BAR = f
  return f
end

function H.render(v)
  local f = H.createBar()
  if H.unlocked then
    f:EnableMouse(true)
    f.main:Hide(); f.next1:Hide(); f.next2:Hide(); f.extra1:Hide(); f.extra2:Hide()
    f.name:SetText('Drag me. /wsim helper move locks it.'); f.ttk:SetText('84 s'); f.ttkLabel:SetText('to kill'); f.build:SetText('Helper')
    f:Show(); return
  end
  f:EnableMouse(false)
  if not v.active then f:Hide(); return end
  local C = H.ctx
  if v.msg or not C then
    f.main:Hide(); f.next1:Hide(); f.next2:Hide(); f.extra1:Hide(); f.extra2:Hide()
    f.name:SetText(v.msg or ''); f.ttk:SetText(''); f.ttkLabel:SetText(''); f.build:SetText('Helper')
    f:Show(); return
  end
  local F = H.F
  local trance = not v.pre and type(F) == 'table' and type(F.buffs) == 'table' and (F.buffs.shadowTrance or -1) > (F.t or 0) or false
  setIcon(f.main, v.keys[1] and entryOf(C, v.keys[1], trance))
  f.main:SetAlpha(((v.wait or 0) > 0.2 and not v.clip) and 0.55 or 1)   -- dim while your cast or channel still runs
  local _, _, count = H.look()
  setIcon(f.next1, count > 1 and v.keys[2] and entryOf(C, v.keys[2]))
  setIcon(f.next2, count > 2 and v.keys[3] and entryOf(C, v.keys[3]))
  setIcon(f.extra1, v.extras[1]); setIcon(f.extra2, v.extras[2])
  local first = v.keys[1] and entryOf(C, v.keys[1], trance)
  local label = first and first.label or (v.hint or '')
  if v.pre then label = (C.precast and 'Precast: ' or 'Open with ') .. label
  elseif v.clip then label = 'Stop the channel: ' .. label end
  if #v.extras > 0 then label = label .. ' + ' .. v.extras[1].label end
  f.name:SetText(label)
  if v.pre then f.ttk:SetText(''); f.ttkLabel:SetText('ready')
  elseif not v.ttk then f.ttk:SetText(''); f.ttkLabel:SetText('')
  else
    f.ttk:SetText(string.format('%d s', floor((v.ttk or 0) + 0.5)))
    f.ttkLabel:SetText(v.ttkKnown and string.format('to kill (%d%%)', floor((v.hp or 0) + 0.5)) or (v.raidBoss and 'to kill (fight length)' or 'to kill (a guess)'))
    if f.ttk.SetTextColor then if v.ttkKnown then f.ttk:SetTextColor(1, 0.82, 0) else f.ttk:SetTextColor(0.6, 0.6, 0.6) end end
  end
  f.build:SetText(C.title)
  f:Show()
end

-- ---------------------------------------------------------------------------------------------------------------------
-- events
-- ---------------------------------------------------------------------------------------------------------------------
-- (these come for you alone)
local CAST_EVENTS = { 'UNIT_SPELLCAST_START', 'UNIT_SPELLCAST_STOP', 'UNIT_SPELLCAST_FAILED', 'UNIT_SPELLCAST_INTERRUPTED', 'UNIT_SPELLCAST_SUCCEEDED',
                      'UNIT_SPELLCAST_CHANNEL_START', 'UNIT_SPELLCAST_CHANNEL_STOP', 'UNIT_SPELLCAST_DELAYED', 'UNIT_SPELLCAST_CHANNEL_UPDATE', 'UNIT_PET' }
local OTHER_EVENTS = { 'ENCOUNTER_START', 'ENCOUNTER_END', 'PLAYER_REGEN_ENABLED', 'PLAYER_TARGET_CHANGED', 'ACTIONBAR_SLOT_CHANGED', 'UPDATE_BINDINGS', 'PLAYER_ENTERING_WORLD' }
local READ_EVENTS = { PLAYER_TALENT_UPDATE = true, CHARACTER_POINTS_CHANGED = true, TRAIT_CONFIG_UPDATED = true, PLAYER_EQUIPMENT_CHANGED = true, PLAYER_LEVEL_UP = true }
local watcher = CreateFrame('Frame')
local registered, since, bindingsDirty = false, 0, true
watcher:SetScript('OnEvent', function(_, event, a, b, c, d)
  if sub(event, 1, 15) == 'UNIT_SPELLCAST_' then H.onCast(event, a, b, c); return end
  if READ_EVENTS[event] then H.stale = GetTime()                -- another character than the one that was read (H.reread)
  elseif event == 'UNIT_PET' then
    if a == 'player' then H.petChanged(GetTime()) end
  elseif event == 'PLAYER_TARGET_CHANGED' then
    if H.F then H.F.switched = true end                         -- another target: its health and DoTs are watched anew (H.sample)
  elseif event == 'ENCOUNTER_START' then
    if H.everywhere() or inRaid() then                          -- raid bosses only: in a raid
      H.encounter = { id = a, name = b, start = GetTime() }
      if H.F then H.restart(H.F, H.encounter.start) end
    end
  elseif event == 'ENCOUNTER_END' then
    H.encounter = nil; H.endFight()
  elseif event == 'PLAYER_REGEN_ENABLED' then
    if not H.encounter then H.endFight() end
    if bindingsDirty then H.readBindings(); bindingsDirty = false end
  else
    -- you left the raid while the others fight on: the end of that fight is not told any more. (A world boss is fought where no
    -- loading screen comes, and after a /reload no encounter is known.)
    if event == 'PLAYER_ENTERING_WORLD' and H.encounter and not call(IsInInstance) then H.encounter = nil; H.endFight() end
    bindingsDirty = true
    if not inCombat() then H.readBindings(); bindingsDirty = false end
  end
end)
watcher:SetScript('OnUpdate', function(_, elapsed)
  since = since + (elapsed or 0)
  if since < 0.1 then return end
  since = 0
  local ok, v = pcall(H.tick, GetTime())
  if not ok then H.view = { keys = {}, extras = {}, active = false }; H.lastError = v end
  if BAR or (ok and v and v.active) or H.unlocked then H.render(ok and v or H.view) end
end)
WL.perfWatch('helper', watcher, function() return since == 0 end)   -- /wsim perf
-- The events are only listened to while the helper is on.
function H.update()
  local on = H.enabled()
  if on and not registered then
    for i = 1, #CAST_EVENTS do
      if watcher.RegisterUnitEvent then watcher:RegisterUnitEvent(CAST_EVENTS[i], 'player') else watcher:RegisterEvent(CAST_EVENTS[i]) end
    end
    for i = 1, #OTHER_EVENTS do watcher:RegisterEvent(OTHER_EVENTS[i]) end
    for e in pairs(READ_EVENTS) do watcher:RegisterEvent(e) end
    registered = true
    if not inCombat() then H.readBindings(); bindingsDirty = false end
  elseif not on and registered then
    if watcher.UnregisterAllEvents then watcher:UnregisterAllEvents() end
    registered = false
    H.F, H.encounter, H.outAt, H.demonAt = nil, nil, nil, nil
  end
  if on then watcher:Show() else
    watcher:Hide(); H.unlocked = false
    if BAR then BAR:Hide() end
  end
end
function H.toggle(v)
  if v == nil then v = not H.enabled() end
  WL.db.options.helper = v and true or false
  if v then H.stale = GetTime() end                             -- what changed while it was off was not heard of
  H.update()
  return WL.db.options.helper
end
function H.toggleMove()
  if not H.enabled() then H.toggle(true) end
  H.unlocked = not H.unlocked
  H.render(H.view)
  return H.unlocked
end
watcher:Hide()
WL.loginHooks[#WL.loginHooks + 1] = H.update
-- a saved look that is broken is put right once, at login (H.look has the limits)
WL.loginHooks[#WL.loginHooks + 1] = function()
  if not WL.db then return end
  local o, size, clear, n = WL.db.options, H.look()
  if o.helperSize ~= nil then o.helperSize = size end
  if o.helperClear ~= nil then o.helperClear = clear end
  if o.helperSpells ~= nil then o.helperSpells = n end
end
