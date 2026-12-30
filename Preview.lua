local _, ns = ...

-- The picture of the draft at the right of the window: a compass bar, its XP window, an alert and a piece of radar map.
-- It is drawn here, so it shows a theme for addons that are not installed too. The bar follows the drawing rules of
-- Grand Compass HUD (GrandCompassHUD.lua: Apply, LayoutBackfill and the wave driver); keep the two in step.
local L, Kit, Draft = ns.L, ns.ThemeKit, ns.Draft
local floor, max, min, abs, sin = math.floor, math.max, math.min, math.abs, math.sin
local MEDIA = "Interface\\AddOns\\GrandCreatorKit\\media\\"

local XP, RESTED = 0.62, 0.15   -- the sample's progress and rested experience, as shares of a level
local SLICES, WAVES = 16, 12    -- bands the XP color is shaded with, and pieces of its rippling edge

local function Tex(parent, layer, sub) return parent:CreateTexture(nil, layer or "ARTWORK", nil, sub) end
local function Paint(tex, c, a) tex:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1) end
local function Many(n, parent, layer, sub)
  local out = {}
  for i = 1, n do out[i] = Tex(parent, layer, sub) end
  return out
end
-- Fills tex from color a at the left to color b at the right.
local function Across(tex, a, aAlpha, b, bAlpha)
  tex:SetColorTexture(1, 1, 1, 1)
  tex:SetGradient("HORIZONTAL", CreateColor(a[1], a[2], a[3], aAlpha), CreateColor(b[1], b[2], b[3], bAlpha))
end
local function Hide(list) for _, t in ipairs(list) do t:Hide() end end

-- The compass bar --------------------------------------------------------------------------------------------------

-- How strong each band of the XP color is, from the bottom (or the top) of the bar.
local function Bands(style, H)
  local shape
  if style == "band" then return { { 0, H * 0.4, 1 } }, { 0, H * 0.4 } end
  if style == "full" then return { { 0, H, 1 } }, { 0, H } end
  if style == "fadeCenter" then shape = function(p) return (1 - abs(p - 0.5) / 0.5) ^ 1.6 end
  else shape = function(p) return (1 - p) ^ 1.6 end end
  local out, peak = {}, 0
  for k = 1, SLICES do peak = max(peak, shape((k - 0.5) / SLICES)) end
  for k = 1, SLICES do out[k] = { (k - 1) * H / SLICES, k * H / SLICES, shape((k - 0.5) / SLICES) / peak } end
  return out, style == "fadeCenter" and { H * 0.2, H * 0.8 } or { 0, H * 0.6 }
end

-- Builds the bar, W wide, centered at y under the top of f. Returns a function that paints it.
local function BuildBar(f, W, y)
  local bar = CreateFrame("Frame", nil, f)
  bar:SetPoint("TOP", 0, y); bar:SetSize(W, 38)
  local back = Many(4, bar, "BACKGROUND")
  local fill, waves = {}, {}
  for side = 1, 2 do
    fill[side] = Many(SLICES * 3, bar, "BACKGROUND", 2)
    waves[side] = Many(WAVES, bar, "BACKGROUND", 3)
  end
  local edges, ticks, notch = Many(6, bar, "ARTWORK"), Many(73, bar, "ARTWORK"), Many(7, bar, "OVERLAY")
  local marker = Tex(bar, "OVERLAY")
  local labels = {}
  for d = -180, 165, 15 do
    local kind = d % 90 == 0 and "main" or d % 45 == 0 and "diagonal" or d % 30 == 0 and "number"
    if kind then
      local names = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [-180] = "S", [-135] = "SW", [-90] = "W", [-45] = "NW" }
      labels[#labels + 1] = { deg = d, kind = kind, key = names[d], fs = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight") }
    end
  end
  local degrees = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  local icon = Tex(f, "OVERLAY", 1); icon:SetTexture("Interface\\Minimap\\Tracking\\None")
  local shadow = Tex(f, "OVERLAY", 0); shadow:SetTexture("Interface\\Minimap\\Tracking\\None")
  local wave   -- what the ripple needs: { x, right, edge, sides, up }

  -- Puts tex between x1 and x2 from the left (side 1) or from the right (side 2), and y1 to y2 from the bottom or the top.
  local function Box(tex, side, up, x1, x2, y1, y2)
    local v, sign = up and "BOTTOM" or "TOP", up and 1 or -1
    tex:ClearAllPoints()
    if side == 1 then tex:SetPoint(v .. "LEFT", bar, v .. "LEFT", x1, sign * y1) else tex:SetPoint(v .. "RIGHT", bar, v .. "RIGHT", -x1, sign * y1) end
    tex:SetSize(max(x2 - x1, 0.01), max(y2 - y1, 0.01)); tex:Show()
  end

  local function PaintFill(C, H, fw)
    for side = 1, 2 do Hide(fill[side]); Hide(waves[side]) end
    wave = nil
    if not C("xpBar") then return end
    local mode, c = C("xpFillMode"), C("xpColor")
    local x1, x2, sides, right, vertical = 0, W * XP, 1, true, false
    if mode == "edges" then x2, sides = W / 2 * XP, 2
    elseif mode == "center" then x1, x2, sides, right = W / 2 * (1 - XP), W / 2, 2, false
    elseif mode == "up" or mode == "down" then x2, vertical = W, true end
    local style = C("xpFillStyle")
    local bands, edge = Bands(style, H)
    local up = style ~= "fadeTop"
    if vertical then
      up = mode == "up"
      bands = { { 0, H * XP, 1 }, { H * XP - 2, H * XP, 2.4 } }
    end
    local strength = c[4] * C("xpFillStrength")
    local function alpha(x) return fw > 0 and max(0, min(1, min(x, W - x) / fw)) or 1 end
    for side = 1, sides do
      local n = 0
      for _, band in ipairs(bands) do
        for _, zone in ipairs({ { 0, fw }, { fw, W - fw }, { W - fw, W } }) do
          local a, b = max(x1, zone[1]), min(x2, zone[2])
          if b > a then
            n = n + 1
            local tex = fill[side][n]
            local from, to = min(1, strength * band[3] * alpha(a)), min(1, strength * band[3] * alpha(b))
            if side == 2 then from, to = to, from end
            Across(tex, c, from, c, to)
            Box(tex, side, up, a, b, band[1], band[2])
          end
        end
      end
      if not vertical then
        local x = right and x2 or x1
        for _, tex in ipairs(waves[side]) do Paint(tex, c, min(1, strength * 2.2 * alpha(x))) end
        wave = { x = x, right = right, edge = edge, sides = sides, up = up, still = not C("xpWave") }
      end
    end
  end

  -- Moves the leading edge of the XP color, t seconds after the start.
  local function Ripple(t)
    if not wave then return end
    local step = (wave.edge[2] - wave.edge[1]) / WAVES
    for side = 1, wave.sides do
      for k, tex in ipairs(waves[side]) do
        local off = wave.still and 0 or sin(t * 2.4 + k * 0.85) + 0.5 * sin(t * 4.1 - k * 1.7)
        local x = max(0, wave.x + off - (wave.right and 2 or 0))
        Box(tex, side, wave.up, x, x + 2, wave.edge[1] + (k - 1) * step, wave.edge[1] + k * step)
      end
    end
  end

  local function PaintBar(C, Font, flat)
    local H = C("height")
    bar:SetHeight(H)
    local half, F = W / 2, C("fadeEdges") and max(0.02, min(1, C("fadeAmount"))) or 0
    local fw, op = half * F, C("bgOpacity")
    local function fadeAt(x) return fw > 0 and max(0, min(1, (half - abs(x)) / fw)) or (abs(x) <= half and 1 or 0) end

    -- the background: center to edge color, going clear over the faded ends
    local center, edge = C("bgCenter"), C("bgEdge")
    if C("bgMode") == "solid" then center = C("bgSolid"); edge = center end
    local mid = {}
    for i = 1, 4 do mid[i] = center[i] + (edge[i] - center[i]) * (1 - F) end
    Across(back[1], edge, F > 0 and 0 or edge[4] * op, mid, mid[4] * op); Box(back[1], 1, true, 0, fw, 0, H)
    Across(back[2], mid, mid[4] * op, center, center[4] * op); Box(back[2], 1, true, fw, half, 0, H)
    Across(back[3], center, center[4] * op, mid, mid[4] * op); Box(back[3], 2, true, fw, half, 0, H)
    Across(back[4], mid, mid[4] * op, edge, F > 0 and 0 or edge[4] * op); Box(back[4], 2, true, 0, fw, 0, H)
    Kit.ApplyScanlines(bar, flat, { inset = 0, height = H, layer = "BACKGROUND", sublevel = 1, alphaScale = center[4] * op })
    PaintFill(C, H, fw)

    Hide(edges)
    if C("edgeLines") then
      local c = C("edgeColor")
      local ew = max(1, half * (C("fadeEdges") and max(0.15, min(1, C("fadeAmount"))) or 0.3))
      for i, up in ipairs({ true, false }) do
        local n = (i - 1) * 3
        Across(edges[n + 1], c, 0, c, c[4]); Box(edges[n + 1], 1, up, 0, ew, 0, 1)
        Paint(edges[n + 2], c); Box(edges[n + 2], 1, up, ew, W - ew, 0, 1)
        Across(edges[n + 3], c, c[4], c, 0); Box(edges[n + 3], 2, up, 0, ew, 0, 1)
      end
    end

    -- ticks, letters and numbers, as far apart as the visible degrees put them
    local flip, perDegree = C("flipTicks"), W / C("span")
    local side = flip and "TOP" or "BOTTOM"
    Hide(ticks)
    if C("showTicks") then
      local c, n = C("tickColor"), 0
      for d = -180, 180, 5 do
        local x = d * perDegree
        n = n + 1
        if abs(x) <= half then
          local tex = ticks[n]
          Paint(tex, c, c[4] * fadeAt(x))
          tex:ClearAllPoints(); tex:SetPoint(side, bar, side, x, 0)
          tex:SetSize(1, H * (d % 15 == 0 and 0.30 or 0.15)); tex:Show()
        end
      end
    end
    local size, outline = C("fontSize"), C("outlineWidth")
    local flags = outline > 1 and "THICKOUTLINE" or outline > 0 and "OUTLINE" or ""
    local inside = C("showDegrees") and C("degreeInline")
    local diagonals, numbers = C("showIntercardinals"), C("showNumbers")
    for _, l in ipairs(labels) do
      local c = C(l.deg == 0 and "northColor" or l.kind == "main" and "cardinalColor" or "textColor")
      Font(l.fs, max(6, size + (l.kind == "main" and 4 or l.kind == "number" and -3 or 0)), flags)
      l.fs:SetText(l.key and L[l.key] or tostring(l.deg % 360))
      l.fs:SetTextColor(c[1], c[2], c[3])
      local x = l.deg * perDegree
      l.fs:ClearAllPoints(); l.fs:SetPoint("CENTER", bar, "CENTER", x, (inside and 0 or H * 0.08) * (flip and -1 or 1))
      l.fs:SetAlpha(c[4] * fadeAt(x))
      local fits = l.kind ~= "number" or not diagonals or 15 * perDegree >= size * 2.4 -- a number too close to a letter is left out
      l.fs:SetShown(abs(x) < half and fits and (l.kind == "main" or l.kind == "diagonal" and diagonals or l.kind == "number" and numbers))
    end

    -- the center marker: a short line, or a triangle of one pixel rows that narrows to a point
    Hide(notch)
    local mc = C("markerColor")
    marker:SetShown(C("markerStyle") ~= "notch")
    Paint(marker, mc)
    marker:ClearAllPoints(); marker:SetPoint(side, bar, side); marker:SetSize(2, H * 0.34)
    if C("markerStyle") == "notch" then
      local n = max(3, min(7, floor(H * 0.18 + 0.5)))
      for r = 1, n do
        local tex = notch[r]
        Paint(tex, mc)
        tex:ClearAllPoints(); tex:SetPoint(side, bar, side, 0, flip and -(r - 1) or r - 1)
        tex:SetSize(2 * (n - r) + 1, 1); tex:Show()
      end
    end

    local dc = C("degreeColor")
    Font(degrees, max(6, inside and size - 3 or size), flags)
    degrees:SetText("0\194\176"); degrees:SetTextColor(dc[1], dc[2], dc[3], dc[4])
    degrees:ClearAllPoints()
    if inside then degrees:SetPoint(flip and "BOTTOM" or "TOP", bar, flip and "BOTTOM" or "TOP", 0, flip and 2 or -2)
    else degrees:SetPoint("TOP", bar, "BOTTOM", 0, -2) end
    degrees:SetShown(C("showDegrees"))

    local s, tint, far = C("mk_size"), C("mk_color"), C("mk_shadowDist")
    icon:SetSize(s, s); icon:ClearAllPoints(); icon:SetPoint("TOP", bar, "BOTTOM", W * 0.32, -1)
    icon:SetVertexColor(tint[1], tint[2], tint[3], tint[4])
    shadow:SetSize(s, s); shadow:ClearAllPoints(); shadow:SetPoint("CENTER", icon, "CENTER", far, -far)
    shadow:SetVertexColor(0, 0, 0, C("mk_shadowAlpha"))
  end
  return PaintBar, Ripple
end

-- The XP window ------------------------------------------------------------------------------------------------------

local function BuildTip(f, y)
  local W, PAD = 240, 14
  local BAR = W - PAD * 2
  local t = CreateFrame("Frame", nil, f)
  t:SetPoint("TOP", 0, y); t:SetSize(W, 107)
  local glow = Tex(t, "BACKGROUND", -8); glow:SetTexture(MEDIA .. "glow.tga")
  glow:SetPoint("TOPLEFT", -14, 14); glow:SetPoint("BOTTOMRIGHT", 14, -14)
  local back = Tex(t, "BACKGROUND"); back:SetAllPoints()
  local lines = Many(4, t, "BORDER")
  for i, p in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
    lines[i]:SetPoint(p[1]); lines[i]:SetPoint(p[2])
    if i < 3 then lines[i]:SetHeight(1) else lines[i]:SetWidth(1) end
  end
  local corners = Many(4, t, "OVERLAY")
  for i, p in ipairs({ { "TOPLEFT", 4, -4, 0, 1, 0, 1 }, { "TOPRIGHT", -4, -4, 1, 0, 0, 1 }, { "BOTTOMLEFT", 4, 4, 0, 1, 1, 0 }, { "BOTTOMRIGHT", -4, 4, 1, 0, 1, 0 } }) do
    corners[i]:SetTexture(MEDIA .. "bracket.tga"); corners[i]:SetSize(14, 14)
    corners[i]:SetPoint(p[1], p[2], p[3]); corners[i]:SetTexCoord(p[4], p[5], p[6], p[7])
  end
  local function text(point, x, ty, justify)
    local fs = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint(point, t, justify == "RIGHT" and "TOPRIGHT" or "TOPLEFT", x, ty); fs:SetJustifyH(justify or "LEFT")
    return fs
  end
  local title = text("LEFT", PAD, -19)
  local ring, star = Tex(t), Tex(t, "ARTWORK", 1)
  ring:SetTexture(MEDIA .. "ring.tga"); ring:SetBlendMode("ADD"); ring:SetSize(26, 26); ring:SetPoint("CENTER", t, "TOPRIGHT", -20, -19)
  star:SetTexture("Interface\\Cooldown\\star4"); star:SetBlendMode("ADD"); star:SetSize(15, 15); star:SetPoint("CENTER", t, "TOPRIGHT", -20, -19)
  local percent = text("RIGHT", -41, -19, "RIGHT")
  local track, fill, rested = Tex(t), Tex(t, "ARTWORK", 1), Tex(t, "ARTWORK", 1)
  track:SetPoint("TOPLEFT", PAD, -34); track:SetSize(BAR, 6)
  fill:SetPoint("TOPLEFT", track); fill:SetSize(BAR * XP, 6)
  rested:SetPoint("TOPLEFT", fill, "TOPRIGHT"); rested:SetSize(BAR * RESTED, 6)
  local shimmer = Tex(t, "OVERLAY"); shimmer:SetTexture(MEDIA .. "shimmer.tga"); shimmer:SetBlendMode("ADD"); shimmer:SetSize(12, 6)
  local rows = {}
  for i = 1, 3 do rows[i] = { text("TOPLEFT", PAD, -50 - (i - 1) * 15), text("TOPRIGHT", -PAD, -50 - (i - 1) * 15, "RIGHT") } end

  local function PaintTip(C, Font, settings, flat)
    t:SetShown(C("xpBar"))
    local K = Kit.TipColors(settings)
    local bg = C("bgMode") == "solid" and C("bgSolid") or C("bgCenter")
    Paint(back, K.bg, max(0.88, min(1, bg[4] * C("bgOpacity"))))
    Kit.ApplyScanlines(t, flat, { height = 107, insetX = 2, insetY = 1, layer = "BACKGROUND", sublevel = 2 })
    for _, line in ipairs(lines) do Paint(line, K.edge, 0.9) end
    glow:SetVertexColor(K.accent[1], K.accent[2], K.accent[3], 0.5)
    local showCorners = flat.cornerOrnaments ~= false
    for _, tex in ipairs(corners) do tex:SetShown(showCorners); tex:SetVertexColor(K.accent[1], K.accent[2], K.accent[3], 0.8) end
    for _, tex in ipairs({ ring, star }) do tex:SetVertexColor(K.accent[1], K.accent[2], K.accent[3], 0.9) end
    local size = min(C("fontSize"), 18) -- larger letters would not fit the picture
    Font(title, size + 2, ""); title:SetText(string.format(L["Level %d"], 24)); title:SetTextColor(K.title[1], K.title[2], K.title[3])
    Font(percent, size, ""); percent:SetText("62.0%"); percent:SetTextColor(K.text[1], K.text[2], K.text[3], 0.85)
    local c = Kit.Readable(C("xpColor"), K.bg, 3)
    track:SetColorTexture(0, 0, 0, 0.55)
    fill:SetColorTexture(min(1, c[1] * 1.3 + 0.1), min(1, c[2] * 1.3 + 0.1), min(1, c[3] * 1.3 + 0.1), 1)
    Paint(rested, K.rest, 0.85)
    local mute = Kit.Readable({ K.text[1] * 0.65, K.text[2] * 0.65, K.text[3] * 0.65 }, K.bg, 3.5)
    for i, r in ipairs({ { L["XP"], "15,500 / 25,000", K.text }, { L["Remaining"], "9,500", K.good }, { L["Rested"], "3,750 (15.0%)", K.rest } }) do
      for n = 1, 2 do Font(rows[i][n], max(6, size - 1), ""); rows[i][n]:SetText(r[n]) end
      rows[i][1]:SetTextColor(mute[1], mute[2], mute[3]); rows[i][2]:SetTextColor(r[3][1], r[3][2], r[3][3])
    end
  end

  -- Turns the star and ring and moves the shine over the rested part.
  local function Move(time)
    if star.SetRotation then star:SetRotation(time * 2.5); ring:SetRotation(-time * 3) end
    local x = (time * 0.55 % 1.6) / 1.6 * (BAR * RESTED + 12) - 12
    shimmer:ClearAllPoints(); shimmer:SetPoint("LEFT", rested, "LEFT", max(0, min(x, BAR * RESTED - 12)), 0)
  end
  return PaintTip, Move
end

-- The alert and the radar ----------------------------------------------------------------------------------------------

local function BuildAlert(f, W, y)
  local a = CreateFrame("Frame", nil, f)
  a:SetPoint("TOP", 0, y); a:SetSize(W, 44)
  local plate = Tex(a, "BACKGROUND"); plate:SetAllPoints()
  local lines = Many(2, a)
  for i, side in ipairs({ "TOP", "BOTTOM" }) do
    lines[i]:SetPoint(side .. "LEFT"); lines[i]:SetPoint(side .. "RIGHT"); lines[i]:SetHeight(1)
  end
  local title = a:CreateFontString(nil, "OVERLAY", "GameFontNormal"); title:SetPoint("TOPLEFT", 10, -7)
  local body = a:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); body:SetPoint("TOPLEFT", 10, -25)
  return function(flat, Font)
    Paint(plate, flat.bg, flat.alpha or 0.9)
    Kit.ApplyScanlines(a, flat, { height = 44, inset = 1, layer = "BACKGROUND", sublevel = 1 })
    Kit.ApplyCornerOrnaments(a, flat, { size = 8, thickness = 1.5, inset = 3, alpha = 0.85 })
    for _, line in ipairs(lines) do Paint(line, flat.edge or flat.accent, 0.9) end
    Font(title, 13, ""); Font(body, 11, "")
    title:SetText(L["An Alert"]); body:SetText(L["Text in this theme"])
    title:SetTextColor(flat.accent[1], flat.accent[2], flat.accent[3]); body:SetTextColor(flat.text[1], flat.text[2], flat.text[3])
    for _, fs in ipairs({ title, body }) do
      fs:SetShadowOffset(1, -1); fs:SetShadowColor(0, 0, 0, flat.outline and 1 or 0)
    end
  end
end

-- The walls of a house, a road, contour lines and a route.
local function BuildMap(f, w, y)
  local map = CreateFrame("Frame", nil, f)
  map:SetPoint("TOP", 0, y); map:SetSize(w, 70)
  local back = Tex(map, "BACKGROUND"); back:SetAllPoints()
  local ground = Tex(map, "BACKGROUND", 1); ground:SetPoint("TOPRIGHT"); ground:SetSize(w * 0.12, 26) -- a patch that cannot be walked on
  local lines, dots = {}, {}
  for i, s in ipairs({ { "contour", 0, 10, 0.35 * w, 26 }, { "contour", 0, 22, 0.30 * w, 40 }, { "road", 0, 54, w, 38 }, { "road", 0, 46, w, 30 },
    { "wall", 0.55 * w, 10, 0.80 * w, 10 }, { "wall", 0.80 * w, 10, 0.80 * w, 27 }, { "wall", 0.55 * w, 10, 0.55 * w, 27 }, { "wall", 0.55 * w, 27, 0.64 * w, 27 },
    { "wall", 0.71 * w, 27, 0.80 * w, 27 }, { "route", 0.20 * w, 58, 0.45 * w, 43 }, { "route", 0.45 * w, 43, 0.675 * w, 37 }, { "route", 0.675 * w, 37, 0.675 * w, 19 } }) do
    local line = map:CreateLine(nil, "ARTWORK")
    line:SetThickness(s[1] == "route" and 3 or 1.5)
    line:SetStartPoint("TOPLEFT", map, s[2], -s[3]); line:SetEndPoint("TOPLEFT", map, s[4], -s[5])
    lines[i] = { line, s[1] }
  end
  for i, d in ipairs({ { "quest", 0.675 * w, 18, 7 }, { "arrow", 0.20 * w, 58, 8 }, { "service", 0.90 * w, 52, 6 } }) do
    local tex = Tex(map, "OVERLAY")
    tex:SetSize(d[4], d[4]); tex:SetPoint("CENTER", map, "TOPLEFT", d[2], -d[3])
    dots[i] = { tex, d[1] }
  end
  return function(flat)
    local r = Kit.RadarColors(flat)
    Paint(back, r.backdrop, 0.55); Paint(ground, r.fill, 0.7)
    Kit.ApplyScanlines(map, flat, { enabled = flat.radarScanlines, height = 70, inset = 1, layer = "BACKGROUND", sublevel = 2 })
    Kit.ApplyCornerOrnaments(map, flat, { size = 8, thickness = 1.5, inset = 3, alpha = 0.80 })
    for _, l in ipairs(lines) do Paint(l[1], r[l[2]], 1) end
    for _, d in ipairs(dots) do Paint(d[1], r[d[2]], 1) end
  end
end

-- Builds the picture at x, y of parent. Returns nothing.
function ns.BuildPreview(parent, x, y, width)
  local f = CreateFrame("Frame", nil, parent)
  f:SetPoint("TOPLEFT", x, y); f:SetSize(width, 348)
  local world = Tex(f, "BACKGROUND", -8); world:SetAllPoints(); world:SetColorTexture(0.30, 0.38, 0.30, 1) -- stands in for the game world
  local W = width - 24
  local PaintBar, Ripple = BuildBar(f, W, -10)
  local PaintTip, Move = BuildTip(f, -116)
  local PaintAlert = BuildAlert(f, W, -226)
  local PaintMap = BuildMap(f, W, -274)

  local function Font(fs, size, flags) ns.LocFont(fs, Draft.theme.fontPath or STANDARD_TEXT_FONT, size, flags) end
  local time, wait = 0, 0
  ns.W.OnRefresh(function()
    if not Draft.theme then return end
    local settings, flat = Kit.ToCompass(Draft.theme), Kit.Flat(Draft.theme)
    local function C(key)
      if settings[key] ~= nil then return settings[key] end
      return Kit.COMPASS[key]
    end
    if settings.bgMode == nil then settings.bgMode = Kit.COMPASS.bgMode end
    PaintBar(C, Font, flat); Ripple(time)
    PaintTip(C, Font, settings, flat)
    PaintAlert(flat, Font)
    PaintMap(flat)
  end)
  f:SetScript("OnUpdate", function(_, elapsed)
    time, wait = time + elapsed, wait + elapsed
    if wait < 0.033 then return end
    wait = 0
    Ripple(time); Move(time)
  end)
end
