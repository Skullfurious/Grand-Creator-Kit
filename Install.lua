local _, ns = ...

-- First-run 2-page setup wizard for Grand Creator Kit.
-- Runs on one unnamed themed dialog (zero new globals, zero taint):
-- - Page 1: starter built-in theme picker (live preview), Match All Grand Addons, Grand Minimap Button.
-- - Page 2: ambient weather quick presets (Off / Snowy Zones Only / Snowy Zones + Towns) and fine toggles.
-- Auto-opens once after PLAYER_LOGIN when GrandCreatorKitDB.installed is false (deferred out of combat),
-- never re-pops once completed or skipped, and can be reopened anytime via /gcre setup or the Setup button.
local L, LocKey, Kit, W = ns.L, ns.LocKey, ns.ThemeKit, ns.W
local format = string.format

local Install = {}
ns.Install = Install

local WIDTH, HEIGHT = 480, 376
local STARTER_THEMES = { "Default", "Dark", "Frost", "Ember", "Dracula", "Nordic", "Gruvbox", "Tactical" }

local frame
local currentPage = 1
local pendingCombatOpen = false
local combatWatcher
local previewActive = false

-- Working choices edited inside the wizard until Finish (or discarded on Skip).
local state = {
  themeId = Kit.DEFAULT,
  matchAll = true,
  hubShown = true,
  weatherMode = "auto",
  snowInTowns = false,
  screenDrops = false,
  includeGameUI = true,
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

-- Repaints the wizard backdrop, border, scanlines, corner ornaments, and active selection indicators.
local function PaintWizard()
  if not frame then return end
  local flat = Kit.Flat(Kit.Theme(state.themeId) or Kit.Builtin(Kit.DEFAULT))
  local bg, ac, tx = flat.bg, flat.accent, flat.text
  if frame.fill then frame.fill:SetColorTexture(bg[1], bg[2], bg[3], 0.96) end
  if frame.edge then frame.edge:SetColorTexture(ac[1], ac[2], ac[3], 0.85) end
  if frame.rule then frame.rule:SetColorTexture(ac[1], ac[2], ac[3], 0.45) end
  if frame.title then frame.title:SetTextColor(ac[1], ac[2], ac[3], 1) end
  if frame.step then frame.step:SetTextColor(tx[1], tx[2], tx[3], 0.80) end
  Kit.ApplyScanlines(frame, flat, { inset = 1, height = HEIGHT, layer = "BACKGROUND", sublevel = 0, alphaScale = 0.50 })
  Kit.ApplyCornerOrnaments(frame, flat, { size = 12, thickness = 1.5, inset = 4, alpha = 0.80 })

  -- Highlight selected theme card
  if frame.themeCards then
    for _, card in ipairs(frame.themeCards) do
      local sel = card.themeId == state.themeId
      card.sel:SetShown(sel)
      if sel then
        card.border:SetColorTexture(ac[1], ac[2], ac[3], 1)
      else
        card.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
      end
      card.name:SetText(Kit.Label(card.themeId))
      W.Fit(card.name, 146)
    end
  end

  -- Highlight matching weather preset button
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
        btn.border:SetColorTexture(ac[1], ac[2], ac[3], 1)
      else
        btn.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
      end
    end
  end
end

-- Synchronizes wizard checkboxes, page visibility, step badge, and footer buttons.
local function RefreshWizard()
  if not frame then return end
  frame.step:SetText(format(L["Step %d of 2"], currentPage))
  frame.page1:SetShown(currentPage == 1)
  frame.page2:SetShown(currentPage == 2)
  frame.back:SetShown(currentPage == 2)
  frame.next:SetShown(currentPage == 1)
  frame.finish:SetShown(currentPage == 2)

  frame.chkMatch:SetChecked(state.matchAll)
  frame.chkHub:SetChecked(state.hubShown)
  frame.chkTowns:SetChecked(state.snowInTowns)
  frame.chkDrops:SetChecked(state.screenDrops)
  frame.chkGameUI:SetChecked(state.includeGameUI)

  PaintWizard()
end

-- Seeds wizard state from current saved settings so reopening /gcre setup reflects existing choices.
local function LoadCurrentState()
  local curTheme = ns.SharedId and ns.SharedId() or Kit.DEFAULT
  local valid = false
  for _, id in ipairs(STARTER_THEMES) do
    if id == curTheme then valid = true break end
  end
  state.themeId = valid and curTheme or Kit.DEFAULT
  state.matchAll = Kit.Linked() and true or false
  state.hubShown = Kit.HubShown() and true or false
  if ns.Weather then
    state.weatherMode = ns.Weather.Mode()
    state.snowInTowns = ns.Weather.SnowInTowns()
    state.screenDrops = ns.Weather.ScreenDrops()
    state.includeGameUI = ns.Weather.IncludeGameUI()
  end
end

-- Marks setup completed without overwriting existing settings and clears temporary preview.
local function SkipWizard()
  if ns.db then ns.db.installed = true end
  SetLivePreview(nil)
  if frame then frame:Hide() end
end

-- Persists all wizard choices, marks installed = true, and refreshes addons and weather cleanly.
local function FinishWizard()
  SetLivePreview(nil)
  if ns.db then ns.db.installed = true end
  Kit.SetHubShown(state.hubShown)
  if state.matchAll then
    Kit.SetLinked(true, state.themeId)
  else
    Kit.SetLinked(false)
    ns.UseInAll(state.themeId)
  end
  if ns.Weather then
    ns.Weather.SetIncludeGameUI(state.includeGameUI)
    ns.Weather.SetSnowInTowns(state.snowInTowns)
    ns.Weather.SetScreenDrops(state.screenDrops)
    ns.Weather.SetMode(state.weatherMode)
  end
  if ns.Draft and ns.Draft.theme then ns.Draft.Load(state.themeId) end
  if W and W.Refresh then W.Refresh() end
  if frame then frame:Hide() end
end

-- Creates one clickable starter-theme card with a mini 3-color preview bar.
local function MakeThemeCard(parent, themeId, x, y, w, h)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b:SetPoint("TOPLEFT", x, y)
  b.themeId = themeId
  b.border = b:CreateTexture(nil, "BACKGROUND", nil, -2)
  b.border:SetPoint("TOPLEFT", -1, 1); b.border:SetPoint("BOTTOMRIGHT", 1, -1)
  b.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
  b.bg = b:CreateTexture(nil, "BACKGROUND", nil, -1)
  b.bg:SetAllPoints(); b.bg:SetColorTexture(0.08, 0.08, 0.10, 0.92)
  b.sel = b:CreateTexture(nil, "BACKGROUND", nil, 0)
  b.sel:SetAllPoints(); b.sel:SetColorTexture(1, 0.85, 0.35, 0.16); b.sel:Hide()
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

  local flat = Kit.Flat(Kit.Builtin(themeId) or Kit.Builtin(Kit.DEFAULT))
  local swBg = b:CreateTexture(nil, "ARTWORK")
  swBg:SetSize(14, 14); swBg:SetPoint("LEFT", 8, 0); swBg:SetColorTexture(flat.bg[1], flat.bg[2], flat.bg[3], 1)
  local swAc = b:CreateTexture(nil, "ARTWORK")
  swAc:SetSize(10, 14); swAc:SetPoint("LEFT", swBg, "RIGHT", 2, 0); swAc:SetColorTexture(flat.accent[1], flat.accent[2], flat.accent[3], 1)
  local swNo = b:CreateTexture(nil, "ARTWORK")
  swNo:SetSize(6, 14); swNo:SetPoint("LEFT", swAc, "RIGHT", 2, 0); swNo:SetColorTexture(flat.north[1], flat.north[2], flat.north[3], 1)

  b.name = b:CreateFontString(nil, "OVERLAY")
  ns.LocFont(b.name, STANDARD_TEXT_FONT, 12, "")
  b.name:SetPoint("LEFT", swNo, "RIGHT", 8, 0)
  b.name:SetJustifyH("LEFT")
  b.name:SetText(Kit.Label(themeId))
  W.Fit(b.name, w - 56)

  b:SetScript("OnClick", function()
    state.themeId = themeId
    SetLivePreview(Kit.Theme(themeId))
    PaintWizard()
  end)
  return b
end

-- Creates one clickable ambient weather quick-preset button on Page 2.
local function MakePresetButton(parent, presetId, labelKey, x, y, w, h, onPick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b:SetPoint("TOPLEFT", x, y)
  b.presetId = presetId
  b.border = b:CreateTexture(nil, "BACKGROUND", nil, -2)
  b.border:SetPoint("TOPLEFT", -1, 1); b.border:SetPoint("BOTTOMRIGHT", 1, -1)
  b.border:SetColorTexture(0.45, 0.40, 0.30, 0.65)
  b.bg = b:CreateTexture(nil, "BACKGROUND", nil, -1)
  b.bg:SetAllPoints(); b.bg:SetColorTexture(0.08, 0.08, 0.10, 0.92)
  b.sel = b:CreateTexture(nil, "BACKGROUND", nil, 0)
  b.sel:SetAllPoints(); b.sel:SetColorTexture(1, 0.85, 0.35, 0.18); b.sel:Hide()
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")

  b.fs = b:CreateFontString(nil, "OVERLAY")
  ns.LocFont(b.fs, STANDARD_TEXT_FONT, 11, "")
  b.fs:SetPoint("CENTER", 0, 0)
  b.fs:SetWidth(w - 10)
  b.fs:SetJustifyH("CENTER")
  ns.LocText(b.fs, labelKey)
  W.Fit(b.fs, w - 10)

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

-- Builds the unnamed 2-page first-run setup dialog lazily on first open.
local function Build()
  local f = CreateFrame("Frame", nil, UIParent)
  frame = f
  f:SetSize(WIDTH, HEIGHT)
  f:SetPoint("CENTER", 0, 40)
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
  f.title:SetPoint("TOPLEFT", 16, -14)
  f.title:SetText(ns.NAME)

  f.step = f:CreateFontString(nil, "OVERLAY")
  ns.LocFont(f.step, STANDARD_TEXT_FONT, 11, "")
  f.step:SetPoint("TOPRIGHT", -34, -17)
  f.step:SetJustifyH("RIGHT")

  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -2, -2)
  close:SetScript("OnClick", SkipWizard)

  f.rule = f:CreateTexture(nil, "ARTWORK")
  f.rule:SetPoint("TOPLEFT", 16, -40); f.rule:SetSize(WIDTH - 32, 1)

  -- Page 1: Themes & Matching
  local p1 = CreateFrame("Frame", nil, f)
  p1:SetPoint("TOPLEFT", 16, -48); p1:SetSize(WIDTH - 32, HEIGHT - 96)
  f.page1 = p1

  local h1 = p1:CreateFontString(nil, "OVERLAY")
  ns.LocFont(h1, STANDARD_TEXT_FONT, 14, "")
  h1:SetPoint("TOPLEFT", 0, -2); h1:SetJustifyH("LEFT")
  ns.LocText(h1, "Themes & Matching")

  local d1 = p1:CreateFontString(nil, "OVERLAY")
  ns.LocFont(d1, STANDARD_TEXT_FONT, 11, "")
  d1:SetPoint("TOPLEFT", 0, -24); d1:SetWidth(WIDTH - 32); d1:SetJustifyH("LEFT"); d1:SetWordWrap(true)
  d1:SetTextColor(0.82, 0.82, 0.82)
  ns.LocText(d1, "Pick a starter theme to preview live across your Grand addons. You can customize or create themes anytime with /gcre.")

  f.themeCards = {}
  local cardW = (WIDTH - 44) / 2
  for i, id in ipairs(STARTER_THEMES) do
    local col = (i - 1) % 2
    local row = math.floor((i - 1) / 2)
    f.themeCards[i] = MakeThemeCard(p1, id, col * (cardW + 12), -64 - row * 34, cardW, 28)
  end

  f.chkMatch = MakeWizardCheck(p1, LocKey("Match All Grand Addons"), 0, -210, WIDTH - 32, function(on)
    state.matchAll = on
  end)
  W.Tip(f.chkMatch, "Match All Grand Addons", Kit.LinkHelp)

  f.chkHub = MakeWizardCheck(p1, LocKey("Grand Minimap Button"), 0, -238, WIDTH - 32, function(on)
    state.hubShown = on
  end)
  W.Tip(f.chkHub, "Grand Minimap Button", Kit.HubHelp)

  -- Page 2: Ambient Weather
  local p2 = CreateFrame("Frame", nil, f)
  p2:SetPoint("TOPLEFT", 16, -48); p2:SetSize(WIDTH - 32, HEIGHT - 96)
  p2:Hide()
  f.page2 = p2

  local h2 = p2:CreateFontString(nil, "OVERLAY")
  ns.LocFont(h2, STANDARD_TEXT_FONT, 14, "")
  h2:SetPoint("TOPLEFT", 0, -2); h2:SetJustifyH("LEFT")
  ns.LocText(h2, "Ambient Weather")

  local d2 = p2:CreateFontString(nil, "OVERLAY")
  ns.LocFont(d2, STANDARD_TEXT_FONT, 11, "")
  d2:SetPoint("TOPLEFT", 0, -24); d2:SetWidth(WIDTH - 32); d2:SetJustifyH("LEFT"); d2:SetWordWrap(true)
  d2:SetTextColor(0.82, 0.82, 0.82)
  ns.LocText(d2, "Would you like optional snow effects in snowy zones or towns? You can change every weather setting later on the Weather tab.")

  local presetW = (WIDTH - 52) / 3
  f.presetBtns = {
    MakePresetButton(p2, "off", LocKey("Off"), 0, -72, presetW, 34, function()
      state.weatherMode = "off"
      state.snowInTowns = false
    end),
    MakePresetButton(p2, "zones", LocKey("Snowy Zones Only"), presetW + 10, -72, presetW, 34, function()
      state.weatherMode = "auto"
      state.snowInTowns = false
    end),
    MakePresetButton(p2, "towns", LocKey("Snowy Zones + Towns"), (presetW + 10) * 2, -72, presetW, 34, function()
      state.weatherMode = "auto"
      state.snowInTowns = true
    end),
  }

  f.chkTowns = MakeWizardCheck(p2, LocKey("Snow in Towns"), 0, -128, WIDTH - 32, function(on)
    state.snowInTowns = on
    if on and state.weatherMode == "off" then state.weatherMode = "auto" end
  end)
  W.Tip(f.chkTowns, "Snow in Towns", "Also enables ambient snow while resting or inside major cities and towns when Weather Mode is Auto.")

  f.chkDrops = MakeWizardCheck(p2, LocKey("Screen-Glass Snowdrops"), 0, -158, WIDTH - 32, function(on)
    state.screenDrops = on
  end)
  W.Tip(f.chkDrops, "Screen-Glass Snowdrops", "Occasionally lets foreground snowflakes melt into glossy droplets that pause and drip down the screen glass.")

  f.chkGameUI = MakeWizardCheck(p2, LocKey("Include Game & Other UI"), 0, -188, WIDTH - 32, function(on)
    state.includeGameUI = on
  end)
  W.Tip(f.chkGameUI, "Include Game & Other UI", "Lets snow and embers settle on visible game and third-party UI frames (chat, action bars, quest tracker, unit frames and minimap) and shake off chat when you type. Grand Radar is always excluded.")

  local note2 = p2:CreateFontString(nil, "OVERLAY")
  ns.LocFont(note2, STANDARD_TEXT_FONT, 11, "")
  note2:SetPoint("TOPLEFT", 0, -226); note2:SetWidth(WIDTH - 32); note2:SetJustifyH("LEFT"); note2:SetWordWrap(true)
  note2:SetTextColor(0.65, 0.72, 0.80)
  ns.LocText(note2, "Grand Radar is always excluded from weather effects. You can reopen this setup anytime with /gcre setup.")

  -- Footer navigation buttons
  local footY = -HEIGHT + 36
  f.skip = W.Button(f, "Skip", 16, footY, 92, SkipWizard)
  f.back = W.Button(f, "Back", WIDTH - 208, footY, 92, function() Install.ShowPage(1) end)
  f.next = W.Button(f, "Next", WIDTH - 108, footY, 92, function() Install.ShowPage(2) end)
  f.finish = W.Button(f, "Finish", WIDTH - 108, footY, 92, FinishWizard)

  f:SetScript("OnHide", function()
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

-- Returns the active wizard page index (1 or 2).
function Install.Page()
  return currentPage
end

-- Switches the wizard to page 1 or 2 and refreshes controls.
function Install.ShowPage(n)
  currentPage = (n == 2) and 2 or 1
  RefreshWizard()
end

-- Opens the 2-page setup wizard, loading current saved settings into its working state.
function Install.Open()
  if not ns.db then return end
  if not frame then Build() end
  LoadCurrentState()
  currentPage = 1
  RefreshWizard()
  frame:Show()
end

-- Closes the setup wizard without persisting changes (clears temporary theme preview).
function Install.Close()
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
