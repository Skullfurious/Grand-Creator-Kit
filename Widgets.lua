local _, ns = ...

-- The controls the window is built from, in the look of the other Grand addons. Every label is an English text (the
-- translation key) and is translated here, so a change of language re-letters the open window.
local L = ns.L
local W = {}
ns.W = W

W.BORDER = { 0.6, 0.5, 0.3, 1 }
W.RULE = { 0.55, 0.42, 0.24, 0.8 }
local FIELD = { 0.08, 0.08, 0.08, 1 }

local refreshers = {}
-- Reads every control again. An error in one is reported and does not stop the rest. Returns nothing.
function W.Refresh()
  for _, f in ipairs(refreshers) do
    local ok, err = pcall(f)
    if not ok then geterrorhandler()(err) end
  end
end
function W.OnRefresh(fn) refreshers[#refreshers + 1] = fn end

local rooms = setmetatable({}, { __mode = "k" }) -- font string -> the width it has
-- Shrinks a text that is wider than its room, down to 65%. Returns fs.
function W.Fit(fs, width)
  if width then rooms[fs] = width end
  local room = rooms[fs]
  if not (room and fs.SetTextScale) then return fs end
  fs:SetTextScale(1)
  local used = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs)
  if used > room then fs:SetTextScale(math.max(0.65, room / used)) end
  return fs
end
ns.OnLocaleChange(function()
  for fs in pairs(rooms) do W.Fit(fs) end
  W.Refresh()
end)

-- A flat box with a thin gold edge behind frame. Returns nothing.
function W.Box(frame, r, g, b, a)
  local edge = frame:CreateTexture(nil, "BACKGROUND", nil, -2)
  edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1); edge:SetColorTexture(unpack(W.BORDER))
  local fill = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
  fill:SetAllPoints(); fill:SetColorTexture(r, g, b, a)
end

-- A tooltip: title and body are English keys, or functions returning finished text. Returns nothing.
function W.Tip(w, title, body, anchor)
  local function text(v) return type(v) == "function" and v() or L[v] end
  w:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(text(title), 1, 1, 1)
    if body then GameTooltip:AddLine(text(body), 0.8, 0.8, 0.8, true) end
    GameTooltip:Show()
  end)
  w:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- A line of text at x, y from the top left. Returns it.
function W.Label(parent, text, x, y, font, width)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", x, y); fs:SetJustifyH("LEFT")
  ns.LocText(fs, text)
  if width then W.Fit(fs, width) end
  return fs
end

-- A heading with a rule under it. Returns nothing.
function W.Header(parent, text, x, y, width)
  W.Label(parent, text, x, y, "GameFontNormalLarge", width)
  local line = parent:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", x, y - 20); line:SetSize(width, 1); line:SetColorTexture(unpack(W.RULE))
end

-- A button. Returns it; b.Label(text) puts finished text on it.
function W.Button(parent, text, x, y, width, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22); b:SetPoint("TOPLEFT", x, y)
  ns.LocText(b, text)
  W.Fit(b:GetFontString(), width - 12)
  function b.Label(finished) b:SetText(finished); W.Fit(b:GetFontString()) end
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end -- a greyed button still explains itself
  b:SetScript("OnClick", fn)
  return b
end

-- A row of tabs, width wide together: each as wide as its text needs, so all of them fit in every language. names are
-- English keys, pick(i) is called with a clicked tab. Returns the buttons.
function W.Tabs(parent, names, x, y, width, pick)
  local GAP, tabs = 3, {}
  for i, name in ipairs(names) do tabs[i] = W.Button(parent, name, x, y, 80, function() pick(i) end) end
  local function layout()
    local total, wide = 0, {}
    for i, tab in ipairs(tabs) do
      local fs = tab:GetFontString()
      fs:SetTextScale(1)
      wide[i] = (fs.GetUnboundedStringWidth or fs.GetStringWidth)(fs) + 26
      total = total + wide[i]
    end
    local share, at = (width - GAP * (#tabs - 1)) / total, x
    for i, tab in ipairs(tabs) do
      local w = wide[i] * share
      tab:SetWidth(w); tab:ClearAllPoints(); tab:SetPoint("TOPLEFT", at, y)
      W.Fit(tab:GetFontString(), w - 14)
      at = at + w + GAP
    end
  end
  layout()
  ns.OnLocaleChange(layout)
  return tabs
end

-- One row: a label and a drop-down with a few choices. order lists the values, names their English keys. Returns
-- the drop-down.
function W.Choice(parent, text, x, y, width, order, names, get, set)
  local labelWidth = math.floor(width * 0.46)
  W.Label(parent, text, x, y - 4, "GameFontHighlightSmall", labelWidth - 4)
  return W.Dropdown(parent, x + labelWidth, y, width - labelWidth, function() return L[names[get()]] end, function()
    local out = {}
    for i, v in ipairs(order) do out[i] = { text = L[names[v]], value = v, selected = v == get() } end
    return out
  end, set, nil, #order * 20 + 8)
end

-- A checkbox. get and set read and write the setting. Returns it.
function W.Check(parent, text, x, y, get, set, width)
  local b = CreateFrame("CheckButton", nil, parent)
  b:SetSize(16, 16); b:SetPoint("TOPLEFT", x + 1, y - 2)
  W.Box(b, unpack(FIELD))
  b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  b.label = W.Label(b, text, 22, -2, "GameFontHighlightSmall", width - 24)
  b:SetHitRectInsets(0, -(width - 20), 0, 0)
  b:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
  W.OnRefresh(function() b:SetChecked(get()) end)
  return b
end

-- One row: a label, a slider and its value. The value can be clicked and typed. scale is 100 for percents.
-- Returns the slider.
function W.Slider(parent, text, x, y, width, range, get, set, format, scale)
  scale = scale or 1
  local labelWidth = math.floor(width * 0.46)
  W.Label(parent, text, x, y - 3, "GameFontHighlightSmall", labelWidth - 4)
  local s = CreateFrame("Slider", nil, parent)
  s:SetOrientation("HORIZONTAL"); s:SetSize(width - labelWidth - 52, 14); s:SetPoint("TOPLEFT", x + labelWidth, y - 2)
  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT"); track:SetPoint("RIGHT"); track:SetHeight(4); track:SetColorTexture(0.25, 0.25, 0.25, 1)
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  s:GetThumbTexture():SetSize(14, 20)
  s:SetMinMaxValues(range[1], range[2]); s:SetValueStep(range[3]); s:SetObeyStepOnDrag(true)
  local box = CreateFrame("EditBox", nil, parent)
  box:SetSize(42, 18); box:SetPoint("LEFT", s, "RIGHT", 8, 0)
  box:SetAutoFocus(false); box:SetFontObject("GameFontHighlightSmall"); box:SetJustifyH("CENTER"); box:SetMaxLetters(6)
  W.Box(box, unpack(FIELD))
  local reading = false
  local function show() box:SetText(format(get())) end
  s:SetScript("OnValueChanged", function(_, v)
    if reading then return end
    set(math.floor(v / range[3] + 0.5) * range[3])
  end)
  box:SetScript("OnEnterPressed", function(self)
    local n = tonumber((self:GetText() or ""):match("[%d%.]+"))
    self:ClearFocus()
    if n then set(math.max(range[1], math.min(range[2], math.floor(n / scale / range[3] + 0.5) * range[3]))) else show() end
  end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); show() end)
  W.OnRefresh(function()
    reading = true
    s:SetValue(get())
    reading = false
    show()
  end)
  return s
end

-- Opens the game's color picker on c. pick(color) is called with every change and with the old color on Cancel.
local function PickColor(c, pick)
  local old = { c[1], c[2], c[3] }
  ColorPickerFrame:SetFrameStrata("FULLSCREEN_DIALOG"); ColorPickerFrame:SetToplevel(true); ColorPickerFrame:Raise()
  ColorPickerFrame:SetupColorPickerAndShow({
    r = c[1], g = c[2], b = c[3], hasOpacity = false,
    swatchFunc = function() pick({ ColorPickerFrame:GetColorRGB() }) end,
    cancelFunc = function() pick(old) end,
  })
end

-- One row: a color square, its label and, when own is given, a button that makes it follow the theme again.
-- get() returns the color, set(color or nil) changes it, own() is true while it does not follow. Returns the square.
function W.Color(parent, text, x, y, width, get, set, own)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(16, 16); b:SetPoint("TOPLEFT", x + 1, y - 2)
  local edge = b:CreateTexture(nil, "BACKGROUND")
  edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1); edge:SetColorTexture(unpack(W.BORDER))
  local fill = b:CreateTexture(nil, "ARTWORK"); fill:SetAllPoints()
  local label = W.Label(b, text, 24, -2, "GameFontHighlightSmall", width - (own and 92 or 28))
  b:SetHitRectInsets(0, -(width - (own and 90 or 20)), 0, 0)
  b:SetScript("OnClick", function() PickColor(get(), set) end)
  local auto
  if own then
    auto = W.Button(parent, "Auto", x + width - 62, y + 1, 62, function() set(nil) end)
    W.Tip(auto, "Automatic Color", "Makes this color follow the theme's main colors again.")
  end
  W.OnRefresh(function()
    local c = get()
    fill:SetColorTexture(c[1], c[2], c[3], 1)
    if auto then
      auto:SetEnabled(own())
      local v = own() and 1 or 0.6
      label:SetTextColor(v, v, v)
    end
  end)
  return b
end

-- A scrolling list. items() returns { { text, value, selected, header }, ... }, pick(value) takes a click.
-- Returns the frame; frame.Fill() reads the items again.
function W.List(parent, width, height, items, pick)
  local ROW = 20
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(width, height)
  W.Box(f, 0.06, 0.06, 0.07, 0.98)
  local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 4, -4); scroll:SetPoint("BOTTOMRIGHT", -26, 4)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(width - 32, 10); scroll:SetScrollChild(child)
  local rows = {}
  f.rows = rows
  function f.Fill()
    local list = items()
    child:SetHeight(math.max(#list * ROW, 10))
    for i, it in ipairs(list) do
      local r = rows[i]
      if not r then
        r = CreateFrame("Button", nil, child)
        r:SetSize(width - 32, ROW); r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
        r:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        r.sel = r:CreateTexture(nil, "BACKGROUND"); r.sel:SetAllPoints(); r.sel:SetColorTexture(1, 0.82, 0, 0.18)
        r.fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.fs:SetPoint("LEFT", 6, 0); r.fs:SetPoint("RIGHT", -4, 0); r.fs:SetJustifyH("LEFT"); r.fs:SetWordWrap(false)
        r:SetScript("OnClick", function(self) if self.value ~= nil then pick(self.value) end end)
        rows[i] = r
      end
      r.value = not it.header and it.value or nil
      r.fs:SetText(it.text)
      if it.header then r.fs:SetTextColor(0.8, 0.65, 0.3) else r.fs:SetTextColor(1, 1, 1) end
      r:EnableMouse(not it.header)
      r.sel:SetShown(it.selected and true or false)
      r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end
  end
  return f
end

-- A button showing label() that opens a list under it. Returns the button; b.Dim(true) greys it out.
function W.Dropdown(parent, x, y, width, label, items, pick, listWidth, listHeight)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, 20); b:SetPoint("TOPLEFT", x, y)
  W.Box(b, unpack(FIELD))
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  local arrow = b:CreateTexture(nil, "ARTWORK")
  arrow:SetSize(16, 16); arrow:SetPoint("RIGHT", -2, 0); arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
  local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  fs:SetPoint("LEFT", 6, 0); fs:SetPoint("RIGHT", arrow, "LEFT", -2, 0); fs:SetJustifyH("LEFT"); fs:SetWordWrap(false)
  local catcher = CreateFrame("Frame", nil, UIParent)
  catcher:SetAllPoints(UIParent); catcher:SetFrameStrata("FULLSCREEN"); catcher:EnableMouse(true); catcher:Hide()
  local list
  list = W.List(UIParent, listWidth or width, listHeight or 240, items, function(v) list:Hide(); pick(v) end)
  list:SetFrameStrata("FULLSCREEN_DIALOG"); list:SetClampedToScreen(true); list:Hide()
  list:SetScript("OnShow", function() catcher:Show() end)
  list:SetScript("OnHide", function() catcher:Hide() end)
  catcher:SetScript("OnMouseDown", function() list:Hide() end)
  b:HookScript("OnHide", function() list:Hide() end)
  b:SetScript("OnClick", function()
    if list:IsShown() then return list:Hide() end
    list.Fill()
    list:ClearAllPoints(); list:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
    list:Show()
  end)
  b.list = list
  function b.Dim(off)
    b:SetEnabled(not off); b:SetAlpha(off and 0.45 or 1)
  end
  W.OnRefresh(function() fs:SetText(label()) end)
  return b
end

local dialog
-- Asks something. o: text (finished), edit (true: a text box), default, max (letters), yes (button text, finished),
-- onYes(text), which may return a message to show instead of closing. Returns the dialog.
function W.Ask(o)
  if not dialog then
    local f = CreateFrame("Frame", "GrandCreatorKitDialog", UIParent)
    f:SetPoint("CENTER", 0, 80); f:SetFrameStrata("FULLSCREEN_DIALOG"); f:SetToplevel(true); f:EnableMouse(true); f:Hide()
    W.Box(f, 0.06, 0.06, 0.07, 0.98)
    tinsert(UISpecialFrames, "GrandCreatorKitDialog")
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.text:SetPoint("TOP", 0, -14); f.text:SetWidth(290)
    local e = CreateFrame("EditBox", nil, f)
    e:SetSize(280, 22); e:SetPoint("TOP", f.text, "BOTTOM", 0, -10)
    e:SetAutoFocus(false); e:SetFontObject("GameFontHighlight"); e:SetTextInsets(6, 6, 0, 0)
    W.Box(e, unpack(FIELD))
    f.edit = e
    f.err = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.err:SetPoint("TOP", e, "BOTTOM", 0, -6); f.err:SetWidth(290); f.err:SetTextColor(1, 0.35, 0.3)
    local function accept()
      local problem = f.onYes(strtrim(e:GetText() or ""))
      if problem then f.err:SetText(problem) else f:Hide() end
    end
    f.yes = W.Button(f, "", 0, 0, 100, accept)
    f.yes:ClearAllPoints(); f.yes:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -6, 12)
    f.no = W.Button(f, "Cancel", 0, 0, 100, function() f:Hide() end)
    f.no:ClearAllPoints(); f.no:SetPoint("BOTTOMLEFT", f, "BOTTOM", 6, 12)
    e:SetScript("OnEnterPressed", accept)
    e:SetScript("OnEscapePressed", function() f:Hide() end)
    dialog = f
  end
  local f = dialog
  f.onYes = o.onYes
  f.text:SetText(o.text)
  f.err:SetText("")
  f.yes.Label(o.yes)
  f.edit:SetShown(o.edit and true or false)
  f.edit:SetMaxLetters(o.max or 24) -- before the text: theme codes are long
  f.edit:SetText(o.default or "")
  local h = 62 + f.text:GetStringHeight() + (o.edit and 60 or 0)
  f:SetSize(320, h)
  local Kit = ns.ThemeKit
  if Kit then
    local flat = (ns.Draft and ns.Draft.theme) and Kit.Flat(ns.Draft.theme) or Kit.Flat(Kit.Faction())
    Kit.ApplyScanlines(f, flat, { inset = 1, height = h, layer = "BACKGROUND", sublevel = 0, alphaScale = 0.55 })
    Kit.ApplyCornerOrnaments(f, flat, { size = 10, thickness = 1.5, inset = 4, alpha = 0.75 })
  end
  f:Show()
  if o.edit then f.edit:SetFocus(); f.edit:HighlightText() end
  return f
end
function W.CloseAsk() if dialog then dialog:Hide() end end
