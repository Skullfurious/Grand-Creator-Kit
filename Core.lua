local ADDON, ns = ...

-- Saved themes, the list of Grand addons that are running, and sharing themes as text.
-- Every Grand addon reads the themes through GrandCreatorKit.Themes() (see ThemeKit.lua, which they all share).
local L, Kit = ns.L, ns.ThemeKit
local floor = math.floor

ns.version = "0.1.1"
ns.NAME = "Grand Creator Kit"

-- The Grand addons, in the order they are shown. The names are the same in every language.
ns.ADDONS = {
  { id = "GrandCompassHUD", title = "Grand Compass HUD" },
  { id = "GrandNavigator", title = "Grand Navigator" },
  { id = "GrandNotifier", title = "Grand Notifier" },
  { id = "GrandRadar", title = "Grand Radar" },
  { id = "GrandSpotlight", title = "Grand Spotlight" },
  { id = "GrandDIE", title = "Grand Dynamic Interface Events" },
}

local clients = {} -- id -> what the addon passed to Register

-- The running addon with this id, or nil.
function ns.Client(id) return clients[id] end

-- Runs fn(client) for every running addon. One failing is reported and does not stop the rest.
function ns.EachClient(fn)
  for _, a in ipairs(ns.ADDONS) do
    local c = clients[a.id]
    if c then
      local ok, err = pcall(fn, c)
      if not ok then geterrorhandler()(err) end
    end
  end
end

-- Copies the themes saved in Grand Compass HUD, from before themes were made here. Each is copied once, so one
-- deleted here stays deleted. The compass keeps its own copies untouched. Returns nothing.
local copied = false
local function CopyFromCompass()
  local compass = clients.GrandCompassHUD
  local saved = not copied and ns.db and compass and compass.Legacy() -- nil until the compass has read its settings
  if not saved then return end
  copied = true
  for name, settings in pairs(saved) do
    if not ns.db.copied[name] then
      ns.db.copied[name] = true
      if not ns.db.themes[name] then ns.db.themes[name] = Kit.FromCompass(settings) end
    end
  end
end

-- The one global: what the other Grand addons and macros may call.
GrandCreatorKit = {
  version = ns.version,
  -- The saved themes by name. The other addons only read them.
  Themes = function()
    CopyFromCompass()
    return ns.db and ns.db.themes or {}
  end,
  -- Called by each Grand addon through its ThemeKit.lua.
  Register = function(client)
    clients[client.id] = client
  end,
  -- Opens the window on the theme with this id.
  Open = function(id) ns.Open(id) end,
}

local function Defaults(db, values)
  for k, v in pairs(values) do
    if type(db[k]) ~= type(v) then db[k] = v end
  end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, name)
  if event == "PLAYER_LOGIN" then
    CopyFromCompass()
    ns.EachClient(function(c) c.Refresh() end)
    if ns.Install and ns.Install.ScheduleAutoOpen then ns.Install.ScheduleAutoOpen() end
    return
  end
  if name ~= ADDON then return end
  if type(GrandCreatorKitDB) ~= "table" then GrandCreatorKitDB = {} end
  ns.db = GrandCreatorKitDB
  Defaults(ns.db, { themes = {}, copied = {}, live = true })
  -- ns.db.weather holds the weather settings of version 0.1.1 and before. Weather is a separate addon now, Grand Dynamic Interface Events,
  -- which copies them when it first runs. They stay here untouched, so that also works long after this update.
  ns.ApplyLocale()
  if ns.RegisterCreatorSettings then ns.RegisterCreatorSettings() end
  ns.RegisterOptions()
end)

Kit.RegisterHub("creator", {
  title = "Grand Creator Kit",
  order = 50,
  open = function() ns.Open() end,
  store = function() return ns.db end,
  refresh = function() if ns.W and ns.W.Refresh then ns.W.Refresh() end end,
})

-- Concise status summary for the shared /gdebug command.
local function DebugStatus()
  local saved = 0
  if ns.db and type(ns.db.themes) == "table" then
    for _ in pairs(ns.db.themes) do saved = saved + 1 end
  end
  local clients = 0
  ns.EachClient(function() clients = clients + 1 end)
  return string.format("v%s | window=%s | savedThemes=%d | clients=%d | matchAll=%s",
    tostring(ns.version), ns.IsOpen and ns.IsOpen() and "open" or "closed", saved, clients, Kit.Linked() and "on" or "off")
end

-- Detailed chat breakdown for /gdebug creator.
local function DebugDetail()
  local names, themes = {}, {}
  ns.EachClient(function(c) names[#names + 1] = c.title or c.id end)
  if ns.db and type(ns.db.themes) == "table" then
    for k in pairs(ns.db.themes) do themes[#themes + 1] = tostring(k) end
    table.sort(themes)
  end
  local chat = DEFAULT_CHAT_FRAME
  local function say(s)
    if chat and chat.AddMessage then pcall(chat.AddMessage, chat, s) else print(s) end
  end
  say("|cffd9bf4d[Grand Creator Kit]|r " .. DebugStatus())
  say("  clients: " .. (#names > 0 and table.concat(names, ", ") or "none")
    .. " | saved: " .. (#themes > 0 and table.concat(themes, ", ") or "none"))
end

Kit.RegisterDebug("creator", {
  title = "Grand Creator Kit",
  order = 60,
  aliases = { "cre", "gcre", "kit" },
  status = DebugStatus,
  detail = DebugDetail,
})

-- Saving ------------------------------------------------------------------------------------------------------

-- True when name can be used for a new theme; otherwise false and the reason.
function ns.CheckName(name)
  if name == "" then return false, L["Enter a name."] end
  if Kit.Builtin(name) or name == Kit.LIVE then return false, L["That name belongs to a built-in theme."] end
  return true
end

-- The running addons that use the theme with this id.
local function UsersOf(id)
  local out = {}
  ns.EachClient(function(c) if c.Get() == id then out[#out + 1] = c end end)
  return out
end

-- Saves a theme under a name. Addons that use it show the new version. Returns nothing.
function ns.SaveTheme(name, theme)
  local id = Kit.SavedId(name)
  local users = UsersOf(id)
  ns.db.themes[name] = Kit.Copy(theme)
  for _, c in ipairs(users) do c.Set(id) end
  ns.EachClient(function(c) c.Refresh() end)
end

-- Gives a saved theme another name. Returns nothing.
function ns.RenameTheme(old, new)
  if old == new then return end
  local users = UsersOf(Kit.SavedId(old))
  ns.db.themes[new], ns.db.themes[old] = ns.db.themes[old], nil
  for _, c in ipairs(users) do c.Set(Kit.SavedId(new)) end
  ns.EachClient(function(c) c.Refresh() end)
end

-- Deletes a saved theme. Addons that use it keep their colors until another theme is picked. Returns nothing.
function ns.DeleteTheme(name)
  ns.db.themes[name] = nil
  ns.EachClient(function(c) c.Refresh() end)
end

-- name, or name with a number after it when it is taken.
function ns.FreeName(name)
  local try, n = name, 1
  while Kit.Builtin(try) or ns.db.themes[try] do
    n = n + 1
    try = name:sub(1, 20) .. " (" .. n .. ")"
  end
  return try
end

-- Puts the theme with this id on every running addon. Returns nothing.
function ns.UseInAll(id)
  if Kit.Linked() then return Kit.SetLinked(true, id) end
  ns.EachClient(function(c) c.Set(id) end)
end

-- The theme to match on when matching is turned on here: the one most of the running addons use now.
function ns.SharedId()
  local count, best = {}, nil
  ns.EachClient(function(c)
    local id = c.Get()
    if not id then return end
    count[id] = (count[id] or 0) + 1
    if not best or count[id] > count[best] then best = id end
  end)
  return best or Kit.DEFAULT
end

-- What a theme may hold ------------------------------------------------------------------------------------------

-- The general theme numbers a theme can set: lowest, highest and step.
ns.GENERAL_RANGES = {
  scanlineAlpha = { 0, 1, 0.05 }, scanlineSpacing = { 2, 16, 1 }, scanlineSpeed = { 0.5, 20, 0.5 },
}
-- The Grand Compass HUD numbers a theme can set: lowest, highest and step.
ns.RANGES = {
  bgOpacity = { 0, 1, 0.05 }, height = { 20, 80, 1 }, span = { 60, 360, 10 }, fontSize = { 8, 24, 1 }, fadeAmount = { 0.05, 1, 0.05 },
  outlineWidth = { 0, 2, 1 }, xpFillStrength = { 0, 1, 0.05 }, mk_size = { 10, 28, 1 }, mk_shadowAlpha = { 0, 1, 0.05 }, mk_shadowDist = { 0, 4, 0.5 },
}
-- The choices of the ones that are a word.
ns.CHOICES = {
  bgMode = { "gradient", "solid" }, markerStyle = { "short", "notch" },
  xpFillStyle = { "fadeCenter", "fadeBottom", "fadeTop", "band", "full" }, xpFillMode = { "left", "edges", "center", "up", "down" },
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function CleanColor(c, alpha)
  if type(c) ~= "table" then return nil end
  local out = {}
  for i = 1, alpha and 4 or 3 do
    if type(c[i]) ~= "number" then return nil end
    out[i] = clamp(c[i], 0, 1)
  end
  return out
end

-- A copy of theme holding only known settings with sensible values, or nil when it is not a theme.
function ns.Clean(theme)
  if type(theme) ~= "table" then return nil end
  local out = {}
  for _, k in ipairs({ "bg", "accent", "text", "north", "xp" }) do
    out[k] = CleanColor(theme[k])
    if not out[k] then return nil end
  end
  for _, k in ipairs({ "marker", "icon", "edge", "scanlineColor" }) do out[k] = CleanColor(theme[k]) end
  if type(theme.alpha) == "number" then out.alpha = clamp(theme.alpha, 0, 1) end
  if theme.flat == true then out.flat = true end
  if type(theme.scanlines) == "boolean" then out.scanlines = theme.scanlines end
  if type(theme.scanlineAlpha) == "number" then out.scanlineAlpha = clamp(theme.scanlineAlpha, ns.GENERAL_RANGES.scanlineAlpha[1], ns.GENERAL_RANGES.scanlineAlpha[2]) end
  if type(theme.scanlineSpacing) == "number" then
    out.scanlineSpacing = floor(clamp(theme.scanlineSpacing, ns.GENERAL_RANGES.scanlineSpacing[1], ns.GENERAL_RANGES.scanlineSpacing[2]) + 0.5)
  end
  if type(theme.scanlineScroll) == "boolean" then out.scanlineScroll = theme.scanlineScroll end
  if type(theme.scanlineSpeed) == "number" then
    local r = ns.GENERAL_RANGES.scanlineSpeed
    out.scanlineSpeed = floor(clamp(theme.scanlineSpeed, r[1], r[2]) / r[3] + 0.5) * r[3]
  end
  if type(theme.cornerOrnaments) == "boolean" then out.cornerOrnaments = theme.cornerOrnaments end
  local own = {}
  for k, v in pairs(type(theme.compass) == "table" and theme.compass or {}) do
    local default, range, choices = Kit.COMPASS[k], ns.RANGES[k], ns.CHOICES[k]
    if range then
      if type(v) == "number" then own[k] = clamp(v, range[1], range[2]) end
    elseif choices then
      for _, c in ipairs(choices) do if c == v then own[k] = v end end
    elseif type(default) == "boolean" and type(v) == "boolean" then own[k] = v end
  end
  for _, k in ipairs(Kit.COMPASS_COLORS) do own[k] = CleanColor(type(theme.compass) == "table" and theme.compass[k], true) end
  if next(own) then out.compass = own end
  local radar = {}
  for _, k in ipairs(Kit.RADAR) do radar[k] = CleanColor(type(theme.radar) == "table" and theme.radar[k]) end
  if type(theme.radar) == "table" and type(theme.radar.scanlines) == "boolean" then radar.scanlines = theme.radar.scanlines end
  if next(radar) then out.radar = radar end
  return out
end

-- Sharing --------------------------------------------------------------------------------------------------------
-- A theme code is text: a prefix followed by a base64 copy of the theme. It is read back with a small parser of our
-- own (nothing in a pasted code is ever run as Lua), and only known settings with sensible values are taken from it.
local PREFIX = "GRAND-THEME:1:"
local COMPASS_PREFIXES = { "GCH-THEME:1:", "CHUD-THEME:1:" } -- codes made in Grand Compass HUD, and before its rename

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64IDX = {}
for i = 1, #B64 do B64IDX[B64:sub(i, i)] = i - 1 end

local function Encode(s)
  local out = {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1, c2, c3, c4 = floor(n / 262144) % 64, floor(n / 4096) % 64, floor(n / 64) % 64, n % 64
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1) ..
      (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

local function Decode(s)
  s = s:gsub("[^%w%+/=]", "")
  local out = {}
  for i = 1, #s, 4 do
    local v1, v2 = B64IDX[s:sub(i, i)], B64IDX[s:sub(i + 1, i + 1)]
    if not (v1 and v2) then return nil end
    local v3, v4 = B64IDX[s:sub(i + 2, i + 2)], B64IDX[s:sub(i + 3, i + 3)]
    local n = v1 * 262144 + v2 * 4096 + (v3 or 0) * 64 + (v4 or 0)
    out[#out + 1] = string.char(floor(n / 65536) % 256)
    if v3 then out[#out + 1] = string.char(floor(n / 256) % 256) end
    if v4 then out[#out + 1] = string.char(n % 256) end
  end
  return table.concat(out)
end

-- Values are written as: n<number>; b1 or b0; s<length>:<text>; t<count>; followed by that many key/value pairs.
local function Write(v, out)
  local t = type(v)
  if t == "number" then out[#out + 1] = "n" .. string.format("%.6g", v) .. ";"
  elseif t == "boolean" then out[#out + 1] = v and "b1" or "b0"
  elseif t == "string" then out[#out + 1] = "s" .. #v .. ":" .. v
  elseif t == "table" then
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
    out[#out + 1] = "t" .. #keys .. ";"
    for _, k in ipairs(keys) do Write(k, out); Write(v[k], out) end
  end
end

-- Reads one value starting at position i. Returns the value and the next position, or nil on malformed input.
local function Read(s, i, depth)
  if depth > 4 or type(i) ~= "number" then return nil end
  local c = s:sub(i, i)
  if c == "n" then
    local num, e = s:match("^([%-%+%d%.eE]+);()", i + 1)
    num = tonumber(num)
    if not num or num ~= num or num == math.huge or num == -math.huge then return nil end
    return num, e
  elseif c == "b" then
    local d = s:sub(i + 1, i + 1)
    if d == "1" then return true, i + 2 elseif d == "0" then return false, i + 2 end
    return nil
  elseif c == "s" then
    local len, e = s:match("^(%d+):()", i + 1)
    len = tonumber(len)
    if not len or len > 200 or e + len - 1 > #s then return nil end
    return s:sub(e, e + len - 1), e + len
  elseif c == "t" then
    local count, e = s:match("^(%d+);()", i + 1)
    count = tonumber(count)
    if not count or count > 200 then return nil end
    local tbl = {}
    for _ = 1, count do
      local k, v
      k, e = Read(s, e, depth + 1); if k == nil then return nil end
      v, e = Read(s, e, depth + 1); if v == nil then return nil end
      tbl[k] = v
    end
    return tbl, e
  end
  return nil
end

-- The text that shares a theme.
function ns.Export(name, theme)
  local out = {}
  Write({ name = name, data = theme }, out)
  return PREFIX .. Encode(table.concat(out))
end

-- Reads a theme code and saves it as a new theme. Fonts are left out: another player's may not exist here.
-- Returns the name it was saved under, or nil and a message.
function ns.Import(code)
  code = type(code) == "string" and code:gsub("%s", "") or ""
  if code == "" then return nil, L["Paste a theme code first."] end
  local body, old
  if code:sub(1, #PREFIX) == PREFIX then body = code:sub(#PREFIX + 1) end
  for _, p in ipairs(COMPASS_PREFIXES) do
    if code:sub(1, #p) == p then body, old = code:sub(#p + 1), true end
  end
  if not body then return nil, L["That is not a Grand theme code."] end
  local raw = Decode(body)
  local payload = raw and raw ~= "" and Read(raw, 1, 0)
  if type(payload) ~= "table" or type(payload.data) ~= "table" then return nil, L["The code is damaged or cut short."] end
  local theme = ns.Clean(old and Kit.FromCompass(payload.data) or payload.data)
  if not theme then return nil, L["That code has no usable theme settings."] end
  local name = type(payload.name) == "string" and payload.name:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", "") or ""
  if name == "" then name = "Imported" end
  name = ns.FreeName(name:sub(1, 24))
  ns.SaveTheme(name, theme)
  return name
end
