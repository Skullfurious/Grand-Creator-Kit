local _, ns = ...

-- The theme being edited. Nothing is saved until Draft.Save; while live preview is on, every running Grand addon
-- shows the draft, and goes back to its own theme when the window closes.
local Kit = ns.ThemeKit
local Draft = { id = Kit.DEFAULT, theme = nil, changed = false }
ns.Draft = Draft

local listeners = {}
-- Calls fn after every change of the draft or of the theme being edited. Returns nothing.
function Draft.OnChange(fn) listeners[#listeners + 1] = fn end

local previewing = false
-- Shows the draft in the addons, or stops showing it. Returns nothing.
local function Preview()
  local show = ns.db.live and ns.IsOpen() and Draft.changed
  if not (show or previewing) then return end
  previewing = show
  ns.EachClient(function(c) c.Preview(show and Draft.theme or nil) end)
  Kit.RefreshHub(show and Draft.theme or false)
end

-- Tells the window and the addons that the draft is different now. Returns nothing.
function Draft.Notify()
  Preview()
  for _, fn in ipairs(listeners) do fn() end
end

-- Starts editing the theme with this id. Returns nothing.
function Draft.Load(id)
  local theme = id == Kit.LIVE and Kit.FromCompass(GrandCompassHUDDB) or Kit.Theme(id)
  if not theme then id, theme = Kit.DEFAULT, Kit.Builtin(Kit.DEFAULT) end
  Draft.id, Draft.theme, Draft.changed = id, Kit.Copy(theme), id == Kit.LIVE
  Draft.Notify()
end

-- The name of the saved theme being edited, or nil for a built-in one.
function Draft.Name() return Kit.SavedName(Draft.id) end

-- Saves the draft under a name and goes on editing that theme. Returns nothing.
function Draft.Save(name)
  local theme = Draft.theme
  Draft.changed = false
  Preview() -- the addons go back to their own themes first, so those using this one are found
  ns.SaveTheme(name, theme)
  Draft.Load(Kit.SavedId(name))
end

-- Reading and changing -------------------------------------------------------------------------------------------

-- Which Grand Compass HUD colors follow which general color, and what stops them following it.
local FOLLOWS = {
  bg = { { "bgSolid" }, { "bgCenter" }, { "bgEdge" } },
  accent = { { "cardinalColor" }, { "markerColor", "marker" }, { "mk_color", "icon" }, { "edgeColor", "edge" } },
  text = { { "textColor" }, { "tickColor" }, { "degreeColor" } },
  north = { { "northColor" } }, xp = { { "xpColor" } },
  marker = { { "markerColor" } }, icon = { { "mk_color" } }, edge = { { "edgeColor" } },
}

-- A general color ("bg", "accent", ...). The optional ones give the accent until they are set.
function Draft.Color(key) return Draft.theme[key] or Draft.theme.accent end

-- Sets a general color; nil makes an optional one follow the accent again. A compass color tuned by hand takes the
-- new color too and keeps its opacity. Returns nothing.
function Draft.SetColor(key, c)
  local t = Draft.theme
  t[key] = c and { c[1], c[2], c[3] } or nil
  for _, f in ipairs(FOLLOWS[key]) do
    local own = t.compass and t.compass[f[1]]
    if own and not (f[2] and t[f[2]]) then
      local new = t[key] or t.accent
      own[1], own[2], own[3] = new[1], new[2], new[3]
    end
  end
  Draft.changed = true
  Draft.Notify()
end

-- Opacity of the background. Returns 0 to 1.
function Draft.Alpha()
  if Draft.theme.alpha then return Draft.theme.alpha end
  local c = Kit.ToCompass(Draft.theme)
  return (Draft.Compass("bgMode") == "solid" and c.bgSolid or c.bgCenter)[4]
end

function Draft.SetAlpha(v)
  local t = Draft.theme
  t.alpha = v
  for _, k in ipairs({ "bgSolid", "bgCenter" }) do
    if t.compass and t.compass[k] then t.compass[k][4] = v end
  end
  Draft.changed = true
  Draft.Notify()
end

-- Any other general setting ("flat").
function Draft.Set(key, v)
  Draft.theme[key] = v
  Draft.changed = true
  Draft.Notify()
end

-- Whether shared horizontal scanlines are enabled on the draft theme.
function Draft.Scanlines() return Draft.theme.scanlines ~= false end

-- Enables or disables shared horizontal scanlines on the draft theme.
function Draft.SetScanlines(on)
  if on then
    Draft.theme.scanlines = nil
  else
    Draft.theme.scanlines = false
  end
  Draft.changed = true
  Draft.Notify()
end

-- Opacity (0 to 1) of shared horizontal scanlines on the draft theme.
function Draft.ScanlineAlpha()
  return type(Draft.theme.scanlineAlpha) == "number" and Draft.theme.scanlineAlpha or Kit.SCANLINE_DEFAULTS.alpha
end

-- Sets the opacity (0 to 1) of shared horizontal scanlines on the draft theme.
function Draft.SetScanlineAlpha(v)
  Draft.theme.scanlineAlpha = v
  Draft.changed = true
  Draft.Notify()
end

-- Pixel spacing (2 to 16) between shared horizontal scanlines on the draft theme.
function Draft.ScanlineSpacing()
  return type(Draft.theme.scanlineSpacing) == "number" and Draft.theme.scanlineSpacing or Kit.SCANLINE_DEFAULTS.spacing
end

-- Sets the pixel spacing (2 to 16) between shared horizontal scanlines on the draft theme.
function Draft.SetScanlineSpacing(v)
  Draft.theme.scanlineSpacing = math.floor(v + 0.5)
  Draft.changed = true
  Draft.Notify()
end

-- Whether shared horizontal scanlines scroll downward on the draft theme.
function Draft.ScanlineScroll() return Draft.theme.scanlineScroll ~= false end

-- Enables or disables downward scrolling on shared horizontal scanlines on the draft theme.
function Draft.SetScanlineScroll(on)
  if on then
    Draft.theme.scanlineScroll = nil
  else
    Draft.theme.scanlineScroll = false
  end
  Draft.changed = true
  Draft.Notify()
end

-- Downward scroll speed (2 to 60 px/s) of shared horizontal scanlines on the draft theme.
function Draft.ScanlineSpeed()
  return type(Draft.theme.scanlineSpeed) == "number" and Draft.theme.scanlineSpeed or Kit.SCANLINE_DEFAULTS.speed
end

-- Sets the downward scroll speed (0.5 to 20 px/s) of shared horizontal scanlines on the draft theme.
function Draft.SetScanlineSpeed(v)
  local r = ns.GENERAL_RANGES.scanlineSpeed
  local stepped = math.floor(v / r[3] + 0.5) * r[3]
  Draft.theme.scanlineSpeed = math.max(r[1], math.min(r[2], stepped))
  Draft.changed = true
  Draft.Notify()
end

-- Active scanline RGB color (custom or automatic dark/light tint from background).
function Draft.ScanlineColor()
  return Draft.theme.scanlineColor or Kit.ScanlineDefaultColor(Draft.theme.bg)
end

-- True when the draft theme overrides the automatic scanline tint.
function Draft.OwnScanlineColor() return Draft.theme.scanlineColor ~= nil end

-- Sets a custom scanline RGB color, or nil to follow the automatic tint again.
function Draft.SetScanlineColor(c)
  Draft.theme.scanlineColor = c and { c[1], c[2], c[3] } or nil
  Draft.changed = true
  Draft.Notify()
end

-- Whether decorative corner bracket ornaments are enabled on the draft theme.
function Draft.CornerOrnaments() return Draft.theme.cornerOrnaments ~= false end

-- Enables or disables decorative corner bracket ornaments on the draft theme.
function Draft.SetCornerOrnaments(on)
  if on then
    Draft.theme.cornerOrnaments = nil
  else
    Draft.theme.cornerOrnaments = false
  end
  Draft.changed = true
  Draft.Notify()
end

function Draft.SetFont(name, path)
  if path == "" or path == STANDARD_TEXT_FONT then name, path = nil, nil end
  Draft.theme.fontName, Draft.theme.fontPath = name, path
  Draft.changed = true
  Draft.Notify()
end

-- A Grand Compass HUD setting as the theme gives it.
function Draft.Compass(key)
  local v = Kit.ToCompass(Draft.theme)[key]
  if v == nil then return Kit.COMPASS[key] end
  return v
end

function Draft.SetCompass(key, v)
  local t = Draft.theme
  t.compass = t.compass or {}
  t.compass[key] = Kit.Copy(v)
  Draft.changed = true
  Draft.Notify()
end

-- Makes a compass color follow the general colors again. Returns nothing.
function Draft.ClearCompass(key)
  if Draft.theme.compass then Draft.theme.compass[key] = nil end
  Draft.changed = true
  Draft.Notify()
end
function Draft.OwnCompass(key) return Draft.theme.compass ~= nil and Draft.theme.compass[key] ~= nil end

-- A Grand Radar color by role.
function Draft.Radar(role) return Kit.RadarColors(Kit.Flat(Draft.theme))[role] end
function Draft.OwnRadar(role) return Draft.theme.radar ~= nil and Draft.theme.radar[role] ~= nil end
function Draft.SetRadar(role, c)
  local t = Draft.theme
  t.radar = t.radar or {}
  t.radar[role] = c and { c[1], c[2], c[3] } or nil
  if not next(t.radar) then t.radar = nil end
  Draft.changed = true
  Draft.Notify()
end

-- Whether scanlines are enabled on the live Grand Radar overlay map (independent of general scanlines).
function Draft.RadarScanlines()
  return not (Draft.theme.radar ~= nil and Draft.theme.radar.scanlines == false)
end

-- Enables or disables scanlines on the live Grand Radar overlay map.
function Draft.SetRadarScanlines(on)
  local t = Draft.theme
  if on then
    if t.radar then
      t.radar.scanlines = nil
      if not next(t.radar) then t.radar = nil end
    end
  else
    t.radar = t.radar or {}
    t.radar.scanlines = false
  end
  Draft.changed = true
  Draft.Notify()
end
