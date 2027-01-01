local _, ns = ...

-- The window: themes at the left, their settings in the middle, a picture and the addons that use them at the right.
local L, LocKey, Kit, Draft, W = ns.L, ns.LocKey, ns.ThemeKit, ns.Draft, ns.W
local format = string.format
local WIDTH, HEIGHT = 960, 684
local window

local function Plain(v) return format("%d", v + 0.5) end
local function Pixels(v) return format("%.1f", v) end
local function Percent(v) return format("%d%%", v * 100 + 0.5) end

function ns.IsOpen() return window ~= nil and window:IsShown() end

-- The text for the theme being edited.
local function DraftLabel()
  local name = Draft.Name() or Kit.Label(Draft.id)
  return Draft.changed and format(L["%s (changed)"], name) or name
end

-- Runs fn, first asking whether unsaved changes may go. Returns nothing.
local function Leave(fn)
  if not Draft.changed then return fn() end
  W.Ask({ text = format(L['Drop your changes to "%s"?'], Draft.Name() or Kit.Label(Draft.id)), yes = L["Drop"], onYes = function() fn() end })
end

-- Asks for a name and calls done(name). A taken name has to be confirmed. Returns nothing.
local function AskName(text, default, yes, done)
  local confirmed
  W.Ask({ text = text, edit = true, default = default, yes = yes, onYes = function(name)
    name = name:gsub("|", "")
    local ok, problem = ns.CheckName(name)
    if not ok then return problem end
    if ns.db.themes[name] and confirmed ~= name then
      confirmed = name
      return L["A theme with that name exists. Press the button again to overwrite it."]
    end
    done(name)
  end })
end

local function SaveAs()
  AskName(L["Name your new theme:"], Draft.Name() and ns.FreeName(Draft.Name()) or "", L["Save"], Draft.Save)
end

-- Left: the themes -----------------------------------------------------------------------------------------------

local function BuildThemes(f)
  local x, w = 14, 190
  W.Header(f, "Themes", x, -40, w)
  local list = W.List(f, w, 432, function()
    local items = {}
    local function add(id, text) items[#items + 1] = { text = text, value = id, selected = id == Draft.id } end
    local compass = ns.Client("GrandCompassHUD")
    if compass and not compass.Get() or Draft.id == Kit.LIVE then add(Kit.LIVE, L["Current Compass Look"]) end -- only while it is no theme
    local saved = Kit.SavedNames()
    items[#items + 1] = { text = L["Your Themes"], header = true }
    if #saved == 0 then items[#items + 1] = { text = "  " .. L["None yet"], header = true } end
    for _, name in ipairs(saved) do add(Kit.SavedId(name), name) end
    items[#items + 1] = { text = L["Built-In"], header = true }
    for _, name in ipairs(Kit.BUILTIN) do add(name, Kit.Label(name)) end
    return items
  end, function(id) Leave(function() Draft.Load(id) end) end)
  list:SetPoint("TOPLEFT", x, -70)
  W.OnRefresh(list.Fill)
  f.themes = list

  local half = w / 2 - 2
  local y = -512
  local copy = W.Button(f, "Copy", x, y, half, function()
    AskName(L["Name your new theme:"], ns.FreeName(Draft.Name() or Draft.id ~= Kit.LIVE and Draft.id or "Compass"), L["Copy"], Draft.Save)
  end)
  W.Tip(copy, "Copy", "Makes a new theme from the one shown. Start from any built-in theme this way.")
  local rename = W.Button(f, "Rename", x + half + 4, y, half, function()
    local old = Draft.Name()
    AskName(format(L['New name for "%s":'], old), old, L["Rename"], function(name)
      ns.RenameTheme(old, name)
      Draft.id = Kit.SavedId(name)
      Draft.Notify()
    end)
  end)
  W.Tip(rename, "Rename", "Gives your theme another name. Addons that use it follow.")
  local delete = W.Button(f, "Delete", x, y - 26, half, function()
    local name = Draft.Name()
    W.Ask({ text = format(L['Delete theme "%s"?'], name), yes = L["Delete"], onYes = function()
      Draft.changed = false
      ns.DeleteTheme(name)
      Draft.Load(Kit.DEFAULT)
    end })
  end)
  W.Tip(delete, "Delete Theme", "Deletes the selected saved theme. Built-in themes cannot be deleted.")
  local import = W.Button(f, "Import", x + half + 4, y - 26, half, function()
    Leave(function()
      -- the question about changes uses the same dialog, so this one opens after it has closed
      C_Timer.After(0, function()
        W.Ask({ text = L["Paste a theme code (Ctrl+V):"], edit = true, max = 0, yes = L["Import"], onYes = function(code)
          local name, problem = ns.Import(code)
          if not name then return problem end
          Draft.Load(Kit.SavedId(name))
        end })
      end)
    end)
  end)
  W.Tip(import, "Import Theme", "Adds a theme from a code someone shared, from here or from Grand Compass HUD. Fonts are not imported, since they may not exist on your computer.")
  local export = W.Button(f, "Export", x, y - 52, w, function()
    W.Ask({ text = format(L["%s: press Ctrl+C to copy this code, then share it."], DraftLabel()), edit = true, max = 0,
      default = ns.Export(Draft.Name() or Kit.Label(Draft.id), Draft.theme), yes = L["Done"], onYes = function() end })
  end)
  W.Tip(export, "Export Theme", "Shows the theme as a line of text. Copy it with Ctrl+C to share it. Anyone can paste it into Import.")
  W.OnRefresh(function()
    rename:SetEnabled(Draft.Name() ~= nil)
    delete:SetEnabled(Draft.Name() ~= nil)
  end)
end

-- Middle: the settings -------------------------------------------------------------------------------------------

local MX, MW = 220, 400

-- One color of the theme that several addons share.
local function General(page, y, text, key, optional, body)
  local b = W.Color(page, text, 0, y, MW, function() return Draft.Color(key) end, function(c) Draft.SetColor(key, c) end,
    optional and function() return Draft.theme[key] ~= nil end)
  W.Tip(b, text, body)
end

-- The fonts: the game's own and the ones other addons registered with LibSharedMedia.
local function Fonts()
  local out = { { text = L["Default (Game Font)"], value = "" }, { text = "Friz Quadrata", value = "Fonts\\FRIZQT__.TTF" },
    { text = "Arial Narrow", value = "Fonts\\ARIALN.TTF" }, { text = "Morpheus", value = "Fonts\\MORPHEUS.ttf" } }
  local media = LibStub and LibStub("LibSharedMedia-3.0", true)
  if media then
    local seen = {}
    for _, f in ipairs(out) do seen[f.value:lower()] = true end
    for _, name in ipairs(media:List("font")) do
      local path = media:Fetch("font", name)
      if type(path) == "string" and not seen[path:lower()] then
        seen[path:lower()] = true
        out[#out + 1] = { text = name, value = path }
      end
    end
  end
  for _, f in ipairs(out) do f.selected = f.value == (Draft.theme.fontPath or "") end
  return out
end

local function GeneralPage(page)
  W.Header(page, "Colors", 0, 0, MW)
  local y = -30
  General(page, y, "Background", "bg", false, "The plate behind everything: the compass bar, alerts, the search box and the radar's backdrop.")
  General(page, y - 24, "Accent", "accent", false, "The main color: titles, thin lines, the E, S and W letters and the radar's walls.")
  General(page, y - 48, "Text", "text", false, "Text and numbers, and services on the radar.")
  General(page, y - 72, "North", "north", false, "The N on the compass. The radar's route uses it when the marker color is the same as the accent.")
  General(page, y - 96, "Experience", "xp", false, "The fill of the compass bar that shows your experience.")
  General(page, y - 120, "Marker", "marker", true, "The marker in the middle of the compass, and your arrow and the route on the radar.")
  General(page, y - 144, "Icons", "icon", true, "Icons on the compass when they do not keep their own colors, and quests on the radar.")
  General(page, y - 168, "Edge Lines", "edge", true, "The thin lines around the compass bar and the alerts.")
  y = y - 206
  W.Header(page, "Look", 0, y, MW)
  y = y - 32
  W.Tip(W.Slider(page, "Background Opacity", 0, y, MW, { 0, 1, 0.05 }, Draft.Alpha, Draft.SetAlpha, Percent, 100),
    "Background Opacity", "How solid the background is. 0% hides it completely.")
  W.Label(page, "Font", 0, y - 31, "GameFontHighlightSmall", 140)
  local font = W.Dropdown(page, 161, y - 26, MW - 161, function()
    for _, f in ipairs(Fonts()) do if f.selected then return f.text end end
    return Draft.theme.fontName or Draft.theme.fontPath
  end, Fonts, function(path)
    local name
    for _, f in ipairs(Fonts()) do if f.value == path then name = f.text end end
    Draft.SetFont(name, path)
  end, 220)
  W.Tip(font, "Font", "The font of the compass, the alerts and the search box. The list holds the game's own fonts and those other addons register with LibSharedMedia.")
  W.Tip(W.Check(page, "Flat Text (No Shadow)", 0, y - 58, function() return Draft.theme.flat == true end, function(v) Draft.Set("flat", v or nil) end, MW),
    "Flat Text (No Shadow)", "Draws alerts without a shadow behind the text. Suits dark text on a light background.")
  y = y - 88
  W.Header(page, "Effects", 0, y, MW)
  y = y - 30
  W.Tip(W.Check(page, "Scanlines", 0, y, Draft.Scanlines, Draft.SetScanlines, MW / 2),
    "Scanlines", "Draws subtle horizontal scanlines over themed panels, bars, alerts and tooltips.")
  W.Tip(W.Check(page, "Corner Ornaments", MW / 2, y, Draft.CornerOrnaments, Draft.SetCornerOrnaments, MW / 2),
    "Corner Ornaments", "Draws decorative corner brackets inside themed tooltips, alerts and windows.")
  W.Tip(W.Check(page, "Scroll Scanlines", 0, y - 22, Draft.ScanlineScroll, Draft.SetScanlineScroll, MW),
    "Scroll Scanlines", "Animates horizontal scanlines with a slow downward drift across themed frames.")
  W.Tip(W.Slider(page, "Scanline Speed", 0, y - 46, MW, ns.GENERAL_RANGES.scanlineSpeed, Draft.ScanlineSpeed, Draft.SetScanlineSpeed, Pixels, 1),
    "Scanline Speed", "Downward scroll speed of horizontal scanlines, in pixels per second.")
  W.Tip(W.Slider(page, "Scanline Opacity", 0, y - 70, MW, ns.GENERAL_RANGES.scanlineAlpha, Draft.ScanlineAlpha, Draft.SetScanlineAlpha, Percent, 100),
    "Scanline Opacity", "How visible the scanlines are. 0% hides them completely.")
  W.Tip(W.Slider(page, "Scanline Spacing", 0, y - 94, MW, ns.GENERAL_RANGES.scanlineSpacing, Draft.ScanlineSpacing, Draft.SetScanlineSpacing, Plain, 1),
    "Scanline Spacing", "Distance between horizontal scanlines, in pixels.")
  W.Tip(W.Color(page, "Scanline Color", 0, y - 120, MW, Draft.ScanlineColor, Draft.SetScanlineColor, Draft.OwnScanlineColor),
    "Scanline Color", "Tint of the horizontal scanlines. Automatic uses black on dark backgrounds and soft grey on light ones.")
end

local BAR_SLIDERS = {
  { "height", LocKey("Height"), Plain, 1, LocKey("How tall the bar is, in pixels. Marker icons are never drawn taller than the bar.") },
  { "span", LocKey("Visible Degrees"), Plain, 1, LocKey("How many degrees of the compass fit across the bar. A smaller number zooms in (marks and icons spread out); 360 shows the whole circle at once.") },
  { "fontSize", LocKey("Font Size"), Plain, 1, LocKey("The size of the letters and numbers on the bar.") },
  { "outlineWidth", LocKey("Text Outline (0 = Off)"), Plain, 1, LocKey("The thickness of the dark outline around text, in pixels. 0 turns the outline off.") },
  { "fadeAmount", LocKey("Edge Fade Amount"), Percent, 100, LocKey("How far in from each end the fade reaches, as a share of the bar. Only has an effect while Fade Edges is on.") },
}
local ICON_SLIDERS = {
  { "mk_size", LocKey("Icon Size"), Plain, 1, LocKey("How big the marker icons are, in pixels. Icon style is saved with themes.") },
  { "mk_shadowAlpha", LocKey("Shadow Opacity (0 = Off)"), Percent, 100, LocKey("How dark the drop shadow under each icon is. 0 turns it off.") },
  { "mk_shadowDist", LocKey("Shadow Distance"), Pixels, 1, LocKey("How far the shadow is offset down and to the right of the icon, in pixels.") },
}
local XP_SLIDERS = {
  { "xpFillStrength", LocKey("XP Color Strength"), Percent, 100, LocKey("How clearly the XP color shows on the bar.") },
}
local BAR_CHECKS = {
  { "showDegrees", LocKey("Show Degree Readout"), LocKey("Shows your heading as a number of degrees (0 to 359, 0 = north) at the center of the bar.") },
  { "degreeInline", LocKey("Degrees Inside Bar"), LocKey("Draws the degree readout inside the bar and shifts the letters to make room. Only matters while Show Degree Readout is on.") },
  { "showIntercardinals", LocKey("Show NE/SE/SW/NW"), LocKey("Shows the diagonal letters between N, E, S and W. Turn off for a cleaner bar.") },
  { "showTicks", LocKey("Show Tick Marks"), LocKey("Draws the small marks along the bar that show degrees between the letters.") },
  { "showNumbers", LocKey("Show Number Labels"), LocKey("Adds degree numbers (30, 60, 120 and so on) between the letters.") },
  { "flipTicks", LocKey("Flip Ticks / Letters"), LocKey("Swaps the sides: letters below and ticks above. Marker icons inside the bar move to the opposite edge too.") },
  { "fadeEdges", LocKey("Fade Edges (Bar + BG)"), LocKey("Fades the letters, ticks and icons out toward the left and right ends of the bar. Edge Fade Amount sets how far in the fade reaches.") },
  { "edgeLines", LocKey("Edge Hairlines"), LocKey("Draws thin lines along the top and bottom edges of the bar, in the Edge Lines color.") },
}
local XP_CHECKS = {
  { "xpBar", LocKey("Show XP On The Bar"), LocKey("Fills the bar with color as you gain experience. Pointing at the bar opens the XP window with the numbers.") },
  { "xpWave", LocKey("Rippling Edge"), LocKey("Makes the end of the XP color move like water. Not used when the color rises or drops.") },
}
-- Settings that are one of a few: what they are called, what each choice does, and how.
local BAR_CHOICES = {
  { "bgMode", LocKey("Background"), LocKey("Gradient is strongest in the middle and fades out toward the ends. Solid is a flat plate."),
    { gradient = LocKey("Gradient"), solid = LocKey("Solid") } },
  { "markerStyle", LocKey("Center Marker"), LocKey("What marks the direction you face, at the middle of the bar."),
    { short = LocKey("Short line"), notch = LocKey("Triangle") } },
}
local XP_CHOICES = {
  { "xpFillMode", LocKey("XP Color Grows"), LocKey("Which way the XP color spreads over the bar as you gain experience."),
    { left = LocKey("From left to right"), edges = LocKey("From both ends inward"), center = LocKey("From the middle outward"),
      up = LocKey("From bottom to top"), down = LocKey("From top to bottom") } },
  { "xpFillStyle", LocKey("XP Color Is Strongest"), LocKey("Where across the height of the bar the XP color is strongest. From there it fades away. Not used when the color grows from bottom to top or top to bottom."),
    { fadeCenter = LocKey("In the middle"), fadeBottom = LocKey("At the bottom"), fadeTop = LocKey("At the top"),
      band = LocKey("Lower part only"), full = LocKey("Even all over") } },
}

local function CompassPage(page)
  local y
  local function sliders(list)
    for _, s in ipairs(list) do
      local key = s[1]
      W.Tip(W.Slider(page, s[2], 0, y, MW, ns.RANGES[key], function() return Draft.Compass(key) end, function(v) Draft.SetCompass(key, v) end, s[3], s[4]), s[2], s[5])
      y = y - 22
    end
  end
  local function checks(list)
    for i, c in ipairs(list) do
      local key = c[1]
      W.Tip(W.Check(page, c[2], (i - 1) % 2 * (MW / 2), y - math.floor((i - 1) / 2) * 21, function() return Draft.Compass(key) end,
        function(v) Draft.SetCompass(key, v) end, MW / 2), c[2], c[3])
    end
    y = y - math.ceil(#list / 2) * 21 - 3
  end
  local function choices(list)
    local out = {}
    for i, c in ipairs(list) do
      local key = c[1]
      out[i] = W.Choice(page, c[2], 0, y, MW, ns.CHOICES[key], c[4], function() return Draft.Compass(key) end, function(v) Draft.SetCompass(key, v) end)
      W.Tip(out[i], c[2], c[3])
      y = y - 24
    end
    return out
  end
  W.Header(page, "Bar", 0, 0, MW)
  y = -28
  choices(BAR_CHOICES)
  sliders(BAR_SLIDERS)
  y = y - 3
  checks(BAR_CHECKS)
  W.Header(page, "Icons", 0, y - 4, MW)
  y = y - 32
  sliders(ICON_SLIDERS)
  W.Header(page, "Experience", 0, y - 4, MW)
  y = y - 32
  checks(XP_CHECKS)
  local xp = choices(XP_CHOICES)
  sliders(XP_SLIDERS)
  W.OnRefresh(function()
    local mode = Draft.Compass("xpFillMode")
    xp[1].Dim(not Draft.Compass("xpBar"))
    xp[2].Dim(not Draft.Compass("xpBar") or mode == "up" or mode == "down")
  end)
end

local COMPASS_COLORS = {
  { "bgSolid", LocKey("Solid Color"), LocKey("The flat plate behind the bar. Used when the background is Solid.") },
  { "bgCenter", LocKey("Gradient Center"), LocKey("The color in the middle of the background. Used when the background is Gradient.") },
  { "bgEdge", LocKey("Gradient Edge"), LocKey("The color at the left and right ends of the background. Used when the background is Gradient.") },
  { "textColor", LocKey("Text / Numbers"), LocKey("The color of the number labels and other text on the bar.") },
  { "cardinalColor", LocKey("E / S / W"), LocKey("The color of the E, S and W letters.") },
  { "northColor", LocKey("North"), LocKey("The color of the N letter.") },
  { "tickColor", LocKey("Tick Marks"), LocKey("The color of the tick marks.") },
  { "markerColor", LocKey("Center Marker"), LocKey("The color of the center marker.") },
  { "degreeColor", LocKey("Degree Readout"), LocKey("The color of the degree readout.") },
  { "xpColor", LocKey("XP Bar"), LocKey("The color of the XP fill.") },
  { "edgeColor", LocKey("Edge Lines"), LocKey("The color of the thin lines along the top and bottom edges of the bar.") },
  { "mk_color", LocKey("Icon Color"), LocKey("Tints the marker icons when they do not keep the game's own colors.") },
}

local function CompassColorPage(page)
  W.Header(page, "Fine Tuning", 0, 0, MW)
  local note = W.Label(page, "These follow the General colors until you change one here.", 0, -28, "GameFontHighlightSmall")
  note:SetWidth(MW); note:SetTextColor(0.65, 0.65, 0.65)
  local y = -54
  for _, c in ipairs(COMPASS_COLORS) do
    local key = c[1]
    local b = W.Color(page, c[2], 0, y, MW, function() return Draft.Compass(key) end, function(rgb)
      if not rgb then return Draft.ClearCompass(key) end
      Draft.SetCompass(key, { rgb[1], rgb[2], rgb[3], Draft.Compass(key)[4] })
    end, function() return Draft.OwnCompass(key) end)
    W.Tip(b, c[2], c[3])
    y = y - 23
  end
  y = y - 10
  W.Tip(W.Slider(page, "Solid Color Opacity", 0, y, MW, { 0, 1, 0.05 }, function() return Draft.Compass("bgSolid")[4] end, function(v)
    local c = Draft.Compass("bgSolid")
    Draft.SetCompass("bgSolid", { c[1], c[2], c[3], v })
  end, Percent, 100), "Solid Color Opacity", "How solid this color is. 100% is fully opaque, 0% hides it.")
  W.Tip(W.Slider(page, "Tick Mark Opacity", 0, y - 23, MW, { 0, 1, 0.05 }, function() return Draft.Compass("tickColor")[4] end, function(v)
    local c = Draft.Compass("tickColor")
    Draft.SetCompass("tickColor", { c[1], c[2], c[3], v })
  end, Percent, 100), "Tick Mark Opacity", "How solid this color is. 100% is fully opaque, 0% hides it.")
end

local RADAR_COLORS = {
  { "wall", LocKey("Walls") }, { "contour", LocKey("Contour Lines") }, { "road", LocKey("Roads") }, { "route", LocKey("Route") },
  { "backdrop", LocKey("Backdrop") }, { "fill", LocKey("Unwalkable Ground") }, { "quest", LocKey("Quests") }, { "service", LocKey("Services") },
  { "arrow", LocKey("Your Arrow") }, { "cone", LocKey("Vision Cone") },
}

local function RadarPage(page)
  W.Header(page, "Radar Colors", 0, 0, MW)
  local note = W.Label(page, "These follow the General colors until you change one here.", 0, -28, "GameFontHighlightSmall")
  note:SetWidth(MW); note:SetTextColor(0.65, 0.65, 0.65)
  for i, c in ipairs(RADAR_COLORS) do
    local role = c[1]
    local b = W.Color(page, c[2], 0, -54 - (i - 1) * 24, MW, function() return Draft.Radar(role) end, function(rgb) Draft.SetRadar(role, rgb) end,
      function() return Draft.OwnRadar(role) end)
    W.Tip(b, c[2], "How see-through each layer is stays a setting of Grand Radar.")
  end
  local y = -54 - #RADAR_COLORS * 24 - 16
  W.Header(page, "Overlay Map", 0, y, MW)
  W.Tip(W.Check(page, "Overlay Map Scanlines", 0, y - 30, Draft.RadarScanlines, Draft.SetRadarScanlines, MW),
    "Overlay Map Scanlines", "Draws horizontal scanlines over the live Grand Radar overlay map, independently of the general Scanlines switch.")
end

local WEATHER_MODES = { "off", "auto", "snow", "rain", "cinders" }
local WEATHER_MODE_NAMES = {
  off = LocKey("Off"),
  auto = LocKey("Auto (By Zone)"),
  snow = LocKey("Snow"),
  rain = LocKey("Rain"),
  cinders = LocKey("Ashes & Cinders"),
}
local WEATHER_ACTIVE_NAMES = {
  none = LocKey("None"),
  snow = LocKey("Snow"),
  rain = LocKey("Rain"),
  cinders = LocKey("Ashes & Cinders"),
}

-- Builds the Ambient Weather settings tab inside Grand Creator Kit.
local function WeatherPage(page)
  W.Header(page, "Ambient Weather", 0, 0, MW)
  local note = W.Label(page, "Optional snow, rain or drifting ashes and cinders over your UI. Snow settles along the top edge of Grand addon frames (except Grand Radar) and shakes off when you type.", 0, -28, "GameFontHighlightSmall")
  note:SetWidth(MW); note:SetWordWrap(true); note:SetTextColor(0.75, 0.75, 0.75)
  local mode = W.Choice(page, "Weather Mode", 0, -82, MW, WEATHER_MODES, WEATHER_MODE_NAMES, ns.Weather.Mode, function(v)
    ns.Weather.SetMode(v)
    W.Refresh()
  end)
  W.Tip(mode, "Weather Mode", "Auto follows the game's rain and snow, adds light snow in snowy zones, and shows ashes and cinders in volcanic zones. Pick Snow, Rain or Ashes & Cinders to see it anywhere, or Off to disable.")
  W.Tip(W.Slider(page, "Intensity", 0, -112, MW, ns.WEATHER_RANGES.intensity, ns.Weather.Intensity, function(v)
    ns.Weather.SetIntensity(v)
    W.Refresh()
  end, Percent, 100), "Intensity", "Controls how many ambient weather particles appear on screen.")
  W.Tip(W.Check(page, "Pause in Combat", 0, -142, ns.Weather.PauseCombat, function(v)
    ns.Weather.SetPauseCombat(v)
    W.Refresh()
  end, MW), "Pause in Combat", "Pauses and hides ambient weather particles automatically while you are in combat.")
  W.Tip(W.Check(page, "Include Game & Other UI", 0, -168, ns.Weather.IncludeGameUI, function(v)
    ns.Weather.SetIncludeGameUI(v)
    W.Refresh()
  end, MW), "Include Game & Other UI", "Lets snow and embers settle on visible game and third-party UI frames (chat, action bars, quest tracker, unit frames and minimap) and shake off chat when you type. Grand Radar is always excluded.")
  W.Tip(W.Check(page, "Snow in Towns", 0, -194, ns.Weather.SnowInTowns, function(v)
    ns.Weather.SetSnowInTowns(v)
    W.Refresh()
  end, MW), "Snow in Towns", "Also enables ambient snow while resting or inside major cities and towns when Weather Mode is Auto.")
  W.Tip(W.Check(page, "Screen-Glass Snowdrops", 0, -220, ns.Weather.ScreenDrops, function(v)
    ns.Weather.SetScreenDrops(v)
    W.Refresh()
  end, MW), "Screen-Glass Snowdrops", "Lets water gather on the screen glass: a melted snowflake now and then, and many more drops in the rain. Most stay near the edges of the screen.")
  W.Tip(W.Check(page, "UI Frost & Rime", 0, -246, ns.Weather.FrostEffects, function(v)
    ns.Weather.SetFrostEffects(v)
    W.Refresh()
  end, MW), "UI Frost & Rime", "Builds icy frost on the edges of UI frames, portraits and action icons and keeps it while snow is piled on them. In ash weather, soot with a faint ember glow forms instead.")
  W.Tip(W.Check(page, "Follow the Game's Rain", 0, -272, ns.Weather.Rain, function(v)
    ns.Weather.SetRain(v)
    W.Refresh()
  end, MW), "Follow the Game's Rain", "In Auto mode, lets rain fall over your UI and run down the screen glass while it rains in the game and you are outdoors.")
  local status = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", 0, -306); status:SetWidth(MW); status:SetJustifyH("LEFT"); status:SetTextColor(0.75, 0.85, 0.95)
  W.OnRefresh(function()
    local eff = ns.Weather.ActiveEffect()
    if ns.Weather.IsCombatPaused() then
      status:SetText(format(L["Active now: %s"], L["Paused in combat"]))
    else
      status:SetText(format(L["Active now: %s"], L[WEATHER_ACTIVE_NAMES[eff] or WEATHER_ACTIVE_NAMES.none]))
    end
  end)
end

-- needs: the addon a page is for.
local PAGES = {
  { LocKey("General"), GeneralPage },
  { LocKey("Compass Layout"), CompassPage, needs = 1 },
  { LocKey("Compass Colors"), CompassColorPage, needs = 1 },
  { LocKey("Radar Colors"), RadarPage, needs = 4 },
  { LocKey("Weather"), WeatherPage },
}

local function BuildSettings(f)
  local pages, tabs, names, current = {}, nil, {}, 1
  local missing = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  missing:SetPoint("TOPLEFT", MX, -HEIGHT + 64); missing:SetWidth(MW); missing:SetJustifyH("LEFT"); missing:SetTextColor(1, 0.7, 0.3)
  local function show(i)
    current = i
    for n, page in ipairs(pages) do page:SetShown(n == i) end
    for n, tab in ipairs(tabs) do tab:SetEnabled(n ~= i) end
    local needs = PAGES[i].needs and ns.ADDONS[PAGES[i].needs]
    missing:SetText(needs and not ns.Client(needs.id) and format(L["%s is not running, so these settings have no effect here. They are saved with the theme."], needs.title) or "")
  end
  for i, p in ipairs(PAGES) do names[i] = p[1] end
  tabs = W.Tabs(f, names, MX, -36, MW, show)
  for i, p in ipairs(PAGES) do
    local page = CreateFrame("Frame", nil, f)
    page:SetPoint("TOPLEFT", MX, -72); page:SetSize(MW, HEIGHT - 140)
    p[2](page)
    pages[i] = page
  end
  W.OnRefresh(function() show(current) end)
end

-- Right: the picture and the addons -----------------------------------------------------------------------------------

local RX, RW = 640, 306

local function BuildUse(f)
  W.Header(f, "Preview", RX, -40, RW)
  ns.BuildPreview(f, RX, -68, RW)
  local y = -424
  W.Header(f, "Use This Theme In", RX, y, RW)
  y = y - 28
  for _, a in ipairs(ns.ADDONS) do
    local title = W.Label(f, "", RX, y - 5, "GameFontHighlightSmall"); title:SetText(a.title)
    W.Fit(title, 128)
    local now = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    now:SetPoint("TOPLEFT", RX + 134, y - 5); now:SetWidth(104); now:SetJustifyH("LEFT"); now:SetWordWrap(false)
    local use = W.Button(f, "Use", RX + RW - 62, y, 62, function()
      Leave(function()
        Draft.Load(Draft.id)
        local c = ns.Client(a.id)
        c.Set(Draft.id)
        W.Refresh()
      end)
    end)
    W.Tip(use, function() return a.title end, function()
      if not ns.Client(a.id) then return L["This addon is not installed or not switched on."] end
      if Kit.Linked() then return L["All Grand addons match now, so they change together. Use the button below, or turn matching off."] end
      return L["Puts the theme you are editing on this addon."]
    end, "ANCHOR_LEFT")
    W.OnRefresh(function()
      local c = ns.Client(a.id)
      local id = c and c.Get()
      use:SetEnabled(c ~= nil and not Kit.Linked() and Draft.id ~= Kit.LIVE and id ~= Draft.id)
      now:SetText(not c and L["Not installed"] or id and (Kit.SavedName(id) or Kit.Label(id)) or L["Its own look"])
      now:SetTextColor(0.6, 0.6, 0.6)
      local v = c and 1 or 0.5
      title:SetTextColor(v, v, v)
    end)
    y = y - 23
  end
  local all = W.Button(f, "Use In All", RX, y - 2, RW, function()
    Leave(function()
      Draft.Load(Draft.id)
      ns.UseInAll(Draft.id)
      W.Refresh()
    end)
  end)
  W.Tip(all, "Use In All", "Puts this theme on every Grand addon you have.", "ANCHOR_LEFT")
  W.OnRefresh(function() all:SetEnabled(Draft.id ~= Kit.LIVE) end)
  W.Tip(W.Check(f, "Match All Grand Addons", RX, y - 30, Kit.Linked, function(on)
    Kit.SetLinked(on, ns.SharedId())
    W.Refresh()
  end, RW), "Match All Grand Addons", Kit.LinkHelp, "ANCHOR_LEFT")
  W.Tip(W.Check(f, "Grand Minimap Button", RX, y - 54, Kit.HubShown, function(on)
    Kit.SetHubShown(on)
    W.Refresh()
  end, RW), "Grand Minimap Button", Kit.HubHelp, "ANCHOR_LEFT")
end

-- The window itself ----------------------------------------------------------------------------------------------------

local function Build()
  local f = CreateFrame("Frame", "GrandCreatorKitWindow", UIParent)
  window = f
  f:SetSize(WIDTH, HEIGHT); f:SetPoint("CENTER"); f:SetFrameStrata("DIALOG"); f:SetToplevel(true)
  f:EnableMouse(true); f:SetMovable(true); f:SetClampedToScreen(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()
  W.Box(f, 0.05, 0.05, 0.06, 0.97)
  tinsert(UISpecialFrames, "GrandCreatorKitWindow") -- Esc closes it
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 14, -12); title:SetText(ns.NAME)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)
  close:SetScript("OnClick", function() f:Hide() end)
  W.Label(f, "Language", RX, -14, "GameFontNormalSmall", 76)
  W.Tip(W.Dropdown(f, RX + 80, -10, 186, ns.LanguageLabel, function()
    local out = ns.LanguageList()
    for _, it in ipairs(out) do it.selected = it.value == (ns.db.language or "auto") end
    return out
  end, ns.SetLanguage, 180), "Language", "The language of Grand Creator Kit's own texts. Automatic follows the game client.")

  BuildThemes(f)
  BuildSettings(f)
  BuildUse(f)

  -- the bottom bar
  local y = -HEIGHT + 34
  local status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  status:SetPoint("TOPLEFT", 14, y - 5); status:SetWidth(190); status:SetJustifyH("LEFT"); status:SetWordWrap(false)
  local save = W.Button(f, "Save", MX, y, 84, function()
    if Draft.Name() then Draft.Save(Draft.Name()) else SaveAs() end
  end)
  W.Tip(save, "Save", function()
    return Draft.Name() and L["Saves your changes. Addons that use this theme show them at once."]
      or L["Built-in themes stay as they are, so this saves your version as a new theme."]
  end, "ANCHOR_TOP")
  W.Tip(W.Button(f, "Save As...", MX + 88, y, 84, SaveAs), "Save As...", "Saves what you see as a new theme.", "ANCHOR_TOP")
  local undo = W.Button(f, "Undo Changes", MX + 176, y, 110, function() Draft.Load(Draft.id) end)
  W.Tip(undo, "Undo Changes", "Goes back to the theme as it was last saved.", "ANCHOR_TOP")
  W.Tip(W.Button(f, "Setup", MX + 292, y, 108, function()
    if ns.Install and ns.Install.Open then ns.Install.Open() end
  end), "Setup", "Opens the setup wizard for themes, options, and ambient weather.", "ANCHOR_TOP")
  W.Tip(W.Check(f, "Live Preview In The Game", RX, y - 2, function() return ns.db.live end, function(v)
    ns.db.live = v
    Draft.Notify()
  end, RW), "Live Preview In The Game", "Shows your changes on the addons while you edit. They go back to their own themes when you close this window or save.", "ANCHOR_TOP")
  W.OnRefresh(function()
    status:SetText(DraftLabel())
    save:SetEnabled(Draft.changed)
    undo:SetEnabled(Draft.changed and Draft.id ~= Kit.LIVE)
    if Draft.theme then
      local flat = Kit.Flat(Draft.theme)
      Kit.ApplyScanlines(f, flat, { inset = 1, height = HEIGHT, layer = "BACKGROUND", sublevel = 0, alphaScale = 0.50 })
      Kit.ApplyCornerOrnaments(f, flat, { size = 12, thickness = 1.5, inset = 4, alpha = 0.75 })
    end
  end)

  f:SetScript("OnShow", Draft.Notify)
  f:SetScript("OnHide", function() W.CloseAsk(); Draft.Notify() end)
  Kit.RegisterWeatherBox("creator", f, { insetX = 6, topOffset = 0, priority = 5 })
end

-- Ensures Draft.theme is loaded before reading or toggling draft-level visual switches outside the window.
local function EnsureDraftLoaded()
  if not Draft.theme then Draft.Load(ns.SharedId()) end
end

-- Publishes Grand Creator Kit's boolean toggles into the shared GrandThemeLink.settings registry (idempotent on locale change).
function ns.RegisterCreatorSettings()
  Kit.RegisterSettings("GrandCreatorKit", {
    {
      id = "creator.matchAll",
      label = L["Match All Grand Addons"],
      get = Kit.Linked,
      set = function(v) Kit.SetLinked(v, ns.SharedId()); W.Refresh() end,
      combatSafe = true,
      keywords = "theme link sync match grand addons",
    },
    {
      id = "creator.hub",
      label = L["Grand Minimap Button"],
      get = Kit.HubShown,
      set = function(v) Kit.SetHubShown(v); W.Refresh() end,
      combatSafe = true,
      keywords = "minimap hub button icon",
    },
    {
      id = "creator.livePreview",
      label = L["Live Preview In The Game"],
      get = function() return ns.db and ns.db.live == true end,
      set = function(v) if ns.db then ns.db.live = v and true or false; Draft.Notify(); W.Refresh() end end,
      combatSafe = true,
      keywords = "theme preview draft live",
    },
    {
      id = "creator.scanlines",
      label = L["Scanlines"],
      get = function() if Draft.theme then return Draft.Scanlines() end return Kit.Palette(ns.SharedId()).scanlines end,
      set = function(v) EnsureDraftLoaded(); Draft.SetScanlines(v); W.Refresh() end,
      combatSafe = true,
      keywords = "theme scanlines crt lines",
    },
    {
      id = "creator.scanlineScroll",
      label = L["Scroll Scanlines"],
      get = function() if Draft.theme then return Draft.ScanlineScroll() end return Kit.Palette(ns.SharedId()).scanlineScroll end,
      set = function(v) EnsureDraftLoaded(); Draft.SetScanlineScroll(v); W.Refresh() end,
      combatSafe = true,
      keywords = "theme scanlines scroll animate drift crt",
    },
    {
      id = "creator.cornerOrnaments",
      label = L["Corner Ornaments"],
      get = function() if Draft.theme then return Draft.CornerOrnaments() end return Kit.Palette(ns.SharedId()).cornerOrnaments end,
      set = function(v) EnsureDraftLoaded(); Draft.SetCornerOrnaments(v); W.Refresh() end,
      combatSafe = true,
      keywords = "theme corners brackets ornaments decor",
    },
    {
      id = "creator.radarScanlines",
      label = L["Overlay Map Scanlines"],
      get = function() if Draft.theme then return Draft.RadarScanlines() end return Kit.Palette(ns.SharedId()).radarScanlines end,
      set = function(v) EnsureDraftLoaded(); Draft.SetRadarScanlines(v); W.Refresh() end,
      combatSafe = true,
      keywords = "radar overlay scanlines map",
    },
    {
      id = "creator.weatherPauseCombat",
      label = L["Weather: Pause in Combat"],
      get = ns.Weather.PauseCombat,
      set = function(v) ns.Weather.SetPauseCombat(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather combat pause snow cinders",
    },
    {
      id = "creator.weatherIncludeGameUI",
      label = L["Weather: Include Game & Other UI"],
      get = ns.Weather.IncludeGameUI,
      set = function(v) ns.Weather.SetIncludeGameUI(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather game ui chat action bars quest tracker minimap unit frames bags windows snow",
    },
    {
      id = "creator.weatherTowns",
      label = L["Weather: Snow in Towns"],
      get = ns.Weather.SnowInTowns,
      set = function(v) ns.Weather.SetSnowInTowns(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather snow towns cities resting capital",
    },
    {
      id = "creator.weatherDrops",
      label = L["Weather: Screen-Glass Snowdrops"],
      get = ns.Weather.ScreenDrops,
      set = function(v) ns.Weather.SetScreenDrops(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather snow drops droplets glass melt drip",
    },
    {
      id = "creator.weatherFrost",
      label = L["Weather: UI Frost & Rime"],
      get = ns.Weather.FrostEffects,
      set = function(v) ns.Weather.SetFrostEffects(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather frost rime ice icicles cold wind corners snow",
    },
    {
      id = "creator.weatherRain",
      label = L["Weather: Follow the Game's Rain"],
      get = ns.Weather.Rain,
      set = function(v) ns.Weather.SetRain(v); W.Refresh() end,
      combatSafe = true,
      keywords = "weather rain raining storm wet drops splash auto",
    },
    {
      id = "creator.weatherForceRain",
      label = L["Weather: Toggle Rain"],
      get = function() return ns.Weather.Mode() == "rain" end,
      set = function(v) ns.Weather.SetMode(v and "rain" or "auto"); W.Refresh() end,
      combatSafe = true,
      keywords = "weather rain raining storm wet ambient",
    },
    {
      id = "creator.weatherSnow",
      label = L["Weather: Toggle Snow"],
      get = function() return ns.Weather.Mode() == "snow" end,
      set = function(v) ns.Weather.SetMode(v and "snow" or "auto"); W.Refresh() end,
      combatSafe = true,
      keywords = "weather snow snowfall winter ambient particles",
    },
    {
      id = "creator.weatherCinders",
      label = L["Weather: Toggle Ashes & Cinders"],
      get = function() return ns.Weather.Mode() == "cinders" end,
      set = function(v) ns.Weather.SetMode(v and "cinders" or "auto"); W.Refresh() end,
      combatSafe = true,
      keywords = "weather ash ashes cinders embers fire volcanic ambient",
    },
  })
end
ns.OnLocaleChange(ns.RegisterCreatorSettings)

Draft.OnChange(function() if ns.IsOpen() then W.Refresh() end end)

-- Opens the window, on the theme with this id when one is given. Unsaved changes are kept. Returns nothing.
function ns.Open(id)
  if not ns.db then return end
  if not window then Build() end
  if not Draft.theme or id and not Draft.changed then Draft.Load(id or Draft.id) end
  if not window:IsShown() then window:Show() end
end

-- Opens or closes the window. Returns nothing.
function ns.Toggle()
  if ns.IsOpen() then window:Hide() else ns.Open() end
end

-- The entry in the addon list. Global because the client calls it by name.
function GrandCreatorKit_Click() ns.Toggle() end

SLASH_GRANDCREATORKIT1, SLASH_GRANDCREATORKIT2, SLASH_GRANDCREATORKIT3, SLASH_GRANDCREATORKIT4 =
  "/gcre", "/grandcreator", "/gck", "/gcreate"
SlashCmdList.GRANDCREATORKIT = function(msg)
  local cmd = type(msg) == "string" and strtrim(msg):lower() or ""
  if cmd == "setup" then
    if ns.Install and ns.Install.Open then ns.Install.Open() end
    return
  end
  ns.Toggle()
end

-- The page under Options > AddOns: a way in for players who look there first. Returns nothing.
function ns.RegisterOptions()
  if not (Settings and Settings.RegisterCanvasLayoutCategory) then return end
  local panel = CreateFrame("Frame")
  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
  title:SetPoint("TOPLEFT", 16, -16); title:SetText(ns.NAME)
  local text = W.Label(panel, "Make, edit and share themes for all Grand addons. Each addon picks its theme in its own settings.", 16, -50)
  text:SetWidth(600); text:SetWordWrap(true)
  W.Button(panel, "Open", 16, -90, 160, function() ns.Open() end)
  local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", 16, -120); note:SetText("/gcre, /grandcreator, /gck, /gcreate")
  local category = Settings.RegisterCanvasLayoutCategory(panel, ns.NAME)
  Settings.RegisterAddOnCategory(category)
end
