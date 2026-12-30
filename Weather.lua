local _, ns = ...

-- Zone-aware ambient UI weather engine:
-- - Snow mode: 3-depth-layer crystalline snowfall with wind gusts, depth slip-past (no upper-frame rain shadow),
--   screen-glass melt & drip droplets, smooth wind-sculpted snow-drift ribbons, and lively shake-off snow puffs.
-- - Ashes & Cinders mode: ADD-blended flickering embers, dark smoky ash flecks, subtle warm edge glow, and spark bursts.
-- - Safe read-only auto-discovery of verified visible game and third-party UI frames (chat, occupied action bar rows,
--   quest tracker, existing unit frames, minimap, damage meters) with effective-alpha checks and painted-visual
--   verification, plus zero-hook read-only chat typing shake-off. Grand Radar is always excluded.
-- Runs on one unnamed click-through overlay frame with pre-allocated pools so OnUpdate performs zero allocations.
local Kit = ns.ThemeKit
local floor, min, max, abs, sin, random = math.floor, math.min, math.max, math.abs, math.sin, math.random
local select, type, pcall = select, type, pcall

local Weather = {}
ns.Weather = Weather

local MEDIA = "Interface\\AddOns\\GrandCreatorKit\\media\\"
local TEX_FLAKE = MEDIA .. "weather_flake.tga"
local TEX_EMBER = MEDIA .. "weather_ember.tga"
local TEX_MOUND = MEDIA .. "weather_mound.tga"

local VALID_MODES = { off = true, auto = true, snow = true, cinders = true }
local DEFAULT_DB = { mode = "auto", intensity = 1.0, pauseCombat = true, includeGameUI = true }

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

-- Pre-allocated pool sizes and physics constants (grouped to stay well under Lua 5.1's 60-upvalue limit).
local CFG = {
  MAX_PARTICLES = 160,
  AMBIENT_MAX = 132,
  BURST_START = 133,
  MAX_DRIPS = 6,
  MAX_BOXES = 20,
  MAX_EXT_BOXES = 16,
  MAX_COLLECT_BTNS = 96,
  BINS = 18,
  MAX_PILE_H = 12.0,
  MAX_EMBER_H = 4.6,
  MELT_RATE = 0.008,      -- very gentle melt while snowing so drifts stay lush
  DIFFUSE_RATE = 4.2,     -- 2-pass neighbor smoothing rate for sleek wind-sculpted drifts
  GRAVITY = 210.0,        -- px/s^2 for dislodged snow puffs
  DISCOVER_INTERVAL = 1.25,
  MIN_ALPHA = 0.08,       -- minimum effective alpha to treat a frame or texture as visible
}

-- Depth-layer snow palettes and parameters: far (1), mid (2), near (3).
local SNOW_LAYER_COLORS = {
  { 0.80, 0.90, 1.00 }, -- far: cool pale frost
  { 0.91, 0.96, 1.00 }, -- mid: fresh winter white
  { 0.98, 0.99, 1.00 }, -- near: bright crisp crystal
}
local SNOW_LAYER_CATCH = { 0.34, 0.54, 0.44 } -- slip-past chance prevents upper-frame rain shadows

-- Rich fiery ADD-blended ember colors and BLEND-mode dark smoky ash colors.
local EMBER_COLORS = {
  { 1.00, 0.90, 0.52 }, -- white-gold core spark
  { 1.00, 0.62, 0.14 }, -- bright molten amber
  { 1.00, 0.38, 0.06 }, -- deep furnace orange
  { 0.96, 0.22, 0.05 }, -- crimson cinder
}
local ASH_COLORS = {
  { 0.44, 0.40, 0.38 },
  { 0.32, 0.30, 0.29 },
  { 0.24, 0.22, 0.22 },
}

-- Static external UI frame candidate lists (built once at load time for zero runtime string allocations).
local EXT_CHAT_NAMES = {
  "FlareChatFrame", "FlareUI_ChatFrame", "FlareUI_ChatPanel", "Flare_ChatFrame",
  "LeftChatPanel", "ElvUI_LeftChatPanel",
  "ChatFrame1Background", "ChatFrame1",
}
local EXT_QUEST_NAMES = {
  "ObjectiveTrackerFrame", "WatchFrame", "QuestWatchFrame",
  "Questie_BaseFrame", "QuestieTrackerBaseFrame", "KalielsTrackerFrame",
  "FlareQuestTracker", "FlareUI_QuestTracker", "Flare_QuestTracker", "MonkeyQuestFrame",
}
local EXT_MINIMAP_NAMES = {
  "MinimapCluster", "FlareMinimap", "FlareUI_Minimap", "Flare_Minimap", "Minimap",
}
local EXT_UNIT_SPECS = {
  { name = "PlayerFrame",         unit = "player" },
  { name = "FlarePlayerFrame",    unit = "player" },
  { name = "FlareUI_PlayerFrame", unit = "player" },
  { name = "Flare_PlayerFrame",   unit = "player" },
  { name = "ElvUF_Player",        unit = "player" },
  { name = "SUFUnitplayer",       unit = "player" },
  { name = "oUF_Player",          unit = "player" },
  { name = "XPerl_Player",        unit = "player" },
  { name = "ZPerl_Player",        unit = "player" },
  { name = "TargetFrame",         unit = "target" },
  { name = "FlareTargetFrame",    unit = "target" },
  { name = "FlareUI_TargetFrame", unit = "target" },
  { name = "Flare_TargetFrame",   unit = "target" },
  { name = "ElvUF_Target",        unit = "target" },
  { name = "SUFUnittarget",       unit = "target" },
  { name = "oUF_Target",          unit = "target" },
  { name = "XPerl_Target",        unit = "target" },
  { name = "ZPerl_Target",        unit = "target" },
  { name = "FocusFrame",          unit = "focus"  },
  { name = "FlareFocusFrame",     unit = "focus"  },
  { name = "FlareUI_FocusFrame",  unit = "focus"  },
  { name = "Flare_FocusFrame",    unit = "focus"  },
  { name = "ElvUF_Focus",         unit = "focus"  },
  { name = "SUFUnitfocus",        unit = "focus"  },
  { name = "oUF_Focus",           unit = "focus"  },
  { name = "PetFrame",            unit = "pet"    },
  { name = "FlarePetFrame",       unit = "pet"    },
  { name = "FlareUI_PetFrame",    unit = "pet"    },
  { name = "Flare_PetFrame",      unit = "pet"    },
  { name = "ElvUF_Pet",           unit = "pet"    },
  { name = "SUFUnitpet",          unit = "pet"    },
  { name = "oUF_Pet",             unit = "pet"    },
}
local EXT_METER_NAMES = {
  "DetailsBaseFrame1", "DetailsBaseFrame2", "Recount_MainWindow", "SkadaBarWindowSkada",
}

-- Pre-built action button specifications for synthesizing row rects strictly from visible occupied buttons.
local ACTION_BTN_SPECS = {}
do
  local groups = {
    { prefix = "ActionButton",              count = 12,  action = true  },
    { prefix = "MultiBarBottomLeftButton",  count = 12,  action = true  },
    { prefix = "MultiBarBottomRightButton", count = 12,  action = true  },
    { prefix = "MultiBarRightButton",       count = 12,  action = true  },
    { prefix = "MultiBarLeftButton",        count = 12,  action = true  },
    { prefix = "BT4Button",                 count = 120, action = true  },
    { prefix = "DominosActionButton",       count = 60,  action = true  },
    { prefix = "ElvUI_Bar1Button",          count = 12,  action = true  },
    { prefix = "ElvUI_Bar2Button",          count = 12,  action = true  },
    { prefix = "ElvUI_Bar3Button",          count = 12,  action = true  },
    { prefix = "ElvUI_Bar4Button",          count = 12,  action = true  },
    { prefix = "ElvUI_Bar5Button",          count = 12,  action = true  },
    { prefix = "ElvUI_Bar6Button",          count = 12,  action = true  },
    { prefix = "FlareActionButton",         count = 48,  action = true  },
    { prefix = "StanceButton",              count = 10,  action = false },
    { prefix = "PetActionButton",           count = 10,  action = false },
    { prefix = "BT4StanceButton",           count = 10,  action = false },
    { prefix = "BT4PetButton",              count = 10,  action = false },
  }
  local idx = 0
  for g = 1, #groups do
    local grp = groups[g]
    for i = 1, grp.count do
      idx = idx + 1
      local bName = grp.prefix .. i
      ACTION_BTN_SPECS[idx] = { name = bName, iconName = bName .. "Icon", checkAction = grp.action }
    end
  end
end

-- Pre-built clustered action bar row IDs (zero string allocations during discovery).
local BAR_ROW_IDS = {}
for i = 1, CFG.MAX_EXT_BOXES do BAR_ROW_IDS[i] = "ext.bar." .. i end

-- Runtime state container (single table to avoid upvalue bloat; zero allocations after load).
local S = {
  overlay = nil,
  built = false,
  activeEffect = "none", -- "snow" | "cinders" | "none"
  ambientCount = 0,
  burstNext = CFG.BURST_START,
  screenW = 1600,
  screenH = 900,
  overlayScale = 1.0,
  simTime = 0,
  boxSpawnCursor = 0,
  dripCooldown = 1.5,
  discoverTimer = 0,
  extCount = 0,
  lastChatFocus = nil,
  lastFocusIsChat = false,
  lastChatText = nil,
  visFrame = nil,
  visDepth = 0,
}

-- Reusable scratch state for action button Y-row clustering and unit deduplication (zero allocations).
local BTN = { l = {}, r = {}, t = {}, w = {}, idx = {}, count = 0 }
local unitFound = { player = false, target = false, focus = false, pet = false }

-- Parallel particle pool arrays (zero table allocations during OnUpdate).
local P = {
  tex = {}, active = {}, kind = {}, layer = {},
  x = {}, y = {}, vx = {}, vy = {},
  size = {}, phase = {}, freq = {}, amp = {},
  rot = {}, rotV = {}, life = {}, maxLife = {}, alpha = {},
  lastBox = {},
}

-- Parallel screen-glass melt & drip droplet arrays (snow mode only, zero OnUpdate allocations).
local D = {
  tex = {}, active = {}, x = {}, y = {}, vy = {},
  age = {}, maxAge = {}, meltDur = {}, baseW = {}, alpha = {},
}

-- Pre-allocated bounding-box cap pool and diffusion scratch buffer.
local capPool = {}
local tmpBins = {}
for k = 1, CFG.BINS do tmpBins[k] = 0 end

-- Pre-allocated discovered external UI box pool.
local extPool = {}
for e = 1, CFG.MAX_EXT_BOXES do
  extPool[e] = { id = nil, left = 0, right = 0, top = 0, isChat = false }
end

-- Clamps v between lo and hi.
local function Clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end

-- Returns true when v looks like a UI frame object (table or userdata).
local function IsFrameObj(v)
  local tv = type(v)
  return tv == "table" or tv == "userdata"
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

-- Returns v when it is a readable non-secret string (including empty string), otherwise nil.
local function SafeAnyStr(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return nil end
  end
  if type(v) == "string" then return v end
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

-- Safely applies blend mode on a texture when supported by the client.
local function SetTexBlend(tex, mode)
  if type(tex.SetBlendMode) == "function" then pcall(tex.SetBlendMode, tex, mode) end
end

-- Safely applies rotation (radians) on a texture when supported by the client.
local function SetTexRot(tex, rad)
  if type(tex.SetRotation) == "function" then pcall(tex.SetRotation, tex, rad) end
end

-- Safely sets an image texture path with vertex tint color.
local function SetTexArt(tex, path, r, g, b, blend)
  if type(tex.SetTexture) == "function" then pcall(tex.SetTexture, tex, path) end
  SetTexBlend(tex, blend or "BLEND")
  if type(tex.SetVertexColor) == "function" then tex:SetVertexColor(r, g, b, 1) end
end

-- Returns true when a frame name belongs to Grand Radar (always excluded from weather).
local function IsRadarName(name)
  if not name then return false end
  local lo = name:lower()
  if lo:find("grandradar", 1, true) or lo:find("radar", 1, true) then return true end
  if name:sub(1, 2) == "GR" and name:sub(3, 3):match("[A-Z_]") then return true end
  return false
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
  if type(w.includeGameUI) ~= "boolean" then w.includeGameUI = DEFAULT_DB.includeGameUI end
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

-- Returns true when auto-discovery of visible game and third-party UI frames is enabled.
function Weather.IncludeGameUI()
  return Weather.EnsureDB().includeGameUI == true
end

-- Enables or disables weather settling on auto-discovered game and third-party UI frames.
function Weather.SetIncludeGameUI(on)
  Weather.EnsureDB().includeGameUI = on and true or false
  if not Weather.EnsureDB().includeGameUI then S.extCount = 0 end
  S.discoverTimer = CFG.DISCOVER_INTERVAL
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
  return S.activeEffect
end

-- Returns true when weather would run but is currently paused because of combat.
function Weather.IsCombatPaused()
  local db = Weather.EnsureDB()
  if db.mode == "off" or not db.pauseCombat or not InCombat() then return false end
  if db.mode == "snow" or db.mode == "cinders" then return true end
  return Weather.DetectZone() ~= "none"
end

-- Refreshes cached overlay dimensions and effective scale safely without allocating.
local function UpdateOverlayMetrics()
  local ui = UIParent
  if IsFrameObj(ui) then
    if type(ui.GetWidth) == "function" then
      local okW, w = pcall(ui.GetWidth, ui)
      w = okW and SafeNum(w) or nil
      if w and w > 0 then S.screenW = w end
    end
    if type(ui.GetHeight) == "function" then
      local okH, h = pcall(ui.GetHeight, ui)
      h = okH and SafeNum(h) or nil
      if h and h > 0 then S.screenH = h end
    end
  end
  local ov = S.overlay
  if IsFrameObj(ov) and type(ov.GetEffectiveScale) == "function" then
    local okS, s = pcall(ov.GetEffectiveScale, ov)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then
      S.overlayScale = s
      return
    end
  end
  if IsFrameObj(ui) and type(ui.GetEffectiveScale) == "function" then
    local okS, s = pcall(ui.GetEffectiveScale, ui)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then S.overlayScale = s end
  end
end

-- Returns effective alpha (0..1) of a frame or region, falling back to walking parent GetAlpha() when unavailable.
local function EffectiveAlpha(f)
  if type(f.GetEffectiveAlpha) == "function" then
    local okA, a = pcall(f.GetEffectiveAlpha, f)
    a = okA and SafeNum(a) or nil
    if a ~= nil then return a end
  end
  local prod = 1.0
  local cur = f
  for _ = 1, 8 do
    if not IsFrameObj(cur) then break end
    if type(cur.GetAlpha) == "function" then
      local okA, a = pcall(cur.GetAlpha, cur)
      a = okA and SafeNum(a) or nil
      if a ~= nil then
        prod = prod * a
        if prod <= CFG.MIN_ALPHA then return prod end
      end
    end
    if type(cur.GetParent) ~= "function" then break end
    local okP, p = pcall(cur.GetParent, cur)
    if not okP or not IsFrameObj(p) or p == cur or p == UIParent or p == WorldFrame then break end
    cur = p
  end
  return prod
end

-- Safely checks whether a frame or region is visible and above the minimum effective alpha threshold.
local function IsVisiblyShown(f)
  if not IsFrameObj(f) then return false end
  local okV, vis
  if type(f.IsVisible) == "function" then
    okV, vis = pcall(f.IsVisible, f)
  elseif type(f.IsShown) == "function" then
    okV, vis = pcall(f.IsShown, f)
  end
  if not (okV and vis) then return false end
  return EffectiveAlpha(f) > CFG.MIN_ALPHA
end

-- Safely extracts a frame's left, right, top coordinates converted into overlay coordinate space.
local function ReadFrameBounds(f, insetX, topOffset, maxSpanFrac)
  if not IsVisiblyShown(f) then return nil end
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

  local ovScale = S.overlayScale
  local fScale = ovScale
  if type(f.GetEffectiveScale) == "function" then
    local okS, s = pcall(f.GetEffectiveScale, f)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then fScale = s end
  end
  local ratio = fScale / ovScale
  local bl = l * ratio + (insetX or 0)
  local br = r * ratio - (insetX or 0)
  local bt = t * ratio + (topOffset or 0)
  local span = br - bl
  if span < 14 or bt < 10 or bt > S.screenH + 4 then return nil end
  if maxSpanFrac and span > S.screenW * maxSpanFrac then return nil end
  if br < 0 or bl > S.screenW then return nil end
  return bl, br, bt
end

-- Resets a single snow/ember cap slot and hides all of its mound textures (zero allocations).
local function ClearCap(cap)
  local bins, tex = cap.bins, cap.tex
  for k = 1, CFG.BINS do
    bins[k] = 0
    SetTexShown(tex[k], false)
  end
  cap.boxId = nil
  cap.visible = false
  cap.seen = false
  cap.isChat = false
  cap.total = 0
end

-- Clears all cap slots and hides all mound textures (zero allocations).
local function ClearAllCaps()
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap then ClearCap(cap) end
  end
end

-- Hides and clears all screen-glass melt & drip droplets (zero allocations).
local function ClearAllDrips()
  for d = 1, CFG.MAX_DRIPS do
    D.active[d] = false
    if D.tex[d] then SetTexShown(D.tex[d], false) end
  end
end

-- Picks an X coordinate for a newly spawned top-edge snowflake (gently biased toward visible boxes so narrow UI fills evenly).
local function PickSnowSpawnX()
  local screenW = S.screenW
  if random() < 0.56 then
    for _ = 1, CFG.MAX_BOXES do
      S.boxSpawnCursor = S.boxSpawnCursor + 1
      if S.boxSpawnCursor > CFG.MAX_BOXES then S.boxSpawnCursor = 1 end
      local cap = capPool[S.boxSpawnCursor]
      if cap and cap.visible then
        local span = cap.right - cap.left
        local x = cap.left - 18 + random() * (span + 36)
        if x < 0 then x = x + screenW elseif x > screenW then x = x - screenW end
        return x
      end
    end
  end
  return random() * screenW
end

-- Initializes one ambient snowflake slot across 3 depth layers (far/mid/near) with crystalline texture.
local function SpawnSnowflake(i, initial)
  local r = random()
  local layer, sz, vy, alpha, amp
  if r < 0.34 then
    layer = 1
    sz = 4.5 + random() * 2.3
    vy = -(22 + random() * 14)
    alpha = 0.40 + random() * 0.22
    amp = 8 + random() * 10
  elseif r < 0.75 then
    layer = 2
    sz = 7.5 + random() * 3.0
    vy = -(36 + random() * 18)
    alpha = 0.64 + random() * 0.22
    amp = 12 + random() * 14
  else
    layer = 3
    sz = 11.2 + random() * 4.2
    vy = -(50 + random() * 20)
    alpha = 0.80 + random() * 0.18
    amp = 16 + random() * 18
  end

  local col = SNOW_LAYER_COLORS[layer]
  local x = initial and (random() * S.screenW) or PickSnowSpawnX()
  local y = initial and (random() * S.screenH) or (S.screenH + random() * 28)
  local rot = random() * 6.28318
  P.active[i] = true
  P.kind[i] = 0
  P.layer[i] = layer
  P.x[i] = x
  P.y[i] = y
  P.vx[i] = -5 + random() * 10
  P.vy[i] = vy
  P.size[i] = sz
  P.phase[i] = random() * 6.28318
  P.freq[i] = 0.8 + random() * 1.5
  P.amp[i] = amp
  P.rot[i] = rot
  P.rotV[i] = (-1.1 + random() * 2.2) * (layer == 1 and 0.4 or 1.0)
  P.alpha[i] = alpha
  P.lastBox[i] = 0

  local tex = P.tex[i]
  SetTexArt(tex, TEX_FLAKE, col[1], col[2], col[3], "BLEND")
  tex:SetSize(sz, sz)
  tex:SetAlpha(alpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Initializes one ambient glowing ember (ADD blend) or dark smoky ash fleck (BLEND) rising upward.
local function SpawnCinder(i, initial)
  local isAsh = random() < 0.34
  local tier = random()
  local layer = tier < 0.35 and 1 or (tier < 0.78 and 2 or 3)
  local sz, vy, alpha, col
  if isAsh then
    sz = (layer == 1 and 4.5 or (layer == 2 and 7.0 or 9.5)) + random() * 2.5
    vy = 16 + random() * 24
    alpha = 0.42 + random() * 0.28
    col = ASH_COLORS[random(1, #ASH_COLORS)]
  else
    sz = (layer == 1 and 5.5 or (layer == 2 and 9.0 or 13.5)) + random() * 4.0
    vy = (layer == 1 and 24 or (layer == 2 and 38 or 54)) + random() * 26
    alpha = 0.72 + random() * 0.28
    col = EMBER_COLORS[random(1, #EMBER_COLORS)]
  end

  local x = initial and (random() * S.screenW) or (random() * S.screenW - S.screenW * 0.12)
  local y = initial and (random() * S.screenH) or (-random() * 34)
  local rot = random() * 6.28318
  P.active[i] = true
  P.kind[i] = isAsh and 2 or 0
  P.layer[i] = layer
  P.x[i] = x
  P.y[i] = y
  P.vx[i] = 10 + random() * 24
  P.vy[i] = vy
  P.size[i] = sz
  P.phase[i] = random() * 6.28318
  P.freq[i] = 1.6 + random() * 3.0
  P.amp[i] = 14 + random() * 24
  P.rot[i] = rot
  P.rotV[i] = isAsh and (-1.8 + random() * 3.6) or 0
  P.alpha[i] = alpha
  P.lastBox[i] = 0

  local tex = P.tex[i]
  if isAsh then
    SetTexArt(tex, TEX_FLAKE, col[1], col[2], col[3], "BLEND")
  else
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
  end
  tex:SetSize(sz, sz)
  tex:SetAlpha(alpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Launches one dislodged snow puff or rising ember spark from a shaken frame using the burst pool (zero allocations).
local function LaunchBurst(x, y, strength, isEmber)
  local i = S.burstNext
  S.burstNext = S.burstNext + 1
  if S.burstNext > CFG.MAX_PARTICLES then S.burstNext = CFG.BURST_START end
  local sz = isEmber and (7.5 + random() * 6.0) or (7.0 + random() * 6.5)
  local rot = random() * 6.28318
  local life = isEmber and (0.55 + random() * 0.45) or (0.50 + random() * 0.48)
  P.active[i] = true
  P.kind[i] = 1
  P.layer[i] = isEmber and 2 or 3
  P.x[i] = x
  P.y[i] = y
  P.vx[i] = (-75 + random() * 150) * strength
  P.vy[i] = isEmber and ((48 + random() * 88) * strength) or ((24 + random() * 58) * strength)
  P.size[i] = sz
  P.rot[i] = rot
  P.rotV[i] = -3.0 + random() * 6.0
  P.life[i] = life
  P.maxLife[i] = life
  P.alpha[i] = 0.94

  local tex = P.tex[i]
  if isEmber then
    local col = EMBER_COLORS[random(1, #EMBER_COLORS)]
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
  else
    SetTexArt(tex, TEX_FLAKE, 0.96, 0.99, 1.00, "BLEND")
  end
  tex:SetSize(sz, sz)
  tex:SetAlpha(0.94)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Spawns one subtle translucent melt & drip droplet on the screen glass in snow mode (zero allocations).
local function TrySpawnDrip(x, y)
  for d = 1, CFG.MAX_DRIPS do
    if not D.active[d] then
      local w = 5.5 + random() * 2.5
      local a = 0.28 + random() * 0.16
      D.active[d] = true
      D.x[d] = x
      D.y[d] = y
      D.vy[d] = 0
      D.age[d] = 0
      D.meltDur[d] = 0.45 + random() * 0.40
      D.maxAge[d] = 2.4 + random() * 1.8
      D.baseW[d] = w
      D.alpha[d] = a
      local tex = D.tex[d]
      SetTexArt(tex, TEX_EMBER, 0.85, 0.94, 1.00, "BLEND")
      tex:SetSize(w, w)
      tex:SetAlpha(a * 0.5)
      tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - w * 0.5, y - w * 0.5)
      SetTexShown(tex, true)
      return true
    end
  end
  return false
end

-- Updates a cap slot's smooth continuous snow-drift ribbon textures and cached total height (zero allocations).
local function RenderCap(cap)
  local span = cap.right - cap.left
  if span <= 0 then return end
  local binsN = CFG.BINS
  local bins, tex = cap.bins, cap.tex
  local isCinder = (S.activeEffect == "cinders")
  local overhang = isCinder and 1.4 or 2.0
  local top = cap.top - overhang
  local total = 0
  for k = 1, binsN do total = total + bins[k] end
  cap.total = total

  -- Adapt active segment count to box width so narrow frames get a sleek cap instead of cramped overlap.
  local segs
  if span <= 48 then
    segs = 1
  elseif span <= 80 then
    segs = 3
  else
    segs = floor(span / 22 + 0.5)
    if segs < 4 then segs = 4 elseif segs > binsN then segs = binsN end
  end

  local glowPulse = isCinder and (0.78 + 0.22 * sin(S.simTime * 3.1 + cap.seed)) or 1.0
  local ov = S.overlay
  local segW = segs == 1 and span or min(span, (span / segs) * 2.35)
  local travel = span - segW

  for s = 1, segs do
    local h
    if segs == 1 then
      h = total / binsN
    else
      local u = (s - 0.5) / segs
      local pos = 1 + u * (binsN - 1)
      local i0 = floor(pos)
      local i1 = i0 < binsN and (i0 + 1) or binsN
      local frac = pos - i0
      h = bins[i0] * (1 - frac) + bins[i1] * frac
    end
    local t = tex[s]
    if h >= 0.30 then
      local drawH = isCinder and (h * 1.15 + 2.0) or (h * 1.05 + 2.2)
      local x = segs == 1 and cap.left or (cap.left + travel * ((s - 1) / (segs - 1)))
      t:SetSize(segW, drawH)
      t:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", x, top)
      if isCinder then
        local a = Clamp(h / CFG.MAX_EMBER_H, 0.15, 1.0) * 0.34 * glowPulse
        t:SetAlpha(a)
      else
        local a = h < 2.0 and (0.42 + 0.54 * (h / 2.0)) or 0.96
        t:SetAlpha(a)
      end
      SetTexShown(t, true)
    else
      SetTexShown(t, false)
    end
  end
  for s = segs + 1, binsN do
    SetTexShown(tex[s], false)
  end
end

-- Configures mound art style on every cap slot for snow vs cinders mode.
local function ConfigureCapArt(isCinder)
  for c = 1, CFG.MAX_BOXES do
    local tex = capPool[c].tex
    for k = 1, CFG.BINS do
      if isCinder then
        SetTexArt(tex[k], TEX_MOUND, 1.00, 0.40, 0.08, "ADD")
      else
        SetTexArt(tex[k], TEX_MOUND, 1.00, 1.00, 1.00, "BLEND")
      end
    end
  end
end

-- Returns true if rect (bl, br, bt) closely overlaps an existing rect in registered caps or extPool.
local function IsDuplicateRect(bl, br, bt, checkCaps)
  local span = br - bl
  if checkCaps then
    for c = 1, CFG.MAX_BOXES do
      local cap = capPool[c]
      if cap.seen and abs(cap.top - bt) <= 14 then
        local ov = min(cap.right, br) - max(cap.left, bl)
        local minW = min(cap.right - cap.left, span)
        if minW > 0 and ov / minW > 0.50 then return true end
      end
    end
  end
  for e = 1, S.extCount do
    local ex = extPool[e]
    if abs(ex.top - bt) <= 14 then
      local ov = min(ex.right, br) - max(ex.left, bl)
      local minW = min(ex.right - ex.left, span)
      if minW > 0 and ov / minW > 0.50 then return true end
    end
  end
  return false
end

-- Records one discovered external rect into extPool when space permits and it is not a duplicate.
local function AddExternalRect(id, bl, br, bt, isChat)
  if S.extCount >= CFG.MAX_EXT_BOXES then return false end
  if IsDuplicateRect(bl, br, bt, true) then return false end
  S.extCount = S.extCount + 1
  local slot = extPool[S.extCount]
  slot.id = id
  slot.left = bl
  slot.right = br
  slot.top = bt
  slot.isChat = isChat and true or false
  return true
end

-- Returns true when a texture asset value represents a real painted texture or non-transparent color.
local function HasPaintedAsset(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return false end
  end
  local tv = type(v)
  if tv == "number" then return v > 0 end
  if tv == "string" then return v ~= "" and v ~= "Color-00000000" end
  return false
end

-- Returns true when region tex is a visible, non-zero-size painted Texture with effective alpha > MIN_ALPHA.
local function IsPaintedTexture(tex)
  if not IsVisiblyShown(tex) then return false end
  if type(tex.GetObjectType) == "function" then
    local okT, otype = pcall(tex.GetObjectType, tex)
    if not (okT and SafeStr(otype) == "Texture") then return false end
  end
  if type(tex.GetWidth) == "function" and type(tex.GetHeight) == "function" then
    local okW, w = pcall(tex.GetWidth, tex)
    local okH, h = pcall(tex.GetHeight, tex)
    w = okW and SafeNum(w) or nil
    h = okH and SafeNum(h) or nil
    if not (w and h and w >= 2 and h >= 2) then return false end
  end
  if type(tex.GetVertexColor) == "function" then
    local okV, _, _, _, va = pcall(tex.GetVertexColor, tex)
    va = okV and SafeNum(va) or nil
    if va ~= nil and va <= CFG.MIN_ALPHA then return false end
  end
  local hasArt = false
  if type(tex.GetTexture) == "function" then
    local okT, asset = pcall(tex.GetTexture, tex)
    if okT and HasPaintedAsset(asset) then hasArt = true end
  end
  if not hasArt and type(tex.GetAtlas) == "function" then
    local okA, atlas = pcall(tex.GetAtlas, tex)
    if okA and SafeStr(atlas) ~= nil then hasArt = true end
  end
  return hasArt
end

-- Forward declaration for mutually recursive child visual inspection.
local HasVisiblePaintedVisual

-- Checks vararg regions returned by frame:GetRegions() without allocating a table.
local function HasPaintedRegionVararg(...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    if IsPaintedTexture(select(i, ...)) then return true end
  end
  return false
end

-- Checks vararg child frames returned by frame:GetChildren() up to depth 2 without allocating a table.
local function HasPaintedChildVararg(depth, ...)
  local n = select("#", ...)
  if n > 24 then n = 24 end
  for i = 1, n do
    local child = select(i, ...)
    if IsVisiblyShown(child) and HasVisiblePaintedVisual(child, depth) then
      return true
    end
  end
  return false
end

-- Non-allocating pcall helpers using S.visFrame and S.visDepth.
local function PollFrameRegions()
  return HasPaintedRegionVararg(S.visFrame:GetRegions())
end
local function PollFrameChildren()
  return HasPaintedChildVararg(S.visDepth, S.visFrame:GetChildren())
end

-- Read-only visual check: confirms an external UI frame has at least one visible painted texture, StatusBar, or Minimap.
HasVisiblePaintedVisual = function(frame, depth)
  if not IsVisiblyShown(frame) then return false end
  if type(frame.GetObjectType) == "function" then
    local okO, otype = pcall(frame.GetObjectType, frame)
    otype = okO and SafeStr(otype) or nil
    if otype == "Minimap" then return true end
    if otype == "StatusBar" and type(frame.GetStatusBarTexture) == "function" then
      local okB, sbTex = pcall(frame.GetStatusBarTexture, frame)
      if okB and IsPaintedTexture(sbTex) then return true end
    end
  end
  local prevF, prevD = S.visFrame, S.visDepth
  if type(frame.GetRegions) == "function" then
    S.visFrame = frame
    local okR, found = pcall(PollFrameRegions)
    S.visFrame = prevF
    if okR and found then return true end
  end
  local d = depth or 0
  if d < 2 and type(frame.GetChildren) == "function" then
    S.visFrame = frame
    S.visDepth = d + 1
    local okC, found = pcall(PollFrameChildren)
    S.visFrame, S.visDepth = prevF, prevD
    if okC and found then return true end
  end
  return false
end

-- Safely checks whether a unit token ("player", "target", "focus", "pet") currently exists.
local function SafeUnitExists(unit)
  if unit == "player" then return true end
  if type(UnitExists) ~= "function" then return false end
  local ok, exists = pcall(UnitExists, unit)
  if not ok then return false end
  if type(issecretvalue) == "function" then
    local okS, sec = pcall(issecretvalue, exists)
    if okS and sec then return false end
  end
  return exists == true or exists == 1
end

-- Tries to add a visually verified global named frame (read-only) to extPool.
local function TryExternalGlobal(name, idPrefix, isChat)
  if S.extCount >= CFG.MAX_EXT_BOXES or IsRadarName(name) then return false end
  local f = _G[name]
  if not IsFrameObj(f) then return false end
  local bl, br, bt = ReadFrameBounds(f, 2, 0, 0.72)
  if not bl then return false end
  if not HasVisiblePaintedVisual(f, 0) then return false end
  return AddExternalRect(idPrefix or name, bl, br, bt, isChat)
end

-- Returns true when an action/stance/pet button is visibly occupied (via HasAction or visible painted icon texture).
local function IsOccupiedActionButton(btn, iconName, checkAction)
  if type(btn.GetWidth) == "function" and type(btn.GetHeight) == "function" then
    local okW, w = pcall(btn.GetWidth, btn)
    local okH, h = pcall(btn.GetHeight, btn)
    w = okW and SafeNum(w) or nil
    h = okH and SafeNum(h) or nil
    if w and (w < 14 or w > 120) then return false end
    if h and (h < 14 or h > 120) then return false end
  end
  if checkAction and type(HasAction) == "function" then
    local slot = SafeNum(btn.action)
    if slot == nil and type(btn.GetAttribute) == "function" then
      local okA, attr = pcall(btn.GetAttribute, btn, "action")
      slot = okA and SafeNum(attr) or nil
    end
    if slot ~= nil then
      local okH, has = pcall(HasAction, slot)
      if okH then
        if type(issecretvalue) == "function" then
          local okS, sec = pcall(issecretvalue, has)
          if okS and sec then return false end
        end
        return has == true or has == 1
      end
    end
  end
  local ico = btn.icon or btn.Icon or (iconName and _G[iconName])
  return IsPaintedTexture(ico)
end

-- Synthesizes clean horizontal action bar row rects strictly from visible occupied action buttons (zero allocations).
local function DiscoverActionBars()
  local n = 0
  local bL, bR, bT, bW, bIdx = BTN.l, BTN.r, BTN.t, BTN.w, BTN.idx
  for i = 1, #ACTION_BTN_SPECS do
    if n >= CFG.MAX_COLLECT_BTNS then break end
    local spec = ACTION_BTN_SPECS[i]
    local btn = _G[spec.name]
    if IsFrameObj(btn) then
      local bl, br, bt = ReadFrameBounds(btn, 0, 0, 0.25)
      if bl and IsOccupiedActionButton(btn, spec.iconName, spec.checkAction) then
        local dup = false
        for j = 1, n do
          if abs(bL[j] - bl) <= 4 and abs(bT[j] - bt) <= 4 then
            dup = true
            break
          end
        end
        if not dup then
          n = n + 1
          bL[n] = bl
          bR[n] = br
          bT[n] = bt
          bW[n] = br - bl
          bIdx[n] = n
        end
      end
    end
  end
  BTN.count = n
  if n < 2 then return end

  -- Insertion-sort indices by top Y descending.
  for i = 2, n do
    local key = bIdx[i]
    local keyT = bT[key]
    local j = i - 1
    while j >= 1 and bT[bIdx[j]] < keyT do
      bIdx[j + 1] = bIdx[j]
      j = j - 1
    end
    bIdx[j + 1] = key
  end

  -- Split into same-Y rows (<= 10 px), sort each row left-to-right, and cluster contiguous buttons.
  local rowNum = 0
  local pos = 1
  while pos <= n and S.extCount < CFG.MAX_EXT_BOXES do
    local bandEnd = pos
    local bandT = bT[bIdx[pos]]
    while bandEnd < n and abs(bT[bIdx[bandEnd + 1]] - bandT) <= 10 do
      bandEnd = bandEnd + 1
    end

    if bandEnd > pos then
      for i = pos + 1, bandEnd do
        local key = bIdx[i]
        local keyL = bL[key]
        local j = i - 1
        while j >= pos and bL[bIdx[j]] > keyL do
          bIdx[j + 1] = bIdx[j]
          j = j - 1
        end
        bIdx[j + 1] = key
      end

      local first = bIdx[pos]
      local runL, runR, runT = bL[first], bR[first], bT[first]
      local runW, runCount = bW[first], 1

      for i = pos + 1, bandEnd do
        local k = bIdx[i]
        local avgW = runW / runCount
        local maxGap = max(18, avgW * 0.75)
        if bL[k] - runR <= maxGap then
          if bR[k] > runR then runR = bR[k] end
          if bT[k] > runT then runT = bT[k] end
          runW = runW + bW[k]
          runCount = runCount + 1
        else
          if runCount >= 2 and (runR - runL) >= 44 and rowNum < CFG.MAX_EXT_BOXES then
            rowNum = rowNum + 1
            AddExternalRect(BAR_ROW_IDS[rowNum], runL, runR, runT, false)
          end
          runL, runR, runT = bL[k], bR[k], bT[k]
          runW, runCount = bW[k], 1
        end
      end

      if runCount >= 2 and (runR - runL) >= 44 and rowNum < CFG.MAX_EXT_BOXES then
        rowNum = rowNum + 1
        AddExternalRect(BAR_ROW_IDS[rowNum], runL, runR, runT, false)
      end
    end

    pos = bandEnd + 1
  end
end

-- Periodically discovers visually verified game and third-party UI frames (read-only, zero taint, zero allocations).
local function DiscoverExternalBoxes()
  S.extCount = 0
  if not Weather.IncludeGameUI() then return end

  -- 1. Chat window (Flare UI / custom wrapper / Blizzard ChatFrame1). Only one visually verified top edge is kept.
  local gotChat = false
  for i = 1, #EXT_CHAT_NAMES do
    if TryExternalGlobal(EXT_CHAT_NAMES[i], "ext.chat", true) then
      gotChat = true
      break
    end
  end
  if not gotChat and IsFrameObj(_G.ChatFrame1) and type(_G.ChatFrame1.GetParent) == "function" then
    local okP, parent = pcall(_G.ChatFrame1.GetParent, _G.ChatFrame1)
    if okP and IsFrameObj(parent) and parent ~= UIParent and parent ~= WorldFrame then
      local okN, pName
      if type(parent.GetName) == "function" then okN, pName = pcall(parent.GetName, parent) end
      pName = okN and SafeStr(pName) or nil
      if not IsRadarName(pName) then
        local bl, br, bt = ReadFrameBounds(parent, 2, 0, 0.65)
        if bl and HasVisiblePaintedVisual(parent, 0) then
          AddExternalRect("ext.chat", bl, br, bt, true)
        end
      end
    end
  end

  -- 2. Action bars: strictly synthesized from visible occupied action buttons clustered by contiguous Y rows.
  DiscoverActionBars()

  -- 3. Quest tracker, minimap, existing unit frames (Player/Target/Focus/Pet), and damage meters.
  for i = 1, #EXT_QUEST_NAMES do
    if TryExternalGlobal(EXT_QUEST_NAMES[i], "ext.quest", false) then break end
  end
  for i = 1, #EXT_MINIMAP_NAMES do
    if TryExternalGlobal(EXT_MINIMAP_NAMES[i], "ext.minimap", false) then break end
  end
  unitFound.player, unitFound.target, unitFound.focus, unitFound.pet = false, false, false, false
  for i = 1, #EXT_UNIT_SPECS do
    local sp = EXT_UNIT_SPECS[i]
    if not unitFound[sp.unit] and SafeUnitExists(sp.unit) then
      if TryExternalGlobal(sp.name, nil, false) then
        unitFound[sp.unit] = true
      end
    end
  end
  for i = 1, #EXT_METER_NAMES do TryExternalGlobal(EXT_METER_NAMES[i], nil, false) end
end

-- Assigns or updates one active cap slot in capPool (zero allocations).
local function UpsertCap(boxId, bl, br, bt, isChat)
  local slot
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId then
      slot = cap
      break
    elseif not slot and cap.boxId == nil then
      slot = cap
    end
  end
  if slot then
    slot.boxId = boxId
    slot.left = bl
    slot.right = br
    slot.top = bt
    slot.isChat = isChat and true or false
    slot.visible = true
    slot.seen = true
  end
end

-- Synchronizes active cap slots against registered Grand boxes and discovered external UI frames (zero allocations).
local function SyncCaps(runDiscovery)
  for c = 1, CFG.MAX_BOXES do
    capPool[c].seen = false
  end

  local boxes = Kit.ListWeatherBoxes()
  for b = 1, #boxes do
    local box = boxes[b]
    if not IsRadarName(box.id) then
      local bl, br, bt = ReadFrameBounds(box.frame, box.insetX, box.topOffset, nil)
      if bl then UpsertCap(box.id, bl, br, bt, false) end
    end
  end

  if Weather.IncludeGameUI() then
    if runDiscovery then DiscoverExternalBoxes() end
    for e = 1, S.extCount do
      local ex = extPool[e]
      if ex.id then UpsertCap(ex.id, ex.left, ex.right, ex.top, ex.isChat) end
    end
  end

  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId ~= nil and not cap.seen then
      ClearCap(cap)
    end
  end
end

-- Shake impulse listener: dislodges accumulated snow (or scatters embers) off the named box with burst particles.
local function OnShake(id, strength)
  if (S.activeEffect ~= "snow" and S.activeEffect ~= "cinders") or not S.built then return end
  local target
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == id and cap.visible then
      target = cap
      break
    end
  end
  if not target then return end
  local isCinder = (S.activeEffect == "cinders")
  if not isCinder and target.total <= 0.1 then return end

  local s = Clamp(SafeNum(strength) or 1.0, 0.15, 2.0)
  local dropFrac = Clamp(0.42 * s, 0.25, 0.72)
  local bins = target.bins
  local binsN = CFG.BINS
  local span = target.right - target.left
  local binW = span / binsN
  local chunks = floor(Clamp(5 + s * 6, 5, 16) + 0.5)
  local launched = 0

  for k = 1, binsN do
    local oldH = bins[k]
    if oldH > 0 or (isCinder and launched < chunks and (k % 2 == 1)) then
      if launched < chunks and (isCinder or oldH >= 0.35) then
        local cx = target.left + (k - 0.5) * binW
        LaunchBurst(cx, target.top + oldH * 0.45, s, isCinder)
        launched = launched + 1
      end
      if oldH > 0 then
        local nh = oldH * (1 - dropFrac)
        if nh < 0.30 then nh = 0 end
        bins[k] = nh
      end
    end
  end
  RenderCap(target)
end

-- Returns true if the focused widget is a chat EditBox (read-only, zero hooks, cached per focus reference).
local function IsChatEditBox(focus)
  if not IsFrameObj(focus) then return false end
  if focus == _G.ChatFrame1EditBox then return true end
  if IsFrameObj(_G.DEFAULT_CHAT_FRAME) and focus == _G.DEFAULT_CHAT_FRAME.editBox then return true end
  if type(focus.GetName) == "function" then
    local okN, name = pcall(focus.GetName, focus)
    name = okN and SafeStr(name) or nil
    if name then
      local lo = name:lower()
      if lo:find("chat", 1, true) and lo:find("edit", 1, true) then return true end
    end
  end
  return false
end

-- Read-only chat typing detector: shakes snow/embers off discovered chat boxes whenever the player types in chat.
local function PollChatTyping()
  if type(GetCurrentKeyBoardFocus) ~= "function" then return end
  local okF, focus = pcall(GetCurrentKeyBoardFocus)
  if not okF or not IsFrameObj(focus) then
    S.lastChatFocus = nil
    S.lastFocusIsChat = false
    S.lastChatText = nil
    return
  end
  if focus ~= S.lastChatFocus then
    S.lastChatFocus = focus
    S.lastFocusIsChat = IsChatEditBox(focus)
    if S.lastFocusIsChat and type(focus.GetText) == "function" then
      local okT, txt = pcall(focus.GetText, focus)
      S.lastChatText = okT and SafeAnyStr(txt) or ""
    else
      S.lastChatText = nil
    end
    return
  end
  if not S.lastFocusIsChat or type(focus.GetText) ~= "function" then return end
  local okT, txt = pcall(focus.GetText, focus)
  txt = okT and SafeAnyStr(txt) or nil
  if txt ~= nil and txt ~= S.lastChatText then
    S.lastChatText = txt
    for c = 1, CFG.MAX_BOXES do
      local cap = capPool[c]
      if cap.visible and cap.isChat and cap.boxId then
        OnShake(cap.boxId, 0.95)
      end
    end
  end
end

-- Advances screen-glass melt & drip droplets during snow mode (zero allocations).
local function StepDrips(dt)
  local ov = S.overlay
  local dActive, dTex, dX, dY, dVY = D.active, D.tex, D.x, D.y, D.vy
  local dAge, dMaxAge, dMeltDur, dBaseW, dAlpha = D.age, D.maxAge, D.meltDur, D.baseW, D.alpha
  for d = 1, CFG.MAX_DRIPS do
    if dActive[d] then
      local age = dAge[d] + dt
      if age >= dMaxAge[d] or dY[d] < -20 then
        dActive[d] = false
        SetTexShown(dTex[d], false)
      else
        dAge[d] = age
        local meltT = dMeltDur[d]
        local tex = dTex[d]
        local w = dBaseW[d]
        local h = w
        local a = dAlpha[d]
        if age < meltT then
          local f = age / meltT
          w = dBaseW[d] * (1.0 - 0.12 * f)
          h = dBaseW[d] * (1.0 + 0.35 * f)
          a = dAlpha[d] * (0.55 + 0.45 * f)
        else
          local slideAge = age - meltT
          local vy = min(44.0, dVY[d] + 19.0 * dt)
          dVY[d] = vy
          dY[d] = dY[d] - vy * dt
          w = dBaseW[d] * 0.84
          h = dBaseW[d] * (1.35 + min(0.75, slideAge * 0.32))
          local remain = (dMaxAge[d] - age) / (dMaxAge[d] - meltT)
          if remain < 0.38 then a = dAlpha[d] * (remain / 0.38) end
        end
        tex:SetSize(w, h)
        tex:SetAlpha(a)
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", dX[d] - w * 0.5, dY[d] - h * 0.5)
      end
    end
  end
end

-- Advances snow mode particles, landings with depth slip-past, bursts, and snowbank smoothing (zero allocations).
local function StepSnow(dt, inten, windX)
  local ov, screenW, screenH = S.overlay, S.screenW, S.screenH
  local binsN, maxBoxes, maxPileH = CFG.BINS, CFG.MAX_BOXES, CFG.MAX_PILE_H
  local pActive, pTex, pLayer = P.active, P.tex, P.layer
  local pX, pY, pVX, pVY = P.x, P.y, P.vx, P.vy
  local pSize, pPhase, pFreq, pAmp = P.size, P.phase, P.freq, P.amp
  local pRot, pRotV, pAlpha, pLastBox = P.rot, P.rotV, P.alpha, P.lastBox

  S.dripCooldown = S.dripCooldown - dt * inten
  for i = 1, S.ambientCount do
    if pActive[i] then
      local ph = pPhase[i] + pFreq[i] * dt
      pPhase[i] = ph
      local oldY = pY[i]
      local layer = pLayer[i]
      local windMul = layer == 1 and 0.45 or (layer == 2 and 0.85 or 1.25)
      local nx = pX[i] + (pVX[i] + windX * windMul + sin(ph) * pAmp[i]) * dt
      local ny = oldY + pVY[i] * dt
      if nx < 0 then nx = nx + screenW elseif nx > screenW then nx = nx - screenW end

      if layer == 3 and S.dripCooldown <= 0 and ny > screenH * 0.22 and ny < screenH * 0.88 then
        if TrySpawnDrip(nx, ny) then
          S.dripCooldown = 2.6 + random() * 2.4
        else
          S.dripCooldown = 1.2
        end
      end

      local landed = false
      for c = 1, maxBoxes do
        local cap = capPool[c]
        if cap.visible and pLastBox[i] ~= c and nx >= cap.left and nx <= cap.right then
          local span = cap.right - cap.left
          local bin = floor((nx - cap.left) / span * binsN) + 1
          if bin < 1 then bin = 1 elseif bin > binsN then bin = binsN end
          local bins = cap.bins
          local surfaceY = cap.top + bins[bin]
          if oldY >= cap.top - 3 and ny <= surfaceY then
            pLastBox[i] = c
            local catchProb = SNOW_LAYER_CATCH[layer] or 0.45
            if bins[bin] > maxPileH * 0.75 then catchProb = catchProb * 0.28 end
            if random() < catchProb then
              local add = (layer == 3 and 1.9 or (layer == 2 and 1.5 or 1.1))
              bins[bin] = min(maxPileH, bins[bin] + add)
              if bin > 1 then bins[bin - 1] = min(maxPileH, bins[bin - 1] + add * 0.72) end
              if bin < binsN then bins[bin + 1] = min(maxPileH, bins[bin + 1] + add * 0.72) end
              if bin > 2 then bins[bin - 2] = min(maxPileH, bins[bin - 2] + add * 0.42) end
              if bin < binsN - 1 then bins[bin + 2] = min(maxPileH, bins[bin + 2] + add * 0.42) end
              if bin > 3 then bins[bin - 3] = min(maxPileH, bins[bin - 3] + add * 0.18) end
              if bin < binsN - 2 then bins[bin + 3] = min(maxPileH, bins[bin + 3] + add * 0.18) end
              landed = true
              break
            end
          end
        end
      end

      if landed or ny < -16 then
        SpawnSnowflake(i, false)
      else
        pX[i] = nx
        pY[i] = ny
        local rot = pRot[i] + pRotV[i] * dt
        pRot[i] = rot
        local tex = pTex[i]
        local half = pSize[i] * 0.5
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
        SetTexRot(tex, rot)
        if layer == 3 then
          tex:SetAlpha(pAlpha[i] * (0.86 + 0.14 * sin(ph * 2.2)))
        end
      end
    end
  end

  StepDrips(dt)

  local pLife, pMaxLife = P.life, P.maxLife
  for i = CFG.BURST_START, CFG.MAX_PARTICLES do
    if pActive[i] then
      local life = pLife[i] - dt
      local vy = pVY[i] - CFG.GRAVITY * dt
      local vx = pVX[i] * (1 - 1.6 * dt) + windX * 0.35 * dt
      local nx = pX[i] + vx * dt
      local ny = pY[i] + vy * dt
      if life <= 0 or ny < -16 then
        pActive[i] = false
        SetTexShown(pTex[i], false)
      else
        pLife[i] = life
        pVX[i] = vx
        pVY[i] = vy
        pX[i] = nx
        pY[i] = ny
        local rot = pRot[i] + pRotV[i] * dt
        pRot[i] = rot
        local tex = pTex[i]
        local half = pSize[i] * 0.5
        tex:SetAlpha(pAlpha[i] * (life / pMaxLife[i]))
        SetTexRot(tex, rot)
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
      end
    end
  end

  local melt = CFG.MELT_RATE * dt
  local dustBase = 0.20 * inten * dt
  local diffK = min(0.45, CFG.DIFFUSE_RATE * dt)
  local invBins = 1 / (binsN - 1)
  for c = 1, maxBoxes do
    local cap = capPool[c]
    if cap.visible then
      local bins = cap.bins
      local seed = cap.seed
      -- Gentle low-frequency wind-sculpted swell (2-3 broad drifts across a bar) with neat edge taper.
      for k = 1, binsN do
        local u = (k - 1) * invBins
        local swell = 0.78 + 0.16 * sin(u * 7.22566 + seed) + 0.08 * sin(u * 13.19468 + seed * 1.7)
        local edgeTaper = (k == 1 or k == binsN) and 0.68 or ((k == 2 or k == binsN - 1) and 0.88 or 1.0)
        local h = bins[k] + dustBase * swell * edgeTaper - melt
        if h < 0 then h = 0 elseif h > maxPileH then h = maxPileH end
        bins[k] = h
      end
      -- Two-pass smoothing across adjacent bins for silky, continuous drift contours.
      for k = 1, binsN do
        local leftH = k > 1 and bins[k - 1] or bins[k] * 0.82
        local rightH = k < binsN and bins[k + 1] or bins[k] * 0.82
        local avg = (leftH + rightH) * 0.5
        tmpBins[k] = bins[k] + (avg - bins[k]) * diffK
      end
      for k = 1, binsN do
        local leftH = k > 1 and tmpBins[k - 1] or tmpBins[k] * 0.82
        local rightH = k < binsN and tmpBins[k + 1] or tmpBins[k] * 0.82
        local avg = (leftH + rightH) * 0.5
        bins[k] = tmpBins[k] + (avg - tmpBins[k]) * diffK
      end
      RenderCap(cap)
    end
  end
end

-- Advances cinders mode glowing embers, dark smoky ash flecks, spark bursts, and subtle edge glow (zero allocations).
local function StepCinders(dt, inten)
  local ov, screenW, screenH = S.overlay, S.screenW, S.screenH
  local pActive, pTex, pKind = P.active, P.tex, P.kind
  local pX, pY, pVX, pVY = P.x, P.y, P.vx, P.vy
  local pSize, pPhase, pFreq, pAmp = P.size, P.phase, P.freq, P.amp
  local pRot, pRotV, pAlpha = P.rot, P.rotV, P.alpha
  local gustX = 18.0 * sin(S.simTime * 0.42) + 10.0 * sin(S.simTime * 1.15)

  for i = 1, S.ambientCount do
    if pActive[i] then
      local ph = pPhase[i] + pFreq[i] * dt
      pPhase[i] = ph
      local swirl = sin(ph) * pAmp[i] + 0.45 * sin(ph * 2.3 + i) * pAmp[i]
      local nx = pX[i] + (pVX[i] + gustX * 0.6 + swirl) * dt
      local ny = pY[i] + pVY[i] * dt
      if ny > screenH + 20 or nx > screenW + 24 or nx < -24 then
        SpawnCinder(i, false)
      else
        pX[i] = nx
        pY[i] = ny
        local tex = pTex[i]
        local half = pSize[i] * 0.5
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
        if pKind[i] == 0 then
          local flick = 0.52 + 0.48 * sin(ph * 2.9 + i * 0.7)
          tex:SetAlpha(pAlpha[i] * flick)
        else
          local rot = pRot[i] + pRotV[i] * dt
          pRot[i] = rot
          SetTexRot(tex, rot)
        end
      end
    end
  end

  local pLife, pMaxLife = P.life, P.maxLife
  for i = CFG.BURST_START, CFG.MAX_PARTICLES do
    if pActive[i] then
      local life = pLife[i] - dt
      local vx = pVX[i] * (1 - 1.2 * dt) + gustX * 0.5 * dt
      local vy = pVY[i] + 35.0 * dt
      local nx = pX[i] + vx * dt
      local ny = pY[i] + vy * dt
      if life <= 0 or ny > screenH + 20 then
        pActive[i] = false
        SetTexShown(pTex[i], false)
      else
        pLife[i] = life
        pVX[i] = vx
        pVY[i] = vy
        pX[i] = nx
        pY[i] = ny
        local tex = pTex[i]
        local half = pSize[i] * 0.5
        tex:SetAlpha(pAlpha[i] * (life / pMaxLife[i]))
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
      end
    end
  end

  local emberAdd = 0.08 * inten * dt
  local binsN, maxEmberH = CFG.BINS, CFG.MAX_EMBER_H
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible then
      local bins = cap.bins
      local seed = cap.seed
      for k = 1, binsN do
        local wave = 0.65 + 0.35 * sin(k * 0.75 + seed)
        local targetH = maxEmberH * wave
        local h = bins[k] + emberAdd * wave
        if h > targetH then h = targetH end
        bins[k] = h
      end
      RenderCap(cap)
    end
  end
end

-- Zero-allocation per-frame physics step for snowfall, snowbanks, screen-glass drips, bursts, and drifting cinders.
local function OnUpdate(_, dt)
  dt = SafeNum(dt)
  if not dt or dt <= 0 then return end
  if dt > 0.05 then dt = 0.05 end
  S.simTime = S.simTime + dt
  UpdateOverlayMetrics()

  S.discoverTimer = S.discoverTimer + dt
  local runDiscovery = false
  if S.discoverTimer >= CFG.DISCOVER_INTERVAL then
    S.discoverTimer = 0
    runDiscovery = true
  end

  SyncCaps(runDiscovery)
  PollChatTyping()

  local inten = Weather.EnsureDB().intensity
  if S.activeEffect == "snow" then
    local windX = 11.0 * sin(S.simTime * 0.24) + 6.5 * sin(S.simTime * 0.63)
    StepSnow(dt, inten, windX)
  elseif S.activeEffect == "cinders" then
    StepCinders(dt, inten)
  end
end

-- Builds the unnamed full-screen click-through overlay frame and pre-allocates particle, drip, and cap pools once.
local function EnsureBuilt()
  if S.built or not (CreateFrame and UIParent) then return end
  S.built = true
  local ov = CreateFrame("Frame", nil, UIParent)
  ov:SetAllPoints(UIParent)
  ov:SetFrameStrata("TOOLTIP")
  ov:SetFrameLevel(1)
  ov:EnableMouse(false)
  ov:Hide()
  S.overlay = ov

  for i = 1, CFG.MAX_PARTICLES do
    local tex = ov:CreateTexture(nil, "OVERLAY")
    tex:SetSize(8, 8)
    SetTexArt(tex, TEX_FLAKE, 1, 1, 1, "BLEND")
    tex:ClearAllPoints()
    SetTexShown(tex, false)
    P.tex[i] = tex
    P.active[i] = false
    P.kind[i] = 0
    P.layer[i] = 2
    P.x[i], P.y[i], P.vx[i], P.vy[i] = 0, 0, 0, 0
    P.size[i], P.phase[i], P.freq[i], P.amp[i] = 8, 0, 1, 10
    P.rot[i], P.rotV[i] = 0, 0
    P.life[i], P.maxLife[i], P.alpha[i] = 0, 1, 1
    P.lastBox[i] = 0
  end

  for d = 1, CFG.MAX_DRIPS do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 2)
    tex:SetSize(6, 6)
    SetTexArt(tex, TEX_EMBER, 0.85, 0.94, 1.00, "BLEND")
    tex:ClearAllPoints()
    SetTexShown(tex, false)
    D.tex[d] = tex
    D.active[d] = false
    D.x[d], D.y[d], D.vy[d] = 0, 0, 0
    D.age[d], D.maxAge[d], D.meltDur[d] = 0, 3, 0.6
    D.baseW[d], D.alpha[d] = 6, 0.35
  end

  for c = 1, CFG.MAX_BOXES do
    local bins, tex = {}, {}
    for k = 1, CFG.BINS do
      bins[k] = 0
      local t = ov:CreateTexture(nil, "ARTWORK")
      SetTexArt(t, TEX_MOUND, 1, 1, 1, "BLEND")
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
      isChat = false,
      total = 0,
      seed = c * 1.73,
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

-- Hides all particles, drips, and caps and stops OnUpdate cleanly.
local function StopSimulation()
  S.activeEffect = "none"
  S.ambientCount = 0
  if not S.built then return end
  S.overlay:SetScript("OnUpdate", nil)
  for i = 1, CFG.MAX_PARTICLES do
    P.active[i] = false
    SetTexShown(P.tex[i], false)
  end
  ClearAllDrips()
  ClearAllCaps()
  S.overlay:Hide()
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
  if not S.built then return end
  UpdateOverlayMetrics()

  local db = Weather.EnsureDB()
  local targetCount = floor(Clamp(68 * db.intensity, 20, CFG.AMBIENT_MAX) + 0.5)
  local switching = want ~= S.activeEffect
  S.activeEffect = want

  if switching then
    ClearAllCaps()
    ClearAllDrips()
    ConfigureCapArt(want == "cinders")
    for i = CFG.BURST_START, CFG.MAX_PARTICLES do
      P.active[i] = false
      SetTexShown(P.tex[i], false)
    end
    SyncCaps(true)
    S.discoverTimer = 0
    for i = 1, targetCount do
      if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
    end
    for i = targetCount + 1, CFG.AMBIENT_MAX do
      P.active[i] = false
      SetTexShown(P.tex[i], false)
    end
  else
    SyncCaps(S.discoverTimer >= CFG.DISCOVER_INTERVAL)
    if targetCount > S.ambientCount then
      for i = S.ambientCount + 1, targetCount do
        if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
      end
    elseif targetCount < S.ambientCount then
      for i = targetCount + 1, S.ambientCount do
        P.active[i] = false
        SetTexShown(P.tex[i], false)
      end
    end
  end
  S.ambientCount = targetCount

  S.overlay:Show()
  S.overlay:SetScript("OnUpdate", OnUpdate)
end

-- Returns the total accumulated snow (or ember glow) height across all bins on boxId (0 when none).
function Weather.SnowTotal(boxId)
  if not S.built then return 0 end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId then return cap.total end
  end
  return 0
end

-- Returns the overlay-space left, right, top bounds of an active weather box (or nil when inactive).
function Weather.BoxBounds(boxId)
  if not S.built then return nil end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      return cap.left, cap.right, cap.top
    end
  end
  return nil
end

-- Returns a newly populated list of active weather box IDs (for diagnostics and offline tests only).
function Weather.ActiveBoxes()
  local out = {}
  if S.built then
    for c = 1, CFG.MAX_BOXES do
      local cap = capPool[c]
      if cap.visible and cap.boxId then out[#out + 1] = cap.boxId end
    end
  end
  return out
end

-- Returns the unnamed full-screen overlay frame (nil before first activation).
function Weather.Frame()
  return S.overlay
end

-- Returns activeEffect, activeAmbientCount, activeBurstCount, totalSnowAcrossBoxes, activeDripCount.
function Weather.Stats()
  local amb, burst, snow, drips = 0, 0, 0, 0
  if S.built then
    for i = 1, CFG.AMBIENT_MAX do if P.active[i] then amb = amb + 1 end end
    for i = CFG.BURST_START, CFG.MAX_PARTICLES do if P.active[i] then burst = burst + 1 end end
    for c = 1, CFG.MAX_BOXES do snow = snow + capPool[c].total end
    for d = 1, CFG.MAX_DRIPS do if D.active[d] then drips = drips + 1 end end
  end
  return S.activeEffect, amb, burst, snow, drips
end

-- Prints active weather mode and every currently active weather box ID and screen bounds for /gdebug weather.
function Weather.DebugPrint(sayFn)
  local say = type(sayFn) == "function" and sayFn or function(s)
    local chat = DEFAULT_CHAT_FRAME
    if chat and chat.AddMessage then pcall(chat.AddMessage, chat, s) else print(s) end
  end
  local db = Weather.EnsureDB()
  local count = 0
  if S.built then
    for c = 1, CFG.MAX_BOXES do
      if capPool[c].visible and capPool[c].boxId then count = count + 1 end
    end
  end
  say(string.format("  weather: mode=%s active=%s intensity=%d%% pauseCombat=%s gameUI=%s activeBoxes=%d",
    db.mode, S.activeEffect, floor(db.intensity * 100 + 0.5),
    db.pauseCombat and "on" or "off", db.includeGameUI and "on" or "off", count))
  if count == 0 then
    say("  boxes: none")
    return
  end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.boxId then
      say(string.format("  box: %s (%.0f..%.0f, T=%.0f, w=%.0f, snow=%.1f)",
        cap.boxId, cap.left, cap.right, cap.top, cap.right - cap.left, cap.total))
    end
  end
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
