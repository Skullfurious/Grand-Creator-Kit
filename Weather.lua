local _, ns = ...

-- Zone-aware ambient UI weather engine:
-- - Snow mode: 3 cinematic atmospheric depth layers (tiny fast-decaying distant specks that fade in the upper-to-mid
--   sky without colliding with UI, crisp midground crystals with ~18% helical swirling flakes, and large sweeping
--   near-camera bokeh snow puffs), smooth periodic wind gusts, depth slip-past, glossy refractive screen-glass
--   droplets, underside UI element melting drips, cold-zone and wind-gust corner frost rime, hit-driven snow dunes
--   with C2 B-spline curves and angle-of-repose slumping, curved dome profiles, and a dedicated 32-particle breakup
--   snow-puff sub-pool that heavy snowfall can never starve.
-- - Ashes & Cinders mode: ADD-blended flickering embers, dark smoky ash flecks, subtle warm edge glow, and spark bursts.
-- - Safe read-only auto-discovery of verified visible game and third-party UI frames, prioritizing WoW Forever
--   16001 HUD Edit Mode bounding boxes (EditModeManagerFrame.registeredSystemFrames, paused while Edit Mode is
--   open) with outer chat-above-tabs alignment, occupied action bars, native Damage Meter, existing unit/group/cast
--   frames, minimap, quest tracker, bags, and popup windows, plus zero-hook click-to-shake on any UI element,
--   zero-hook chat typing shake-off, and sustained-movement Compass brush-off. Grand Radar is always excluded.
-- Runs on one unnamed click-through overlay frame with pre-allocated pools so OnUpdate performs zero allocations.
local Kit = ns.ThemeKit
local floor, min, max, abs, sin, cos, atan, random = math.floor, math.min, math.max, math.abs, math.sin, math.cos, math.atan, math.random
local select, type, pcall = select, type, pcall

local Weather = {}
ns.Weather = Weather

local MEDIA = "Interface\\AddOns\\GrandCreatorKit\\media\\"
local TEX_FLAKE = MEDIA .. "weather_flake.tga"
local TEX_DROP = MEDIA .. "weather_drop.tga"
local TEX_EMBER = MEDIA .. "weather_ember.tga"
local TEX_MOUND = MEDIA .. "weather_mound.tga"
local TEX_FROST = MEDIA .. "weather_frost.tga"

local VALID_MODES = { off = true, auto = true, snow = true, cinders = true }
local DEFAULT_DB = {
  mode = "auto",
  intensity = 1.0,
  pauseCombat = true,
  includeGameUI = true,
  snowInTowns = false,
  screenDrops = true,
  frostEffects = true,
}

ns.WEATHER_RANGES = {
  intensity = { 0.25, 2.0, 0.05 },
}

-- 2x2 sprite sheet UV quadrants for weather_flake.tga (4 distinct snowflake crystals & bokeh puff).
local FLAKE_QUADS = {
  { 0.0, 0.5, 0.0, 0.5 }, -- ornate 6-branch dendrite crystal
  { 0.5, 1.0, 0.0, 0.5 }, -- delicate lacy 6-point ice star crystal
  { 0.0, 0.5, 0.5, 1.0 }, -- crystalline hexagonal faceted ice plate
  { 0.5, 1.0, 0.5, 1.0 }, -- soft out-of-focus luminous bokeh snow puff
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
  -- Snowy zones & exterior Dun Morogh / Winterspring subzones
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
  ["crystalsong"] = "snow",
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

-- Optional Snow in Towns map IDs and names (active in Auto mode only when snowInTowns is enabled).
local TOWN_MAP_IDS = {
  [1453] = true, -- Stormwind City
  [1455] = true, -- Ironforge
  [1457] = true, -- Darnassus
  [1454] = true, -- Orgrimmar
  [1456] = true, -- Thunder Bluff
  [1458] = true, -- Undercity
}
local TOWN_NAMES = {
  ["stormwind city"] = true,
  ["stormwind"] = true,
  ["ironforge"] = true,
  ["darnassus"] = true,
  ["orgrimmar"] = true,
  ["thunder bluff"] = true,
  ["undercity"] = true,
  ["goldshire"] = true,
  ["booty bay"] = true,
  ["gadgetzan"] = true,
  ["ratchet"] = true,
  ["everlook"] = true,
  ["lakeshire"] = true,
  ["darkshire"] = true,
  ["menethil harbor"] = true,
  ["southshore"] = true,
  ["tarren mill"] = true,
  ["theramore isle"] = true,
  ["astranaar"] = true,
  ["auberdine"] = true,
  ["brill"] = true,
  ["razor hill"] = true,
  ["crossroads"] = true,
  ["the crossroads"] = true,
  ["kharanos"] = true,
  ["sen'jin village"] = true,
  ["bloodhoof village"] = true,
  ["dolanaar"] = true,
  ["northshire abbey"] = true,
  ["sentinel hill"] = true,
  ["thelsamar"] = true,
  ["freewind post"] = true,
  ["camp taurajo"] = true,
  ["splintertree post"] = true,
  ["grom'gol base camp"] = true,
  ["stonard"] = true,
  ["kargath"] = true,
  ["refuge pointe"] = true,
  ["hammerfall"] = true,
  ["aerie peak"] = true,
  ["revantusk village"] = true,
  ["feathermoon stronghold"] = true,
  ["camp mojache"] = true,
  ["nijel's point"] = true,
  ["shadowprey village"] = true,
  ["cenarion hold"] = true,
  ["light's hope chapel"] = true,
  ["morgan's vigil"] = true,
  ["thorium point"] = true,
}

-- Pre-allocated pool sizes and physics constants (grouped to stay well under Lua 5.1's 60-upvalue limit).
local CFG = {
  MAX_PARTICLES = 192,    -- 1..160 ambient falling/rising + 161..192 dedicated 32-slot breakup sub-pool
  AMBIENT_MAX = 160,
  BURST_START = 161,
  MAX_DRIPS = 6,          -- concurrent screen-glass refractive snowdrops
  MAX_UI_DRIPS = 16,      -- dedicated underside UI element melting drip pool
  UI_DRIP_MIN_SNOW = 2.5, -- minimum bin snow height (px) before a UI frame drips
  MAX_BOXES = 36,
  MAX_EXT_BOXES = 32,
  MAX_EM_SCAN = 96,
  MAX_EM_SKIP_LOG = 32,
  MAX_COLLECT_BTNS = 160,
  BINS = 20,
  RENDER_SEGS = 32,
  MAX_PILE_H = 14.0,
  MAX_EMBER_H = 4.6,
  MELT_RATE = 0.004,      -- ultra-gentle melt while snowing so hit-driven dunes remain crisp
  REPOSE_SLOPE = 2.2,     -- sandpile angle-of-repose threshold (px) before slumping to neighbor i+-1
  SLUMP_RATE = 4.5,       -- fraction/s of excess above REPOSE_SLOPE transferred to immediate neighbor
  SWIRL_CHANCE = 0.25,    -- ~25% of midground (~16% of near) snowflakes are faster helical swirling flakes
  GRAVITY = 210.0,        -- px/s^2 for dislodged snow breakup chunks
  DISCOVER_INTERVAL = 1.0,
  MIN_ALPHA = 0.08,       -- minimum effective alpha to treat a frame or texture as visible
  DEFAULT_DOME_DROP = 12, -- default edge drop (px) on curved dome boxes
  MIN_RENDER_H = 0.15,    -- bins at or below this stay 100% transparent/bare
  WALK_SPEED_MIN = 1.2,   -- minimum yards/s required to count as deliberate walking
  WALK_HOLD_SEC = 0.55,   -- continuous seconds of walking required before compass brush-off
  WALK_TURN_RAD = 0.610865, -- 35 degrees cumulative intentional turn required before compass brush-off
  WALK_COOLDOWN = 1.2,    -- cooldown (s) between compass brush-off puffs
}

-- Subtle icy-white / pale-blue tint palette per depth layer: far (1), mid (2), near (3).
local SNOW_LAYER_TINTS = {
  {
    { 0.78, 0.88, 1.00 },
    { 0.84, 0.92, 1.00 },
    { 0.82, 0.90, 0.98 },
  },
  {
    { 0.88, 0.95, 1.00 },
    { 0.93, 0.97, 1.00 },
    { 0.90, 0.94, 1.00 },
  },
  {
    { 0.96, 0.99, 1.00 },
    { 1.00, 1.00, 1.00 },
    { 0.92, 0.97, 1.00 },
  },
}
local SNOW_LAYER_CATCH = { 0.0, 0.66, 0.44 } -- far distant flakes never hit UI; mid/near slip past to avoid rain shadows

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
local EXT_CHAT_CONTAINERS = {
  "FlareChatFrame", "FlareUI_ChatFrame", "FlareUI_ChatPanel", "Flare_ChatFrame",
  "LeftChatPanel", "ElvUI_LeftChatPanel",
}
local EXT_CHAT_BASE = {
  "ChatFrame1Background", "ChatFrame1",
}
local EXT_CHAT_TABS = {
  "GeneralDockManager", "ChatFrame1Tab", "ChatFrame2Tab", "ChatFrame3Tab",
}
local EXT_QUEST_NAMES = {
  "ObjectiveTrackerFrame", "QuestObjectiveTracker", "ScenarioObjectiveTracker",
  "ObjectiveTrackerBlocksFrame", "WatchFrame", "QuestWatchFrame",
  "Questie_BaseFrame", "QuestieTrackerBaseFrame", "KalielsTrackerFrame",
  "FlareQuestTracker", "FlareUI_QuestTracker", "Flare_QuestTracker", "MonkeyQuestFrame",
}
local EXT_MINIMAP_NAMES = {
  "MinimapCluster", "FlareMinimap", "FlareUI_Minimap", "Flare_Minimap", "Minimap",
}
local EXT_UNIT_SPECS = {
  { name = "PlayerFrame",          unit = "player" },
  { name = "FlareUI_Player",       unit = "player" },
  { name = "FlarePlayerFrame",     unit = "player" },
  { name = "FlareUI_PlayerFrame",  unit = "player" },
  { name = "Flare_PlayerFrame",    unit = "player" },
  { name = "ElvUF_Player",         unit = "player" },
  { name = "SUFUnitplayer",        unit = "player" },
  { name = "oUF_Player",           unit = "player" },
  { name = "XPerl_Player",         unit = "player" },
  { name = "ZPerl_Player",         unit = "player" },
  { name = "PlayerFrameHealthBar", unit = "player" },
  { name = "TargetFrame",          unit = "target" },
  { name = "FlareUI_Target",       unit = "target" },
  { name = "FlareTargetFrame",     unit = "target" },
  { name = "FlareUI_TargetFrame",  unit = "target" },
  { name = "Flare_TargetFrame",    unit = "target" },
  { name = "ElvUF_Target",         unit = "target" },
  { name = "SUFUnittarget",        unit = "target" },
  { name = "oUF_Target",           unit = "target" },
  { name = "XPerl_Target",         unit = "target" },
  { name = "ZPerl_Target",         unit = "target" },
  { name = "FocusFrame",           unit = "focus"  },
  { name = "FlareUI_Focus",        unit = "focus"  },
  { name = "FlareFocusFrame",      unit = "focus"  },
  { name = "FlareUI_FocusFrame",   unit = "focus"  },
  { name = "Flare_FocusFrame",     unit = "focus"  },
  { name = "ElvUF_Focus",          unit = "focus"  },
  { name = "SUFUnitfocus",         unit = "focus"  },
  { name = "oUF_Focus",            unit = "focus"  },
  { name = "PetFrame",             unit = "pet"    },
  { name = "FlareUI_Pet",          unit = "pet"    },
  { name = "FlarePetFrame",        unit = "pet"    },
  { name = "FlareUI_PetFrame",     unit = "pet"    },
  { name = "Flare_PetFrame",       unit = "pet"    },
  { name = "ElvUF_Pet",            unit = "pet"    },
  { name = "SUFUnitpet",           unit = "pet"    },
  { name = "oUF_Pet",              unit = "pet"    },
}
local EXT_METER_NAMES = {
  "DamageMeter", "DamageMeterSessionWindow1", "DamageMeterSessionWindow2",
  "DetailsBaseFrame1", "DetailsBaseFrame2", "Recount_MainWindow", "SkadaBarWindowSkada",
}
local EXT_BAG_NAMES = {
  "ContainerFrameCombinedBags",
  "ContainerFrame1", "ContainerFrame2", "ContainerFrame3", "ContainerFrame4",
  "ContainerFrame5", "ContainerFrame6", "ContainerFrame7", "ContainerFrame8",
  "ContainerFrame9", "ContainerFrame10", "ContainerFrame11", "ContainerFrame12", "ContainerFrame13",
  "BagnonInventory1", "BagnonFrameinventory", "BagnonFramebank",
  "Baganator_CategoryViewBackpackViewFrame", "Baganator_SingleViewBackpackViewFrame",
  "ArkInventoryFrame1", "ElvUI_ContainerFrame", "BetterBagsBagBackpack",
  "OneBagFrame", "AdiBagsContainer1", "CombuctorFrameinventory",
}
local EXT_POPUP_NAMES = {
  "CharacterFrame", "SpellBookFrame", "QuestLogFrame", "QuestFrame", "GossipFrame",
  "MerchantFrame", "MailFrame", "BankFrame", "AuctionFrame", "FriendsFrame",
  "GuildFrame", "PlayerTalentFrame", "TalentFrame", "TradeSkillFrame", "CraftFrame",
  "MacroFrame", "GameMenuFrame", "SettingsPanel", "InterfaceOptionsFrame", "LootFrame",
  "InspectFrame", "TradeFrame", "ClassTrainerFrame", "TaxiFrame", "PVEFrame", "LFGFrame",
}

-- Pre-built action, stance, pet, bag, and micro button specs for row synthesis (zero runtime string allocations).
local ACTION_BTN_SPECS = {}
do
  local groups = {
    { prefix = "ActionButton",              count = 12,  kind = "action" },
    { prefix = "MultiBarBottomLeftButton",  count = 12,  kind = "action" },
    { prefix = "MultiBarBottomRightButton", count = 12,  kind = "action" },
    { prefix = "MultiBarRightButton",       count = 12,  kind = "action" },
    { prefix = "MultiBarLeftButton",        count = 12,  kind = "action" },
    { prefix = "MultiBar5Button",           count = 12,  kind = "action" },
    { prefix = "MultiBar6Button",           count = 12,  kind = "action" },
    { prefix = "MultiBar7Button",           count = 12,  kind = "action" },
    { prefix = "BT4Button",                 count = 120, kind = "action" },
    { prefix = "DominosActionButton",       count = 120, kind = "action" },
    { prefix = "ElvUI_Bar1Button",          count = 12,  kind = "action" },
    { prefix = "ElvUI_Bar2Button",          count = 12,  kind = "action" },
    { prefix = "ElvUI_Bar3Button",          count = 12,  kind = "action" },
    { prefix = "ElvUI_Bar4Button",          count = 12,  kind = "action" },
    { prefix = "ElvUI_Bar5Button",          count = 12,  kind = "action" },
    { prefix = "ElvUI_Bar6Button",          count = 12,  kind = "action" },
    { prefix = "FlareActionButton",         count = 48,  kind = "action" },
    { prefix = "StanceButton",              count = 10,  kind = "stance" },
    { prefix = "PetActionButton",           count = 10,  kind = "stance" },
    { prefix = "BT4StanceButton",           count = 10,  kind = "stance" },
    { prefix = "BT4PetButton",              count = 10,  kind = "stance" },
  }
  local idx = 0
  for g = 1, #groups do
    local grp = groups[g]
    for i = 1, grp.count do
      idx = idx + 1
      local bName = grp.prefix .. i
      ACTION_BTN_SPECS[idx] = { name = bName, iconName = bName .. "Icon", kind = grp.kind }
    end
  end
  local bagAndMicro = {
    "MainMenuBarBackpackButton",
    "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot",
    "KeyRingButton",
    "CharacterMicroButton", "SpellbookMicroButton", "TalentMicroButton",
    "QuestLogMicroButton", "SocialsMicroButton", "GuildMicroButton",
    "LFGMicroButton", "WorldMapMicroButton", "MainMenuMicroButton", "HelpMicroButton",
  }
  for i = 1, #bagAndMicro do
    idx = idx + 1
    local bName = bagAndMicro[i]
    ACTION_BTN_SPECS[idx] = { name = bName, iconName = bName .. "IconTexture", kind = "chrome" }
  end
end

-- Pre-built clustered action bar row IDs (zero string allocations during discovery).
local BAR_ROW_IDS = {}
for i = 1, CFG.MAX_EXT_BOXES do BAR_ROW_IDS[i] = "ext.bar." .. i end

-- HUD Edit Mode allowlist, denylist, and button maps (grouped in one table to stay well under Lua 5.1 upvalue limits).
local EM = {
  SKIP_NAMES = {
    GameTooltipDefaultContainer = true,
    BuffFrame = true,
    DebuffFrame = true,
    ExternalDefensives = true,
    ExternalDefensivesFrame = true,
    EssentialCooldownViewer = true,
    UtilityCooldownViewer = true,
    BuffIconCooldownViewer = true,
    BuffBarCooldownViewer = true,
    EncounterBar = true,
    MirrorTimerContainer = true,
    DurabilityFrame = true,
    TalkingHeadFrame = true,
    VehicleSeatIndicator = true,
    MainMenuBarVehicleLeaveButton = true,
    ExtraAbilityContainer = true,
    ZoneAbilityFrame = true,
    MainStatusTrackingBarContainer = true,
    SecondaryStatusTrackingBarContainer = true,
    LossOfControlFrame = true,
    ArenaEnemyFramesContainer = true,
    RaidWarningFrame = true,
    ArcheologyDigsiteProgressBar = true,
    TotemFrame = true,
    PersonalResourceDisplayFrame = true,
    SwingTimerFrame = true,
    LootFrame = true,
  },
  SKIP_PATTERNS = {
    "CooldownViewer", "UIWidget", "ExternalDefensives", "StatusTrackingBar",
    "Tooltip", "MirrorTimer", "TalkingHead", "EncounterBar", "VehicleSeat",
    "ExtraAbility", "ZoneAbility", "LossOfControl", "ArenaEnemy",
    "RaidWarning", "SwingTimer", "PersonalResource",
  },
  ALLOW_NAMES = {
    PlayerFrame               = { kind = "unit",    gate = "always", unit = "player" },
    FlareUI_Player            = { kind = "unit",    gate = "always", unit = "player" },
    FlareUI_PlayerFrame       = { kind = "unit",    gate = "always", unit = "player" },
    TargetFrame               = { kind = "unit",    gate = "unit",   unit = "target" },
    FlareUI_Target            = { kind = "unit",    gate = "unit",   unit = "target" },
    FlareUI_TargetFrame       = { kind = "unit",    gate = "unit",   unit = "target" },
    FocusFrame                = { kind = "unit",    gate = "unit",   unit = "focus"  },
    FlareUI_Focus             = { kind = "unit",    gate = "unit",   unit = "focus"  },
    FlareUI_FocusFrame        = { kind = "unit",    gate = "unit",   unit = "focus"  },
    PetFrame                  = { kind = "unit",    gate = "unit",   unit = "pet"    },
    FlareUI_Pet               = { kind = "unit",    gate = "unit",   unit = "pet"    },
    FlareUI_PetFrame          = { kind = "unit",    gate = "unit",   unit = "pet"    },
    PartyFrame                = { kind = "party",   gate = "party"  },
    CompactRaidFrameContainer = { kind = "raid",    gate = "raid"   },
    BossTargetFrameContainer  = { kind = "unit",    gate = "unit",   unit = "boss1"  },
    PlayerCastingBarFrame     = { kind = "cast",    gate = "cast"   },
    MinimapCluster            = { kind = "minimap", gate = "always" },
    Minimap                   = { kind = "minimap", gate = "always" },
    ObjectiveTrackerFrame     = { kind = "quest",   gate = "always" },
    QuestObjectiveTracker     = { kind = "quest",   gate = "always" },
    WatchFrame                = { kind = "quest",   gate = "always" },
    QuestWatchFrame           = { kind = "quest",   gate = "always" },
    FlareQuestTracker         = { kind = "quest",   gate = "always" },
    FlareUI_QuestTracker      = { kind = "quest",   gate = "always" },
    ChatFrame1                = { kind = "chat",    gate = "always" },
    MainActionBar             = { kind = "bar",     gate = "always" },
    MainMenuBar               = { kind = "bar",     gate = "always" },
    MultiBarBottomLeft        = { kind = "bar",     gate = "always" },
    MultiBarBottomRight       = { kind = "bar",     gate = "always" },
    MultiBarRight             = { kind = "bar",     gate = "always" },
    MultiBarLeft              = { kind = "bar",     gate = "always" },
    MultiBar5                 = { kind = "bar",     gate = "always" },
    MultiBar6                 = { kind = "bar",     gate = "always" },
    MultiBar7                 = { kind = "bar",     gate = "always" },
    StanceBar                 = { kind = "bar",     gate = "always" },
    PetActionBar              = { kind = "bar",     gate = "always" },
    MicroMenuContainer        = { kind = "chrome",  gate = "always" },
    BagsBar                   = { kind = "chrome",  gate = "always" },
    DamageMeter               = { kind = "meter",   gate = "always" },
    DamageMeterSessionWindow1 = { kind = "meter",   gate = "always" },
    DamageMeterSessionWindow2 = { kind = "meter",   gate = "always" },
  },
  SPEC_CHAT    = { kind = "chat",    gate = "always" },
  SPEC_MINIMAP = { kind = "minimap", gate = "always" },
  SPEC_QUEST   = { kind = "quest",   gate = "always" },
  SPEC_METER   = { kind = "meter",   gate = "always" },
  SPEC_BAR     = { kind = "bar",     gate = "always" },
  SPEC_CHROME  = { kind = "chrome",  gate = "always" },
  SPEC_CAST    = { kind = "cast",    gate = "cast"   },
  SPEC_PLAYER  = { kind = "unit",    gate = "always", unit = "player" },
  SPEC_TARGET  = { kind = "unit",    gate = "unit",   unit = "target" },
  SPEC_FOCUS   = { kind = "unit",    gate = "unit",   unit = "focus"  },
  SPEC_PET     = { kind = "unit",    gate = "unit",   unit = "pet"    },
  SPEC_PARTY   = { kind = "party",   gate = "party"  },
  SPEC_RAID    = { kind = "raid",    gate = "raid"   },
  SPEC_BOSS    = { kind = "unit",    gate = "unit",   unit = "boss1"  },
  BAR_BUTTONS  = {},
  SYS_IDS      = {},
  PORTRAIT_IDS = {},
  BAR_PART_IDS = {},
  BAR_ROW_SUB  = {},
  SKIPS        = {},
  skipCount    = 0,
  FOUND        = { chat = false, minimap = false, quest = false },
}
do
  local barDefs = {
    MainActionBar       = { prefix = "ActionButton",              count = 12, kind = "action" },
    MultiBarBottomLeft  = { prefix = "MultiBarBottomLeftButton",  count = 12, kind = "action" },
    MultiBarBottomRight = { prefix = "MultiBarBottomRightButton", count = 12, kind = "action" },
    MultiBarRight       = { prefix = "MultiBarRightButton",       count = 12, kind = "action" },
    MultiBarLeft        = { prefix = "MultiBarLeftButton",        count = 12, kind = "action" },
    MultiBar5           = { prefix = "MultiBar5Button",           count = 12, kind = "action" },
    MultiBar6           = { prefix = "MultiBar6Button",           count = 12, kind = "action" },
    MultiBar7           = { prefix = "MultiBar7Button",           count = 12, kind = "action" },
    StanceBar           = { prefix = "StanceButton",              count = 10, kind = "stance" },
    PetActionBar        = { prefix = "PetActionButton",           count = 10, kind = "stance" },
  }
  for barName, def in pairs(barDefs) do
    local list = {}
    for i = 1, def.count do
      local bName = def.prefix .. i
      list[i] = { name = bName, iconName = bName .. "Icon", kind = def.kind }
    end
    EM.BAR_BUTTONS[barName] = list
  end
  EM.BAR_BUTTONS.MainMenuBar = EM.BAR_BUTTONS.MainActionBar
  for i = 1, CFG.MAX_EM_SCAN do
    EM.SYS_IDS[i] = "em.sys." .. i
  end
  for i = 1, CFG.MAX_EM_SKIP_LOG do
    EM.SKIPS[i] = { name = nil, reason = nil }
  end
end

-- Runtime state container (single table to avoid upvalue bloat; zero allocations after load).
local S = {
  overlay = nil,
  built = false,
  activeEffect = "none", -- "snow" | "cinders" | "none"
  isColdZone = false,
  ambientCount = 0,
  burstNext = CFG.BURST_START,
  screenW = 1600,
  screenH = 900,
  overlayScale = 1.0,
  simTime = 0,
  boxSpawnCursor = 0,
  dripCooldown = 3.0,
  uiDripTimer = 0.8,
  uiDripCursor = 0,
  discoverTimer = 0,
  extCount = 0,
  wasEditModeOpen = false,
  prevLeftDown = false,
  prevRightDown = false,
  walkCooldown = 0,
  walkMoveAccum = 0,
  walkTurnAccum = 0,
  walkIdleGrace = 0,
  lastFacing = nil,
  lastChatFocus = nil,
  lastFocusIsChat = false,
  lastChatText = nil,
  visFrame = nil,
  visDepth = 0,
  visMaxDepth = 3,
  scanFrame = nil,
  scanDepth = 0,
  scanMaxDepth = 4,
  scanExclude = nil,
  scanUL = 0, scanUR = 0, scanUB = 0, scanUT = 0,
  scanUnit = nil,
  scanPL = 0, scanPR = 0,
  scanBest = nil,
  scanBestScore = -1e9,
  scanBtnFound = 0,
  scanBtnVis = 0,
  -- Smooth periodic wind gust state
  gustTimer = 4.5,
  gustAge = 0,
  gustDur = 0,
  gustDir = 1,
  gustPeak = 0,
  gustX = 0,
  windX = 0,
  gustSeq = 0,
  lastFrostGustSeq = 0,
}

-- Reusable scratch state for action button Y-row clustering and unit deduplication (zero allocations).
local BTN = { l = {}, r = {}, b = {}, t = {}, w = {}, idx = {}, count = 0 }
local unitFound = { player = false, target = false, focus = false, pet = false }

-- Parallel particle pool arrays (zero table allocations during OnUpdate).
local P = {
  tex = {}, active = {}, kind = {}, layer = {},
  variant = {}, swirl = {},
  x = {}, y = {}, vx = {}, vy = {},
  size = {}, phase = {}, freq = {}, amp = {},
  rot = {}, rotV = {}, life = {}, maxLife = {}, alpha = {},
  meltY = {}, fadeSpan = {},
  lastBox = {},
}

-- Parallel screen-glass melt & drip droplet arrays (snow mode only, zero OnUpdate allocations).
local D = {
  tex = {}, active = {}, x = {}, y = {}, startY = {}, vy = {},
  age = {}, maxAge = {}, bloomDur = {}, holdDur = {}, slideDist = {}, baseW = {}, alpha = {},
}

-- Dedicated underside UI element melting drip pool (16 pre-allocated textures, zero OnUpdate allocations).
local U = {
  tex = {}, active = {}, x = {}, y = {}, startY = {}, vy = {},
  age = {}, hangDur = {}, fallDist = {}, baseW = {}, alpha = {},
  capIdx = {}, uPos = {},
}

-- Pre-allocated bounding-box cap pool, slumping delta scratch buffer, and breakup bin index scratch buffer.
local capPool = {}
local tmpBins = {}
local snowyIdx = {}
for k = 1, CFG.BINS do
  tmpBins[k] = 0
  snowyIdx[k] = 0
end

-- Pre-allocated discovered external UI box pool (frame ref enables instant clear on hide/close).
local extPool = {}
for e = 1, CFG.MAX_EXT_BOXES do
  extPool[e] = {
    id = nil, frame = nil, left = 0, right = 0, bottom = 0, top = 0,
    topPad = 0, isChat = false, unit = nil, gate = nil, source = "fallback",
    useSelection = false, emActionBar = false,
    shape = "flat", domeDrop = 0,
    partKind = nil, partFrame = nil, clipRef = nil, clipSide = nil,
  }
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

-- Safely checks whether the player is currently resting (in a city or inn).
local function SafeIsResting()
  if type(IsResting) ~= "function" then return false end
  local ok, resting = pcall(IsResting)
  if not ok then return false end
  if type(issecretvalue) == "function" then
    local okS, sec = pcall(issecretvalue, resting)
    if okS and sec then return false end
  end
  return resting == true or resting == 1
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

-- Safely applies UV crop coordinates on a texture when supported by the client.
local function SetTexQuad(tex, u0, u1, v0, v1)
  if type(tex.SetTexCoord) == "function" then pcall(tex.SetTexCoord, tex, u0, u1, v0, v1) end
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
  if type(w.snowInTowns) ~= "boolean" then w.snowInTowns = DEFAULT_DB.snowInTowns end
  if type(w.screenDrops) ~= "boolean" then w.screenDrops = DEFAULT_DB.screenDrops end
  if type(w.frostEffects) ~= "boolean" then w.frostEffects = DEFAULT_DB.frostEffects end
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

-- Returns true when Auto mode also enables snow while resting or inside major towns and cities.
function Weather.SnowInTowns()
  return Weather.EnsureDB().snowInTowns == true
end

-- Enables or disables optional snow in towns and cities during Auto mode.
function Weather.SetSnowInTowns(on)
  Weather.EnsureDB().snowInTowns = on and true or false
  Weather.Refresh()
end

-- Returns true when optional glossy screen-glass melt and drip droplets are enabled in snow mode.
function Weather.ScreenDrops()
  return Weather.EnsureDB().screenDrops == true
end

-- Hides and clears all screen-glass melt & drip droplets (zero allocations).
local function ClearAllDrips()
  for d = 1, CFG.MAX_DRIPS do
    D.active[d] = false
    if D.tex[d] then SetTexShown(D.tex[d], false) end
  end
end

-- Hides and clears all underside UI element melting drips (zero allocations).
local function ClearAllUIDrips()
  for u = 1, CFG.MAX_UI_DRIPS do
    U.active[u] = false
    if U.tex[u] then SetTexShown(U.tex[u], false) end
  end
end

-- Hides and clears corner frost rime across all cap slots (zero allocations).
local function ClearAllFrost()
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap then
      cap.frost = 0
      cap.gustFrost = 0
      cap.gustFrostTarget = 0
      if cap.frostL then SetTexShown(cap.frostL, false) end
      if cap.frostR then SetTexShown(cap.frostR, false) end
    end
  end
end

-- Enables or disables optional glossy screen-glass snowdrops in snow mode.
function Weather.SetScreenDrops(on)
  Weather.EnsureDB().screenDrops = on and true or false
  if not Weather.EnsureDB().screenDrops then
    ClearAllDrips()
  elseif S.dripCooldown > 2.5 then
    S.dripCooldown = 2.5
  end
end

-- Returns true when corner frost rime on UI elements is enabled in snow mode.
function Weather.FrostEffects()
  return Weather.EnsureDB().frostEffects == true
end

-- Enables or disables corner frost rime on UI elements in snow mode.
function Weather.SetFrostEffects(on)
  Weather.EnsureDB().frostEffects = on and true or false
  if not Weather.EnsureDB().frostEffects then ClearAllFrost() end
end

-- Returns true when the player is in a naturally cold snowy region or explicitly forcing snow mode.
local function IsColdSnowZone()
  local db = Weather.EnsureDB()
  if db.mode == "snow" then return true end
  if type(C_Map) == "table" and type(C_Map.GetBestMapForUnit) == "function" then
    local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
    local mapID = ok and SafeNum(id) or nil
    if mapID and ZONE_MAP_EFFECT[mapID] == "snow" then return true end
  end
  if type(GetSubZoneText) == "function" then
    local ok, sub = pcall(GetSubZoneText)
    sub = ok and SafeStr(sub) or nil
    if sub and ZONE_NAME_EFFECT[sub:lower()] == "snow" then return true end
  end
  if type(GetRealZoneText) == "function" then
    local ok, zone = pcall(GetRealZoneText)
    zone = ok and SafeStr(zone) or nil
    if zone and ZONE_NAME_EFFECT[zone:lower()] == "snow" then return true end
  end
  return false
end

-- Detects the automatic ambient weather effect for the player's current zone ("snow", "cinders", or "none").
-- Never applies a blanket seasonal calendar override; town snow only activates when snowInTowns is enabled.
function Weather.DetectZone()
  local mapID
  if type(C_Map) == "table" and type(C_Map.GetBestMapForUnit) == "function" then
    local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
    mapID = ok and SafeNum(id) or nil
    if mapID and ZONE_MAP_EFFECT[mapID] then
      return ZONE_MAP_EFFECT[mapID]
    end
  end
  local subLo, zoneLo
  if type(GetSubZoneText) == "function" then
    local ok, sub = pcall(GetSubZoneText)
    sub = ok and SafeStr(sub) or nil
    if sub then
      subLo = sub:lower()
      local eff = ZONE_NAME_EFFECT[subLo]
      if eff then return eff end
    end
  end
  if type(GetRealZoneText) == "function" then
    local ok, zone = pcall(GetRealZoneText)
    zone = ok and SafeStr(zone) or nil
    if zone then
      zoneLo = zone:lower()
      local eff = ZONE_NAME_EFFECT[zoneLo]
      if eff then return eff end
    end
  end
  if Weather.SnowInTowns() then
    if SafeIsResting() then return "snow" end
    if mapID and TOWN_MAP_IDS[mapID] then return "snow" end
    if subLo and TOWN_NAMES[subLo] then return "snow" end
    if zoneLo and TOWN_NAMES[zoneLo] then return "snow" end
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

-- Safely reads overlay-scaled (left, right, bottom, top, ratio) from a frame without requiring visibility.
local function ReadRectRaw(f)
  if not IsFrameObj(f) then return nil end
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

  local b
  if type(f.GetBottom) == "function" then
    local okB, bv = pcall(f.GetBottom, f)
    b = okB and SafeNum(bv) or nil
  end
  if not b and type(f.GetHeight) == "function" then
    local okH, hv = pcall(f.GetHeight, f)
    hv = okH and SafeNum(hv) or nil
    if hv and hv > 0 then b = t - hv end
  end
  if not b or b >= t - 2 then b = t - 24 end

  local ovScale = S.overlayScale
  local fScale = ovScale
  if type(f.GetEffectiveScale) == "function" then
    local okS, s = pcall(f.GetEffectiveScale, f)
    s = okS and SafeNum(s) or nil
    if s and s > 0 then fScale = s end
  elseif type(f.GetParent) == "function" then
    local okP, p = pcall(f.GetParent, f)
    if okP and IsFrameObj(p) and type(p.GetEffectiveScale) == "function" then
      local okS, s = pcall(p.GetEffectiveScale, p)
      s = okS and SafeNum(s) or nil
      if s and s > 0 then fScale = s end
    end
  end
  local ratio = fScale / ovScale
  return l * ratio, r * ratio, b * ratio, t * ratio, ratio
end

-- Safely extracts a visible frame's left, right, top, bottom coordinates and scale ratio in overlay space.
local function ReadFrameBounds(f, insetX, topOffset, maxSpanFrac)
  if not IsVisiblyShown(f) then return nil end
  local l, r, b, t, ratio = ReadRectRaw(f)
  if not l then return nil end
  local bl = l + (insetX or 0)
  local br = r - (insetX or 0)
  local bt = t + (topOffset or 0)
  local bb = b
  if bb > bt - 4 then bb = bt - 20 end
  local span = br - bl
  if span < 14 or bt < 10 or bt > S.screenH + 4 then return nil end
  if maxSpanFrac and span > S.screenW * maxSpanFrac then return nil end
  if br < 0 or bl > S.screenW then return nil end
  return bl, br, bt, bb, ratio
end

-- Resets a single snow/ember cap slot and hides all of its mound and frost textures (zero allocations).
local function ClearCap(cap)
  local bins, tex = cap.bins, cap.tex
  for k = 1, CFG.BINS do
    bins[k] = 0
  end
  for s = 1, CFG.RENDER_SEGS do
    SetTexShown(tex[s], false)
    SetTexRot(tex[s], 0)
  end
  if cap.frostL then SetTexShown(cap.frostL, false) end
  if cap.frostR then SetTexShown(cap.frostR, false) end
  cap.boxId = nil
  cap.bottom = 0
  cap.visible = false
  cap.seen = false
  cap.isChat = false
  cap.shape = "flat"
  cap.domeDrop = 0
  cap.source = "registered"
  cap.lastShakeAt = nil
  cap.total = 0
  cap.maxBin = 0
  cap.disturbTimer = 0
  cap.frost = 0
  cap.gustFrost = 0
  cap.gustFrostTarget = 0
end

-- Clears all cap slots and hides all mound textures (zero allocations).
local function ClearAllCaps()
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap then ClearCap(cap) end
  end
end

-- Computes the curved or flat base surface Y height on cap at normalized coordinate t in [-1, 1].
local function CapBaseY(cap, t)
  if cap.shape == "dome" and cap.domeDrop > 0 then
    return cap.top - cap.domeDrop * (t * t)
  end
  return cap.top
end

-- Picks an X coordinate for a newly spawned top-edge snowflake (gently biased toward visible boxes).
local function PickSnowSpawnX()
  local screenW = S.screenW
  if random() < 0.68 then
    for _ = 1, CFG.MAX_BOXES do
      S.boxSpawnCursor = S.boxSpawnCursor + 1
      if S.boxSpawnCursor > CFG.MAX_BOXES then S.boxSpawnCursor = 1 end
      local cap = capPool[S.boxSpawnCursor]
      if cap and cap.visible then
        local span = cap.right - cap.left
        local x = cap.left - 14 + random() * (span + 28)
        if x < 0 then x = x + screenW elseif x > screenW then x = x - screenW end
        return x
      end
    end
  end
  return random() * screenW
end

-- Initializes one ambient snowflake across 3 cinematic depth layers:
-- - Layer 1 (~35% far background): tiny 2.5-4.5px specks, dim alpha, slow drift, melts in upper-to-mid 35-68% sky, no UI collision.
-- - Layer 2 (~45% midground): crisp 6-10px crystalline flakes (cells 1-3), medium speed, lands on UI, ~25% helical swirlers.
-- - Layer 3 (~20% near foreground): large 15-24px soft bokeh puffs (cell 4), fast parallax fall, dramatic wind-gust sweep.
local function SpawnSnowflake(i, initial)
  local r = random()
  local screenH = S.screenH
  local layer, sz, vy, alpha, amp, variant, isSwirl, freq, rotV
  local meltY, fadeSpan, x, y

  if r < 0.35 then
    layer = 1
    sz = 2.5 + random() * 2.0
    vy = -(22.0 + random() * 16.0)
    alpha = 0.22 + random() * 0.22
    amp = 5.0 + random() * 7.0
    variant = random() < 0.65 and 4 or 3
    isSwirl = false
    freq = 0.65 + random() * 1.1
    rotV = -0.8 + random() * 1.6
    meltY = screenH * (0.32 + random() * 0.33) -- decays gracefully within upper 35-68% of screen height
    fadeSpan = screenH * 0.14
    x = random() * S.screenW
    y = initial and (meltY + 8.0 + random() * max(16.0, screenH - meltY - 8.0)) or (screenH + random() * 24.0)
  elseif r < 0.80 then
    layer = 2
    sz = 6.0 + random() * 4.0
    vy = -(48.0 + random() * 30.0)
    alpha = 0.55 + random() * 0.27
    amp = 11.0 + random() * 13.0
    variant = random(1, 3)
    isSwirl = random() < CFG.SWIRL_CHANCE
    meltY = -16.0
    fadeSpan = 0
    x = initial and (random() * S.screenW) or PickSnowSpawnX()
    y = initial and (random() * screenH) or (screenH + random() * 28.0)
  else
    layer = 3
    sz = 15.0 + random() * 9.0
    vy = -(95.0 + random() * 60.0)
    alpha = 0.36 + random() * 0.22
    amp = 18.0 + random() * 20.0
    variant = 4
    isSwirl = random() < 0.16
    meltY = -28.0
    fadeSpan = 0
    x = initial and (random() * S.screenW) or PickSnowSpawnX()
    y = initial and (random() * screenH) or (screenH + random() * 36.0)
  end

  if layer > 1 then
    if isSwirl then
      vy = vy * (1.28 + random() * 0.38)
      freq = 3.2 + random() * 2.4
      amp = 24.0 + random() * 22.0
      rotV = -4.5 + random() * 9.0
    else
      freq = 0.85 + random() * 1.45
      rotV = layer == 3 and (-1.0 + random() * 2.0) or (-1.6 + random() * 3.2)
    end
  end

  local q = FLAKE_QUADS[variant]
  local tints = SNOW_LAYER_TINTS[layer]
  local col = tints[random(1, #tints)]
  local rot = random() * 6.28318

  P.active[i] = true
  P.kind[i] = 0
  P.layer[i] = layer
  P.variant[i] = variant
  P.swirl[i] = isSwirl
  P.x[i] = x
  P.y[i] = y
  P.vx[i] = layer == 1 and (-4 + random() * 8) or (-7 + random() * 14)
  P.vy[i] = vy
  P.size[i] = sz
  P.phase[i] = random() * 6.28318
  P.freq[i] = freq
  P.amp[i] = amp
  P.rot[i] = rot
  P.rotV[i] = rotV
  P.alpha[i] = alpha
  P.meltY[i] = meltY
  P.fadeSpan[i] = fadeSpan
  P.lastBox[i] = 0

  local drawAlpha = alpha
  local drawSz = sz
  if layer == 1 and fadeSpan > 0 and y < meltY + fadeSpan then
    local fade = Clamp((y - meltY) / fadeSpan, 0, 1)
    drawAlpha = alpha * fade
    drawSz = sz * (0.65 + 0.35 * fade)
  end

  local tex = P.tex[i]
  SetTexArt(tex, TEX_FLAKE, col[1], col[2], col[3], "BLEND")
  SetTexQuad(tex, q[1], q[2], q[3], q[4])
  tex:SetSize(drawSz, drawSz)
  tex:SetAlpha(drawAlpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - drawSz * 0.5, y - drawSz * 0.5)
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
  P.variant[i] = 4
  P.swirl[i] = false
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
    local q = FLAKE_QUADS[4]
    SetTexArt(tex, TEX_FLAKE, col[1], col[2], col[3], "BLEND")
    SetTexQuad(tex, q[1], q[2], q[3], q[4])
  else
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
    SetTexQuad(tex, 0, 1, 0, 1)
  end
  tex:SetSize(sz, sz)
  tex:SetAlpha(alpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Launches one tumbling snow breakup chunk/powder puff or rising ember spark using the dedicated 32-slot burst sub-pool.
local function LaunchBurst(x, y, strength, isEmber)
  local i = S.burstNext
  S.burstNext = S.burstNext + 1
  if S.burstNext > CFG.MAX_PARTICLES then S.burstNext = CFG.BURST_START end
  local variant = isEmber and 4 or (random() < 0.45 and 4 or random(1, 3))
  local isPuff = (not isEmber) and (variant == 4)
  local sz = isEmber and (7.5 + random() * 6.0) or (isPuff and (9.0 + random() * 5.0) or (6.5 + random() * 4.5))
  local rot = random() * 6.28318
  local life = isEmber and (0.55 + random() * 0.45) or (0.55 + random() * 0.50)
  local alpha = isPuff and (0.78 + random() * 0.16) or 0.96
  P.active[i] = true
  P.kind[i] = 1
  P.layer[i] = isEmber and 2 or 3
  P.variant[i] = variant
  P.swirl[i] = false
  P.x[i] = x
  P.y[i] = y
  P.vx[i] = (-85 + random() * 170) * strength
  P.vy[i] = isEmber and ((48 + random() * 88) * strength) or ((30 + random() * 62) * strength)
  P.size[i] = sz
  P.rot[i] = rot
  P.rotV[i] = -4.5 + random() * 9.0
  P.life[i] = life
  P.maxLife[i] = life
  P.alpha[i] = alpha

  local tex = P.tex[i]
  if isEmber then
    local col = EMBER_COLORS[random(1, #EMBER_COLORS)]
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
    SetTexQuad(tex, 0, 1, 0, 1)
  else
    local q = FLAKE_QUADS[variant]
    SetTexArt(tex, TEX_FLAKE, 0.95, 0.98, 1.00, "BLEND")
    SetTexQuad(tex, q[1], q[2], q[3], q[4])
  end
  tex:SetSize(sz, sz)
  tex:SetAlpha(alpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Spawns count (6-14) guaranteed tumbling breakup snow-dune chunks & powder puffs from snowy bins on cap (zero allocs).
local function SpawnBreakupPuffs(cap, count, strength, isCinder)
  local bins = cap.bins
  local binsN = CFG.BINS
  local snowyN = 0
  local bestK, bestH = 1, 0
  for k = 1, binsN do
    local hk = bins[k]
    if hk > bestH then bestH = hk; bestK = k end
    if isCinder or hk > CFG.MIN_RENDER_H then
      snowyN = snowyN + 1
      snowyIdx[snowyN] = k
    end
  end
  if snowyN == 0 then
    if not isCinder and bestH <= 0.05 then return 0 end
    snowyN = 1
    snowyIdx[1] = bestK
  end
  local span = cap.right - cap.left
  if span <= 0 then return 0 end
  local binW = span / binsN
  local n = Clamp(floor(count + 0.5), 6, 14)
  for m = 1, n do
    local pick = snowyIdx[((m - 1) % snowyN) + 1]
    local u = (pick - 0.5) / binsN
    local jitter = (random() - 0.5) * binW * 0.75
    local cx = Clamp(cap.left + u * span + jitter, cap.left, cap.right)
    local baseY = CapBaseY(cap, u * 2 - 1)
    local h = bins[pick]
    LaunchBurst(cx, baseY + max(2.0, h * 0.55), strength, isCinder)
  end
  return n
end

-- Spawns one glossy refractive screen-glass snowdrop using weather_drop.tga when screenDrops is enabled (zero allocs).
local function TrySpawnDrip(x, y)
  if not Weather.ScreenDrops() then return false end
  for d = 1, CFG.MAX_DRIPS do
    if not D.active[d] then
      local w = 13.0 + random() * 5.5
      local a = 0.72 + random() * 0.20
      local bloomDur = 0.30
      local holdDur = 0.50 + random() * 0.50
      local slideDist = 70.0 + random() * 100.0
      D.active[d] = true
      D.x[d] = x
      D.y[d] = y
      D.startY[d] = y
      D.vy[d] = 0
      D.age[d] = 0
      D.bloomDur[d] = bloomDur
      D.holdDur[d] = holdDur
      D.slideDist[d] = slideDist
      D.maxAge[d] = bloomDur + holdDur + 4.8 + random() * 2.2
      D.baseW[d] = w
      D.alpha[d] = a
      local tex = D.tex[d]
      SetTexArt(tex, TEX_DROP, 0.94, 0.98, 1.00, "BLEND")
      SetTexQuad(tex, 0, 1, 0.58, 1.0)
      local h = w * 0.85
      tex:SetSize(w * 0.55, h)
      tex:SetAlpha(a * 0.30)
      tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - w * 0.275, y - h * 0.5)
      SetTexShown(tex, true)
      return true
    end
  end
  return false
end

-- Spawns one underside UI element melting droplet along a snowy bin of capIdx using weather_drop.tga (zero allocs).
local function TrySpawnUIDrip(capIdx)
  local cap = capPool[capIdx]
  if not (cap and cap.visible and cap.maxBin >= CFG.UI_DRIP_MIN_SNOW) then return false end
  local slot
  for u = 1, CFG.MAX_UI_DRIPS do
    if not U.active[u] then slot = u; break end
  end
  if not slot then return false end

  local bins = cap.bins
  local binsN = CFG.BINS
  local startK = random(1, binsN)
  local pickK
  for step = 0, binsN - 1 do
    local k = ((startK + step - 1) % binsN) + 1
    if bins[k] >= CFG.UI_DRIP_MIN_SNOW then pickK = k; break end
  end
  if not pickK then return false end

  local span = cap.right - cap.left
  if span <= 0 then return false end
  local uPos = Clamp((pickK - 0.5 + (random() - 0.5) * 0.55) / binsN, 0.04, 0.96)
  local x = cap.left + uPos * span
  local baseY = CapBaseY(cap, uPos * 2 - 1) - 1.5
  local w = 6.0 + random() * 2.2
  local a = 0.72 + random() * 0.18

  U.active[slot] = true
  U.capIdx[slot] = capIdx
  U.uPos[slot] = uPos
  U.x[slot] = x
  U.y[slot] = baseY
  U.startY[slot] = baseY
  U.vy[slot] = 0
  U.age[slot] = 0
  U.hangDur[slot] = 0.40 + random() * 0.30
  U.fallDist[slot] = 35.0 + random() * 75.0
  U.baseW[slot] = w
  U.alpha[slot] = a

  local tex = U.tex[slot]
  SetTexArt(tex, TEX_DROP, 0.90, 0.97, 1.00, "BLEND")
  SetTexQuad(tex, 0, 1, 0.54, 1.0)
  local bw = w * 0.50
  local bh = w * 0.65
  tex:SetSize(bw, bh)
  tex:SetAlpha(a * 0.35)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - bw * 0.5, baseY - bh)
  SetTexShown(tex, true)
  return true
end

-- Evaluates C2-continuous uniform cubic B-spline height on bins[1..binsN] at u in [0, 1] without mutating bins.
local function SampleCapHeight(bins, binsN, u)
  local pos = u * binsN + 0.5
  local i = floor(pos)
  local t = pos - i
  local k0, k1, k2, k3 = i - 1, i, i + 1, i + 2
  local b0 = k0 < 1 and (bins[1] * 0.42) or (k0 > binsN and (bins[binsN] * 0.42) or bins[k0])
  local b1 = k1 < 1 and (bins[1] * 0.42) or (k1 > binsN and (bins[binsN] * 0.42) or bins[k1])
  local b2 = k2 < 1 and (bins[1] * 0.42) or (k2 > binsN and (bins[binsN] * 0.42) or bins[k2])
  local b3 = k3 < 1 and (bins[1] * 0.42) or (k3 > binsN and (bins[binsN] * 0.42) or bins[k3])
  local om = 1.0 - t
  local t2 = t * t
  local t3 = t2 * t
  return (b0 * (om * om * om)
    + b1 * (3.0 * t3 - 6.0 * t2 + 4.0)
    + b2 * (-3.0 * t3 + 3.0 * t2 + 3.0 * t + 1.0)
    + b3 * t3) * 0.1666666667
end

-- Updates a cap slot's smooth C2-interpolated snowbank hills (or ember glow), conforming to flat or curved dome profiles.
local function RenderCap(cap)
  local span = cap.right - cap.left
  if span <= 0 then return end
  local binsN = CFG.BINS
  local maxSegs = CFG.RENDER_SEGS
  local bins, tex = cap.bins, cap.tex
  local isCinder = (S.activeEffect == "cinders")
  local isDome = (cap.shape == "dome" and cap.domeDrop > 0)
  local overhang = isCinder and 1.4 or 1.5
  local total, maxBin = 0, 0
  for k = 1, binsN do
    local hk = bins[k]
    total = total + hk
    if hk > maxBin then maxBin = hk end
  end
  cap.total = total
  cap.maxBin = maxBin

  if total <= 0 then
    for s = 1, maxSegs do SetTexShown(tex[s], false) end
    return
  end

  -- Dense segment spacing + wide calibrated overlap fuses cos^2-feathered hills into a silky continuous drift.
  local segs
  if isDome then
    segs = floor(span / 5.5 + 0.5)
    if segs < 10 then segs = 10 elseif segs > 20 then segs = 20 end
  elseif span <= 56 then
    segs = 8
  else
    segs = floor(span / 10.5 + 0.5)
    if segs < 12 then segs = 12 elseif segs > maxSegs then segs = maxSegs end
  end

  local glowPulse = isCinder and (0.78 + 0.22 * sin(S.simTime * 3.1 + cap.seed)) or 1.0
  local ov = S.overlay
  local dx = span / segs
  local segW = min(span * (isDome and 0.62 or 0.72), dx * (isDome and 3.65 or 3.85))
  local minH = isCinder and 0.25 or CFG.MIN_RENDER_H

  for s = 1, segs do
    local u = (s - 0.5) / segs
    local h = SampleCapHeight(bins, binsN, u)
    local t = tex[s]
    if h > minH then
      local drawH = isCinder and (h * 1.15 + 2.0) or (isDome and (h * 0.92 + 2.4) or (h * 1.12 + 2.8))
      local cx = cap.left + u * span
      local x = cx - segW * 0.5
      if x < cap.left - 2 then x = cap.left - 2 end
      if x + segW > cap.right + 2 then x = cap.right + 2 - segW end
      local normT = u * 2 - 1
      local baseY = CapBaseY(cap, normT) - overhang
      t:SetSize(segW, drawH)
      t:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", x, baseY)
      if isDome then
        local tilt = Clamp(atan(-4.0 * cap.domeDrop * normT / span), -0.55, 0.55)
        SetTexRot(t, tilt)
      else
        SetTexRot(t, 0)
      end
      if isCinder then
        local a = Clamp(h / CFG.MAX_EMBER_H, 0.12, 1.0) * 0.18 * glowPulse
        t:SetAlpha(a)
      else
        local a = h < 1.8 and (0.46 + 0.52 * ((h - minH) / (1.8 - minH))) or 0.98
        t:SetAlpha(Clamp(a, 0.38, 0.98))
      end
      SetTexShown(t, true)
    else
      SetTexShown(t, false)
    end
  end
  for s = segs + 1, maxSegs do
    SetTexShown(tex[s], false)
  end
end

-- Renders the two mirrored corner frost-rime textures on cap proportional to box size (zero allocations).
local function RenderCapFrost(cap)
  local fl, fr = cap.frostL, cap.frostR
  if not (fl and fr) then return end
  if not (cap.visible and S.activeEffect == "snow" and Weather.FrostEffects()) then
    SetTexShown(fl, false)
    SetTexShown(fr, false)
    return
  end
  local alpha = Clamp(cap.frost + cap.gustFrost, 0, 0.85)
  if alpha <= 0.02 then
    SetTexShown(fl, false)
    SetTexShown(fr, false)
    return
  end
  local boxW = cap.right - cap.left
  if boxW <= 12 then
    SetTexShown(fl, false)
    SetTexShown(fr, false)
    return
  end
  local boxH = max(20, cap.top - cap.bottom)
  local fw = Clamp(min(boxW * 0.28, boxW * 0.46), 18, 72)
  local fh = Clamp(min(boxH * 0.72, fw * 0.92), 16, 64)
  local topY = (cap.shape == "dome" and cap.domeDrop > 0) and (cap.top - cap.domeDrop * 0.35) or cap.top
  local shimmer = abs(S.gustX) > 20 and (0.94 + 0.06 * sin(S.simTime * 2.2 + cap.seed)) or 1.0
  local ov = S.overlay
  local drawA = alpha * shimmer

  fl:SetSize(fw, fh)
  fl:SetAlpha(drawA)
  fl:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", cap.left - 2, topY - fh + 2)
  SetTexShown(fl, true)

  fr:SetSize(fw, fh)
  fr:SetAlpha(drawA)
  fr:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", cap.right - fw + 2, topY - fh + 2)
  SetTexShown(fr, true)
end

-- Configures mound art style on every cap slot for snow vs cinders mode.
local function ConfigureCapArt(isCinder)
  for c = 1, CFG.MAX_BOXES do
    local tex = capPool[c].tex
    for s = 1, CFG.RENDER_SEGS do
      if isCinder then
        SetTexArt(tex[s], TEX_MOUND, 1.00, 0.40, 0.08, "ADD")
      else
        SetTexArt(tex[s], TEX_MOUND, 1.00, 1.00, 1.00, "BLEND")
      end
      SetTexQuad(tex[s], 0, 1, 0, 1)
    end
  end
end

-- Returns true if rect (bl, br, bt) closely overlaps an existing rect in registered caps or extPool.
-- Uses a tight 10px vertical band so stacked action bars (~30-44px apart) are never deduplicated against each other.
local function IsDuplicateRect(bl, br, bt, checkCaps)
  local span = br - bl
  if checkCaps then
    for c = 1, CFG.MAX_BOXES do
      local cap = capPool[c]
      if cap.seen and abs(cap.top - bt) <= 10 then
        local ov = min(cap.right, br) - max(cap.left, bl)
        local minW = min(cap.right - cap.left, span)
        if minW > 0 and ov / minW > 0.62 then return true end
      end
    end
  end
  for e = 1, S.extCount do
    local ex = extPool[e]
    if abs(ex.top - bt) <= 10 then
      local ov = min(ex.right, br) - max(ex.left, bl)
      local minW = min(ex.right - ex.left, span)
      if minW > 0 and ov / minW > 0.62 then return true end
    end
  end
  return false
end

-- Records one discovered external rect into extPool when space permits and it is not a duplicate.
-- Returns the populated extPool slot on success, or nil and a skip reason ("cap-full" or "dedup").
local function AddExternalRect(id, bl, br, bb, bt, isChat, frameRef, topPad, unitToken, source, gate, useSel, emBar)
  if S.extCount >= CFG.MAX_EXT_BOXES then return nil, "cap-full" end
  if IsDuplicateRect(bl, br, bt, true) then return nil, "dedup" end
  S.extCount = S.extCount + 1
  local slot = extPool[S.extCount]
  slot.id = id
  slot.frame = frameRef
  slot.left = bl
  slot.right = br
  slot.bottom = bb or (bt - 24)
  slot.top = bt
  slot.topPad = topPad or 0
  slot.isChat = isChat and true or false
  slot.unit = unitToken
  slot.gate = gate
  slot.source = source or "fallback"
  slot.useSelection = useSel and true or false
  slot.emActionBar = emBar and true or false
  slot.shape = "flat"
  slot.domeDrop = 0
  slot.partKind = nil
  slot.partFrame = nil
  slot.clipRef = nil
  slot.clipSide = nil
  return slot, nil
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
    if w ~= nil and h ~= nil and (w < 2 or h < 2) then return false end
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

-- Forward declarations for mutually recursive child visual and text inspection.
local HasVisiblePaintedVisual
local HasVisibleTextDeep

-- Checks vararg regions returned by frame:GetRegions() without allocating a table.
local function HasPaintedRegionVararg(...)
  local n = select("#", ...)
  if n > 36 then n = 36 end
  for i = 1, n do
    if IsPaintedTexture(select(i, ...)) then return true end
  end
  return false
end

-- Checks vararg child frames returned by frame:GetChildren() up to S.visMaxDepth without allocating a table.
local function HasPaintedChildVararg(depth, maxD, ...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    local child = select(i, ...)
    if IsVisiblyShown(child) and HasVisiblePaintedVisual(child, depth, maxD) then
      return true
    end
  end
  return false
end

-- Non-allocating pcall helpers using S.visFrame, S.visDepth, and S.visMaxDepth.
local function PollFrameRegions()
  return HasPaintedRegionVararg(S.visFrame:GetRegions())
end
local function PollFrameChildren()
  return HasPaintedChildVararg(S.visDepth, S.visMaxDepth, S.visFrame:GetChildren())
end

-- Read-only visual check: confirms an external UI frame has a visible painted texture, StatusBar, or Minimap
-- directly or within up to maxDepth (default 3, up to 5 for unit/quest frames) levels of visible child frames.
HasVisiblePaintedVisual = function(frame, depth, maxDepth)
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
  local prevF, prevD, prevM = S.visFrame, S.visDepth, S.visMaxDepth
  if type(frame.GetRegions) == "function" then
    S.visFrame = frame
    local okR, found = pcall(PollFrameRegions)
    S.visFrame = prevF
    if okR and found then return true end
  end
  local d = depth or 0
  local lim = maxDepth or 3
  if d < lim and type(frame.GetChildren) == "function" then
    S.visFrame = frame
    S.visDepth = d + 1
    S.visMaxDepth = lim
    local okC, found = pcall(PollFrameChildren)
    S.visFrame, S.visDepth, S.visMaxDepth = prevF, prevD, prevM
    if okC and found then return true end
  end
  return false
end

-- Returns true when reg is a visible FontString containing non-empty readable text.
local function IsVisibleTextRegion(reg)
  if not IsVisiblyShown(reg) then return false end
  if type(reg.GetObjectType) == "function" then
    local okO, otype = pcall(reg.GetObjectType, reg)
    if not (okO and SafeStr(otype) == "FontString") then return false end
  else
    return false
  end
  if type(reg.GetText) == "function" then
    local okT, txt = pcall(reg.GetText, reg)
    if okT and SafeStr(txt) ~= nil then return true end
  end
  return false
end

-- Checks vararg regions for any visible non-empty FontString without allocating a table.
local function HasTextRegionVararg(...)
  local n = select("#", ...)
  if n > 36 then n = 36 end
  for i = 1, n do
    if IsVisibleTextRegion(select(i, ...)) then return true end
  end
  return false
end

-- Checks vararg child frames for any visible non-empty FontString up to maxD levels deep.
local function HasTextChildVararg(depth, maxD, ...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    local child = select(i, ...)
    if IsVisiblyShown(child) and HasVisibleTextDeep(child, depth, maxD) then
      return true
    end
  end
  return false
end

-- Non-allocating pcall helpers for deep FontString scanning.
local function PollTextRegions()
  return HasTextRegionVararg(S.visFrame:GetRegions())
end
local function PollTextChildren()
  return HasTextChildVararg(S.visDepth, S.visMaxDepth, S.visFrame:GetChildren())
end

-- Read-only deep FontString check up to maxDepth (default 5) child levels for quest trackers.
HasVisibleTextDeep = function(frame, depth, maxDepth)
  if not IsVisiblyShown(frame) then return false end
  local prevF, prevD, prevM = S.visFrame, S.visDepth, S.visMaxDepth
  if type(frame.GetRegions) == "function" then
    S.visFrame = frame
    local okR, found = pcall(PollTextRegions)
    S.visFrame = prevF
    if okR and found then return true end
  end
  local d = depth or 0
  local lim = maxDepth or 5
  if d < lim and type(frame.GetChildren) == "function" then
    S.visFrame = frame
    S.visDepth = d + 1
    S.visMaxDepth = lim
    local okC, found = pcall(PollTextChildren)
    S.visFrame, S.visDepth, S.visMaxDepth = prevF, prevD, prevM
    if okC and found then return true end
  end
  return false
end

-- Returns true when a quest tracker frame has any visible painted visual, Header, tracker module, or FontString up to depth 5.
local function HasVisibleQuestContent(frame)
  if not IsVisiblyShown(frame) then return false end
  if IsVisiblyShown(frame.Header) or IsVisiblyShown(frame.HeaderMenu) then return true end
  if frame == _G.ObjectiveTrackerFrame and IsVisiblyShown(_G.QuestObjectiveTracker) then return true end
  if HasVisiblePaintedVisual(frame, 0, 5) then return true end
  if HasVisibleTextDeep(frame, 0, 5) then return true end
  return false
end

-- Safely checks whether a unit token ("player", "target", "focus", "pet", "boss1") currently exists.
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

-- Safely checks whether a boolean WoW query function (IsInGroup, IsInRaid, etc.) returns true.
local function SafeBoolQuery(fn)
  if type(fn) ~= "function" then return false end
  local ok, val = pcall(fn)
  if not ok then return false end
  if type(issecretvalue) == "function" then
    local okS, sec = pcall(issecretvalue, val)
    if okS and sec then return false end
  end
  return val == true or val == 1
end

-- Safely checks whether the player is currently casting or channeling a spell.
local function SafePlayerCasting()
  if type(UnitCastingInfo) == "function" then
    local ok, name = pcall(UnitCastingInfo, "player")
    if ok and SafeStr(name) ~= nil then return true end
  end
  if type(UnitChannelInfo) == "function" then
    local ok, name = pcall(UnitChannelInfo, "player")
    if ok and SafeStr(name) ~= nil then return true end
  end
  return false
end

-- Safely checks whether the loot window currently has items (when GetNumLootItems is available).
local function SafeHasLoot()
  if type(GetNumLootItems) ~= "function" then return true end
  local ok, n = pcall(GetNumLootItems)
  n = ok and SafeNum(n) or nil
  return n ~= nil and n > 0
end

-- Returns true when a conditional Edit Mode / external gate currently allows the frame to catch snow.
local function PassesGate(gate, unitToken)
  if unitToken and not SafeUnitExists(unitToken) then return false end
  if gate == "party" then return SafeBoolQuery(IsInGroup) and not SafeBoolQuery(IsInRaid) end
  if gate == "raid" then return SafeBoolQuery(IsInRaid) end
  if gate == "cast" then return SafePlayerCasting() end
  return true
end

-- Safely checks whether HUD Edit Mode is currently open so external weather boxes pause during layout editing.
local function IsEditModeOpen()
  local mgr = _G.EditModeManagerFrame
  if not IsFrameObj(mgr) then return false end
  if type(mgr.IsEditModeActive) == "function" then
    local ok, active = pcall(mgr.IsEditModeActive, mgr)
    if ok and active == true then return true end
  end
  if type(mgr.IsShown) == "function" then
    local ok, shown = pcall(mgr.IsShown, mgr)
    if ok and shown == true then return true end
  end
  return false
end

-- Tries to add a visually verified global named frame (read-only) to extPool.
local function TryExternalGlobal(name, idPrefix, isChat, unitToken, maxDepth)
  if S.extCount >= CFG.MAX_EXT_BOXES or IsRadarName(name) then return false end
  if name == "LootFrame" and not SafeHasLoot() then return false end
  local f = _G[name]
  if not IsFrameObj(f) then return false end
  local bl, br, bt, bb = ReadFrameBounds(f, 2, 0, 0.72)
  if not bl then return false end
  if not HasVisiblePaintedVisual(f, 0, maxDepth or 3) then return false end
  return AddExternalRect(idPrefix or name, bl, br, bb, bt, isChat, f, 0, unitToken, "fallback", nil, false, false) ~= nil
end

-- Computes the outer chat top edge above Edit Mode Selection, outer background/parent, and chat tabs (even when faded).
local function LiftChatTopAboveTabs(bl, br, bt, sysFrame)
  local top = bt
  if IsFrameObj(sysFrame) and IsFrameObj(sysFrame.Selection) then
    local sl, sr, _, st = ReadRectRaw(sysFrame.Selection)
    if sl and sr >= bl - 32 and sl <= br + 32 and st > top and (st - bt) <= 64 then
      top = st
    end
  end
  if IsFrameObj(sysFrame) and type(sysFrame.GetParent) == "function" then
    local okP, parent = pcall(sysFrame.GetParent, sysFrame)
    if okP and IsFrameObj(parent) and parent ~= UIParent and parent ~= WorldFrame then
      local pl, pr, pt = ReadFrameBounds(parent, 2, 0, 0.72)
      if pl and pr >= bl - 32 and pl <= br + 32 and pt > top and (pt - bt) <= 64 then
        top = pt
      end
    end
  end
  local bg = _G.ChatFrame1Background
  if IsFrameObj(bg) then
    local okS, shown = true, true
    if type(bg.IsShown) == "function" then okS, shown = pcall(bg.IsShown, bg) end
    if okS and shown then
      local gl, gr, _, gt = ReadRectRaw(bg)
      if gl and gr >= bl - 32 and gl <= br + 32 and gt > top and (gt - bt) <= 64 then
        top = gt
      end
    end
  end
  for i = 1, #EXT_CHAT_TABS do
    local tab = _G[EXT_CHAT_TABS[i]]
    if IsFrameObj(tab) then
      local okS, shown = true, true
      if type(tab.IsShown) == "function" then okS, shown = pcall(tab.IsShown, tab) end
      if okS and shown then
        local tl, tr, _, tt = ReadRectRaw(tab)
        if tl and tr >= bl - 24 and tl <= br + 24 and tt > top and (tt - bt) <= 56 then
          top = tt + 2
        end
      end
    end
  end
  return top
end

-- Discovers the outer chat frame (preferring Flare/ElvUI outer panel or lifting ChatFrame1 above its tab dock).
local function DiscoverChatBox()
  for i = 1, #EXT_CHAT_CONTAINERS do
    local name = EXT_CHAT_CONTAINERS[i]
    if not IsRadarName(name) then
      local f = _G[name]
      if IsFrameObj(f) then
        local bl, br, bt, bb = ReadFrameBounds(f, 2, 0, 0.72)
        if bl and HasVisiblePaintedVisual(f, 0) then
          local outerTop = LiftChatTopAboveTabs(bl, br, bt, f)
          return AddExternalRect("ext.chat", bl, br, bb, outerTop, true, f, outerTop - bt, nil, "fallback", nil, false, false)
        end
      end
    end
  end

  local cf = _G.ChatFrame1
  if IsFrameObj(cf) and type(cf.GetParent) == "function" then
    local okP, parent = pcall(cf.GetParent, cf)
    if okP and IsFrameObj(parent) and parent ~= UIParent and parent ~= WorldFrame then
      local okN, pName
      if type(parent.GetName) == "function" then okN, pName = pcall(parent.GetName, parent) end
      pName = okN and SafeStr(pName) or nil
      if not IsRadarName(pName) then
        local bl, br, bt, bb = ReadFrameBounds(parent, 2, 0, 0.65)
        if bl and HasVisiblePaintedVisual(parent, 0) then
          local outerTop = LiftChatTopAboveTabs(bl, br, bt, cf)
          return AddExternalRect("ext.chat", bl, br, bb, outerTop, true, parent, outerTop - bt, nil, "fallback", nil, false, false)
        end
      end
    end
  end

  for i = 1, #EXT_CHAT_BASE do
    local name = EXT_CHAT_BASE[i]
    local f = _G[name]
    if IsFrameObj(f) then
      local bl, br, bt, bb = ReadFrameBounds(f, 2, 0, 0.72)
      if bl and HasVisiblePaintedVisual(f, 0) then
        local outerTop = LiftChatTopAboveTabs(bl, br, bt, f)
        return AddExternalRect("ext.chat", bl, br, bb, outerTop, true, f, outerTop - bt, nil, "fallback", nil, false, false)
      end
    end
  end
  return false
end

-- Resolves an action button's slot number safely via btn.action, btn:CalculateAction(), ActionButton_CalculateAction, or GetAttribute("action").
local function ResolveActionSlot(btn)
  local slot = SafeNum(btn.action)
  if slot and slot > 0 then return slot end
  if type(btn.CalculateAction) == "function" then
    local okM, calc = pcall(btn.CalculateAction, btn)
    slot = okM and SafeNum(calc) or nil
    if slot and slot > 0 then return slot end
  end
  if type(ActionButton_CalculateAction) == "function" then
    local okC, calc = pcall(ActionButton_CalculateAction, btn)
    slot = okC and SafeNum(calc) or nil
    if slot and slot > 0 then return slot end
  end
  if type(btn.GetAttribute) == "function" then
    local okA, attr = pcall(btn.GetAttribute, btn, "action")
    slot = okA and SafeNum(attr) or nil
    if slot and slot > 0 then return slot end
  end
  return nil
end

-- Returns true when an action, stance, pet, bag, or micro button is visibly active (icon texture, HasAction, or painted slot artwork).
local function IsOccupiedActionButton(btn, iconName, kind)
  if type(btn.GetWidth) == "function" and type(btn.GetHeight) == "function" then
    local okW, w = pcall(btn.GetWidth, btn)
    local okH, h = pcall(btn.GetHeight, btn)
    w = okW and SafeNum(w) or nil
    h = okH and SafeNum(h) or nil
    if w and (w < 14 or w > 120) then return false end
    if h and (h < 14 or h > 120) then return false end
  end

  if IsFrameObj(btn.icon) and IsPaintedTexture(btn.icon) then return true end
  if IsFrameObj(btn.Icon) and IsPaintedTexture(btn.Icon) then return true end
  if iconName then
    if IsPaintedTexture(_G[iconName]) then return true end
  elseif type(btn.GetName) == "function" then
    local okN, bName = pcall(btn.GetName, btn)
    bName = okN and SafeStr(bName) or nil
    if bName and IsPaintedTexture(_G[bName .. "Icon"]) then return true end
  end

  if IsFrameObj(btn.SlotBackground) and IsPaintedTexture(btn.SlotBackground) then return true end
  if IsFrameObj(btn.Border) and IsPaintedTexture(btn.Border) then return true end
  if type(btn.GetNormalTexture) == "function" then
    local okN, nt = pcall(btn.GetNormalTexture, btn)
    if okN and IsPaintedTexture(nt) then return true end
  end

  if kind == "chrome" then
    return HasVisiblePaintedVisual(btn, 1)
  end

  if kind == "action" and type(HasAction) == "function" then
    local slot = ResolveActionSlot(btn)
    if slot ~= nil then
      local okH, has = pcall(HasAction, slot)
      if okH then
        if type(issecretvalue) == "function" then
          local okS, sec = pcall(issecretvalue, has)
          if okS and sec then return false end
        end
        if has == true or has == 1 then return true end
      end
    end
  end
  return false
end

-- Synthesizes clean horizontal action/bag/micro bar row rects strictly from visible occupied buttons (zero allocations).
local function DiscoverActionBars()
  local n = 0
  local bL, bR, bB, bT, bW, bIdx = BTN.l, BTN.r, BTN.b, BTN.t, BTN.w, BTN.idx
  for i = 1, #ACTION_BTN_SPECS do
    if n >= CFG.MAX_COLLECT_BTNS then break end
    local spec = ACTION_BTN_SPECS[i]
    local btn = _G[spec.name]
    if IsFrameObj(btn) then
      local bl, br, bt, bb = ReadFrameBounds(btn, 0, 0, 0.25)
      if bl and IsOccupiedActionButton(btn, spec.iconName, spec.kind) then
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
          bB[n] = bb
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
      local runL, runR, runB, runT = bL[first], bR[first], bB[first], bT[first]
      local runW, runCount = bW[first], 1

      for i = pos + 1, bandEnd do
        local k = bIdx[i]
        local avgW = runW / runCount
        local maxGap = max(18, avgW * 0.75)
        if bL[k] - runR <= maxGap then
          if bR[k] > runR then runR = bR[k] end
          if bB[k] < runB then runB = bB[k] end
          if bT[k] > runT then runT = bT[k] end
          runW = runW + bW[k]
          runCount = runCount + 1
        else
          if runCount >= 2 and (runR - runL) >= 40 and rowNum < CFG.MAX_EXT_BOXES then
            rowNum = rowNum + 1
            AddExternalRect(BAR_ROW_IDS[rowNum], runL, runR, runB, runT, false, nil, 0, nil, "fallback", nil, false, false)
          end
          runL, runR, runB, runT = bL[k], bR[k], bB[k], bT[k]
          runW, runCount = bW[k], 1
        end
      end

      if runCount >= 2 and (runR - runL) >= 40 and rowNum < CFG.MAX_EXT_BOXES then
        rowNum = rowNum + 1
        AddExternalRect(BAR_ROW_IDS[rowNum], runL, runR, runB, runT, false, nil, 0, nil, "fallback", nil, false, false)
      end
    end

    pos = bandEnd + 1
  end
end

-- Returns true if an Edit Mode frame name is on the strict skip list or belongs to Grand Radar.
local function IsSkippedEditModeName(name)
  if not name then return false end
  if IsRadarName(name) or EM.SKIP_NAMES[name] then return true end
  for i = 1, #EM.SKIP_PATTERNS do
    if name:find(EM.SKIP_PATTERNS[i], 1, true) then return true end
  end
  return false
end

-- Returns true when frameRef is already registered by a Grand addon in GrandThemeLink.weather.
local function IsRegisteredGrandFrame(frameRef)
  local boxes = Kit.ListWeatherBoxes()
  for i = 1, #boxes do
    if boxes[i].frame == frameRef then return true end
  end
  return false
end

-- Classifies an Edit Mode system frame against the strict allowlist (returns spec table or nil to skip).
local function ClassifyEditModeFrame(sys, name)
  if IsSkippedEditModeName(name) then return nil end
  if name then
    local byName = EM.ALLOW_NAMES[name]
    if byName then return byName end
    if name:sub(1, 11) == "DamageMeter" then return EM.SPEC_METER end
  end
  local sysEnum = type(Enum) == "table" and Enum.EditModeSystem
  if type(sysEnum) == "table" then
    local code = SafeNum(sys.system)
    if code ~= nil then
      if code == sysEnum.ChatFrame then return EM.SPEC_CHAT
      elseif code == sysEnum.Minimap then return EM.SPEC_MINIMAP
      elseif code == sysEnum.ObjectiveTracker then return EM.SPEC_QUEST
      elseif code == sysEnum.DamageMeter then return EM.SPEC_METER
      elseif code == sysEnum.ActionBar then return EM.SPEC_BAR
      elseif code == sysEnum.MicroMenu or code == sysEnum.Bags then return EM.SPEC_CHROME
      elseif code == sysEnum.CastBar then return EM.SPEC_CAST
      elseif code == sysEnum.UnitFrame then
        local idxEnum = Enum.EditModeUnitFrameSystemIndices
        local idx = SafeNum(sys.systemIndex)
        if type(idxEnum) == "table" and idx ~= nil then
          if idx == idxEnum.Player then return EM.SPEC_PLAYER
          elseif idx == idxEnum.Target then return EM.SPEC_TARGET
          elseif idx == idxEnum.Focus then return EM.SPEC_FOCUS
          elseif idx == idxEnum.Pet then return EM.SPEC_PET
          elseif idx == idxEnum.Party then return EM.SPEC_PARTY
          elseif idx == idxEnum.Raid then return EM.SPEC_RAID
          elseif idx == idxEnum.Boss then return EM.SPEC_BOSS
          end
        end
      end
    end
  end
  return nil
end

-- Reads an Edit Mode system frame's rect, optionally refining with sys.Selection when it tightly wraps sys.
local function ReadEditModeRect(sys, preferSelection)
  local bl, br, bt, bb = ReadFrameBounds(sys, 2, 0, 0.72)
  local usedSel = false
  if IsFrameObj(sys.Selection) then
    local sl, sr, sb, st = ReadRectRaw(sys.Selection)
    if sl and (sr - sl) >= 20 and (st - sb) >= 14 and (sr - sl) <= S.screenW * 0.72 and st >= 10 and st <= S.screenH + 4 then
      if not bl then
        bl, br, bb, bt, usedSel = sl + 2, sr - 2, sb, st, true
      elseif preferSelection then
        local sysW, sysH = br - bl, bt - bb
        local selW, selH = sr - sl, st - sb
        local ov = min(br, sr) - max(bl, sl)
        if ov > 0 and selW <= max(sysW * 1.15, sysW + 24) and selH <= max(sysH * 1.25, sysH + 40) then
          bl, br, bb, bt, usedSel = sl + 2, sr - 2, sb, st, true
        end
      end
    end
  end
  if not bl then return nil end
  return bl, br, bb, bt, usedSel
end

-- Records one skipped visible Edit Mode system frame and its reason for /gdebug weather diagnostics.
local function RecordEMSkip(name, idx, reason)
  if EM.skipCount >= CFG.MAX_EM_SKIP_LOG then return end
  EM.skipCount = EM.skipCount + 1
  local slot = EM.SKIPS[EM.skipCount]
  slot.name = name or EM.SYS_IDS[idx]
  slot.reason = reason
end

-- Returns cached "<prefix>.portrait" and "<prefix>.bar" IDs without per-tick string allocations.
local function GetUnitPartIds(prefix)
  local pid = EM.PORTRAIT_IDS[prefix]
  local bid = EM.BAR_PART_IDS[prefix]
  if not pid then
    pid = prefix .. ".portrait"
    bid = prefix .. ".bar"
    EM.PORTRAIT_IDS[prefix] = pid
    EM.BAR_PART_IDS[prefix] = bid
  end
  return pid, bid
end

-- Returns cached multi-row bar ID ("<boxId>" for row 1, "<boxId>.<row>" for subsequent rows).
local function GetBarSubId(boxId, rowIdx)
  if rowIdx <= 1 then return boxId end
  local bucket = EM.BAR_ROW_SUB[boxId]
  if not bucket then
    bucket = {}
    EM.BAR_ROW_SUB[boxId] = bucket
  end
  local id = bucket[rowIdx]
  if not id then
    id = boxId .. "." .. rowIdx
    bucket[rowIdx] = id
  end
  return id
end

-- Validates a candidate portrait region/frame against unit frame bounds and circular portrait proportions.
local function ReadPortraitRect(obj, uL, uR, uB, uT, strictScan)
  if not IsFrameObj(obj) or obj == S.scanExclude or not IsVisiblyShown(obj) then return nil end
  local pl, pr, pb, pt = ReadRectRaw(obj)
  if not pl then return nil end
  local pw, ph = pr - pl, pt - pb
  local minD = strictScan and 36 or 28
  local maxD = strictScan and 86 or 96
  if pw < minD or pw > maxD or ph < minD or ph > maxD then return nil end
  local aspect = pw / ph
  if strictScan then
    if aspect < 0.78 or aspect > 1.28 then return nil end
  else
    if aspect < 0.72 or aspect > 1.38 then return nil end
  end
  local uW = uR - uL
  if uW > 0 and pw >= uW * (strictScan and 0.60 or 0.65) then return nil end
  if pl < uL - 28 or pr > uR + 28 or pb < uB - 28 or pt > uT + 28 then return nil end
  return pl, pr, pb, pt
end

-- Scores a scanned square portrait candidate (higher score prefers expected side and typical ~52-68px portrait size).
local function ConsiderPortraitCandidate(obj, isRegion)
  if isRegion then
    if not IsPaintedTexture(obj) then return end
  else
    if not HasVisiblePaintedVisual(obj, 0, 1) then return end
  end
  local pl, pr, pb, pt = ReadPortraitRect(obj, S.scanUL, S.scanUR, S.scanUB, S.scanUT, true)
  if not pl then return end
  local pw, ph = pr - pl, pt - pb
  local aspectPen = abs(1.0 - (pw / ph)) * 30
  local uMid = (S.scanUL + S.scanUR) * 0.5
  local pMid = (pl + pr) * 0.5
  local sideBonus = 0
  if S.scanUnit == "player" then
    sideBonus = (pMid <= uMid) and 25 or -10
  else
    sideBonus = (pMid >= uMid) and 25 or -10
  end
  local score = min(pw, ph) + sideBonus - aspectPen
  if score > S.scanBestScore then
    S.scanBestScore = score
    S.scanBest = obj
  end
end

-- Forward declaration for recursive portrait child scanner.
local ScanPortraitChildren

-- Inspects vararg regions of a unit frame for a circular portrait texture without allocating a table.
local function ScanPortraitRegionsVararg(...)
  local n = select("#", ...)
  if n > 36 then n = 36 end
  for i = 1, n do
    ConsiderPortraitCandidate(select(i, ...), true)
  end
end

-- Inspects vararg child frames of a unit frame for a circular portrait frame or texture up to S.scanMaxDepth.
local function ScanPortraitChildrenVararg(depth, ...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    local ch = select(i, ...)
    if IsFrameObj(ch) and ch ~= S.scanExclude and IsVisiblyShown(ch) then
      ConsiderPortraitCandidate(ch, false)
      ScanPortraitChildren(ch, depth)
    end
  end
end

-- Non-allocating pcall wrappers for portrait region/child traversal.
local function PollPortraitRegions()
  ScanPortraitRegionsVararg(S.scanFrame:GetRegions())
end
local function PollPortraitChildren()
  ScanPortraitChildrenVararg(S.scanDepth, S.scanFrame:GetChildren())
end

-- Recursively scans visible children and regions of frame up to S.scanMaxDepth for a square portrait region.
ScanPortraitChildren = function(frame, depth)
  local prevF, prevD = S.scanFrame, S.scanDepth
  if type(frame.GetRegions) == "function" then
    S.scanFrame = frame
    pcall(PollPortraitRegions)
    S.scanFrame = prevF
  end
  if depth < S.scanMaxDepth and type(frame.GetChildren) == "function" then
    S.scanFrame = frame
    S.scanDepth = depth + 1
    pcall(PollPortraitChildren)
    S.scanFrame, S.scanDepth = prevF, prevD
  end
end

-- Locates the visible circular portrait object on PlayerFrame, TargetFrame, or FocusFrame (Retail/Forever/Classic/Flare).
local function FindUnitPortrait(frame, unitToken, uL, uR, uB, uT)
  S.scanExclude = IsFrameObj(frame.Selection) and frame.Selection or nil
  local pfc = IsFrameObj(frame.PlayerFrameContainer) and frame.PlayerFrameContainer or nil
  if pfc then
    if ReadPortraitRect(pfc.PlayerPortrait, uL, uR, uB, uT, false) then return pfc.PlayerPortrait end
    if ReadPortraitRect(pfc.Portrait, uL, uR, uB, uT, false) then return pfc.Portrait end
  end
  local tfc = IsFrameObj(frame.TargetFrameContainer) and frame.TargetFrameContainer or nil
  if tfc then
    if ReadPortraitRect(tfc.Portrait, uL, uR, uB, uT, false) then return tfc.Portrait end
  end
  local pc = IsFrameObj(frame.PortraitContainer) and frame.PortraitContainer or nil
  if pc then
    if ReadPortraitRect(pc.Portrait, uL, uR, uB, uT, false) then return pc.Portrait end
    if ReadPortraitRect(pc.portrait, uL, uR, uB, uT, false) then return pc.portrait end
  end
  local pf = IsFrameObj(frame.PortraitFrame) and frame.PortraitFrame or nil
  if pf then
    if ReadPortraitRect(pf.Portrait, uL, uR, uB, uT, false) then return pf.Portrait end
    if ReadPortraitRect(pf.portrait, uL, uR, uB, uT, false) then return pf.portrait end
    if ReadPortraitRect(pf, uL, uR, uB, uT, false) then return pf end
  end
  if ReadPortraitRect(frame.Portrait, uL, uR, uB, uT, false) then return frame.Portrait end
  if ReadPortraitRect(frame.portrait, uL, uR, uB, uT, false) then return frame.portrait end

  if unitToken == "player" then
    if ReadPortraitRect(_G.PlayerPortrait, uL, uR, uB, uT, false) then return _G.PlayerPortrait end
    if ReadPortraitRect(_G.PlayerFramePortrait, uL, uR, uB, uT, false) then return _G.PlayerFramePortrait end
  elseif unitToken == "target" then
    if ReadPortraitRect(_G.TargetFramePortrait, uL, uR, uB, uT, false) then return _G.TargetFramePortrait end
  elseif unitToken == "focus" then
    if ReadPortraitRect(_G.FocusFramePortrait, uL, uR, uB, uT, false) then return _G.FocusFramePortrait end
  end

  S.scanUL, S.scanUR, S.scanUB, S.scanUT = uL, uR, uB, uT
  S.scanUnit = unitToken
  S.scanBest = nil
  S.scanBestScore = -1e9
  S.scanMaxDepth = 4
  ScanPortraitChildren(frame, 0)
  return S.scanBest
end

-- Validates a candidate rectangular health/name bar region against unit bounds and portrait non-overlap.
local function ReadUnitBarRect(obj, uL, uR, uB, uT, pL, pR)
  if not IsFrameObj(obj) or obj == S.scanExclude or not IsVisiblyShown(obj) then return nil end
  local bl, br, bb, bt = ReadRectRaw(obj)
  if not bl then return nil end
  local bw, bh = br - bl, bt - bb
  if bw < 56 or bh < 8 or bh > 96 or bw <= bh * 1.15 then return nil end
  if bl < uL - 24 or br > uR + 24 or bb < uB - 24 or bt > uT + 24 then return nil end
  if pL and pR then
    local pMid = (pL + pR) * 0.5
    local uMid = (uL + uR) * 0.5
    local clipL, clipR = bl, br
    if pMid <= uMid then
      if pR + 1 > clipL then clipL = pR + 1 end
    else
      if pL - 1 < clipR then clipR = pL - 1 end
    end
    if (clipR - clipL) < 36 then return nil end
  end
  return bl, br, bb, bt
end

-- Forward declaration for recursive unit health-bar child scanner.
local ScanUnitBarChildren

-- Evaluates a child frame as a horizontal unit health-bar candidate (prefers StatusBars and topmost wide bars).
local function ConsiderUnitBarCandidate(ch)
  local bl, br, bb, bt = ReadUnitBarRect(ch, S.scanUL, S.scanUR, S.scanUB, S.scanUT, S.scanPL, S.scanPR)
  if not bl then return end
  local isStatus = false
  if type(ch.GetObjectType) == "function" then
    local okO, otype = pcall(ch.GetObjectType, ch)
    if okO and SafeStr(otype) == "StatusBar" then isStatus = true end
  end
  if not isStatus and not HasVisiblePaintedVisual(ch, 0, 1) then return end
  local bw = br - bl
  local score = (isStatus and 80 or 0) + bw + (bt - S.scanUB) * 1.6
  if score > S.scanBestScore then
    S.scanBestScore = score
    S.scanBest = ch
  end
end

-- Inspects vararg child frames of a unit frame up to depth 5 for a horizontal health/name bar.
local function ScanUnitBarChildrenVararg(depth, ...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    local ch = select(i, ...)
    if IsFrameObj(ch) and ch ~= S.scanExclude and IsVisiblyShown(ch) then
      ConsiderUnitBarCandidate(ch)
      if depth < S.scanMaxDepth then
        ScanUnitBarChildren(ch, depth)
      end
    end
  end
end

-- Non-allocating pcall wrapper for unit health-bar child traversal.
local function PollUnitBarChildren()
  ScanUnitBarChildrenVararg(S.scanDepth, S.scanFrame:GetChildren())
end

-- Recursively scans visible child frames up to depth 5 for a wide horizontal unit bar.
ScanUnitBarChildren = function(frame, depth)
  if type(frame.GetChildren) ~= "function" then return end
  local prevF, prevD = S.scanFrame, S.scanDepth
  S.scanFrame = frame
  S.scanDepth = depth + 1
  pcall(PollUnitBarChildren)
  S.scanFrame, S.scanDepth = prevF, prevD
end

-- Locates the visible rectangular health/name bar container on PlayerFrame, TargetFrame, or FocusFrame.
local function FindUnitHealthBar(frame, unitToken, uL, uR, uB, uT, pL, pR)
  S.scanExclude = IsFrameObj(frame.Selection) and frame.Selection or nil
  local pMain = IsFrameObj(frame.PlayerFrameContent) and IsFrameObj(frame.PlayerFrameContent.PlayerFrameContentMain)
    and frame.PlayerFrameContent.PlayerFrameContentMain or nil
  if pMain then
    local hc = IsFrameObj(pMain.HealthBarsContainer) and pMain.HealthBarsContainer or nil
    if hc then
      if ReadUnitBarRect(hc.HealthBar, uL, uR, uB, uT, pL, pR) then return hc.HealthBar end
      if ReadUnitBarRect(hc, uL, uR, uB, uT, pL, pR) then return hc end
    end
    if ReadUnitBarRect(pMain.HealthBar, uL, uR, uB, uT, pL, pR) then return pMain.HealthBar end
    if ReadUnitBarRect(pMain.HealthBarArea, uL, uR, uB, uT, pL, pR) then return pMain.HealthBarArea end
  end

  local tMain = IsFrameObj(frame.TargetFrameContent) and IsFrameObj(frame.TargetFrameContent.TargetFrameContentMain)
    and frame.TargetFrameContent.TargetFrameContentMain or nil
  if tMain then
    local hc = IsFrameObj(tMain.HealthBarsContainer) and tMain.HealthBarsContainer or nil
    if hc then
      if ReadUnitBarRect(hc.HealthBar, uL, uR, uB, uT, pL, pR) then return hc.HealthBar end
      if ReadUnitBarRect(hc, uL, uR, uB, uT, pL, pR) then return hc end
    end
    if ReadUnitBarRect(tMain.HealthBar, uL, uR, uB, uT, pL, pR) then return tMain.HealthBar end
    if ReadUnitBarRect(tMain.HealthBarArea, uL, uR, uB, uT, pL, pR) then return tMain.HealthBarArea end
  end

  if ReadUnitBarRect(frame.HealthBarsContainer, uL, uR, uB, uT, pL, pR) then return frame.HealthBarsContainer end
  if ReadUnitBarRect(frame.HealthBar, uL, uR, uB, uT, pL, pR) then return frame.HealthBar end
  if ReadUnitBarRect(frame.healthbar, uL, uR, uB, uT, pL, pR) then return frame.healthbar end
  if ReadUnitBarRect(frame.Health, uL, uR, uB, uT, pL, pR) then return frame.Health end

  if unitToken == "player" then
    if ReadUnitBarRect(_G.PlayerFrameHealthBar, uL, uR, uB, uT, pL, pR) then return _G.PlayerFrameHealthBar end
  elseif unitToken == "target" then
    if ReadUnitBarRect(_G.TargetFrameHealthBar, uL, uR, uB, uT, pL, pR) then return _G.TargetFrameHealthBar end
  elseif unitToken == "focus" then
    if ReadUnitBarRect(_G.FocusFrameHealthBar, uL, uR, uB, uT, pL, pR) then return _G.FocusFrameHealthBar end
  end

  S.scanUL, S.scanUR, S.scanUB, S.scanUT = uL, uR, uB, uT
  S.scanPL, S.scanPR = pL, pR
  S.scanBest = nil
  S.scanBestScore = -1e9
  S.scanMaxDepth = 5
  ScanUnitBarChildren(frame, 0)
  return S.scanBest
end

-- Computes optional vertical topPad when a visible painted Classic name bar sits directly above a unit health bar.
local function UnitNameBarTopPad(frame, unitToken, bL, bR, bT)
  local cand
  if unitToken == "target" then
    local tMain = IsFrameObj(frame.TargetFrameContent) and IsFrameObj(frame.TargetFrameContent.TargetFrameContentMain)
      and frame.TargetFrameContent.TargetFrameContentMain or nil
    cand = (tMain and IsFrameObj(tMain.ReputationColor) and tMain.ReputationColor) or _G.TargetFrameNameBackground
  elseif unitToken == "focus" then
    cand = _G.FocusFrameNameBackground
  end
  if not (IsFrameObj(cand) and IsPaintedTexture(cand)) then return 0 end
  local nl, nr, _, nt = ReadRectRaw(cand)
  if nl and nr >= bL - 12 and nl <= bR + 12 and nt > bT + 2 and (nt - bT) <= 24 then
    return nt - bT
  end
  return 0
end

-- Splits a visible PlayerFrame, TargetFrame, or FocusFrame into two tightly fitted boxes:
-- "<prefix>.portrait" (curved dome over the circular portrait) and "<prefix>.bar" (flat clipped health/name bar).
-- Returns true when both parts were registered, or false so the caller falls back to the single main frame rect.
local function DiscoverUnitFrameParts(frame, keyPrefix, unitToken, source, gate)
  if unitToken ~= "player" and unitToken ~= "target" and unitToken ~= "focus" then return false end
  if S.extCount > CFG.MAX_EXT_BOXES - 2 then return false end
  local uL, uR, uB, uT = ReadEditModeRect(frame, false)
  if not uL then
    local fL, fR, fT, fB = ReadFrameBounds(frame, 0, 0, 0.72)
    if not fL then return false end
    uL, uR, uB, uT = fL, fR, fB, fT
  end

  local portraitObj = FindUnitPortrait(frame, unitToken, uL, uR, uB, uT)
  if not portraitObj then return false end
  local pL, pR, pB, pT = ReadRectRaw(portraitObj)
  if not pL then return false end

  local barObj = FindUnitHealthBar(frame, unitToken, uL, uR, uB, uT, pL, pR)
  local bL, bR, bB, bT
  if barObj then
    bL, bR, bB, bT = ReadRectRaw(barObj)
  else
    -- Synthesize flat bar side from the unit frame itself when only the portrait is a separate child.
    local pMid = (pL + pR) * 0.5
    local uMid = (uL + uR) * 0.5
    if (pMid <= uMid and (uR - pR) >= 48) or (pMid > uMid and (pL - uL) >= 48) then
      barObj = frame
      bL, bR, bB, bT = uL, uR, uB, uT
    end
  end
  if not (barObj and bL) then return false end

  local pW = pR - pL
  local pInset = Clamp(pW * 0.12, 3, 12)
  local domeDrop = Clamp(pW * 0.35, 8, 16)
  local portL, portR = pL + pInset, pR - pInset
  if (portR - portL) < 18 then return false end

  local pMidX = (pL + pR) * 0.5
  local refMidX = (barObj == frame) and ((uL + uR) * 0.5) or ((bL + bR) * 0.5)
  local clipSide, barL, barR
  if pMidX <= refMidX then
    clipSide = "left"
    barL = max(bL, pR + 1)
    barR = bR - 2
  else
    clipSide = "right"
    barL = bL + 2
    barR = min(bR, pL - 1)
  end
  if (barR - barL) < 28 then return false end

  local barPad = (barObj ~= frame) and UnitNameBarTopPad(frame, unitToken, barL, barR, bT) or 0
  local portId, barId = GetUnitPartIds(keyPrefix)
  local pSlot = AddExternalRect(portId, portL, portR, pB, pT, false, frame, 0, unitToken, source, gate, false, false)
  if not pSlot then return false end
  pSlot.shape = "dome"
  pSlot.domeDrop = domeDrop
  pSlot.partKind = "unit_portrait"
  pSlot.partFrame = portraitObj

  local bSlot = AddExternalRect(barId, barL, barR, bB, bT + barPad, false, frame, barPad, unitToken, source, gate, false, false)
  if not bSlot then
    -- Roll back portrait slot if bar failed deduplication so we fall back cleanly.
    S.extCount = S.extCount - 1
    return false
  end
  bSlot.shape = "flat"
  bSlot.domeDrop = 0
  bSlot.partKind = "unit_bar"
  bSlot.partFrame = barObj
  bSlot.clipRef = portraitObj
  bSlot.clipSide = clipSide
  return true
end

-- Resolves a quest tracker's visible bounds, anchoring cleanly to its visible Header top when aligned.
local function ResolveQuestTrackerBounds(frame, preferSelection)
  local bl, br, bb, bt, usedSel = ReadEditModeRect(frame, preferSelection)
  if not bl then
    local fL, fR, fT, fB = ReadFrameBounds(frame, 2, 0, 0.72)
    if not fL then return nil end
    bl, br, bb, bt, usedSel = fL, fR, fB, fT, false
  end

  local headerObj
  local hCand1 = IsFrameObj(frame.Header) and frame.Header or nil
  local hCand2 = IsFrameObj(frame.HeaderMenu) and frame.HeaderMenu or nil
  local qot = (frame == _G.ObjectiveTrackerFrame and IsFrameObj(_G.QuestObjectiveTracker)) and _G.QuestObjectiveTracker or nil
  local hCand3 = (qot and IsFrameObj(qot.Header)) and qot.Header or nil
  for idx = 1, 3 do
    local cand = idx == 1 and hCand1 or (idx == 2 and hCand2 or hCand3)
    if cand and IsVisiblyShown(cand) then
      local hl, hr, hb, ht = ReadRectRaw(cand)
      if hl and hr >= bl - 32 and hl <= br + 32 and abs(ht - bt) <= 48 then
        headerObj = cand
        if ht >= bt - 12 then bt = ht end
        if hb < bb then bb = hb end
        break
      end
    end
  end

  -- Expand bottom if the outer tracker anchor frame itself has collapsed height while child blocks extend downward.
  if (bt - bb) <= 24 then
    local b1 = IsFrameObj(frame.BlocksFrame) and frame.BlocksFrame or nil
    local b2 = IsFrameObj(frame.ContentsFrame) and frame.ContentsFrame or nil
    for idx = 1, 3 do
      local blk = idx == 1 and b1 or (idx == 2 and b2 or qot)
      if blk and IsVisiblyShown(blk) then
        local _, _, cb = ReadRectRaw(blk)
        if cb and cb < bb then bb = cb end
      end
    end
  end

  if (br - bl) < 40 then return nil end
  if (bt - bb) <= 24 and not (headerObj and (bt - bb) >= 18) then return nil end
  return bl, br, bb, bt, usedSel, headerObj
end

-- Tries to add a fallback quest tracker global frame verifying up to 5 child levels of visuals, headers, or text.
local function TryExternalQuest(name)
  if S.extCount >= CFG.MAX_EXT_BOXES or IsRadarName(name) then return false end
  local f = _G[name]
  if not (IsFrameObj(f) and IsVisiblyShown(f)) then return false end
  if not HasVisibleQuestContent(f) then return false end
  local bl, br, bb, bt, usedSel, headerObj = ResolveQuestTrackerBounds(f, false)
  if not bl then return false end
  local slot = AddExternalRect("ext.quest", bl, br, bb, bt, false, f, 0, nil, "fallback", nil, usedSel, false)
  if not slot then return false end
  slot.partKind = "quest"
  slot.partFrame = headerObj
  return true
end

-- Adds one candidate action button to the BTN scratch buffer if visible, active, and not already collected.
local function CollectActionBarButton(btn, icoName, bKind, requireBtnSize)
  if not IsFrameObj(btn) or btn == S.scanExclude then return end
  S.scanBtnFound = S.scanBtnFound + 1
  local bl, br, bt, bb = ReadFrameBounds(btn, 0, 0, 0.25)
  if not bl then return end
  if requireBtnSize then
    local bw, bh = br - bl, bt - bb
    if bw < 20 or bw > 64 or bh < 20 or bh > 64 then return end
  end
  if not IsOccupiedActionButton(btn, icoName, bKind) then return end
  local bL, bR, bB, bT, bW, bIdx = BTN.l, BTN.r, BTN.b, BTN.t, BTN.w, BTN.idx
  local n = S.scanBtnVis
  if n >= CFG.MAX_COLLECT_BTNS then return end
  for j = 1, n do
    if abs(bL[j] - bl) <= 4 and abs(bT[j] - bt) <= 4 then return end
  end
  n = n + 1
  bL[n], bR[n], bB[n], bT[n], bW[n], bIdx[n] = bl, br, bb, bt, br - bl, n
  S.scanBtnVis = n
end

-- Scans vararg children of an Edit Mode action bar container for visible active button frames (20..64px).
local function CollectBarChildrenVararg(...)
  local n = select("#", ...)
  if n > 32 then n = 32 end
  for i = 1, n do
    local ch = select(i, ...)
    if IsFrameObj(ch) and ch ~= S.scanExclude then
      if IsVisiblyShown(ch) then
        local bl, br, bt, bb = ReadFrameBounds(ch, 0, 0, 0.25)
        if bl then
          local bw, bh = br - bl, bt - bb
          if bw >= 20 and bw <= 64 and bh >= 20 and bh <= 64 then
            CollectActionBarButton(ch, nil, "action", true)
          end
        end
      elseif type(ch.GetWidth) == "function" and type(ch.GetHeight) == "function" then
        local okW, bw = pcall(ch.GetWidth, ch)
        local okH, bh = pcall(ch.GetHeight, ch)
        bw = okW and SafeNum(bw) or nil
        bh = okH and SafeNum(bh) or nil
        if bw and bh and bw >= 20 and bw <= 64 and bh >= 20 and bh <= 64 then
          S.scanBtnFound = S.scanBtnFound + 1
        end
      end
    end
  end
end

-- Non-allocating pcall wrapper to inspect sys:GetChildren() for Edit Mode action bar buttons.
local function PollBarChildren()
  CollectBarChildrenVararg(S.scanFrame:GetChildren())
end

-- Discovers and clusters every visible row of buttons on an Edit Mode action bar (checking actionButtons, GetChildren, and globals).
-- Returns true on success, or false and a skip reason ("no-buttons", "small", "dedup", "cap-full").
local function DiscoverEditModeActionBar(sys, name, boxId, gate)
  S.scanBtnFound = 0
  S.scanBtnVis = 0
  S.scanExclude = IsFrameObj(sys.Selection) and sys.Selection or nil

  -- 1. Retail/Forever Edit Mode sys.actionButtons array (when non-empty).
  local btnArr = type(sys.actionButtons) == "table" and sys.actionButtons or nil
  if btnArr and #btnArr > 0 then
    local total = #btnArr
    if total > 24 then total = 24 end
    for i = 1, total do
      CollectActionBarButton(btnArr[i], nil, "action", false)
    end
  end

  -- 2. Direct visible button children of sys (20..64px wide/tall).
  if type(sys.GetChildren) == "function" then
    local prevF = S.scanFrame
    S.scanFrame = sys
    pcall(PollBarChildren)
    S.scanFrame = prevF
  end

  -- 3. Standard global button names for this action bar (ActionButton1..12, MultiBarBottomLeftButton1..12, etc.).
  local specArr = name and EM.BAR_BUTTONS[name] or nil
  if specArr then
    for i = 1, #specArr do
      local sp = specArr[i]
      CollectActionBarButton(_G[sp.name], sp.iconName, sp.kind, false)
    end
  end

  local n = S.scanBtnVis
  if n > 0 then
    local bL, bR, bB, bT, bW, bIdx = BTN.l, BTN.r, BTN.b, BTN.t, BTN.w, BTN.idx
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

    local rowNum, added, lastReason = 0, 0, "small"
    local pos = 1
    while pos <= n do
      local bandEnd = pos
      local bandT = bT[bIdx[pos]]
      while bandEnd < n and abs(bT[bIdx[bandEnd + 1]] - bandT) <= 10 do
        bandEnd = bandEnd + 1
      end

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
      local runL, runR, runB, runT = bL[first], bR[first], bB[first], bT[first]
      local runW, runCount = bW[first], 1

      for i = pos + 1, bandEnd do
        local k = bIdx[i]
        local avgW = runW / runCount
        local maxGap = max(18, avgW * 0.75)
        if bL[k] - runR <= maxGap then
          if bR[k] > runR then runR = bR[k] end
          if bB[k] < runB then runB = bB[k] end
          if bT[k] > runT then runT = bT[k] end
          runW = runW + bW[k]
          runCount = runCount + 1
        else
          if (runR - runL) >= 20 then
            rowNum = rowNum + 1
            local slot, rsn = AddExternalRect(GetBarSubId(boxId, rowNum), runL, runR, runB, runT, false, sys, 0, nil, "editmode", gate, false, true)
            if slot then added = added + 1 else lastReason = rsn or lastReason end
          end
          runL, runR, runB, runT = bL[k], bR[k], bB[k], bT[k]
          runW, runCount = bW[k], 1
        end
      end

      if (runR - runL) >= 20 then
        rowNum = rowNum + 1
        local slot, rsn = AddExternalRect(GetBarSubId(boxId, rowNum), runL, runR, runB, runT, false, sys, 0, nil, "editmode", gate, false, true)
        if slot then added = added + 1 else lastReason = rsn or lastReason end
      end

      pos = bandEnd + 1
    end
    if added > 0 then return true, nil end
    return false, lastReason
  end

  if S.scanBtnFound > 0 then
    return false, "no-buttons"
  end

  local bl, br, bb, bt = ReadEditModeRect(sys, true)
  if bl and (br - bl) >= 28 and (bt - bb) >= 16 then
    local slot, rsn = AddExternalRect(boxId, bl, br, bb, bt, false, sys, 0, nil, "editmode", gate, false, true)
    if slot then return true, nil end
    return false, rsn or "dedup"
  end
  return false, "small"
end

-- Non-allocating helper to read EditModeManagerFrame.registeredSystemFrames safely under pcall.
local function ReadRegisteredSystemFrames(mgr)
  return mgr.registeredSystemFrames
end

-- Discovers real WoW Forever 16001 HUD Edit Mode bounding boxes from EditModeManagerFrame.registeredSystemFrames (read-only).
-- Records compact skip diagnostics for every visible skipped Edit Mode frame so /gdebug weather reports exact causes.
local function DiscoverEditModeBoxes()
  local mgr = _G.EditModeManagerFrame
  if not IsFrameObj(mgr) then return end
  local okF, frames = pcall(ReadRegisteredSystemFrames, mgr)
  if not (okF and type(frames) == "table") then return end

  local n = #frames
  if n > CFG.MAX_EM_SCAN then n = CFG.MAX_EM_SCAN end
  for i = 1, n do
    local sys = frames[i]
    if IsFrameObj(sys) and IsVisiblyShown(sys) then
      local name
      if type(sys.GetName) == "function" then
        local okN, raw = pcall(sys.GetName, sys)
        name = okN and SafeStr(raw) or nil
      end
      if IsRegisteredGrandFrame(sys) then
        RecordEMSkip(name, i, "dedup")
      elseif S.extCount >= CFG.MAX_EXT_BOXES then
        RecordEMSkip(name, i, "cap-full")
      else
        local spec = ClassifyEditModeFrame(sys, name)
        if not spec then
          RecordEMSkip(name, i, "excluded")
        elseif not PassesGate(spec.gate, spec.unit) then
          RecordEMSkip(name, i, "no-unit")
        else
          local boxId = name or EM.SYS_IDS[i]
          local kind = spec.kind
          if kind == "chat" then
            local bl, br, bt, bb = ReadFrameBounds(sys, 2, 0, 0.72)
            if bl then
              local outerTop = LiftChatTopAboveTabs(bl, br, bt, sys)
              local slot, rsn = AddExternalRect(boxId, bl, br, bb, outerTop, true, sys, outerTop - bt, nil, "editmode", spec.gate, false, false)
              if slot then EM.FOUND.chat = true else RecordEMSkip(name, i, rsn or "dedup") end
            else
              RecordEMSkip(name, i, "small")
            end
          elseif kind == "bar" then
            local okBar, rsn = DiscoverEditModeActionBar(sys, name, boxId, spec.gate)
            if not okBar then RecordEMSkip(name, i, rsn or "no-buttons") end
          elseif kind == "quest" then
            local bl, br, bb, bt, usedSel, headerObj = ResolveQuestTrackerBounds(sys, true)
            if not bl then
              RecordEMSkip(name, i, HasVisibleQuestContent(sys) and "small" or "no-visual")
            else
              local slot, rsn = AddExternalRect(boxId, bl, br, bb, bt, false, sys, 0, nil, "editmode", spec.gate, usedSel, false)
              if slot then
                slot.partKind = "quest"
                slot.partFrame = headerObj
                EM.FOUND.quest = true
              else
                RecordEMSkip(name, i, rsn or "dedup")
              end
            end
          elseif kind == "unit" and (spec.unit == "player" or spec.unit == "target" or spec.unit == "focus") then
            if DiscoverUnitFrameParts(sys, boxId, spec.unit, "editmode", spec.gate) then
              unitFound[spec.unit] = true
            else
              local bl, br, bb, bt, usedSel = ReadEditModeRect(sys, true)
              if bl then
                local slot, rsn = AddExternalRect(boxId, bl, br, bb, bt, false, sys, 0, spec.unit, "editmode", spec.gate, usedSel, false)
                if slot then
                  unitFound[spec.unit] = true
                else
                  RecordEMSkip(name, i, rsn or "dedup")
                end
              else
                RecordEMSkip(name, i, "small")
              end
            end
          else
            local bl, br, bb, bt, usedSel = ReadEditModeRect(sys, true)
            if bl then
              local h = bt - bb
              if kind == "meter" and (h <= 24 or (br - bl) < 40) then
                RecordEMSkip(name, i, "small")
              else
                local slot, rsn = AddExternalRect(boxId, bl, br, bb, bt, false, sys, 0, spec.unit, "editmode", spec.gate, usedSel, false)
                if slot then
                  if kind == "minimap" then EM.FOUND.minimap = true
                  elseif spec.unit and unitFound[spec.unit] ~= nil then unitFound[spec.unit] = true
                  end
                else
                  RecordEMSkip(name, i, rsn or "dedup")
                end
              end
            else
              RecordEMSkip(name, i, "small")
            end
          end
        end
      end
    end
  end
end

-- Periodically discovers visually verified game and third-party UI frames (Edit Mode first, then static fallbacks; zero allocations).
local function DiscoverExternalBoxes()
  S.extCount = 0
  EM.skipCount = 0
  if not Weather.IncludeGameUI() or IsEditModeOpen() then return end

  EM.FOUND.chat, EM.FOUND.minimap, EM.FOUND.quest = false, false, false
  unitFound.player, unitFound.target, unitFound.focus, unitFound.pet = false, false, false, false

  -- 1. Real HUD Edit Mode bounding boxes (EditModeManagerFrame.registeredSystemFrames, 100% read-only).
  DiscoverEditModeBoxes()

  -- 2. Fallback outer Chat window when Edit Mode did not already provide one.
  if not EM.FOUND.chat then
    DiscoverChatBox()
  end

  -- 3. Fallback action/stance/pet/bag/micro bar rows (deduplicated against Edit Mode bars).
  DiscoverActionBars()

  -- 4. Fallback quest tracker, minimap, unit frames, damage meters, plus Bags and Popup windows.
  if not EM.FOUND.quest then
    for i = 1, #EXT_QUEST_NAMES do
      if TryExternalQuest(EXT_QUEST_NAMES[i]) then break end
    end
  end
  if not EM.FOUND.minimap then
    for i = 1, #EXT_MINIMAP_NAMES do
      if TryExternalGlobal(EXT_MINIMAP_NAMES[i], "ext.minimap", false, nil, 3) then break end
    end
  end
  for i = 1, #EXT_UNIT_SPECS do
    local sp = EXT_UNIT_SPECS[i]
    if not unitFound[sp.unit] and SafeUnitExists(sp.unit) then
      local f = _G[sp.name]
      if IsFrameObj(f) and IsVisiblyShown(f) then
        if (sp.unit == "player" or sp.unit == "target" or sp.unit == "focus")
          and DiscoverUnitFrameParts(f, sp.name, sp.unit, "fallback", nil) then
          unitFound[sp.unit] = true
        elseif TryExternalGlobal(sp.name, nil, false, sp.unit, 5) then
          unitFound[sp.unit] = true
        end
      end
    end
  end
  for i = 1, #EXT_METER_NAMES do TryExternalGlobal(EXT_METER_NAMES[i], nil, false, nil, 3) end
  for i = 1, #EXT_BAG_NAMES do TryExternalGlobal(EXT_BAG_NAMES[i], nil, false, nil, 3) end
  for i = 1, #EXT_POPUP_NAMES do TryExternalGlobal(EXT_POPUP_NAMES[i], nil, false, nil, 3) end
end

-- Resolves the surface shape ("flat" or "dome") and scaled domeDrop for a registered Grand weather box.
local function ResolveBoxShape(box, ratio)
  local shape = SafeStr(box.shape)
  local f = box.frame
  if not shape and IsFrameObj(f) then
    shape = SafeStr(f._weatherShape)
  end
  if not shape and box.id == "notifier.bell" then
    shape = "dome"
  end
  if shape ~= "dome" then
    return "flat", 0
  end
  local drop = SafeNum(box.domeDrop)
  if drop == nil and IsFrameObj(f) then
    drop = SafeNum(f._weatherDomeDrop)
  end
  drop = Clamp(drop or CFG.DEFAULT_DOME_DROP, 0, 40) * (ratio or 1.0)
  return "dome", drop
end

-- Assigns or updates one active cap slot in capPool (zero allocations).
local function UpsertCap(boxId, bl, br, bb, bt, isChat, shape, domeDrop, source)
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
    slot.bottom = bb or (bt - 24)
    slot.top = bt
    slot.isChat = isChat and true or false
    slot.shape = shape or "flat"
    slot.domeDrop = domeDrop or 0
    slot.source = source or "registered"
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
      local bl, br, bt, bb, ratio = ReadFrameBounds(box.frame, box.insetX, box.topOffset, nil)
      if bl then
        local shape, domeDrop = ResolveBoxShape(box, ratio)
        UpsertCap(box.id, bl, br, bb, bt, false, shape, domeDrop, "registered")
      end
    end
  end

  if Weather.IncludeGameUI() then
    local emOpen = IsEditModeOpen()
    if emOpen then
      S.wasEditModeOpen = true
      S.extCount = 0
    else
      if S.wasEditModeOpen then
        S.wasEditModeOpen = false
        runDiscovery = true
      end
      if runDiscovery then DiscoverExternalBoxes() end
      for e = 1, S.extCount do
        local ex = extPool[e]
        if ex.id then
          if ex.frame then
            -- Live-track visibility, unit/group/cast gates, and moved bounds every tick so closed/faded frames clear immediately.
            if PassesGate(ex.gate, ex.unit) then
              if ex.partKind == "unit_portrait" then
                if IsVisiblyShown(ex.frame) and IsVisiblyShown(ex.partFrame) then
                  local pl, pr, pb, pt = ReadRectRaw(ex.partFrame)
                  if pl and (pr - pl) >= 24 then
                    local pW = pr - pl
                    local pInset = Clamp(pW * 0.12, 3, 12)
                    local drop = Clamp(pW * 0.35, 8, 16)
                    local bl, br = pl + pInset, pr - pInset
                    if (br - bl) >= 18 then
                      ex.left, ex.right, ex.bottom, ex.top, ex.domeDrop = bl, br, pb, pt, drop
                      UpsertCap(ex.id, bl, br, pb, pt, false, "dome", drop, ex.source)
                    end
                  end
                end
              elseif ex.partKind == "unit_bar" then
                if IsVisiblyShown(ex.frame) and IsVisiblyShown(ex.partFrame) then
                  local bl, br, bb, bt = ReadRectRaw(ex.partFrame)
                  if bl then
                    bt = bt + ex.topPad
                    if IsFrameObj(ex.clipRef) then
                      local pl, pr = ReadRectRaw(ex.clipRef)
                      if pl then
                        if ex.clipSide == "left" then
                          bl = max(bl, pr + 1)
                          br = br - 2
                        elseif ex.clipSide == "right" then
                          bl = bl + 2
                          br = min(br, pl - 1)
                        end
                      end
                    end
                    if (br - bl) >= 24 then
                      ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                      UpsertCap(ex.id, bl, br, bb, bt, false, "flat", 0, ex.source)
                    end
                  end
                end
              elseif ex.partKind == "quest" then
                if IsVisiblyShown(ex.frame) then
                  local bl, br, bb, bt
                  if ex.useSelection then
                    bl, br, bb, bt = ReadEditModeRect(ex.frame, true)
                  else
                    local fL, fR, fT, fB = ReadFrameBounds(ex.frame, 2, 0, 0.72)
                    bl, br, bb, bt = fL, fR, fB, fT
                  end
                  if bl then
                    if IsFrameObj(ex.partFrame) and IsVisiblyShown(ex.partFrame) then
                      local hl, hr, hb, ht = ReadRectRaw(ex.partFrame)
                      if hl and hr >= bl - 32 and hl <= br + 32 and abs(ht - bt) <= 48 and ht >= bt - 12 then
                        bt = ht
                      end
                      if hb and hb < bb then bb = hb end
                    end
                    ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                    UpsertCap(ex.id, bl, br, bb, bt, false, "flat", 0, ex.source)
                  end
                end
              elseif ex.emActionBar then
                if IsVisiblyShown(ex.frame) then
                  UpsertCap(ex.id, ex.left, ex.right, ex.bottom, ex.top, false, "flat", 0, ex.source)
                end
              elseif ex.useSelection then
                if IsVisiblyShown(ex.frame) then
                  local bl, br, bb, bt = ReadEditModeRect(ex.frame, true)
                  if bl then
                    ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                    UpsertCap(ex.id, bl, br, bb, bt, ex.isChat, "flat", 0, ex.source)
                  end
                end
              else
                local bl, br, bt, bb = ReadFrameBounds(ex.frame, 2, ex.topPad, 0.72)
                if bl then
                  ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                  UpsertCap(ex.id, bl, br, bb, bt, ex.isChat, "flat", 0, ex.source)
                end
              end
            end
          else
            UpsertCap(ex.id, ex.left, ex.right, ex.bottom, ex.top, ex.isChat, ex.shape or "flat", ex.domeDrop or 0, ex.source)
          end
        end
      end
    end
  end

  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId ~= nil and not cap.seen then
      ClearCap(cap)
    end
  end
end

-- Shake impulse listener: dislodges accumulated snow (or scatters embers) off the named box with guaranteed breakup puffs.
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
  if target.lastShakeAt and (S.simTime - target.lastShakeAt) < 0.15 then return end
  local isCinder = (S.activeEffect == "cinders")
  if not isCinder and target.total <= 0.1 and (target.frost + target.gustFrost) <= 0.05 then return end
  target.lastShakeAt = S.simTime

  local s = Clamp(SafeNum(strength) or 1.0, 0.15, 2.0)
  local dropFrac = Clamp(0.42 * s, 0.25, 0.72)
  local chunks = Clamp(floor(6 + s * 5 + 0.5), 6, 14)

  if isCinder or target.total > 0.1 then
    SpawnBreakupPuffs(target, chunks, s, isCinder)
  end

  local bins = target.bins
  for k = 1, CFG.BINS do
    local oldH = bins[k]
    if oldH > 0 then
      local nh = oldH * (1 - dropFrac)
      if nh < CFG.MIN_RENDER_H then nh = 0 end
      bins[k] = nh
    end
  end

  -- Shaking a box also knocks back frost rime and gently disturbs remaining snow (promoting melt drips).
  if not isCinder then
    target.frost = target.frost * 0.45
    if target.frost < 0.03 then target.frost = 0 end
    target.gustFrost = target.gustFrost * 0.35
    if target.gustFrost < 0.03 then target.gustFrost = 0 end
    target.gustFrostTarget = 0
    target.disturbTimer = 4.5
  end

  RenderCap(target)
  RenderCapFrost(target)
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

-- Updates smooth periodic wind gusts (every ~7-14s a gust ramps up diagonally and fades back down).
local function StepWind(dt)
  local ambient = 10.0 * sin(S.simTime * 0.24) + 5.5 * sin(S.simTime * 0.63)
  if S.gustDur > 0 then
    S.gustAge = S.gustAge + dt
    if S.gustAge >= S.gustDur then
      S.gustDur = 0
      S.gustAge = 0
      S.gustX = 0
      S.gustTimer = 7.0 + random() * 7.0
    else
      local env = sin(3.14159265 * (S.gustAge / S.gustDur))
      S.gustX = S.gustDir * S.gustPeak * (env * env)
    end
  else
    S.gustX = 0
    S.gustTimer = S.gustTimer - dt
    if S.gustTimer <= 0 then
      S.gustDur = 2.6 + random() * 1.8
      S.gustAge = 0
      S.gustDir = random() < 0.5 and -1 or 1
      S.gustPeak = 68.0 + random() * 54.0
      S.gustSeq = S.gustSeq + 1
    end
  end
  S.windX = ambient + S.gustX
  return S.windX, S.gustX
end

-- Advances glossy screen-glass droplets (0.3s bloom, 0.5-1.0s crisp hold, then sticky-glass slide 70-170px with wobble).
local function StepDrips(dt)
  local ov = S.overlay
  local dActive, dTex, dX, dY, dStartY, dVY = D.active, D.tex, D.x, D.y, D.startY, D.vy
  local dAge, dMaxAge, dBloom, dHold, dSlideDist = D.age, D.maxAge, D.bloomDur, D.holdDur, D.slideDist
  local dBaseW, dAlpha = D.baseW, D.alpha
  for d = 1, CFG.MAX_DRIPS do
    if dActive[d] then
      local age = dAge[d] + dt
      local slid = dStartY[d] - dY[d]
      if age >= dMaxAge[d] or slid >= dSlideDist[d] or dY[d] < -32 then
        dActive[d] = false
        SetTexShown(dTex[d], false)
      else
        dAge[d] = age
        local bloomT = dBloom[d]
        local slideStart = bloomT + dHold[d]
        local tex = dTex[d]
        local w = dBaseW[d]
        local h, a, v0
        if age < bloomT then
          -- Smooth 0.3s melting-flake-to-droplet bloom on screen glass
          local f = age / bloomT
          local ease = f * (2 - f)
          w = dBaseW[d] * (0.55 + 0.45 * ease)
          h = dBaseW[d] * (0.85 + 0.57 * ease)
          v0 = 0.58 - 0.16 * ease
          a = dAlpha[d] * (0.30 + 0.70 * ease)
        elseif age < slideStart then
          -- Crisp refractive bead holds briefly on screen glass (0.5-1.0s)
          w = dBaseW[d]
          h = dBaseW[d] * 1.42
          v0 = 0.42
          a = dAlpha[d]
        else
          -- Slides downward with sticky-glass stick-slip acceleration and subtle horizontal wobble
          local slideAge = age - slideStart
          local vy = min(64.0, dVY[d] + 22.0 * dt)
          dVY[d] = vy
          local stick = 0.65 + 0.35 * sin(slideAge * 4.2 + d * 1.3)
          dY[d] = dY[d] - vy * stick * dt
          dX[d] = dX[d] + sin(slideAge * 2.6 + d * 1.7) * 4.5 * dt
          slid = dStartY[d] - dY[d]
          w = dBaseW[d] * 0.94
          local streakReveal = min(1.0, slid / 42.0)
          v0 = 0.42 * (1.0 - streakReveal)
          h = dBaseW[d] * (1.42 + 1.05 * streakReveal)
          local distRemain = 1.0 - (slid / dSlideDist[d])
          local timeRemain = (dMaxAge[d] - age) / max(0.2, dMaxAge[d] - slideStart)
          local rem = min(distRemain, timeRemain)
          a = rem < 0.32 and (dAlpha[d] * Clamp(rem / 0.32, 0, 1)) or dAlpha[d]
        end
        SetTexQuad(tex, 0, 1, v0, 1.0)
        tex:SetSize(w, h)
        tex:SetAlpha(a)
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", dX[d] - w * 0.5, dY[d] - h * 0.25)
      end
    end
  end
end

-- Spawns and advances underside UI element melting drips (0.4-0.7s hang/swell under snow lip, then 35-110px gravity drop).
local function StepUIDrips(dt, inten)
  S.uiDripTimer = S.uiDripTimer - dt * (0.65 + 0.45 * inten)
  if S.uiDripTimer <= 0 then
    local spawned = false
    local disturbedPick, regularPick = nil, nil
    for _ = 1, CFG.MAX_BOXES do
      S.uiDripCursor = S.uiDripCursor + 1
      if S.uiDripCursor > CFG.MAX_BOXES then S.uiDripCursor = 1 end
      local c = S.uiDripCursor
      local cap = capPool[c]
      if cap and cap.visible and cap.maxBin >= CFG.UI_DRIP_MIN_SNOW then
        if cap.disturbTimer > 0 and not disturbedPick then
          disturbedPick = c
          break
        elseif not regularPick then
          regularPick = c
        end
      end
    end
    local pick = disturbedPick or regularPick
    if pick then
      spawned = TrySpawnUIDrip(pick)
    end
    S.uiDripTimer = spawned and (disturbedPick and (0.45 + random() * 0.55) or (0.70 + random() * 0.90)) or 0.45
  end

  local ov = S.overlay
  local uActive, uTex, uX, uY, uStartY, uVY = U.active, U.tex, U.x, U.y, U.startY, U.vy
  local uAge, uHang, uFallDist, uBaseW, uAlpha = U.age, U.hangDur, U.fallDist, U.baseW, U.alpha
  local uCapIdx, uUPos = U.capIdx, U.uPos
  for u = 1, CFG.MAX_UI_DRIPS do
    if uActive[u] then
      local age = uAge[u] + dt
      uAge[u] = age
      local hangT = uHang[u]
      local tex = uTex[u]
      local baseW = uBaseW[u]
      if age < hangT then
        -- Swell under the snowy lip while tracking any slight frame repositioning
        local cap = capPool[uCapIdx[u]]
        if cap and cap.visible then
          local span = cap.right - cap.left
          if span > 0 then
            local pos = uUPos[u]
            uX[u] = cap.left + pos * span
            local baseY = CapBaseY(cap, pos * 2 - 1) - 1.5
            uY[u] = baseY
            uStartY[u] = baseY
          end
        end
        local f = age / hangT
        local ease = f * (2 - f)
        local w = baseW * (0.50 + 0.50 * ease)
        local h = baseW * (0.65 + 0.85 * ease)
        local v0 = 0.54 - 0.14 * ease
        SetTexQuad(tex, 0, 1, v0, 1.0)
        tex:SetSize(w, h)
        tex:SetAlpha(uAlpha[u] * (0.35 + 0.65 * ease))
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", uX[u] - w * 0.5, uY[u] - h)
      else
        -- Detach and accelerate downward with gravity (35-110px) before fading smoothly away
        local vy = min(170.0, uVY[u] + 240.0 * dt)
        uVY[u] = vy
        local ny = uY[u] - vy * dt
        uY[u] = ny
        local fallen = uStartY[u] - ny
        if fallen >= uFallDist[u] or ny < -20 then
          uActive[u] = false
          SetTexShown(tex, false)
        else
          local w = baseW * 0.88
          local h = baseW * 1.95
          local rem = 1.0 - (fallen / uFallDist[u])
          local a = rem < 0.35 and (uAlpha[u] * Clamp(rem / 0.35, 0, 1)) or uAlpha[u]
          SetTexQuad(tex, 0, 1, 0.12, 1.0)
          tex:SetSize(w, h)
          tex:SetAlpha(a)
          tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", uX[u] - w * 0.5, ny - h * 0.5)
        end
      end
    end
  end
end

-- Updates cold-zone corner frost rime and wind-gust icy flares across visible UI boxes (zero allocations).
local function StepFrost(dt, inten, gustX)
  if not Weather.FrostEffects() then return end
  local newGust = (S.gustSeq ~= S.lastFrostGustSeq)
  if newGust then S.lastFrostGustSeq = S.gustSeq end
  local gustRunning = (S.gustDur > 0)
  local gustStrong = abs(gustX) > 15
  local coldZone = S.isColdZone
  local gustTriggeredAny = false

  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible then
      if newGust then
        if coldZone or not gustTriggeredAny or random() < 0.72 then
          cap.gustFrostTarget = 0.25 + random() * 0.20
          gustTriggeredAny = true
        end
      end

      if coldZone then
        local coldTarget = 0.45 + 0.30 * (0.5 + 0.5 * sin(cap.seed * 1.9))
        local creepRate = (0.045 + (cap.maxBin > 1.0 and 0.025 or 0)) * (0.7 + 0.3 * inten)
        if cap.frost < coldTarget then
          cap.frost = min(coldTarget, cap.frost + creepRate * dt)
        end
      elseif cap.frost > 0 then
        cap.frost = max(0, cap.frost - 0.06 * dt)
      end

      if gustRunning and cap.gustFrostTarget > 0 then
        if gustStrong and cap.gustFrost < cap.gustFrostTarget then
          cap.gustFrost = min(cap.gustFrostTarget, cap.gustFrost + 0.38 * dt)
        end
      else
        if not gustRunning then cap.gustFrostTarget = 0 end
        if cap.gustFrost > 0 then
          cap.gustFrost = max(0, cap.gustFrost - 0.08 * dt)
        end
      end

      RenderCapFrost(cap)
    end
  end
end

-- Advances snow particles (3 depth layers + far sky decay), hit-only dunes, UI drips, frost rime, bursts, and screen drops.
local function StepSnow(dt, inten, windX, gustX)
  local ov, screenW, screenH = S.overlay, S.screenW, S.screenH
  local binsN, maxBoxes, maxPileH = CFG.BINS, CFG.MAX_BOXES, CFG.MAX_PILE_H
  local pActive, pTex, pLayer, pSwirl = P.active, P.tex, P.layer, P.swirl
  local pX, pY, pVX, pVY = P.x, P.y, P.vx, P.vy
  local pSize, pPhase, pFreq, pAmp = P.size, P.phase, P.freq, P.amp
  local pRot, pRotV, pAlpha, pLastBox = P.rot, P.rotV, P.alpha, P.lastBox
  local pMeltY, pFadeSpan = P.meltY, P.fadeSpan
  local dropsEnabled = Weather.ScreenDrops()

  if dropsEnabled then
    local gustBoost = abs(gustX) > 25 and 1.65 or 1.0
    S.dripCooldown = S.dripCooldown - dt * inten * gustBoost
  end

  for i = 1, S.ambientCount do
    if pActive[i] then
      local ph = pPhase[i] + pFreq[i] * dt
      pPhase[i] = ph
      local oldY = pY[i]
      local layer = pLayer[i]
      local windMul = layer == 1 and 0.35 or (layer == 2 and 0.90 or 1.65)
      local wobbleX = sin(ph) * pAmp[i]
      local vyStep = pVY[i]
      if pSwirl[i] then
        -- Helical vortex wobble on swirling faster flakes
        wobbleX = wobbleX + 0.55 * cos(ph * 1.9 + i) * pAmp[i]
        vyStep = vyStep * (1.0 + 0.14 * sin(ph * 1.6))
      end
      local nx = pX[i] + (pVX[i] + windX * windMul + wobbleX) * dt
      local ny = oldY + vyStep * dt
      if nx < 0 then nx = nx + screenW elseif nx > screenW then nx = nx - screenW end

      if dropsEnabled and layer == 3 and S.dripCooldown <= 0 and ny > screenH * 0.22 and ny < screenH * 0.88 then
        if TrySpawnDrip(nx, ny) then
          S.dripCooldown = 5.0 + random() * 5.0
          SpawnSnowflake(i, false)
          ny = -999
        else
          S.dripCooldown = 1.5
        end
      end

      if ny > -900 then
        local meltY = pMeltY[i]
        if layer == 1 then
          -- Far background specks decay/melt in the upper-to-mid sky and never collide with UI boxes
          if ny <= meltY then
            SpawnSnowflake(i, false)
          else
            pX[i] = nx
            pY[i] = ny
            local rot = pRot[i] + pRotV[i] * dt
            pRot[i] = rot
            local tex = pTex[i]
            local sz = pSize[i]
            local a = pAlpha[i]
            local fSpan = pFadeSpan[i]
            if fSpan > 0 and ny < meltY + fSpan then
              local fade = Clamp((ny - meltY) / fSpan, 0, 1)
              a = a * fade
              sz = sz * (0.65 + 0.35 * fade)
            end
            local half = sz * 0.5
            tex:SetSize(sz, sz)
            tex:SetAlpha(a)
            tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
            SetTexRot(tex, rot)
          end
        else
          local landed = false
          for c = 1, maxBoxes do
            local cap = capPool[c]
            if cap.visible and pLastBox[i] ~= c and nx >= cap.left and nx <= cap.right then
              local span = cap.right - cap.left
              local u = (nx - cap.left) / span
              local bin = floor(u * binsN) + 1
              if bin < 1 then bin = 1 elseif bin > binsN then bin = binsN end
              local bins = cap.bins
              local baseY = CapBaseY(cap, u * 2 - 1)
              local surfaceY = baseY + bins[bin]
              if oldY >= baseY - 4 and ny <= surfaceY then
                pLastBox[i] = c
                local catchProb = SNOW_LAYER_CATCH[layer] or 0.50
                if bins[bin] > maxPileH * 0.78 then catchProb = catchProb * 0.30 end
                if random() < catchProb then
                  -- True hit-driven buildup: add snow directly to the exact hit bin (no flat global spread).
                  local add = layer == 3 and 2.8 or 2.2
                  bins[bin] = min(maxPileH, bins[bin] + add)
                  landed = true
                  break
                end
              end
            end
          end

          if landed or ny < meltY then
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
              tex:SetAlpha(pAlpha[i] * (0.88 + 0.12 * sin(ph * 1.8)))
            end
          end
        end
      end
    end
  end

  -- Guarantee reliable lens drop cadence even when no near bokeh flake happened to cross the mid-band
  if dropsEnabled and S.dripCooldown <= -1.2 then
    if TrySpawnDrip(screenW * (0.10 + random() * 0.80), screenH * (0.38 + random() * 0.48)) then
      S.dripCooldown = 5.0 + random() * 5.0
    else
      S.dripCooldown = 1.5
    end
  end

  if dropsEnabled then StepDrips(dt) end
  StepUIDrips(dt, inten)
  StepFrost(dt, inten, gustX)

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

  -- Sandpile angle-of-repose slumping + gentle downwind drift of high dune tips during strong gusts.
  local melt = CFG.MELT_RATE * dt
  local repose = CFG.REPOSE_SLOPE
  local slumpFrac = min(0.32, CFG.SLUMP_RATE * dt)
  local gustDriftDir = gustX > 22 and 1 or (gustX < -22 and -1 or 0)
  local gustDriftAmt = gustDriftDir ~= 0 and (min(0.45, (abs(gustX) - 22) / 90.0) * 0.9 * dt) or 0

  for c = 1, maxBoxes do
    local cap = capPool[c]
    if cap.visible then
      if cap.disturbTimer > 0 then
        cap.disturbTimer = max(0, cap.disturbTimer - dt)
      end
      local bins = cap.bins
      for k = 1, binsN do tmpBins[k] = 0 end

      for k = 1, binsN do
        local hk = bins[k]
        if hk > 0 then
          if k > 1 then
            local diffL = hk - bins[k - 1]
            if diffL > repose then
              local flow = (diffL - repose) * slumpFrac
              tmpBins[k] = tmpBins[k] - flow
              tmpBins[k - 1] = tmpBins[k - 1] + flow
            end
          end
          if k < binsN then
            local diffR = hk - bins[k + 1]
            if diffR > repose then
              local flow = (diffR - repose) * slumpFrac
              tmpBins[k] = tmpBins[k] - flow
              tmpBins[k + 1] = tmpBins[k + 1] + flow
            end
          end
          if gustDriftDir ~= 0 and hk > 3.2 then
            local nb = k + gustDriftDir
            if nb >= 1 and nb <= binsN and hk > bins[nb] then
              local drift = min((hk - bins[nb]) * 0.25, gustDriftAmt)
              tmpBins[k] = tmpBins[k] - drift
              tmpBins[nb] = tmpBins[nb] + drift
            end
          end
        end
      end

      for k = 1, binsN do
        local h = bins[k] + tmpBins[k]
        if h > 0 then
          h = h - melt
          if h < 0 then h = 0 elseif h > maxPileH then h = maxPileH end
        else
          h = 0
        end
        bins[k] = h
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

-- Safely checks whether a mouse button ("LeftButton" or "RightButton") is currently pressed.
local function SafeMouseDown(btn)
  if type(IsMouseButtonDown) ~= "function" then return false end
  local ok, down = pcall(IsMouseButtonDown, btn)
  if not ok then return false end
  if type(issecretvalue) == "function" then
    local okS, sec = pcall(issecretvalue, down)
    if okS and sec then return false end
  end
  return down == true or down == 1
end

-- Zero-hook read-only mouse click detector: shakes the smallest active weather box under the cursor on click rising edge.
local function PollMouseClick()
  local lDown = SafeMouseDown("LeftButton")
  local rDown = SafeMouseDown("RightButton")
  local clicked = (lDown and not S.prevLeftDown) or (rDown and not S.prevRightDown)
  S.prevLeftDown = lDown
  S.prevRightDown = rDown
  if not clicked then return end
  if type(GetCursorPosition) ~= "function" then return end
  local okC, rawX, rawY = pcall(GetCursorPosition)
  if not okC then return end
  rawX = SafeNum(rawX)
  rawY = SafeNum(rawY)
  if not (rawX and rawY) then return end
  local sc = S.overlayScale > 0 and S.overlayScale or 1.0
  local cx, cy = rawX / sc, rawY / sc

  local bestCap, bestArea = nil, 1e18
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.boxId then
      if cx >= cap.left and cx <= cap.right and cy >= cap.bottom and cy <= cap.top + 14 then
        local area = max(1, (cap.right - cap.left) * max(1, cap.top - cap.bottom))
        if area < bestArea then
          bestArea = area
          bestCap = cap
        end
      end
    end
  end
  if bestCap then
    OnShake(bestCap.boxId, 0.9)
  end
end

-- Safely reads player movement speed in yards/s via GetUnitSpeed("player").
local function SafePlayerSpeed()
  if type(GetUnitSpeed) ~= "function" then return 0 end
  local ok, spd = pcall(GetUnitSpeed, "player")
  spd = ok and SafeNum(spd) or nil
  if not spd or spd < 0 then return 0 end
  return spd
end

-- Safely reads player facing angle in radians via GetPlayerFacing().
local function SafePlayerFacing()
  if type(GetPlayerFacing) ~= "function" then return nil end
  local ok, f = pcall(GetPlayerFacing)
  return ok and SafeNum(f) or nil
end

-- Brushes snow/cinders off the Compass bar after sustained deliberate walking (>=0.55s at speed > 1.2)
-- or an intentional >=35 deg heading turn, with a 1.2s cooldown and guaranteed breakup snow-puffs (zero frame vibration).
local function StepWalkClear(dt)
  local spd = SafePlayerSpeed()
  local f = SafePlayerFacing()
  local absYaw = 0
  if f ~= nil then
    if S.lastFacing ~= nil then
      local diff = f - S.lastFacing
      if diff > 3.14159265 then diff = diff - 6.2831853
      elseif diff < -3.14159265 then diff = diff + 6.2831853 end
      absYaw = abs(diff)
    end
    S.lastFacing = f
  else
    S.lastFacing = nil
  end

  if S.walkCooldown > 0 then
    S.walkCooldown = max(0, S.walkCooldown - dt)
  end

  if spd > CFG.WALK_SPEED_MIN then
    S.walkMoveAccum = S.walkMoveAccum + dt
  else
    S.walkMoveAccum = 0
  end

  if absYaw > 0.015 then
    S.walkTurnAccum = S.walkTurnAccum + absYaw
    S.walkIdleGrace = 0.25
  elseif S.walkIdleGrace > 0 then
    S.walkIdleGrace = max(0, S.walkIdleGrace - dt)
  else
    S.walkTurnAccum = 0
  end

  if S.walkCooldown > 0 then return end
  local byWalk = (S.walkMoveAccum >= CFG.WALK_HOLD_SEC)
  local byTurn = (S.walkTurnAccum >= CFG.WALK_TURN_RAD)
  if not (byWalk or byTurn) then return end

  local compassCap
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.boxId == "compass.bar" then
      compassCap = cap
      break
    end
  end
  if not compassCap then return end
  local isCinder = (S.activeEffect == "cinders")
  if not isCinder and compassCap.total <= 0.1 and (compassCap.frost + compassCap.gustFrost) <= 0.05 then return end

  local dropFrac = byWalk and Clamp(0.48 + (spd / 7.0) * 0.16, 0.48, 0.68) or 0.40
  local puffs = byWalk and 9 or 7
  if isCinder or compassCap.total > 0.1 then
    SpawnBreakupPuffs(compassCap, puffs, byWalk and 0.85 or 0.65, isCinder)
  end

  local bins = compassCap.bins
  for k = 1, CFG.BINS do
    local h = bins[k]
    if h > 0 then
      local nh = h * (1 - dropFrac)
      if nh < CFG.MIN_RENDER_H then nh = 0 end
      bins[k] = nh
    end
  end

  if not isCinder then
    compassCap.frost = compassCap.frost * 0.55
    if compassCap.frost < 0.03 then compassCap.frost = 0 end
    compassCap.gustFrost = compassCap.gustFrost * 0.40
    if compassCap.gustFrost < 0.03 then compassCap.gustFrost = 0 end
    compassCap.disturbTimer = 3.5
  end

  RenderCap(compassCap)
  RenderCapFrost(compassCap)
  S.walkCooldown = CFG.WALK_COOLDOWN
  S.walkMoveAccum = 0
  S.walkTurnAccum = 0
end

-- Zero-allocation per-frame physics step for snowfall, snow dunes, wind gusts, screen-glass drips, bursts, and cinders.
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
  PollMouseClick()

  local inten = Weather.EnsureDB().intensity
  if S.activeEffect == "snow" then
    local windX, gustX = StepWind(dt)
    StepSnow(dt, inten, windX, gustX)
  elseif S.activeEffect == "cinders" then
    StepCinders(dt, inten)
  end
  StepWalkClear(dt)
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
    P.variant[i] = 1
    P.swirl[i] = false
    P.x[i], P.y[i], P.vx[i], P.vy[i] = 0, 0, 0, 0
    P.size[i], P.phase[i], P.freq[i], P.amp[i] = 8, 0, 1, 10
    P.rot[i], P.rotV[i] = 0, 0
    P.life[i], P.maxLife[i], P.alpha[i] = 0, 1, 1
    P.meltY[i], P.fadeSpan[i] = -16, 0
    P.lastBox[i] = 0
  end

  for d = 1, CFG.MAX_DRIPS do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 2)
    tex:SetSize(14, 28)
    SetTexArt(tex, TEX_DROP, 0.94, 0.98, 1.00, "BLEND")
    tex:ClearAllPoints()
    SetTexShown(tex, false)
    D.tex[d] = tex
    D.active[d] = false
    D.x[d], D.y[d], D.startY[d], D.vy[d] = 0, 0, 0, 0
    D.age[d], D.maxAge[d], D.bloomDur[d], D.holdDur[d], D.slideDist[d] = 0, 5, 0.3, 0.7, 110
    D.baseW[d], D.alpha[d] = 14, 0.80
  end

  for u = 1, CFG.MAX_UI_DRIPS do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 1)
    tex:SetSize(7, 14)
    SetTexArt(tex, TEX_DROP, 0.90, 0.97, 1.00, "BLEND")
    tex:ClearAllPoints()
    SetTexShown(tex, false)
    U.tex[u] = tex
    U.active[u] = false
    U.x[u], U.y[u], U.startY[u], U.vy[u] = 0, 0, 0, 0
    U.age[u], U.hangDur[u], U.fallDist[u] = 0, 0.5, 65
    U.baseW[u], U.alpha[u] = 7, 0.80
    U.capIdx[u], U.uPos[u] = 0, 0.5
  end

  for c = 1, CFG.MAX_BOXES do
    local bins, tex = {}, {}
    for k = 1, CFG.BINS do
      bins[k] = 0
    end
    for s = 1, CFG.RENDER_SEGS do
      local t = ov:CreateTexture(nil, "ARTWORK")
      SetTexArt(t, TEX_MOUND, 1, 1, 1, "BLEND")
      t:ClearAllPoints()
      SetTexShown(t, false)
      tex[s] = t
    end
    local frostL = ov:CreateTexture(nil, "ARTWORK", nil, 1)
    SetTexArt(frostL, TEX_FROST, 0.84, 0.94, 1.00, "BLEND")
    SetTexQuad(frostL, 0, 1, 0, 1)
    frostL:ClearAllPoints()
    SetTexShown(frostL, false)
    local frostR = ov:CreateTexture(nil, "ARTWORK", nil, 1)
    SetTexArt(frostR, TEX_FROST, 0.84, 0.94, 1.00, "BLEND")
    SetTexQuad(frostR, 1, 0, 0, 1)
    frostR:ClearAllPoints()
    SetTexShown(frostR, false)

    capPool[c] = {
      boxId = nil,
      left = 0,
      right = 0,
      bottom = 0,
      top = 0,
      visible = false,
      seen = false,
      isChat = false,
      shape = "flat",
      domeDrop = 0,
      source = "registered",
      lastShakeAt = nil,
      total = 0,
      maxBin = 0,
      disturbTimer = 0,
      frost = 0,
      gustFrost = 0,
      gustFrostTarget = 0,
      frostL = frostL,
      frostR = frostR,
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

-- Hides all particles, screen drips, UI drips, frost corners, and caps and stops OnUpdate cleanly.
local function StopSimulation()
  S.activeEffect = "none"
  S.isColdZone = false
  S.ambientCount = 0
  S.prevLeftDown = false
  S.prevRightDown = false
  S.walkCooldown = 0
  S.walkMoveAccum = 0
  S.walkTurnAccum = 0
  S.walkIdleGrace = 0
  S.lastFacing = nil
  S.gustTimer = 4.5
  S.gustAge = 0
  S.gustDur = 0
  S.gustX = 0
  S.windX = 0
  S.gustSeq = 0
  S.lastFrostGustSeq = 0
  if not S.built then return end
  S.overlay:SetScript("OnUpdate", nil)
  for i = 1, CFG.MAX_PARTICLES do
    P.active[i] = false
    SetTexShown(P.tex[i], false)
  end
  ClearAllDrips()
  ClearAllUIDrips()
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
  local targetCount = floor(Clamp(84 * db.intensity, 28, CFG.AMBIENT_MAX) + 0.5)
  local switching = want ~= S.activeEffect
  S.activeEffect = want
  S.isColdZone = (want == "snow") and IsColdSnowZone() or false

  if switching then
    ClearAllCaps()
    ClearAllDrips()
    ClearAllUIDrips()
    S.dripCooldown = 2.5
    S.uiDripTimer = 0.8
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

-- Returns a diagnostic copy of the per-bin snow heights for boxId (offline tests and diagnostics only).
function Weather.BoxBins(boxId)
  if not S.built then return nil end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      local out = {}
      for k = 1, CFG.BINS do out[k] = cap.bins[k] end
      return out
    end
  end
  return nil
end

-- Adds snow directly to one bin on boxId and refreshes its cap (diagnostic/test helper only).
function Weather.AddBinSnow(boxId, binIdx, amount)
  if not S.built then return false end
  local idx = floor(SafeNum(binIdx) or 0)
  local amt = SafeNum(amount)
  if idx < 1 or idx > CFG.BINS or not amt then return false end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      cap.bins[idx] = Clamp(cap.bins[idx] + amt, 0, CFG.MAX_PILE_H)
      RenderCap(cap)
      return true
    end
  end
  return false
end

-- Returns the overlay-space left, right, top bounds, shape, domeDrop, bottom, and source of an active weather box (or nil).
function Weather.BoxBounds(boxId)
  if not S.built then return nil end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      return cap.left, cap.right, cap.top, cap.shape, cap.domeDrop, cap.bottom, cap.source
    end
  end
  return nil
end

-- Returns the curved or flat base surface Y on boxId at overlay X coordinate x (or nil when inactive).
function Weather.BoxSurfaceY(boxId, x)
  if not S.built then return nil end
  x = SafeNum(x)
  if not x then return nil end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      local span = cap.right - cap.left
      if span <= 0 then return cap.top end
      local t = Clamp(((x - cap.left) / span) * 2 - 1, -1, 1)
      return CapBaseY(cap, t)
    end
  end
  return nil
end

-- Returns current horizontal wind velocity and active wind-gust component (px/s).
function Weather.Wind()
  return S.windX, S.gustX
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

-- Returns activeEffect, activeAmbientCount, activeBurstCount, totalSnowAcrossBoxes, activeDripCount, activeUIDripCount.
function Weather.Stats()
  local amb, burst, snow, drips, uiDrips = 0, 0, 0, 0, 0
  if S.built then
    for i = 1, CFG.AMBIENT_MAX do if P.active[i] then amb = amb + 1 end end
    for i = CFG.BURST_START, CFG.MAX_PARTICLES do if P.active[i] then burst = burst + 1 end end
    for c = 1, CFG.MAX_BOXES do snow = snow + capPool[c].total end
    for d = 1, CFG.MAX_DRIPS do if D.active[d] then drips = drips + 1 end end
    for u = 1, CFG.MAX_UI_DRIPS do if U.active[u] then uiDrips = uiDrips + 1 end end
  end
  return S.activeEffect, amb, burst, snow, drips, uiDrips
end

-- Returns per-layer active snow particle counts, size bounds, and lowest far-layer Y (diagnostics/tests only).
function Weather.LayerStats()
  local c1, c2, c3 = 0, 0, 0
  local min1, max1, minY1 = 1e9, 0, 1e9
  local min2, max2 = 1e9, 0
  local min3, max3 = 1e9, 0
  if S.built then
    for i = 1, S.ambientCount do
      if P.active[i] and P.kind[i] == 0 then
        local l, sz, y = P.layer[i], P.size[i], P.y[i]
        if l == 1 then
          c1 = c1 + 1
          if sz < min1 then min1 = sz end
          if sz > max1 then max1 = sz end
          if y < minY1 then minY1 = y end
        elseif l == 2 then
          c2 = c2 + 1
          if sz < min2 then min2 = sz end
          if sz > max2 then max2 = sz end
        else
          c3 = c3 + 1
          if sz < min3 then min3 = sz end
          if sz > max3 then max3 = sz end
        end
      end
    end
  end
  return c1, c2, c3, min1, max1, minY1, min2, max2, min3, max3
end

-- Returns current corner frost level (0..0.85) on boxId (diagnostics/tests only).
function Weather.BoxFrost(boxId)
  if not S.built then return 0 end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      return Clamp(cap.frost + cap.gustFrost, 0, 0.85)
    end
  end
  return 0
end

-- Returns count of active underside UI element melting drips (diagnostics/tests only).
function Weather.UIDripCount()
  local n = 0
  if S.built then
    for u = 1, CFG.MAX_UI_DRIPS do
      if U.active[u] then n = n + 1 end
    end
  end
  return n
end

-- Returns counts of active snowflake variants (1..4) and swirling faster flakes (diagnostics/tests only).
function Weather.FlakeVariety()
  local v1, v2, v3, v4, swirl = 0, 0, 0, 0, 0
  if S.built then
    for i = 1, S.ambientCount do
      if P.active[i] and P.kind[i] == 0 then
        local v = P.variant[i]
        if v == 1 then v1 = v1 + 1 elseif v == 2 then v2 = v2 + 1 elseif v == 3 then v3 = v3 + 1 elseif v == 4 then v4 = v4 + 1 end
        if P.swirl[i] then swirl = swirl + 1 end
      end
    end
  end
  return v1, v2, v3, v4, swirl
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
  say(string.format("  weather: mode=%s active=%s intensity=%d%% pauseCombat=%s gameUI=%s towns=%s drops=%s frost=%s activeBoxes=%d",
    db.mode, S.activeEffect, floor(db.intensity * 100 + 0.5),
    db.pauseCombat and "on" or "off", db.includeGameUI and "on" or "off",
    db.snowInTowns and "on" or "off", db.screenDrops and "on" or "off",
    db.frostEffects and "on" or "off", count))
  if count == 0 then
    say("  boxes: none")
  else
    for c = 1, CFG.MAX_BOXES do
      local cap = capPool[c]
      if cap.visible and cap.boxId then
        local shapeStr = cap.shape == "dome" and string.format("dome(%.0f)", cap.domeDrop) or "flat"
        local fr = Clamp(cap.frost + cap.gustFrost, 0, 0.85)
        say(string.format("  box: %s (%.0f..%.0f, T=%.0f, B=%.0f, w=%.0f, src=%s, shape=%s, snow=%.1f, frost=%.2f)",
          cap.boxId, cap.left, cap.right, cap.top, cap.bottom, cap.right - cap.left,
          cap.source or "registered", shapeStr, cap.total, fr))
      end
    end
  end
  if EM.skipCount > 0 then
    local parts = {}
    local lineN = 0
    for i = 1, EM.skipCount do
      local sk = EM.SKIPS[i]
      lineN = lineN + 1
      parts[lineN] = (sk.name or "?") .. "=" .. (sk.reason or "skip")
      if lineN >= 6 or i == EM.skipCount then
        local prefix = i <= 6 and string.format("  em-skipped (%d): ", EM.skipCount) or "  em-skipped: "
        say(prefix .. table.concat(parts, ", ", 1, lineN))
        lineN = 0
      end
    end
  elseif IsFrameObj(_G.EditModeManagerFrame) then
    say("  em-skipped: none")
  end
end

-- Registers zone, resting, combat, and Edit Mode layout events to update ambient weather safely (never COMBAT_LOG_EVENT_UNFILTERED).
if CreateFrame then
  local ev = CreateFrame("Frame")
  ev:RegisterEvent("PLAYER_LOGIN")
  ev:RegisterEvent("PLAYER_ENTERING_WORLD")
  ev:RegisterEvent("ZONE_CHANGED")
  ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
  ev:RegisterEvent("ZONE_CHANGED_INDOORS")
  ev:RegisterEvent("PLAYER_UPDATE_RESTING")
  ev:RegisterEvent("PLAYER_REGEN_DISABLED")
  ev:RegisterEvent("PLAYER_REGEN_ENABLED")
  pcall(ev.RegisterEvent, ev, "EDIT_MODE_LAYOUTS_UPDATED")
  ev:SetScript("OnEvent", function(_, event)
    if event == "EDIT_MODE_LAYOUTS_UPDATED" then
      S.discoverTimer = CFG.DISCOVER_INTERVAL
    end
    Weather.Refresh()
    if ns.IsOpen and ns.IsOpen() and ns.W and ns.W.Refresh then ns.W.Refresh() end
  end)
end

AttachShakeListener()
