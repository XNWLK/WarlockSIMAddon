-- A practice boss for the helper bar (tools/arena-server.js): a stand-in game world around the addon's real code.
-- Loaded after tools/wow-mock.lua and before the addon. It plays the game's part only: the boss loses health to the
-- raid and to your spells, your casts take their time and cost mana, DoTs tick, Nightfall can give Shadow Trance, and
-- the game's events reach the addon as they would in the game. The numbers of your spells come from the addon itself
-- (the same character the helper reads), with a hit and a crit roll per spell.
-- Where (set.mode): 0 a raid boss (a boss encounter in a raid); 1 dungeon trash (a group of 5, packs of 3-4 normal mobs
-- that live 8-15 s, no encounter, no boss frame); 2 open-world trash (alone, outside instances); 3 a dungeon boss (a group
-- of 5, a boss encounter in a 5-player instance). In trash the group kills your target (a little of its damage hits the
-- others), you switch to the next one a moment after it dies (now and then before), and a cast that is still running when
-- its target dies is counted as wasted.
-- Switches (A.set), all off at first: others = another Warlock keeps his own DoTs on the boss; pushback = hits push your casts
-- back and cut your channels; petMana = the game shows your demon's mana; adds = every 20 s an add comes, you switch to it and
-- back to the boss once it is dead; setup = the fight length of the Raid setup in seconds (0: as it is), so a fight can last
-- longer than it says.
ARENA = { now = 1000, SECRET = setmetatable({}, { __tostring = function() return '(hidden)' end }), log = {}, seq = 0 }
local A = ARENA
local floor, max, min = math.floor, math.max, math.min
A.set = { raidDps = 3500, length = 150, hideHealth = false, hideAuras = false, hideMana = false, auto = false, mode = 0, packs = 3, partyDps = 1300,
          others = false, pushback = false, petMana = false, adds = false, setup = 0 }
A.RACES = { human = { 'Human', 'Human' }, gnome = { 'Gnome', 'Gnome' }, orc = { 'Orc', 'Orc' }, undead = { 'Undead', 'Scourge' }, troll = { 'Troll', 'Troll' } }
A.race = 'orc'
A.PET_NPC = { imp = '416', succubus = '1863', felhunter = '417', voidwalker = '1860' }
A.SAC_AURA = { imp = { 18789, 'Burning Shadow' }, voidwalker = { 18792, 'Sacrifice' }, succubus = { 18791, 'Touch of Fire' }, felhunter = { 18790, 'Fel Stamina' } }   -- Forever's swap (Reader.lua)
local PRESSABLE = { 'shadowBolt', 'searingPain', 'incinerate', 'immolate', 'corruption', 'baneOfAgony', 'baneOfDoom', 'siphonLife', 'curseOfElements',
                    'conflagrate', 'shadowburn', 'soulFire', 'wrack', 'deathCoil', 'lifeTap' }
local KEYS = { '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', 'Q', 'E', 'R', 'F', 'T', 'G' }

local function say(msg) A.log[#A.log + 1] = string.format('%5.1f  %s', A.t0 and (A.now - A.t0) or 0, msg); while #A.log > 60 do table.remove(A.log, 1) end end
local function fire(...) MOCK.fire(...) end
local function trash() return A.set.mode == 1 or A.set.mode == 2 end
-- the unit the arena plays: your target (in trash: the mob you have targeted), or the boss frame of a boss (A.main; A.boss is
-- always your target, so with adds the two can differ)
local function isBoss(u) return u == 'target' or (u == 'boss1' and not trash()) end
local function mobOf(u) if u == 'boss1' then return A.main end; return A.boss end
local function hidden(flag) return (A.combat and A.set[flag]) and true or false end
local function tv(k, f) return WLX.talentValue(A.C.build, k, f) end

-- ---------------------------------------------------------------------------------------------------------------------
-- the game's functions, as the world is right now
-- ---------------------------------------------------------------------------------------------------------------------
function GetTime() return A.now end
function issecretvalue(v) return v == A.SECRET end
function InCombatLockdown() return A.combat == true end
function UnitAffectingCombat(u) return u == 'player' and A.combat == true end
function IsInInstance()
  local m = A.set.mode
  if m == 2 then return false, 'none' end
  return true, (m == 1 or m == 3) and 'party' or 'raid'
end
function GetNumGroupMembers() local m = A.set.mode; return (m == 1 or m == 3) and 5 or m == 2 and 0 or 40 end
function UnitCanAttack(_, u) return isBoss(u) and A.boss ~= nil end
local mockGuid = UnitGUID
function UnitGUID(u)
  if isBoss(u) and A.boss then if hidden('hideHealth') then return A.SECRET end; return 'Creature-0-1-1-1-' .. mobOf(u).id end
  return mockGuid(u)
end
function UnitRace() local r = A.RACES[A.race]; return r[1], r[2] end
local mockExists = UnitExists
function UnitExists(u)
  if u == 'target' then return A.boss ~= nil and (trash() or A.boss.hp > 0) end   -- trash: a dead target stays targeted until you switch
  if u == 'boss1' then return not trash() and A.combat == true and A.main.hp > 0 end
  return mockExists(u)
end
function UnitClassification(u)
  if not isBoss(u) then return 'normal' end
  if A.boss and mobOf(u).add then return 'elite' end
  return A.set.mode == 0 and 'worldboss' or A.set.mode == 3 and 'elite' or 'normal'
end
function UnitIsBossMob(u) return isBoss(u) and not (A.boss and mobOf(u).add) and (A.set.mode == 0 or A.set.mode == 3) end
function UnitIsDead(u) return isBoss(u) and A.boss ~= nil and mobOf(u).hp <= 0 end
function UnitHealth(u)
  if isBoss(u) then if hidden('hideHealth') then return A.SECRET end; return floor(mobOf(u).hp) end
  return 5000
end
local mockHealthMax = UnitHealthMax
function UnitHealthMax(u)
  if isBoss(u) then if hidden('hideHealth') then return A.SECRET end; return mobOf(u).max end
  return mockHealthMax(u)
end
function UnitPower(u)
  if u == 'player' and A.p then if hidden('hideMana') then return A.SECRET end; return floor(A.p.mana) end
  if u == 'pet' and A.set.petMana and A.p then return A.p.petMax and floor(A.p.petMana) or 0 end
  return A.SECRET                                              -- the demon's mana: only with set.petMana
end
local mockPowerMax = UnitPowerMax
function UnitPowerMax(u)
  if u == 'player' then return (A.p and A.p.maxMana) or mockPowerMax(u) end
  if u == 'pet' and A.set.petMana and A.p then return A.p.petMax or 0 end
  return A.SECRET
end
C_Secrets = { ShouldAurasBeSecret = function() return hidden('hideAuras') end, ShouldSpellAuraBeSecret = function() return hidden('hideAuras') end }

-- Your spells at the ranks the build casts them (sim v289: two ranks of Shadow Bolt, each with its own spell id).
function A.spells() return A.C and A.C.SPELLS or WLX.SPELLS end
local byId, byIdOf
local function keyOfId(id)
  local list = A.spells()
  if byIdOf ~= list then
    byId, byIdOf = {}, list
    for k, s in pairs(list) do if k ~= 'shadowBoltMax' then byId[s.id] = k end end
    if list.shadowBoltMax and not byId[list.shadowBoltMax.id] then byId[list.shadowBoltMax.id] = 'shadowBoltMax' end
  end
  return byId[id]
end
local function racial() local rc = WLX.RACES[A.race].racials; for i = 1, #rc do if rc[i].effect == 'cooldown' then return rc[i] end end end
local mockSpellName = C_Spell.GetSpellName
C_Spell.GetSpellName = function(id)
  local k = keyOfId(id)
  if k == 'shadowBoltMax' or (id == WLX.SPELLS.shadowBolt.id) then k = 'shadowBolt' end   -- the game names every rank alike
  if k then return A.spells()[k].name end
  local r = racial()
  if r and r.id == id then return r.name end
  if id == 17941 then return 'Shadow Trance' end
  if id == 17800 then return 'Shadow Vulnerability' end
  if id == 440873 or id == 440870 then return 'Decimation' end
  if id == 1293696 then return 'Demonic Brand' end
  return mockSpellName(id)
end
C_Spell.GetSpellTexture = function(id) return 'spell:' .. tostring(id) end
C_Spell.GetSpellInfo = function(id)
  local k = keyOfId(id)
  if not k then return nil end
  return { name = A.spells()[k].name, spellID = id, castTime = hidden('hideAuras') and A.SECRET or floor(A.castTime(k) * 1000 + 0.5) }
end
C_Spell.GetSpellCooldown = function(id)                    -- your spell cooldowns as the game shows them
  local k, r = keyOfId(id), racial()
  if not k and r and r.id == id then k = 'racial' end
  local e = k and A.p and A.p.cds[k]
  if e and e > A.now then local cd = k == 'racial' and r.cd or A.C.tbl[k].cd; return { startTime = e - cd, duration = cd, isEnabled = true, modRate = 1 } end
  return { startTime = 0, duration = 0, isEnabled = true, modRate = 1 }
end
C_Item.GetItemIconByID = function(id) return 'item:' .. tostring(id) end
C_Item.GetItemCount = function(id) if id == 6265 then return 12 end; return 0 end
C_Item.GetItemSpell = function() return nil end
C_Container.GetItemCooldown = function() return 0, 0, 1 end
function GetInventoryItemCooldown() return 0, 0, 1 end
C_UnitAuras.GetPlayerAuraBySpellID = function(id)
  if hidden('hideAuras') or not A.p then return nil end
  if id == 17941 and (A.p.buffs.shadowTrance or 0) > A.now then return { name = 'Shadow Trance', spellId = 17941, expirationTime = A.p.buffs.shadowTrance } end
  return nil
end
local mockAuraByIndex = C_UnitAuras.GetAuraDataByIndex
C_UnitAuras.GetAuraDataByIndex = function(u, i, filter)
  local S = A.SECRET
  if isBoss(u) then
    if not A.boss then return nil end
    local d = A.debuffList(mobOf(u), filter == 'HARMFUL|PLAYER')[i]
    if not d then return nil end
    if hidden('hideAuras') then return { name = S, spellId = S, expirationTime = S, sourceUnit = S, isFromPlayerOrPlayerPet = S } end
    -- "from a player or a player's pet" is true for the other Warlock's as well, as in the game
    return { name = d.name, spellId = d.id, expirationTime = d.expires, sourceUnit = d.src or 'player', isFromPlayerOrPlayerPet = true }
  end
  if u == 'player' and A.p and A.combat then                   -- your buff frame in the fight: Shadow Trance first
    local list = {}
    if (A.p.buffs.shadowTrance or 0) > A.now then list[1] = { name = 'Shadow Trance', spellId = 17941, expirationTime = A.p.buffs.shadowTrance, sourceUnit = 'player' } end
    if (A.p.buffs.decimation or 0) > A.now then list[#list + 1] = { name = 'Decimation', spellId = 440873, expirationTime = A.p.buffs.decimation, sourceUnit = 'player' } end
    for j = 1, #MOCK.auras do list[#list + 1] = { name = MOCK.auras[j].name, spellId = MOCK.auras[j].spellId, expirationTime = 0 } end
    local e = list[i]
    if e and hidden('hideAuras') then return { name = S, spellId = S, expirationTime = S, sourceUnit = S } end
    return e
  end
  return mockAuraByIndex(u, i, filter)
end
function UnitCastingInfo(u)
  local c = u == 'player' and A.p and A.p.cast
  if not c then return nil end
  local s = A.spells()[c.key]
  return s.name, s.name, 'spell:' .. s.id, floor(c.start * 1000), floor(c.finish * 1000), false, c.guid, false, s.id
end
function UnitChannelInfo(u)
  local c = u == 'player' and A.p and A.p.channel
  if not c then return nil end
  local s = A.spells()[c.key]
  return s.name, s.name, 'spell:' .. s.id, floor(c.start * 1000), floor(c.finish * 1000), false, false, s.id
end
-- the action bar: the spells you can press, keys 1 to 0, Q, E, R, F, T, G
function GetActionInfo(slot) local e = A.bar and A.bar[slot]; if e then return 'spell', e.id end; return nil end
function GetBindingKey(cmd) local i = tonumber(cmd:match('^ACTIONBUTTON(%d+)$') or ''); return i and A.bar and A.bar[i] and KEYS[i] or nil end

-- ---------------------------------------------------------------------------------------------------------------------
-- the world
-- ---------------------------------------------------------------------------------------------------------------------
function A.debuffList(b, own)
  local out = {}
  b = b or A.boss
  for k, d in pairs(b.debuffs) do if d.expires > A.now then out[#out + 1] = { key = k, name = d.name, id = d.id, expires = d.expires } end end
  if A.set.others and A.combat and not own then                -- another Warlock's DoTs, always up
    for i, k in ipairs({ 'corruption', 'siphonLife', 'baneOfAgony', 'immolate' }) do
      local s = A.spells()[k]
      out[#out + 1] = { key = k .. ':other', name = s.name, id = s.id, expires = A.now + s.duration - (A.now + 3 * i) % (s.duration - 2), src = 'raid7' }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end
function A.haste()
  local h = 1 + A.C.stats.hastePct / 100
  local r = racial()
  if r and r.hastePct and (A.p.buffs.berserking or 0) > A.now then h = h * (1 + r.hastePct / 100) end
  return h
end
function A.castTime(k)
  local e = A.C.tbl[k]
  if not e then return 0 end
  local c = e.cast
  if WLX.isShadowBolt(k) and (A.p.buffs.shadowTrance or 0) > A.now then c = 0 end
  if k == 'soulFire' and (A.p.buffs.decimation or 0) > A.now then c = c * (1 - tv('decimation', 'sfCastRedPct') / 100) end
  return c / A.haste()
end
function A.gcd() local cb = A.C.cfg.combat; return max(cb.minGcd, cb.gcd / A.haste()) end

-- After the addon loaded and the character was read: the boss, you, your action bar.
function A.setup()
  if A.set.setup > 0 then WLX.cfg.fight.duration = A.set.setup end
  A.C = assert(WLX.helper.context())
  local st = A.C.stats
  A.p = { mana = st.maxMana, maxMana = st.maxMana, buffs = {}, cds = {}, gcdEnd = 0, dmg = 0, lastSpend = -1e9, casts = {}, agree = 0, presses = 0 }
  A.packsDone, A.tot, A.result, A.castLog, A.trashLog, A.nextPullAt, A.switchAt = 0, nil, nil, {}, {}, nil, nil
  A.p.wasted = 0
  local pc = A.C.build.pet and A.C.cfg.pets[A.C.build.pet]
  if pc then                                                   -- your demon: its mana, its spell and swings (they spend Demonic Brand's charges)
    A.p.petMax = pc.mana * (1 + tv('felVitality', 'manaPct') / 100)
    A.p.petMana, A.p.petSpell, A.p.petNext, A.p.petRegen = A.p.petMax, pc.spell, 0, (pc.mp5PerOwnerInt or 0) * st.int / 5 + (pc.manaRegen or 0)
  end
  A.newEnemies()
  A.bar = {}
  for _, k in ipairs(PRESSABLE) do
    local e, s = A.C.tbl[k], A.spells()[k]
    local useful = k == 'lifeTap' or k == 'deathCoil' or k == 'curseOfElements'
    for i = 1, #A.C.rot do
      local r = A.C.rot[i]
      if r:find(k, 1, true) or (r == 'bane' and (k == 'baneOfAgony' or k == 'baneOfDoom')) then useful = true end
    end
    if k == 'shadowBolt' then useful = true end
    if e and useful and (not s.talent or tv(s.talent) ~= 0) then A.bar[#A.bar + 1] = { key = k, id = s.id, name = s.name } end
  end
  local r = racial()
  if r then A.bar[#A.bar + 1] = { key = 'racial', id = r.id, name = r.name } end
  fire('ACTIONBAR_SLOT_CHANGED', 0)
  A.combat, A.t0, A.result = false, nil, nil
  say('Ready: ' .. A.C.title .. '. Target the ' .. (trash() and 'first mob' or 'boss') .. ' is done for you; press Pull or any spell.')
end
function A.resetBoss()
  local total = (A.set.mode == 3 and A.set.partyDps or A.set.raidDps) + 650   -- the raid (or group) plus roughly you
  A.boss.max = floor(total * A.set.length)
  A.boss.hp = A.boss.max
  A.boss.debuffs = {}
end
-- The enemies of the next pull: a boss, or a pack of 3-4 mobs that each live 8-15 s once the group is on them (the group's
-- damage is a bit more or less than that each pack, so the helper's first guess is never exact).
function A.newEnemies()
  if trash() then
    local n = 3 + (math.random() < 0.5 and 1 or 0)
    local nominal = (A.set.mode == 1 and A.set.partyDps or 0) + 650
    A.pack = { others = A.set.mode == 1 and A.set.partyDps * (0.7 + 0.6 * math.random()) or 0 }
    A.mobs = {}
    for i = 1, n do
      A.mobId = (A.mobId or 0) + 1
      local mx = floor((8 + 7 * math.random()) * nominal)
      A.mobs[i] = { id = A.mobId, name = 'Mob ' .. A.mobId, max = mx, hp = mx, debuffs = {} }
    end
    A.boss = A.mobs[1]
  else
    A.boss = { id = 1, name = A.set.mode == 3 and 'Dungeon Boss' or 'Practice Boss', debuffs = {} }
    A.resetBoss()
    A.mobs = { A.boss }
  end
  A.main, A.nextAdd = A.boss, nil
  A.boss.targetedAt = A.now
end
local function firstAlive(but) for _, m in ipairs(A.mobs or {}) do if m.hp > 0 and m ~= but then return m end end end
function A.switchTo(m)
  A.boss, A.switchAt = m, nil
  m.targetedAt = A.now
  say('You target ' .. m.name .. '.')
  fire('PLAYER_TARGET_CHANGED')
end

function A.pull()
  if A.combat or not A.boss or A.boss.hp <= 0 or A.result then return end
  A.combat, A.t0, A.nextPullAt = true, A.now, nil
  A.ttkLog, A.raidLeft = {}, 0
  for _, m in ipairs(A.mobs) do m.targetedAt = m == A.boss and A.now or m.targetedAt end
  say('Pull! ' .. (trash() and (#A.mobs .. ' mobs, ' .. A.boss.name .. ' has ' .. A.boss.max .. ' health.') or (A.boss.name .. ' has ' .. A.boss.max .. ' health.')))
  fire('PLAYER_REGEN_DISABLED')
  if not trash() then fire('ENCOUNTER_START', 9999, A.boss.name, A.set.mode == 3 and 1 or 9, A.set.mode == 3 and 5 or 40) end
end
-- After the last pack: DPS over the time in combat, casts cut by their target's death, and how the helper's time to kill
-- and its choices compare with when each mob really died.
local function trashResult()
  local T = A.tot
  local n, err, doom, curse, agony = 0, 0, 0, 0, 0
  for _, e in ipairs(A.trashLog) do
    if e.mob.diedAt and e.since >= 3 then n = n + 1; err = err + math.abs(e.ttk - (e.mob.diedAt - e.at)) end
  end
  for _, c in ipairs(A.castLog) do
    local left = c.mob.diedAt and c.mob.diedAt - c.at or math.huge
    if c.key == 'baneOfDoom' and left < 60 then doom = doom + 1 end
    if c.key == 'curseOfElements' and left < 10 then curse = curse + 1 end
    if c.key == 'baneOfAgony' and left < 10 then agony = agony + 1 end
  end
  return { length = T.time, dps = A.p.dmg / math.max(1, T.time), presses = A.p.presses, agree = A.p.agree, casts = A.p.casts, wasted = A.p.wasted,
           ttkError = n > 0 and err / n or nil, ttkN = n, doomShort = doom, curseShort = curse, agonyShort = agony, packs = A.packsDone, trash = true }
end
local function finish()
  A.combat = false
  local len = A.now - A.t0
  if trash() then
    A.tot = A.tot or { time = 0 }
    A.tot.time = A.tot.time + len
    A.packsDone = A.packsDone + 1
    say(string.format('Pack %d down after %.1f s.', A.packsDone, len))
    fire('PLAYER_REGEN_ENABLED')
    if A.packsDone >= A.set.packs then
      A.result = trashResult()
      say(string.format('All packs down. Your DPS: %.0f, casts cut by a death: %d.', A.result.dps, A.result.wasted))
    else
      A.newEnemies(); A.nextPullAt = A.now + 2
      fire('PLAYER_TARGET_CHANGED')
    end
    return
  end
  A.result = { length = len, dps = A.p.dmg / max(1, len), presses = A.p.presses, agree = A.p.agree, casts = A.p.casts }
  -- how close the helper's time to kill was: at each second after the first 10, what it said against the real end
  local n, err = 0, 0
  for _, e in ipairs(A.ttkLog or {}) do if e.t >= 10 then n = n + 1; err = err + math.abs(e.t + e.ttk - len) end end
  A.result.ttkError = n > 0 and err / n or nil
  say(string.format('The boss is dead after %.1f s. Your DPS: %.0f.', len, A.result.dps))
  fire('ENCOUNTER_END', 9999, A.boss.name, 9, 40, 1)
  fire('PLAYER_REGEN_ENABLED')
end

-- A.missNext: the next cast is resisted, whatever your hit chance
local function hitRoll() if A.missNext then A.missNext = nil; return false end; return math.random() * 100 < min(99, A.C.stats.hitPct) end
local function deal(amt, mob)
  local b = mob or A.boss
  local d = min(amt, b.hp)
  b.hp = b.hp - d
  A.p.dmg = A.p.dmg + d
end
local NIGHTFALL = { corruption = true, drainSoul = true, drainLife = true, wrack = true }
local function nightfall(k)
  if NIGHTFALL[k] and tv('nightfall') ~= 0 and A.C.tbl.shadowBolt and math.random() * 100 < tv('nightfall', 'procPct') then
    A.p.buffs.shadowTrance = A.now + 10
    say('Shadow Trance! (Nightfall)')
  end
end
-- A cast is done: the game says so, then the spell does what it does.
function A.complete(k, guid, mob)
  local s, e = A.spells()[k], A.C.tbl[k]
  local B = mob or A.boss
  fire('UNIT_SPELLCAST_SUCCEEDED', 'player', guid, s.id)
  if k == 'lifeTap' then
    local gain = A.C.tapGain
    A.p.mana = min(A.p.maxMana, A.p.mana + gain)
    if A.p.petMax then A.p.petMana = min(A.p.petMax, A.p.petMana + gain * tv('demonicEnergies', 'tapPct') / 100) end
    return
  end
  if s.kind ~= 'channel' then A.p.mana = A.p.mana - e.cost end
  if e.cost > 0 then A.p.lastSpend = A.now end
  if e.cd ~= 0 then A.p.cds[k] = A.now + e.cd end
  if WLX.isShadowBolt(k) and (A.p.buffs.shadowTrance or 0) > A.now and A.p.instantTrance then A.p.buffs.shadowTrance = nil end
  if k == 'soulFire' then A.p.buffs.decimation = nil end
  if not hitRoll() then say(s.name .. ' missed.'); return end
  if s.kind == 'utility' then
    if k == 'curseOfElements' then B.debuffs.coe, B.debuffs.coex = { name = s.name, id = s.id, expires = A.now + s.duration }, nil end
    if k == 'curseOfExhaustion' then B.debuffs.coex, B.debuffs.coe = { name = s.name, id = s.id, expires = A.now + s.duration }, nil end   -- one curse of yours per target
    return
  end
  if s.kind == 'dot' or s.kind == 'hybrid' then
    if s.bane then B.debuffs.baneOfAgony = nil; B.debuffs.baneOfDoom = nil end
    B.debuffs[k] = { name = s.name, id = s.id, expires = A.now + s.duration, nextTick = A.now + s.tickEvery, i = 0, ticks = e.ticks, key = k }
  end
  if e.directDmg then
    local amt = e.directDmg
    if k == 'incinerate' and B.debuffs.immolate and B.debuffs.immolate.expires > A.now then amt = amt * (1 + s.immolateBonusPct / 100) end
    local crit = math.random() * 100 < e.critPct
    if crit then amt = amt * e.critMult end
    deal(amt, B)
    if WLX.isShadowBolt(k) and crit and tv('improvedShadowBolt') ~= 0 then B.debuffs.isb = { name = 'Shadow Vulnerability', id = 17800, expires = A.now + 12 } end
    if (WLX.isShadowBolt(k) or k == 'searingPain') and tv('decimation') ~= 0 and 100 * B.hp / B.max < A.C.cfg.fight.executePct then A.p.buffs.decimation = A.now + 10 end
    if k == 'searingPain' and tv('demonicBrand') ~= 0 and A.p.petMax then
      B.debuffs.brand = { name = 'Demonic Brand', id = 1293696, expires = A.now + 10, charges = tv('demonicBrand', 'charges') }
    end
    if k == 'conflagrate' and not (tv('shadowAndFlame') ~= 0 and math.random() * 100 < tv('shadowAndFlame', 'procPct')) then B.debuffs.immolate = nil end   -- Shadow and Flame may keep it
  end
end
function A.stopChannel()
  local c = A.p.channel
  if not c then return end
  A.p.channel = nil
  fire('UNIT_SPELLCAST_CHANNEL_STOP', 'player', c.guid, A.spells()[c.key].id)
end

-- You press a key. Returns a reason when the game would not cast it.
function A.press(k)
  if not A.boss or A.boss.hp <= 0 then return trash() and 'Your target is dead.' or 'The boss is dead.' end
  local v = WLX.helper.view
  local said = v and v.keys and v.keys[1]
  if k == 'racial' then
    local r = racial()
    if not r then return 'No racial cooldown.' end
    if (A.p.cds.racial or 0) > A.now then return r.name .. ' is not ready.' end
    if not A.combat then A.pull() end
    A.p.cds.racial = A.now + r.cd
    if r.hastePct then A.p.buffs.berserking = A.now + r.duration end
    A.seq = A.seq + 1
    fire('UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-' .. A.seq, r.id)
    say(r.name .. '.')
    return nil
  end
  local s, e = A.spells()[k], A.C.tbl[k]
  if not s or not e then return 'Not a spell of yours.' end
  if A.p.cast then return 'You are still casting.' end
  if A.now < A.p.gcdEnd - 1e-6 then return 'Global cooldown.' end
  if (A.p.cds[k] or 0) > A.now + 1e-6 then return s.name .. ' is not ready.' end
  if k ~= 'lifeTap' and A.p.mana < e.cost then return 'Not enough mana.' end
  if not A.combat then A.pull() end
  if A.p.channel then A.stopChannel() end
  A.p.presses = A.p.presses + 1
  if said == k then A.p.agree = A.p.agree + 1 end
  A.p.casts[k] = (A.p.casts[k] or 0) + 1
  A.castLog[#A.castLog + 1] = { key = k, mob = A.boss, at = A.now }
  A.seq = A.seq + 1
  local guid = 'Cast-' .. A.seq
  local ct = k == 'lifeTap' and 0 or A.castTime(k)
  A.p.gcdEnd = A.now + A.gcd()
  A.p.instantTrance = WLX.isShadowBolt(k) and ct == 0
  say(s.name .. (said and said ~= k and ('   (the helper said ' .. (A.spells()[said] and A.spells()[said].name or said) .. ')') or ''))
  if s.kind == 'channel' then
    A.p.mana = A.p.mana - e.cost; A.p.lastSpend = A.now
    A.p.channel = { key = k, guid = guid, start = A.now, finish = A.now + s.duration, nextTick = A.now + s.tickEvery, mob = A.boss, ticks = 0 }
    fire('UNIT_SPELLCAST_CHANNEL_START', 'player', guid, s.id)
    A.complete(k, guid, A.boss)
  elseif ct > 0 then
    A.p.cast = { key = k, guid = guid, start = A.now, finish = A.now + ct, mob = A.boss }
    fire('UNIT_SPELLCAST_START', 'player', guid, s.id)
  else
    A.complete(k, guid, A.boss)
  end
  return nil
end

-- An enemy hits you: your cast is pushed back by half a second (at most twice), a channel ends half a second sooner; the game
-- says so. (every 1.2 s while set.pushback is on)
function A.hit()
  local c, ch = A.p.cast, A.p.channel
  if c and (c.pushed or 0) < 2 then
    c.pushed, c.finish = (c.pushed or 0) + 1, c.finish + 0.5
    fire('UNIT_SPELLCAST_DELAYED', 'player', c.guid, A.spells()[c.key].id)
  elseif ch and (ch.pushed or 0) < 2 then
    ch.pushed, ch.finish = (ch.pushed or 0) + 1, max(A.now, ch.finish - 0.5)
    fire('UNIT_SPELLCAST_CHANNEL_UPDATE', 'player', ch.guid, A.spells()[ch.key].id)
  end
end
-- An add comes and you target it.
function A.addComes(health)
  A.mobId = (A.mobId or 100) + 1
  local m = { id = A.mobId, name = 'Add ' .. A.mobId, max = floor(health), hp = floor(health), debuffs = {}, add = true }
  A.mobs[#A.mobs + 1] = m
  A.switchTo(m)
  return m
end
-- Your demon: mana, its spell every 2 s (Imp) or 12 s, a swing every 2 s (Succubus); each attack spends a charge of Demonic Brand.
local function demon(h)
  local p, b = A.p, A.boss
  if not p.petMax then return end
  p.petMana = min(p.petMax, p.petMana + p.petRegen * h)
  local sp = p.petSpell
  if sp and A.now >= (p.petCast or 0) and p.petMana >= sp.cost then
    p.petMana, p.petCast = p.petMana - sp.cost, A.now + (sp.cd or sp.cast or 2)
  end
  if A.now >= p.petNext then
    p.petNext = A.now + 2
    local d = b.debuffs.brand
    if d then d.charges = d.charges - 1; if d.charges <= 0 then b.debuffs.brand = nil end end
  end
end

-- The world moves on by h seconds.
local function advance(h)
  A.now = A.now + h
  if not A.combat then return end
  local p, b = A.p, A.boss
  -- the raid (its damage wobbles a little from second to second); in trash the group, on your target (a tenth spills
  -- over to the other mobs)
  A.wobble = A.wobble or 1
  if math.random() < h then A.wobble = 0.8 + math.random() * 0.4 end
  if trash() then
    local dmg = A.pack.others * A.wobble * h
    local focus = b.hp > 0 and b or firstAlive()
    local rest = {}
    for _, m in ipairs(A.mobs) do if m.hp > 0 and m ~= focus then rest[#rest + 1] = m end end
    if focus then focus.hp = max(0, focus.hp - dmg * (#rest > 0 and 0.9 or 1)) end
    for _, m in ipairs(rest) do m.hp = max(0, m.hp - dmg * 0.1 / #rest) end
  else
    local dps = (A.set.mode == 3 and A.set.partyDps or A.set.raidDps) * A.wobble * h
    if b.add and b.hp > 0 then b.hp = max(0, b.hp - 0.4 * dps); dps = 0.6 * dps end   -- some of them turn to the add
    A.main.hp = max(0, A.main.hp - dps)
  end
  demon(h)
  if A.set.pushback and A.now >= (A.nextHit or 0) then A.nextHit = A.now + 1.2; A.hit() end
  -- your cast and channel
  if p.cast and p.cast.finish <= A.now + 1e-9 then local c = p.cast; p.cast = nil; A.complete(c.key, c.guid, c.mob) end
  local c = p.channel
  if c then
    local s, e = A.spells()[c.key], A.C.tbl[c.key]
    while c.nextTick <= A.now + 1e-9 and c.nextTick <= c.finish + 1e-9 do
      if e.tickDmg then deal(e.tickDmg, c.mob) end
      c.ticks = (c.ticks or 0) + 1
      nightfall(c.key)
      c.nextTick = c.nextTick + s.tickEvery
    end
    if A.now >= c.finish - 1e-9 then A.stopChannel() end
  end
  -- DoT ticks (on every mob)
  for _, m in ipairs(A.mobs) do
    for k, d in pairs(m.debuffs) do
      if d.ticks then
        local s = A.spells()[k]
        while d.i < d.ticks and d.nextTick <= A.now + 1e-9 do
          d.i = d.i + 1
          deal(A.C.tbl[k].tickDmg * (s.ramp and s.ramp[d.i] or 1), m)
          nightfall(k)
          d.nextTick = d.nextTick + s.tickEvery
        end
      end
      if d.expires <= A.now then m.debuffs[k] = nil end
    end
  end
  -- mana: mp5, and Spirit once 5 seconds have passed since you last spent mana
  local cb, st = A.C.cfg.combat, A.C.stats
  local reg = (st.mp5 or 0) / 5
  if A.now > p.lastSpend + (cb.fsrSeconds or 5) then reg = reg + (cb.spiritRegenBase + cb.spiritRegenPerSpi * st.spi) / 2 end
  p.mana = min(p.maxMana, p.mana + reg * h)
  if trash() then
    for _, m in ipairs(A.mobs) do
      if m.hp <= 0 and not m.diedAt then
        m.diedAt, m.debuffs = A.now, {}
        say(m.name .. ' dies.')
        local cc = p.cast
        if cc and cc.mob == m then                              -- the game stops a cast whose target died: wasted
          p.cast = nil; p.wasted = p.wasted + 1
          say(A.spells()[cc.key].name .. ' cut: the target died.')
          fire('UNIT_SPELLCAST_INTERRUPTED', 'player', cc.guid, A.spells()[cc.key].id)
        end
        if p.channel and p.channel.mob == m then
          if (p.channel.ticks or 0) == 0 then p.wasted = p.wasted + 1 end
          A.stopChannel()
        end
        if m == A.boss then A.switchAt = A.now + 0.4 end      -- you need a moment to pick the next one
      end
    end
    if not firstAlive() then finish(); return end
    if A.switchAt and A.now >= A.switchAt - 1e-9 then A.switchTo(firstAlive()) end
    -- now and then the kill order changes: below half health, a quarter of the mobs see you switch to another one
    if b.hp > 0 and not b.switchRolled and b.hp < 0.5 * b.max then
      b.switchRolled = true
      if math.random() < 0.25 then local o = firstAlive(b); if o then A.switchTo(o) end end
    end
  elseif A.main.hp <= 0 then
    if p.cast then p.cast = nil end
    A.stopChannel()
    finish()
  elseif b.add then
    if b.hp <= 0 and not A.switchAt then
      say(b.name .. ' dies.')
      if p.cast then local c2 = p.cast; p.cast = nil; fire('UNIT_SPELLCAST_INTERRUPTED', 'player', c2.guid, A.spells()[c2.key].id) end
      A.stopChannel()
      A.switchAt = A.now + 0.4
    elseif A.switchAt and A.now >= A.switchAt - 1e-9 then A.switchTo(A.main) end
  elseif A.set.adds then
    A.nextAdd = A.nextAdd or A.now + 20
    if A.now >= A.nextAdd then A.nextAdd = A.now + 20; if not p.cast then A.addComes(4000 + 0.4 * A.set.raidDps * 6) end end
  end
end

-- The page's clock: dt seconds of the world, the addon's frames ten times a second, auto-play.
function A.step(dt)
  local n = max(1, math.ceil(dt / 0.05))
  local h = dt / n
  for _ = 1, n do
    advance(h)
    A.since = (A.since or 0) + h
    if A.since >= 0.1 - 1e-9 then
      A.since = 0
      for _, f in ipairs(MOCK.frames) do if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.1) end end
      local v = WLX.helper.view
      if A.combat and v and v.active and not v.pre and v.ttk and not A.boss.add then
        local t = A.now - A.t0
        local last = A.ttkLog[#A.ttkLog]
        if not last or t - last.t >= 1 then A.ttkLog[#A.ttkLog + 1] = { t = t, ttk = v.ttk, known = v.ttkKnown } end
        if trash() and v.ttkKnown and A.boss.hp > 0 then
          local tl = A.trashLog[#A.trashLog]
          if not tl or A.now - tl.at >= 0.5 - 1e-9 then A.trashLog[#A.trashLog + 1] = { mob = A.boss, at = A.now, ttk = v.ttk, since = A.now - (A.boss.targetedAt or A.now) } end
        end
      end
      if A.set.auto and not A.combat and A.nextPullAt and A.now >= A.nextPullAt then A.pull() end
      if A.set.auto and v and v.active and v.keys[1] and A.boss.hp > 0 then
        for i = 1, #(v.extras or {}) do if v.extras[i].spell and racial() and v.extras[i].spell == racial().id then A.press('racial') end end
        if not A.p.cast and A.now >= A.p.gcdEnd - 1e-6 and ((v.wait or 0) <= 0.05 or v.clip) then A.press(v.keys[1]) end
      end
    end
  end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- what the page shows
-- ---------------------------------------------------------------------------------------------------------------------
local function trueTtk()
  if not A.combat then return nil end
  local others = trash() and A.pack.others or A.set.mode == 3 and A.set.partyDps or A.set.raidDps
  if A.boss.add then others = 0.4 * others end
  local rate = others + A.p.dmg / max(1, A.now - A.t0)
  return A.boss.hp / max(1, rate)
end
function A.frameTree()
  local root = _G.WarlockSimHelperBar
  if not root then return WLX.jsonArray({}) end
  local id = {}
  for i, f in ipairs(MOCK.frames) do id[f] = i end
  local function under(f) local q = f.parent; while q do if q == root then return true end; q = q.parent end; return false end
  local out = {}
  for i, f in ipairs(MOCK.frames) do
    if f == root or under(f) then
      local pts = {}
      for j, q in ipairs(f.points or {}) do pts[j] = WLX.jsonArray({ q[1], q[2] and id[q[2]] or 0, q[3], q[4], q[5] }) end
      out[#out + 1] = { id = i, kind = f.__kind, parent = f.parent and id[f.parent] or 0, shown = f.shown, w = f.width, h = f.height, wSet = f.wSet or false, hSet = f.hSet or false,
        points = WLX.jsonArray(pts), text = f.text ~= '' and f.text or nil, font = f.font, tex = f.tex and tostring(f.tex) or nil, color = f.color and WLX.jsonArray(f.color) or nil,
        alpha = f.alpha, tcolor = f.tcolor and WLX.jsonArray(f.tcolor) or nil, justify = f.justifyH, layer = f.layer }
    end
  end
  return WLX.jsonArray(out)
end
function A.state()
  local p, b, v = A.p, A.boss, WLX.helper.view or {}
  local spells = {}
  for i, e in ipairs(A.bar) do
    local k = e.key
    local cd = k == 'racial' and (p.cds.racial or 0) or (p.cds[k] or 0)
    local cost = k ~= 'racial' and A.C.tbl[k] and A.C.tbl[k].cost or 0
    spells[i] = { key = k, name = e.name, id = e.id, hotkey = KEYS[i], cd = max(0, cd - A.now), cost = cost, school = A.spells()[k] and A.spells()[k].school or 'shadow',
                  cast = k ~= 'racial' and A.castTime(k) or 0 }
  end
  local debuffs = {}
  for i, d in ipairs(A.debuffList()) do debuffs[i] = { key = d.key, name = d.name .. (d.src and ' (another Warlock)' or ''), left = d.expires - A.now } end
  local buffs = {}
  for k, t in pairs(p.buffs) do if t > A.now then buffs[#buffs + 1] = { key = k, left = t - A.now } end end
  local cast = p.cast and { name = A.spells()[p.cast.key].name, left = p.cast.finish - A.now, full = p.cast.finish - p.cast.start }
            or p.channel and { name = A.spells()[p.channel.key].name, left = p.channel.finish - A.now, full = p.channel.finish - p.channel.start, channel = true } or nil
  local keys = {}
  for i, k in ipairs(v.keys or {}) do keys[i] = { key = k, name = A.spells()[k] and A.spells()[k].name or k } end
  local extras = {}
  for i, x in ipairs(v.extras or {}) do extras[i] = x.label end
  return {
    t = A.combat and (A.now - A.t0) or 0, combat = A.combat, title = A.C.title, race = A.race,
    boss = { name = b.name, hp = b.hp, max = b.max, pct = 100 * b.hp / b.max, debuffs = WLX.jsonArray(debuffs), trueTtk = trueTtk() },
    player = { mana = p.mana, maxMana = p.maxMana, gcd = max(0, p.gcdEnd - A.now), gcdFull = A.gcd(), cast = cast, buffs = WLX.jsonArray(buffs), dps = A.combat and p.dmg / max(1, A.now - A.t0) or 0 },
    spells = WLX.jsonArray(spells),
    helper = { active = v.active or false, hint = v.hint, wait = v.wait or 0, keys = WLX.jsonArray(keys), extras = WLX.jsonArray(extras), ttk = v.ttk, ttkKnown = v.ttkKnown or false, msg = v.msg, clip = v.clip or false,
               pre = v.pre or false, error = WLX.helper.lastError and tostring(WLX.helper.lastError) or nil },
    bar = A.frameTree(), log = WLX.jsonArray({ unpack(A.log, max(1, #A.log - 13), #A.log) }), result = A.result, set = A.set,
    ttkLog = A.ttkLog and WLX.jsonArray(A.ttkLog) or WLX.jsonArray({}),
  }
end
