-- The window: a side menu with eight pages (My DPS, What if, Items, Builds, History, Raid setup, Codes, Options), each page with
-- its own result, a bar at the bottom for messages, the progress of a sim and its Stop button. It can be dragged by its
-- title and made bigger or smaller at its bottom right corner (Xn, 2026-11-19: layout B, "resizable").
-- It is the addon's own frame: nothing is registered in Blizzard's settings and no Blizzard frame is touched.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local W0, H0 = 660, 520                                   -- the size it opens with the first time
local MIN_W, MIN_H, MAX_W, MAX_H = 620, 470, 1200, 1000
local PAD, NAV, TOP, FOOT = 12, 118, 34, 50               -- outer gap, side menu width, title bar, bottom bar
local main, ready                                         -- ready: the window has been opened (a page may start work of its own)
local pages, navButtons, views, foot = {}, {}, {}, {}
local floor = math.floor
local copy = WL.copy

local function fmt(x, d)
  if x == nil then return '?' end
  return string.format('%.' .. (d or 0) .. 'f', x)
end
local function pctText(x) return fmt(x, x == floor(x) and 0 or 1) .. '%' end
local function pct1(x) return pctText(floor((x or 0) * 10 + 0.5) / 10) end

-- ---------------------------------------------------------------------------------------------------------------------
-- small widget helpers
-- ---------------------------------------------------------------------------------------------------------------------
local function Text(parent, font, text)
  local fs = parent:CreateFontString(nil, 'ARTWORK', font or 'GameFontHighlightSmall')
  fs:SetJustifyH('LEFT'); fs:SetJustifyV('TOP')
  if text then fs:SetText(text) end
  return fs
end
-- a text that runs from x to the right edge of its parent (it follows the window's width)
local function Line(parent, font, x, y, right, text)
  local fs = Text(parent, font, text)
  fs:SetPoint('TOPLEFT', x, y); fs:SetPoint('TOPRIGHT', -(right or 0), y)
  return fs
end
local function tip(frame, getText)
  frame:SetScript('OnEnter', function(self)
    local t = getText
    if type(t) == 'function' then t = t(self) end
    if not t or t == '' or not GameTooltip then return end
    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
    GameTooltip:SetText(t, 1, 1, 1, 1, true)
    GameTooltip:Show()
  end)
  frame:SetScript('OnLeave', function() if GameTooltip then GameTooltip:Hide() end end)
end
local function Button(parent, text, width, onClick, tooltip)
  local b = CreateFrame('Button', nil, parent, 'UIPanelButtonTemplate')
  b:SetSize(width, 22); b:SetText(text)
  b:SetScript('OnClick', onClick)
  if tooltip then tip(b, tooltip) end
  return b
end
local function Check(parent, label, get, set, tooltip)
  local cb = CreateFrame('CheckButton', nil, parent, 'UICheckButtonTemplate')
  cb:SetSize(22, 22)
  local own = cb.Text or cb.text
  if type(own) == 'table' and own.SetText then own:SetText('') end
  cb.label = Text(parent, 'GameFontHighlightSmall', label)
  cb.label:SetPoint('LEFT', cb, 'RIGHT', 2, 0)
  cb:SetScript('OnClick', function(self) set(self:GetChecked() and true or false); if WL.refresh then WL.refresh() end end)
  cb.sync = function() cb:SetChecked(get() and true or false) end
  if tooltip then tip(cb, tooltip) end
  return cb
end
local function Edit(parent, width, get, set, tooltip)
  local e = CreateFrame('EditBox', nil, parent, 'InputBoxTemplate')
  e:SetSize(width, 20); e:SetAutoFocus(false)
  if e.SetMaxLetters then e:SetMaxLetters(8) end
  local function apply(self)
    local v = tonumber(((self:GetText() or ''):gsub(',', '.')))
    if v then set(v) end
    self:ClearFocus()
    if WL.refresh then WL.refresh() end
  end
  e:SetScript('OnEnterPressed', apply)
  e:SetScript('OnEscapePressed', function(self) self:ClearFocus(); if WL.refresh then WL.refresh() end end)
  e:SetScript('OnEditFocusLost', function(self)
    local v = tonumber(((self:GetText() or ''):gsub(',', '.')))
    if v then set(v) end
  end)
  e.sync = function() if not e:HasFocus() then e:SetText(tostring(get())) end end
  if tooltip then tip(e, tooltip) end
  return e
end

-- one shared pop-up list for all dropdowns
local menu, menuCatcher, menuButtons = nil, nil, {}
local function hideMenu() if menu then menu:Hide() end; if menuCatcher then menuCatcher:Hide() end end
local function showMenu(anchor, items, onPick)
  if not menu then
    menuCatcher = CreateFrame('Button', nil, UIParent)
    menuCatcher:SetAllPoints(UIParent); menuCatcher:SetFrameStrata('FULLSCREEN')
    menuCatcher:SetScript('OnClick', hideMenu)
    menu = CreateFrame('Frame', 'WarlockSimMenu', UIParent, BackdropTemplateMixin and 'BackdropTemplate' or nil)
    menu:SetFrameStrata('FULLSCREEN_DIALOG'); menu:SetClampedToScreen(true)   -- a list that would run off the screen is moved up
    if menu.SetBackdrop then
      menu:SetBackdrop({ bgFile = 'Interface\\Buttons\\WHITE8X8', edgeFile = 'Interface\\Tooltips\\UI-Tooltip-Border', edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
      menu:SetBackdropColor(0.06, 0.05, 0.09, 0.98); menu:SetBackdropBorderColor(0.58, 0.51, 0.79, 1)
    end
  end
  local width = math.max(anchor:GetWidth(), 120)
  for i = 1, #items do
    local b = menuButtons[i]
    if not b then
      b = CreateFrame('Button', nil, menu)
      b:SetHeight(18)
      b.text = Text(b, 'GameFontHighlightSmall'); b.text:SetPoint('LEFT', 6, 0); b.text:SetJustifyV('MIDDLE')
      local hl = b:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(0.58, 0.51, 0.79, 0.35)
      menuButtons[i] = b
    end
    b.text:SetText(items[i].label)
    local need = (b.text.GetStringWidth and b.text:GetStringWidth() or 100) + 16
    if need > width then width = need end
    b:SetScript('OnClick', function() hideMenu(); onPick(items[i].value) end)
    b:Show()
  end
  for i = #items + 1, #menuButtons do menuButtons[i]:Hide() end
  -- one column; more only when the list is higher than the screen
  local rows = math.max(10, floor(((UIParent:GetHeight() or 768) - 28) / 18))
  local cols = math.max(1, math.ceil(#items / rows))
  rows = math.ceil(#items / cols)
  for i = 1, #items do
    local col = floor((i - 1) / rows)
    menuButtons[i]:ClearAllPoints()
    menuButtons[i]:SetPoint('TOPLEFT', menu, 'TOPLEFT', 4 + col * (width - 8), -4 - (i - 1 - col * rows) * 18)
    menuButtons[i]:SetWidth(width - 8)
  end
  menu:SetSize(cols * (width - 8) + 8, rows * 18 + 8)
  menu:ClearAllPoints(); menu:SetPoint('TOPLEFT', anchor, 'BOTTOMLEFT', 0, 0)
  menuCatcher:Show(); menu:Show()
end
-- items() -> { { value, label, short = for the closed box }, ... }; get() -> value; set(value). many() -> the text of the closed box:
-- a list to tick several in, it stays open until you click beside it
local function Dropdown(parent, width, items, get, set, tooltip, many)
  local d = CreateFrame('Button', nil, parent, BackdropTemplateMixin and 'BackdropTemplate' or nil)
  d:SetSize(width, 20)
  if d.SetBackdrop then
    d:SetBackdrop({ bgFile = 'Interface\\Buttons\\WHITE8X8', edgeFile = 'Interface\\Tooltips\\UI-Tooltip-Border', edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    d:SetBackdropColor(0.1, 0.09, 0.14, 0.9); d:SetBackdropBorderColor(0.45, 0.42, 0.55, 1)
  end
  d.text = Text(d, 'GameFontHighlightSmall'); d.text:SetPoint('LEFT', 6, 0); d.text:SetPoint('RIGHT', -14, 0); d.text:SetJustifyV('MIDDLE')
  if d.text.SetWordWrap then d.text:SetWordWrap(false) end
  local arrow = Text(d, 'GameFontHighlightSmall', 'v'); arrow:SetPoint('RIGHT', -5, 0)
  d:SetScript('OnClick', function(self)
    if menu and menu:IsShown() then hideMenu(); return end
    local function open()
      showMenu(self, items(), function(v) set(v); if WL.refresh then WL.refresh() end; if many then open() end end)
    end
    open()
  end)
  d.sync = function()
    if many then d.text:SetText(many()); return end
    local list, v, label = items(), get(), nil
    for i = 1, #list do if list[i].value == v then label = list[i].short or list[i].label end end
    d.text:SetText(label or (list[1] and list[1].label) or '')
  end
  if tooltip then tip(d, tooltip) end
  return d
end
-- a button that shows and hides part of a page: [+] / [-] and its label
local function Fold(parent, label, isOpen, onToggle, tooltip)
  local b = CreateFrame('Button', nil, parent)
  b:SetHeight(18)
  b.icon = b:CreateTexture(nil, 'ARTWORK'); b.icon:SetSize(14, 14); b.icon:SetPoint('LEFT', 0, 0)
  b.text = Text(b, 'GameFontNormal', label); b.text:SetPoint('LEFT', 18, 0); b.text:SetJustifyV('MIDDLE')
  local hl = b:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
  b:SetScript('OnClick', function() onToggle(); if WL.refresh then WL.refresh() end end)
  b.sync = function()
    b.icon:SetTexture(isOpen() and 'Interface\\Buttons\\UI-MinusButton-Up' or 'Interface\\Buttons\\UI-PlusButton-Up')
  end
  if tooltip then tip(b, tooltip) end
  return b
end

-- a small table: `widths` per column, `rows` rows (the first one the heading, the first column the row names)
local ROW_H = 15
local function Grid(parent, widths, rows)
  local g = { cells = {} }
  local total = 0
  for i = 1, #widths do total = total + widths[i] end
  g.frame = CreateFrame('Frame', nil, parent)
  g.frame:SetSize(total, rows * ROW_H + 2)
  local bg = g.frame:CreateTexture(nil, 'BACKGROUND'); bg:SetColorTexture(0, 0, 0, 0.35)
  bg:SetPoint('TOPLEFT', 0, -ROW_H); bg:SetSize(total, (rows - 1) * ROW_H + 2)
  local ln = g.frame:CreateTexture(nil, 'ARTWORK'); ln:SetColorTexture(0.58, 0.51, 0.79, 0.6)
  ln:SetPoint('TOPLEFT', 0, -ROW_H + 1); ln:SetSize(total, 1)
  for r = 1, rows do
    g.cells[r] = {}
    local x = 0
    for c = 1, #widths do
      local fs = Text(g.frame, (r == 1 or c == 1) and 'GameFontNormalSmall' or 'GameFontHighlightSmall')
      fs:SetPoint('TOPLEFT', x + (c == 1 and 4 or 0), -(r - 1) * ROW_H - 2); fs:SetWidth(widths[c] - (c == 1 and 4 or 0))
      fs:SetJustifyH(c == 1 and 'LEFT' or 'CENTER')
      if fs.SetWordWrap then fs:SetWordWrap(false) end
      g.cells[r][c] = fs
      x = x + widths[c]
    end
  end
  g.set = function(r, list) for c = 1, #widths do g.cells[r][c]:SetText(list[c] or '') end end
  return g
end

local syncers = {}
local function keep(w) syncers[#syncers + 1] = w; return w end
local function say(msg, bad) if foot.status then foot.status:SetText((bad and '|cffff6060' or '|cff80ff80') .. msg .. '|r') end end

-- is a text cut off at its right edge?
local function cutOff(fs)
  if fs:IsTruncated() then return true end
  return (fs:GetUnboundedStringWidth() or fs:GetStringWidth() or 0) > (fs:GetWidth() or 0)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- results: each of My DPS, What if and Builds has its own (a heading, a line under it, bars, notes)
-- ---------------------------------------------------------------------------------------------------------------------
local ROWS = 10
local PET_ROW = { melee = 'melee', brand = 'Demonic Brand' }
local function rowInfo(key, build)
  local target, bk = key:match('^x(%d):(.+)$')
  bk = bk or key
  local name, icon
  if bk:sub(1, 4) == 'pet:' then
    local p = bk:sub(5)
    local pet = build and build.pet and WL.DEFAULT_CONFIG.pets[build.pet]
    if p == 'melee' then name = (pet and pet.name or 'Demon') .. ' melee'
    elseif PET_ROW[p] then name = PET_ROW[p]
    else
      for _, pc in pairs(WL.DEFAULT_CONFIG.pets) do if pc.spell and pc.spell.key == p then name = pc.spell.name .. ' (' .. pc.name .. ')'; icon = pc.spell.id end end
    end
  elseif bk:sub(1, 5) == 'item:' then
    -- the Arcanite Dragonling's rows: item:<key> (its melee) and item:<key>:<spell> (Flame Buffet, Flame Breath)
    local ck, gk = bk:match('^item:([^:]+):(.+)$')
    local c = WL.DEFAULT_CONFIG.consumables[ck or bk:sub(6)]
    local gs = gk and c and c.guardian and c.guardian[gk]
    if gs then name, icon = gs.name .. ' (' .. c.name .. ')', gs.id
    else name = c and (c.name .. (c.guardian and ' (melee)' or '')) end
  elseif bk:sub(1, 11) == 'trinket:set' then
    local sf = WL.SET_FX and WL.SET_FX[tonumber(bk:sub(12))]
    name = sf and (sf.name .. ' (set bonus)')
  elseif bk:sub(1, 8) == 'trinket:' then
    local id = tonumber(bk:sub(9))
    local tf = (WL.TRINKET_FX and WL.TRINKET_FX[id]) or (WL.ITEM_FX and WL.ITEM_FX[id])
    name = tf and tf.name
  elseif bk == 'touchOfTheGrave' then name, icon = 'Touch of the Grave', 1260201
  elseif WL.SPELLS[bk] then 
    -- with the rank the build casts it at, when that is not the highest (Shadow Demo: Rank 2 beside the highest)
    local s = build and build.ranks and WL.spellsFor(WL.cfg, build)[bk] or WL.SPELLS[bk]
    name, icon = s.name .. WL.rankTag(s), s.id
  end
  name = name or bk
  if target then name = name .. ' (target ' .. target .. ')' end
  return name, icon
end
local function spellIcon(id)
  if not id or not (C_Spell and C_Spell.GetSpellTexture) then return nil end
  local ok, tex = pcall(C_Spell.GetSpellTexture, id)
  return ok and tex or nil
end

local WEIGHT_COLS = { { 'hitPct', 1, '1% hit' }, { 'critPct', 1, '1% crit' }, { 'hastePct', 1, '1% haste' }, { 'int', 10, '10 Intellect' }, { 'pierce', 10, '10 Pierce' } }
local LAST_H = 15                                          -- the line "Recast DoTs until" of My DPS
local function newView(parent, empty, withWeights)
  local v = { rows = {}, fit = ROWS, empty = empty }
  local f = CreateFrame('Frame', nil, parent)
  v.frame = f
  v.head = Line(f, 'GameFontNormalLarge', 0, 0, 130)
  if v.head.SetWordWrap then v.head:SetWordWrap(false) end
  v.subBtn = CreateFrame('Button', nil, f)
  v.subBtn:SetPoint('TOPLEFT', 0, -20); v.subBtn:SetPoint('TOPRIGHT', 0, -20); v.subBtn:SetHeight(14)
  v.sub = Text(v.subBtn, 'GameFontHighlightSmall'); v.sub:SetAllPoints()
  if v.sub.SetWordWrap then v.sub:SetWordWrap(false) end
  v.subBtn:SetScript('OnClick', function() if v.current and v.current.back then WL.showResult(v.current.back) end end)
  tip(v.subBtn, function() return v.old and 'These numbers belong to other settings, choices or gear than you have now. Nothing is simmed by itself. With everything back as it was, they count again.' .. (v.current.back and '\n\nClick: back to the ranking.' or '') or nil end)
  -- the Raid setup and the fight's length the result was simmed with
  v.setup = CreateFrame('Button', nil, f)
  v.setup:SetSize(128, 15); v.setup:SetPoint('TOPRIGHT', 0, -2)
  v.setup.text = Text(v.setup, 'GameFontHighlightSmall'); v.setup.text:SetAllPoints(); v.setup.text:SetJustifyH('RIGHT')
  if v.setup.text.SetWordWrap then v.setup.text:SetWordWrap(false) end
  v.setup:SetScript('OnClick', function() WL.selectPage('raid') end)
  tip(v.setup, 'The raid buffs, boss debuffs and consumables, and the length of the fight, this result was simmed with.\n\nClick: Raid setup, to change them.')
  v.setup:Hide()
  for i = 1, ROWS do
    local r = CreateFrame('Button', nil, f)
    r:SetPoint('TOPLEFT', 0, -38 - (i - 1) * 17); r:SetPoint('TOPRIGHT', 0, -38 - (i - 1) * 17); r:SetHeight(16)
    r.icon = r:CreateTexture(nil, 'ARTWORK'); r.icon:SetSize(14, 14); r.icon:SetPoint('LEFT', 0, 0)
    r.bar = CreateFrame('StatusBar', nil, r)
    r.bar:SetPoint('LEFT', 18, 0); r.bar:SetPoint('RIGHT', -56, 0); r.bar:SetHeight(14)
    r.bar:SetStatusBarTexture('Interface\\Buttons\\WHITE8X8'); r.bar:SetStatusBarColor(0.58, 0.51, 0.79, 0.55)
    r.bar:SetMinMaxValues(0, 1)
    r.label = Text(r.bar, 'GameFontHighlightSmall'); r.label:SetPoint('LEFT', 4, 0); r.label:SetJustifyV('MIDDLE')
    r.right = Text(r, 'GameFontHighlightSmall'); r.right:SetPoint('RIGHT', 0, 0); r.right:SetJustifyH('RIGHT')
    tip(r, function(self) return self.tipText end)
    r:SetScript('OnClick', function(self) if self.onClick then self.onClick() end end)
    r:Hide()
    v.rows[i] = r
  end
  v.info = Text(f, 'GameFontHighlightSmall')
  if v.info.SetSpacing then v.info:SetSpacing(2) end
  v.placeInfo = function() end
  if withWeights then                                     -- My DPS: what each stat is worth, as a table
    v.wt = Grid(f, { 82, 44, 46, 54, 66, 56, 76 }, 2)
    local head = { '|cffffd100Worth|r' }
    for i = 1, #WEIGHT_COLS do head[#head + 1] = WEIGHT_COLS[i][3] end
    head[#head + 1] = '1 SP ='
    v.wt.set(1, head)
    v.wt.frame:Hide()
    v.last = CreateFrame('Button', nil, f)                -- from when on a DoT is not recast any more (res.dotEnd)
    v.last:SetHeight(13)
    v.last.text = Text(v.last, 'GameFontHighlightSmall'); v.last.text:SetAllPoints()
    if v.last.text.SetWordWrap then v.last.text:SetWordWrap(false) end
    tip(v.last, function(self) return self.tipText end)
    v.last:Hide()
  end
  return v
end

local function setRows(v, rows)                          -- rows: { { label, share (0..1), right, icon, tip, onClick, color } }
  for i = 1, ROWS do
    local r, d = v.rows[i], i <= v.fit and rows[i] or nil
    if d then
      r.label:SetText(d.label); r.right:SetText(d.right or '')
      r.bar:SetValue(math.max(0, math.min(1, d.share or 0)))
      local c = d.color
      r.bar:SetStatusBarColor(c and c[1] or 0.58, c and c[2] or 0.51, c and c[3] or 0.79, c and c[4] or 0.55)
      if d.icon then r.icon:SetTexture(d.icon); r.icon:Show() else r.icon:Hide() end
      r.tipText, r.onClick = d.tip, d.onClick
      r:Show()
    else r:Hide() end
  end
end

-- The line "Recast DoTs until" and its tooltip, from a result's dotEnd (Sim.lua payCollector); nil without one.
local function lastDots(rows)
  if type(rows) ~= 'table' then return nil end
  local function half(x) return floor(2 * x + 0.5) / 2 end
  local function secs(x) return (string.format('%.1f', x):gsub('%.0$', '')) end
  local line, list, range = {}, {}, false
  for i = 1, #rows do
    local r = rows[i]
    local name, lo, hi = WL.SPELLS[r.spell].name, half(r.lo), half(r.hi)
    if not r.trance then line[#line + 1] = name .. ' ' .. (hi - lo > 1 and secs(lo) .. '-' or '') .. secs(hi) .. ' s' end
    if hi - lo > 1 then range = true end
    list[#list + 1] = name .. (r.trance and ' (free Shadow Bolt from Nightfall ready)' or '') .. ': ' .. (hi - lo > 1 and secs(lo) .. ' to ' .. secs(hi) or 'about ' .. secs(hi)) .. ' s'
  end
  if #line == 0 then return nil end
  return '|cffffd100Recast DoTs until:|r ' .. table.concat(line, ', ') .. ' left',
    'Near the end a DoT cannot run its full time any more. Recasting it pays off only while the ticks that still land do at least as much damage as your next spell would in the same time. The sim plays by this; the helper bar uses a shorter form of it.\n\n|cffffd100Recast if the boss lives at least|r\n'
    .. table.concat(list, '\n') .. (range and '\n\nA range: it depends on which spell is ready at that moment.' or '') .. '\n\nFor your character and the settings of this result.'
end

local function showSingle(v, res, build, raceKey, weights, notes, fromRank)
  local race = WL.RACES[raceKey] and WL.RACES[raceKey].name or raceKey
  v.head:SetText(string.format('%s DPS  |cffaaaaaa+- %s|r', fmt(res.dps, 1), fmt(res.dpsErr, 1)))
  v.sub:SetText(string.format('%s - %s - %d fights of about %d s%s', build.short or 'Build', race, res.iterations, floor(res.avgDuration + 0.5), fromRank and '   |cff9482c9(click here: back to the ranking)|r' or ''))
  local list, total = {}, 0
  for k, r in pairs(res.bySpell) do
    if r.dmg > 0 then list[#list + 1] = { key = k, r = r }; total = total + r.dmg end
  end
  table.sort(list, function(a, b) return a.r.dmg > b.r.dmg end)
  local rows, other = {}, 0
  local top = list[1] and list[1].r.dmg or 1
  for i = 1, #list do
    local k, r = list[i].key, list[i].r
    if i < v.fit or #list == v.fit then
      local name, icon = rowInfo(k, build)
      local hits = r.hits + r.ticks
      rows[#rows + 1] = { label = name, share = r.dmg / top, right = string.format('%s%%', fmt(100 * r.dmg / total, 1)), icon = spellIcon(icon),
        tip = string.format('%s\n%s DPS (%s%% of your damage)\n%s casts a fight%s\nCrits: %s%% of hits and ticks%s', name, fmt(r.dmg / res.avgDuration, 1), fmt(100 * r.dmg / total, 1), fmt(r.casts, 1),
          r.misses > 0 and string.format(', %s missed', fmt(r.misses, 1)) or '', fmt(hits > 0 and 100 * (r.crits + r.tickCrits) / hits or 0, 1),
          r.castTime > 0 and string.format('\nDamage per second of cast time: %s', fmt(r.dmg / r.castTime, 0)) or '') }
    else other = other + r.dmg end
  end
  if other > 0 then rows[#rows + 1] = { label = 'Everything else', share = other / top, right = string.format('%s%%', fmt(100 * other / total, 1)) } end
  setRows(v, rows)
  local lines = {}
  local table1 = v.wt and weights and weights.sp and weights.sp > 0
  if v.wt then
    v.wt.frame:SetShown(table1 and true or false)
    if table1 then
      local row = { 'in spell power' }
      for i = 1, #WEIGHT_COLS do local c = WEIGHT_COLS[i]; row[#row + 1] = fmt(weights[c[1]] * c[2] / weights.sp, 1) end
      row[#row + 1] = fmt(weights.sp, 2) .. ' DPS'
      v.wt.set(2, row)
    end
  end
  if table1 and weights.sta then
    -- sim v281: Undead - Touch of the Grave hits by your maximum health, so Stamina is worth a little
    lines[#lines + 1] = string.format('|cffaaaaaa10 Stamina = %s spell power (Touch of the Grave hits harder with more health)|r', fmt(weights.sta * 10 / weights.sp, 1))
  elseif table1 then
  elseif weights and weights.sp and weights.sp > 0 then
    local function eq(k, per) return fmt(weights[k] * per / weights.sp, 1) end
    lines[#lines + 1] = string.format('|cffffd100Worth in spell power:|r 1%% hit = %s   1%% crit = %s   1%% haste = %s', eq('hitPct', 1), eq('critPct', 1), eq('hastePct', 1))
    lines[#lines + 1] = string.format('10 Intellect = %s   10 Spell Pierce = %s%s   |cffaaaaaa(1 spell power = %s DPS)|r', eq('int', 10), eq('pierce', 10),
      weights.sta and ('   10 Stamina = ' .. eq('sta', 10)) or '', fmt(weights.sp, 2))
  elseif weights then
    lines[#lines + 1] = 'Stat weights: spell power gave no gain in this run (try more fights).'
  elseif v.current and v.current.weightsPending then
    lines[#lines + 1] = v.current.stopped and '|cffaaaaaaStat weights: not finished, the sim was stopped.|r' or '|cffaaaaaaStat weights: still simming...|r'
  end
  lines[#lines + 1] = string.format('|cffaaaaaaLife Taps a fight: %s   lowest mana: %s   threat: %s a second%s|r', fmt(res.lifeTaps, 1), fmt(res.minMana, 0), fmt(res.tps, 0),
    res.mana.oomAvg > 0 and '   |cffff6060out of mana at times|r' or '')
  for i = 1, #(notes or {}) do lines[#lines + 1] = '|cffffb060' .. notes[i] .. '|r' end
  if WL.char and (WL.char.level or 60) < 60 then lines[#lines + 1] = string.format('|cffffb060A level 60 number: you are level %d.|r', WL.char.level) end
  v.info:SetText(table.concat(lines, '\n'))
  if v.last then
    local line, more = lastDots(res.dotEnd)
    v.last.text:SetText(line or ''); v.last.tipText = more; v.last:SetShown(line ~= nil)
  end
  v.placeInfo(table1 and 2 * ROW_H + 8 or 0)
end

local function showRank(v, r)
  local best = r.rows[1]
  v.head:SetText(string.format('Best with your gear: %s', best.build.short or best.build.key))
  local race = WL.RACES[r.race] and WL.RACES[r.race].name or r.race
  v.sub:SetText(string.format('%d builds with your gear - %s - %d fights each. Click a build for its spells.', #r.rows, race, best.res.iterations))
  local rows = {}
  for i = 1, math.min(#r.rows, ROWS) do
    local row = r.rows[i]
    local mine = row.build.key == 'character'              -- your own character among the sim's builds: gold, so it stands out
    rows[i] = { label = (mine and '|cffffd100' or '') .. i .. '  ' .. (row.build.short or row.build.key) .. (mine and '  (you)|r' or ''), share = row.res.dps / best.res.dps,
      right = (mine and '|cffffd100' or '') .. fmt(row.res.dps, 1) .. (mine and '|r' or ''), color = mine and { 1, 0.82, 0, 0.6 } or nil,
      tip = string.format('%s\n%s DPS (+- %s)\n%s%% behind the best\n%s', row.build.name or row.build.short or '', fmt(row.res.dps, 1), fmt(row.res.dpsErr, 1), fmt(100 * (1 - row.res.dps / best.res.dps), 1), row.build.notes or ''),
      onClick = function() WL.showResult({ kind = 'single', res = row.res, build = row.build, race = r.race, back = r }) end }
  end
  setRows(v, rows)
  v.info:SetText((r.pending and (r.stopped and ('|cffffb060The sim was stopped: ' .. r.pending .. (r.pending == 1 and ' build is' or ' builds are') .. ' missing.|r\n') or ('|cffaaaaaa' .. r.pending .. ' more to come...|r\n')) or '') .. '|cffaaaaaaDifferences smaller than the +- of two builds are noise. More fights (Options) tell close builds apart.|r')
end

local function signed(x, d) return (x >= 0 and '+' or '') .. fmt(x, d) end
-- "What if": the change in DPS, and which spells it came from
local function showWhatIf(v, r)
  v.head:SetText(string.format('%s%s DPS|r  |cffaaaaaa+- %s|r', r.diff >= 0 and '|cff40ff40' or '|cffff6060', signed(r.diff, 1), fmt(r.err, 1)))
  v.sub:SetText(string.format('What if %s:  %s -> %s DPS', WL.describeStats(r.delta, true), fmt(r.base.dps, 1), fmt(r.res.dps, 1)))
  local list, seen, dur = {}, {}, r.base.avgDuration > 0 and r.base.avgDuration or 1
  for _, by in ipairs({ r.base.bySpell, r.res.bySpell }) do
    for k in pairs(by) do
      if not seen[k] then
        seen[k] = true
        local d = ((r.res.bySpell[k] and r.res.bySpell[k].dmg or 0) - (r.base.bySpell[k] and r.base.bySpell[k].dmg or 0)) / dur
        if math.abs(d) >= 0.05 then list[#list + 1] = { key = k, d = d } end
      end
    end
  end
  table.sort(list, function(a, b) return math.abs(a.d) > math.abs(b.d) end)
  local rows, top = {}, list[1] and math.abs(list[1].d) or 1
  for i = 1, math.min(#list, ROWS) do
    local name, icon = rowInfo(list[i].key, r.build)
    local d = list[i].d
    rows[i] = { label = name, share = math.abs(d) / top, right = signed(d, 1), icon = spellIcon(icon), color = d >= 0 and { 0.25, 0.75, 0.3, 0.6 } or { 0.85, 0.3, 0.3, 0.6 },
      tip = string.format('%s\n%s DPS from this spell with the change', name, signed(d, 1)) }
  end
  setRows(v, rows)
  local lines, only, amount = {}, nil, 0
  for k, x in pairs(r.delta) do if x ~= 0 then if only then only = false else only, amount = k, x end end end
  if only then lines[#lines + 1] = string.format('|cffffd100That is %s DPS for each %s.|r', signed(r.diff / amount, 2), WL.describeStats({ [only] = 1 })) end
  lines[#lines + 1] = string.format('|cffaaaaaaBoth sides play the same %d fights, so the change is measured to within the +-.|r', r.res.iterations)
  for i = 1, #(r.notes or {}) do lines[#lines + 1] = '|cffffb060' .. r.notes[i] .. '|r' end
  v.info:SetText(table.concat(lines, '\n'))
end

-- a result made with other settings, choices or gear than the ones of now: it stays, greyed, and says so
local OLD_WORDS = { dps = 'press Sim', whatif = 'press the change again', builds = 'press Rank builds' }
local function showOld(v)
  local a = v.old and 0.45 or 1
  v.head:SetAlpha(a); v.info:SetAlpha(a); v.setup:SetAlpha(a)
  if v.wt then v.wt.frame:SetAlpha(a); v.last:SetAlpha(a) end
  for i = 1, ROWS do v.rows[i]:SetAlpha(a) end
  if v.old then v.sub:SetText('|cffff8040Settings, gear or buffs changed since: ' .. OLD_WORDS[v.page] .. ' for new numbers.|r   ' .. (v.sub:GetText() or '')) end
end
local function render(v)
  local r = v.current
  if v.wt then v.wt.frame:Hide(); v.last:Hide() end
  v.placeInfo(0)
  if not r then
    v.head:SetText(v.empty[1]); v.sub:SetText(v.empty[2])
    setRows(v, {}); v.info:SetText('')
  elseif r.kind == 'rank' then showRank(v, r)
  elseif r.kind == 'whatif' then showWhatIf(v, r)
  else showSingle(v, r.res, r.build, r.race, r.weights, r.notes, r.back ~= nil) end
  showOld(v)
  local setup = r and (r.back or r).setup
  v.setup:SetShown(setup ~= nil); v.setup.text:SetText(setup and ('|cff9482c9' .. setup .. '|r') or '')
  if v.onRender then v.onRender(r) end
end
-- puts a page's result at `top` (pixels from the page's top) with `height` left for it: as many bars as fit
local function placeView(v, top, height)
  v.frame:ClearAllPoints()
  v.frame:SetPoint('TOPLEFT', 0, -top); v.frame:SetPoint('TOPRIGHT', 0, -top)
  v.frame:SetHeight(math.max(60, height))
  local under = v.wt and 2 * ROW_H + 8 + LAST_H or 0         -- the stat table and the DoT line
  v.fit = math.max(3, math.min(ROWS, floor((height - 38 - 70 - under) / 17)))
  if v.wt and height - (38 + v.fit * 17 + 4) - under < 40 then v.fit = 2 end   -- the smallest window with More choices open: room for the text below
  local below = 38 + v.fit * 17 + 4
  if v.wt then v.wt.frame:ClearAllPoints(); v.wt.frame:SetPoint('TOPLEFT', 0, -below) end
  v.placeInfo = function(extra)
    if v.last and v.last:IsShown() then
      v.last:ClearAllPoints(); v.last:SetPoint('TOPLEFT', 0, -below - extra); v.last:SetPoint('TOPRIGHT', 0, -below - extra)
      extra = extra + LAST_H
    end
    v.info:ClearAllPoints()
    v.info:SetPoint('TOPLEFT', 0, -below - extra); v.info:SetPoint('TOPRIGHT', 0, -below - extra)
  end
  render(v)
end

-- Which page shows a result: a ranking and a build picked from it on Builds, a What if on What if, the rest on My DPS.
function WL.showResult(r)
  if not main or (r and (r.kind == 'history' or r.kind == 'worth')) then return end   -- the History page reads its kills itself, Raid setup its list
  local k = 'dps'
  if r and (r.kind == 'rank' or (r.kind == 'single' and r.back)) then k = 'builds' elseif r and r.kind == 'whatif' then k = 'whatif' end
  views[k].current, views[k].old = r, r ~= nil and not WL.resultIsNow(r)
  render(views[k])
end
-- the page that is open, looked at again: does its result still belong to what is set and worn now?
local function lookAtResult()
  local v = main and views[WL.db.options.page]
  if not (v and v.current) then return end
  local old = not WL.resultIsNow(v.current)
  if old ~= v.old then v.old = old; render(v) end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- pages
-- ---------------------------------------------------------------------------------------------------------------------
local PET_NAMES = { imp = 'Imp', succubus = 'Succubus', felhunter = 'Felhunter', voidwalker = 'Voidwalker' }
local function startSim(fn)
  if WL.jobRunning() then return end
  hideMenu()
  local ok, err = fn()
  if ok == false and err then say(err, true) end
  WL.refresh()
end
-- Sim and What if read your character first (out of combat), so what is simmed is what you wear right now.
local function readNow()
  if InCombatLockdown and InCombatLockdown() then return end
  local ch, err = WL.doReadCharacter()
  if not ch and not WL.char then return err end
end
local function simMine()
  startSim(function()
    local err = readNow()
    if err then return false, err end
    return WL.simCharacter()
  end)
end
local function opts() return WL.db.options end

-- My DPS: who you are, the rotation and demon, your result
local function characterTip()
  local ch = WL.char
  if not ch then return 'Your character is read when the window opens and when you press Sim (not in combat): your talents, race, demon and the numbers on your character sheet.' end
  local s, g = ch.sheet, ch.gear
  local school = ''
  if (g.shadowSp or 0) > 0 then school = school .. ' +' .. fmt(g.shadowSp) .. ' Shadow' end
  if (g.fireSp or 0) > 0 then school = school .. ' +' .. fmt(g.fireSp) .. ' Fire' end
  local lines = { '|cffffd100What the addon noticed|r' }
  if school ~= '' then lines[#lines + 1] = 'School power on top of your spell power:' .. school .. '.' end
  local on = {}
  for k in pairs(ch.buffsOnYou or {}) do on[#on + 1] = WL.DEFAULT_CONFIG.buffs[k].name end
  table.sort(on)
  if #on > 0 then lines[#lines + 1] = '\nTaken off your numbers (Raid setup decides): ' .. table.concat(on, ', ') .. '.' end
  if #(ch.otherAuras or {}) > 0 then lines[#lines + 1] = 'Also on you; if they give stats, they count as gear: ' .. table.concat(ch.otherAuras, ', ') .. '.' end
  local pp = WL.prepullWorn(ch.worn)
  if pp then
    lines[#lines + 1] = pp.fx.name .. ': ' .. WL.prepullText(pp.fx) .. ', up the whole fight.' ..
      ((ch.state and ch.state.prepull == true) and ' It was on you while you were read, so it was taken off your numbers: it counts once.' or '')
    local rep = WL.prepullReplaced(WL.cfg)[pp.id]                -- the same buff from a party member is ticked: they do not stack
    if rep then lines[#lines] = lines[#lines] .. ' ' .. rep.name .. ' is on (Raid setup), so your own Use adds nothing: the two do not stack.' end
  end
  if ch.weaponEffect then lines[#lines + 1] = 'Your weapon has a temporary effect (stone or oil): its bonus is in your numbers.' end
  local fx, fxOff = WL.wornEffectNames(ch.worn, true, WL.cfg)
  if #fx > 0 then lines[#lines + 1] = 'What these do counts in the fight: ' .. table.concat(fx, ', ') .. ' (when trinkets are used: Raid setup).' end
  if #fxOff > 0 then lines[#lines + 1] = 'Not counted, only the item\'s stats: ' .. table.concat(fxOff, ', ') .. ' (Count item summons is off: Raid setup).' end
  if #lines == 1 then lines[#lines + 1] = 'Nothing besides your numbers.' end
  return table.concat(lines, '\n')
end
local function characterWarnings(ch)
  local w = {}
  local _, points = WL.talentSplit(ch.talents)
  if ch.level and ch.level < 60 then w[#w + 1] = string.format('Level %d: the sim plays your numbers as a level 60 Warlock (level 60 spells, a level 63 boss), so the DPS is what that would do. Item and stat comparisons still give a rough idea.', ch.level) end
  if points ~= 51 and (ch.level or 60) >= 60 then w[#w + 1] = string.format('%d talent points found (51 expected).', points) end
  for i = 1, #ch.notes do w[#w + 1] = ch.notes[i] end
  return w
end
-- The first steps (WL.db.firstSteps, Core.lua): for someone new, in the place of the empty result. Gone for good after the first
-- result or with the x.
local FIRST_ROW = 24
local function buildFirstSteps(p)
  local f = CreateFrame('Frame', nil, p)
  f:SetPoint('TOPLEFT', p.view.frame, 'TOPLEFT', 0, 0); f:SetPoint('TOPRIGHT', p.view.frame, 'TOPRIGHT', 0, 0); f:SetHeight(26 + 3 * FIRST_ROW + 22)
  local bg = f:CreateTexture(nil, 'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.35)
  local title = Text(f, 'GameFontNormal', 'Your first sim in three steps'); title:SetPoint('TOPLEFT', 8, -7)
  local x = CreateFrame('Button', nil, f, 'UIPanelCloseButton')
  x:SetSize(22, 22); x:SetPoint('TOPRIGHT', 0, 0)
  x:SetScript('OnClick', function() WL.db.firstSteps = false; WL.refresh() end)
  tip(x, 'Hides these steps for good.')
  f.rows = {}
  for i = 1, 3 do
    local r = { num = Text(f, 'GameFontNormal', i .. '.'), tick = f:CreateTexture(nil, 'ARTWORK'), text = Text(f, 'GameFontHighlightSmall') }
    local y = -26 - (i - 1) * FIRST_ROW
    r.num:SetPoint('TOPLEFT', 10, y - 5)
    r.tick:SetSize(16, 16); r.tick:SetPoint('TOPLEFT', 6, y - 3); r.tick:SetTexture('Interface\\RaidFrame\\ReadyCheck-Ready')
    r.text:SetPoint('TOPLEFT', 30, y - 6); r.text:SetPoint('TOPRIGHT', i == 2 and -112 or -8, y - 6)
    if r.text.SetWordWrap then r.text:SetWordWrap(false) end
    f.rows[i] = r
  end
  f.raid = Button(f, 'Raid setup', 96, function() WL.selectPage('raid') end, 'Opens Raid setup: the raid buffs, boss debuffs and consumables you usually have, and how long the fight is.')
  f.raid:SetPoint('TOPRIGHT', -8, -26 - FIRST_ROW - 1)
  f.item = Line(f, 'GameFontDisableSmall', 30, -26 - 3 * FIRST_ROW - 4, 8)
  if f.item.SetWordWrap then f.item:SetWordWrap(false) end
  f.sync = function()
    local steps = WL.db.firstSteps
    local show = type(steps) == 'table' and p.view.current == nil
    f:SetShown(show); p.view.frame:SetShown(not show)
    if not show then return end
    local done = { WL.char ~= nil, steps.raid == true, false }
    f.rows[1].text:SetText(done[1] and 'Your character is read, by itself.' or 'Your character is read by itself shortly after the fight.')
    f.rows[2].text:SetText('Check Raid setup: which buffs do you usually have?')
    f.rows[3].text:SetText('Press Sim, at the top right.')
    for i = 1, 3 do f.rows[i].tick:SetShown(done[i]); f.rows[i].num:SetShown(not done[i]) end
    local click = WL.itemClickText()
    f.item:SetText(click and ('Later: ' .. click .. ' any item to sim it.') or '')
  end
  return f
end
-- the first result is there (any sim you started): the steps have done their job
local function firstStepsDone(res)                          -- kills and loot rolls are simmed by themselves: they do not count
  if res and res.kind ~= 'history' and res.kind ~= 'roll' and WL.db.firstSteps then WL.db.firstSteps = false end
end
local function buildDpsPage(p)
  p.who = Line(p, 'GameFontNormal', 0, 0, 100)
  p.sim = Button(p, 'Sim', 90, simMine, 'Reads your character (out of combat) and plays the fights: your DPS, the share of each spell and (if switched on in Options) what each stat is worth.')
  p.sim:SetPoint('TOPRIGHT', 0, 3)
  p.infoBtn = CreateFrame('Button', nil, p)
  p.infoBtn:SetPoint('TOPLEFT', 0, -18); p.infoBtn:SetPoint('TOPRIGHT', -100, -18); p.infoBtn:SetHeight(14)
  p.info = Text(p.infoBtn, 'GameFontDisableSmall'); p.info:SetAllPoints()
  if p.info.SetWordWrap then p.info:SetWordWrap(false) end
  tip(p.infoBtn, function()
    local t = characterTip()
    local w = WL.char and characterWarnings(WL.char) or {}
    local bn = WL.char and WL.characterBuildNow()
    local sw = bn and WL.sacrificeWarning(bn, WL.findTemplate(bn.template))
    if sw then w[#w + 1] = sw end
    if #w > 0 then t = t .. '\n\n|cffffb060' .. table.concat(w, '\n') .. '|r' end
    return t
  end)
  -- your numbers as a table: the character sheet and what the sim counts as your gear
  p.stats = Grid(p, { 52, 38, 44, 34, 36, 36, 38, 34, 38, 46, 30, 38 }, 4)
  p.stats.frame:SetPoint('TOPLEFT', 0, -36)
  p.stats.set(1, { '', 'SP', 'Shadow', 'Fire', 'Hit', 'Crit', 'Haste', 'Int', 'Spirit', 'Stamina', 'Mp5', 'Pierce' })
  p.stats.set(2, { 'Sheet' }); p.stats.set(3, { 'As gear' }); p.stats.set(4, { 'In fight' })
  local statTip = CreateFrame('Frame', nil, p.stats.frame); statTip:SetAllPoints()
  local STAT_TIP = 'SP: spell power. Shadow / Fire: the spell power of your Shadow and Fire spells (your spell power plus what adds to that school only).\n\nSheet: the numbers on your character sheet (spell power, hit, crit and haste as the game shows them; the hit has Suppression in it).\n\nAs gear: what the sim counts as your gear - the sheet without your base stats, without the hit of Suppression and without the raid buffs it takes off (Raid setup decides those). The line below says what your talents add.\n\nIn fight: what the sim plays with - your gear, base stats and race plus everything ticked in Raid setup (raid buffs, consumables, a stone) and the talents that add stats. Hit and crit without the talents for single spells (the line below). Raid setup -> None leaves only your character.'
  tip(statTip, function()
    return STAT_TIP .. (p.fightTip and ('\n\n|cffffd100Added in the fight:|r\n' .. p.fightTip) or '')
  end)
  -- what your talents add to hit and crit, and your chance to hit a boss (the tooltip names the talents)
  p.talents = Line(p, 'GameFontHighlightSmall', 0, -36 - 4 * ROW_H - 6, 0, '')
  if p.talents.SetWordWrap then p.talents:SetWordWrap(false) end
  local talentTip = CreateFrame('Frame', nil, p)
  talentTip:SetPoint('TOPLEFT', 0, -36 - 4 * ROW_H - 6); talentTip:SetPoint('TOPRIGHT', 0, -36 - 4 * ROW_H - 6); talentTip:SetHeight(ROW_H)
  tip(talentTip, function() return p.talentsTip end)
  local y0 = -36 - 5 * ROW_H - 14
  local l1 = Text(p, 'GameFontNormalSmall', 'Rotation'); l1:SetPoint('TOPLEFT', 0, y0 - 4)
  p.rotation = keep(Dropdown(p, 200, function()
    local list = WL.templates()
    local near = WL.char and WL.findTemplate(WL.bestTemplate(WL.char.talents, list, WL.char.pet))
    near = near and (near.short or near.key)
    local items = { { value = 'auto', label = 'Automatic (closest: ' .. (near or 'known once you are read') .. ')', short = 'Automatic' .. (near and ': ' .. near or '') } }
    for i = 1, #list do items[#items + 1] = { value = list[i].key, label = (list[i].short or list[i].key) .. (list[i].imported and ' (loaded)' or '') } end
    return items
  end, function() return WL.findTemplate(opts().template) and opts().template or 'auto' end,
  function(v) opts().template = v ~= 'auto' and v or nil end,
    'Your talents and demon come from your character. The order in which spells are cast (the priority list) is taken from this build. "Automatic" always takes the build closest to your talents, also after you change them; a build code from the website (Codes) adds its own.\n\nKept for each of your characters, like the demon and the choices below.'))
  p.rotation:SetPoint('TOPLEFT', 56, y0)
  local function demonItems(auto, extra)
    local items = { { value = 'auto', label = auto } }
    local keys = { 'imp', 'succubus', 'felhunter', 'voidwalker' }
    for i = 1, 4 do items[#items + 1] = { value = keys[i], label = PET_NAMES[keys[i]] } end
    items[#items + 1] = { value = 'none', label = extra }
    return items
  end
  local l2 = Text(p, 'GameFontNormalSmall', 'Demon'); l2:SetPoint('TOPLEFT', 266, y0 - 4)
  local demon = keep(Dropdown(p, 130, function()
    return demonItems('As read: ' .. ((WL.char and WL.char.pet and PET_NAMES[WL.char.pet]) or 'none'), 'None')
  end, function() return opts().pet end, function(v) opts().pet = v end, 'The demon that fights with you in the sim.'))
  demon:SetPoint('TOPLEFT', 310, y0)
  p.more = keep(Fold(p, 'More choices', function() return opts().dpsMore end, function() opts().dpsMore = not opts().dpsMore; p.layout() end,
    'The demon given up with Demonic Sacrifice, and a weapon stone.'))
  p.more:SetPoint('TOPLEFT', 0, y0 - 26); p.more:SetWidth(140)
  p.moreRow = CreateFrame('Frame', nil, p)
  p.moreRow:SetPoint('TOPLEFT', 0, y0 - 48); p.moreRow:SetPoint('TOPRIGHT', 0, y0 - 48); p.moreRow:SetHeight(22)
  local l3 = Text(p.moreRow, 'GameFontNormalSmall', 'Sacrificed'); l3:SetPoint('TOPLEFT', 0, -4)
  keep(Dropdown(p.moreRow, 130, function()
    return demonItems('As read: ' .. ((WL.char and WL.char.sacrifice and PET_NAMES[WL.char.sacrifice]) or 'none'), 'None')
  end, function() return opts().sacrifice end, function(v) opts().sacrifice = v end,
    'The demon given up with Demonic Sacrifice before the fight. Read from the buff on you; pick it here if the addon did not find it.')):SetPoint('TOPLEFT', 62, 0)
  local l4 = Text(p.moreRow, 'GameFontNormalSmall', 'Weapon stone'); l4:SetPoint('TOPLEFT', 204, -4)
  keep(Dropdown(p.moreRow, 160, function()
    return { { value = 'sheet', label = 'Already in my numbers (or none)' }, { value = 'spellstone', label = 'Add a Major Spellstone' }, { value = 'firestone', label = 'Add a Major Firestone' } }
  end, function() return opts().stone end, function(v) opts().stone = v end,
    'If a Spellstone or Firestone was active while your character was read, its bonus is inside your numbers already: leave this on the first choice. Pick a stone here only if you read your character without one.\n\nOn the first choice no stone is added at all, whatever the stone in Raid setup says (also not for the ready builds compared with your numbers). A stone picked here counts while the stone in Raid setup is on Auto; a single stone picked in Raid setup counts for every build, yours too. One stone at a time, never two.')):SetPoint('TOPLEFT', 286, 0)
  p.view = newView(p, { 'No result yet', 'Press Sim: your character is read and played.' }, true)
  views.dps = p.view; p.view.page = 'dps'
  p.first = buildFirstSteps(p)
  p.view.onRender = p.first.sync
  p.layout = function()
    local open = opts().dpsMore and true or false
    p.moreRow:SetShown(open)
    local top = -y0 + (open and 76 or 52)
    placeView(p.view, top, (p.ph or 380) - top)
  end
  p.sync = function()
    local ch = WL.char
    p.first.sync()
    if p.sim.SetEnabled then p.sim:SetEnabled(not WL.jobRunning()) end
    if not ch then
      p.who:SetText('No character read yet')
      p.info:SetText('Your character is read when you press Sim (not in combat).')
      p.stats.set(2, { 'Sheet' }); p.stats.set(3, { 'As gear' }); p.stats.set(4, { 'In fight' }); p.fightTip = nil
      p.talents:SetText(''); p.talentsTip = nil
      return
    end
    local split = WL.talentSplit(ch.talents)
    local race = WL.RACES[ch.raceKey] and WL.RACES[ch.raceKey].name or '?'
    p.who:SetText(string.format('%s - %s - level %s - %s', tostring(ch.name), race, tostring(ch.level or '?'), split))
    local when = (ch.readAt or 0) > 0 and ('Read ' .. date('%d %b, %H:%M', ch.readAt)) or 'Read before'
    local w = #characterWarnings(ch)
    local bn = WL.characterBuildNow()
    local sacWarn = bn and WL.sacrificeWarning(bn, WL.findTemplate(bn.template))
    p.info:SetText(when .. (ch.restored and ' (kept over the reload: Sim reads it again)' or '') .. (sacWarn and ('   |cffffb060' .. (bn.sacrifice and 'Not the demon your rotation sacrifices' or 'No sacrificed demon found') .. ': hover here|r') or '   |cff9482c9what the addon noticed: hover here|r') .. (w > 0 and string.format('   |cffffb060%d note%s|r', w, w > 1 and 's' or '') or ''))
    local s, g = ch.sheet, ch.gear
    p.stats.set(2, { 'Sheet', fmt(s.sp), fmt(s.spShadow or s.sp), fmt(s.spFire or s.sp), pct1(s.hit), pct1(s.crit), pct1(s.haste), fmt(s.int), fmt(s.spi), fmt(s.sta), fmt(s.mp5), fmt(s.pierce) })
    local line, ttip = WL.talentHitCrit(ch.talents, g.hitPct)
    p.talents:SetText(line); p.talentsTip = ttip
    p.stats.set(3, { 'As gear', fmt(g.sp), fmt(g.sp + (g.shadowSp or 0)), fmt(g.sp + (g.fireSp or 0)), pct1(g.hitPct), pct1(g.critPct), pct1(g.hastePct), fmt(g.int), fmt(g.spi), fmt(g.sta), fmt(g.mp5 or 0), fmt(g.pierce or 0) })
    -- in the fight: the sim's own totals with the Raid setup (hit as the sheet shows it: without the boss's base chance)
    local f = WL.fightStats(ch)
    if f then
      local haste = ((1 + (f.hastePct or 0) / 100) * (f.speedMult or 1) - 1) * 100
      local sh, fi = f.schoolSp and f.schoolSp.shadow or 0, f.schoolSp and f.schoolSp.fire or 0
      p.stats.set(4, { 'In fight', fmt(f.sp), fmt(f.sp + sh), fmt(f.sp + fi), pct1((f.hitPctUncapped or 0) - WL.cfg.combat.baseHitPct), pct1(f.critPct), pct1(haste),
        fmt(f.int), fmt(f.spi), fmt(f.sta), fmt(f.mp5 or 0), fmt(f.pierce or 0) })
      p.fightTip = WL.fightStatsTip(f)
    else
      p.stats.set(4, { 'In fight' }); p.fightTip = nil
    end
  end
end

-- What if: your character with a little more (or less) of a stat
local WHATIF_BOXES = { { 'sp', 'Spell power' }, { 'shadowSp', 'Shadow power' }, { 'fireSp', 'Fire power' }, { 'hit', 'Hit %' }, { 'crit', 'Crit %' },
                       { 'haste', 'Haste %' }, { 'int', 'Intellect' }, { 'spi', 'Spirit' }, { 'sta', 'Stamina' }, { 'pierce', 'Spell Pierce' }, { 'mp5', 'Mana per 5' } }
local WHATIF_QUICK = { { '+10 SP', 'sp', 10 }, { '+1% hit', 'hit', 1 }, { '+1% crit', 'crit', 1 }, { '+1% haste', 'haste', 1 }, { '+20 Int', 'int', 20 } }
local function buildWhatIfPage(p)
  local change, boxes, quick = {}, {}, {}
  local function simChange()
    for i = 1, #boxes do                                  -- what is typed counts, even if the box still has the cursor
      local v = tonumber(((boxes[i]:GetText() or ''):gsub(',', '.')))
      change[WHATIF_BOXES[i][1]] = v or 0
    end
    startSim(function()
      local err = readNow()
      if err then return false, err end
      return WL.simWhatIf(copy(change))
    end)
  end
  for i = 1, #WHATIF_QUICK do
    local q = WHATIF_QUICK[i]
    local b = Button(p, q[1], 78, function()
      for k in pairs(change) do change[k] = 0 end
      change[q[2]] = q[3]
      for j = 1, #boxes do boxes[j]:ClearFocus(); boxes[j].sync() end
      simChange()
    end, 'Sims your character as it is and with ' .. WL.describeStats({ [q[2]] = q[3] }, true) .. ', and shows the difference. Both sides play the same fights, so even a small change shows.')
    b:SetPoint('TOPLEFT', (i - 1) * 84, 0)
    quick[i] = b
  end
  p.own = keep(Fold(p, 'Your own change', function() return opts().whatifOwn end, function() opts().whatifOwn = not opts().whatifOwn; p.layout() end,
    'Type any change (a minus for less). Shadow / Fire power: spell damage for that school only. Hit, crit and haste are in percent; Intellect also adds crit.'))
  p.own:SetPoint('TOPLEFT', 0, -30); p.own:SetWidth(160)
  p.ownBox = CreateFrame('Frame', nil, p)
  p.ownBox:SetPoint('TOPLEFT', 0, -52); p.ownBox:SetPoint('TOPRIGHT', 0, -52); p.ownBox:SetHeight(124)
  for i = 1, #WHATIF_BOXES do
    local key, x, y = WHATIF_BOXES[i][1], ((i - 1) % 3) * 146, -floor((i - 1) / 3) * 24
    local l = Text(p.ownBox, 'GameFontNormalSmall', WHATIF_BOXES[i][2]); l:SetPoint('TOPLEFT', x, y - 4)
    local e = Edit(p.ownBox, 46, function() return change[key] or 0 end, function(v) change[key] = v end)
    e:SetPoint('TOPLEFT', x + 80, y)
    boxes[i] = keep(e)
  end
  p.go = Button(p.ownBox, 'Sim this change', 130, simChange, 'Sims your character as it is and with the change above, and shows the difference in DPS and where it comes from.')
  p.go:SetPoint('TOPLEFT', 0, -98)
  local clear = Button(p.ownBox, 'Clear', 80, function()
    for k in pairs(change) do change[k] = 0 end
    for j = 1, #boxes do boxes[j]:ClearFocus(); boxes[j].sync() end
  end, 'Sets every box back to 0.')
  clear:SetPoint('TOPLEFT', 136, -98)
  p.view = newView(p, { 'No change simmed yet', 'Press one of the buttons above, or type your own change.' })
  views.whatif = p.view; p.view.page = 'whatif'
  p.layout = function()
    local open = opts().whatifOwn and true or false
    p.ownBox:SetShown(open)
    local top = open and 184 or 58
    placeView(p.view, top, (p.ph or 380) - top)
  end
  p.sync = function()                                       -- grey while a sim runs
    local free = not WL.jobRunning()
    p.go:SetEnabled(free)
    for i = 1, #quick do quick[i]:SetEnabled(free) end
  end
end

-- The Items page's second view: every item in your bags against what you wear, best first. The sims are ItemUI.lua's
-- (WL.simBags, WL.bagSims); this only shows them. page: the Items page; home: its usual content, hidden meanwhile.
local BAG_H = 30
local function buildBagView(page, home)
  local v = CreateFrame('Frame', nil, page)
  v:SetAllPoints(); v:Hide()
  page.bags = v
  local open = { sets = true, better = true }             -- the groups that are unfolded; at first only the sets and the better items
  local function show(on) home:SetShown(not on); v:SetShown(on); page.sync() end
  v.back = Button(v, '< Items', 76, function() show(false) end)
  v.back:SetPoint('TOPLEFT', 0, 3)
  local title = Text(v, 'GameFontNormal', 'Your bags against what you wear'); title:SetPoint('TOPLEFT', 86, -2)
  local function start()
    hideMenu()
    local ok, err = WL.simBags()
    if not ok then say(err, true) end
    if ok or WL.bagSims() then show(true) end
    WL.refresh()
  end
  v.again = Button(v, 'Sim again', 86, start, 'Looks into your bags again and sims what is new. What was simmed with the gear and settings you have now is taken as it is.')
  v.again:SetPoint('TOPRIGHT', 0, 3)
  page.simBags = Button(home, 'Sim my bags', 104, function() local b = WL.bagSims(); if b and b.run then show(true) else start() end end,
    'Sims every item in your bags that you can wear now against what you wear in its slot, one after the other, and lists them best first. Enchants are left out on both sides; hover an item for the number with the enchants as they are now.\n\nPieces of a set that give a bonus only together are simmed together as well, after the items.\n\nNot in combat. A sim you start yourself goes first; the bags go on after it.')
  page.simBags:SetPoint('TOPRIGHT', 0, 4)
  v.status = Line(v, 'GameFontHighlightSmall', 0, -25, 0)
  if v.status.SetWordWrap then v.status:SetWordWrap(false) end
  local scroll = CreateFrame('ScrollFrame', 'WarlockSimBagScroll', v, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 0, -44); scroll:SetPoint('BOTTOMRIGHT', -24, 0)
  local child = CreateFrame('Frame', nil, scroll)
  child:SetSize(400, 10); scroll:SetScrollChild(child)
  v.rows, v.heads = {}, {}
  local function newBagRow()
    local b = CreateFrame('Button', nil, child)
    b:SetHeight(BAG_H - 2)
    b.back = b:CreateTexture(nil, 'BACKGROUND'); b.back:SetAllPoints(); b.back:SetColorTexture(0.25, 1, 0.25, 0.1)
    local hl = b:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    b.icon = b:CreateTexture(nil, 'ARTWORK'); b.icon:SetSize(24, 24); b.icon:SetPoint('LEFT', 2, 0)
    local function line(font, left, y, justify)
      local t = Text(b, font); t:SetJustifyH(justify)
      if left then t:SetPoint('TOPLEFT', 32, y); t:SetPoint('TOPRIGHT', -128, y) else t:SetPoint('TOPRIGHT', -4, y); t:SetWidth(122) end
      if t.SetWordWrap then t:SetWordWrap(false) end
      return t
    end
    b.name, b.dps = line('GameFontHighlight', true, -2, 'LEFT'), line('GameFontHighlight', false, -2, 'RIGHT')
    b.sub, b.mark = line('GameFontDisableSmall', true, -16, 'LEFT'), line('GameFontDisableSmall', false, -16, 'RIGHT')
    b:SetScript('OnClick', function(self) if self.bagRow and not self.bagRow.puts then WL.showBagItem(self.bagRow.link) end end)
    b:SetScript('OnEnter', function(self)
      local d = self.bagRow
      if not (GameTooltip and d) then return end
      GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
      if d.puts then
        GameTooltip:SetText(d.name)
        GameTooltip:AddLine('Put on together:', 0.7, 0.7, 0.7)
        for i = 1, #d.puts do GameTooltip:AddLine(d.puts[i].link) end
      elseif not pcall(GameTooltip.SetHyperlink, GameTooltip, d.link) then GameTooltip:SetText(d.link) end
      GameTooltip:AddLine(' ')
      if d.ans.sum then                                    -- the whole answer, as on the item panel
        for s in (WL.bagAnswer(d.link) or ''):gmatch('[^\n]+') do GameTooltip:AddLine(s, 1, 1, 1, true) end
        if self.second then GameTooltip:AddLine('Another item above is better for this slot.', 1, 0.82, 0, true) end
        if self.inSet then GameTooltip:AddLine('Better together with others: see ' .. self.inSet .. ' at the top of the list.', 1, 0.82, 0, true) end
      else GameTooltip:AddLine(d.ans.why, 1, 0.82, 0, true) end
      GameTooltip:Show()
    end)
    b:SetScript('OnLeave', function() if GameTooltip then GameTooltip:Hide() end end)
    return b
  end
  -- the list: the better ones open, the others folded under their count
  local GROUPS = { { 'sets', 'Set pieces put on together' }, { 'better', 'Better than what you wear' }, { 'same', 'About the same' }, { 'worse', 'Worse' }, { 'none', 'Without a number' } }
  local function draw(by, old)
    local w = math.max(200, (page.pw or 466) - 26)
    child:SetWidth(w)
    local y, n, taken, inSet = 0, 0, {}, {}
    for _, e in ipairs(by.sets) do                         -- the items of a set that is better: said on their own lines as well
      local s = e.ans.sum
      for i = 1, s and s.diff > s.err and #e.puts or 0 do inSet[e.puts[i].link] = inSet[e.puts[i].link] or e end   -- the best line first
    end
    for g = 1, #GROUPS do
      local key, list = GROUPS[g][1], by[GROUPS[g][1]]
      local h = v.heads[g]
      if not h then
        h = Fold(child, '', function() return open[key] end, function() open[key] = not open[key] end)
        v.heads[g] = h
      end
      h:SetShown(#list > 0)
      if #list > 0 then
        h.text:SetText(GROUPS[g][2] .. ' (' .. #list .. ')'); h.sync()
        h:ClearAllPoints(); h:SetPoint('TOPLEFT', 0, -y); h:SetWidth(w)
        y = y + 22
      end
      for i = 1, open[key] and #list or 0 do
        local d = list[i]
        local s = d.ans.sum
        n = n + 1
        local b = v.rows[n] or newBagRow()
        v.rows[n], b.bagRow = b, d
        b.second = key == 'better' and not d.both and taken[d.slot] or false   -- one slot: only its best item is lit up
        if key == 'better' then taken[d.slot] = true end
        local e = not d.puts and s and inSet[d.link]
        b.inSet = e and e.ans.sum.diff > s.diff and e.name or nil   -- not when it does more alone
        local kind = key ~= 'sets' and key or not s and 'none' or math.abs(s.diff) <= s.err and 'same' or s.diff > 0 and 'better' or 'worse'
        b.back:SetShown(kind == 'better' and not b.second)
        b.icon:SetTexture(d.icon or 'Interface\\Icons\\INV_Misc_QuestionMark')
        b.name:SetText(d.name or d.link)
        b.sub:SetText(s and (d.puts and d.where or string.format('%s, instead of %s', d.where, s.label)) or (d.where .. ': ' .. d.ans.why))
        b.dps:SetText(s and string.format('|cff%s%+.1f DPS|r |cff999999+-%.1f|r', kind == 'same' and 'cccccc' or kind == 'better' and '40ff40' or 'ff5050', s.diff, s.err) or '')
        b.mark:SetText(s and s.unplayed and '|cffffb060effect not counted|r' or '')
        b:SetAlpha(old and 0.45 or 1)
        b:ClearAllPoints(); b:SetPoint('TOPLEFT', 0, -y); b:SetWidth(w); b:Show()
        y = y + BAG_H
      end
      if #list > 0 then y = y + 4 end
    end
    for i = n + 1, #v.rows do v.rows[i].bagRow = nil; v.rows[i]:Hide() end
    child:SetHeight(math.max(10, y))
  end
  -- one line over the list: how far it is, and the answer
  local function statusText(bag, done, all, items, sets)
    if all == 0 then return 'There is nothing in your bags that you can wear.' end
    local better, found = items + sets, {}
    if items > 0 then found[1] = items == 1 and '1 item' or items .. ' items' end
    if sets > 0 then found[#found + 1] = sets == 1 and '1 set' or sets .. ' sets' end
    found = table.concat(found, ' and ') .. (better == 1 and ' is better' or ' are better')
    if bag.run then
      if bag.old then found = 'Your buffs or talents have changed since' end   -- it goes on with your numbers of its start
      local where = WL.jobGivesWay() == nil and WL.jobRunning() and 'After your sim' or InCombatLockdown and InCombatLockdown() and 'After the fight' or 'Simming'
      return where .. ': ' .. done .. ' of ' .. all .. ' done.' .. (bag.old and ' ' .. found .. '.' or better > 0 and ' So far ' .. found .. '.' or '')
    end
    if bag.old and bag.stopped and bag.stopped ~= 'you' then return '|cffff8040Settings, gear or buffs changed after ' .. done .. ' of ' .. all .. ': press Sim again.|r' end
    if bag.old then return '|cffff8040Settings, gear or buffs changed since: press Sim again for new numbers.|r' end
    if bag.stopped then return '|cffffb060Stopped: ' .. done .. ' of ' .. all .. ' done.|r' .. (better > 0 and ' ' .. found .. '.' or '') end
    if better == 0 then return 'Nothing in your bags is better than what you wear.' end
    return '|cff40ff40' .. found .. ' than what you wear.|r'
  end
  v.sync = function()
    if not v:IsVisible() then return end
    local bag = WL.bagSims()
    if not bag then show(false); return end
    local seen, by, done, all, sets = {}, { sets = {}, better = {}, same = {}, worse = {}, none = {} }, 0, 0, 0
    for _, e in ipairs(bag.sets or {}) do                  -- counted in once the items are done
      all = all + 1
      if e.ans then
        done = done + 1
        if e.ans.sum and e.ans.sum.diff > e.ans.sum.err and not seen[e.sid] then seen[e.sid] = true; sets = sets + 1 end   -- a set once, whatever its lines
        by.sets[#by.sets + 1] = e
      end
    end
    for i = 1, #bag.rows do
      local a = bag.rows[i].ans
      if not (a and a.none) then all = all + 1 end        -- none: you cannot wear it after all (level, class)
      if a and not a.none then
        done = done + 1
        local s = a.sum
        local list = by[not s and 'none' or math.abs(s.diff) <= s.err and 'same' or s.diff > 0 and 'better' or 'worse']
        list[#list + 1] = bag.rows[i]
      end
    end
    for _, list in pairs(by) do
      table.sort(list, function(a, b)
        local x, z = a.ans.sum and a.ans.sum.diff or 0, b.ans.sum and b.ans.sum.diff or 0
        if x ~= z then return x > z end
        return a.at < b.at
      end)
    end
    v.status:SetText(statusText(bag, done, all, #by.better, sets))
    draw(by, bag.old and not bag.run)
  end
  WL.onBags = v.sync                                      -- an item is done, or the sims ended
  v:RegisterEvent('PLAYER_REGEN_DISABLED'); v:RegisterEvent('PLAYER_REGEN_ENABLED')
  v:SetScript('OnEvent', v.sync)
  if WL.perfWatch then WL.perfWatch('other', v) end
end

-- Items: the last 10 item sims, and how items are simmed
local ITEM_ROWS = 10
local function buildItemsPage(page)
  local p = CreateFrame('Frame', nil, page)               -- the usual content; the list of your bags takes its place (buildBagView)
  p:SetAllPoints()
  Line(p, 'GameFontHighlightSmall', 0, 0, 0, 'Items you simmed, newest first. Click one to sim it again.')
  p.empty = Line(p, 'GameFontDisableSmall', 0, -20, 0)
  p.rows = {}
  for i = 1, ITEM_ROWS do
    local r = CreateFrame('Button', nil, p)
    r:SetPoint('TOPLEFT', 0, -18 - (i - 1) * 18); r:SetPoint('TOPRIGHT', 0, -18 - (i - 1) * 18); r:SetHeight(17)
    local hl = r:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
    r.name = Text(r, 'GameFontHighlightSmall'); r.name:SetPoint('LEFT', 2, 0); r.name:SetPoint('RIGHT', -150, 0); r.name:SetJustifyV('MIDDLE')
    if r.name.SetWordWrap then r.name:SetWordWrap(false) end
    r.right = Text(r, 'GameFontHighlightSmall'); r.right:SetPoint('RIGHT', -2, 0); r.right:SetJustifyH('RIGHT'); r.right:SetJustifyV('MIDDLE')
    r:SetScript('OnClick', function(self) if not WL.jobRunning() then WL.simItemAgain(self.index) end end)
    r:SetScript('OnEnter', function(self)
      if not (GameTooltip and self.link) then return end
      GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
      if not pcall(GameTooltip.SetHyperlink, GameTooltip, self.link) then GameTooltip:SetText(self.link) end
      GameTooltip:Show()
    end)
    r:SetScript('OnLeave', function() if GameTooltip then GameTooltip:Hide() end end)
    r:Hide()
    p.rows[i] = r
  end
  local y = -18 - ITEM_ROWS * 18 - 12
  local h1 = Text(p, 'GameFontNormal', 'On your character sheet'); h1:SetPoint('TOPLEFT', 0, y)
  keep(Check(p, 'Numbers on your character sheet: the DPS your character sims at', function() return opts().sheetNumbers ~= false end, function(v) opts().sheetNumbers = v end,
    'Over your character (above the weapons), the DPS it sims at.\n\nWorked out a little at a time in the background, only while the character sheet is open and you are not fighting, and again when your items, talents or the sim\'s settings change. A sim you start yourself always goes first. While your demon is away (dead or sent away) the numbers stay as they are.\n\nThe small "sim: on" / "sim: off" beside the total on the character sheet switches this too.')):SetPoint('TOPLEFT', -2, y - 18)
  keep(Check(p, 'Also over each item you wear: the DPS it is worth to you', function() return opts().sheetItems ~= false end, function(v) opts().sheetItems = v end,
    'Over every item you wear, the DPS that item is worth to you: your character as it is against the same character with that slot empty.\n\nOff: only the total over your character, and no fights are played for the items. Needs the box above.')):SetPoint('TOPLEFT', 18, y - 40)
  y = y - 72
  local h2 = Text(p, 'GameFontNormal', 'Simming an item'); h2:SetPoint('TOPLEFT', 0, y)
  local l1 = Text(p, 'GameFontNormalSmall', 'Sim an item with'); l1:SetPoint('TOPLEFT', 0, y - 24)
  keep(Dropdown(p, 160, function() return WL.ITEM_CLICKS end, function() return opts().itemClick end, function(v) opts().itemClick = v end,
    'This click on an item - in your bags, on your character sheet, at a vendor, in a loot window - opens a small panel and sims your character with that item in place of the one you wear in its slot. A loot roll popup (Need / Greed) gets a small Sim button beside it instead (its item icon takes left clicks only). An item you are wearing is simmed against an empty slot: what it is worth to you.\n\nPick another click if this one is taken by another addon or gets in your way; the game may also do what it usually does for that click. "Off" also hides the button under item links from chat.')):SetPoint('TOPLEFT', 110, y - 20)
  local l2 = Text(p, 'GameFontNormalSmall', 'Fights per item sim'); l2:SetPoint('TOPLEFT', 0, y - 48)
  keep(Edit(p, 50, function() return opts().itemFights end, function(v) opts().itemFights = math.max(20, math.min(2000, floor(v))) end,
    'How many fights an item sim plays (the click on an item, and the numbers on your character sheet). More fights = smaller differences show reliably, and a longer wait. 150 is a quick look; 500 and more to tell close items apart.')):SetPoint('TOPLEFT', 116, y - 44)
  keep(Check(p, 'Sim loot rolls by itself', function() return opts().rollSim ~= false end, function(v) opts().rollSim = v end,
    'When a Need / Greed popup comes up for an item you can wear, it is simmed without a click and the answer stands on the small Sim button beside the popup: "+12 DPS", "-5 DPS" or "about the same". Click the button for the whole answer.\n\nOnly while you are out of combat: a roll that comes in a fight is simmed right after it. Several rolls are simmed one after the other, and a sim you start goes first.\n\nOff: the button says Sim, and sims when you click it. "Sim an item with: Off" hides the button.')):SetPoint('TOPLEFT', 190, y - 43)
  p.sync = function()
    local list, busy = WL.itemHistory(), WL.jobRunning()
    for i = 1, ITEM_ROWS do
      local r, h = p.rows[i], list[i]
      if h then
        r.index, r.link = i, h.link
        r.name:SetText(h.link .. (h.worn and '  |cffaaaaaa(you wear it)|r' or ''))
        r.right:SetText(h.text or '')
        r:SetAlpha(busy and 0.4 or 1)                       -- grey while a sim runs: a click does nothing then
        r:Show()
      else r:Hide() end
    end
    local click = WL.itemClickText()
    p.empty:SetText(#list == 0 and ('None yet. ' .. (click and (click .. ' an item in your bags, on your character sheet or at a vendor to sim it.') or 'Choose a click below to sim items.')) or '')
  end
  buildBagView(page, p)
  page.sync = function() p.sync(); page.bags.sync() end
  page.layout = function() page.bags.sync() end
end

-- Builds: every ready build with your gear, in order
local function buildBuildsPage(p)
  local lab = Text(p, 'GameFontNormalSmall', 'Race'); lab:SetPoint('TOPLEFT', 0, -4)
  p.race = keep(Dropdown(p, 170, function()
    local items = {}
    if WL.char then return { { value = WL.char.raceKey, label = (WL.RACES[WL.char.raceKey] and WL.RACES[WL.char.raceKey].name or '?') .. ' (your character)' } } end
    for i = 1, #WL.RACE_KEYS do items[i] = { value = WL.RACE_KEYS[i], label = WL.RACES[WL.RACE_KEYS[i]].name } end
    return items
  end, function() return WL.raceKey() end, function(v) if not WL.char then opts().race = v end end, 'Without a character read, the builds are played as this race, with the gear numbers of the sim\'s settings (or of a settings code you loaded).'))
  p.race:SetPoint('TOPLEFT', 36, 0)
  p.rank = Button(p, 'Rank builds', 120, function() startSim(WL.simRanking) end,
    'Reads your character again (out of combat), then plays every build of the sim (and builds you loaded under Codes) with your gear numbers and puts them in order: which build is best for your gear. Your own character, with the talents you have now, is in the list in gold.\n\nOne sim per build, in a row. Fewer fights (Options) make it quicker and less exact.')
  p.rank:SetPoint('TOPRIGHT', 0, 3)
  p.gearBtn = CreateFrame('Button', nil, p)
  p.gearBtn:SetPoint('TOPLEFT', 0, -26); p.gearBtn:SetPoint('TOPRIGHT', 0, -26); p.gearBtn:SetHeight(14)
  p.gear = Text(p.gearBtn, 'GameFontDisableSmall'); p.gear:SetAllPoints()
  tip(p.gearBtn, function()
    local g = WL.characterConfig().gear
    return string.format('Gear numbers used: %s spell power, %s hit, %s crit, %s haste, Intellect %s, Spirit %s, Stamina %s%s', fmt(g.sp), pct1(g.hitPct), pct1(g.critPct), pct1(g.hastePct),
      fmt(g.int), fmt(g.spi), fmt(g.sta), WL.char and ' (from your character).' or ' (the sim\'s settings - your character is read when you rank the builds).')
  end)
  p.view = newView(p, { 'No ranking yet', 'Press Rank builds: every build is played with your gear.' })
  views.builds = p.view; p.view.page = 'builds'
  p.use = Button(p.view.frame, 'Use this rotation', 128, function()
    local r = p.view.current
    if not (r and r.build and WL.findTemplate(r.build.key)) then return end
    opts().template = r.build.key
    say('Your rotation is now ' .. (r.build.short or r.build.key) .. ' (My DPS).')
    WL.refresh()
  end, 'Plays your character with the priority list of this build from now on (My DPS, "Rotation"). Your talents stay your own.')
  p.use:SetPoint('TOPRIGHT', 0, 2)
  p.view.onRender = function(r)
    p.use:SetShown(r ~= nil and r.kind == 'single' and r.back ~= nil and r.build ~= nil and WL.findTemplate(r.build.key) ~= nil)
    p.view.setup:ClearAllPoints(); p.view.setup:SetPoint('TOPRIGHT', p.use:IsShown() and -136 or 0, -2)   -- beside the button
  end
  p.layout = function() placeView(p.view, 46, (p.ph or 380) - 46) end
  p.sync = function()
    p.gear:SetText(WL.char and 'Played with the gear numbers of your character (hover to see them).' or 'No character read yet: played with the sim\'s gear numbers (hover to see them).')
    if p.rank.SetEnabled then p.rank:SetEnabled(not WL.jobRunning()) end
  end
end

-- History: your last boss kills, each with how close you came to the sim and what it cost you. The kills and all numbers
-- come from WL.history (it loads after this file, so it is looked up when needed); nothing is simmed unless this page is
-- open and you are out of combat.
local HISTORY_ROWS, HISTORY_H = 10, 24
local READ_AGAIN = 'Not simmed yet: your character is read once more half a minute after the fight.'
local function pctColor(x) x = floor(x + 0.5); return x >= 95 and '|cff40d040' or x >= 85 and '|cffffd100' or '|cffff8040' end
local function bigNum(x) if type(x) ~= 'number' then return '-' end; return math.abs(x) >= 10000 and fmt(x / 1000, 1) .. 'k' or fmt(x) end
local function lengthText(s) if type(s) ~= 'number' then return '-' end; s = floor(s + 0.5); return string.format('%d:%02d', floor(s / 60), s % 60) end
local function whenText(at)
  if type(at) ~= 'number' then return '-' end
  local day = 'today'
  if date('%Y%m%d', at) ~= date('%Y%m%d') then day = date('%d %b', at):gsub('^0', '') end
  return day .. ' ' .. date('%H:%M', at)
end
-- a row of texts next to each other: cell(row, 1, text, x, width, justify, font); every text stays on its one line
local function newRow(parent, h)
  local r = CreateFrame('Button', nil, parent)
  r:SetHeight(h)
  r.h, r.cells = h, {}
  r.back = r:CreateTexture(nil, 'BACKGROUND')
  r.back:SetPoint('TOPLEFT', 0, -1); r.back:SetHeight(h - 2); r.back:Hide()
  tip(r, function(self) return self.tipText end)
  return r
end
local function cell(r, i, text, x, width, justify, font)
  local c = r.cells[i]
  if not c then
    c = Text(r, font); c:SetJustifyV('MIDDLE')
    if c.SetWordWrap then c:SetWordWrap(false) end
    r.cells[i] = c
  end
  c:ClearAllPoints(); c:SetPoint('TOPLEFT', x, 0); c:SetSize(math.max(1, width), r.h)
  c:SetJustifyH(justify or 'LEFT'); c:SetText(text); c:Show()
end
-- History, "Progress": every boss with how you did on it over time, and one boss with a bar for each kill. The numbers come
-- from WL.history.progress. Its frames are made when it is opened for the first time.
local PCT_SAYS = 'The percentage is your DPS next to what the sim does with the gear, talents and Raid setup of that day: better gear alone does not raise it, and because the sim\'s rules change with updates and luck moves a single kill by several points, kills far apart compare only roughly.'
local PROGRESS_SAYS = 'Every kill that was simmed, with your DPS from the game\'s damage meter. The last 30 of each boss are kept, your best ones always. Not in here: kills without your DPS (the meter was off) and fights under 15 seconds.'
local TREND_LOOK = { better = { '|cff40d040', 'better' }, worse = { '|cffff8040', 'worse' }, steady = { '|cffaaaaaa', 'steady' } }
local function dayText(at)
  if date('%Y%m%d', at) == date('%Y%m%d') then return 'today' end
  if math.abs(time() - at) > 300 * 86400 then return date('%b %Y', at) end
  return (date('%d %b', at):gsub('^0', ''))
end
local function pctWord(x) return pctColor(x) .. fmt(floor(x + 0.5)) .. '%|r' end
-- the latest kill of a boss against the ones before it, in a sentence
local function trendText(b)
  if not b.trend then return 'One kill so far: the next one shows which way it goes.' end
  local n = math.abs(b.change)
  return 'The latest kill is ' .. (b.trend == 'steady' and 'about as good as ' or TREND_LOOK[b.trend][1] .. n .. ' points ' .. b.trend .. '|r than ')
    .. (b.count == 1 and 'the one before it (' .. fmt(b.before) .. '%).' or 'the ' .. b.count .. ' before it (' .. fmt(b.before) .. '% on average).')
end
local function killText(k)                                 -- a kill in the tooltips
  local t = { '|cffffd100' .. whenText(k.at) .. ', ' .. lengthText(k.seconds) .. '|r', pctWord(k.pct) .. ' of the sim with your Raid setup' }
  local same = k.secondPct and k.secondDps == k.simDps       -- everything ticked that counts was on you
  if same then t[#t + 1] = 'The same with only the buffs you really had'
  elseif k.secondPct then t[#t + 1] = pctWord(k.secondPct) .. ' with only the buffs you really had' end
  t[#t + 1] = 'You ' .. fmt(k.dps) .. ' DPS, the sim ' .. fmt(k.simDps) .. (k.secondDps and not same and ' (' .. fmt(k.secondDps) .. ' with the buffs you had)' or '')
  return table.concat(t, '\n')
end
local function newProgress(p)
  local P = { on = false, boss = nil, bosses = {}, rows = {}, facts = {}, bars = {} }
  local open                                               -- the numbers of the boss that is open (P.boss: its name)
  local function rule(f, y)
    local ln = f:CreateTexture(nil, 'ARTWORK'); ln:SetColorTexture(0.58, 0.51, 0.79, 0.6)
    ln:SetPoint('TOPLEFT', 0, y); ln:SetPoint('TOPRIGHT', 0, y); ln:SetHeight(1)
  end
  -- the switch under the list
  local function switch(x, width, text, on, tooltip)
    local b = CreateFrame('Button', nil, p)
    b:SetSize(width, 20); b:SetPoint('TOPLEFT', x, -(28 + 18 + HISTORY_ROWS * HISTORY_H + 8))
    b.bg = b:CreateTexture(nil, 'BACKGROUND'); b.bg:SetAllPoints()
    local hl = b:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    b.label = Text(b, 'GameFontNormalSmall', text); b.label:SetAllPoints(); b.label:SetJustifyH('CENTER'); b.label:SetJustifyV('MIDDLE')
    b:SetScript('OnClick', function() P.on, P.boss = on, nil; p.sync() end)
    tip(b, tooltip); b:Hide()
    return b
  end
  P.last = switch(0, 104, 'Last 10 kills', false, 'Your last 10 boss kills, each with what it cost you.')
  P.over = switch(108, 84, 'Progress', true, 'Are you getting better? Every boss with your kills over time.\n\n' .. PROGRESS_SAYS .. '\n\n' .. PCT_SAYS)
  local function build()
    -- the bosses
    local f = CreateFrame('Frame', nil, p); P.list = f
    f:SetPoint('TOPLEFT', 0, -28); f:SetPoint('TOPRIGHT', 0, -28); f:SetHeight(18 + HISTORY_ROWS * HISTORY_H)
    P.head = newRow(f, 16); P.head:SetPoint('TOPLEFT', 0, 0); P.head:SetPoint('TOPRIGHT', 0, 0)
    P.head.tipText = PCT_SAYS .. '\n\n' .. PROGRESS_SAYS .. '\n\nTrend: the latest kill against the average of up to 5 before it, in points. Less than 3 points either way counts as steady; luck alone can move one kill by more than that.'
    rule(f, -17)
    P.scroll = CreateFrame('ScrollFrame', 'WarlockSimProgressScroll', f, 'UIPanelScrollFrameTemplate')
    P.scroll:SetPoint('TOPLEFT', 0, -18); P.scroll:SetPoint('BOTTOMRIGHT', -24, 0)
    P.child = CreateFrame('Frame', nil, P.scroll); P.child:SetSize(400, 10)
    P.scroll:SetScrollChild(P.child)
    P.none = Line(p, 'GameFontHighlight', 0, -30, 0)
    -- one boss
    local d = CreateFrame('Frame', nil, p); P.page = d
    d:SetPoint('TOPLEFT', 0, -28); d:SetPoint('BOTTOMRIGHT', 0, 0)
    for i = 1, 4 do
      local r = newRow(d, 16); r:SetPoint('TOPLEFT', 0, i == 1 and 0 or -18 - (i - 2) * 16); r:SetPoint('TOPRIGHT', 0, i == 1 and 0 or -18 - (i - 2) * 16)
      P.facts[i] = r
    end
    rule(d, -17)
    P.facts[1].tipText = 'Of the sim: your DPS next to the sim with your Raid setup. Buffs you had: next to the sim with only the buffs that were really on you.\n\n' .. PCT_SAYS
    P.trend = newRow(d, 18); P.trend:SetPoint('TOPLEFT', 0, -70); P.trend:SetPoint('TOPRIGHT', 0, -70)
    P.chart = CreateFrame('Frame', nil, d); P.chart:SetPoint('TOPLEFT', 0, -92); P.chart:SetPoint('TOPRIGHT', 0, -92)
    P.lines = {}
    for i, at in ipairs({ 0, 50, 100 }) do
      local ln = P.chart:CreateTexture(nil, 'BACKGROUND'); ln:SetColorTexture(1, 1, 1, at == 50 and 0.1 or 0.3); ln:SetHeight(1)
      ln.at, ln.text = at, Text(P.chart, 'GameFontDisableSmall', at .. '%')
      ln.text:SetSize(34, 12); ln.text:SetJustifyV('MIDDLE')
      P.lines[i] = ln
    end
    P.caption = Text(d, 'GameFontDisableSmall'); if P.caption.SetWordWrap then P.caption:SetWordWrap(false) end
  end
  P.hide = function() if P.list then P.list:Hide(); P.none:Hide(); P.page:Hide() end end
  P.load = function(list)
    P.bosses, open = type(list) == 'table' and list or {}, nil
    for i = 1, #P.bosses do if P.bosses[i].name == P.boss then open = P.bosses[i] end end
    if not open then P.boss = nil end
  end
  -- nothing recorded: what has to happen, and why nothing did (P.shown, P.noDps: the last kills, and those without your DPS)
  local function noneText()
    local t = { 'Nothing to compare yet.' }
    if (P.noDps or 0) > 0 then
      t[2] = '|cffff9040The game\'s damage meter gave no DPS of yours for ' .. (P.shown == 1 and 'your last kill' or P.noDps == P.shown and 'any of your last ' .. P.shown .. ' kills'
        or P.noDps .. ' of your last ' .. P.shown .. ' kills') .. ', so nothing is left of ' .. (P.noDps == 1 and 'it' or 'them') .. ' here. The meter must be on (the game\'s options).|r'
    else t[2] = 'Your DPS comes from the game\'s own damage meter: it must be on, a kill without your DPS leaves nothing here.' end
    t[3] = 'Every other boss kill of 15 seconds or more leaves a few numbers here once it is simmed: the last 30 of each boss are kept, your best ones always. From the second kill on you see which way it goes.'
    t[4] = 'Kills are simmed while this page is open, and up to 35 can wait for that: a long raid evening or two.'
    return table.concat(t, '\n\n')
  end
  local function drawBosses(w)
    local xs = { { 0, 50 }, { 54, w - 24 - 54 - 266 }, { w - 286, 32 }, { w - 246, 92 }, { w - 150, 54 }, { w - 92, 66 } }
    local function put(r, list)
      for c = 1, #xs do cell(r, c, list[c], xs[c][1], xs[c][2], (c == 3 or c >= 5) and 'RIGHT' or 'LEFT', c == 1 and r ~= P.head and 'GameFontNormalLarge' or nil) end
    end
    put(P.head, { '|cffffd100Latest|r', '|cffffd100Boss|r', '|cffffd100Kills|r', '|cffffd100Best|r', '|cffffd100Best DPS|r', '|cffffd100Trend|r' })
    P.child:SetSize(w - 24, math.max(1, #P.bosses * HISTORY_H))
    for i = 1, #P.bosses do
      local r, b = P.rows[i], P.bosses[i]
      if not r then
        r = newRow(P.child, HISTORY_H); P.rows[i] = r
        r:SetPoint('TOPLEFT', 0, -(i - 1) * HISTORY_H); r:SetPoint('TOPRIGHT', 0, -(i - 1) * HISTORY_H)
        if i % 2 == 0 then r.back:SetPoint('RIGHT', 0, 0); r.back:SetColorTexture(1, 1, 1, 0.03); r.back:Show() end
        local hl = r:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
        r:SetScript('OnClick', function(self) P.boss = self.boss; p.sync() end)
      end
      r.boss = b.name
      local look = TREND_LOOK[b.trend]
      put(r, { pctWord(b.latest.pct), b.name, fmt(#b.kills), pctWord(b.best.pct) .. '  |cffaaaaaa' .. dayText(b.best.at) .. '|r', fmt(b.most.dps),
        look and look[1] .. (b.change > 0 and '+' or '') .. fmt(b.change) .. ' ' .. look[2] .. '|r' or '|cff808080-|r' })
      r.tipText = '|cffffd100' .. b.name .. '|r\n' .. trendText(b) .. '\n\nLatest: ' .. killText(b.latest) .. '\n\nBest: ' .. killText(b.best) .. '\n\nClick: all your kills of it.'
      r:Show()
    end
    for i = #P.bosses + 1, #P.rows do P.rows[i]:Hide() end
  end
  local function drawBoss(w, h)
    local b = open
    local xs = { { 2, 78 }, { 84, 62 }, { 150, 88 }, { 242, 56 }, { 302, 98 }, { 404, 52 } }
    local function put(i, list) for c = 1, #xs do cell(P.facts[i], c, list[c], xs[c][1], xs[c][2]) end end
    put(1, { '', '|cffffd100Of the sim|r', '|cffffd100Buffs you had|r', '|cffffd100Your DPS|r', '|cffffd100When|r', '|cffffd100Length|r' })
    for i, x in ipairs({ { 'Latest', b.latest }, { 'Best', b.best }, { 'Most DPS', b.most } }) do
      local k = x[2]
      put(i + 1, { x[1], pctWord(k.pct), k.secondPct and pctWord(k.secondPct) or '|cff808080-|r', fmt(k.dps), '|cffaaaaaa' .. whenText(k.at) .. '|r', lengthText(k.seconds) })
      P.facts[i + 1].tipText = killText(k) .. (k.secondPct and '' or '\nNo second number with only the buffs you really had for this kill.')
    end
    cell(P.trend, 1, trendText(b), 2, w - 4)
    P.trend.tipText = trendText(b) .. '\n\n' .. PCT_SAYS
    -- the bars: from 0, as high as the percentage; the line at 100% is the sim
    local n, height, top = #b.kills, math.max(60, math.min(260, h - 28 - 92 - 20)), 100
    for i = 1, n do top = math.max(top, b.kills[i].pct) end
    local unit = (height - 16) / top
    P.chart:SetHeight(height)
    for _, ln in ipairs(P.lines) do
      ln:ClearAllPoints(); ln:SetPoint('BOTTOMLEFT', 36, ln.at * unit); ln:SetWidth(w - 36)
      ln.text:ClearAllPoints(); ln.text:SetPoint('BOTTOMLEFT', 0, math.max(0, ln.at * unit - 6))
    end
    local step = math.min(44, floor((w - 40) / n))
    for i = 1, n do
      local c, k = P.bars[i], b.kills[i]
      if not c then
        c = CreateFrame('Button', nil, P.chart); P.bars[i] = c
        local hl = c:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
        c.bar = c:CreateTexture(nil, 'ARTWORK')
        c.text = Text(c, 'GameFontHighlightSmall'); c.text:SetJustifyH('CENTER')
        tip(c, function(self) return self.tipText end)
      end
      local red, green, blue = pctColor(k.pct):match('^|cff(%x%x)(%x%x)(%x%x)')
      local high = math.max(1, k.pct * unit)
      c:ClearAllPoints(); c:SetPoint('BOTTOMLEFT', 40 + (i - 1) * step, 0); c:SetSize(step, height)
      c.bar:SetColorTexture(tonumber(red, 16) / 255, tonumber(green, 16) / 255, tonumber(blue, 16) / 255, i == n and 0.9 or 0.6)
      c.bar:ClearAllPoints(); c.bar:SetPoint('BOTTOMLEFT', 2, 0); c.bar:SetSize(math.max(2, step - 4), high)
      c.text:ClearAllPoints(); c.text:SetPoint('BOTTOMLEFT', 0, high + 2); c.text:SetSize(step, 12)
      c.text:SetText(step >= 30 and fmt(k.pct) .. '%' or '')
      c.tipText = killText(k)
      c:Show()
    end
    for i = n + 1, #P.bars do P.bars[i]:Hide() end
    P.caption:ClearAllPoints(); P.caption:SetPoint('TOPLEFT', 40, -92 - height - 4); P.caption:SetSize(w - 40, 14)
    P.caption:SetText(n == 1 and dayText(b.latest.at) .. '. Hover for the numbers.'
      or dayText(b.kills[1].at) .. ' to ' .. dayText(b.latest.at) .. ', newest on the right. Hover for the numbers.')
  end
  P.draw = function(w, h)
    if not P.list then build() end
    if #P.bosses == 0 then P.none:SetText(noneText()) end
    P.list:SetShown(open == nil and #P.bosses > 0); P.none:SetShown(#P.bosses == 0); P.page:SetShown(open ~= nil)
    if open then drawBoss(w, h) elseif #P.bosses > 0 then drawBosses(w) end
  end
  P.showSwitch = function(yes)
    for _, b in ipairs({ P.last, P.over }) do
      b:SetShown(yes); b.bg:SetColorTexture(0.58, 0.51, 0.79, (b == P.over) == P.on and 0.5 or 0.12)
    end
  end
  return P
end
local function buildHistoryPage(p)
  local P = newProgress(p)                                 -- the other view: P.on = shown instead of the last kills, P.boss = the boss open in it
  local entry, view, shown                                 -- the kill that is open, its numbers, the kills listed
  local waits = {}                                         -- [kill] = its sim is still to come
  local running, stopped, busy, had, why = false, false, false, 0, nil
  local onChange
  local function history()
    local h = WL.history
    if type(h) ~= 'table' then return nil end
    if h.onChange ~= onChange then h.onChange = onChange end
    return h
  end
  local function ask(name, arg)                            -- never takes the window down with it
    local h = history()
    if not (h and h[name]) then return nil end
    local ok, a, b = pcall(h[name], arg)
    if not ok then WL.lastError = tostring(a); return nil, 'This could not be worked out.' end
    return a, b
  end
  local function pending() local n, more = ask('pending'); return tonumber(n) or 0, tonumber(more) or 0 end   -- more: of these, no longer among the last 10
  local function inCombat() return InCombatLockdown ~= nil and InCombatLockdown() and true or false end
  local function visible() return main ~= nil and main:IsShown() and p:IsShown() end
  -- the sim of the kills is on its way: running, or waiting for the end of the fight / for this page (WL.jobPaused)
  local function simming() return running and (WL.jobRunning() or WL.jobPaused()) end
  local function wait() return inCombat() or not visible() end   -- the kills are simmed only here, out of combat
  local function oneLine(t) if t.SetWordWrap then t:SetWordWrap(false) end; return t end

  -- the top line: the way back, the boss (or what the list is), Sim
  p.back = Button(p, '< All bosses', 100, function() entry, P.boss = nil, nil; p.sync() end)
  p.back:SetPoint('TOPLEFT', 0, 3)
  p.title = oneLine(Line(p, 'GameFontNormalLarge', 110, 0, 66))
  p.about = oneLine(Line(p, 'GameFontHighlightSmall', 0, -3, 66))
  p.sim = Button(p, 'Sim', 60, function() stopped = false; p.start() end, 'Plays the kills that are not simmed yet: what the sim would have done in the same time. Not in combat.')
  p.sim:SetPoint('TOPRIGHT', 0, 3)
  p.empty = Line(p, 'GameFontHighlight', 0, -30, 0,
    'No boss kills yet.\n\nKill a raid boss or a world boss and it shows up here, with how close you came to the sim and what cost you the most. Wipes are not counted.\n\nYour DPS comes from the game\'s own damage meter: it must be on.')

  -- the list
  p.list = CreateFrame('Frame', nil, p)
  p.list:SetPoint('TOPLEFT', 0, -28); p.list:SetPoint('TOPRIGHT', 0, -28); p.list:SetHeight(18 + HISTORY_ROWS * HISTORY_H)
  local lh = newRow(p.list, 16); lh:SetPoint('TOPLEFT', 0, 0); lh:SetPoint('TOPRIGHT', 0, 0)
  local ln = p.list:CreateTexture(nil, 'ARTWORK'); ln:SetColorTexture(0.58, 0.51, 0.79, 0.6)
  ln:SetPoint('TOPLEFT', 0, -17); ln:SetPoint('TOPRIGHT', 0, -17); ln:SetHeight(1)
  p.listHead, p.rows = lh, {}
  for i = 1, HISTORY_ROWS do
    local r = newRow(p.list, HISTORY_H)
    r:SetPoint('TOPLEFT', 0, -18 - (i - 1) * HISTORY_H); r:SetPoint('TOPRIGHT', 0, -18 - (i - 1) * HISTORY_H)
    if i % 2 == 0 then r.back:SetPoint('RIGHT', 0, 0); r.back:SetColorTexture(1, 1, 1, 0.03); r.back:Show() end
    local hl = r:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    r:SetScript('OnClick', function(self) if self.entry then p.open(self.entry) end end)
    r:Hide()
    p.rows[i] = r
  end
  local function drawList(w)
    local xs = { { 0, 60 }, { 64, w - 64 - 254 }, { w - 250, 84 }, { w - 162, 42 }, { w - 116, 56 }, { w - 56, 54 } }
    local function put(r, list)
      for c = 1, #xs do cell(r, c, list[c], xs[c][1], xs[c][2], c >= 4 and 'RIGHT' or 'LEFT', c == 1 and r ~= lh and 'GameFontNormalLarge' or nil) end
    end
    put(lh, { '|cffffd100Of the sim|r', '|cffffd100Boss|r', '|cffffd100When|r', '|cffffd100Length|r', '|cffffd100Your DPS|r', '|cffffd100Sim DPS|r' })
    for i = 1, HISTORY_ROWS do
      local r, e = p.rows[i], shown[i]
      r.entry = e
      if e then
        local name, wait = tostring(e.name or 'Unknown boss'), waits[e]
        local pct = type(e.pct) == 'number' and pctColor(e.pct) .. fmt(e.pct) .. '%|r' or wait and '|cffaaaaaa...|r' or '|cff808080-|r'
        put(r, { pct, name, '|cffaaaaaa' .. whenText(e.at) .. '|r', lengthText(e.seconds), type(e.dps) == 'number' and fmt(e.dps) or '-',
          type(e.simDps) == 'number' and fmt(e.simDps) or (wait and '...' or '-') })
        local t = { '|cffffd100' .. name .. '|r' }
        if e.zone then t[#t + 1] = tostring(e.zone) end
        t[#t + 1] = whenText(e.at) .. ', ' .. lengthText(e.seconds)
        if not e.dps then t[#t + 1] = 'The game\'s damage meter gave no numbers for this fight.' end
        local real = type(e.real) == 'table' and type(e.real.pct) == 'number' and e.real.pct
        if type(e.pct) == 'number' and real then
          t[#t + 1] = pctColor(e.pct) .. fmt(e.pct) .. '%|r of the sim with your Raid setup'
          t[#t + 1] = pctColor(real) .. fmt(real) .. '%|r with only the buffs you really had'
        end
        if not e.simDps then t[#t + 1] = e.waiting and READ_AGAIN or wait and 'Not simmed yet.' or 'There is no sim of this fight.' end
        t[#t + 1] = 'Click: what it cost you.'
        r.tipText = table.concat(t, '\n')
        r:Show()
      else r.tipText = nil; r:Hide() end
    end
  end

  -- one kill
  local scroll = CreateFrame('ScrollFrame', 'WarlockSimHistoryScroll', p, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 0, -28); scroll:SetPoint('BOTTOMRIGHT', -24, 0)
  local child = CreateFrame('Frame', nil, scroll)
  child:SetSize(400, 10)
  scroll:SetScrollChild(child)
  p.scroll, p.child = scroll, child
  local top = newRow(child, 48); top:SetPoint('TOPLEFT', 0, 0)
  p.top = top
  p.big = oneLine(Text(top, _G['GameFontNormalHuge'] and 'GameFontNormalHuge' or 'GameFontNormalLarge'))
  p.big:SetPoint('TOPLEFT', 0, 0); p.big:SetSize(84, 48); p.big:SetJustifyV('MIDDLE')
  p.lines = { Text(top, 'GameFontHighlight'), Text(top, 'GameFontHighlightSmall'), Text(top, 'GameFontDisableSmall'), Text(top, 'GameFontHighlight') }
  for i = 1, 4 do oneLine(p.lines[i]) end                    -- 4: the second number, shown right under the first
  local rowPool, headPool, parPool = {}, {}, {}
  p.rowPool, p.headPool, p.parPool = rowPool, headPool, parPool
  local function drawDetail(w)
    local v, e = view or {}, entry
    local nRow, nHead, nPar, y = 0, 0, 0, 48
    local said = {}                                        -- sentences already on the page: none comes twice
    child:SetWidth(w); top:SetWidth(w)
    local function place(f, h) f:ClearAllPoints(); f:SetPoint('TOPLEFT', 0, -y); f:SetWidth(w); f:Show(); y = y + h end
    local function row()
      nRow = nRow + 1
      local r = rowPool[nRow] or newRow(child, 16)
      rowPool[nRow] = r
      for i = 1, #r.cells do r.cells[i]:Hide() end
      r.back:Hide(); r.tipText = nil
      if r.tex then r.tex:Hide() end
      place(r, 16)
      return r
    end
    local function head()
      nHead = nHead + 1
      local r = headPool[nHead]
      if not r then
        r = newRow(child, 18); headPool[nHead] = r
        r.rule = r:CreateTexture(nil, 'ARTWORK'); r.rule:SetColorTexture(0.58, 0.51, 0.79, 0.6)
        r.rule:SetPoint('BOTTOMLEFT', 0, 0); r.rule:SetPoint('BOTTOMRIGHT', 0, 0); r.rule:SetHeight(1)
      end
      for i = 1, #r.cells do r.cells[i]:Hide() end
      y = y + 6
      place(r, 20)
      return r
    end
    local function par(text, color)                        -- a sentence that may run over several lines
      local rest, at, parts = tostring(text), 1, {}
      while at <= #rest do
        local _, stop = rest:find('[%.!%?]%s+', at)
        local one = rest:sub(at, stop or #rest):gsub('%s+$', '')
        if one ~= '' and not said[one] then said[one] = true; parts[#parts + 1] = one end
        at = (stop or #rest) + 1
      end
      if #parts == 0 then return end
      text = table.concat(parts, ' ')
      nPar = nPar + 1
      local t = parPool[nPar] or Text(child, 'GameFontHighlightSmall')
      parPool[nPar] = t
      t:SetText((color or '') .. text .. (color and '|r' or ''))
      t:ClearAllPoints(); t:SetPoint('TOPLEFT', 2, -y - 2); t:SetWidth(w - 4); t:Show()
      local h = t.GetStringHeight and t:GetStringHeight()
      if type(h) ~= 'number' or h <= 0 then h = 12 * math.ceil(#text * 6 / (w - 4)) end
      t.h = h
      y = y + floor(h + 0.5) + 5
    end
    -- the headline
    local simmed = type(v.simDps) == 'number'
    if v.pct then p.big:SetText(pctColor(v.pct) .. fmt(v.pct) .. '%|r')
    elseif v.dps and not simmed then p.big:SetText('|cffffffff' .. fmt(v.dps) .. '|r')
    else p.big:SetText('|cff808080?|r') end
    local l1 = (v.pct and (v.second and 'of the sim with your Raid setup:  ' or 'of the sim:  ') or '') .. (v.dps and ('you ' .. fmt(v.dps, 1) .. ' DPS') or 'no DPS of yours')
    if simmed then l1 = l1 .. ',  the sim ' .. fmt(v.simDps, 1) .. (v.simErr and ' |cffaaaaaa+- ' .. fmt(v.simErr, 1) .. '|r' or '') end
    local l2 = v.sub and tostring(v.sub) or (whenText(e.at) .. ', ' .. lengthText(e.seconds))
    local l3 = {}
    if v.better then l3[1] = 'Better than ' .. fmt(v.better) .. '% of the sim\'s fights' end
    if v.build and simmed then l3[#l3 + 1] = 'The sim played ' .. tostring(v.build) end
    l3 = table.concat(l3, '. ')
    local l4 = v.second and (v.secondPct and pctColor(v.secondPct) .. fmt(v.secondPct) .. '%|r ' or '') .. tostring(v.second) or ''
    if v.second and v.pct and simmed then                   -- shorter, so that the line fits: the tooltip has it all
      p.lines[1]:SetText('of the sim with your Raid setup:  you ' .. fmt(v.dps) .. ',  the sim ' .. fmt(v.simDps))
    else p.lines[1]:SetText(l1) end
    p.lines[2]:SetText(l2); p.lines[3]:SetText(l3); p.lines[4]:SetText(l4)
    local at = 2
    for _, i in ipairs({ 1, 4, 2, 3 }) do
      local t = p.lines[i]
      t:SetShown(i ~= 4 or l4 ~= ''); t:ClearAllPoints(); t:SetPoint('TOPLEFT', 88, -at); t:SetWidth(math.max(1, w - 88))
      if i ~= 4 or l4 ~= '' then at = at + 15 end
    end
    y = at + 1
    top:SetHeight(y)
    top.tipText = '|cffffd100' .. p.title:GetText() .. '|r\n' .. l2 .. '\n\n' .. l1 .. (l4 ~= '' and '\n' .. l4 .. (v.secondErr and ' |cffaaaaaa+- ' .. fmt(v.secondErr, 1) .. '|r' or '') or '') .. (l3 ~= '' and '\n' .. l3 or '')
      .. (v.secondSays and #v.secondSays > 0 and '\n\n' .. table.concat(v.secondSays, '\n') or '')
      .. (v.better and '\n\nNo two fights of the sim are the same: some are luckier (hits, crits). "Better than" is how many of them you beat.' or '')
    -- what it cost you
    local costs, notes = type(v.costs) == 'table' and v.costs or nil, type(v.notes) == 'table' and v.notes or {}
    cell(head(), 1, 'What it cost you', 0, w - 2, nil, 'GameFontNormal')
    if costs and #costs > 0 then
      local most = 0
      for i = 1, #costs do most = math.max(most, tonumber(costs[i].dps) or 0) end
      for i = 1, #costs do
        local c, r = costs[i], row()
        local d = tonumber(c.dps)
        local what, detail = tostring(c.what or ''), tostring(c.detail or '')
        local color = i == 1 and '|cffff6060' or '|cffff9040'
        cell(r, 1, what, 2, 158); cell(r, 2, '|cffaaaaaa' .. detail .. '|r', 166, w - 166 - 80)
        cell(r, 3, d and (color .. fmt(-d, math.abs(d) < 10 and 1 or 0) .. ' DPS|r') or '', w - 76, 74, 'RIGHT')
        if most > 0 and d and d > 0 then
          r.back:SetColorTexture(1, i == 1 and 0.25 or 0.45, 0.2, 0.22); r.back:SetWidth(math.max(1, w * d / most)); r.back:Show()
        end
        r.tipText = '|cffffd100' .. what .. '|r' .. (d and '\nCost you about ' .. fmt(d, 1) .. ' DPS.' or '') .. (detail ~= '' and '\n\n' .. detail or '')
      end
    elseif costs then par('Nothing stands out.', '|cff40d040')
    elseif v.costNote then                                 -- it says why nothing is judged; it comes below
    elseif e.waiting and not simmed then par(READ_AGAIN, '|cffaaaaaa')
    elseif simmed then
      if v.dps then par('There are no numbers of this fight to compare.', '|cffaaaaaa') end
    elseif simming() then par(inCombat() and 'Simmed after the fight.' or 'Simming...', '|cffaaaaaa')
    elseif pending() == 0 then par('There is no sim of this fight to compare with.', '|cffaaaaaa')
    elseif inCombat() then par('Not simmed yet: it waits until you are out of combat.', '|cffaaaaaa')
    elseif WL.jobRunning() or WL.jobGivesWay() then par('Not simmed yet: another sim is running.', '|cffaaaaaa')
    else par(why and tostring(why) or 'Not simmed yet: press Sim.', '|cffaaaaaa') end
    if v.costNote then par(tostring(v.costNote), '|cffaaaaaa') end
    if not v.dps and not v.costNote then
      local told = false
      for i = 1, #notes do if tostring(notes[i]):lower():find('meter', 1, true) then told = true end end
      if not told then par('The game\'s damage meter gave no numbers for this fight, so there is no DPS of yours.', '|cffff9040') end
    end
    -- you and the sim
    local facts = type(v.facts) == 'table' and v.facts or {}
    if #facts > 0 then
      local half = floor((w - 140) / 2)
      local r = head()
      cell(r, 1, 'How you played', 0, 136, nil, 'GameFontNormal'); cell(r, 2, '|cffaaaaaaYou|r', 140, half - 6); cell(r, 3, '|cffaaaaaaThe sim|r', 140 + half, half - 2)
      for i = 1, #facts do
        local f = facts[i]
        r = row()
        local label, you, sim = tostring(f.label or ''), tostring(f.you or '-'), tostring(f.sim or '-')
        cell(r, 1, label, 2, 134); cell(r, 2, f.behind and '|cffff9040' .. you .. '|r' or you, 140, half - 6); cell(r, 3, '|cffaaaaaa' .. sim .. '|r', 140 + half, half - 2)
        r.tipText = '|cffffd100' .. label .. '|r\nYou: ' .. you .. '\nThe sim: ' .. sim
      end
    end
    -- the spells
    local spells = type(v.spells) == 'table' and v.spells or {}
    if #spells > 0 then
      local xs = { { 18, w - 18 - 274 }, { w - 270, 90 }, { w - 176, 50 }, { w - 122, 50 }, { w - 68, 66 } }
      local r = head()
      cell(r, 1, 'Spells', 0, xs[1][2], nil, 'GameFontNormal')
      local caps = { '', 'Casts / the sim', 'Damage', 'The sim', 'More / less' }
      for c = 2, 5 do cell(r, c, '|cffaaaaaa' .. caps[c] .. '|r', xs[c][1], xs[c][2], 'RIGHT') end
      for i = 1, #spells do
        local s = spells[i]
        r = row()
        local name, icon = tostring(s.name or s.key or '?'), spellIcon(s.spellId)
        local n = type(s.casts) == 'number' and fmt(s.casts) or '-'
        local m = type(s.simCasts) == 'number' and fmt(s.simCasts, s.simCasts == floor(s.simCasts) and 0 or 1) or '-'
        local d = tonumber(s.diff)
        local color = s.behind and '|cffff9040' or '|cffffffff'
        if not r.tex then r.tex = r:CreateTexture(nil, 'ARTWORK'); r.tex:SetSize(14, 14); r.tex:SetPoint('LEFT', 0, 0) end
        if icon then r.tex:SetTexture(icon); r.tex:Show() end
        cell(r, 1, color .. name .. '|r', xs[1][1], xs[1][2])
        cell(r, 2, (n == '-' and m == '-') and '-' or n .. ' / ' .. m, xs[2][1], xs[2][2], 'RIGHT')
        cell(r, 3, bigNum(s.dmg), xs[3][1], xs[3][2], 'RIGHT')
        cell(r, 4, '|cffaaaaaa' .. bigNum(s.simDmg) .. '|r', xs[4][1], xs[4][2], 'RIGHT')
        cell(r, 5, d and (color .. (d > 0 and '+' or '') .. bigNum(d) .. '|r') or '-', xs[5][1], xs[5][2], 'RIGHT')
        r.tipText = '|cffffd100' .. name .. '|r\nCasts: you ' .. n .. ', the sim ' .. m .. '\nDamage: you ' .. (tonumber(s.dmg) and fmt(tonumber(s.dmg)) or '-') .. ', the sim ' .. (tonumber(s.simDmg) and fmt(tonumber(s.simDmg)) or '-')
          .. (d and '\nDifference: ' .. (d > 0 and '+' or '') .. fmt(d) or '')
      end
    end
    if #notes > 0 then y = y + 4 end
    for i = 1, #notes do par(tostring(notes[i]), '|cffaaaaaa') end
    for i = nRow + 1, #rowPool do rowPool[i]:Hide() end
    for i = nHead + 1, #headPool do headPool[i]:Hide() end
    for i = nPar + 1, #parPool do parPool[i]:Hide() end
    child:SetHeight(y + 8)
  end

  -- pw is the page's width with its gap to the menu; 8 of it are not the page's own (createNav)
  local function draw()
    local w = (p.pw or 466) - 8
    if entry then drawDetail(w - 28) elseif P.on then P.draw(w, p.ph or 378) elseif shown then drawList(w) end
  end
  p.layout = function() if shown then draw() end end
  p.sync = function()
    if not visible() then return end
    local list = ask('list')
    shown = type(list) == 'table' and list or {}
    if entry then                                          -- still one of the kills kept? (by the same table, or the same boss at the same time)
      local found
      for i = 1, #shown do if shown[i] == entry then found = entry end end
      for i = 1, #shown do if not found and shown[i].at == entry.at and shown[i].name == entry.name then found = shown[i] end end
      entry = found
    end
    view = nil
    local n, more = pending()
    local any = #shown > 0
    if entry then
      local v = ask('view', entry)
      view = type(v) == 'table' and v or { dps = entry.dps, simDps = entry.simDps, pct = entry.pct, notes = { 'The details of this fight could not be worked out.' } }
      p.title:SetText(tostring(view.title or entry.name or 'Unknown boss'))
    end
    if P.on then
      P.load(ask('progress'))
      P.shown, P.noDps = #shown, 0
      for i = 1, #shown do if type(shown[i].dps) ~= 'number' then P.noDps = P.noDps + 1 end end
      if P.boss then p.title:SetText(P.boss) end
    else P.hide() end
    local one = entry ~= nil or P.boss ~= nil              -- a kill or a boss is open
    P.showSwitch(not one and (any or P.on or #(ask('progress') or {}) > 0))
    p.back:SetShown(one); p.title:SetShown(one); scroll:SetShown(entry ~= nil)
    p.about:SetShown(not one); p.list:SetShown(entry == nil and any and not P.on); p.empty:SetShown(entry == nil and not any and not P.on)
    p.sim:SetShown(n > 0 and any and not WL.jobRunning() and not simming())
    if p.sim.SetEnabled then p.sim:SetEnabled(not inCombat()) end
    if not any and not P.on then p.about:SetText('')
    elseif P.on and n > 0 then
      p.about:SetText(n .. (n == 1 and ' kill still waits for its sim' or ' kills still wait for their sim') .. (simming() and (inCombat() and ' (after the fight).' or ' (running).')
        or inCombat() and ' (after the fight).' or (WL.jobRunning() or WL.jobGivesWay()) and ' (another sim is running).' or why and ': ' .. tostring(why) or '.'))
    elseif simming() then p.about:SetText(inCombat() and 'Your kills are simmed after the fight.' or 'Simming your kills...')
    elseif n > 0 then
      p.about:SetText(n .. (n == 1 and ' kill' or ' kills') .. ' not simmed yet' .. (inCombat() and ' (waits until you are out of combat).' or (WL.jobRunning() or WL.jobGivesWay()) and ' (another sim is running).' or why and ': ' .. tostring(why)
        or more > 0 and ', ' .. more .. ' of them no longer in this list.' or '.'))
    elseif P.on then p.about:SetText(#P.bosses > 0 and 'How close you came to the sim over time. Click a boss: its kills.' or '')
    else p.about:SetText('Your last boss kills, newest first. Click one: what it cost you.') end
    -- whose sim is still to come; a kill that says why it has none waits for nothing
    waits = {}
    for i = 1, #shown do
      local e = shown[i]
      if not e.simDps then
        if e.waiting then waits[e] = true
        elseif n > 0 then local v = ask('view', e); waits[e] = not (type(v) == 'table' and v.costNote) end
      end
    end
    draw()
  end
  p.progress = P
  p.open = function(e) entry = e; if scroll.SetVerticalScroll then scroll:SetVerticalScroll(0) end; p.sync() end

  -- the sim of the kills: only while this page is open, out of combat, nothing else running; after Stop not again by itself
  p.start = function()
    if busy or WL.jobRunning() or inCombat() or not visible() then return end
    local n = pending()
    if n == 0 then return end
    busy, why = true, nil
    local ok, reason = ask('start', wait)
    busy = false
    running, had = WL.jobRunning(), n
    if not running and not ok then why = reason or 'The sim could not start.' end
    WL.refresh()
  end
  local function auto() if not stopped and visible() and not WL.jobGivesWay() and not WL.itemsToCome() then p.start() end end   -- your bags or a loot roll are simmed: after them
  WL.onItemsDone = auto
  onChange = function()
    if not visible() then return end
    p.sync(); auto()
  end
  -- a sim of the kills that waited for this page goes on at once
  p.opened = function() entry, stopped, why = nil, false, nil; P.on, P.boss = false, nil; WL.wakeJobs(); p.sync(); auto() end
  -- it gave way to a sim you started: taken up again when that one ends, or when this page is opened
  p.jobDropped = function() if running then running = false; if visible() then p.sync() end end end
  p.jobEnded = function(res)
    if res and res.kind == 'history' or (not res and (running or visible())) then   -- visible: Stop also when they had given way to another sim
      running = false
      -- stopped by you, or it could not sim what was waiting. With a kill less that waits it may go on: another one can have come
      -- meanwhile (killed while the window was closed)
      if not res or ((tonumber(res.ended) or 0) == 0 and pending() >= had) then stopped = true end
      p.sync()
    end
    if res then auto() end
  end
  local ev = CreateFrame('Frame', nil, p)
  ev:RegisterEvent('PLAYER_REGEN_ENABLED'); ev:RegisterEvent('PLAYER_REGEN_DISABLED')
  ev:SetScript('OnEvent', function(_, event) if visible() then p.sync(); if event == 'PLAYER_REGEN_ENABLED' then auto() end end end)
  WL.perfWatch('other', ev)                               -- /wsim perf
  p.back:Hide(); p.title:Hide(); scroll:Hide(); p.list:Hide(); p.empty:Hide(); p.sim:Hide()
  history()
end

-- Raid setup: the website's presets, raid buffs, boss debuffs, consumables, the fight
local COUNT_WHO = { innervate = 'Druids', powerInfusion = 'Priests' }
-- The website's names for its consumable slots (one of each at a time; its app.js CON_GROUPS)
local CON_GROUPS = { flask = 'Flask', spElixir = 'Spell power elixir', shadowElixir = 'Shadow elixir', fireElixir = 'Fire elixir',
  critElixir = 'Crit elixir', manaElixir = 'Mana regeneration elixir', zanza = 'Zanza', blastedLands = 'Blasted Lands',
  food = 'Food (well fed)', drink = 'Drink', rum = 'Rumsey Rum', stone = 'Weapon stone (stacks with an oil)', weapon = 'Weapon oil',
  potion = 'Potion (shared cooldown)', rune = 'Rune (own cooldown)', sapper = 'Engineering: Sapper', explosive = 'Engineering: explosive (shared cooldown)',
  dragonling = 'Engineering: Arcanite Dragonling' }
-- Is this ticked consumable the one of its slot that counts? Settings can hold two of one slot (saved or from a code made
-- before the slots changed - sim v260: Owl and Sages, then two slots, are one now): the fight takes the first in the
-- list (WL.activeConsumables), and the website shows only that one. The list shows the same.
function WL.consumableCounts(cfg, key)
  local C = cfg.consumables
  local g = C[key] and C[key].group
  for _, k in ipairs(WL.CONSUMABLE_ORDER) do
    if C[k] and C[k].on and C[k].group == g then return k == key end
  end
  return false
end
-- The line under a consumable's tip that names the others of its slot: only one of them can be ticked. '' when it is alone.
function WL.consumableGroupText(key)
  local C = WL.DEFAULT_CONFIG.consumables
  local c = C[key]
  if not (c and c.group) then return '' end
  local others = {}
  for _, k in ipairs(WL.CONSUMABLE_ORDER) do if k ~= key and C[k] and C[k].group == c.group then others[#others + 1] = C[k].name end end
  if #others == 0 then return '' end
  return '\n\n' .. (CON_GROUPS[c.group] or 'One of a kind') .. ': one at a time. Ticking it unticks ' .. table.concat(others, ', ', 1, #others - 1) ..
    (#others > 1 and ' and ' or '') .. others[#others] .. '.'
end
-- Raid setup, "Your demon": its health and its own spells (the website's "Your demon" box, same order). Each switch for one
-- demon names it; it does nothing while another demon is out.
local function buildDemonRows(f, row, header, label, place)
  header('fightPet', 'Your demon', 'Your demon has health: the most it can have comes from its base, your Stamina and Fel Vitality. It loses health to the damage set here and to Soul Link\'s share of yours; Demonic Energies, Health Funnel and Devour Magic heal it. At 0 health it dies: its damage, Soul Link, Demonic Knowledge and Master Demonologist are gone until it is summoned again.\n\nWith 0 damage taken (the sim\'s setting) your demon never dies. The switches with a demon\'s name are that demon\'s own spells.')
  local r = row(24, 'fightPet')
  label(r, 'Damage it takes a second', 8)
  place(r, keep(Edit(r, 50, function() return f().petDmgTaken or 0 end, function(v) f().petDmgTaken = math.max(0, v) end,
    'Damage your demon takes each second (Physical, one hit a second; the Voidwalker\'s part of Master Demonologist lowers it).\n\n0 = it is not attacked and never dies (the sim\'s setting).')), 210)
  r = row(24, 'fightPet')
  place(r, keep(Check(r, 'Summon a dead demon again', function() return f().petResummon ~= false end, function(v) f().petResummon = v end,
    'On (the sim\'s setting): a demon that died is summoned again at your next decision - a 10 s cast (Fel Domination when it is ready: 5.5 s shorter and half the mana; Master Summoner makes it shorter and cheaper too), only if it ends at least 1 s before the boss dies.\n\nOff: it stays dead.')), 6)
  r = row(24, 'fightPet')
  label(r, 'Voidwalker: Sacrifice below (%)', 8)
  place(r, keep(Edit(r, 36, function() return f().petSacrificeBelow or 0 end, function(v) f().petSacrificeBelow = math.max(0, math.min(100, v)) end,
    'For the Voidwalker: Sacrifice when its health falls below this percent. The Voidwalker dies, and you get a shield for 30 s that absorbs damage you take and keeps your casts from being pushed back while it holds (Improved Voidwalker makes it larger).\n\n0 = never (the sim\'s setting).')), 210)
  r = row(24, 'fightPet')
  place(r, keep(Check(r, 'Voidwalker: Torment and Suffering', function() return f().petTaunt end, function(v) f().petTaunt = v end,
    'For the Voidwalker: Torment (every 5 s) and Suffering (every 2 minutes) on autocast - threat for the Voidwalker (Improved Voidwalker: more). They cost its mana; its damage stays the same.')), 6)
  r = row(24, 'fightPet')
  place(r, keep(Check(r, 'Felhunter: Tainted Blood', function() return f().petTaintedBlood end, function(v) f().petTaintedBlood = v end,
    'For the Felhunter: Tainted Blood kept up (a melee attacker loses attack power; Improved Felhunter: more). It is counted, but it does not change your damage.')), 6)
  r = row(24, 'fightPet')
  place(r, keep(Check(r, 'Felhunter: Spell Lock on cooldown', function() return f().petSpellLock end, function(v) f().petSpellLock = v end,
    'For the Felhunter: Spell Lock whenever it is ready (Improved Felhunter: 2 / 4 / 6 s shorter cooldown). It is counted; the boss\'s own spells are not simulated.')), 6)
  r = row(24, 'fightPet')
  label(r, 'Felhunter: Devour Magic a minute', 8)
  place(r, keep(Edit(r, 36, function() return f().petDevourPerMin or 0 end, function(v) f().petDevourPerMin = math.max(0, math.min(30, v)) end,
    'For the Felhunter: how many magic effects a minute there are for Devour Magic to remove (0 to 30). Each one it devours heals the Felhunter (Improved Felhunter: more).\n\n0 = none (the sim\'s setting): a boss usually has nothing to devour.')), 210)
  r = row(24, 'fightPet')
  place(r, keep(Check(r, 'Succubus: Soothing Kiss on cooldown', function() return f().petSoothingKiss end, function(v) f().petSoothingKiss = v end,
    'For the Succubus: Soothing Kiss whenever it is ready (every 4 s) - it lowers her threat (Improved Sayaad: more). It costs her mana; her damage stays the same.')), 6)
end
-- Raid setup, "What is each buff worth to me?" (WL.simWorth in Core.lua): the list, over the page's own lists until Back.
local WORTH_FILTERS = { { value = 'all', label = 'Everything' }, { value = 'buffs', label = 'Raid buffs' }, { value = 'debuffs', label = 'On the boss' }, { value = 'consumables', label = 'Consumables' } }
local function worthDps(row)                               -- "+34.2 DPS", green or red; grey while the +- is as big as the number
  local x = floor(math.abs(row.worth) * 10 + 0.5) / 10
  return (math.abs(row.worth) <= row.err and '|cffaaaaaa' or row.worth >= 0 and '|cff40ff40' or '|cffff6060') .. (row.worth < 0 and '-' or '+') .. fmt(x, 1) .. ' DPS|r'
end
local function worthNothing(row) return row.same or math.abs(row.worth) + row.err < 0.05 end
local function worthPct(row, base) return base > 0 and fmt(100 * row.worth / base, 1) .. '%' or '-' end
-- Beyond "on" and "off": 'onYou' = it was on you when you were read, and is not ticked; 'idle' = ticked, but it does not count.
-- The tick is the one of now, so a list of another setup says nothing about it (old).
local function worthMark(row, old)
  local x = WL.cfg[row.tbl][row.key]
  local ticked = x and x.on
  if row.onYou and not ticked then return 'onYou' end
  if ticked and not row.on and not old then return 'idle' end
  return nil
end
-- What was compared, in words: the tooltip of a row.
local function worthTip(row, base, old)
  local d = WL.DEFAULT_CONFIG[row.tbl][row.key]
  local t = { '|cffffd100' .. row.name .. '|r' .. ((d and d.desc) and '\n' .. d.desc or ''), '' }
  local mark = worthMark(row, old)
  if mark == 'onYou' then t[#t + 1] = 'It was on you when you were read, so it is in your numbers although it is not ticked.' end
  if mark == 'idle' then
    local other = table.concat(row.instead, ', ')
    t[#t + 1] = 'Ticked, but not counted now: ' .. (other == '' and 'something it needs is missing.' or row.wasOnYou and other .. ' was on you when you were read.' or 'only one of a kind counts, and that is ' .. other .. '.')
  end
  local with = #row.instead > 0 and ('with it instead of ' .. table.concat(row.instead, ', ')) or 'with it'
  local what = row.on and 'Your setup as it is, against the same without it: ' or 'Your setup as it is, against the same ' .. with .. ': '
  local x = fmt(math.abs(row.worth), 1) .. ' DPS (+- ' .. fmt(row.err, 1) .. ')'
  if worthNothing(row) then t[#t + 1] = what .. 'no difference' .. (row.n > 0 and ' in any of the ' .. row.n .. ' fights' or '') .. '.' .. (row.why and '\n' .. row.why .. '.' or '')
  else
    t[#t + 1] = what .. (row.on and (row.worth >= 0 and 'you would lose ' or 'you would gain ') or (row.worth >= 0 and 'you would gain ' or 'you would lose ')) .. x .. ', ' .. fmt(100 * math.abs(row.worth) / math.max(base, 1), 1) .. '% of your DPS.'
    if math.abs(row.worth) <= row.err then t[#t + 1] = 'The +- is as big as the number: it may be nothing.' end
    t[#t + 1] = '|cffaaaaaaBoth sides played the same ' .. row.n .. ' fights.|r'
  end
  return table.concat(t, '\n')
end
-- The line for the tooltip of a tick box, '' while nothing is known or it belongs to another setup.
local function worthLine(tbl, key)
  local row = WL.worthOf(tbl, key)
  if not row then return '' end
  local r = WL.worthList()
  return '\n\n|cffffd100Worth to you:|r ' .. (worthNothing(row) and 'nothing' or worthDps(row) .. ' |cffaaaaaa+- ' .. fmt(row.err, 1) .. '|r, ' .. worthPct(row, r.base.dps) .. ' of your DPS')
    .. (#row.instead > 0 and (' instead of ' .. table.concat(row.instead, ', ')) or '')
end
-- hidden: the page's own frame, out of the way while the list is open. Gives p.worth = { open(), close(), draw(), isOpen() }.
local function buildWorthView(p, hidden)
  local v = CreateFrame('Frame', nil, p)
  v:SetAllPoints(p); v:Hide()
  local filter = 'all'
  local function oneLine(t) if t.SetWordWrap then t:SetWordWrap(false) end; return t end
  v.backBtn = Button(v, '< Raid setup', 100, function() p.worth.close() end)
  v.backBtn:SetPoint('TOPLEFT', 0, 3)
  v.title = oneLine(Text(v, 'GameFontNormalLarge', 'Worth to you')); v.title:SetPoint('TOPLEFT', 110, 0)
  v.pick = keep(Dropdown(v, 110, function() return WORTH_FILTERS end, function() return filter end, function(x) filter = x end, 'Which of them the list shows.'))
  v.pick:SetPoint('TOPRIGHT', 0, 2)
  v.go = Button(v, 'New numbers', 96, function() p.worth.start() end, function()
    local r, old = WL.worthList()
    return r and not old and 'It was stopped: simulates the ones that are missing.' or 'Reads your character (not in combat) and simulates everything again with what you wear and tick now.'
  end)
  v.go:SetPoint('TOPRIGHT', -116, 3)
  v.about = CreateFrame('Frame', nil, v)
  v.about:SetPoint('TOPLEFT', 0, -26); v.about:SetPoint('TOPRIGHT', 0, -26); v.about:SetHeight(16)
  v.about.text = oneLine(Text(v.about, 'GameFontHighlightSmall')); v.about.text:SetAllPoints()
  tip(v.about, function()
    return (cutOff(v.about.text) and v.about.text:GetText() .. '\n\n' or '') .. 'Each one is compared on its own, with everything else as you have it now. Several together are not worth exactly their sum.\n\n+-: how far off a number can be.'
  end)
  local scroll = CreateFrame('ScrollFrame', 'WarlockSimWorthScroll', v, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 0, -46); scroll:SetPoint('BOTTOMRIGHT', -24, 0)
  local child = CreateFrame('Frame', nil, scroll)
  child:SetSize(400, 10)
  scroll:SetScrollChild(child)
  v.scroll, v.child, v.rowPool, v.headPool, v.parPool = scroll, child, {}, {}, {}
  local function shown() return main ~= nil and main:IsShown() and p:IsShown() and v:IsShown() end

  local function draw()
    if not shown() then return end
    local r, old, running = WL.worthList()
    local w = (p.pw or 466) - 8 - 28
    local nRow, nHead, nPar, y = 0, 0, 0, 0
    child:SetWidth(w); child:SetAlpha(old and 0.45 or 1)
    local function place(f, h) f:ClearAllPoints(); f:SetPoint('TOPLEFT', 0, -y); f:SetWidth(w); f:Show(); y = y + h end
    local function line(h)
      nRow = nRow + 1
      local f = v.rowPool[nRow] or newRow(child, 16)
      v.rowPool[nRow] = f
      for i = 1, #f.cells do f.cells[i]:Hide() end
      f.tipText = nil
      place(f, h)
      return f
    end
    local cols = { { 2, w - 2 - 194 }, { w - 190, 82 }, { w - 104, 52 }, { w - 48, 46 } }
    local function head(text, tipText)
      nHead = nHead + 1
      local f = v.headPool[nHead]
      if not f then
        f = newRow(child, 18); v.headPool[nHead] = f
        f.rule = f:CreateTexture(nil, 'ARTWORK'); f.rule:SetColorTexture(0.58, 0.51, 0.79, 0.6)
        f.rule:SetPoint('BOTTOMLEFT', 0, 0); f.rule:SetPoint('BOTTOMRIGHT', 0, 0); f.rule:SetHeight(1)
      end
      if y > 0 then y = y + 6 end
      place(f, 20)
      cell(f, 1, text, 0, cols[1][2], nil, 'GameFontNormal')
      cell(f, 2, '|cffaaaaaaWorth|r', cols[2][1], cols[2][2], 'RIGHT'); cell(f, 3, '|cffaaaaaa+-|r', cols[3][1], cols[3][2], 'RIGHT'); cell(f, 4, '|cffaaaaaaof DPS|r', cols[4][1], cols[4][2], 'RIGHT')
      f.tipText = tipText
    end
    local function par(text, tipText)                      -- a sentence that may run over several lines
      nPar = nPar + 1
      local f = v.parPool[nPar]
      if not f then
        f = CreateFrame('Frame', nil, child); v.parPool[nPar] = f
        f.text = Text(f, 'GameFontHighlightSmall'); f.text:SetPoint('TOPLEFT', 2, 0)
        tip(f, function(self) return self.tipText end)
      end
      y = y + 6
      f.text:SetWidth(w - 4); f.text:SetText(text)
      local h = f.text.GetStringHeight and f.text:GetStringHeight()
      if type(h) ~= 'number' or h <= 0 then h = 12 * math.ceil(#text * 6 / (w - 4)) end
      h = floor(h + 0.5) + 2
      f:SetHeight(h); f.tipText = tipText
      place(f, h)
    end
    local base = r and r.base and r.base.dps or 0
    local have, could, nothing, alike, done = {}, {}, {}, {}, 0
    for _, row in ipairs(r and r.rows or {}) do
      if row.worth then done = done + 1 end
      if row.worth and (filter == 'all' or filter == row.tbl) and r.base then
        local list = not worthNothing(row) and (row.on and have or could) or #row.instead > 0 and alike or nothing
        list[#list + 1] = row
      end
    end
    local function show(list, title, tipText)
      if #list == 0 then return end
      table.sort(list, function(a, b) if a.worth ~= b.worth then return a.worth > b.worth end; return a.name < b.name end)
      head(title, tipText)
      for i = 1, #list do
        local row = list[i]
        local f = line(16)
        local mark = worthMark(row, old)
        cell(f, 1, row.name .. (mark == 'onYou' and ' |cffaaaaaa(on you)|r' or mark == 'idle' and ' |cffaaaaaa(ticked, not counted)|r' or ''), cols[1][1], cols[1][2])
        cell(f, 2, worthDps(row), cols[2][1], cols[2][2], 'RIGHT')
        cell(f, 3, '|cffaaaaaa' .. fmt(row.err, 1) .. '|r', cols[3][1], cols[3][2], 'RIGHT')
        cell(f, 4, worthPct(row, base), cols[4][1], cols[4][2], 'RIGHT')
        f.tipText = worthTip(row, base, old)
        if #row.instead > 0 then
          local g = line(16)
          cell(g, 1, '|cffaaaaaainstead of ' .. table.concat(row.instead, ', ') .. '|r', 14, w - 16)
          g.tipText = f.tipText
        end
      end
    end
    show(have, 'You have: lost without it', 'What you have ticked (or what was on you when you were read). The number is what you would lose without it.')
    show(could, 'Not ticked: gained with it', 'What is not ticked. The number is what you would gain with it. One of a kind you have already (a flask, an oil, food ...) is compared in place of that one.')
    local function names(list, extra)
      local a, b = {}, {}
      for i = 1, #list do
        local row = list[i]
        a[i] = row.name .. (extra and ' (like ' .. table.concat(row.instead, ', ') .. ')' or row.on and (worthMark(row, old) == 'onYou' and ' (on you)' or ' (ticked)') or '')
        b[i] = '|cffffd100' .. row.name .. '|r: ' .. (row.why or row.n > 0 and 'No difference in any of the ' .. row.n .. ' fights' or 'It changes nothing')
      end
      return table.concat(a, ', '), table.concat(b, '\n')
    end
    if #nothing > 0 then local a, b = names(nothing); par('|cffffd100Worth nothing to you:|r |cffaaaaaa' .. a .. '.|r', b) end
    if #alike > 0 then local a, b = names(alike, true); par('|cffffd100No better and no worse than what you have:|r |cffaaaaaa' .. a .. '.|r', b) end
    if filter == 'all' or filter == 'consumables' then
      for _, s in ipairs(r and r.skipped or {}) do par('|cffffd100Not compared:|r |cffaaaaaa' .. table.concat(s.names, ', ') .. ': ' .. s.why .. '.|r') end
    end
    for i = nRow + 1, #v.rowPool do v.rowPool[i]:Hide() end
    for i = nHead + 1, #v.headPool do v.headPool[i]:Hide() end
    for i = nPar + 1, #v.parPool do v.parPool[i]:Hide() end
    child:SetHeight(y + 8)
    local left = r and r.left or 0
    local t = 'Not simmed yet.'
    if r then
      t = r.base and string.format('Your DPS now: %s |cffaaaaaa+- %s|r', fmt(base, 1), fmt(r.base.err, 1)) or running and 'Simming your setup as it is...' or 'Stopped before anything was known.'
      if r.base and (running or left > 0) then t = t .. string.format('   %d of %d done%s', done, #r.rows, running and '...' or ' (stopped)') end
      if old then t = '|cffff8040Settings, gear or buffs changed since' .. (running and '.' or ': press New numbers.') .. '|r   ' .. t end
    end
    v.about.text:SetText(t)
    v.go:SetText(r and not old and left > 0 and 'Go on' or 'New numbers')
    v.go:SetShown(not WL.jobRunning() and (not r or old or left > 0))
  end

  p.worth = { view = v, draw = draw, isOpen = function() return v:IsShown() end }
  function p.worth.start()
    startSim(function()
      local err = readNow()
      if err then return false, err end
      return WL.simWorth()
    end)
  end
  function p.worth.close() hideMenu(); v:Hide(); hidden:Show(); p.sync() end
  -- The button of the page: shows the list; it starts by itself when there is none for what you wear and tick now.
  function p.worth.open()
    local r, old, running = WL.worthList()
    if not running and (not r or old or r.left > 0) then
      if WL.jobRunning() and not r then say('Another sim is running: wait for it or press Stop.', true); return end
      p.worth.start()
      if not WL.worthList() then return end                -- it could not start: the bar at the bottom says why
    end
    hidden:Hide(); v:Show()
    if scroll.SetVerticalScroll then scroll:SetVerticalScroll(0) end
    draw()
  end
end
local function buildRaidPage(p)
  local scroll =CreateFrame('ScrollFrame', 'WarlockSimBuffScroll', p, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 0, 0); scroll:SetPoint('BOTTOMRIGHT', -24, 0)
  local child = CreateFrame('Frame', nil, scroll)
  child:SetSize(400, 10)
  scroll:SetScrollChild(child)
  local stack, checks = {}, {}
  local function folded(key) return opts().fold[key] end
  local function row(h, section)
    local r = CreateFrame('Frame', nil, child)
    r:SetHeight(h)
    stack[#stack + 1] = { f = r, h = h, section = section }
    return r
  end
  local function relayout()
    local y = 0
    for _, e in ipairs(stack) do
      local hidden = e.section and folded(e.section)
      e.f:SetShown(not hidden)
      if not hidden then
        e.f:ClearAllPoints()
        e.f:SetPoint('TOPLEFT', child, 'TOPLEFT', 0, -y); e.f:SetPoint('TOPRIGHT', child, 'TOPRIGHT', 0, -y)
        y = y + e.h
      end
    end
    child:SetHeight(y + 8)
  end
  local function header(key, label, tooltip)
    local r = row(24)
    local f = keep(Fold(r, label, function() return not folded(key) end, function() opts().fold[key] = not folded(key); relayout() end, tooltip))
    f:SetPoint('TOPLEFT', 0, -4); f:SetPoint('TOPRIGHT', 0, -4)
    return f
  end
  -- the presets
  local pr = row(44)
  local x = 0
  for _, pre in ipairs(WL.presetList()) do
    local none = pre.key == 'none'
    local b = Button(pr, pre.name, none and 64 or 96, function()
      WL.applyPreset(pre.key)
      say(none and 'None: no raid buffs, boss debuffs or consumables ticked.' or (pre.name .. ': buffs, boss debuffs and consumables as the website has them.'))
      WL.refresh()
    end, pre.tip .. '\n\nChanges only which buffs, boss debuffs and consumables are ticked; your gear and the fight stay.')
    b:SetPoint('TOPLEFT', x, -2); x = x + (none and 70 or 102)
  end
  p.now = Line(pr, 'GameFontDisableSmall', 2, -29, 0)
  -- what each of them is worth (buildWorthView)
  local wr = row(28)
  buildWorthView(p, scroll)
  p.worthBtn = Button(wr, 'What is each buff worth to me?', 220, function() p.worth.open() end,
    'Simulates your character with and without each raid buff, boss debuff and consumable of this page, one by one, and lists what each is worth to you with your gear: what to pay for, what to ask for. A flask, oil or food you do not have ticked is compared in place of the one you have.\n\nIt takes one to a few minutes; you can go on playing, and Stop keeps what is done. Reads your character first (not in combat).')
  p.worthBtn:SetPoint('TOPLEFT', 0, -1)
  p.worthNow = Line(wr, 'GameFontDisableSmall', 228, -6, 0)
  if p.worthNow.SetWordWrap then p.worthNow:SetWordWrap(false) end
  -- buffs, debuffs, consumables
  local heads = {}
  local function item(tbl, key, section, others)
    local e = WL.DEFAULT_CONFIG[tbl][key]
    local r = row(20, section)
    local cb = Check(r, e.name, function() return WL.cfg[tbl][key] and WL.cfg[tbl][key].on and (tbl ~= 'consumables' or WL.consumableCounts(WL.cfg, key)) end, function(v)
      WL.cfg[tbl][key].on = v
      if v then others(key)
      elseif tbl == 'consumables' then                           -- the one shown ticked of its slot: none of the slot stays on
        local g = WL.cfg.consumables[key].group
        for _, x in pairs(WL.cfg.consumables) do if x.group == g then x.on = false end end
      end
    end, function() return e.name .. '\n' .. (e.desc or '') .. (tbl == 'consumables' and WL.consumableGroupText(key) or '') .. worthLine(tbl, key) end)
    cb:SetPoint('TOPLEFT', 8, 0)
    cb.label:SetPoint('RIGHT', r, 'RIGHT', e.count ~= nil and -100 or -4, 0)
    if cb.label.SetWordWrap then cb.label:SetWordWrap(false) end
    checks[#checks + 1] = cb
    if e.count ~= nil then                                     -- Innervate / Power Infusion: how many Druids / Priests
      local most = e.maxCount or 5
      local who = COUNT_WHO[key] or 'players'
      local n = Edit(r, 28, function() return WL.cfg[tbl][key].count or 1 end, function(v)
        WL.cfg[tbl][key].count = math.max(1, math.min(most, math.floor(v + 0.5)))
      end, 'How many ' .. who .. ' give you theirs (1 to ' .. most .. '). The next one comes when the last one is over.')
      n:SetPoint('TOPRIGHT', r, 'TOPRIGHT', -6, -1)
      local t = Text(r, 'GameFontHighlightSmall', 'how many'); t:SetPoint('RIGHT', n, 'LEFT', -8, 0)
      checks[#checks + 1] = n
    end
  end
  local function group(tbl, order, key, label, others)
    heads[#heads + 1] = { f = header(key, label, 'Click to show or hide the list.'), tbl = tbl, label = label }
    for i = 1, #order do item(tbl, order[i], key, others) end
  end
  group('buffs', WL.BUFF_ORDER, 'buffs', 'Raid buffs', function(key)
    for k, b in pairs(WL.cfg.buffs) do if k ~= key and b.on and WL.buffsClash(WL.cfg.buffs[key], b) then b.on = false end end
  end)
  group('debuffs', WL.DEBUFF_ORDER, 'debuffs', 'On the boss', function(key)
    local g = WL.cfg.debuffs[key].group
    if g then for k, d in pairs(WL.cfg.debuffs) do if k ~= key and d.group == g then d.on = false end end end
  end)
  group('consumables', WL.CONSUMABLE_ORDER, 'consumables', 'Consumables', function(key)
    local c = WL.cfg.consumables[key]
    for k, x2 in pairs(WL.cfg.consumables) do if k ~= key and x2.group == c.group then x2.on = false end end
    if c.requires and WL.cfg.professions then WL.cfg.professions[c.requires] = true end
  end)
  -- the fight
  local f = function() return WL.cfg.fight end
  local function label(r, text, lx) local t = Text(r, 'GameFontNormalSmall', text); t:SetPoint('TOPLEFT', lx, -4); return t end
  local function place(r, w, wx) w:SetPoint('TOPLEFT', wx, 0); return w end
  header('fight', 'Fight')
  local r = row(24, 'fight')
  label(r, 'Length (s)', 8)
  place(r, keep(Edit(r, 50, function() return f().duration end, function(v) f().duration = math.max(10, math.min(1800, v)) end,
    'How long a fight lasts, in seconds. Each fight is a little shorter or longer than this: by up to the amount in "Give or take" below.')), 100)
  label(r, 'Targets', 170)
  place(r, keep(Dropdown(r, 50, function() return { { value = 1, label = '1' }, { value = 2, label = '2' }, { value = 3, label = '3' } } end,
    function() return f().targets end, function(v) f().targets = v end, 'With 2 or 3 targets, Bane of Havoc (if talented) copies damage to the second one.')), 222)
  place(r, keep(Check(r, 'DoTs on all targets', function() return f().multiDot end, function(v) f().multiDot = v end, 'With 2 or 3 targets: your DoTs and curse are kept up on the extra targets too.')), 280)
  -- the length variation: in seconds (the sim's default, 5) or in percent of the length; one box, for the one chosen
  r = row(24, 'fight')
  local function bySec() return f().durationVarMode == 'sec' end
  label(r, 'Give or take', 8)
  place(r, keep(Edit(r, 36, function() if bySec() then return f().durationVarSec or 0 end return f().durationVarPct or 0 end, function(v)
    if bySec() then f().durationVarSec = math.max(0, math.min(600, v)) else f().durationVarPct = math.max(0, math.min(50, v)) end
  end, function()
    return (bySec() and 'Each fight is shorter or longer than the length above by up to this many seconds'
      or 'Each fight is shorter or longer than the length above by up to this many percent of it')
      .. ', a different amount in every fight, so that the result does not hang on one exact fight length. 0 = every fight exactly as long.'
  end)), 100)
  place(r, keep(Dropdown(r, 110, function() return { { value = 'sec', label = 'seconds' }, { value = 'pct', label = '% of the length' } } end,
    function() return bySec() and 'sec' or 'pct' end, function(v) f().durationVarMode = v end,
    'Whether "Give or take" counts in seconds or in percent of the length. Only the one chosen is used.\n\nThe sim starts with 5 seconds. A settings code from the website made before this choice existed keeps its percent.')), 142)
  r = row(24, 'fight')
  label(r, 'Pop cooldowns', 8)
  place(r, keep(Dropdown(r, 190, function()
    return { { value = 'pull', label = 'At the pull' }, { value = 'doom', label = 'When Bane of Doom explodes' }, { value = 'execute', label = 'In the execute phase' } }
  end, function()
    local v = WL.cfg.options.activesPolicy
    return (v == 'pull' or v == 'doom' or v == 'execute') and v or 'doom'
  end, function(v) WL.cfg.options.activesPolicy = v end, 'When the racial cooldown, the Spellblasting potion and Power Infusion are used for the first time. Afterwards each is used again whenever it is ready.\n\n"When Bane of Doom explodes": when the first Bane of Doom explodes (earlier if waiting would cost a use). If the explosion comes while a Life Tap or a curse is cast, they are used right before that one. A cooldown that would lose more than a quarter of a use by waiting is used right before the first filler cast (Shadow Bolt and the like), once the opening DoTs are up. Eureka! is always used right before a filler.\n\nWith a build that never casts Bane of Doom (the Wrack builds): right before the first Wrack or Shadow Bolt, once the DoTs and the curse are up. Blood Fury and Power Infusion also wait for the last 17 s of a Bane of Agony with Amplify Curse, its strongest ticks. Berserking stays on the pull.')), 100)
  r = row(24, 'fight')
  label(r, 'Trinkets', 8)
  place(r, keep(Dropdown(r, 190, function()
    return { { value = 'cds', label = 'With cooldowns' }, { value = 'ready', label = 'When ready' }, { value = 'execute', label = 'Execute phase' }, { value = 'never', label = 'Never' } }
  end, function()
    local tu = WL.cfg.options.trinketUse or {}
    return tu.trinket1 or 'cds'
  end, function(v) WL.setTrinketUse(WL.cfg, v) end,
    'When the trinkets you wear are used, if the sim knows what they do (Talisman of Ephemeral Power, Zandalarian Hero Charm, The Black Book and more), and other gear with a use effect (Book of the Dead, Robes of Insight). "With cooldowns": together with your racial and Power Infusion ("Pop cooldowns"). "When ready": from the pull on, again whenever ready. "Execute phase": only once the boss is low. "Never": not at all.\n\nA build with "Activate trinket" in its priority (most ready builds) uses them at that step instead, whenever they are ready and its condition holds; "Never" still keeps them unused.\n\nA mana trinket is used when its mana is missing. A trinket\'s plain stats always count, and so does what your main-hand enchant does (Revelation, Grand Sorcerer, Grand Arcanist, Insight).')), 100)
  local function typeList(list) return function() local items = {}; for i = 1, #list do items[i] = { value = list[i].key, label = list[i].name } end; return items end end
  -- a list to tick several in (sim v296): fight.bossType, fight.zone
  local function TickList(width, list, field, tooltip)
    local function names() return WL.kindNames(list, f()[field]) end
    return Dropdown(r, width, function()
      local on, items = {}, {}
      for _, k in ipairs(WL.kindList(f()[field])) do on[k] = true end
      for i = 1, #list do
        local k = list[i].key
        items[i] = { value = k, label = k == '' and list[i].name or '|TInterface\\Buttons\\UI-CheckBox-' .. (on[k] and 'Check' or 'Up') .. ':16:16|t ' .. list[i].name }
      end
      return items
    end, nil, function(v) f()[field] = WL.kindToggle(list, f()[field], v) end, tooltip, function()
      local l = names()
      return #l == 0 and list[1].name or #l <= 2 and table.concat(l, ', ') or l[1] .. ' +' .. (#l - 1)
    end)
  end
  r = row(24, 'fight')
  label(r, 'Boss type', 8)
  place(r, keep(TickList(120, WL.BOSS_TYPES, 'bossType',
    'What the boss is. Tick as many as fit; an item that works against one of them counts. Two consumables care: Blessed Wizard Oil (Undead) and the Potion of Elemental Purging (Elemental). Some trinkets: Mark of the Champion (Demons and Undead), Rune of the Dawn, Royal Seal of Eldre\'Thalas, Draconic Infused Emblem (Dragonkin), Old Gloomlurker Eye (Elementals), Prism of Duality (Elves), Cannonball Runner and more. Other gear: Eventide Blade, Soulrip Staff, Footwraps of the Fallen Watch and Gharalis\' Nightmare (Undead). Set bonuses: Demonheart Raiment (Demons), Scale of the Gods (Dragonkin). A kind of enemy counts as its creature type too: a Satyr is a Demon, a Murloc, a Troll or an Elf a Humanoid, a Dinosaur a Beast.\n\n"Not set": none of those bonuses count.')), 100)
  label(r, 'Zone', 232)
  place(r, keep(TickList(130, WL.ZONE_TYPES, 'zone',
    'Where the fight is. Tick as many as fit. Only some trinkets and set bonuses care ("This effect is doubled in ... areas"): Briarwood Reed (Marsh / Swamp), Golden Banana, Rune of Perfection, Enriched Seal (Forest / Grassland), Second Wind (Mountainous), Rotmender\'s Raiment (Haunted / Wasteland), Violet Sorcerer\'s Vestments (Stronghold / City) and more. Other gear: Fang of the Forlorn (Snowy) and Black Horn Necklace (Stronghold / City).\n\n"Not set": none of those bonuses count.')), 268)
  r = row(24, 'fight')
  label(r, 'Time of day', 8)
  place(r, keep(Dropdown(r, 120, typeList(WL.TIMES_OF_DAY), function() return WL.isNight(WL.cfg) and 'night' or 'day' end, function(v) f().timeOfDay = v end,
    'When the fight is. Only a few items care: Moonwoven Leggings give 7 more spell power at night.')), 100)
  r = row(24, 'fight')
  place(r, keep(Check(r, 'Keep Curse of the Elements up', function() return WL.cfg.options.useCurseOfElements end, function(v) WL.cfg.options.useCurseOfElements = v end,
    'Your Curse of the Elements on the boss. It comes first in every ready build, because the other casters of the raid need it at once, and it is cast again when 3 seconds or less are left.\n\nOff: you never cast it. If another Warlock keeps it up, tick it under "On the boss" instead.')), 6)
  -- Count item summons (sim v257; the website's Options, right after Keep Curse of the Elements up)
  r = row(24, 'fight')
  place(r, keep(Check(r, 'Count item summons (Book of the Dead, Zarla\'s Snack Pouch)', function() return WL.cfg.itemSummons == true end, function(v) WL.cfg.itemSummons = v end,
    'On: items whose use summons a creature use it in the fight: Book of the Dead and Ancient Cornerstone Grimoire (a Summoned Skeleton), Zarla\'s Snack Pouch (a Black Dragon Whelp) and Cannonball Runner (a Scarlet Cannon).\n\nOff: they bring only their stats; the item panel says how much the creature would add. Off is the sim\'s setting, because you often cannot use them in a raid.\n\nA settings code from the website made before this choice existed turns it on: the creatures counted then.')), 6)
  header('fightMore', 'More fight settings', 'Precast, your distance to the boss, movement, hits taken, the Imp\'s Fire Shield on the tank, adds for Soul Harvesting, latency, your reaction after a channel, what your leech spells heal, your Demon Armor.')
  r = row(24, 'fightMore')
  label(r, 'Precast', 8)
  place(r, keep(Dropdown(r, 140, function()
    local items = { { value = '', label = 'Nothing' } }
    for i = 1, #WL.PRECAST_SPELLS do items[#items + 1] = { value = WL.PRECAST_SPELLS[i], label = WL.SPELLS[WL.PRECAST_SPELLS[i]].name } end
    return items
  end, function() return f().precast or '' end, function(v) f().precast = v end, 'A spell you start before the pull so that it finishes as the fight starts.')), 100)
  -- your distance to the boss (sim v249; the website's Encounter, right before "Move every")
  r = row(24, 'fightMore')
  label(r, 'Distance to the boss (yd)', 8)
  place(r, keep(Edit(r, 36, function() return f().distance or 0 end, function(v) f().distance = math.max(0, v) end,
    'How far you stand from the boss, in yards. 0 = right at it: every spell reaches (the sim\'s setting).\n\nEvery enemy of the fight stands there, the extra targets and adds too. Your demon goes to the boss, so its attacks always reach.\n\nA spell that does not reach that far is never cast: the priority skips it and goes on to the next one, and if nothing can be cast you wait.\n\nRanges: most spells 30 yd (Grim Reach adds 10 / 20% to Affliction spells, Destructive Reach to Destruction spells; Shadow Bolt is a Destruction spell), Drain Life 20 yd, Health Funnel 20 yd (to your demon at the boss), Hellfire 10 yd around you, Rain of Fire 30 yd to its centre plus 8 yd around it. Explosives: Goblin Sapper Charge 10 yd around you, Dense Dynamite 30 + 5 yd, Thorium Grenade 45 + 3 yd. The Everlook Pathcarver: 8 yd.')), 170)
  r = row(24, 'fightMore')
  label(r, 'Move every', 8)
  place(r, keep(Edit(r, 36, function() return f().moveEvery end, function(v) f().moveEvery = math.max(0, v) end, 'Every this many seconds you have to move (0 = never). Only instants can be cast while moving.')), 100)
  label(r, 's for', 144)
  place(r, keep(Edit(r, 36, function() return f().moveDuration end, function(v) f().moveDuration = math.max(0, v) end, 'How long each movement lasts, in seconds.')), 178)
  label(r, 's', 220)
  r = row(24, 'fightMore')
  label(r, 'Hit taken every', 8)
  place(r, keep(Edit(r, 36, function() return f().hitEvery end, function(v) f().hitEvery = math.max(0, v) end, 'You take a hit every this many seconds (0 = never): casts are pushed back.')), 100)
  label(r, 's      Latency (ms)', 144)
  place(r, keep(Edit(r, 50, function() return f().latencyMs end, function(v) f().latencyMs = math.max(0, math.min(2000, v)) end, 'Your reaction delay after each cast.')), 256)
  -- the Imp's Fire Shield on the tank, the adds for Soul Harvesting (the website's Encounter, after "Take a hit every")
  r = row(24, 'fightMore')
  place(r, keep(Check(r, 'Imp\'s Fire Shield on the tank', function() return f().fireShield end, function(v) f().fireShield = v end,
    'On: the tank is in your group and wears your Imp\'s Fire Shield while the Imp is out (not after Demonic Sacrifice or a swap to another demon). Every boss melee hit that lands on the tank deals 13 Fire damage to the boss (more with Improved Imp and your demon\'s damage bonuses; no spell power, no crit), counted as your demon\'s damage. The Imp casts it again when it runs out after 3 minutes (165 of its mana, one global cooldown).\n\nOff (the sim\'s setting): the shield only goes on members of your group, and a Druid\'s Thorns on the tank replaces it.')), 6)
  r = row(24, 'fightMore')
  label(r, 'Boss hits the tank every', 8)
  place(r, keep(Edit(r, 36, function() return f().tankHitEvery end, function(v) f().tankHitEvery = math.max(0, v) end,
    'With the Imp\'s Fire Shield on the tank (above): the boss lands a melee hit on the tank every this many seconds, the first at a random moment. Count only the hits that land: a dodge, parry or miss does not set off the shield. 0 = no hits.\n\nThe sim starts with 3: a boss that swings every 2.0 s, with about a third of the swings avoided.')), 160)
  label(r, 's', 202)
  r = row(24, 'fightMore')
  label(r, 'Add dies under Drain Soul every', 8)
  place(r, keep(Edit(r, 36, function() return f().soulHarvestEvery or 0 end, function(v) f().soulHarvestEvery = math.max(0, v) end,
    'Only for builds with the Soul Harvesting talent. 0 = never (the sim\'s setting).\n\nEvery this many seconds an add (not one of the extra targets) is about to die: at your next free moment you put Drain Soul on it (one global cooldown and Drain Soul\'s mana, no damage; not while moving) and it dies as that global cooldown ends. That gives Soul Harvest for 10 s: 50 / 100% of your Spirit regeneration also runs while you cast, and all of it is 50 / 100% higher. Mana per 5 seconds, Life Tap and potions are not raised, and nothing regenerates while you channel.')), 200)
  label(r, 's', 242)
  r = row(24, 'fightMore')
  label(r, 'Channel end delay (ms)', 8)
  place(r, keep(Edit(r, 50, function() return f().channelEndDelayMs end, function(v) f().channelEndDelayMs = math.max(0, math.min(2000, v)) end,
    'Your reaction time after a channel (Wrack, Drain Life, Hellfire, Rain of Fire) that runs to its end: you cannot queue the next spell during a channel, so it starts this long after the channel ends. A Wrack cast again on itself also comes this long after its tick.\n\n150 is what logged fights of Forever Warlocks show after a full Wrack; 0 = at once.')), 160)
  r = row(24, 'fightMore')
  place(r, keep(Check(r, 'Reaction before cutting a channel short', function() return f().clipReaction ~= false end, function(v) f().clipReaction = v end,
    'On: a channel cut short for a spell higher in the priority is cut the channel end delay (and your latency) after the tick, not right on it. The channel runs on until then, and a tick that lands in that time still counts.\n\nOff: it is cut exactly on the tick.')), 6)
  r = row(24, 'fightMore')
  label(r, 'Leech heals (x damage)', 8)
  place(r, keep(Edit(r, 50, function() return f().leechFactor or 1 end, function(v) f().leechFactor = math.max(0, math.min(2, v)) end,
    'Drain Life, Siphon Life, Death Coil and Touch of the Grave heal you for their damage times this number (0 to 2). The target decides how much: fights in the game show 1.0 on a level 60 creature, about 0.73 on a level 61, mostly 0.5 to 1.0. A raid boss has not been measured, so the sim starts with 1 (the full heal).\n\nIt matters only when your health runs short (Life Tap waits for health).')), 160)
  r = row(24, 'fightMore')
  place(r, keep(Check(r, 'Demon Armor (yours)', function() return f().demonArmor ~= false end, function(v) f().demonArmor = v end,
    'Your own Demon Armor, kept up the whole fight (cast before the pull). In the game it gives 570 armor, 15 Shadow resistance and 15 health every 5 seconds; Demonic Aegis raises all three by 15% / 30%. Only the health counts here: it comes back in combat every 2.02 s, like the health every 5 seconds on items. The armor and the Shadow resistance do nothing, because the boss does not hit you.\n\nIt matters only when your health runs short (Life Tap waits for health). On is the sim\'s setting; off: no Demon Armor.')), 6)
  buildDemonRows(f, row, header, label, place)
  r = row(34)
  p.reset = Button(r, 'Back to the sim\'s settings', 190, function()
    WL.cfg = WL.newConfig(); WL.saveSettings(); WL.refresh()
    say('Buffs, boss debuffs, consumables and the fight are back to the sim\'s defaults.')
  end, 'Puts everything on this page back to what the sim starts with. Your character stays as read.')
  p.reset:SetPoint('TOPLEFT', 0, -8)
  relayout()
  p.layout = function() child:SetWidth(math.max(300, (p.pw or 460) - 28)); p.worth.draw() end
  p.opened = function() if p.worth.isOpen() then p.worth.close() end end   -- the page opens with its lists
  p.sync = function()
    for i = 1, #checks do checks[i].sync() end
    for _, h in ipairs(heads) do
      local n, on = 0, 0
      for _, x2 in pairs(WL.cfg[h.tbl]) do n = n + 1; if x2.on then on = on + 1 end end
      h.f.text:SetText(string.format('%s  |cffaaaaaa(%d of %d)|r', h.label, on, n))
    end
    local pre = WL.presetNow()
    local wl, wOld, wRuns = WL.worthList()
    p.worthNow:SetText(not wl and '' or wRuns and 'Simming: click to see the list' or wOld and 'Something changed since' or wl.left > 0 and 'Stopped: click to go on' or 'The list is ready')
    p.worth.draw()
    p.now:SetText(pre and ('Now: ' .. pre.name) or WL.startingSetup() and 'Now: the sim\'s starting settings. Pick one above, or tick your own below.' or 'Now: your own choice')
  end
end

-- The bug report (WL.reportText, Core.lua) in a text box of its own over the Codes page, all of it selected for Ctrl+C. It is
-- made when it is asked for the first time.
local function buildReport(p)
  local f = CreateFrame('Frame', nil, p)
  f:SetAllPoints(p); f:SetFrameLevel((p:GetFrameLevel() or 1) + 20); f:EnableMouse(true)
  local bg = f:CreateTexture(nil, 'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.04, 0.08, 1)
  local title = Text(f, 'GameFontNormal', 'Bug report'); title:SetPoint('TOPLEFT', 0, -2)
  Line(f, 'GameFontHighlightSmall', 0, -20, 0, 'Press Ctrl+C, then paste it into Discord. It holds no names.')
  local scroll = CreateFrame('ScrollFrame', 'WarlockSimReportScroll', f, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 2, -40); scroll:SetPoint('BOTTOMRIGHT', -26, 34)
  local sbg = scroll:CreateTexture(nil, 'BACKGROUND'); sbg:SetAllPoints(); sbg:SetColorTexture(0, 0, 0, 0.45)
  local box = CreateFrame('EditBox', nil, scroll)
  box:SetMultiLine(true); box:SetAutoFocus(false); box:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
  box:SetWidth(math.max(200, (p.pw or 460) - 34))
  scroll:SetScrollChild(box)
  local function selectAll() box:SetFocus(); box:HighlightText() end
  local function close() box:ClearFocus(); f:Hide() end
  scroll:SetScript('OnMouseDown', selectAll)
  box:SetScript('OnMouseUp', selectAll)
  box:SetScript('OnEditFocusGained', function(self) self:HighlightText() end)
  box:SetScript('OnEscapePressed', close)
  box:SetScript('OnTextChanged', function(self, typed)      -- typed over by accident: the text comes back
    if typed and self:GetText() ~= f.text then self:SetText(f.text); self:HighlightText() end
  end)
  Button(f, 'Select all', 100, selectAll, 'Selects the whole text again.'):SetPoint('BOTTOMLEFT', 0, 4)
  Button(f, 'Close', 80, close):SetPoint('BOTTOMLEFT', 106, 4)
  p:SetScript('OnHide', close)                              -- another page or the window closed: not there the next time
  f.box = box
  f.open = function(text)
    f.text = text
    box:SetText(text)
    f:Show()
    selectAll()
  end
  return f
end

-- Codes: settings and build codes from the website in and out, a gear code of what you wear, the loaded builds
local LOADED_ROWS = 6
local function buildCodesPage(p)
  Line(p, 'GameFontHighlightSmall', 0, 0, 0, 'Paste a code from the website (Ctrl+V), or make one to take there (Ctrl+C copies).')
  local scroll = CreateFrame('ScrollFrame', 'WarlockSimCodeScroll', p, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 2, -20); scroll:SetPoint('TOPRIGHT', -26, -20); scroll:SetHeight(84)
  local bg = scroll:CreateTexture(nil, 'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.45)
  local box = CreateFrame('EditBox', nil, scroll)
  box:SetMultiLine(true); box:SetAutoFocus(false); box:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
  box:SetWidth(400)
  box:SetScript('OnEscapePressed', function(self) self:ClearFocus() end)
  scroll:SetScrollChild(box)
  scroll:SetScript('OnMouseDown', function() box:SetFocus() end)
  p.box = box
  local function show(code) box:SetText(code); box:SetFocus(); box:HighlightText() end
  local load = Button(p, 'Load the code', 120, function()
    local code = (box:GetText() or ''):gsub('%s+', '')
    if code:sub(1, #WL.SETTINGS_CODE_PREFIX) == WL.SETTINGS_CODE_PREFIX then
      local o, err = WL.decodeSettings(code)
      if not o then say(err, true); return end
      local c = WL.newConfig()
      local unknown, preBis = WL.applySettings(c, o)
      WL.cfg = c; WL.saveSettings()
      if preBis then say('Settings loaded' .. (#unknown > 0 and (' (not known here: ' .. table.concat(unknown, ', ') .. ')') or '') .. '. The code uses one of the website\'s gear lists (Phase 1 BiS, Pre-BiS or Max Pre-BiS: each build its own items); the addon does not have those lists, so it keeps ' .. (WL.char and 'your character\'s gear numbers.' or 'the gear numbers it had. On the website, switch the gear to Custom to put gear numbers in a code.')); WL.refresh(); return end
      say('Settings loaded' .. (#unknown > 0 and (' (not known here: ' .. table.concat(unknown, ', ') .. ')') or '') .. (WL.char and '. Your character\'s own gear numbers still win: the code\'s gear is used when no character is read.' or '.'))
    elseif code:sub(1, #WL.BUILD_CODE_PREFIX) == WL.BUILD_CODE_PREFIX then
      local b, err, known = WL.addImportedBuild(code)
      if not b then say(err, true); return end
      local errs = WL.validateBuild(b)
      opts().template = b.key
      local rk = WL.ranksText(b.ranks)                          -- the ranks the build casts its spells at (else the highest)
      say('Build "' .. b.short .. '" ' .. (known and 'was loaded before' or 'loaded') .. ': it is your rotation now (My DPS) and in the ranking (Builds).' .. (rk ~= '' and (' Spell ranks: ' .. rk .. '.') or '') .. (b.migrated and (' ' .. table.concat(b.migrated, '. ') .. '.') or '') .. (#errs > 0 and (' Note: ' .. errs[1]) or ''), #errs > 0)
    elseif code:sub(1, #WL.GEAR_CODE_PREFIX) == WL.GEAR_CODE_PREFIX then say('That is a gear code: it is for the website\'s gear builder. The addon reads your gear from the game itself.', true)
    elseif code:find('share=', 1, true) then say('That is a share link. The addon reads settings codes and build codes: on the website use "Make settings code" or "Make build code".', true)
    else say('That is neither a settings code (WFS1:) nor a build code (WFB1:).', true) end
    WL.refresh()
  end, 'Reads the code in the box. A settings code replaces Raid setup (and the gear numbers used when no character is read). A build code adds a build with its priority list.')
  load:SetPoint('TOPLEFT', 0, -110)
  p.bug = Button(p, 'Bug report', 100, function() WL.showReport() end, 'Something wrong? This makes a short text about your character, your settings and the last error, to paste into Discord. It holds no names. /wsim report does the same.')
  p.bug:SetPoint('TOPRIGHT', 0, -110)
  local mk = Text(p, 'GameFontNormal', 'Make a code'); mk:SetPoint('TOPLEFT', 0, -144)
  local s = Button(p, 'My settings', 100, function()
    show(WL.encodeSettings(WL.characterConfig()))
    say('Settings code made' .. (WL.char and ' (with your character\'s gear numbers)' or '') .. '. Copy it with Ctrl+C and paste it on the website under "Input / output".')
  end, 'Makes a settings code of everything set here, with your character\'s gear numbers if one is read. The website opens it under "Input / output".')
  s:SetPoint('TOPLEFT', 0, -162)
  local b = Button(p, 'My build', 100, function()
    local build, notes = WL.characterBuildNow()
    if not build then say(notes[1], true); return end
    show(WL.encodeBuild(build))
    local _, points = WL.talentSplit(build.talents)
    say('Build code made. ' .. (points ~= 51 and 'The website only takes builds with exactly 51 talent points (yours has ' .. points .. ').' or 'Paste it on the website under "Input / output".'), points ~= 51)
  end, 'Your talents, demon and priority list as a build code for the website.')
  b:SetPoint('TOPLEFT', 106, -162)
  local g = Button(p, 'My gear', 100, function()
    local code, items, enchants, notes, bags = WL.gearCode()
    if not code then say(items, true); return end
    show(code)
    say(string.format('Gear code made: %d items, %d enchants%s. Copy it with Ctrl+C and paste it on the website in the gear builder.%s', items, enchants,
      opts().gearBags and string.format(', %d from your bags', bags) or '', #notes > 0 and (' ' .. table.concat(notes, ' ')) or ''), #notes > 0)
  end, 'Makes a gear code of everything you wear: each item with its name, game id, item level, icon and stats, and the enchants (by their text). The website\'s gear builder loads it, so you can look at your own gear there, and it learns items it does not know yet.\n\n"Use:" and "Chance on hit:" effects are not in it; an enchant whose text the addon cannot read is counted as 0 and named.')
  g:SetPoint('TOPLEFT', 212, -162)
  keep(Check(p, 'Bags too', function() return opts().gearBags end, function(v) opts().gearBags = v end,
    '"My gear" also lists the items in your bags that you can wear, so you can send the website everything you have.')):SetPoint('TOPLEFT', 318, -162)
  local lb = Text(p, 'GameFontNormal', 'Loaded builds'); lb:SetPoint('TOPLEFT', 0, -196)
  p.none = Line(p, 'GameFontDisableSmall', 0, -214, 0, 'None. A build code from the website adds one here; it can then be your rotation (My DPS).')
  p.loaded = {}
  for i = 1, LOADED_ROWS do
    local r = CreateFrame('Frame', nil, p)
    r:SetPoint('TOPLEFT', 0, -212 - (i - 1) * 22); r:SetPoint('TOPRIGHT', 0, -212 - (i - 1) * 22); r:SetHeight(22)
    r.name = Text(r, 'GameFontHighlightSmall'); r.name:SetPoint('LEFT', 4, 0); r.name:SetPoint('RIGHT', -84, 0); r.name:SetJustifyV('MIDDLE')
    if r.name.SetWordWrap then r.name:SetWordWrap(false) end
    r.remove = Button(r, 'Remove', 76, function(self)
      local bb = self.build
      if bb and WL.removeImportedBuild(bb.slot) then say('Removed "' .. (bb.short or '?') .. '".'); WL.refresh() end
    end, 'Removes this loaded build. If it was your rotation, the closest ready build is used again.')
    r.remove:SetPoint('RIGHT', 0, 0)
    r:Hide()
    p.loaded[i] = r
  end
  p.layout = function()
    local w = math.max(200, (p.pw or 460) - 34)
    box:SetWidth(w)
    if p.report then p.report.box:SetWidth(w) end
  end
  p.sync = function()
    local list = WL.imported or {}
    for i = 1, LOADED_ROWS do
      local r, bb = p.loaded[i], list[i]
      if bb then
        r.remove.build = bb
        r.name:SetText((bb.short or '?') .. (opts().template == bb.key and '  |cffffd100(your rotation)|r' or ''))
        r:Show()
      else r:Hide() end
    end
    p.none:SetShown(#list == 0)
  end
end

-- Options: accuracy and speed, the helper bar, the minimap button
local function buildOptionsPage(p)
  local y = 0
  local function head(text) local t = Text(p, 'GameFontNormal', text); t:SetPoint('TOPLEFT', 0, y); y = y - 20 end
  local function label(text, x) local t = Text(p, 'GameFontNormalSmall', text); t:SetPoint('TOPLEFT', x, y - 4); return t end
  head('Accuracy and speed')
  label('Fights per sim', 0)
  keep(Edit(p, 56, function() return opts().fights end, function(v) opts().fights = math.max(10, math.min(20000, floor(v))) end,
    'How many fights are played and averaged - with "Stop early" on, the most that are played. More fights = a steadier number and a longer wait. 300 is good for a quick look, 1000 and more to compare close builds.')):SetPoint('TOPLEFT', 110, y)
  label('While simming', 190)
  keep(Dropdown(p, 120, function() return { { value = 'auto', label = 'Automatic' }, { value = 'smooth', label = 'Stay smooth' }, { value = 'fast', label = 'Sim faster' }, { value = 'fastest', label = 'Fastest' } } end,
    function() return opts().speed end, function(v) opts().speed = v end, 'The game gives addons one processor core, shared with the game itself. "Automatic" keeps the game at about 30 frames a second or more while a sim runs, and takes very little while you fight. "Stay smooth" sims for 8 ms of every frame: the game runs nearly as usual. "Sim faster" takes 30 ms: about twice as quick, the game stutters a little. "Fastest" takes 100 ms: the sim gets nearly the whole core, the game drops to about 10 frames a second until it is done. The results are the same at every speed: only the wait changes.')):SetPoint('TOPLEFT', 280, y)
  y = y - 26
  keep(Check(p, 'Stop early when the result is exact enough', function() return opts().stopEarly ~= false end, function(v) opts().stopEarly = v end,
    'Stops a sim as soon as its result is exact enough, instead of always playing every fight: the number of fights set becomes the most that are played (never fewer than 40).\n\nA DPS stops when its +- is 0.5% of it. A comparison (an item, What if, a stat weight, the numbers on the character sheet) plays the same fights on both sides and stops when the +- of the difference is 0.5 DPS or a tenth of the difference - often after a few dozen fights.\n\nOff: every sim plays exactly the number of fights set.')):SetPoint('TOPLEFT', -2, y)
  y = y - 24
  keep(Check(p, 'Stat weights: what hit, crit, haste, Intellect and Spell Pierce are worth', function() return opts().weights end, function(v) opts().weights = v end,
    'Also works out what hit, crit, haste, Intellect and Spell Pierce are worth in spell power for your build (My DPS); for Undead also Stamina (Touch of the Grave hits by your health). Hit counts only up to the cap: close to it, its worth is measured over the hit that still fits. With an Imp, haste is worth far more just below about 23.5% haste in all: from there on its Firebolts come faster. Needs six more runs on the same fights (Undead: seven); each stops as soon as its weight is exact enough.')):SetPoint('TOPLEFT', -2, y)
  y = y - 36
  head('The helper bar')
  keep(Check(p, 'Show it', function() return opts().helper == true end, function(v) WL.helper.toggle(v) end,
    "A small bar in your fights: the spell the sim would cast next with your character, the two after it, cooldowns and mana items to use with it, and the seconds until your target dies. The sim's own priority list decides, with the time left worked out from how fast your target loses health.\n\nOn a short fight it also skips what would not pay off: a cast that cannot end before the target dies, Bane of Doom, Curse of the Elements outside raids and Life Tap while your mana still pays the next spell. Right before the target dies it shows an instant finisher, or that it is too late for a cast.\n\nOnly if your talents fit one of the sim's builds (your rotation on My DPS).\n\nIt reads your target's health, your mana, your buffs and the target's debuffs from the game. Should the game ever hide one of them from addons, the helper follows your own casts instead; without the target's health the time to kill is the fight length (Raid setup) on a raid boss and a guess elsewhere, shown in grey.")):SetPoint('TOPLEFT', -2, y)
  p.move = Button(p, 'Move the bar', 120, function()
    local moving = WL.helper.toggleMove()
    say(moving and 'Drag the helper bar where you want it, then press "Done moving".' or 'Helper bar placed.')
    p.move:SetText(moving and 'Done moving' or 'Move the bar')
  end, 'Shows the bar so you can drag it where you want it. Press again when it is in place (/wsim helper move does the same).')
  p.move:SetPoint('TOPLEFT', 110, y)
  y = y - 28
  label('Helper works', 0)
  keep(Dropdown(p, 150, function() return { { value = 'all', label = 'Everywhere' }, { value = 'raid', label = 'Raid bosses only' } } end,
    function() return opts().helperWhere == 'raid' and 'raid' or 'all' end, function(v) opts().helperWhere = v; if WL.helper.F then WL.helper.endFight() end end,
    "Everywhere: in every fight - raid bosses, dungeons, the open world. The time to kill is your target's, and the rotation follows it: on a pack of trash that dies in a few seconds no long DoTs, no Bane of Doom.\n\nRaid bosses only: the bar shows on a raid boss (or a world boss) and nowhere else.")):SetPoint('TOPLEFT', 110, y)
  y = y - 26
  -- the look of the bar (H.look, H.setLook)
  local function tens(from, to, default)
    local list = {}
    for v = from, to, 10 do list[#list + 1] = { value = v, short = v .. '%', label = v .. '%' .. (v == default and ' (default)' or '') } end
    return list
  end
  local SEE = '\n\nIt changes at once, also in a fight. "Move the bar" shows the bar while you try.'
  label('Size', 0)
  keep(Dropdown(p, 70, function() return tens(60, 200, 100) end, function() return (WL.helper.look()) end, function(v) WL.helper.setLook('helperSize', v) end,
    'How big the helper bar is. It stays where you put it and never leaves the screen.' .. SEE)):SetPoint('TOPLEFT', 110, y)
  label('Transparency', 190)
  keep(Dropdown(p, 70, function() return tens(0, 80, 0) end, function() return (select(2, WL.helper.look())) end, function(v) WL.helper.setLook('helperClear', v) end,
    'How much of the game you see through the helper bar: 0% is the usual look, 80% is only just there.' .. SEE)):SetPoint('TOPLEFT', 280, y)
  y = y - 26
  label('Spells shown', 0)
  keep(Dropdown(p, 150, function() return { { value = 1, label = 'Only the next' }, { value = 2, label = 'The next and one more' }, { value = 3, label = 'The next and two more' } } end,
    function() return (select(3, WL.helper.look())) end, function(v) WL.helper.setLook('helperSpells', v) end,
    'How many spells the helper bar shows. With fewer the bar gets narrower. Cooldowns and mana items to use with the next spell are always shown.' .. SEE)):SetPoint('TOPLEFT', 110, y)
  Button(p, 'Default look', 120, function() WL.helper.setLook(); WL.refresh(); say('The helper bar has its default look again.') end,
    'Size 100%, transparency 0%, the next spell and two more. The bar stays where it is.'):SetPoint('TOPLEFT', 280, y)
  y = y - 36
  head('The addon')
  keep(Check(p, 'Minimap button', function() return opts().minimapButton ~= false end, function(v) opts().minimapButton = v; WL.updateMinimapButton() end,
    'The round button at the edge of the minimap: click opens or closes this window, right-click sims your character, drag moves it. /wsim minimap does the same as this box.')):SetPoint('TOPLEFT', -2, y)
  y = y - 30
  Line(p, 'GameFontDisableSmall', 0, y, 0, '/wsim help lists the chat commands. The window can be made bigger or smaller at its bottom right corner.')
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the window
-- ---------------------------------------------------------------------------------------------------------------------
local PAGES = {
  { key = 'dps', name = 'My DPS', icon = 'Interface\\Icons\\Spell_Shadow_ShadowBolt', build = buildDpsPage },
  { key = 'whatif', name = 'What if', icon = 'Interface\\Icons\\INV_Misc_QuestionMark', build = buildWhatIfPage },
  { key = 'items', name = 'Items', icon = 'Interface\\Icons\\INV_Chest_Cloth_08', build = buildItemsPage },
  { key = 'builds', name = 'Builds', icon = 'Interface\\Icons\\INV_Misc_Book_11', build = buildBuildsPage },
  { key = 'history', name = 'History', icon = 'Interface\\Icons\\INV_Misc_PocketWatch_01', build = buildHistoryPage },
  { key = 'raid', name = 'Raid setup', icon = 'Interface\\Icons\\INV_Potion_25', build = buildRaidPage },
  { key = 'codes', name = 'Codes', icon = 'Interface\\Icons\\INV_Misc_Note_01', build = buildCodesPage },
  { key = 'options', name = 'Options', icon = 'Interface\\Icons\\Trade_Engineering', build = buildOptionsPage },
}
local function selectPage(key)
  hideMenu()
  if not pages[key] then key = 'dps' end
  opts().page = key
  if key == 'raid' and WL.db.firstSteps then WL.db.firstSteps.raid = true end
  for i = 1, #PAGES do
    local k = PAGES[i].key
    pages[k]:SetShown(k == key)
    navButtons[i].bg:SetColorTexture(0.58, 0.51, 0.79, k == key and 0.5 or 0)
  end
  if WL.refresh then WL.refresh() end
  if ready and pages[key].opened then pages[key].opened() end
end
WL.selectPage = selectPage

-- everything that follows the window's size: the pages' width and height, how many result bars fit
local function relayout(w, h)
  local pw, ph = w - NAV - 3 * PAD, h - TOP - FOOT - 8
  for i = 1, #PAGES do
    local p = pages[PAGES[i].key]
    p.pw, p.ph = pw, ph
    if p.layout then p.layout() end
  end
end
local function savePlace()
  local a, _, b, x, y = main:GetPoint(1)
  WL.db.pos = { a, b, x, y }
  local w, h = main:GetWidth(), main:GetHeight()
  if type(w) == 'number' and type(h) == 'number' then WL.db.size = { floor(w + 0.5), floor(h + 0.5) } end
end

local function createFrame()
  main = CreateFrame('Frame', 'WarlockSimFrame', UIParent, BackdropTemplateMixin and 'BackdropTemplate' or nil)
  local size = type(WL.db.size) == 'table' and WL.db.size or {}
  local w = math.max(MIN_W, math.min(MAX_W, tonumber(size[1]) or W0))
  local h = math.max(MIN_H, math.min(MAX_H, tonumber(size[2]) or H0))
  main:SetSize(w, h); main:SetFrameStrata('MEDIUM'); main:SetToplevel(true)
  main:SetClampedToScreen(true); main:SetMovable(true); main:EnableMouse(true)
  main:SetResizable(true)
  if main.SetResizeBounds then main:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H) end
  local pos = WL.db.pos
  if type(pos) == 'table' and pos[1] then main:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0) else main:SetPoint('CENTER', 80, 0) end
  if main.SetBackdrop then
    main:SetBackdrop({ bgFile = 'Interface\\Buttons\\WHITE8X8', edgeFile = 'Interface\\Tooltips\\UI-Tooltip-Border', edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    main:SetBackdropColor(0.05, 0.04, 0.08, 0.95); main:SetBackdropBorderColor(0.58, 0.51, 0.79, 1)
  else
    local bg = main:CreateTexture(nil, 'BACKGROUND'); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.04, 0.08, 0.95)
  end
  local drag = CreateFrame('Frame', nil, main)
  drag:SetPoint('TOPLEFT', 0, 0); drag:SetPoint('TOPRIGHT', -30, 0); drag:SetHeight(28)
  drag:EnableMouse(true); drag:RegisterForDrag('LeftButton')
  drag:SetScript('OnDragStart', function() main:StartMoving() end)
  drag:SetScript('OnDragStop', function() main:StopMovingOrSizing(); savePlace() end)
  local title = Text(main, 'GameFontNormalLarge', "Xn's Warlock Sim"); title:SetPoint('TOPLEFT', PAD, -9)
  local ver = Text(main, 'GameFontDisableSmall', 'v' .. WL.VERSION .. '  -  /wsim'); ver:SetPoint('LEFT', title, 'RIGHT', 8, -1)
  local close = CreateFrame('Button', nil, main, 'UIPanelCloseButton')
  close:SetPoint('TOPRIGHT', 0, 0)
  close:SetScript('OnClick', function() main:Hide() end)
  main:SetScript('OnHide', hideMenu)
  local line = main:CreateTexture(nil, 'ARTWORK'); line:SetColorTexture(0.58, 0.51, 0.79, 0.6)
  line:SetPoint('TOPLEFT', PAD, -TOP + 4); line:SetPoint('TOPRIGHT', -PAD, -TOP + 4); line:SetHeight(1)
  -- the corner that makes the window bigger or smaller
  local grip = CreateFrame('Button', nil, main)
  grip:SetSize(16, 16); grip:SetPoint('BOTTOMRIGHT', -3, 3)
  grip:SetNormalTexture('Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up')
  grip:SetHighlightTexture('Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight')
  grip:SetPushedTexture('Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down')
  grip:SetScript('OnMouseDown', function() hideMenu(); main:StartSizing('BOTTOMRIGHT') end)
  grip:SetScript('OnMouseUp', function() main:StopMovingOrSizing(); savePlace(); relayout(main:GetWidth(), main:GetHeight()) end)
  tip(grip, 'Drag to make the window bigger or smaller.')
  main:SetScript('OnSizeChanged', function(_, nw, nh) if type(nw) == 'number' and type(nh) == 'number' then relayout(nw, nh) end end)
  return w, h
end

local function createNav()
  local split = main:CreateTexture(nil, 'ARTWORK'); split:SetColorTexture(0.58, 0.51, 0.79, 0.35)
  split:SetPoint('TOPLEFT', PAD + NAV + 4, -TOP - 2); split:SetPoint('BOTTOMLEFT', PAD + NAV + 4, FOOT + 2); split:SetWidth(1)
  for i = 1, #PAGES do
    local d = PAGES[i]
    local b = CreateFrame('Button', nil, main)
    b:SetSize(NAV - 4, 24)
    b:SetPoint('TOPLEFT', PAD, -TOP - 4 - (i - 1) * 27 - (d.key == 'options' and 12 or 0))
    b.bg = b:CreateTexture(nil, 'BACKGROUND'); b.bg:SetAllPoints()
    local hl = b:CreateTexture(nil, 'HIGHLIGHT'); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    local ic = b:CreateTexture(nil, 'ARTWORK'); ic:SetSize(18, 18); ic:SetPoint('LEFT', 4, 0); ic:SetTexture(d.icon)
    local t = Text(b, 'GameFontNormalSmall', d.name); t:SetPoint('LEFT', 28, 0); t:SetJustifyV('MIDDLE')
    b:SetScript('OnClick', function() selectPage(d.key) end)
    navButtons[i] = b
    local page = CreateFrame('Frame', nil, main)
    page:SetPoint('TOPLEFT', PAD + NAV + 2 * PAD - 4, -TOP - 4); page:SetPoint('BOTTOMRIGHT', -PAD, FOOT + 4)
    pages[d.key] = page
    d.build(page)
    if page.sync then keep(page) end
  end
end

-- the bar at the bottom shows a sim of yours while it runs; one that waits (the History page's, in combat) only on its page
local function footBusy()
  if WL.jobGivesWay() then return not WL.jobPaused() or (pages.items ~= nil and pages.items:IsShown()) end   -- your bags, a loot roll
  return WL.jobRunning() or (WL.jobPaused() and pages.history ~= nil and pages.history:IsShown()) or false
end
local function footShow(busy) foot.progress:SetShown(busy); foot.stop:SetShown(busy); foot.status:SetShown(not busy); foot.hover:SetShown(not busy) end
-- a sim began or ended, or your character was read again (the character sheet does that too): the open page follows
local function lookAgain()
  local k = opts().page
  if k == 'items' or k == 'raid' or views[k] then pages[k].sync(); lookAtResult() end
end
local function createFoot()
  local line = main:CreateTexture(nil, 'ARTWORK'); line:SetColorTexture(0.58, 0.51, 0.79, 0.6)
  line:SetPoint('BOTTOMLEFT', PAD, FOOT); line:SetPoint('BOTTOMRIGHT', -PAD, FOOT); line:SetHeight(1)
  foot.progress = CreateFrame('StatusBar', nil, main)
  foot.progress:SetPoint('BOTTOMLEFT', PAD, 28); foot.progress:SetPoint('BOTTOMRIGHT', -PAD - 70, 28); foot.progress:SetHeight(16)
  foot.progress:SetStatusBarTexture('Interface\\Buttons\\WHITE8X8'); foot.progress:SetStatusBarColor(0.3, 0.75, 0.35, 0.8)
  foot.progress:SetMinMaxValues(0, 1)
  local pbg = foot.progress:CreateTexture(nil, 'BACKGROUND'); pbg:SetAllPoints(); pbg:SetColorTexture(0, 0, 0, 0.5)
  foot.progressText = Text(foot.progress, 'GameFontHighlightSmall'); foot.progressText:SetPoint('LEFT', 4, 0)
  foot.stop = Button(main, 'Stop', 62, function() WL.cancelJob() end)
  foot.stop:SetPoint('BOTTOMRIGHT', -PAD, 25)
  foot.status = Text(main, 'GameFontHighlightSmall')
  foot.status:SetPoint('BOTTOMLEFT', PAD, 28); foot.status:SetPoint('BOTTOMRIGHT', -PAD, 28)
  foot.status:SetJustifyV('BOTTOM')
  if foot.status.SetWordWrap then foot.status:SetWordWrap(false) end
  foot.hover = CreateFrame('Frame', nil, main)              -- the whole message, when the line is too short for it
  foot.hover:SetPoint('BOTTOMLEFT', PAD, 25); foot.hover:SetPoint('BOTTOMRIGHT', -PAD, 25); foot.hover:SetHeight(20)
  tip(foot.hover, function() return cutOff(foot.status) and foot.status:GetText() or nil end)
  foot.tip = Text(main, 'GameFontDisableSmall'); foot.tip:SetPoint('BOTTOMLEFT', PAD, 9); foot.tip:SetPoint('BOTTOMRIGHT', -PAD - 150, 9)
  if foot.tip.SetWordWrap then foot.tip:SetWordWrap(false) end
  foot.fights = Text(main, 'GameFontDisableSmall'); foot.fights:SetPoint('BOTTOMRIGHT', -PAD - 14, 9); foot.fights:SetJustifyH('RIGHT')
  main:RegisterEvent('PLAYER_EQUIPMENT_CHANGED')          -- other items on: the result on screen may be of before (your character is not read for it)
  main:RegisterEvent('PLAYER_REGEN_ENABLED'); main:RegisterEvent('PLAYER_ALIVE'); main:RegisterEvent('PLAYER_UNGHOST')
  main:SetScript('OnEvent', function(_, event)
    if event == 'PLAYER_EQUIPMENT_CHANGED' then foot.char = false; return end
    WL.readAfterFight(event == 'PLAYER_REGEN_ENABLED')
  end)
  main:SetScript('OnUpdate', function()
    local done, total, label, secs, paused = WL.jobProgress()
    local busy = done ~= nil and footBusy()
    if busy ~= foot.progress:IsShown() then footShow(busy) end   -- a fight began or ended: the bar follows
    local running = WL.jobRunning()
    if running ~= foot.running or WL.char ~= foot.char then foot.running, foot.char = running, WL.char; lookAgain() end
    if not busy then return end
    if paused then
      foot.progressText:SetText(string.format('%s: %d of %d fights - goes on after the fight', label, done, total))
      return
    end
    foot.progress:SetValue(total > 0 and done / total or 0)
    local left = done > 0 and secs * (total - done) / done or nil
    foot.progressText:SetText(string.format('%s: %d of %d fights%s', label, done, total, left and string.format(' - about %d s left', floor(left + 0.5)) or ''))
  end)
  WL.perfWatch('other', main)                             -- /wsim perf
end

local function create()
  opts().tab = nil                                        -- the tab of the window before v0.18.0
  if type(opts().fold) ~= 'table' then opts().fold = { buffs = true, debuffs = true, consumables = true, fightMore = true } end
  if opts().fold.fightPet == nil then opts().fold.fightPet = true end   -- "Your demon" starts folded, saved settings from before it too
  local w, h = createFrame()
  createNav()
  createFoot()
  relayout(w, h)
  for k, v in pairs(views) do render(v) end
  selectPage(opts().page)
end

function WL.refresh()
  if not main then return end
  for i = 1, #syncers do if syncers[i].sync then syncers[i].sync() end end
  footShow(footBusy())
  lookAtResult()
  local click = WL.itemClickText()
  foot.tip:SetText(click and ('|cff9482c9Tip:|r ' .. click .. ' any item to sim what it is worth.')
    or 'Item sims are switched off (Items, "Sim an item with").')
  local F = WL.cfg.fight                                  -- the length with its variation: "10 fights, 175-185 s"
  local d = F.duration or 0
  local v = F.durationVarMode == 'sec' and math.min(F.durationVarSec or 0, math.max(0, d - 1)) or d * (F.durationVarPct or 0) / 100
  if v >= 0.5 then foot.fights:SetText(string.format('%d fights, %d-%d s', opts().fights or 0, floor(d - v + 0.5), floor(d + v + 0.5)))
  else foot.fights:SetText(string.format('%d fights, %d s each', opts().fights or 0, floor(d + 0.5))) end
  WL.saveSettings()
end
local partial                                             -- the result on screen of which a part is still being simmed
WL.onJobEnd = function(res, err)
  if not res and partial then                             -- stopped, or an error: what is there stays, and says that the rest is missing
    partial.stopped = true
    for _, v in pairs(views) do if v.current and (v.current == partial or v.current.back == partial) then render(v) end end
  end
  partial = nil
  firstStepsDone(res)
  if res and res.kind == 'item' then
    if WL.onItemResult then WL.onItemResult(res) end
  elseif res and res.kind == 'worth' then
    if main then say(string.format('|cffaaaaaaWhat each buff is worth: %d fights in %s s. The list is on Raid setup.|r', res.fights or 0, fmt(res.seconds or 0, 1))) end
  elseif res and (res.kind == 'bags' or res.kind == 'roll') then
    local bag = res.kind == 'bags' and WL.bagSims()
    if main and bag and (bag.stopped == 'gear' or bag.stopped == 'settings') then say('|cffffb060Your bags: stopped on the way, as your ' .. bag.stopped .. ' changed. Sim them again on the Items page.|r')
    elseif main and bag and not bag.stopped then say(string.format('|cffaaaaaaYour bags are simmed: %d fights in %s s.|r', res.fights or 0, fmt(res.seconds or 0, 1))) end
  elseif res and res.kind == 'history' then
    if main then say(string.format('|cffaaaaaaYour kills are simmed: %d fights in %s s.|r', res.fights or 0, fmt(res.seconds or 0, 1))) end
  elseif res then
    WL.lastResult = res
    if main then
      WL.showResult(res)
      if res.remembered then say('|cffaaaaaaNothing has changed since this was simmed: the result is the same.|r')
      else say(string.format('|cffaaaaaa%d fights in %s s (%s ms of sim time a fight).|r', res.fights, fmt(res.seconds, 1), fmt(res.fights > 0 and 1000 * res.cpuSeconds / res.fights or 0, 1))) end
    end
  else
    if WL.onItemResult then WL.onItemResult(nil, err) end
    if main then say(tostring(err), true) end
  end
  WL.refresh()
  if main then pages.history.jobEnded(res) end
end
-- a sim that waited (the History page's) gave way to one you started
WL.onJobDropped = function()
  if main then pages.history.jobDropped() end
end
-- a part of the result is ready (the DPS before the stat weights, the builds one by one): show it while the rest is simmed
WL.onJobPartial = function(res)
  if res and res.kind == 'history' then return end
  if res and res.kind == 'worth' then if main then pages.raid.worth.draw() end; return end
  WL.lastResult, partial = res, res
  firstStepsDone(res)
  if main then WL.showResult(res) end
end
-- Opening the window reads your character (out of combat): one look at the game's numbers when it opens, nothing while
-- it stays open. In combat the character read last stays.
local function readOnOpen()
  if InCombatLockdown and InCombatLockdown() then return end
  WL.doReadCharacter()
end
-- Opened while you were fighting and no character is known yet (the first steps say it is read by itself): read once when the
-- fight is over; died in it: when you live again. As every reading nobody asked for it waits (up to WL.waitToRead) while the
-- game still hides your buffs or a short one is on you. A character that is there stays as it is.
local fightOver, looking                                  -- when the fight ended; a look is already on its way
function WL.readAfterFight(over)
  if over then fightOver = GetTime() end
  if looking or WL.char or not main:IsShown() or (InCombatLockdown and InCombatLockdown()) then return end
  local out = fightOver and GetTime() - fightOver or 0
  local wait = fightOver and WL.waitToRead(out, out) or 0
  if wait > 0 and C_Timer and C_Timer.After then
    looking = true
    C_Timer.After(math.min(wait, 2), function() looking = nil; WL.readAfterFight() end)
  elseif WL.doReadCharacter(true) then WL.refresh() end
end
function WL.toggleWindow()
  if not WL.db then return end
  if not main then create() elseif main:IsShown() then main:Hide(); return end
  readOnOpen()
  main:Show()
  WL.refresh()
  ready = true
  local p = pages[opts().page]
  if p and p.opened then p.opened() end
end
-- Escape closes the window: its name goes on the game's list of windows that Escape closes (UISpecialFrames), the way
-- other addons' windows do it in this client (ItemRack's options window).
-- NOT RegisterGameMenuEscHandler (Blizzard's newer hand-in, tried in v0.6.1/0.6.2): it puts an entry made by the addon
-- into the game's own list of Escape handlers, which the game reads on every Escape - after that, the rest of the
-- game's Escape work counts as the addon's, and its protected steps (clearing your target) were blocked with
-- "WarlockSim has been blocked from an action only available to the Blizzard UI".
if type(UISpecialFrames) == 'table' then
  local listed = false
  for i = 1, #UISpecialFrames do if UISpecialFrames[i] == 'WarlockSimFrame' then listed = true end end
  if not listed then tinsert(UISpecialFrames, 'WarlockSimFrame') end
end

-- the key binding "Sim my character" and a right-click on the minimap button: the window opens on My DPS and Sim is
-- pressed (your character is read first, if you are not fighting)
function WL.simFromKey()
  if not WL.db then return end
  if not main then create() end
  if not main:IsShown() then main:Show() end
  ready = true
  selectPage('dps')
  simMine()
end

-- /wsim report and the button on the Codes page: the text is made first, so opening the window changes nothing in it
function WL.showReport()
  if not WL.db then return end
  local text = WL.reportText()
  if not main then create() end
  if not main:IsShown() then main:Show() end
  ready = true
  selectPage('codes')
  local p = pages.codes
  p.report = p.report or buildReport(p)
  p.report.open(text)
  say('Write under it what went wrong, and what you did just before.')
end
