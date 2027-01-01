local _, ns = ...

-- First-run 3-page setup wizard for Grand Creator Kit.
-- Built in the shared style of the other Grand installers (unnamed frame, zero new globals, zero taint):
-- - Page 1: Welcome overview cards and live reload-free Language selector.
-- - Page 2: Theme selector (< / > arrows, name/count box, live 5-color strip, clickable swatches for all
--   Kit.Ids() built-in and saved themes with live suite preview) plus Match All Grand Addons,
--   Grand Minimap Button, and Live Preview In The Game checkboxes.
-- - Page 3: Ambient Weather quick presets (Off / Snowy Zones Only / Snowy Zones + Towns) and fine toggles
--   (Snow in Towns, Screen-Glass Snowdrops, UI Frost & Rime, Include Game & Other UI, Pause in Combat).
-- Auto-opens once after PLAYER_LOGIN when GrandCreatorKitDB.installed is false (deferred out of combat),
-- never re-pops once completed or skipped, and can be reopened anytime via /gcre setup, /gck setup,
-- /gcreate setup, or the Setup button. Skip reverts any live preview without overwriting saved settings.
local L, LocKey, Kit, W = ns.L, ns.LocKey, ns.ThemeKit, ns.W
local format = string.format

local Install = {}
ns.Install = Install

local WIDTH, HEIGHT = 560, 490
local STEPS = 3
local MAX_SWATCHES = 48
local SWATCHES_PER_ROW = 24
local PANEL_BG = { 0.06, 0.06, 0.07 }
local GREY = { 0.68, 0.68, 0.70 }

local frame
local currentPage = 1
local pageT = 1
local pendingCombatOpen = false
local combatWatcher
local previewActive = false
local themeIds = {}

-- Working choices edited inside the wizard until Finish (or discarded on Skip).
local state = {
  themeId = Kit.DEFAULT,
  matchAll = true,
  hubShown = true,
  livePreview = true,
  weatherMode = "auto",
  snowInTowns = false,
  screenDrops = true,
  frostEffects = true,
  includeGameUI = true,
  pauseCombat = true,
}

-- Safely checks whether the player is in combat lockdown.
local function InCombat()
  if type(InCombatLockdown) ~= "function" then return false end
  local ok, locked = pcall(InCombatLockdown)
  return ok and locked == true
end

-- Applies or clears live theme preview across running Grand addons and the shared minimap hub.
local function SetLivePreview(theme)
  local on = theme ~= nil
  if not (on or previewActive) then return end
  previewActive = on
  ns.EachClient(function(c) c.Preview(theme) end)
  Kit.RefreshHub(on and theme or false)
end

-- Hides the language dropdown list if currently open.
local function CloseDropdown()
  if frame and frame.langDrop and frame.langDrop.list then
    frame.langDrop.list:Hide()
  end
end

-- Reloads the full list of built-in and saved theme IDs from ThemeKit.
local function ReloadThemes()
  themeIds = Kit.Ids()
  if #themeIds == 0 then themeIds = { Kit.DEFAULT } end
end

-- Finds the 1-based index of id in themeIds, or 1 if not found.
local function FindThemeIndex(id)
  for i = 1, #themeIds do
    if themeIds[i] == id then return i end
  end
  return 1
end

-- Creates a localized wrapped FontString with LocFont applied so CJK/Cyrillic/Korean swap live.
local function MakeText(parent, key, x, y, w, size, flags, color)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  ns.LocFont(fs, STANDARD_TEXT_FONT, size or 12, flags or "")
  fs:SetPoint("TOPLEFT", x, y)
  if w then fs:SetWidth(w) end
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(true)
  if key and key ~= "" then ns.LocText(fs, key) end
  if color then fs:SetTextColor(color[1], color[2], color[3]) end
  return fs
end

-- Creates the standard heading and one-line subtitle at the top of a wizard page.
local function MakePageTitle(p, titleKey, subKey)
  local h = MakeText(p, titleKey, 24, -12, WIDTH - 48, 20, "", { 1, 0.82, 0 })
  W.Fit(h, WIDTH - 48)
  local sub = MakeText(p, subKey, 24, -40, WIDTH - 48, 11, "", GREY)
  return h, sub
end

-- Shrinks the large welcome heading until it fits inside the dialog width in any language.
local function FitWelcomeTitle()
  if not (frame and frame.welcomeTitle) then return end
  local title = frame.welcomeTitle
  local size = 30
  ns.LocFont(title, STANDARD_TEXT_FONT, size, "OUTLINE")
  local measure = title.GetUnboundedStringWidth or title.GetStringWidth
  while type(measure) == "function" and measure(title) > WIDTH - 40 and size > 18 do
    size = size - 2
    ns.LocFont(title, STANDARD_TEXT_FONT, size, "OUTLINE")
  end
end

local RefreshWizard

-- Selects a theme by ID, previews it live across running Grand addons, and refreshes the wizard UI.
local function PickTheme(id)
  if not id then return end
  state.themeId = id
  SetLivePreview(Kit.Theme(id) or Kit.Builtin(Kit.DEFAULT))
  RefreshWizard()
end

-- Steps backward (dir = -1) or forward (dir = 1) through every theme in Kit.Ids().
local function StepTheme(dir)
  ReloadThemes()
  local idx = FindThemeIndex(state.themeId)
  local nextIdx = ((idx - 1 + dir) % #themeIds) + 1
  PickTheme(themeIds[nextIdx])
end

-- Synchronizes the clickable theme swatch pool with themeIds (up to MAX_SWATCHES in centered rows).
local function SyncThemeSwatches(acRead)
  if not (frame and frame.page2) then return end
  local p = frame.page2
  local swatches = frame.themeSwatches
  local count = math.min(#themeIds, MAX_SWATCHES)
  local activeIdx = FindThemeIndex(state.themeId)
  local rows = math.ceil(count / SWATCHES_PER_ROW)
  local pitch = 19

  for i = 1, count do
    local id = themeIds[i]
    local sw = swatches[i]
    if not sw then
      sw = CreateFrame("Button", nil, p)
      sw.edge = sw:CreateTexture(nil, "BACKGROUND")
      sw.edge:SetPoint("TOPLEFT", -2, 2); sw.edge:SetPoint("BOTTOMRIGHT", 2, -2)
      sw.edge:SetTexture("Interface\\Buttons\\WHITE8X8")
      sw.fill = sw:CreateTexture(nil, "ARTWORK")
      sw.fill:SetAllPoints()
      sw.fill:SetTexture("Interface\\Buttons\\WHITE8X8")
      sw:SetScript("OnClick", function(self) PickTheme(self.themeId) end)
      sw:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(Kit.Label(self.themeId), 1, 1, 1)
        GameTooltip:Show()
      end)
      sw:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
      swatches[i] = sw
    end
    sw.themeId = id
    local row = math.floor((i - 1) / SWATCHES_PER_ROW)
    local col = (i - 1) % SWATCHES_PER_ROW
    local inRow = (row == rows - 1) and (count - row * SWATCHES_PER_ROW) or SWATCHES_PER_ROW
    local rowW = inRow * pitch
    local cx = (WIDTH - rowW) / 2 + col * pitch + 9
    local cy = -152 - row * 22
    sw:ClearAllPoints()
    sw:SetPoint("CENTER", p, "TOPLEFT", cx, cy)

    local flat = Kit.Flat(Kit.Theme(id) or Kit.Builtin(Kit.DEFAULT))
    local c = flat.accent
    sw.fill:SetVertexColor(c[1], c[2], c[3], 1)

    local on = (i == activeIdx)
    sw.edge:SetVertexColor(on and acRead[1] or 0.25, on and acRead[2] or 0.25, on and acRead[3] or 0.25, 1)
    sw:SetSize(on and 18 or 14, on and 18 or 14)
    sw:SetFrameLevel(p:GetFrameLevel() + (on and 3 or 1))
    sw:Show()
  end
  for i = count + 1, #swatches do
    swatches[i]:Hide()
  end
end

-- Repaints themed frame decor, step dots, theme selector display, swatches, and active weather preset.
local function PaintWizard()
  if not frame then return end
  local flat = Kit.Flat(Kit.Theme(state.themeId) or Kit.Builtin(Kit.DEFAULT))
  local ac = flat.accent
  local acRead = Kit.Readable(ac, PANEL_BG, 4.5)

  if frame.fill then frame.fill:SetColorTexture(PANEL_BG[1], PANEL_BG[2], PANEL_BG[3], 0.97) end
  if frame.edge then frame.edge:SetColorTexture(acRead[1], acRead[2], acRead[3], 0.85) end
  if frame.topRule then frame.topRule:SetColorTexture(acRead[1], acRead[2], acRead[3], 0.45) end
  if frame.bottomRule then frame.bottomRule:SetColorTexture(acRead[1], acRead[2], acRead[3], 0.45) end
  if frame.title then frame.title:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  if frame.welcomeTitle then frame.welcomeTitle:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  if frame.p2Heading then frame.p2Heading:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  if frame.p3Heading then frame.p3Heading:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  if frame.cardNums then
    for _, num in ipairs(frame.cardNums) do num:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  end
  if frame.themeBoxEdge then frame.themeBoxEdge:SetColorTexture(acRead[1], acRead[2], acRead[3], 0.85) end
  if frame.themePrevFS then frame.themePrevFS:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end
  if frame.themeNextFS then frame.themeNextFS:SetTextColor(acRead[1], acRead[2], acRead[3], 1) end

  Kit.ApplyScanlines(frame, flat, { inset = 1, height = HEIGHT, layer = "BACKGROUND", sublevel = 0, alphaScale = 0.50 })
  Kit.ApplyCornerOrnaments(frame, flat, { size = 12, thickness = 1.5, inset = 4, alpha = 0.80 })

  -- Step dots
  if frame.dots then
    for i, d in ipairs(frame.dots) do
      if i == currentPage then
        d:SetVertexColor(acRead[1], acRead[2], acRead[3], 1)
        d:SetSize(10, 10)
      elseif i < currentPage then
        d:SetVertexColor(acRead[1], acRead[2], acRead[3], 0.45)
        d:SetSize(8, 8)
      else
        d:SetVertexColor(0.40, 0.40, 0.40, 1)
        d:SetSize(8, 8)
      end
    end
  end

  -- Theme selector display and 5-color strip
  ReloadThemes()
  local idx = FindThemeIndex(state.themeId)
  if frame.themeName then
    frame.themeName:SetText(Kit.Label(state.themeId))
    W.Fit(frame.themeName, 284)
  end
  if frame.themeCount then
    frame.themeCount:SetText(format(L["%d of %d"], idx, #themeIds))
  end
  if frame.paletteChips then
    local cols = { flat.bg, flat.accent, flat.text, flat.north, flat.xp }
    for i, chip in ipairs(frame.paletteChips) do
      local c = cols[i] or ac
      chip:SetColorTexture(c[1], c[2], c[3], 1)
    end
  end
  SyncThemeSwatches(acRead)

  -- Highlight matching weather preset card
  if frame.presetBtns then
    local activePreset
    if state.weatherMode == "off" then
      activePreset = "off"
    elseif state.weatherMode == "auto" and not state.snowInTowns then
      activePreset = "zones"
    elseif state.weatherMode == "auto" and state.snowInTowns then
      activePreset = "towns"
    end
    for _, btn in ipairs(frame.presetBtns) do
      local sel = btn.presetId == activePreset
      btn.sel:SetShown(sel)
      if sel then
        btn.border:SetColorTexture(acRead[1], acRead[2], acRead[3], 1)
      else
        btn.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
      end
    end
  end
end

-- Synchronizes wizard checkboxes, page visibility, step badge, language label, and navigation buttons.
RefreshWizard = function()
  if not frame then return end
  frame.step:SetText(format(L["Step %d of %d"], currentPage, STEPS))
  frame.page1:SetShown(currentPage == 1)
  frame.page2:SetShown(currentPage == 2)
  frame.page3:SetShown(currentPage == 3)

  frame.back:SetEnabled(currentPage > 1)
  frame.next:SetShown(currentPage < STEPS)
  frame.finish:SetShown(currentPage == STEPS)
  if currentPage < STEPS then
    frame.next.Label(currentPage == 1 and L["Begin"] or L["Next"])
  end

  if frame.langDrop and frame.langDrop.Update then frame.langDrop.Update() end

  frame.chkMatch:SetChecked(state.matchAll)
  frame.chkHub:SetChecked(state.hubShown)
  frame.chkLive:SetChecked(state.livePreview)
  frame.chkTowns:SetChecked(state.snowInTowns)
  frame.chkDrops:SetChecked(state.screenDrops)
  frame.chkFrost:SetChecked(state.frostEffects)
  frame.chkGameUI:SetChecked(state.includeGameUI)
  frame.chkPauseCombat:SetChecked(state.pauseCombat)

  FitWelcomeTitle()
  PaintWizard()
end

-- Seeds wizard state from current saved settings so reopening /gcre setup reflects existing choices.
local function LoadCurrentState()
  ReloadThemes()
  local curTheme = ns.SharedId and ns.SharedId() or Kit.DEFAULT
  local found = false
  for i = 1, #themeIds do
    if themeIds[i] == curTheme then found = true break end
  end
  state.themeId = found and curTheme or Kit.DEFAULT
  state.matchAll = Kit.Linked() and true or false
  state.hubShown = Kit.HubShown() and true or false
  state.livePreview = ns.db and ns.db.live ~= false or true
  if ns.Weather then
    state.weatherMode = ns.Weather.Mode()
    state.snowInTowns = ns.Weather.SnowInTowns()
    state.screenDrops = ns.Weather.ScreenDrops()
    state.frostEffects = ns.Weather.FrostEffects()
    state.includeGameUI = ns.Weather.IncludeGameUI()
    state.pauseCombat = ns.Weather.PauseCombat()
  end
end

-- Marks setup completed without overwriting saved settings and clears any temporary live preview.
local function SkipWizard()
  CloseDropdown()
  if ns.db then ns.db.installed = true end
  SetLivePreview(nil)
  if frame then frame:Hide() end
end

-- Persists all wizard choices, marks installed = true, and refreshes addons, draft, and weather cleanly.
local function FinishWizard()
  CloseDropdown()
  SetLivePreview(nil)
  if ns.db then
    ns.db.installed = true
    ns.db.live = state.livePreview and true or false
  end
  Kit.SetHubShown(state.hubShown)
  if state.matchAll then
    Kit.SetLinked(true, state.themeId)
  else
    Kit.SetLinked(false)
    ns.UseInAll(state.themeId)
  end
  if ns.Weather then
    ns.Weather.SetPauseCombat(state.pauseCombat)
    ns.Weather.SetIncludeGameUI(state.includeGameUI)
    ns.Weather.SetSnowInTowns(state.snowInTowns)
    ns.Weather.SetScreenDrops(state.screenDrops)
    ns.Weather.SetFrostEffects(state.frostEffects)
    ns.Weather.SetMode(state.weatherMode)
  end
  if ns.Draft and ns.Draft.theme then ns.Draft.Load(state.themeId) end
  if ns.Draft and ns.Draft.Notify then ns.Draft.Notify() end
  if W and W.Refresh then W.Refresh() end
  if frame then frame:Hide() end
end

-- Creates an unnamed reload-free Language dropdown with LocFont support and an exposed .text/.list API.
local function MakeLanguageDropdown(parent, x, y, width)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, 22)
  b:SetPoint("TOPLEFT", x, y)
  W.Box(b, 0.08, 0.08, 0.08, 1)
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  local arrow = b:CreateTexture(nil, "ARTWORK")
  arrow:SetSize(16, 16)
  arrow:SetPoint("RIGHT", -2, 0)
  arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
  local fs = b:CreateFontString(nil, "OVERLAY")
  ns.LocFont(fs, STANDARD_TEXT_FONT, 12, "")
  fs:SetPoint("LEFT", 6, 0)
  fs:SetPoint("RIGHT", arrow, "LEFT", -2, 0)
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  b.text = fs

  local catcher = CreateFrame("Frame", nil, UIParent)
  catcher:SetAllPoints(UIParent)
  catcher:SetFrameStrata("FULLSCREEN")
  catcher:EnableMouse(true)
  catcher:Hide()

  local list
  list = W.List(UIParent, width, 220, function()
    local out = ns.LanguageList()
    local cur = ns.db and ns.db.language or "auto"
    for _, it in ipairs(out) do it.selected = (it.value == cur) end
    return out
  end, function(code)
    list:Hide()
    ns.SetLanguage(code)
  end)
  list:SetFrameStrata("FULLSCREEN_DIALOG")
  list:SetClampedToScreen(true)
  list:Hide()
  list:SetScript("OnShow", function() catcher:Show() end)
  list:SetScript("OnHide", function() catcher:Hide() end)
  catcher:SetScript("OnMouseDown", function() list:Hide() end)
  b:HookScript("OnHide", function() list:Hide() end)
  b:SetScript("OnClick", function()
    if list:IsShown() then return list:Hide() end
    list.Fill()
    for _, r in ipairs(list.rows or {}) do
      if r.fs then ns.LocFont(r.fs, STANDARD_TEXT_FONT, 12, "") end
    end
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
    list:Show()
  end)
  b.list = list
  function b.Update()
    fs:SetText(ns.LanguageLabel())
    W.Fit(fs, width - 24)
  end
  W.Tip(b, "Language", "The language of Grand Creator Kit's own texts. Automatic follows the game client.", "ANCHOR_RIGHT")
  return b
end

-- Creates a Prev (<) or Next (>) arrow button for the theme selector without registering symbol keys in locales.
local function MakeArrowButton(parent, symbol, x, y, dir)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(34, 32)
  b:SetPoint("TOPLEFT", x, y)
  b:SetText(symbol)
  local fs = b:GetFontString()
  if fs then
    fs:SetFont(STANDARD_TEXT_FONT, 18, "OUTLINE")
    fs:SetTextColor(1, 0.82, 0, 1)
  end
  b:SetScript("OnClick", function() StepTheme(dir) end)
  return b, fs
end

-- Creates one clickable ambient weather quick-preset button on Page 3.
local function MakePresetButton(parent, presetId, labelKey, x, y, w, h, onPick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b:SetPoint("TOPLEFT", x, y)
  b.presetId = presetId
  b.border = b:CreateTexture(nil, "BACKGROUND", nil, -2)
  b.border:SetPoint("TOPLEFT", -1, 1); b.border:SetPoint("BOTTOMRIGHT", 1, -1)
  b.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
  b.bg = b:CreateTexture(nil, "BACKGROUND", nil, -1)
  b.bg:SetAllPoints(); b.bg:SetColorTexture(0.09, 0.09, 0.11, 0.94)
  b.sel = b:CreateTexture(nil, "BACKGROUND", nil, 0)
  b.sel:SetAllPoints(); b.sel:SetColorTexture(1, 0.85, 0.35, 0.18); b.sel:Hide()
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

  b.fs = b:CreateFontString(nil, "OVERLAY")
  ns.LocFont(b.fs, STANDARD_TEXT_FONT, 12, "")
  b.fs:SetPoint("CENTER", 0, 0)
  b.fs:SetWidth(w - 12)
  b.fs:SetJustifyH("CENTER")
  ns.LocText(b.fs, labelKey)
  W.Fit(b.fs, w - 12)

  b:SetScript("OnClick", function()
    onPick()
    RefreshWizard()
  end)
  return b
end

-- Creates a standalone localized checkbox bound directly to wizard state (does not touch DB until Finish).
local function MakeWizardCheck(parent, labelKey, x, y, w, onChange)
  local b = CreateFrame("CheckButton", nil, parent)
  b:SetSize(16, 16); b:SetPoint("TOPLEFT", x + 1, y - 2)
  W.Box(b, 0.08, 0.08, 0.08, 1)
  b:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  b:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  b.label = b:CreateFontString(nil, "OVERLAY")
  ns.LocFont(b.label, STANDARD_TEXT_FONT, 12, "")
  b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 22, -1)
  b.label:SetJustifyH("LEFT")
  ns.LocText(b.label, labelKey)
  W.Fit(b.label, w - 24)
  b:SetHitRectInsets(0, -(w - 20), 0, 0)
  b:SetScript("OnClick", function(self)
    onChange(self:GetChecked() and true or false)
    RefreshWizard()
  end)
  return b
end

-- Builds Page 1: welcome overview cards and live Language selector (matching Grand Compass HUD / Grand Radar).
local function BuildPage1(f)
  local p = CreateFrame("Frame", nil, f)
  p:SetPoint("TOPLEFT", 0, -44); p:SetPoint("BOTTOMRIGHT", 0, 58)
  f.page1 = p

  local title = p:CreateFontString(nil, "OVERLAY")
  ns.LocFont(title, STANDARD_TEXT_FONT, 30, "OUTLINE")
  title:SetPoint("TOP", p, "TOP", 0, -20)
  ns.LocText(title, "Welcome to Grand Creator Kit")
  title:SetTextColor(1, 0.82, 0)
  f.welcomeTitle = title

  local sub = p:CreateFontString(nil, "OVERLAY")
  ns.LocFont(sub, STANDARD_TEXT_FONT, 12, "")
  sub:SetPoint("TOP", title, "BOTTOM", 0, -8)
  sub:SetWidth(WIDTH - 48); sub:SetJustifyH("CENTER")
  ns.LocText(sub, "Themes and ambient weather for your Grand addons")
  sub:SetTextColor(GREY[1], GREY[2], GREY[3])

  local CARDS = {
    { "1", LocKey("Look"), LocKey("Pick from all built-in and saved themes. Your Grand addons update live.") },
    { "2", LocKey("Options"), LocKey("Match all Grand addons, toggle the minimap button, and enable live preview.") },
    { "3", LocKey("Weather"), LocKey("Add optional snow in snowy zones or towns, screen droplets, and UI snowbanks.") },
  }
  local cw, gap = 160, 12
  local x0 = (WIDTH - (3 * cw + 2 * gap)) / 2
  f.cardNums = {}
  for i, c in ipairs(CARDS) do
    local card = CreateFrame("Frame", nil, p)
    card:SetSize(cw, 148)
    card:SetPoint("TOPLEFT", x0 + (i - 1) * (cw + gap), -102)
    local edge = card:CreateTexture(nil, "BACKGROUND", nil, -1)
    edge:SetPoint("TOPLEFT", -1, 1); edge:SetPoint("BOTTOMRIGHT", 1, -1)
    edge:SetColorTexture(unpack(W.RULE))
    local bg = card:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(); bg:SetColorTexture(0.09, 0.09, 0.10, 1)

    local num = card:CreateFontString(nil, "OVERLAY")
    num:SetFont(STANDARD_TEXT_FONT, 26, "OUTLINE")
    num:SetPoint("TOPLEFT", 12, -10); num:SetText(c[1]); num:SetTextColor(1, 0.82, 0)
    f.cardNums[i] = num

    local head = MakeText(card, c[2], 12, -46, cw - 24, 13, "", { 1, 1, 1 })
    W.Fit(head, cw - 24)
    MakeText(card, c[3], 12, -68, cw - 24, 11, "", GREY)
  end

  local foot = MakeText(p, LocKey("About a minute. Every choice can be changed later with /gcre or /gck."), 40, -270, WIDTH - 80, 11, "", GREY)
  foot:SetJustifyH("CENTER")

  local LAB_W, LANG_GAP, LANG_W = 90, 8, 200
  local lx = (WIDTH - (LAB_W + LANG_GAP + LANG_W)) / 2
  local langLabel = MakeText(p, LocKey("Language"), lx, -324, LAB_W, 12, "", GREY)
  langLabel:SetJustifyH("RIGHT")
  f.langDrop = MakeLanguageDropdown(p, lx + LAB_W + LANG_GAP, -319, LANG_W)
end

-- Builds Page 2: the shared theme selector (< / > + name/count + swatches) and visible suite checkboxes.
local function BuildPage2(f)
  local p = CreateFrame("Frame", nil, f)
  p:SetPoint("TOPLEFT", 0, -44); p:SetPoint("BOTTOMRIGHT", 0, 58)
  p:Hide()
  f.page2 = p

  f.p2Heading = MakePageTitle(p, LocKey("Choose a look"), LocKey("Your Grand addons behind this window change live as you pick."))

  local BOX_W, BOX_H = 300, 68
  local boxEdge = p:CreateTexture(nil, "BACKGROUND")
  boxEdge:SetPoint("TOP", p, "TOP", 0, -68)
  boxEdge:SetSize(BOX_W + 2, BOX_H + 2)
  boxEdge:SetColorTexture(unpack(W.BORDER))
  f.themeBoxEdge = boxEdge

  local boxFill = p:CreateTexture(nil, "BACKGROUND", nil, 1)
  boxFill:SetColorTexture(0.10, 0.10, 0.12, 1)
  boxFill:SetPoint("TOPLEFT", boxEdge, "TOPLEFT", 1, -1)
  boxFill:SetPoint("BOTTOMRIGHT", boxEdge, "BOTTOMRIGHT", -1, 1)

  local name = p:CreateFontString(nil, "OVERLAY")
  ns.LocFont(name, STANDARD_TEXT_FONT, 22, "OUTLINE")
  name:SetPoint("TOP", boxFill, "TOP", 0, -8)
  name:SetTextColor(1, 1, 1)
  f.themeName = name

  local count = p:CreateFontString(nil, "OVERLAY")
  ns.LocFont(count, STANDARD_TEXT_FONT, 11, "")
  count:SetPoint("TOP", name, "BOTTOM", 0, -3)
  count:SetTextColor(GREY[1], GREY[2], GREY[3])
  f.themeCount = count

  -- Five-chip palette strip inside the bottom of the theme box (bg, accent, text, north, xp)
  f.paletteChips = {}
  local chipW, chipGap = 28, 3
  local stripW = 5 * chipW + 4 * chipGap
  for i = 1, 5 do
    local chip = p:CreateTexture(nil, "ARTWORK")
    chip:SetSize(chipW, 6)
    chip:SetPoint("BOTTOMLEFT", boxFill, "BOTTOM", -stripW / 2 + (i - 1) * (chipW + chipGap), 7)
    f.paletteChips[i] = chip
  end

  f.themePrev, f.themePrevFS = MakeArrowButton(p, "<", (WIDTH - BOX_W) / 2 - 34 - 8, -86, -1)
  f.themeNext, f.themeNextFS = MakeArrowButton(p, ">", (WIDTH + BOX_W) / 2 + 8, -86, 1)

  f.themeSwatches = {}

  local rule = p:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 24, -200); rule:SetSize(WIDTH - 48, 1); rule:SetColorTexture(unpack(W.RULE))

  f.chkMatch = MakeWizardCheck(p, LocKey("Match All Grand Addons"), 24, -214, WIDTH - 48, function(on)
    state.matchAll = on
  end)
  W.Tip(f.chkMatch, "Match All Grand Addons", Kit.LinkHelp)
  MakeText(p, LocKey("Pick a theme in any Grand addon and all of them use it."), 46, -234, WIDTH - 72, 11, "", GREY)

  f.chkHub = MakeWizardCheck(p, LocKey("Grand Minimap Button"), 24, -264, WIDTH - 48, function(on)
    state.hubShown = on
  end)
  W.Tip(f.chkHub, "Grand Minimap Button", Kit.HubHelp)
  MakeText(p, LocKey("One shared minimap button that opens settings for every installed Grand addon."), 46, -284, WIDTH - 72, 11, "", GREY)

  f.chkLive = MakeWizardCheck(p, LocKey("Live Preview In The Game"), 24, -314, WIDTH - 48, function(on)
    state.livePreview = on
  end)
  W.Tip(f.chkLive, "Live Preview In The Game", "Shows your changes on the addons while you edit. They go back to their own themes when you close this window or save.")
  MakeText(p, LocKey("Shows your theme edits on running Grand addons while Grand Creator Kit is open."), 46, -334, WIDTH - 72, 11, "", GREY)
end

-- Builds Page 3: Ambient Weather quick presets and fine toggles.
local function BuildPage3(f)
  local p = CreateFrame("Frame", nil, f)
  p:SetPoint("TOPLEFT", 0, -44); p:SetPoint("BOTTOMRIGHT", 0, 58)
  p:Hide()
  f.page3 = p

  f.p3Heading = MakePageTitle(p, LocKey("Ambient Weather"),
    LocKey("Would you like optional snow effects in snowy zones or towns? You can change every weather setting later on the Weather tab."))

  local presetGap = 12
  local presetW = (WIDTH - 48 - 2 * presetGap) / 3
  f.presetBtns = {
    MakePresetButton(p, "off", LocKey("Off"), 24, -84, presetW, 38, function()
      state.weatherMode = "off"
      state.snowInTowns = false
    end),
    MakePresetButton(p, "zones", LocKey("Snowy Zones Only"), 24 + presetW + presetGap, -84, presetW, 38, function()
      state.weatherMode = "auto"
      state.snowInTowns = false
    end),
    MakePresetButton(p, "towns", LocKey("Snowy Zones + Towns"), 24 + (presetW + presetGap) * 2, -84, presetW, 38, function()
      state.weatherMode = "auto"
      state.snowInTowns = true
    end),
  }

  local rule = p:CreateTexture(nil, "ARTWORK")
  rule:SetPoint("TOPLEFT", 24, -140); rule:SetSize(WIDTH - 48, 1); rule:SetColorTexture(unpack(W.RULE))

  f.chkTowns = MakeWizardCheck(p, LocKey("Snow in Towns"), 24, -150, WIDTH - 48, function(on)
    state.snowInTowns = on
    if on and state.weatherMode == "off" then state.weatherMode = "auto" end
  end)
  W.Tip(f.chkTowns, "Snow in Towns", "Also enables ambient snow while resting or inside major cities and towns when Weather Mode is Auto.")

  f.chkDrops = MakeWizardCheck(p, LocKey("Screen-Glass Snowdrops"), 24, -180, WIDTH - 48, function(on)
    state.screenDrops = on
  end)
  W.Tip(f.chkDrops, "Screen-Glass Snowdrops", "Lets water gather on the screen glass: a melted snowflake now and then, and many more drops in the rain. Most stay near the edges of the screen.")

  f.chkFrost = MakeWizardCheck(p, LocKey("UI Frost & Rime"), 24, -210, WIDTH - 48, function(on)
    state.frostEffects = on
  end)
  W.Tip(f.chkFrost, "UI Frost & Rime", "Builds icy frost on the edges of UI frames, portraits and action icons and keeps it while snow is piled on them. In ash weather, soot with a faint ember glow forms instead.")

  f.chkGameUI = MakeWizardCheck(p, LocKey("Include Game & Other UI"), 24, -240, WIDTH - 48, function(on)
    state.includeGameUI = on
  end)
  W.Tip(f.chkGameUI, "Include Game & Other UI", "Lets snow and embers settle on visible game and third-party UI frames (chat, action bars, quest tracker, unit frames and minimap) and shake off chat when you type. Grand Radar is always excluded.")

  f.chkPauseCombat = MakeWizardCheck(p, LocKey("Pause in Combat"), 24, -270, WIDTH - 48, function(on)
    state.pauseCombat = on
  end)
  W.Tip(f.chkPauseCombat, "Pause in Combat", "Pauses and hides ambient weather particles automatically while you are in combat.")

  local note = MakeText(p, LocKey("Grand Radar is always excluded from weather effects. You can reopen this setup anytime with /gcre setup."), 24, -312, WIDTH - 48, 11, "", { 0.65, 0.72, 0.80 })
  note:SetJustifyH("LEFT")
end

-- Builds the unnamed 3-page setup dialog lazily on first open.
local function Build()
  local f = CreateFrame("Frame", nil, UIParent)
  frame = f
  f:SetSize(WIDTH, HEIGHT)
  f:SetPoint("CENTER", 0, 20)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetMovable(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:Hide()

  f.edge = f:CreateTexture(nil, "BACKGROUND", nil, -2)
  f.edge:SetPoint("TOPLEFT", -1, 1); f.edge:SetPoint("BOTTOMRIGHT", 1, -1)
  f.fill = f:CreateTexture(nil, "BACKGROUND", nil, -1)
  f.fill:SetAllPoints()

  f.title = f:CreateFontString(nil, "OVERLAY")
  ns.LocFont(f.title, STANDARD_TEXT_FONT, 15, "")
  f.title:SetPoint("TOPLEFT", 20, -13)
  ns.LocText(f.title, "GRAND CREATOR KIT SETUP")
  W.Fit(f.title, 280)

  f.step = f:CreateFontString(nil, "OVERLAY")
  ns.LocFont(f.step, STANDARD_TEXT_FONT, 11, "")
  f.step:SetPoint("TOPRIGHT", -104, -17)
  f.step:SetJustifyH("RIGHT")
  f.step:SetTextColor(GREY[1], GREY[2], GREY[3])

  local skip = CreateFrame("Button", nil, f)
  skip:SetSize(78, 18)
  skip:SetPoint("TOPRIGHT", -18, -15)
  local skipText = skip:CreateFontString(nil, "OVERLAY")
  ns.LocFont(skipText, STANDARD_TEXT_FONT, 11, "")
  skipText:SetAllPoints()
  skipText:SetJustifyH("RIGHT")
  ns.LocText(skipText, "Skip tour")
  skipText:SetTextColor(GREY[1], GREY[2], GREY[3])
  W.Fit(skipText, 78)
  skip:SetScript("OnEnter", function() skipText:SetTextColor(1, 1, 1) end)
  skip:SetScript("OnLeave", function() skipText:SetTextColor(GREY[1], GREY[2], GREY[3]) end)
  skip:SetScript("OnClick", SkipWizard)
  f.skip = skip
  f.skipText = skipText

  f.topRule = f:CreateTexture(nil, "ARTWORK")
  f.topRule:SetPoint("TOPLEFT", 20, -40); f.topRule:SetSize(WIDTH - 40, 1)

  f.bottomRule = f:CreateTexture(nil, "ARTWORK")
  f.bottomRule:SetPoint("BOTTOMLEFT", 20, 56); f.bottomRule:SetSize(WIDTH - 40, 1)

  BuildPage1(f)
  BuildPage2(f)
  BuildPage3(f)

  -- Footer navigation bar and centered step dots
  f.back = W.Button(f, "Back", 20, -(HEIGHT - 44), 100, function() Install.ShowPage(currentPage - 1) end)
  f.next = W.Button(f, "Next", WIDTH - 140, -(HEIGHT - 44), 120, function() Install.ShowPage(currentPage + 1) end)
  f.finish = W.Button(f, "Finish", WIDTH - 140, -(HEIGHT - 44), 120, FinishWizard)
  for _, btn in ipairs({ f.back, f.next, f.finish }) do
    local bfs = btn:GetFontString()
    if bfs then ns.LocFont(bfs, STANDARD_TEXT_FONT, 12, "") end
  end

  f.dots = {}
  for i = 1, STEPS do
    local d = f:CreateTexture(nil, "ARTWORK")
    d:SetTexture("Interface\\Buttons\\WHITE8X8")
    d:SetPoint("BOTTOM", f, "BOTTOM", (i - (STEPS + 1) / 2) * 18, 24)
    f.dots[i] = d
  end

  -- Zero-allocation smooth fade-in on open and page switch (matches Grand Compass HUD and Grand Radar).
  f.openT = 1
  f:SetScript("OnUpdate", function(self, elapsed)
    if self.openT < 1 then
      self.openT = math.min(1, self.openT + elapsed / 0.35)
      self:SetAlpha(self.openT)
    end
    if pageT < 1 then
      local p = currentPage == 1 and self.page1 or currentPage == 2 and self.page2 or self.page3
      if p then
        pageT = math.min(1, pageT + elapsed / 0.30)
        p:SetAlpha(pageT)
      end
    end
  end)

  f:SetScript("OnHide", function()
    CloseDropdown()
    SetLivePreview(nil)
  end)
end

-- Returns true when the setup wizard is currently shown.
function Install.IsOpen()
  return frame ~= nil and frame:IsShown()
end

-- Returns the wizard frame (nil before first open; for diagnostics and offline tests).
function Install.Frame()
  return frame
end

-- Returns the active wizard page index (1 to 3).
function Install.Page()
  return currentPage
end

-- Returns the total number of setup wizard pages.
function Install.StepCount()
  return STEPS
end

-- Switches the wizard to page n (clamped to 1..3), resets page fade-in, and refreshes controls.
function Install.ShowPage(n)
  CloseDropdown()
  currentPage = math.max(1, math.min(STEPS, tonumber(n) or 1))
  pageT = 0
  if frame then
    local p = currentPage == 1 and frame.page1 or currentPage == 2 and frame.page2 or frame.page3
    if p then p:SetAlpha(0) end
  end
  RefreshWizard()
end

-- Opens the 3-page setup wizard, loading current saved settings into its working state.
function Install.Open()
  if not ns.db then return end
  if not frame then Build() end
  LoadCurrentState()
  currentPage = 1
  frame.openT = 0
  frame:SetAlpha(0)
  pageT = 0
  frame.page1:SetAlpha(0)
  RefreshWizard()
  frame:Show()
end

-- Closes the setup wizard without persisting changes (clears temporary theme preview).
function Install.Close()
  CloseDropdown()
  SetLivePreview(nil)
  if frame then frame:Hide() end
end

-- Opens the first-run wizard automatically once when not yet installed, deferring safely if in combat.
function Install.MaybeAutoOpen()
  if not ns.db or ns.db.installed then return end
  if InCombat() then
    pendingCombatOpen = true
    if not combatWatcher and CreateFrame then
      combatWatcher = CreateFrame("Frame")
      combatWatcher:SetScript("OnEvent", function(self)
        self:UnregisterEvent("PLAYER_REGEN_ENABLED")
        if pendingCombatOpen then
          pendingCombatOpen = false
          if ns.db and not ns.db.installed and not InCombat() then
            Install.Open()
          end
        end
      end)
    end
    if combatWatcher then combatWatcher:RegisterEvent("PLAYER_REGEN_ENABLED") end
    return
  end
  Install.Open()
end

-- Schedules the first-run wizard safely after PLAYER_LOGIN when not yet installed.
function Install.ScheduleAutoOpen()
  if not ns.db or ns.db.installed then return end
  if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    C_Timer.After(1.5, function() Install.MaybeAutoOpen() end)
  end
end

ns.OnLocaleChange(function()
  if frame then RefreshWizard() end
end)
