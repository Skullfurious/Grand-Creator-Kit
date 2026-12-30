local _, ns = ...

-- Zone-aware ambient UI weather engine (snowfall with bounding-box accumulation & shake-off, plus drifting
-- ashes & cinders). Runs on one click-through unnamed overlay frame with pre-allocated particle and snow-cap
-- pools so OnUpdate performs zero allocations and pauses cleanly when inactive or in combat.
local Kit = ns.ThemeKit
local floor, min, max, sin, random = math.floor, math.min, math.max, math.sin, math.random

local Weather = {}
ns.Weather = Weather

local VALID_MODES = { off = true, auto = true, snow = true, cinders = true }
local DEFAULT_DB = { mode = "auto", intensity = 1.0, pauseCombat = true }

ns.WEATHER_RANGES = {
  intensity = { 0.25, 2.0, 0.05 },
}

-- Known WoW Forever / Classic (+ Northrend future-proof) uiMapIDs for automatic zone weather.
local ZONE_MAP_EFFECT = {
  -- Snowy zones
  [1426] = "snow", -- Dun Morogh
  [1452] = "snow", -- Winterspring
  [1416] = "snow", -- Alterac Mountains
  [1459] = "snow", -- Alterac Valley
  [115] = "snow",  -- Dragonblight
  [118] = "snow",  -- Icecrown
  [120] = "snow",  -- The Storm Peaks
  [121] = "snow",  -- Zul'Drak
  [127] = "snow",  -- Crystalsong Forest
  -- Volcanic / ash / cinder zones
  [1428] = "cinders", -- Burning Steppes
  [1427] = "cinders", -- Searing Gorge
  [1419] = "cinders", -- Blasted Lands
  [33] = "cinders",   -- Blackrock Mountain
  [34] = "cinders",   -- Blackrock Mountain: Blackrock Caverns
  [35] = "cinders",   -- Blackrock Mountain: Blackrock Depths
  [232] = "cinders",  -- Molten Core
  [287] = "cinders",  -- Blackwing Lair
}

-- Lowercased zone and subzone names for automatic weather detection (fallback when map ID is unavailable).
local ZONE_NAME_EFFECT = {
  -- Snowy zones & exterior Dun Morogh / Ironforge gate subzones
  ["dun morogh"] = "snow",
  ["winterspring"] = "snow",
  ["alterac mountains"] = "snow",
  ["alterac valley"] = "snow",
  ["coldridge valley"] = "snow",
  ["gates of ironforge"] = "snow",
  ["ironforge airfield"] = "snow",
  ["kharanos"] = "snow",
  ["everlook"] = "snow",
  ["the storm peaks"] = "snow",
  ["storm peaks"] = "snow",
  ["icecrown"] = "snow",
  ["dragonblight"] = "snow",
  ["zul'drak"] = "snow",
  ["crystalsong forest"] = "snow",
  -- Volcanic / ash / cinder zones
  ["burning steppes"] = "cinders",
  ["searing gorge"] = "cinders",
  ["blasted lands"] = "cinders",
  ["blackrock mountain"] = "cinders",
  ["blackrock spire"] = "cinders",
  ["blackrock depths"] = "cinders",
  ["molten core"] = "cinders",
  ["blackwing lair"] = "cinders",
}

-- Particle and snow-cap pool constants (pre-allocated once; zero OnUpdate allocations).
local MAX_PARTICLES = 84
local AMBIENT_MAX = 68
local BURST_START = 69
local MAX_BOXES = 8
local BINS = 20
local MAX_PILE_H = 8.0
local MELT_RATE = 0.08 -- px per second while idle
local GRAVITY = 240.0  -- px/s^2 for dislodged snow burst chunks

-- Pre-allocated color tables for snow, glowing embers and dark ash flecks.
local SNOW_COLORS = {
  { 0.96, 0.98, 1.00 },
  { 0.88, 0.95, 1.00 },
  { 0.82, 0.91, 1.00 },
}
local EMBER_COLORS = {
  { 1.00, 0.48, 0.08 },
  { 1.00, 0.78, 0.22 },
  { 0.95, 0.22, 0.06 },
}
local ASH_COLORS = {
  { 0.44, 0.40, 0.38 },
  { 0.30, 0.28, 0.27 },
}

-- Runtime state (all tables allocated once at pool build).
local overlay
local built = false
local activeEffect = "none" -- "snow" | "cinders" | "none"
local ambientCount = 0
local burstNext = BURST_START
local screenW, screenH = 1600, 900

-- Parallel particle arrays (zero table allocations during OnUpdate).
local pTex = {}
local pActive = {}
local pKind = {} -- 0 = ambient snow/ember, 1 = dislodged snow burst, 2 = ash fleck
local pX = {}
local pY = {}
local pVX = {}
local pVY = {}
local pSize = {}
local pPhase = {}
local pFreq = {}
local pAmp = {}
local pLife = {}
local pMaxLife = {}
local pAlpha = {}

-- Pre-allocated bounding-box snow-cap pool.
local capPool = {}

-- Clamps v between lo and hi.
local function Clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

-- Returns v when it is a readable non-secret finite number, otherwise nil.
local function SafeNum(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return nil end
  end
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
  return nil
end

-- Returns v when it is a readable non-secret non-empty string, otherwise nil.
local function SafeStr(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return nil end
  end
  if type(v) == "string" and v ~= "" then return v end
  return nil
end

-- Safely checks whether the player is in combat lockdown.
local function InCombat()
  if type(InCombatLockdown) ~= "function" then return false end
  local ok, locked = pcall(InCombatLockdown)
  return ok and locked == true
end

-- Safely sets visibility on a texture.
local function SetTexShown(tex, on)
  if type(tex.SetShown) == "function" then tex:SetShown(on and true or false)
  elseif on then if type(tex.Show) == "function" then tex:Show() end
  else if type(tex.Hide) == "function" then tex:Hide() end end
end

-- Ensures GrandCreatorKitDB.weather exists with clean default values without touching saved themes.
function Weather.EnsureDB()
  if type(ns.db) ~= "table" then return DEFAULT_DB end
  if type(ns.db.weather) ~= "table" then ns.db.weather = {} end
  local w = ns.db.weather
  if not VALID_MODES[w.mode] then w.mode = DEFAULT_DB.mode end
  local inten = SafeNum(w.intensity)
  w.intensity = inten and Clamp(inten, ns.WEATHER_RANGES.intensity[1], ns.WEATHER_RANGES.intensity[2]) or DEFAULT_DB.intensity
  if type(w.pauseCombat) ~= "boolean" then w.pauseCombat = DEFAULT_DB.pauseCombat end
  return w
end

-- Returns the configured weather mode ("off", "auto", "snow", or "cinders").
function Weather.Mode()
  return Weather.EnsureDB().mode
end

-- Sets the weather mode and refreshes the active simulation.
function Weather.SetMode(mode)
  if not VALID_MODES[mode] then return end
  Weather.EnsureDB().mode = mode
  Weather.Refresh()
end

-- Returns the configured weather particle intensity (0.25 to 2.0).
function Weather.Intensity()
  return Weather.EnsureDB().intensity
end

-- Sets the weather particle intensity (0.25 to 2.0) and updates active particle count.
function Weather.SetIntensity(v)
  local n = SafeNum(v)
  if not n then return end
  Weather.EnsureDB().intensity = Clamp(n, ns.WEATHER_RANGES.intensity[1], ns.WEATHER_RANGES.intensity[2])
  Weather.Refresh()
end

-- Returns true when ambient weather pauses and hides during combat.
function Weather.PauseCombat()
  return Weather.EnsureDB().pauseCombat == true
end

-- Enables or disables automatic pausing of ambient weather in combat.
function Weather.SetPauseCombat(on)
  Weather.EnsureDB().pauseCombat = on and true or false
  Weather.Refresh()
end

-- Detects the automatic ambient weather effect for the player's current zone ("snow", "cinders", or "none").
function Weather.DetectZone()
  if type(C_Map) == "table" and type(C_Map.GetBestMapForUnit) == "function" then
    local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    mapID = ok and SafeNum(mapID) or nil
    if mapID and ZONE_MAP_EFFECT[mapID] then
      return ZONE_MAP_EFFECT[mapID]
    end
  end
  if type(GetSubZoneText) == "function" then
    local ok, sub = pcall(GetSubZoneText)
    sub = ok and SafeStr(sub) or nil
    if sub then
      local eff = ZONE_NAME_EFFECT[sub:lower()]
      if eff then return eff end
    end
  end
  if type(GetRealZoneText) == "function" then
    local ok, zone = pcall(GetRealZoneText)
    zone = ok and SafeStr(zone) or nil
    if zone then
      local eff = ZONE_NAME_EFFECT[zone:lower()]
      if eff then return eff end
    end
  end
  return "none"
end

-- Resolves the currently active effect considering mode, zone detection, and combat pause.
local function ResolveEffect()
  local db = Weather.EnsureDB()
  if db.mode == "off" then return "none" end
  if db.pauseCombat and InCombat() then return "none" end
  if db.mode == "snow" then return "snow" end
  if db.mode == "cinders" then return "cinders" end
  return Weather.DetectZone()
end

-- Returns the currently running effect ("snow", "cinders", or "none").
function Weather.ActiveEffect()
  return activeEffect
end

-- Returns true when weather would run but is currently paused because of combat.
function Weather.IsCombatPaused()
  local db = Weather.EnsureDB()
  if db.mode == "off" or not db.pauseCombat or not InCombat() then return false end
  if db.mode == "snow" or db.mode == "cinders" then return true end
  return Weather.DetectZone() ~= "none"
end

-- Refreshes cached UIParent dimensions safely without allocating.
local function UpdateScreenSize()
  local ui = UIParent
  if type(ui) ~= "table" then return end
  if type(ui.GetWidth) == "function" then
    local okW, w = pcall(ui.GetWidth, ui)
    w = okW and SafeNum(w) or nil
    if w and w > 0 then screenW = w end
  end
  if type(ui.GetHeight) == "function" then
    local okH, h = pcall(ui.GetHeight, ui)
    h = okH and SafeNum(h) or nil
    if h and h > 0 then screenH = h end
  end
end

-- Resets a single snow-cap slot and hides all of its mound strip textures (zero allocations).
local function ClearCap(cap)
  local bins, tex = cap.bins, cap.tex
  for k = 1, BINS do
    bins[k] = 0
    SetTexShown(tex[k], false)
  end
  cap.boxId = nil
  cap.visible = false
  cap.seen = false
  cap.total = 0
end

-- Clears all snow-cap slots and hides all mound strips (zero allocations).
local function ClearAllCaps()
  for c = 1, MAX_BOXES do
    local cap = capPool[c]
    if cap then ClearCap(cap) end
  end
end

-- Initializes one ambient snowflake slot at the top edge (or spread across the screen when initial is true).
local function SpawnSnowflake(i, initial)
  local sz = 2.0 + random() * 2.8
  local col = SNOW_COLORS[random(1, #SNOW_COLORS)]
  local alpha = 0.55 + random() * 0.40
  pActive[i] = true
  pKind[i] = 0
  pX[i] = random() * screenW
  pY[i] = initial and (random() * screenH) or (screenH + random() * 24)
  pVX[i] = -6 + random() * 12
  pVY[i] = -(24 + random() * 34)
  pSize[i] = sz
  pPhase[i] = random() * 6.28318
  pFreq[i] = 0.9 + random() * 1.6
  pAmp[i] = 10 + random() * 18
  pAlpha[i] = alpha
  local tex = pTex[i]
  tex:SetSize(sz, sz)
  tex:SetColorTexture(col[1], col[2], col[3], 1)
  tex:SetAlpha(alpha)
  tex:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", pX[i], pY[i])
  SetTexShown(tex, true)
end

-- Initializes one ambient ember or ash fleck slot (drifting upward and diagonally).
local function SpawnCinder(i, initial)
  local isAsh = random() < 0.38
  local sz = isAsh and (2.0 + random() * 1.8) or (2.0 + random() * 2.4)
  local col = isAsh and ASH_COLORS[random(1, #ASH_COLORS)] or EMBER_COLORS[random(1, #EMBER_COLORS)]
  local alpha = isAsh and (0.45 + random() * 0.30) or (0.72 + random() * 0.28)
  pActive[i] = true
  pKind[i] = isAsh and 2 or 0
  pX[i] = initial and (random() * screenW) or (random() * screenW - screenW * 0.15)
  pY[i] = initial and (random() * screenH) or (-random() * 28)
  pVX[i] = 10 + random() * 24
  pVY[i] = isAsh and (16 + random() * 24) or (26 + random() * 36)
  pSize[i] = sz
  pPhase[i] = random() * 6.28318
  pFreq[i] = 1.6 + random() * 2.8
  pAmp[i] = 12 + random() * 20
  pAlpha[i] = alpha
  local tex = pTex[i]
  tex:SetSize(sz, sz)
  tex:SetColorTexture(col[1], col[2], col[3], 1)
  tex:SetAlpha(alpha)
  tex:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", pX[i], pY[i])
  SetTexShown(tex, true)
end

-- Launches one dislodged snow chunk using a pre-allocated burst pool slot (zero allocations).
local function LaunchBurstChunk(x, y, strength)
  local i = burstNext
  burstNext = burstNext + 1
  if burstNext > MAX_PARTICLES then burstNext = BURST_START end
  local sz = 2.6 + random() * 2.2
  pActive[i] = true
  pKind[i] = 1
  pX[i] = x
  pY[i] = y
  pVX[i] = (-55 + random() * 110) * strength
  pVY[i] = (18 + random() * 48) * strength
  pSize[i] = sz
  pLife[i] = 0.45 + random() * 0.40
  pMaxLife[i] = pLife[i]
  pAlpha[i] = 0.92
  local tex = pTex[i]
  tex:SetSize(sz, sz)
  tex:SetColorTexture(0.94, 0.98, 1.00, 1)
  tex:SetAlpha(0.92)
  tex:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", x, y)
  SetTexShown(tex, true)
end

-- Updates a snow-cap slot's strip textures and cached total height (zero allocations).
local function RenderCap(cap)
  local span = cap.right - cap.left
  if span <= 0 then return end
  local binW = span / BINS
  local bins, tex = cap.bins, cap.tex
  local top = cap.top - 1
  local total = 0
  for k = 1, BINS do
    local h = bins[k]
    total = total + h
    local t = tex[k]
    if h >= 0.35 then
      t:SetSize(binW + 0.6, h)
      t:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", cap.left + (k - 1) * binW, top)
      SetTexShown(t, true)
    else
      SetTexShown(t, false)
    end
  end
  cap.total = total
end

-- Safely extracts a registered frame's screen-space left, right and top coordinates in UIParent space.
local function FrameBounds(box, uiScale)
  local f = box.frame
  if type(f) ~= "table" then return nil end
  local okV, vis
  if type(f.IsVisible) == "function" then
    okV, vis = pcall(f.IsVisible, f)
  elseif type(f.IsShown) == "function" then
    okV, vis = pcall(f.IsShown, f)
  end
  if not (okV and vis) then return nil end
  if type(f.GetLeft) ~= "function" or type(f.GetRight) ~= "function" or type(f.GetTop) ~= "function" then
    return nil
  end
  local okL, l = pcall(f.GetLeft, f)
  local okR, r = pcall(f.GetRight, f)
  local okT, t = pcall(f.GetTop, f)
  l = okL and SafeNum(l) or nil
  r = okR and SafeNum(r) or nil
  t = okT and SafeNum(t) or nil
  if not (l and r and t) then return nil end
  local fScale = uiScale
  if type(f.GetEffectiveScale) == "function" then
    local okS, s = pcall(f.GetEffectiveScale, f)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then fScale = s end
  end
  local ratio = fScale / uiScale
  local bl = l * ratio + box.insetX
  local br = r * ratio - box.insetX
  local bt = t * ratio + box.topOffset
  if br - bl < 16 or bt <= 0 or bt > screenH then return nil end
  return bl, br, bt
end

-- Synchronizes active snow-cap slots against currently visible registered weather bounding boxes (zero allocations).
local function SyncCaps()
  local uiScale = 1
  if type(UIParent) == "table" and type(UIParent.GetEffectiveScale) == "function" then
    local okS, s = pcall(UIParent.GetEffectiveScale, UIParent)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then uiScale = s end
  end
  for c = 1, MAX_BOXES do
    capPool[c].seen = false
  end
  local boxes = Kit.ListWeatherBoxes()
  for b = 1, #boxes do
    local box = boxes[b]
    local bl, br, bt = FrameBounds(box, uiScale)
    if bl then
      local slot
      for c = 1, MAX_BOXES do
        local cap = capPool[c]
        if cap.boxId == box.id then
          slot = cap
          break
        elseif not slot and cap.boxId == nil then
          slot = cap
        end
      end
      if slot then
        slot.boxId = box.id
        slot.left = bl
        slot.right = br
        slot.top = bt
        slot.visible = true
        slot.seen = true
      end
    end
  end
  for c = 1, MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId ~= nil and not cap.seen then
      ClearCap(cap)
    end
  end
end

-- Zero-allocation per-frame physics step for snowfall, snow caps, burst chunks and drifting cinders.
local function OnUpdate(_, dt)
  dt = SafeNum(dt)
  if not dt or dt <= 0 then return end
  if dt > 0.05 then dt = 0.05 end
  UpdateScreenSize()

  if activeEffect == "snow" then
    SyncCaps()
    for i = 1, ambientCount do
      if pActive[i] then
        local ph = pPhase[i] + pFreq[i] * dt
        pPhase[i] = ph
        local oldY = pY[i]
        local nx = pX[i] + (pVX[i] + sin(ph) * pAmp[i]) * dt
        local ny = oldY + pVY[i] * dt
        if nx < 0 then nx = nx + screenW elseif nx > screenW then nx = nx - screenW end

        local landed = false
        for c = 1, MAX_BOXES do
          local cap = capPool[c]
          if cap.visible and nx >= cap.left and nx <= cap.right then
            local span = cap.right - cap.left
            local bin = floor((nx - cap.left) / span * BINS) + 1
            if bin < 1 then bin = 1 elseif bin > BINS then bin = BINS end
            local bins = cap.bins
            local surfaceY = cap.top + bins[bin]
            if oldY >= cap.top - 2 and ny <= surfaceY then
              bins[bin] = min(MAX_PILE_H, bins[bin] + 1.1)
              if bin > 1 then bins[bin - 1] = min(MAX_PILE_H, bins[bin - 1] + 0.45) end
              if bin < BINS then bins[bin + 1] = min(MAX_PILE_H, bins[bin + 1] + 0.45) end
              landed = true
              break
            end
          end
        end

        if landed or ny < -8 then
          SpawnSnowflake(i, false)
        else
          pX[i] = nx
          pY[i] = ny
          pTex[i]:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", nx, ny)
        end
      end
    end

    -- Dislodged snow chunks from shake-off impulses.
    for i = BURST_START, MAX_PARTICLES do
      if pActive[i] then
        local life = pLife[i] - dt
        local vy = pVY[i] - GRAVITY * dt
        local vx = pVX[i] * (1 - 1.5 * dt)
        local nx = pX[i] + vx * dt
        local ny = pY[i] + vy * dt
        if life <= 0 or ny < -10 then
          pActive[i] = false
          SetTexShown(pTex[i], false)
        else
          pLife[i] = life
          pVX[i] = vx
          pVY[i] = vy
          pX[i] = nx
          pY[i] = ny
          local tex = pTex[i]
          tex:SetAlpha(pAlpha[i] * (life / pMaxLife[i]))
          tex:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", nx, ny)
        end
      end
    end

    -- Slow settling/melting and rendering of each visible snow cap.
    local melt = MELT_RATE * dt
    for c = 1, MAX_BOXES do
      local cap = capPool[c]
      if cap.visible then
        local bins = cap.bins
        for k = 1, BINS do
          local h = bins[k]
          if h > 0 then
            h = h - melt
            if h < 0 then h = 0 end
            bins[k] = h
          end
        end
        RenderCap(cap)
      end
    end
  elseif activeEffect == "cinders" then
    for i = 1, ambientCount do
      if pActive[i] then
        local ph = pPhase[i] + pFreq[i] * dt
        pPhase[i] = ph
        local nx = pX[i] + (pVX[i] + sin(ph) * pAmp[i]) * dt
        local ny = pY[i] + pVY[i] * dt
        if ny > screenH + 12 or nx > screenW + 16 then
          SpawnCinder(i, false)
        else
          pX[i] = nx
          pY[i] = ny
          local tex = pTex[i]
          tex:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", nx, ny)
          if pKind[i] == 0 then
            tex:SetAlpha(pAlpha[i] * (0.55 + 0.45 * sin(ph * 2.7)))
          end
        end
      end
    end
  end
end

-- Shake impulse listener: dislodges a fraction of piled snow off the named box and launches snow burst chunks.
local function OnShake(id, strength)
  if activeEffect ~= "snow" or not built then return end
  local target
  for c = 1, MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == id and cap.visible then
      target = cap
      break
    end
  end
  if not target or target.total <= 0.1 then return end

  local s = Clamp(SafeNum(strength) or 1.0, 0.1, 2.0)
  local dropFrac = Clamp(0.28 * s, 0.08, 0.75)
  local bins = target.bins
  local span = target.right - target.left
  local binW = span / BINS
  local chunks = floor(Clamp(2 + s * 4, 2, 10) + 0.5)
  local launched = 0

  for k = 1, BINS do
    local oldH = bins[k]
    if oldH > 0 then
      if launched < chunks and oldH >= 0.4 then
        local cx = target.left + (k - 0.5) * binW
        LaunchBurstChunk(cx, target.top + oldH * 0.5, s)
        launched = launched + 1
      end
      local nh = oldH * (1 - dropFrac)
      if nh < 0.35 then nh = 0 end
      bins[k] = nh
    end
  end
  RenderCap(target)
end

-- Builds the unnamed full-screen click-through overlay frame and pre-allocates particle & snow-cap pools once.
local function EnsureBuilt()
  if built or not (CreateFrame and UIParent) then return end
  built = true
  overlay = CreateFrame("Frame", nil, UIParent)
  overlay:SetAllPoints(UIParent)
  overlay:SetFrameStrata("TOOLTIP")
  overlay:SetFrameLevel(1)
  overlay:EnableMouse(false)
  overlay:Hide()

  for i = 1, MAX_PARTICLES do
    local tex = overlay:CreateTexture(nil, "OVERLAY")
    tex:SetSize(3, 3)
    tex:SetColorTexture(1, 1, 1, 1)
    tex:ClearAllPoints()
    SetTexShown(tex, false)
    pTex[i] = tex
    pActive[i] = false
    pKind[i] = 0
    pX[i], pY[i], pVX[i], pVY[i] = 0, 0, 0, 0
    pSize[i], pPhase[i], pFreq[i], pAmp[i] = 3, 0, 1, 10
    pLife[i], pMaxLife[i], pAlpha[i] = 0, 1, 1
  end

  for c = 1, MAX_BOXES do
    local bins, tex = {}, {}
    for k = 1, BINS do
      bins[k] = 0
      local t = overlay:CreateTexture(nil, "ARTWORK")
      t:SetColorTexture(0.90, 0.96, 1.00, 0.86)
      t:ClearAllPoints()
      SetTexShown(t, false)
      tex[k] = t
    end
    capPool[c] = {
      boxId = nil,
      left = 0,
      right = 0,
      top = 0,
      visible = false,
      seen = false,
      total = 0,
      bins = bins,
      tex = tex,
    }
  end
end

-- Attaches OnShake to GrandThemeLink.weather.onShake without adding globals.
local function AttachShakeListener()
  Kit.ListWeatherBoxes()
  local link = GrandThemeLink
  if type(link) == "table" and type(link.weather) == "table" then
    if type(link.weather.onShake) == "table" then
      link.weather.onShake.creator = OnShake
    elseif link.weather.onShake == nil then
      link.weather.onShake = { creator = OnShake }
    end
  end
end

-- Hides all particles and snow caps and stops OnUpdate cleanly.
local function StopSimulation()
  activeEffect = "none"
  ambientCount = 0
  if not built then return end
  overlay:SetScript("OnUpdate", nil)
  for i = 1, MAX_PARTICLES do
    pActive[i] = false
    SetTexShown(pTex[i], false)
  end
  ClearAllCaps()
  overlay:Hide()
end

-- Re-evaluates mode, zone, combat state and intensity, starting/updating or stopping the simulation.
function Weather.Refresh()
  AttachShakeListener()
  local want = ResolveEffect()
  if want == "none" then
    StopSimulation()
    return
  end

  EnsureBuilt()
  if not built then return end
  UpdateScreenSize()

  local db = Weather.EnsureDB()
  local targetCount = floor(Clamp(36 * db.intensity, 10, AMBIENT_MAX) + 0.5)
  local switching = want ~= activeEffect
  activeEffect = want

  if switching then
    ClearAllCaps()
    for i = BURST_START, MAX_PARTICLES do
      pActive[i] = false
      SetTexShown(pTex[i], false)
    end
    for i = 1, targetCount do
      if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
    end
    for i = targetCount + 1, AMBIENT_MAX do
      pActive[i] = false
      SetTexShown(pTex[i], false)
    end
  else
    if targetCount > ambientCount then
      for i = ambientCount + 1, targetCount do
        if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
      end
    elseif targetCount < ambientCount then
      for i = targetCount + 1, ambientCount do
        pActive[i] = false
        SetTexShown(pTex[i], false)
      end
    end
  end
  ambientCount = targetCount

  if want == "snow" then SyncCaps() end
  overlay:Show()
  overlay:SetScript("OnUpdate", OnUpdate)
end

-- Returns the total accumulated snow height across all bins on boxId (0 when none).
function Weather.SnowTotal(boxId)
  if not built then return 0 end
  for c = 1, MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId then return cap.total end
  end
  return 0
end

-- Returns the unnamed full-screen overlay frame (nil before first activation).
function Weather.Frame()
  return overlay
end

-- Returns activeEffect, activeAmbientCount, activeBurstCount, totalSnowAcrossBoxes.
function Weather.Stats()
  local amb, burst, snow = 0, 0, 0
  if built then
    for i = 1, AMBIENT_MAX do if pActive[i] then amb = amb + 1 end end
    for i = BURST_START, MAX_PARTICLES do if pActive[i] then burst = burst + 1 end end
    for c = 1, MAX_BOXES do snow = snow + capPool[c].total end
  end
  return activeEffect, amb, burst, snow
end

-- Registers zone and combat events to update automatic ambient weather safely (never COMBAT_LOG_EVENT_UNFILTERED).
if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ev:RegisterEvent("PLAYER_ENTERING_WORLD")
  ev:RegisterEvent("ZONE_CHANGED")
  ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
  ev:RegisterEvent("ZONE_CHANGED_INDOORS")
  ev:RegisterEvent("PLAYER_REGEN_DISABLED")
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  ev:SetScript("OnEvent", function()
    Weather.Refresh()
    if ns.IsOpen and ns.IsOpen() and ns.W and ns.W.Refresh then ns.W.Refresh() end
  end)
end

AttachShakeListener()
