local _, ns = ...

-- Zone-aware ambient UI weather engine:
-- - Snow mode: 3 cinematic atmospheric depth layers (tiny fast-decaying distant specks that fade in the upper-to-mid
--   sky without colliding with UI, crisp midground crystals with ~18% helical swirling flakes, and large sweeping
--   near-camera bokeh snow puffs), smooth periodic wind gusts, depth slip-past, round water beads and a few sliding
--   drops on the screen glass (GL), melt water under UI elements, hit-driven snow dunes with C2 B-spline curves and
--   angle-of-repose slumping, curved dome profiles, and a dedicated 32-particle breakup snow-puff sub-pool that heavy
--   snowfall can never starve.
-- - Banks fill up to a hilly outline of their own that wanders with the wind (HILL), gusts now and then blow powder off a
--   crest (BL), and frost is cut to the shape of its element (FR): rounded panel corners, a disc inside round portraits and
--   a square per action icon. Hills and frost are seeded from the element's id, and all of it fades with the element.
-- - Ashes & Cinders mode: ADD-blended flickering embers, falling ash flecks, ash dunes with glimmering embers on the same
--   boxes, hills and shapes as snow, soot edges with a faint ember glow, and glowing flecks that drop from heavy ash banks.
-- - Rain mode: what the game reports (WX, C_Weather) or the forced mode drives streaks behind the interface, splashes on the
--   same edges that collect snow, drips from undersides, water on the glass and, in heavy rain, condensation (R). It melts
--   the banks that are there. Snow the game reports makes the snowfall heavier and brings it to other zones.
-- - Safe read-only auto-discovery of verified visible game and third-party UI frames, prioritizing WoW Forever
--   16001 HUD Edit Mode bounding boxes (EditModeManagerFrame.registeredSystemFrames, paused while Edit Mode is
--   open) with outer chat-above-tabs alignment, occupied action bars, native Damage Meter, existing unit/group/cast
--   frames, minimap, quest tracker, bags, and popup windows, plus zero-hook click-to-shake on any UI element,
--   zero-hook chat typing shake-off, and sustained-movement Compass brush-off. Grand Radar is always excluded.
-- - Replacement interfaces are found by what is on screen: a budgeted EnumerateFrames walk collects unit frames by
--   their unit token, action buttons by their secure action, and the quest panel by its background and text.
-- Runs on one unnamed click-through overlay frame with pre-allocated pools so OnUpdate performs zero allocations.
local Kit = ns.ThemeKit
local floor, min, max, abs, sin, cos, sqrt, exp, random = math.floor, math.min, math.max, math.abs, math.sin, math.cos, math.sqrt, math.exp, math.random
local select, type, pcall = select, type, pcall

local Weather = {}
ns.Weather = Weather

local MEDIA = "Interface\\AddOns\\GrandCreatorKit\\media\\"
local TEX_FLAKE = MEDIA .. "weather_flake.tga"
local TEX_EMBER = MEDIA .. "weather_ember.tga"
local TEX_MOUND = MEDIA .. "weather_mound.tga"
local TEX_PUFF = MEDIA .. "weather_puff.tga" -- a small ball of snow, for curved and narrow banks
-- Edge sheets, 8x4 cells: panel corners in rows 1 and 4, square action icons in row 2, discs in row 3.
local TEX_FROST = MEDIA .. "weather_frost.tga"
local TEX_SOOT = MEDIA .. "weather_soot.tga"

local VALID_MODES = { off = true, auto = true, snow = true, rain = true, cinders = true }
local DEFAULT_DB = {
  mode = "auto",
  intensity = 1.0,
  pauseCombat = true,
  includeGameUI = true,
  snowInTowns = false,
  screenDrops = true,
  frostEffects = true,
  rain = true,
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
  MAX_UI_DRIPS = 16,      -- dedicated underside UI element melting drip pool
  UI_DRIP_MIN_SNOW = 2.5, -- minimum bin snow height (px) before a UI frame drips
  MAX_BOXES = 36,
  MAX_EXT_BOXES = 32,
  MAX_EM_SCAN = 96,
  MAX_EM_SKIP_LOG = 32,
  MAX_COLLECT_BTNS = 160,
  MAX_ICONS = 72,         -- action icons with their own frost
  MAX_ROW_ICONS = 14,     -- of which at most this many in one row
  MAX_GRAINS = 36,        -- blown snow or ash in the air
  BINS = 20,
  RENDER_SEGS = 32,
  MAX_PILE_H = 18.0,      -- highest dune on a wide box
  RING_OUT = 1.09,        -- outer radius of a portrait's ring in portrait radii, measured on screenshots
  PUFF_GAP = 2.7,         -- widest spacing (px) at which balls of snow still join into one smooth bank
  MAX_ASH_H = 14.0,       -- ash settles a little lower than snow
  ASH_SETTLE_RATE = 1.1,  -- fine-ash deposits per second for every 100 px of box width at intensity 1
  MELT_RATE = 0.004,      -- ultra-gentle melt while snowing so hit-driven dunes remain crisp
  REPOSE_SLOPE = 2.2,     -- sandpile angle-of-repose threshold (px) before slumping to neighbor i+-1
  SLUMP_RATE = 4.5,       -- fraction/s of excess above REPOSE_SLOPE transferred to immediate neighbor
  SWIRL_CHANCE = 0.25,    -- ~25% of midground (~16% of near) snowflakes are faster helical swirling flakes
  GRAVITY = 210.0,        -- px/s^2 for dislodged snow breakup chunks
  DISCOVER_INTERVAL = 1.0,
  SCAN_BUDGET = 150,      -- frames inspected per update by the on-screen frame walk
  SCAN_MAX_UNITS = 6,     -- remembered frames per unit token
  SCAN_MAX_BTNS = 160,    -- remembered action buttons
  SCAN_MAX_PANELS = 6,    -- remembered quest panels
  SCAN_MAX_TEXTS = 240,   -- frames and regions read while looking for quest text in one panel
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
  LATE_ID      = {},
  LATE         = {}, -- visible Edit Mode unit frames without separate parts, used only when nothing better is on screen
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
  activeEffect = "none", -- "snow" | "rain" | "clearing" (rain or reported snow fading out) | "cinders" | "none"
  isColdZone = false,
  ambientCount = 0,
  flakeBase = 0,      -- snowflakes for the intensity setting alone
  flakeGoal = 0,      -- snowflakes wanted now, more while the game reports snow
  flakeDue = 0,
  gameSnow = false,   -- it snows only because the game says so
  snowAmount = 0,     -- strength (0..1) of the snow the game reports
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
  rowBtnRejected = 0,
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
local BTN = { l = {}, r = {}, b = {}, t = {}, w = {}, idx = {}, ref = {} }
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

-- Water on the screen glass. Beads land, sit and fade (the arrays in D); a few heavy drops stick and slide (L). How often
-- they come and how long they stay is in a settings table: GL.MELT for snow, GL.RAIN for rain.
local GL = {
  MAX_BEADS = 48,
  MAX_SLIDERS = 5,
  BEADS = MEDIA .. "rain_beads.tga",
  BEADS_SMALL = MEDIA .. "rain_beads_small.tga",
  SLIDERS = MEDIA .. "rain_sliders.tga",
  TRAILS = MEDIA .. "rain_trails.tga",
  builtBeads = 0, builtSliders = 0, -- textures made so far; rain needs more than snow
  CELLS = {},            -- usable cells (0-based) of the 8x4 bead sheets
  SLIDER_CELLS = { 0, 1, 2, 3, 4, 7 }, -- the other two (0-based, of 4x2) narrow towards the top like a pear
  SMALL_MAX = 20,        -- beads up to this size use the small sheet
  CENTRE_X = 0.28, CENTRE_Y = 0.30, -- half width and height of the central area, as fractions of the screen
  MELT = {
    beads = 16, sliders = 2,      -- at most this many at once
    band = 0.19, crowd = 1,       -- width of the side bands (share of the screen), and how much drops crowd to its edge
    sideChance = 0.72,            -- share of drops in the side bands; the others lie along the top and bottom
    gapMin = 1.6, gapMax = 3.6,   -- seconds between new drops at intensity 1
    slideChance = 0.16,           -- share of drops in the side bands that are heavy
    centreChance = 0.06,          -- chance that a drop may land in the central area out of combat
    sitMin = 5.0, sitMax = 11.0,  -- seconds a bead stays before it fades
    grow = 18,                    -- largest bead is 8 px plus this
  },
  RAIN = {
    beads = 16, sliders = 1,      -- set from the strength of the rain by R.StepGlass
    band = 0.34, crowd = 1.7, sideChance = 0.66,
    slideChance = 0.14, centreChance = 0.05,
    sitMin = 5.0, sitMax = 13.0,
    grow = 20,
  },
  r = 1, g = 1, b = 1, tintTimer = 0,
}
for i = 0, 31 do
  -- Cells 9, 13 and 30 (counted from 1) have a pointed side.
  if i ~= 8 and i ~= 12 and i ~= 29 then GL.CELLS[#GL.CELLS + 1] = i end
end
local D = { tex = {}, active = {}, still = {}, x = {}, y = {}, size = {}, age = {}, sit = {}, alpha = {} }
local L = {
  tex = {}, trail = {}, active = {}, x = {}, y = {}, startX = {}, startY = {}, size = {}, age = {}, hold = {}, push = {},
  goal = {}, vy = {}, drift = {}, dist = {}, ending = {}, alpha = {}, col = {},
}

-- Hilly upper limit of each bank: how far (px) the wind has carried the dunes, and the wind they lean with (-1..1).
local HILL = { shift = 0, lean = 0, cursor = 0 }
-- Frost pictures on action icons, and the search for a button's icon region.
local FR = {
  n = 0, frame = {}, tex = {}, glow = {}, strength = {}, left = {}, right = {}, bottom = {}, top = {}, col = {}, used = {},
  iconOf = setmetatable({}, { __mode = "k" }), -- icon region of a button, once found
  scanBest = nil, scanArea = 0, scanButton = nil, scanL = 0, scanR = 0, scanB = 0, scanT = 0,
}
-- Embers that glow here and there on an ash bank.
local EB = {
  MAX = 4,               -- most on one bank
  MIN_ASH = 3.0,         -- bank height (px) under an ember
}
-- Snow or ash blown off a crest: at most two blows at once (cap .. strength) and the particles in the air.
local BL = {
  gustSeq = 0, cap = { 0, 0 }, bin = { 1, 1 }, delay = { 0, 0 }, left = { 0, 0 }, acc = { 0, 0 }, strength = { 1, 1 },
  tex = {}, active = {}, veil = {}, x = {}, y = {}, vx = {}, vy = {}, w = {}, h = {}, age = {}, life = {}, alpha = {},
  phase = {}, lastBox = {},
}

-- What the game reports about the weather. TYPES holds the weather numbers; only rain and snow matter here, and the client's
-- own enum replaces them where it has one.
local WX = {
  TYPES = { clear = 0, rain = 1, snow = 2, sandstorm = 3, other = 4 },
  GUESS = 0.5,           -- strength assumed when the client gives none that can be read, and for the forced mode
  kind = nil,            -- "rain", "snow" or nil
  amount = 0,            -- strength, 0..1
  outdoors = true,
  hasAPI = false, hasEvent = false, waiting = false,
  rawType = nil, rawAmount = nil, -- as received, possibly secret; only for WX.Describe
}
-- Rain: streaks (the arrays below) fall behind the interface on a frame of their own, splashes (SP) play on top edges. Built
-- at the first rain.
local R = {
  STREAKS = MEDIA .. "rain_streaks.tga",
  FOG = MEDIA .. "rain_fog.tga",
  MAX_STREAKS = 150,
  built = false, back = nil, fog = nil,
  level = 0, goal = 0,   -- strength now (0..1) and the one it moves to
  live = 0,              -- streaks in the air
  fogAlpha = 0,
  flakes = 0,            -- snowflakes left over from snow: 1 when the rain starts, 0 when they are gone
  thaw = false,          -- a bank or frost is still there
  dropDue = 0, splashDue = 0, dripDue = 0,
  tex = {}, active = {}, x = {}, y = {}, vx = {}, vy = {}, h = {},
}
local SP = {
  ART = MEDIA .. "rain_splash.tga",
  MAX = 24, FRAMES = 8, FPS = 20,
  FOOT = 10 / 64,        -- share of the picture below the edge it plays on
  tex = {}, active = {}, age = {}, frame = {},
}

-- Dedicated underside UI element melting drip pool (16 pre-allocated textures, zero OnUpdate allocations).
local U = {
  tex = {}, active = {}, x = {}, y = {}, startY = {}, vy = {},
  age = {}, hangDur = {}, fallDist = {}, baseW = {}, alpha = {},
  capIdx = {}, uPos = {},
  under = {},            -- hangs from the lower edge (rain) instead of the lip of a bank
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
    isRow = false, probe = nil, coverN = 0, coverSig = 0, cover = {}, runL = {}, runR = {},
    btn = {}, btnN = 0, icoA = 1, icoN = 0,
  }
end

-- On-screen frame walk. `cur` is being filled, `done` holds the last complete walk; the two swap, so nothing is allocated.
local SC = {
  cursor = nil, waiting = false, cycles = 0, visited = 0, lastVisited = 0,
  textWord = false, textLines = 0, textAny = false, textVisits = 0, textFrame = nil, textDepth = 0,
  cur = nil, done = nil,
  UNITS = { "player", "target", "focus", "pet" },
  UNIT_IDS = { player = "screen.player", target = "screen.target", focus = "screen.focus", pet = "screen.pet" },
  ACTION_TYPES = { action = true, pet = true, spell = true, item = true, macro = true, flyout = true, custom = true },
  PANEL_TYPES = { Frame = true, Button = true, ScrollFrame = true },
  -- Client texts that head a quest tracker. Only a hint: counted objectives ("0/4") are enough without them.
  WORD_KEYS = { "QUESTS_LABEL", "TRACKER_HEADER_QUESTS", "OBJECTIVES_TRACKER_LABEL" },
  NOT_TRACKER = { "QuestLog", "QuestMap", "WorldMap", "Gossip", "QuestFrame" },
}
for i = 1, 2 do
  local list = { btn = {}, btnN = 0, panel = {}, score = {}, panelN = 0, unit = {}, unitN = {} }
  for u = 1, #SC.UNITS do
    list.unit[SC.UNITS[u]] = {}
    list.unitN[SC.UNITS[u]] = 0
  end
  if i == 1 then SC.cur = list else SC.done = list end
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

-- Returns true when v is a readable true value (secret values count as false and are never compared).
local function SafeTrue(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return false end
  end
  return v == true or v == 1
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

-- Lets a texture sit between whole pixels where the client allows it, so small mounds keep their shape.
local function SetTexSmooth(tex)
  if type(tex.SetSnapToPixelGrid) == "function" then pcall(tex.SetSnapToPixelGrid, tex, false) end
  if type(tex.SetTexelSnappingBias) == "function" then pcall(tex.SetTexelSnappingBias, tex, 0) end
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
  if type(w.rain) ~= "boolean" then w.rain = DEFAULT_DB.rain end
  return w
end

-- Returns the configured weather mode ("off", "auto", "snow", "rain", or "cinders").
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

-- Returns true when Auto mode follows the rain the game reports.
function Weather.Rain()
  return Weather.EnsureDB().rain == true
end

-- Lets Auto mode follow the game's rain, or stops it at once. The forced rain mode is not affected.
function Weather.SetRain(on)
  local db = Weather.EnsureDB()
  db.rain = on and true or false
  if not db.rain and db.mode == "auto" and S.activeEffect == "rain" then S.activeEffect = "none" end
  Weather.Refresh()
end

-- Returns true when water on the screen glass is enabled: melting flakes in snow, drops and condensation in rain.
function Weather.ScreenDrops()
  return Weather.EnsureDB().screenDrops == true
end

-- Removes all beads, sliding drops and trails from the screen glass (zero allocations).
function GL.Clear()
  for d = 1, GL.builtBeads do
    D.active[d] = false
    SetTexShown(D.tex[d], false)
  end
  for d = 1, GL.builtSliders do
    L.active[d] = false
    SetTexShown(L.tex[d], false)
    SetTexShown(L.trail[d], false)
  end
end

-- Lets every drop on the glass fade soon, each in its own time, when the rain is over.
function GL.LetGo()
  for d = 1, GL.builtBeads do
    if D.active[d] then D.sit[d] = min(D.sit[d], D.age[d] + random() * 4) end
  end
  for d = 1, GL.builtSliders do
    if L.active[d] then L.dist[d] = min(L.dist[d], L.startY[d] - L.y[d] + random() * 40) end
  end
end

-- Hides and clears all underside UI element melting drips (zero allocations).
local function ClearAllUIDrips()
  for u = 1, CFG.MAX_UI_DRIPS do
    U.active[u] = false
    if U.tex[u] then SetTexShown(U.tex[u], false) end
  end
end

-- Hides the frost (or soot) and ember glow of one cap slot, its action icons included.
local function HideFrostTextures(cap)
  SetTexShown(cap.frostL, false)
  SetTexShown(cap.frostR, false)
  SetTexShown(cap.glowL, false)
  SetTexShown(cap.glowR, false)
  for i = cap.icoA, cap.icoA + cap.icoN - 1 do
    SetTexShown(FR.frame[i], false)
  end
end

-- Hides and clears corner frost rime or soot across all cap slots (zero allocations).
local function ClearAllFrost()
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap then
      cap.frost = 0
      cap.gustFrost = 0
      cap.gustFrostTarget = 0
      HideFrostTextures(cap)
    end
  end
end

-- Enables or disables water on the screen glass.
function Weather.SetScreenDrops(on)
  Weather.EnsureDB().screenDrops = on and true or false
  if not Weather.EnsureDB().screenDrops then
    GL.Clear()
  elseif S.dripCooldown > 2.5 then
    S.dripCooldown = 2.5
  end
end

-- Returns true when corner frost (snow) and soot (ash) on UI elements are enabled.
function Weather.FrostEffects()
  return Weather.EnsureDB().frostEffects == true
end

-- Enables or disables corner frost (snow) and soot (ash) on UI elements.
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
-- Never applies a blanket seasonal calendar override; town snow only activates when snowInTowns is enabled. With "none" a
-- second result tells whether the player is in a town without snow.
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
  local inTown = SafeIsResting() or (mapID and TOWN_MAP_IDS[mapID]) or (subLo and TOWN_NAMES[subLo])
    or (zoneLo and TOWN_NAMES[zoneLo]) or false
  if inTown and Weather.SnowInTowns() then return "snow" end
  return "none", inTown
end

-- Returns true for a value the client keeps secret, which must not be compared, indexed or calculated with.
function WX.Secret(v)
  if type(issecretvalue) ~= "function" then return false end
  local ok, secret = pcall(issecretvalue, v)
  return (ok and secret) and true or false
end

-- Takes the numbers for rain and snow from the client's enum when it has both and they differ.
function WX.LoadTypes()
  local e = type(Enum) == "table" and Enum.WeatherType
  if type(e) ~= "table" then return end
  local rain, snow = SafeNum(e.Rain), SafeNum(e.Snow)
  if rain and snow and rain ~= snow then WX.TYPES.rain, WX.TYPES.snow = rain, snow end
end

-- Returns the two fields of a weather report. Called protected, because the report may not be readable.
function WX.Fields(report)
  return report.type, report.intensity
end

-- Reads the weather the game reports into WX. Without the client call, a report or a known type there is no game weather. A
-- strength that cannot be read counts as WX.GUESS, others are limited to 0..1.
function WX.Read()
  WX.kind, WX.amount, WX.rawType, WX.rawAmount = nil, 0, nil, nil
  WX.hasAPI = type(C_Weather) == "table" and type(C_Weather.GetCurrentWeather) == "function"
  if not WX.hasAPI then return end
  local ok, report = pcall(C_Weather.GetCurrentWeather)
  if not ok or WX.Secret(report) or type(report) ~= "table" then return end
  local okF, kind, amount = pcall(WX.Fields, report)
  if not okF then return end
  WX.rawType, WX.rawAmount = kind, amount
  kind = SafeNum(kind)
  if kind == WX.TYPES.rain then WX.kind = "rain" elseif kind == WX.TYPES.snow then WX.kind = "snow" end
  if WX.kind then WX.amount = Clamp(SafeNum(amount) or WX.GUESS, 0, 1) end
end

-- Reads whether the player is outdoors; true when the client does not say. Returns true when that changed.
function WX.ReadPlace()
  local out = true
  if type(IsIndoors) == "function" then
    local ok, inside = pcall(IsIndoors)
    if ok and not WX.Secret(inside) then out = not SafeTrue(inside) end
  elseif type(IsOutdoors) == "function" then
    local ok, outside = pcall(IsOutdoors)
    if ok and not WX.Secret(outside) then out = SafeTrue(outside) end
  end
  local changed = out ~= WX.outdoors
  WX.outdoors = out
  return changed
end

-- While the game reports rain or snow in Auto mode, looks every two seconds whether the player went in or out, because not
-- every doorway sends an event.
function WX.Watch()
  if WX.waiting or not WX.kind or Weather.Mode() ~= "auto" then return end
  if type(C_Timer) ~= "table" or type(C_Timer.After) ~= "function" then return end
  WX.waiting = pcall(C_Timer.After, 2, WX.Check)
end

-- Ends one wait of WX.Watch: updates the weather when the player went in or out, and waits again.
function WX.Check()
  WX.waiting = false
  if WX.ReadPlace() then Weather.Refresh() else WX.Watch() end
end

-- Returns the strength of the rain (0.12..1): the game's, or WX.GUESS when forced, times the intensity setting.
function WX.RainStrength()
  local db = Weather.EnsureDB()
  return Clamp((db.mode == "rain" and WX.GUESS or WX.amount) * db.intensity, 0.12, 1)
end

-- Returns a raw value from the client as text for /gdebug.
function WX.Describe(v)
  if WX.Secret(v) then return "secret" end
  return tostring(v)
end

-- Returns the effect for the chosen mode, combat aside, and true when it snows only because the game says so. In Auto mode
-- volcanic zones keep their ashes. Elsewhere reported rain wins over the snow of a zone or town, and indoors it means no
-- weather at all. Reported snow also falls in other zones, but in towns only with Snow in Towns.
function WX.Wanted()
  local db = Weather.EnsureDB()
  if db.mode == "off" then return "none" end
  if db.mode ~= "auto" then return db.mode end
  local zone, inTown = Weather.DetectZone()
  if zone == "cinders" then return zone end
  if db.rain and WX.kind == "rain" then return WX.outdoors and "rain" or "none" end
  if zone == "none" and WX.kind == "snow" and WX.outdoors and not inTown then return "snow", true end
  return zone
end

-- Resolves the currently active effect considering mode, weather, zone detection, and combat pause. The second result is that
-- of WX.Wanted.
local function ResolveEffect()
  if Weather.EnsureDB().pauseCombat and InCombat() then return "none" end
  return WX.Wanted()
end

-- Returns the currently running effect ("snow", "rain", "clearing" while rain or reported snow fades out, "cinders", or
-- "none").
function Weather.ActiveEffect()
  return S.activeEffect
end

-- Returns true when weather would run but is currently paused because of combat.
function Weather.IsCombatPaused()
  return Weather.PauseCombat() and InCombat() and WX.Wanted() ~= "none"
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
  if not (okV and SafeTrue(vis)) then return false end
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

-- Hides the embers of a cap.
function EB.Hide(cap)
  if not cap.emberOn then return end
  cap.emberOn = false
  for e = 1, EB.MAX do SetTexShown(cap.ember[e], false) end
end

-- Resets a single snow/ash cap slot and hides all of its mound and frost textures (zero allocations).
local function ClearCap(cap)
  local bins, tex = cap.bins, cap.tex
  for k = 1, CFG.BINS do
    bins[k] = 0
  end
  for s = 1, CFG.RENDER_SEGS do
    SetTexShown(tex[s], false)
  end
  EB.Hide(cap)
  cap.segN = 0
  HideFrostTextures(cap)
  cap.boxId = nil
  cap.fitId = nil
  cap.edgeId = nil
  cap.owner = nil
  cap.alpha = 1
  cap.icoA = 1
  cap.icoN = 0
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
  cap.cover = nil
  cap.runL = nil
  cap.runR = nil
  cap.openBins = CFG.BINS
end

-- Clears all cap slots and hides all mound textures (zero allocations).
local function ClearAllCaps()
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap then ClearCap(cap) end
  end
end

-- Returns the height of the cap's surface at t in [-1, 1]: level, or the arc of the circle that spans the box and drops
-- domeDrop at its ends (a quarter ellipse when the drop is larger than half the width).
local function CapBaseY(cap, t)
  local drop = cap.domeDrop
  if cap.shape == "dome" and drop > 0 then
    local half = (cap.right - cap.left) * 0.5
    if drop < half then
      local radius = (half * half + drop * drop) / (2 * drop)
      return cap.top - radius + sqrt(radius * radius - t * t * half * half)
    end
    return cap.top - drop * (1 - sqrt(max(0, 1 - t * t)))
  end
  return cap.top
end

-- Returns a stable number (0..65520) for a box id.
function HILL.Hash(id)
  local h = 7
  for i = 1, #id do h = (h * 31 + id:byte(i)) % 65521 end
  return h
end

-- Returns the k-th stable pseudo-random number in [0, 1) of a seed.
function HILL.Rnd(seed, k)
  local v = sin(seed * 12.9898 + k * 78.233) * 43758.5453
  return v - floor(v)
end

-- Returns the highest dune (px) that looks natural on an edge w px wide.
function HILL.Highest(w)
  return Clamp(3.2 + w * 0.062, 4.6, CFG.MAX_PILE_H)
end

-- Returns the relative limit (0..1) at u in [0, 1] of an edge w px wide: dunes of uneven place, width and height with dips
-- between them, lower towards both ends. HILL.shift carries them along the edge; one that leaves at an end shrinks away
-- there and returns at the other. HILL.lean makes them gentle to windward and steep on the sheltered side. A narrow edge
-- has a single dune that wanders around the middle.
function HILL.Shape(seed, u, w)
  local n = w < 70 and 1 or Clamp(floor(w / 110 + 0.5) + 2, 3, 5)
  local tallest = floor(HILL.Rnd(seed, 1) * n) + 1
  local step = n == 1 and 1 or 1.4 / n
  local best = 0
  for i = 1, n do
    local wide = (0.16 + 0.12 * HILL.Rnd(seed, i + 20)) * step
    local tall = (i == tallest and 1 or 0.42 + 0.42 * HILL.Rnd(seed, i + 30))
      * (0.86 + 0.14 * sin(HILL.Rnd(seed, i + 40) * 6.28 + S.simTime * (0.010 + 0.012 * HILL.Rnd(seed, i + 50))))
    local at
    if n == 1 then
      at = 0.5 + 0.16 * sin(HILL.Rnd(seed, 11) * 6.28 + HILL.shift / w)
      wide = wide * 1.6
    else
      at = (((i - 0.5 + (HILL.Rnd(seed, i + 10) - 0.5) * 0.5) * step + HILL.shift / w) % 1.4) - 0.2
      local near = Clamp(min(at + 0.2, 1.2 - at) * 4, 0, 1)
      tall = tall * near * near * (3 - 2 * near)
    end
    local d = u - at
    d = d / (wide * (d > 0 and 1 - 0.45 * HILL.lean or 1 + 0.45 * HILL.lean))
    best = max(best, tall * exp(-0.5 * d * d))
  end
  local t = Clamp(min(u, 1 - u) / min(0.5, 24 / w), 0, 1)
  return (0.15 + 0.85 * best) * (0.22 + 0.78 * t * (2 - t))
end

-- Returns the limit (px) at u in [0, 1] of the exposed end of an action bar row, w px wide: a drift leaning against the row
-- above, which stands at the left (wallLeft) or right. Height and slope differ from end to end.
function HILL.Lean(seed, u, w, wallLeft)
  local away = wallLeft and u or 1 - u
  local high = (5.0 + 7.0 * HILL.Rnd(seed, 2)) * min(1.3, sqrt(w / 28))
    * (0.90 + 0.10 * sin(HILL.Rnd(seed, 3) * 6.28 + S.simTime * 0.017))
  return high * (0.10 + 0.90 * (1 - away) ^ (0.7 + 1.8 * HILL.Rnd(seed, 4)))
end

-- Returns the limit (px) of a cap at u in [0, 1] of its width, on the exposed stretch a..b (fractions of the width), for
-- snow. a and b are 0 and 1 unless the box is an action bar row under another one.
function HILL.At(cap, u, a, b)
  local span = cap.right - cap.left
  local w = max(1, (b - a) * span)
  local seed = cap.seed + floor(a * 97)
  u = Clamp((u - a) / max(0.001, b - a), 0.02, 0.98)
  if w < 70 and (a > 0.001) ~= (b < 0.999) then return HILL.Lean(seed, u, w, a > 0.001) end
  return HILL.Highest(w) * HILL.Shape(seed, u, w)
end

-- Fits the height limit of every bin to the hills as they are now. It always gives the same hills for the same box, wind and
-- time, so a rescan changes nothing. What lies in a bin keeps its share of the limit: a full bank moves with its hills and
-- a bare bin stays bare (zero allocations).
function HILL.Fit(cap)
  local sameBox = cap.fitId == cap.boxId
  cap.fitId, cap.fitSig, cap.fitSpan = cap.boxId, cap.cover and cap.coverSig or 0, cap.right - cap.left
  local lim, bins, cover, binsN = cap.lim, cap.bins, cap.cover, CFG.BINS
  local open = 0
  local scale = S.activeEffect == "cinders" and CFG.MAX_ASH_H / CFG.MAX_PILE_H or 1
  local total, highest = 0, 0
  for k = 1, binsN do
    local h, old = 0, lim[k]
    if not (cover and cover[k]) then
      open = open + 1
      cap.open[open] = k
      h = HILL.At(cap, (k - 0.5) / binsN, cover and cap.runL[k] or 0, cover and cap.runR[k] or 1) * scale
    end
    if sameBox and old > 0 then bins[k] = bins[k] * h / old end
    if bins[k] > h then bins[k] = h end
    lim[k] = h
    total = total + h
    highest = max(highest, h)
  end
  cap.limTotal, cap.limMax = max(0.1, total), max(0.1, highest)
end

-- Fits the hills again when the box, its width or its exposed stretches changed.
function HILL.Check(cap)
  if cap.fitId ~= cap.boxId or cap.fitSig ~= (cap.cover and cap.coverSig or 0) or abs(cap.fitSpan - cap.right + cap.left) > 2 then
    HILL.Fit(cap)
  end
end

-- Lets the hills wander with the wind, about a dune's width in three minutes. The wind they follow swings round over a minute
-- after a gust from the other side. Two boxes are refitted per update, in turn.
function HILL.Step(dt)
  HILL.lean = HILL.lean + (S.gustDir * 0.85 - HILL.lean) * min(1, dt / 45)
  HILL.shift = HILL.shift + HILL.lean * 0.55 * dt
  for _ = 1, 2 do
    HILL.cursor = HILL.cursor % CFG.MAX_BOXES + 1
    local cap = capPool[HILL.cursor]
    if cap.visible then HILL.Fit(cap) end
  end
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
    vy = -(20 + random() * 26)
    alpha = 0.42 + random() * 0.28
    col = ASH_COLORS[random(1, #ASH_COLORS)]
  else
    sz = (layer == 1 and 5.5 or (layer == 2 and 9.0 or 13.5)) + random() * 4.0
    vy = (layer == 1 and 24 or (layer == 2 and 38 or 54)) + random() * 26
    alpha = 0.72 + random() * 0.28
    col = EMBER_COLORS[random(1, #EMBER_COLORS)]
  end

  local x = initial and (random() * S.screenW) or (random() * S.screenW - S.screenW * 0.12)
  local y
  if initial then
    y = random() * S.screenH
  elseif isAsh then
    y = S.screenH + random() * 18
  else
    y = -random() * 34
  end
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

-- Launches one breakup particle from the dedicated 32-slot burst sub-pool: a tumbling snow chunk or powder puff, or in
-- cinders mode a falling ash chunk or a rising ember spark.
local function LaunchBurst(x, y, strength, isCinder)
  local i = S.burstNext
  S.burstNext = S.burstNext + 1
  if S.burstNext > CFG.MAX_PARTICLES then S.burstNext = CFG.BURST_START end
  local isEmber = isCinder and random() < 0.5
  local variant = isCinder and 4 or (random() < 0.45 and 4 or random(1, 3))
  local isPuff = (not isEmber) and (variant == 4)
  local sz = isEmber and (7.5 + random() * 6.0) or (isPuff and (9.0 + random() * 5.0) or (6.5 + random() * 4.5))
  local rot = random() * 6.28318
  local life = 0.55 + random() * (isEmber and 0.45 or 0.50)
  local alpha = isPuff and (0.78 + random() * 0.16) or 0.96
  P.active[i] = true
  P.kind[i] = isEmber and 1 or 2
  P.layer[i] = isCinder and 2 or 3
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
    if isCinder then
      local col = ASH_COLORS[random(1, #ASH_COLORS)]
      SetTexArt(tex, TEX_FLAKE, col[1], col[2], col[3], "BLEND")
    else
      SetTexArt(tex, TEX_FLAKE, 0.95, 0.98, 1.00, "BLEND")
    end
    SetTexQuad(tex, q[1], q[2], q[3], q[4])
  end
  tex:SetSize(sz, sz)
  tex:SetAlpha(alpha)
  SetTexRot(tex, rot)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - sz * 0.5, y - sz * 0.5)
  SetTexShown(tex, true)
end

-- Spawns count (6-14) guaranteed tumbling breakup chunks & puffs from piled bins on cap (zero allocs).
local function SpawnBreakupPuffs(cap, count, strength, isCinder)
  local bins = cap.bins
  local binsN = CFG.BINS
  local snowyN = 0
  local bestK, bestH = 1, 0
  for k = 1, binsN do
    local hk = bins[k]
    if hk > bestH then bestH = hk; bestK = k end
    if hk > CFG.MIN_RENDER_H then
      snowyN = snowyN + 1
      snowyIdx[snowyN] = k
    end
  end
  if snowyN == 0 then
    if bestH <= 0.05 then return 0 end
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

-- Returns true when (x, y) lies in the central area, where drops would be in the way.
function GL.InCentre(x, y)
  return abs(x / S.screenW - 0.5) < GL.CENTRE_X and abs(y / S.screenH - 0.5) < GL.CENTRE_Y
end

-- Picks a place for a drop near the edges of the screen by the settings in cfg: mostly the left and right bands, sometimes
-- the top or bottom.
function GL.PickSpot(cfg)
  local w, h = S.screenW, S.screenH
  if random() < cfg.sideChance then
    local x = random() ^ cfg.crowd * cfg.band * w
    return random() < 0.5 and x or w - x, (0.10 + random() * 0.84) * h
  end
  return random() * w, random() < 0.6 and (0.83 + random() * 0.13) * h or (0.04 + random() * 0.13) * h
end

-- Every 20 s sets the tint of new drops from the time of day: near white by day, dim blue-grey at night.
function GL.UpdateTint(dt)
  GL.tintTimer = GL.tintTimer - dt
  if GL.tintTimer > 0 then return end
  GL.tintTimer = 20
  local day = 1
  if type(GetGameTime) == "function" then
    local ok, hour, minute = pcall(GetGameTime)
    hour = ok and SafeNum(hour) or nil
    minute = ok and SafeNum(minute) or 0
    if hour then day = Clamp(min(hour + minute / 60 - 5, 21 - hour - minute / 60) / 1.5, 0, 1) end
  end
  GL.r, GL.g, GL.b = 0.50 + 0.47 * day, 0.55 + 0.43 * day, 0.65 + 0.35 * day
end

-- Gives a texture a random round bead from the sheet that suits its size. The drop fills 52/64 of the picture.
function GL.SetBeadArt(tex, size)
  local cell = GL.CELLS[random(1, #GL.CELLS)]
  local col, row = cell % 8, floor(cell / 8)
  SetTexArt(tex, size <= GL.SMALL_MAX and GL.BEADS_SMALL or GL.BEADS, GL.r, GL.g, GL.b, "BLEND")
  SetTexQuad(tex, col / 8, (col + 1) / 8, row / 4, (row + 1) / 4)
end

-- Creates the textures of the beads from..to and of the sliding drops first..last.
function GL.Build(from, to, first, last)
  local ov = S.overlay
  GL.builtBeads, GL.builtSliders = to, last
  for d = from, to do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 2)
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(tex, false)
    D.tex[d], D.active[d] = tex, false
  end
  for d = first, last do
    local trail = ov:CreateTexture(nil, "OVERLAY", nil, 2)
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 3)
    trail:ClearAllPoints()
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(trail, false)
    SetTexShown(tex, false)
    L.tex[d], L.trail[d], L.active[d] = tex, trail, false
  end
end

-- Puts one resting bead of the given size on the glass for sit seconds. Returns false when limit beads are there.
function GL.SpawnBead(x, y, size, sit, limit)
  for d = 1, limit do
    if not D.active[d] then
      D.active[d], D.still[d] = true, false
      D.x[d], D.y[d], D.size[d] = x, y, size
      D.age[d], D.sit[d], D.alpha[d] = 0, sit, 0.90 + random() * 0.10
      GL.SetBeadArt(D.tex[d], size)
      D.tex[d]:SetAlpha(0)
      SetTexShown(D.tex[d], true)
      return true
    end
  end
  return false
end

-- Puts one heavy drop on the glass that will slide down in bursts. Returns false when limit of them are there
-- or another one is close beside it.
function GL.SpawnSlider(x, y, size, limit)
  for d = 1, limit do
    if L.active[d] and abs(L.x[d] - x) < 70 then return false end
  end
  for d = 1, limit do
    if not L.active[d] then
      L.active[d] = true
      L.x[d], L.y[d], L.startX[d], L.startY[d] = x, y, x, y
      L.size[d], L.age[d], L.alpha[d] = size, 0, 0.92 + random() * 0.08
      L.hold[d], L.push[d], L.goal[d] = 0.8 + random() * 1.8, 0.2 + random() * 0.4, 50 + random() * 80
      L.vy[d], L.drift[d], L.ending[d] = 0, 0, 0
      L.dist[d] = min(size * 4, 90 + random() * 110) -- a trail picture is four times as high as it is wide
      L.col[d] = random(0, 3)
      local cell = GL.SLIDER_CELLS[random(1, #GL.SLIDER_CELLS)]
      local col, row = cell % 4, floor(cell / 4)
      SetTexArt(L.tex[d], GL.SLIDERS, GL.r, GL.g, GL.b, "BLEND")
      SetTexQuad(L.tex[d], col / 4, (col + 1) / 4, row / 2, (row + 1) / 2)
      SetTexArt(L.trail[d], GL.TRAILS, GL.r, GL.g, GL.b, "BLEND")
      L.tex[d]:SetAlpha(0)
      SetTexShown(L.tex[d], true)
      return true
    end
  end
  return false
end

-- Lets a drop form at (x, y) by the settings in cfg: a bead, or in the side bands now and then a heavy drop, which can
-- slide straight down there without reaching the central area. Returns false when nothing was placed.
function GL.Spawn(x, y, cfg)
  if GL.InCentre(x, y) and (InCombat() or random() >= cfg.centreChance) then return false end
  if abs(x / S.screenW - 0.5) > GL.CENTRE_X + 0.03 and y > S.screenH * 0.3 and random() < cfg.slideChance
    and GL.SpawnSlider(x, y, 29 + random() * 15, cfg.sliders) then
    return true
  end
  local r = random()
  return GL.SpawnBead(x, y, 8 + cfg.grow * r * r, cfg.sitMin + random() * (cfg.sitMax - cfg.sitMin), cfg.beads)
end

-- Spawns one droplet of melt water (snow) or one glowing fleck (ash) under a piled bin of capIdx, or with under set a drop
-- of rain on its lower edge (zero allocs).
local function TrySpawnUIDrip(capIdx, under)
  local cap = capPool[capIdx]
  if not (cap and cap.visible and (under or cap.maxBin >= CFG.UI_DRIP_MIN_SNOW)) then return false end
  local slot
  for u = 1, CFG.MAX_UI_DRIPS do
    if not U.active[u] then slot = u; break end
  end
  if not slot then return false end

  local bins = cap.bins
  local binsN = CFG.BINS
  local pickK = random(1, binsN)
  if not under then
    local startK = pickK
    pickK = nil
    for step = 0, binsN - 1 do
      local k = ((startK + step - 1) % binsN) + 1
      if bins[k] >= CFG.UI_DRIP_MIN_SNOW then pickK = k; break end
    end
    if not pickK then return false end
  end

  local span = cap.right - cap.left
  if span <= 0 then return false end
  local uPos = Clamp((pickK - 0.5 + (random() - 0.5) * 0.55) / binsN, 0.04, 0.96)
  if under and cap.shape == "dome" then uPos = 0.38 + 0.24 * uPos end -- the lowest part of something round
  local x = cap.left + uPos * span
  local baseY = under and cap.bottom or CapBaseY(cap, uPos * 2 - 1) - 1.5
  local w = 6.0 + random() * 2.4
  local a = (0.84 + random() * 0.14) * cap.alpha

  U.active[slot] = true
  U.capIdx[slot] = capIdx
  U.under[slot] = under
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
  local bw = w * 0.5
  if S.activeEffect == "cinders" then
    local col = EMBER_COLORS[random(2, #EMBER_COLORS)]
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
    SetTexQuad(tex, 0, 1, 0, 1)
  else
    GL.SetBeadArt(tex, w)
  end
  tex:SetSize(bw, bw)
  tex:SetAlpha(a * 0.35)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x - bw * 0.5, baseY - bw)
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

-- Lets a few embers glow on an ash bank, more on a wide one. Each swells and dies slowly in its own time and comes back at
-- another spot, so they never line up (zero allocations).
function EB.Draw(cap)
  local span = cap.right - cap.left
  local n = Clamp(floor(span / 75 + 0.5), 1, EB.MAX)
  cap.emberOn = true
  for e = 1, EB.MAX do
    local tex, seed = cap.ember[e], cap.seed + e * 131
    local alpha = 0
    if e <= n then
      local period = 5 + 5 * HILL.Rnd(seed, 1)
      local at = S.simTime / period + HILL.Rnd(seed, 2)
      local round = floor(at)
      local u = 0.05 + 0.90 * HILL.Rnd(seed, 3 + round % 97)
      local k = floor(u * CFG.BINS) + 1
      local h = cap.cover and cap.cover[k] and 0 or cap.bins[k]
      if h >= EB.MIN_ASH then
        local glow = sin(3.14159265 * (at - round))
        alpha = glow * glow * (0.45 + 0.40 * HILL.Rnd(seed, 101 + round % 89)) * cap.alpha
        local size = 5 + 5 * HILL.Rnd(seed, 201 + round % 83)
        tex:SetSize(size * 1.3, size)
        tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", cap.left + u * span - size * 0.65,
          CapBaseY(cap, u * 2 - 1) + h * (0.30 + 0.45 * HILL.Rnd(seed, 301 + round % 79)) - size * 0.5)
      end
    end
    if alpha > 0.02 then tex:SetAlpha(alpha) end
    SetTexShown(tex, alpha > 0.02)
  end
end

-- Draws the snow or ash bank of a cap. Level edges use wide overlapping mounds along a smooth curve through the bins.
-- Domes and the exposed ends of covered action bar rows use small balls side by side, which follow an arc or lean against
-- the row above without steps. Ash carries a few embers (zero allocations).
local function RenderCap(cap)
  local span = cap.right - cap.left
  if span <= 0 then return end
  local binsN, maxSegs = CFG.BINS, CFG.RENDER_SEGS
  local bins, tex = cap.bins, cap.tex
  local isCinder = (S.activeEffect == "cinders")
  local total, maxBin = 0, 0
  for k = 1, binsN do
    local hk = bins[k]
    total = total + hk
    if hk > maxBin then maxBin = hk end
  end
  cap.total = total
  cap.maxBin = maxBin

  if total <= 0 then
    for s = 1, cap.segN do SetTexShown(tex[s], false) end
    cap.segN = 0
    EB.Hide(cap)
    return
  end

  local isDome = (cap.shape == "dome" and cap.domeDrop > 0)
  local cover, runL, runR = cap.cover, cap.runL, cap.runR
  local exposed = cover and span * cap.openBins / binsN or span
  local puffs = isDome or cover ~= nil and exposed / maxSegs <= CFG.PUFF_GAP
  local segs = maxSegs
  if puffs then
    segs = Clamp(floor(exposed / 1.3 + 0.5), 16, maxSegs)
  elseif not cover then
    segs = Clamp(floor(span / 9.5 + 0.5), 12, maxSegs)
  end
  -- 0: mounds, 1: upper halves of balls on a level edge, 2: whole balls on a dome
  local art = puffs and (isDome and 2 or 1) or 0
  if art ~= cap.art then
    cap.art = art
    for s = 1, maxSegs do
      tex[s]:SetTexture(puffs and TEX_PUFF or TEX_MOUND)
      SetTexQuad(tex[s], 0, 1, 0, art == 1 and 0.5 or 1)
    end
  end

  local ov = S.overlay
  local segW = min(span * 0.62, exposed / segs * 3.7)
  local minH = CFG.MIN_RENDER_H
  local foot = Clamp(cap.limMax * 0.24, 1.2, 2.8)
  local ashScale = isCinder and CFG.MAX_ASH_H / CFG.MAX_PILE_H or 1
  local half, drop = span * 0.5, cap.domeDrop
  local radius = isDome and (drop < half and (half * half + drop * drop) / (2 * drop) or half) or 0

  for s = 1, segs do
    local u, h
    local t = tex[s]
    local lo, hi = cap.left - 1, cap.right + 1
    if cover then
      -- Spread over the exposed bins only. Such an end is a bin or two wide, so its slope comes from the outline itself.
      local pos = (s - 0.5) / segs * cap.openBins
      local j = floor(pos)
      local k = cap.open[j + 1] or binsN
      local a, b = runL[k], runR[k]
      u = Clamp((k - 1 + pos - j) / binsN, a, b)
      h = bins[k] / max(0.1, cap.lim[k]) * HILL.At(cap, u, a, b) * ashScale
      lo, hi = cap.left + a * span - 1, cap.left + b * span + 1
    else
      u = (s - 0.5) / segs
      h = SampleCapHeight(bins, binsN, u)
    end
    if h > minH then
      local x, y = cap.left + u * span, CapBaseY(cap, u * 2 - 1)
      local w, drawH
      if isDome then
        -- Each ball rests on the curve, pushed out along its normal.
        w = h + foot + 1.0
        drawH = w
        local nx = (u * 2 - 1) * half / radius
        local out = w * 0.5 - 1.2
        x, y = x + nx * out - w * 0.5, y + sqrt(max(0, 1 - nx * nx)) * out - w * 0.5
      elseif puffs then
        drawH = h + foot
        w = max(5, drawH * 1.3)
        x, y = Clamp(x, lo + w * 0.25, hi - w * 0.25) - w * 0.5, y - 1.5
      else
        w, drawH = segW, h * 1.10 + foot
        x, y = x - w * 0.5, y - 1.5
        if x < lo then x = lo end
        if x + w > hi then x = hi - w end
      end
      t:SetSize(w, drawH)
      t:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", x, y)
      local a = h < 1.8 and (0.46 + 0.52 * ((h - minH) / (1.8 - minH))) or 0.98
      t:SetAlpha(Clamp(a, 0.38, 0.98) * cap.alpha)
      SetTexShown(t, true)
    else
      SetTexShown(t, false)
    end
  end
  for s = segs + 1, cap.segN do
    SetTexShown(tex[s], false)
  end
  cap.segN = segs
  if isCinder then EB.Draw(cap) end
end

-- Creates one click-through frame for frost, below the snow overlay.
function FR.NewHost(ov)
  local f = CreateFrame("Frame", nil, ov)
  f:SetAllPoints(ov)
  f:EnableMouse(false)
  FR.SetLayer(f, nil)
  return f
end

-- Creates a hidden frost texture and the ember glow that lies on it in cinders mode.
function FR.NewPair(host)
  local tex = host:CreateTexture(nil, "ARTWORK")
  local glow = host:CreateTexture(nil, "ARTWORK", nil, 1)
  SetTexArt(tex, TEX_FROST, 0.84, 0.94, 1.00, "BLEND")
  SetTexArt(glow, TEX_SOOT, 1.00, 0.42, 0.10, "ADD")
  tex:ClearAllPoints()
  glow:ClearAllPoints()
  SetTexSmooth(tex)
  SetTexSmooth(glow)
  SetTexShown(tex, false)
  SetTexShown(glow, false)
  return tex, glow
end

-- Puts one of our frost frames just above the frame that draws obj (an icon or portrait), so that borders, cooldowns and
-- texts in higher frames stay on top of it. Without obj it goes above the interface, right under the snow.
function FR.SetLayer(host, obj)
  local strata, level
  if IsFrameObj(obj) then
    local owner = obj
    if type(obj.GetFrameLevel) ~= "function" and type(obj.GetParent) == "function" then
      local ok, parent = pcall(obj.GetParent, obj)
      owner = ok and IsFrameObj(parent) and parent or nil
    end
    if owner and type(owner.GetFrameStrata) == "function" and type(owner.GetFrameLevel) == "function" then
      local okS, s = pcall(owner.GetFrameStrata, owner)
      local okL, l = pcall(owner.GetFrameLevel, owner)
      strata, level = okS and SafeStr(s) or nil, okL and SafeNum(l) or nil
    end
  end
  if not (strata and level) then strata, level = "TOOLTIP", 0 end
  pcall(host.SetFrameStrata, host, strata)
  pcall(host.SetFrameLevel, host, level + 1)
end

-- Shows cell (row 0..3, col 0..7) of an edge sheet on tex, optionally mirrored.
function FR.SetCell(tex, row, col, mirror)
  local u0, u1 = col / 8 + 0.001, (col + 1) / 8 - 0.001
  if mirror then u0, u1 = u1, u0 end
  SetTexQuad(tex, u0, u1, row / 4 + 0.002, (row + 1) / 4 - 0.002)
end

-- Places a frost texture and its glow with their lower left corner at (x, y). The glow uses another pattern of the same
-- shape, so embers shine between the soot.
function FR.PlacePair(tex, glow, row, col, mirror, x, y, w, h)
  FR.SetCell(tex, row, col, mirror)
  FR.SetCell(glow, row, (col + 3) % 8, mirror)
  tex:SetSize(w, h)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x, y)
  glow:SetSize(w, h)
  glow:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", x, y)
end

-- Returns the side and the lower left corner of the frost disc of a dome. On a portrait the snow follows the outside of the
-- ring and the disc stays within its inner edge (0.9 of the portrait); elsewhere it lies a little inside the dome.
function FR.Disc(cap)
  local half, drop = (cap.right - cap.left) * 0.5, cap.domeDrop
  local radius = drop < half and (half * half + drop * drop) / (2 * drop) or half
  local size = radius * 2 * (cap.owner and 0.9 / CFG.RING_OUT or 0.92)
  return size, cap.left + half - size * 0.5, cap.top - radius - size * 0.5
end

-- Returns width, height and pattern (0..15) of the left or right corner of a flat cap. The two corners always differ.
function FR.Corner(cap, isRight)
  local boxW, boxH = cap.right - cap.left, max(20, cap.top - cap.bottom)
  local seed = cap.seed
  local w = Clamp(boxW * 0.22, 16, 42) * (0.84 + 0.30 * HILL.Rnd(seed, isRight and 52 or 51))
  local h = Clamp(min(boxH * 0.72, w * (0.86 + 0.26 * HILL.Rnd(seed, isRight and 54 or 53))), 14, 46)
  local pattern = floor(HILL.Rnd(seed, 55) * 16)
  if isRight then pattern = (pattern + 1 + floor(HILL.Rnd(seed, 56) * 15)) % 16 end
  if cap.cover then
    local open = isRight and 1 - cap.runL[CFG.BINS] or cap.runR[1]
    w = min(w, open * boxW)
  end
  return w, h, pattern
end

-- Lays out the frost of a cap without icons when its box or its place changed: a disc on a dome, otherwise two corners. A
-- corner hidden under another action bar row stays bare (zero allocations).
function FR.Place(cap)
  if cap.edgeId == cap.boxId and cap.edgeL == cap.left and cap.edgeR == cap.right
    and cap.edgeB == cap.bottom and cap.edgeT == cap.top then
    return
  end
  cap.edgeId, cap.edgeL, cap.edgeR, cap.edgeB, cap.edgeT = cap.boxId, cap.left, cap.right, cap.bottom, cap.top
  local seed, cover = cap.seed, cap.cover
  cap.strongL, cap.strongR = 0.78 + 0.22 * HILL.Rnd(seed, 61), 0.78 + 0.22 * HILL.Rnd(seed, 62)
  if cap.shape == "dome" and cap.domeDrop > 0 then
    local size, x, y = FR.Disc(cap)
    FR.PlacePair(cap.frostL, cap.glowL, 2, floor(HILL.Rnd(seed, 55) * 8), HILL.Rnd(seed, 57) < 0.5, x, y, size, size)
    cap.cornerL, cap.cornerR = true, false
    return
  end
  cap.cornerL = not (cover and cover[1])
  cap.cornerR = not (cover and cover[CFG.BINS])
  if cap.cornerL then
    local w, h, pattern = FR.Corner(cap, false)
    FR.PlacePair(cap.frostL, cap.glowL, pattern < 8 and 0 or 3, pattern % 8, false, cap.left, cap.top - h, w, h)
  end
  if cap.cornerR then
    local w, h, pattern = FR.Corner(cap, true)
    FR.PlacePair(cap.frostR, cap.glowR, pattern < 8 and 0 or 3, pattern % 8, true, cap.right - w, cap.top - h, w, h)
  end
end

-- Adds the disc or corners of cap to the list out, in the form Weather.BoxEdges returns (diagnostics only).
function FR.Describe(cap, out)
  if cap.shape == "dome" and cap.domeDrop > 0 then
    local size, x, y = FR.Disc(cap)
    out[#out + 1] = { "disc", x, x + size, y, y + size, floor(HILL.Rnd(cap.seed, 55) * 8) }
    return
  end
  local w, h, pattern = FR.Corner(cap, false)
  out[#out + 1] = { "corner", cap.left, cap.left + w, cap.top - h, cap.top, pattern }
  w, h, pattern = FR.Corner(cap, true)
  out[#out + 1] = { "corner", cap.right - w, cap.right, cap.top - h, cap.top, pattern }
end

-- Draws the frost of cap at its current strength, or in cinders mode its soot with a faint pulsing ember glow: one picture
-- per icon on an action bar row, otherwise the disc or corners of FR.Place (zero allocations).
local function RenderCapFrost(cap)
  local alpha = Clamp(cap.frost + cap.gustFrost, 0, 0.85)
  if not (cap.visible and Weather.FrostEffects()) or alpha <= 0.02 or cap.right - cap.left <= 12 then
    HideFrostTextures(cap)
    return
  end
  local isCinder = (S.activeEffect == "cinders")
  local pulse = isCinder and 0.34 + 0.18 * sin(S.simTime * 1.7 + cap.seed) or 0
  local drawA = min(1, alpha * 1.35) * cap.alpha
  if abs(S.gustX) > 20 then drawA = drawA * (0.94 + 0.06 * sin(S.simTime * 2.2 + cap.seed)) end

  local icons = cap.icoN > 0
  for i = cap.icoA, cap.icoA + cap.icoN - 1 do
    FR.frame[i]:SetAlpha(drawA * FR.strength[i])
    if isCinder then FR.glow[i]:SetAlpha(pulse) end
    SetTexShown(FR.glow[i], isCinder)
    SetTexShown(FR.frame[i], true)
  end

  if not icons then
    FR.Place(cap)
    local aL, aR = drawA * cap.strongL, drawA * cap.strongR
    cap.frostL:SetAlpha(aL)
    cap.frostR:SetAlpha(aR)
    cap.glowL:SetAlpha(aL * pulse)
    cap.glowR:SetAlpha(aR * pulse)
  end
  SetTexShown(cap.frostL, not icons and cap.cornerL)
  SetTexShown(cap.frostR, not icons and cap.cornerR)
  SetTexShown(cap.glowL, isCinder and not icons and cap.cornerL)
  SetTexShown(cap.glowR, isCinder and not icons and cap.cornerR)
end

-- Gives one frost texture the sheet and tint of snow or ash.
function FR.SetArt(tex, isCinder)
  if isCinder then
    SetTexArt(tex, TEX_SOOT, 0.16, 0.11, 0.09, "BLEND")
  else
    SetTexArt(tex, TEX_FROST, 0.84, 0.94, 1.00, "BLEND")
  end
end

-- Configures bank and edge art on every cap slot and icon for snow or ash.
local function ConfigureCapArt(isCinder)
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    cap.art = -1
    for s = 1, CFG.RENDER_SEGS do
      if isCinder then
        local grey = 0.34 + 0.07 * HILL.Rnd(c * 37, s)
        SetTexArt(cap.tex[s], TEX_MOUND, grey + 0.03, grey + 0.005, grey - 0.01, "BLEND")
      else
        SetTexArt(cap.tex[s], TEX_MOUND, 1.00, 1.00, 1.00, "BLEND")
      end
    end
    FR.SetArt(cap.frostL, isCinder)
    FR.SetArt(cap.frostR, isCinder)
  end
  for i = 1, CFG.MAX_ICONS do
    FR.SetArt(FR.tex[i], isCinder)
  end
end

-- Returns true when an existing rect already stands for the new one: their tops are within 10 px and the existing rect
-- covers most of the new one, or the new one covers most of an existing rect at least half its width. A long new row
-- that merely contains a small neighbour is kept.
local function IsSameEdge(l, r, t, bl, br, bt)
  if abs(t - bt) > 10 then return false end
  local ov = min(r, br) - max(l, bl)
  local newW, oldW = br - bl, r - l
  if ov <= 0 or newW <= 0 or oldW <= 0 then return false end
  return ov / newW > 0.62 or (ov / oldW > 0.62 and oldW >= newW * 0.5)
end

-- Returns true if rect (bl, br, bt) repeats a registered cap or a rect already in extPool.
-- The tight 10px vertical band keeps stacked action bars (~17-44px apart) from being deduplicated against each other.
local function IsDuplicateRect(bl, br, bt)
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.seen and IsSameEdge(cap.left, cap.right, cap.top, bl, br, bt) then return true end
  end
  for e = 1, S.extCount do
    local ex = extPool[e]
    if IsSameEdge(ex.left, ex.right, ex.top, bl, br, bt) then return true end
  end
  return false
end

-- Records one discovered external rect into extPool when space permits and it is not a duplicate.
-- Returns the populated extPool slot on success, or nil and a skip reason ("cap-full" or "dedup").
local function AddExternalRect(id, bl, br, bb, bt, isChat, frameRef, topPad, unitToken, source, gate, useSel, emBar)
  if S.extCount >= CFG.MAX_EXT_BOXES then return nil, "cap-full" end
  if IsDuplicateRect(bl, br, bt) then return nil, "dedup" end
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
  slot.isRow = false
  slot.probe = nil
  slot.coverN = 0
  slot.btnN, slot.icoN = 0, 0
  return slot, nil
end

-- Returns true when a texture asset value represents a real painted texture or non-transparent color. A secret asset is
-- art the client will not name, so it counts as painted. Portraits rendered by the client have negative file IDs.
local function HasPaintedAsset(v)
  if type(issecretvalue) == "function" then
    local ok, secret = pcall(issecretvalue, v)
    if ok and secret then return true end
  end
  local tv = type(v)
  if tv == "number" then return v ~= 0 end
  if tv == "string" then return v ~= "" and v ~= "Color-00000000" end
  return false
end

-- Returns true when region tex is a visible, non-zero-size painted Texture with effective alpha > MIN_ALPHA.
-- Highlight textures report themselves as shown but are only drawn under the mouse, so they do not count.
local function IsPaintedTexture(tex)
  if not IsVisiblyShown(tex) then return false end
  if type(tex.GetObjectType) == "function" then
    local okT, otype = pcall(tex.GetObjectType, tex)
    if not (okT and SafeStr(otype) == "Texture") then return false end
  end
  if type(tex.GetDrawLayer) == "function" then
    local okD, layer = pcall(tex.GetDrawLayer, tex)
    if okD and SafeStr(layer) == "HIGHLIGHT" then return false end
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

-- Returns true when a quest tracker frame shows painted art or text, itself or up to 5 levels down. A tracker that
-- another interface emptied but left shown returns false, so it cannot take the place of the panel really on screen.
local function HasVisibleQuestContent(frame)
  return HasVisiblePaintedVisual(frame, 0, 5) or HasVisibleTextDeep(frame, 0, 5)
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

  if HasVisiblePaintedVisual(btn, 1) then return true end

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

-- Adds one candidate action button to the BTN scratch buffer if visible, active, and not already collected.
local function CollectActionBarButton(btn, icoName, bKind)
  if not IsFrameObj(btn) or btn == S.scanExclude then return end
  S.scanBtnFound = S.scanBtnFound + 1
  local bl, br, bt, bb = ReadFrameBounds(btn, 0, 0, 0.25)
  if not bl then return end
  if not IsOccupiedActionButton(btn, icoName, bKind) then
    S.rowBtnRejected = S.rowBtnRejected + 1
    return
  end
  local bL, bR, bB, bT, bW, bIdx = BTN.l, BTN.r, BTN.b, BTN.t, BTN.w, BTN.idx
  local n = S.scanBtnVis
  if n >= CFG.MAX_COLLECT_BTNS then return end
  for j = 1, n do
    if abs(bL[j] - bl) <= 4 and abs(bT[j] - bt) <= 4 then return end
  end
  n = n + 1
  bL[n], bR[n], bB[n], bT[n], bW[n], bIdx[n] = bl, br, bb, bt, br - bl, n
  BTN.ref[n] = btn
  S.scanBtnVis = n
end

-- Records one finished run of buttons as an action bar row box. With sys it is a row of that Edit Mode bar; without,
-- a row built from button names and the on-screen walk, which must be at least two buttons and 28 px wide.
-- The buttons themselves (BTN.idx[from] onwards) are kept for the frost on their icons.
-- Returns true, or false and a skip reason.
local function AddButtonRun(sys, boxId, gate, rowNum, l, r, b, t, count, from)
  if sys then
    if r - l < 14 then return false, "small" end
  elseif count < 2 or r - l < 28 then
    return false, "small"
  end
  if rowNum > CFG.MAX_EXT_BOXES then return false, "cap-full" end
  local slot, reason
  if sys then
    slot, reason = AddExternalRect(GetBarSubId(boxId, rowNum), l, r, b, t, false, sys, 0, nil, "editmode", gate, false, true)
  else
    slot, reason = AddExternalRect(BAR_ROW_IDS[rowNum], l, r, b, t, false, nil, 0, nil, "fallback", nil, false, false)
  end
  if not slot then return false, reason end
  slot.isRow = true
  slot.btnN = min(count, CFG.MAX_ROW_ICONS)
  for i = 1, slot.btnN do
    slot.btn[i] = BTN.ref[BTN.idx[from + i - 1]]
  end
  slot.probe = slot.btn[1]
  return true
end

-- Groups the buttons in BTN into rows of equal top edge and then into runs of neighbouring buttons, and records each run
-- (zero allocations). Returns how many were added and the last skip reason.
local function AddButtonRows(sys, boxId, gate)
  local n = S.scanBtnVis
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

  local rowNum, added, reason = 0, 0, nil
  local pos = 1
  while pos <= n do
    local head = bIdx[pos]
    local bandT = bT[head]
    local band = min(10, (bandT - bB[head]) * 0.5)
    local bandEnd = pos
    while bandEnd < n and abs(bT[bIdx[bandEnd + 1]] - bandT) <= band do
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

    local first, from = bIdx[pos], pos
    local runL, runR, runB, runT = bL[first], bR[first], bB[first], bT[first]
    local runW, runCount = bW[first], 1
    for i = pos + 1, bandEnd + 1 do
      local k = i <= bandEnd and bIdx[i] or nil
      if k and bL[k] - runR <= max(18, runW / runCount * 0.75) then
        runR, runB, runT = max(runR, bR[k]), min(runB, bB[k]), max(runT, bT[k])
        runW, runCount = runW + bW[k], runCount + 1
      else
        local ok, why = AddButtonRun(sys, boxId, gate, rowNum + 1, runL, runR, runB, runT, runCount, from)
        if ok then
          rowNum, added = rowNum + 1, added + 1
        else
          reason = why
        end
        if k then
          first, from = k, i
          runL, runR, runB, runT = bL[k], bR[k], bB[k], bT[k]
          runW, runCount = bW[k], 1
        end
      end
    end
    pos = bandEnd + 1
  end
  return added, reason
end

-- Drops collected buttons whose top edge already belongs to a discovered box. Without this the micro menu, the main bar
-- and the bag bar join into one long row that then looks like a repeat of the micro menu and is thrown away whole.
local function DropCoveredButtons()
  local bL, bR, bB, bT, bW = BTN.l, BTN.r, BTN.b, BTN.t, BTN.w
  local n = 0
  for i = 1, S.scanBtnVis do
    local mid = (bL[i] + bR[i]) * 0.5
    local covered = false
    for e = 1, S.extCount do
      local ex = extPool[e]
      if mid >= ex.left and mid <= ex.right and abs(ex.top - bT[i]) <= 10 then
        covered = true
        break
      end
    end
    if not covered then
      n = n + 1
      bL[n], bR[n], bB[n], bT[n], bW[n] = bL[i], bR[i], bB[i], bT[i], bW[i]
      BTN.ref[n] = BTN.ref[i]
      BTN.idx[n] = n
    end
  end
  S.scanBtnVis = n
end

-- Builds action/bag/micro bar rows that Edit Mode did not provide, from known button names and from every button the
-- on-screen walk recognised by its secure action, whatever it is called (zero allocations).
local function DiscoverActionBars()
  S.scanBtnFound = 0
  S.scanBtnVis = 0
  S.scanExclude = nil
  for i = 1, #ACTION_BTN_SPECS do
    local spec = ACTION_BTN_SPECS[i]
    CollectActionBarButton(_G[spec.name], spec.iconName, spec.kind)
  end
  local list = SC.done
  for i = 1, list.btnN do
    CollectActionBarButton(list.btn[i], nil, "action")
  end
  DropCoveredButtons()
  AddButtonRows(nil, nil, nil)
end

-- Marks which bins of each action bar row lie directly under another row, so only the exposed top edge collects.
-- For exposed bins it also stores the limits of the exposed stretch as fractions of the row, and for the whole row a
-- number that changes with them (zero allocations).
local function MarkCoveredRows()
  local binsN = CFG.BINS
  for e = 1, S.extCount do
    local ex = extPool[e]
    ex.coverN, ex.coverSig = 0, 0
    if ex.isRow then
      local span = ex.right - ex.left
      local reach = max(6, (ex.top - ex.bottom) * 0.35)
      for k = 1, binsN do
        local x = ex.left + (k - 0.5) / binsN * span
        local covered, lo, hi = false, ex.left, ex.right
        for o = 1, S.extCount do
          local other = extPool[o]
          if o ~= e and other.isRow and other.top > ex.top + 5
            and other.bottom >= ex.top - 6 and other.bottom <= ex.top + reach then
            if x >= other.left and x <= other.right then
              covered = true
            elseif other.right < x then
              lo = max(lo, other.right)
            else
              hi = min(hi, other.left)
            end
          end
        end
        ex.cover[k] = covered
        ex.runL[k] = (lo - ex.left) / span
        ex.runR[k] = (hi - ex.left) / span
        if covered then ex.coverN = ex.coverN + 1 end
        ex.coverSig = ex.coverSig + k * (covered and 7 or ex.runL[k] + 3 * ex.runR[k])
      end
    end
  end
end

-- Looks through the regions of FR.scanButton for its icon: the smallest painted picture under the overlay layers that still
-- fills most of the button. Borders and glows are as large as the button or larger.
function FR.ScanRegions(...)
  local bw, bh = FR.scanR - FR.scanL, FR.scanT - FR.scanB
  for i = 1, select("#", ...) do
    local reg = select(i, ...)
    if IsFrameObj(reg) and type(reg.GetTexture) == "function" and type(reg.GetDrawLayer) == "function" and IsPaintedTexture(reg) then
      local ok, layer = pcall(reg.GetDrawLayer, reg)
      layer = ok and SafeStr(layer) or nil
      local l, r, b, t = ReadRectRaw(reg)
      if l and (layer == "BACKGROUND" or layer == "BORDER" or layer == "ARTWORK")
        and r - l >= bw * 0.6 and t - b >= bh * 0.6 and (r - l) * (t - b) < FR.scanArea then
        FR.scanBest, FR.scanArea = reg, (r - l) * (t - b)
      end
    end
  end
end

-- Passes the regions of FR.scanButton to FR.ScanRegions (called through pcall).
function FR.PollRegions() FR.ScanRegions(FR.scanButton:GetRegions()) end

-- Returns reg and its rect when it lies on a button with the given rect and fills at least half of it, or nil.
function FR.ReadIcon(reg, bl, br, bb, bt)
  if not IsFrameObj(reg) then return nil end
  local l, r, b, t = ReadRectRaw(reg)
  if not l or l < bl - 3 or r > br + 3 or b < bb - 3 or t > bt + 3 then return nil end
  if r - l < (br - bl) * 0.5 or t - b < (bt - bb) * 0.5 then return nil end
  return reg, l, r, b, t
end

-- Finds the icon region of a button by its usual keys and global name, then by its looks. A found region is remembered.
-- Returns the region and its rect, or nil.
function FR.FindIcon(btn, bl, br, bb, bt)
  local reg, l, r, b, t = FR.ReadIcon(FR.iconOf[btn], bl, br, bb, bt)
  if reg then return reg, l, r, b, t end
  reg, l, r, b, t = FR.ReadIcon(btn.icon, bl, br, bb, bt)
  if not reg then reg, l, r, b, t = FR.ReadIcon(btn.Icon, bl, br, bb, bt) end
  if not reg and type(btn.GetName) == "function" then
    local ok, name = pcall(btn.GetName, btn)
    name = ok and SafeStr(name) or nil
    if name then reg, l, r, b, t = FR.ReadIcon(_G[name .. "Icon"], bl, br, bb, bt) end
  end
  if not reg and type(btn.GetRegions) == "function" then
    FR.scanButton, FR.scanBest, FR.scanArea = btn, nil, (br - bl + 3) * (bt - bb + 3)
    FR.scanL, FR.scanR, FR.scanB, FR.scanT = bl, br, bb, bt
    pcall(FR.PollRegions)
    reg, l, r, b, t = FR.ReadIcon(FR.scanBest, bl, br, bb, bt)
    FR.scanButton, FR.scanBest = nil, nil
  end
  if reg then FR.iconOf[btn] = reg end
  return reg, l, r, b, t
end

-- Lays one frost picture over the icon of the j-th button of row ex: inside the icon's edge by a hair, or by the width of a
-- border when the icon fills its whole button, because then the border is drawn over the icon's rim. The heavy corners of
-- the art are on the left, away from the key binding and the count. Returns false when the button has no usable rect.
function FR.AddIcon(btn, ex, j)
  local bl, br, bb, bt = ReadRectRaw(btn)
  if not bl or br - bl < 12 or bt - bb < 12 then return false end
  local size = min(br - bl, bt - bb)
  local reg, l, r, b, t = FR.FindIcon(btn, bl, br, bb, bt)
  local inset = 0.8
  if not reg then
    l, r, b, t, inset = bl, br, bb, bt, size * 0.10
  elseif (br - bl) - (r - l) < 3 and (bt - bb) - (t - b) < 3 then
    inset = max(1.5, size * 0.07)
  end
  l, r, b, t = l + inset, r - inset, b + inset, t - inset

  local i = FR.n + 1
  local f, seed = FR.frame[i], HILL.Hash(ex.id)
  FR.n = i
  FR.SetLayer(f, reg)
  local col = (seed + j * 3) % 8 -- never the same as the button beside it
  if FR.left[i] ~= l or FR.right[i] ~= r or FR.bottom[i] ~= b or FR.top[i] ~= t or FR.col[i] ~= col then
    FR.left[i], FR.right[i], FR.bottom[i], FR.top[i], FR.col[i] = l, r, b, t, col
    f:ClearAllPoints()
    f:SetSize(r - l, t - b)
    f:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", l, b)
    FR.SetCell(FR.tex[i], 1, col, false)
    FR.SetCell(FR.glow[i], 1, (col + 3) % 8, false)
  end
  local bin = Clamp(floor(((l + r) * 0.5 - ex.left) / (ex.right - ex.left) * CFG.BINS) + 1, 1, CFG.BINS)
  FR.strength[i] = (0.70 + 0.30 * HILL.Rnd(seed, j + 70)) * (ex.coverN > 0 and ex.cover[bin] and 0.60 or 1)
  return true
end

-- Gives every discovered action bar row its share of the icon pool.
function FR.CollectIcons()
  FR.n = 0
  if not S.built then return end
  for e = 1, S.extCount do
    local ex = extPool[e]
    ex.icoA, ex.icoN = FR.n + 1, 0
    for j = 1, ex.btnN do
      if FR.n >= CFG.MAX_ICONS then break end
      if FR.AddIcon(ex.btn[j], ex, j) then ex.icoN = ex.icoN + 1 end
    end
  end
end

-- After a scan hides icon frost that no visible row owns any more, and follows portraits whose frame level changed.
function FR.Sweep()
  for i = 1, CFG.MAX_ICONS do FR.used[i] = false end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    for i = cap.icoA, cap.icoA + cap.icoN - 1 do FR.used[i] = true end
    if cap.owner then FR.SetLayer(cap.host, cap.owner) end
  end
  for i = 1, CFG.MAX_ICONS do
    if not FR.used[i] then SetTexShown(FR.frame[i], false) end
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

-- Validates a candidate portrait region/frame against unit frame bounds and circular portrait proportions.
local function ReadPortraitRect(obj, uL, uR, uB, uT, strictScan)
  if not IsFrameObj(obj) or obj == S.scanExclude or not IsVisiblyShown(obj) then return nil end
  local pl, pr, pb, pt = ReadRectRaw(obj)
  if not pl then return nil end
  local pw, ph = pr - pl, pt - pb
  -- Limits follow the unit frame's own height, so a pixel-perfect UI scale does not rule a portrait out.
  local minD = strictScan and 30 or 24
  local maxD = max(96, (uT - uB) * 1.7)
  if pw < minD or pw > maxD or ph < minD or ph > maxD then return nil end
  local aspect = pw / ph
  if strictScan then
    if aspect < 0.78 or aspect > 1.28 then return nil end
  else
    if aspect < 0.72 or aspect > 1.38 then return nil end
  end
  local uW = uR - uL
  if uW > 0 and pw >= uW * (strictScan and 0.60 or 0.65) then return nil end
  -- A portrait may hang beside a frame that is only as wide as its bars.
  local reach = max(28, pw * 1.2)
  if pl < uL - reach or pr > uR + reach or pb < uB - reach or pt > uT + reach then return nil end
  return pl, pr, pb, pt
end

-- Scores a scanned square portrait candidate: larger is better up to the frame's height, then worse, so that neither a
-- level badge nor a glow behind the portrait wins. The usual side of the frame is only a small bonus.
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
    sideBonus = (pMid <= uMid) and 6 or 0
  else
    sideBonus = (pMid >= uMid) and 6 or 0
  end
  local over = max(0, ph - (S.scanUT - S.scanUB) * 1.15)
  local score = min(pw, ph) + sideBonus - aspectPen - over * 1.5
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
  if not S.scanBest and type(frame.GetParent) == "function" then
    -- Portrait and bars can be separate children of one holder frame.
    local okP, holder = pcall(frame.GetParent, frame)
    if okP and IsFrameObj(holder) and holder ~= UIParent and holder ~= WorldFrame then
      S.scanMaxDepth = 2
      ScanPortraitChildren(holder, 0)
    end
  end
  return S.scanBest
end

-- Validates a candidate rectangular health/name bar region against unit bounds and portrait non-overlap.
local function ReadUnitBarRect(obj, uL, uR, uB, uT, pL, pR)
  if not IsFrameObj(obj) or obj == S.scanExclude or not IsVisiblyShown(obj) then return nil end
  local bl, br, bb, bt = ReadRectRaw(obj)
  if not bl then return nil end
  local bw, bh = br - bl, bt - bb
  if bw < 56 or bh < 8 or bh > max(96, uT - uB) or bw <= bh * 1.15 then return nil end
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

-- Returns the collecting edge for a round portrait with the given rect: left, right, top and domeDrop of the upper arc along
-- the outside of its ring.
local function PortraitDome(pL, pR, pB, pT)
  local radius = (pR - pL) * 0.5 * CFG.RING_OUT
  local half, mid = radius * 0.80, (pL + pR) * 0.5
  return mid - half, mid + half, (pB + pT) * 0.5 + radius, radius * 0.40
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

  if pR - pL < 24 then return false end
  local portL, portR, portT, domeDrop = PortraitDome(pL, pR, pB, pT)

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
  local pSlot = AddExternalRect(portId, portL, portR, pB, portT, false, frame, 0, unitToken, source, gate, false, false)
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

-- Scans vararg children of an Edit Mode action bar container for visible active button frames (14..120px).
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
          if bw >= 14 and bw <= 120 and bh >= 14 and bh <= 120 then
            CollectActionBarButton(ch, nil, "action")
          end
        end
      elseif type(ch.GetWidth) == "function" and type(ch.GetHeight) == "function" then
        local okW, bw = pcall(ch.GetWidth, ch)
        local okH, bh = pcall(ch.GetHeight, ch)
        bw = okW and SafeNum(bw) or nil
        bh = okH and SafeNum(bh) or nil
        if bw and bh and bw >= 14 and bw <= 120 and bh >= 14 and bh <= 120 then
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
      CollectActionBarButton(btnArr[i], nil, "action")
    end
  end

  -- 2. Direct visible button children of sys (14..120px wide/tall).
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
      CollectActionBarButton(_G[sp.name], sp.iconName, sp.kind)
    end
  end

  if S.scanBtnVis > 0 then
    local added, reason = AddButtonRows(sys, boxId, gate)
    if added > 0 then return true, nil end
    return false, reason or "small"
  end

  if S.scanBtnFound > 0 then
    return false, "no-buttons"
  end

  local bl, br, bb, bt = ReadEditModeRect(sys, true)
  if bl and (br - bl) >= 28 and (bt - bb) >= 16 then
    local slot, rsn = AddExternalRect(boxId, bl, br, bb, bt, false, sys, 0, nil, "editmode", gate, false, true)
    if slot then
      slot.isRow = true
      return true, nil
    end
    return false, rsn or "dedup"
  end
  return false, "small"
end

-- Returns the unit token ("player", "target", "focus" or "pet") that frame f shows, read from its secure attribute or the
-- unit fields interfaces keep on their frames, or nil.
function SC.ReadUnit(f)
  local token
  if type(f.GetAttribute) == "function" then
    local okA, attr = pcall(f.GetAttribute, f, "unit")
    token = okA and SafeStr(attr) or nil
  end
  token = token or SafeStr(f.unit) or SafeStr(f.fuiUnit)
  return token and unitFound[token] ~= nil and token or nil
end

-- Returns true when button f performs an action bar action: an action slot, or a secure "type" such as spell or macro.
function SC.IsActionButton(f)
  local slot = SafeNum(f.action)
  if slot and slot > 0 then return true end
  if type(f.GetAttribute) ~= "function" then return false end
  local okS, attr = pcall(f.GetAttribute, f, "action")
  attr = okS and SafeNum(attr) or nil
  if attr and attr > 0 then return true end
  local okT, kind = pcall(f.GetAttribute, f, "type")
  kind = okT and SafeStr(kind) or nil
  return kind ~= nil and SC.ACTION_TYPES[kind] == true
end

-- Returns true when f or a parent belongs to Grand Radar, is registered by a Grand addon, or is a window that lists
-- quests without being a tracker.
function SC.IsForeignPanel(f)
  local cur = f
  for _ = 1, 8 do
    if not IsFrameObj(cur) or cur == UIParent or cur == WorldFrame then return false end
    if IsRegisteredGrandFrame(cur) then return true end
    local okN, name = pcall(cur.GetName, cur)
    name = okN and SafeStr(name) or nil
    if name then
      if name:sub(1, 5) == "Grand" or IsSkippedEditModeName(name) then return true end
      for i = 1, #SC.NOT_TRACKER do
        if name:find(SC.NOT_TRACKER[i], 1, true) then return true end
      end
    end
    local okP, parent = pcall(cur.GetParent, cur)
    cur = okP and parent or nil
  end
  return false
end

-- Returns true when a frame name reads like a quest tracker. Only a hint; the panel still has to show text.
function SC.IsTrackerName(name)
  if not name then return false end
  local lo = name:lower()
  return (lo:find("quest", 1, true) or lo:find("objective", 1, true)) ~= nil and lo:find("track", 1, true) ~= nil
    or lo:find("questwatch", 1, true) ~= nil or lo == "watchframe"
end

-- Returns true when one visible texture in the vararg regions spans most of the rect (l, r, b, t): a panel background.
function SC.BackgroundVararg(l, r, b, t, ...)
  local n = min(select("#", ...), 36)
  for i = 1, n do
    local reg = select(i, ...)
    if IsVisiblyShown(reg) and SafeStr(reg:GetObjectType()) == "Texture" then
      local rl, rr, rb, rt = ReadRectRaw(reg)
      if rl and min(rr, r) - max(rl, l) >= (r - l) * 0.7 and min(rt, t) - max(rb, b) >= (t - b) * 0.7 then
        return true
      end
    end
  end
  return false
end

-- Reads the texts in the vararg regions and notes quest headings and counted objectives such as "0/4".
function SC.TextRegionVararg(...)
  for i = 1, min(select("#", ...), 36) do
    SC.textVisits = SC.textVisits + 1
    if SC.textVisits > CFG.SCAN_MAX_TEXTS then return end
    local reg = select(i, ...)
    if IsVisibleTextRegion(reg) then
      local text = SafeStr(reg:GetText())
      SC.textAny = true
      if text:find("%d+%s*/%s*%d+") then SC.textLines = SC.textLines + 1 end
      if text:find("Quests", 1, true) then SC.textWord = true end
      for k = 1, #SC.WORD_KEYS do
        local word = SafeStr(_G[SC.WORD_KEYS[k]])
        if word and text:find(word, 1, true) then SC.textWord = true end
      end
    end
  end
end

-- Continues the quest text search in the vararg child frames.
function SC.TextChildVararg(depth, ...)
  for i = 1, min(select("#", ...), 48) do
    if SC.textVisits > CFG.SCAN_MAX_TEXTS then return end
    local child = select(i, ...)
    if IsVisiblyShown(child) then SC.ReadTexts(child, depth) end
  end
end

-- Non-allocating pcall helpers for the quest text search, using SC.textFrame and SC.textDepth.
function SC.PollTextRegions() SC.TextRegionVararg(SC.textFrame:GetRegions()) end
function SC.PollTextChildren() SC.TextChildVararg(SC.textDepth, SC.textFrame:GetChildren()) end

-- Searches frame and up to 5 levels of visible children for quest text, within CFG.SCAN_MAX_TEXTS visits.
function SC.ReadTexts(frame, depth)
  SC.textVisits = SC.textVisits + 1
  SC.textFrame = frame
  pcall(SC.PollTextRegions)
  if depth < 5 then
    SC.textFrame, SC.textDepth = frame, depth + 1
    pcall(SC.PollTextChildren)
  end
end

-- Scores visible frame f (overlay rect l, r, b, t) as the quest panel, or returns nil when it is none. It needs a
-- background or a tracker name, and quest text inside it or beside it in the same holder.
function SC.ScorePanel(f, l, r, b, t)
  local w, h = r - l, t - b
  if w < 90 or w > S.screenW * 0.4 or h < 40 or h > S.screenH * 0.95 then return nil end
  local okN, name = pcall(f.GetName, f)
  local hint = SC.IsTrackerName(okN and SafeStr(name) or nil)
  local backed = SC.BackgroundVararg(l, r, b, t, f:GetRegions())
  if not (hint or backed) or SC.IsForeignPanel(f) then return nil end
  SC.textWord, SC.textLines, SC.textAny, SC.textVisits = false, 0, false, 0
  SC.ReadTexts(f, 0)
  if not SC.textAny then
    -- A background is often its own child, next to the one that holds the text.
    local okP, holder = pcall(f.GetParent, f)
    if okP and IsFrameObj(holder) and holder ~= UIParent and holder ~= WorldFrame then
      local hl, hr, _, ht = ReadRectRaw(holder)
      if hl and abs(hl - l) <= 24 and abs(hr - r) <= 24 and abs(ht - t) <= 40 then SC.ReadTexts(holder, 0) end
    end
  end
  if not (SC.textWord or SC.textLines >= 2 or (hint and SC.textAny)) then return nil end
  return min(SC.textLines, 10) * 3 + (SC.textWord and 25 or 0) + (hint and 60 or 0) + (backed and 30 or 0)
    + h / S.screenH * 20 - w / S.screenW * 40
end

-- Sorts one frame of the walk into the unit frame, action button or quest panel list when it is visible (read-only).
function SC.Inspect(f)
  if f == S.overlay or (type(f.IsForbidden) == "function" and f:IsForbidden()) then return end
  if not SafeTrue(f:IsVisible()) then return end
  local l, r, b, t = ReadRectRaw(f)
  if not l or r < 0 or l > S.screenW or t < 10 or t > S.screenH + 4 then return end
  local w, h = r - l, t - b
  if w < 14 or h < 14 then return end
  local list = SC.cur
  local kind = SafeStr(f:GetObjectType())

  if (kind == "Button" or kind == "CheckButton") and w <= 120 and h <= 120 and w < h * 1.3 and h < w * 1.3 then
    if list.btnN < CFG.SCAN_MAX_BTNS and SC.IsActionButton(f) and IsVisiblyShown(f) then
      list.btnN = list.btnN + 1
      list.btn[list.btnN] = f
    end
    return
  end

  if kind ~= "StatusBar" and w >= 56 and w <= S.screenW * 0.35 and h <= S.screenH * 0.25 then
    local token = SC.ReadUnit(f)
    if token then
      local okN, name = pcall(f.GetName, f)
      name = okN and SafeStr(name) or nil
      if list.unitN[token] < CFG.SCAN_MAX_UNITS and IsVisiblyShown(f) and not IsSkippedEditModeName(name)
        and not (name and (name:find("Party", 1, true) or name:find("Raid", 1, true) or name:find("Cast", 1, true))) then
        list.unitN[token] = list.unitN[token] + 1
        list.unit[token][list.unitN[token]] = f
      end
      return
    end
  end

  if list.panelN < CFG.SCAN_MAX_PANELS and SC.PANEL_TYPES[kind] and IsVisiblyShown(f) then
    local score = SC.ScorePanel(f, l, r, b, t)
    if score then
      list.panelN = list.panelN + 1
      list.panel[list.panelN] = f
      list.score[list.panelN] = score
    end
  end
end

-- Walks up to CFG.SCAN_BUDGET frames of the client's frame list and, at its end, publishes the finished lists and waits
-- for the next discovery (zero allocations). Without EnumerateFrames only known names are used.
function SC.Step()
  if SC.waiting or type(EnumerateFrames) ~= "function" then return end
  for _ = 1, CFG.SCAN_BUDGET do
    local ok, f = pcall(EnumerateFrames, SC.cursor)
    if not ok or not IsFrameObj(f) then
      SC.cur, SC.done = SC.done, SC.cur
      local list = SC.cur
      list.btnN, list.panelN = 0, 0
      for i = 1, #SC.UNITS do list.unitN[SC.UNITS[i]] = 0 end
      SC.cursor = nil
      SC.waiting = true
      SC.cycles = SC.cycles + 1
      SC.lastVisited, SC.visited = SC.visited, 0
      if SC.cycles == 1 then S.discoverTimer = CFG.DISCOVER_INTERVAL end
      return
    end
    SC.cursor = f
    SC.visited = SC.visited + 1
    pcall(SC.Inspect, f)
  end
end

-- Adds the frame that the walk found for a unit, largest first. With split it must yield a portrait and a bar; without,
-- its whole rect is used. Returns true when a box was added.
function SC.AddUnit(token, split)
  local list, n = SC.done.unit[token], SC.done.unitN[token]
  local limit = 1e18
  for _ = 1, n do
    local best, bestArea
    for i = 1, n do
      local l, r, b, t = ReadRectRaw(list[i])
      local area = l and (r - l) * (t - b) or nil
      if area and area < limit and (not best or area > bestArea) then best, bestArea = list[i], area end
    end
    if not best then return false end
    limit = bestArea
    if HasVisiblePaintedVisual(best, 0, 5) then
      local id = SC.UNIT_IDS[token]
      if split then
        if DiscoverUnitFrameParts(best, id, token, "screen", nil) then return true end
      else
        local bl, br, bt, bb = ReadFrameBounds(best, 2, 0, 0.72)
        if bl and AddExternalRect(id, bl, br, bb, bt, false, best, 0, token, "screen", nil, false, false) then return true end
      end
    end
  end
  return false
end

-- Adds the best quest panel that the walk found. Returns true when a box was added.
function SC.AddQuestPanel()
  local list = SC.done
  local limit = 1e18
  for _ = 1, list.panelN do
    local best
    for i = 1, list.panelN do
      if list.score[i] < limit and (not best or list.score[i] > list.score[best]) then best = i end
    end
    if not best then return false end
    limit = list.score[best]
    local bl, br, bt, bb = ReadFrameBounds(list.panel[best], 2, 0, 0.45)
    if bl and AddExternalRect("ext.quest", bl, br, bb, bt, false, list.panel[best], 0, nil, "screen", nil, false, false) then
      return true
    end
  end
  return false
end

-- Adds the known frame names of a unit. With split a name must yield a portrait and a bar; without, its whole rect is used.
-- Returns true when a box was added.
function SC.AddNamedUnit(token, split)
  for i = 1, #EXT_UNIT_SPECS do
    local sp = EXT_UNIT_SPECS[i]
    if sp.unit == token then
      if split then
        local f = _G[sp.name]
        if IsFrameObj(f) and HasVisiblePaintedVisual(f, 0, 5)
          and DiscoverUnitFrameParts(f, sp.name, token, "fallback", nil) then return true end
      elseif TryExternalGlobal(sp.name, nil, false, token, 5) then
        return true
      end
    end
  end
  return false
end

-- Adds the whole rect of a visible Edit Mode unit frame that has no separate portrait and bar.
function SC.AddLateUnit(token)
  local sys = EM.LATE[token]
  if not sys then return false end
  local bl, br, bb, bt, usedSel = ReadEditModeRect(sys, true)
  return bl ~= nil and AddExternalRect(EM.LATE_ID[token], bl, br, bb, bt, false, sys, 0, token, "editmode", nil, usedSel, false) ~= nil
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
            local shows = HasVisibleQuestContent(sys)
            local bl, br, bb, bt, usedSel, headerObj
            if shows then bl, br, bb, bt, usedSel, headerObj = ResolveQuestTrackerBounds(sys, true) end
            if not bl then
              RecordEMSkip(name, i, shows and "small" or "no-visual")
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
          elseif kind == "unit" and not HasVisiblePaintedVisual(sys, 0, 5) then
            -- An emptied original that is still shown must not stand in for the frame that replaced it.
            RecordEMSkip(name, i, "no-visual")
          elseif kind == "unit" and (spec.unit == "player" or spec.unit == "target" or spec.unit == "focus") then
            if DiscoverUnitFrameParts(sys, boxId, spec.unit, "editmode", spec.gate) then
              unitFound[spec.unit] = true
            elseif not EM.LATE[spec.unit] then
              EM.LATE[spec.unit], EM.LATE_ID[spec.unit] = sys, boxId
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
  S.rowBtnRejected = 0
  EM.skipCount = 0
  SC.waiting = false
  if not Weather.IncludeGameUI() or IsEditModeOpen() then return end

  EM.FOUND.chat, EM.FOUND.minimap, EM.FOUND.quest = false, false, false
  for i = 1, #SC.UNITS do
    unitFound[SC.UNITS[i]] = false
    EM.LATE[SC.UNITS[i]] = false
  end

  -- 1. Real HUD Edit Mode bounding boxes (EditModeManagerFrame.registeredSystemFrames, 100% read-only).
  DiscoverEditModeBoxes()

  -- 2. Fallback outer Chat window when Edit Mode did not already provide one.
  if not EM.FOUND.chat then
    DiscoverChatBox()
  end

  -- 3. Fallback action/stance/pet/bag/micro bar rows (deduplicated against Edit Mode bars).
  DiscoverActionBars()
  MarkCoveredRows()
  FR.CollectIcons()

  -- 4. Fallback quest tracker, minimap, unit frames, damage meters, plus Bags and Popup windows. Names come first only
  --    because they are cheap; whatever they miss is taken from the on-screen walk.
  if not EM.FOUND.quest then
    local found = false
    for i = 1, #EXT_QUEST_NAMES do
      if TryExternalQuest(EXT_QUEST_NAMES[i]) then found = true break end
    end
    if not found then SC.AddQuestPanel() end
  end
  if not EM.FOUND.minimap then
    for i = 1, #EXT_MINIMAP_NAMES do
      if TryExternalGlobal(EXT_MINIMAP_NAMES[i], "ext.minimap", false, nil, 3) then break end
    end
  end
  for i = 1, #SC.UNITS do
    local token = SC.UNITS[i]
    if not unitFound[token] and SafeUnitExists(token) then
      unitFound[token] = SC.AddNamedUnit(token, true) or SC.AddUnit(token, true)
        or SC.AddLateUnit(token) or SC.AddNamedUnit(token, false) or SC.AddUnit(token, false)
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

-- Assigns or updates one active cap slot in capPool. ext is the discovered box behind it: its covered bins (an action bar
-- row under another row) are emptied and stay closed, its icons or portrait take the frost. Snow and frost take the
-- effective alpha of frame, or of the discovered frame and part (zero allocations).
local function UpsertCap(boxId, bl, br, bb, bt, isChat, shape, domeDrop, source, ext, frame)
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
    if slot.boxId ~= boxId then
      slot.boxId = boxId
      slot.seed = HILL.Hash(boxId)
      slot.owner = ext and ext.partKind == "unit_portrait" and ext.partFrame or nil
      FR.SetLayer(slot.host, slot.owner)
    end
    local seen = frame or ext and (ext.frame or ext.probe)
    local alpha = seen and EffectiveAlpha(seen) or 1
    if ext and ext.partFrame then alpha = min(alpha, EffectiveAlpha(ext.partFrame)) end
    slot.alpha = Clamp(alpha, 0, 1)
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
    if ext and ext.coverN > 0 then
      slot.cover, slot.runL, slot.runR = ext.cover, ext.runL, ext.runR
      slot.openBins = CFG.BINS - ext.coverN
      slot.coverSig = ext.coverSig
      for k = 1, CFG.BINS do
        if ext.cover[k] then slot.bins[k] = 0 end
      end
    else
      slot.cover, slot.runL, slot.runR = nil, nil, nil
      slot.openBins = CFG.BINS
    end
    if ext and ext.icoN > 0 then
      slot.icoA, slot.icoN = ext.icoA, ext.icoN
    else
      slot.icoA, slot.icoN = 1, 0
    end
    HILL.Check(slot)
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
        UpsertCap(box.id, bl, br, bb, bt, false, shape, domeDrop, "registered", nil, box.frame)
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
                    local bl, br, bt, drop = PortraitDome(pl, pr, pb, pt)
                    ex.left, ex.right, ex.bottom, ex.top, ex.domeDrop = bl, br, pb, bt, drop
                    UpsertCap(ex.id, bl, br, pb, bt, false, "dome", drop, ex.source, ex)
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
                      UpsertCap(ex.id, bl, br, bb, bt, false, "flat", 0, ex.source, ex)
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
                    UpsertCap(ex.id, bl, br, bb, bt, false, "flat", 0, ex.source, ex)
                  end
                end
              elseif ex.emActionBar then
                if IsVisiblyShown(ex.frame) then
                  UpsertCap(ex.id, ex.left, ex.right, ex.bottom, ex.top, false, "flat", 0, ex.source, ex)
                end
              elseif ex.useSelection then
                if IsVisiblyShown(ex.frame) then
                  local bl, br, bb, bt = ReadEditModeRect(ex.frame, true)
                  if bl then
                    ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                    UpsertCap(ex.id, bl, br, bb, bt, ex.isChat, "flat", 0, ex.source, ex)
                  end
                end
              else
                local bl, br, bt, bb = ReadFrameBounds(ex.frame, 2, ex.topPad, 0.72)
                if bl then
                  ex.left, ex.right, ex.bottom, ex.top = bl, br, bb, bt
                  UpsertCap(ex.id, bl, br, bb, bt, ex.isChat, "flat", 0, ex.source, ex)
                end
              end
            end
          else
            UpsertCap(ex.id, ex.left, ex.right, ex.bottom, ex.top, ex.isChat, ex.shape or "flat", ex.domeDrop or 0, ex.source, ex)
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
  if runDiscovery then FR.Sweep() end
end

-- Shake impulse listener: dislodges accumulated snow or ash off the named box with guaranteed breakup puffs.
local function OnShake(id, strength)
  if S.activeEffect == "none" or not S.built then return end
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
  if target.total <= 0.1 and (target.frost + target.gustFrost) <= 0.05 then return end
  target.lastShakeAt = S.simTime

  local s = Clamp(SafeNum(strength) or 1.0, 0.15, 2.0)
  local dropFrac = Clamp(0.42 * s, 0.25, 0.72)
  local chunks = Clamp(floor(6 + s * 5 + 0.5), 6, 14)

  if target.total > 0.1 then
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

  -- Shaking a box also knocks back frost or soot and disturbs what is left of the bank (promoting drips).
  target.frost = target.frost * 0.45
  if target.frost < 0.03 then target.frost = 0 end
  target.gustFrost = target.gustFrost * 0.35
  if target.gustFrost < 0.03 then target.gustFrost = 0 end
  target.gustFrostTarget = 0
  target.disturbTimer = 4.5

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
      if random() < 0.14 then S.gustDir = -S.gustDir end -- the wind mostly keeps its side, so dunes get somewhere
      S.gustPeak = 68.0 + random() * 54.0
      S.gustSeq = S.gustSeq + 1
    end
  end
  S.windX = ambient + S.gustX
  return S.windX, S.gustX
end

-- Advances the beads: each grows in within 0.15 s, sits untouched, and fades over 2.5 s. In combat one in the central area
-- goes at once.
function GL.StepBeads(dt, combat)
  local ov = S.overlay
  for d = 1, GL.builtBeads do
    if D.active[d] then
      local age, sit, x, y = D.age[d] + dt, D.sit[d], D.x[d], D.y[d]
      D.age[d] = age
      local tex = D.tex[d]
      if age >= sit + 2.5 or (combat and GL.InCentre(x, y)) then
        D.active[d] = false
        SetTexShown(tex, false)
      elseif age > sit or not D.still[d] then
        D.still[d] = age >= 0.15
        local grow = min(1, age / 0.15)
        local size = D.size[d] * (0.7 + 0.3 * grow) * (64 / 52)
        tex:SetSize(size, size)
        tex:SetAlpha(D.alpha[d] * grow * Clamp((sit + 2.5 - age) / 2.5, 0, 1))
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", x - size * 0.5, y - size * 0.5)
      end
    end
  end
end

-- Lets the sliding drop d take up the beads it runs over, growing a little with each.
function GL.Absorb(d)
  local x, y, reach = L.x[d], L.y[d], L.size[d] * 0.5
  for i = 1, GL.builtBeads do
    if D.active[i] and abs(D.x[i] - x) < reach + D.size[i] * 0.25 and abs(D.y[i] - y) < reach then
      D.active[i] = false
      SetTexShown(D.tex[i], false)
      L.size[d] = min(48, L.size[d] + D.size[i] * 0.08)
    end
  end
end

-- Advances the heavy drops: each sticks, slides in short uneven bursts, leaves a broken trail of beads that is uncovered
-- from the top as it goes, and fades with its trail after its last burst. It stretches by a tenth at most.
function GL.StepSliders(dt)
  local ov = S.overlay
  for d = 1, GL.builtSliders do
    if L.active[d] then
      local tex, trail = L.tex[d], L.trail[d]
      local age = L.age[d] + dt
      L.age[d] = age
      if L.ending[d] > 0 or L.startY[d] - L.y[d] >= L.dist[d] or L.y[d] < -30 then
        L.ending[d] = L.ending[d] + dt
        L.vy[d] = 0
      elseif L.hold[d] > 0 then
        L.hold[d] = L.hold[d] - dt
      else
        L.vy[d] = L.vy[d] + (L.goal[d] - L.vy[d]) * min(1, dt * 8)
        L.y[d] = L.y[d] - L.vy[d] * dt
        L.x[d] = L.x[d] + L.drift[d] * dt
        L.push[d] = L.push[d] - dt
        GL.Absorb(d)
        if L.push[d] <= 0 then
          L.hold[d] = 0.15 + random() * random() * 2.2
          L.push[d] = 0.12 + random() * 0.50
          L.goal[d] = 35 + random() * 120
          L.drift[d] = (random() - 0.5) * 9
          L.vy[d] = 0
        end
      end
      if L.ending[d] >= 2.8 then
        L.active[d] = false
        SetTexShown(tex, false)
        SetTexShown(trail, false)
      else
        local alpha = L.alpha[d] * min(1, age / 0.2) * Clamp((2.8 - L.ending[d]) / 2.0, 0, 1)
        local size = L.size[d] * (128 / 112)
        local stretch = min(0.07, L.vy[d] / 1800)
        local w, h = size * (1 - stretch * 0.5), size * (1 + stretch)
        tex:SetSize(w, h)
        tex:SetAlpha(alpha)
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", L.x[d] - w * 0.5, L.y[d] - h * 0.5)
        local wide = min(L.size[d], 40)
        local shown = min(wide * 4, L.startY[d] - L.y[d])
        if shown > 2 then
          SetTexQuad(trail, L.col[d] / 4, (L.col[d] + 1) / 4, 0, shown / (wide * 4))
          trail:SetSize(wide, shown)
          trail:SetAlpha(alpha * 0.85)
          trail:SetPoint("TOPLEFT", ov, "BOTTOMLEFT", L.startX[d] - wide * 0.5, L.startY[d])
          SetTexShown(trail, true)
        end
      end
    end
  end
end

-- Advances everything on the screen glass by dt seconds (zero allocations).
function GL.Step(dt)
  GL.StepBeads(dt, InCombat())
  GL.StepSliders(dt)
end

-- Now and then hangs a drop under a piled box, one that was just shaken first.
local function SpawnUIDrips(dt, inten)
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
end

-- Advances the drops under boxes: a 0.4-0.7s swell under the edge, then a 35-110px fall. Snow sheds melt water and rain runs
-- off; ash sheds small glowing flecks that fall slower, sway and flicker.
local function StepUIDrips(dt)
  local ov = S.overlay
  local isCinder = (S.activeEffect == "cinders")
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
            local baseY = U.under[u] and cap.bottom or CapBaseY(cap, pos * 2 - 1) - 1.5
            uY[u] = baseY
            uStartY[u] = baseY
          end
        end
        local f = age / hangT
        local ease = f * (2 - f)
        local w = baseW * (0.50 + 0.50 * ease)
        local h = isCinder and w or w * (1 + 0.08 * ease)
        tex:SetSize(w, h)
        tex:SetAlpha(uAlpha[u] * (0.35 + 0.65 * ease))
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", uX[u] - w * 0.5, uY[u] - h)
      else
        -- Detach and accelerate downward with gravity (35-110px) before fading smoothly away
        local vy = isCinder and min(46.0, uVY[u] + 70.0 * dt) or min(170.0, uVY[u] + 240.0 * dt)
        uVY[u] = vy
        local ny = uY[u] - vy * dt
        uY[u] = ny
        local fallen = uStartY[u] - ny
        if fallen >= uFallDist[u] or ny < -20 then
          uActive[u] = false
          SetTexShown(tex, false)
        else
          local w = baseW * 0.96
          local h = baseW * 1.06
          local rem = 1.0 - (fallen / uFallDist[u])
          local a = rem < 0.35 and (uAlpha[u] * Clamp(rem / 0.35, 0, 1)) or uAlpha[u]
          if isCinder then
            h = w
            a = a * (0.72 + 0.28 * sin(age * 9.0 + u))
            uX[u] = uX[u] + sin(age * 2.4 + u * 1.9) * 9.0 * dt
          end
          tex:SetSize(w, h)
          tex:SetAlpha(a)
          tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", uX[u] - w * 0.5, ny - h * 0.5)
        end
      end
    end
  end
end

-- Updates the corner frost of every visible box, or its soot in cinders mode. The level follows the bank: it grows while
-- snow or ash is piled up, stays as long as the bank does, and fades only as the bank goes. Cold zones add a base level
-- without a bank, and wind gusts (snow only) add short flares on top (zero allocations).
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

      local target = 0
      if cap.openBins > 0 then
        target = 0.62 * Clamp(max(cap.total / (cap.limTotal * 0.45), cap.maxBin / (cap.limMax * 0.6)), 0, 1)
        if coldZone then target = max(target, 0.45 + 0.30 * (0.5 + 0.5 * sin(cap.seed * 1.9))) end
      end
      if cap.frost < target then
        local creepRate = (0.045 + (cap.maxBin > 1.0 and 0.025 or 0)) * (0.7 + 0.3 * inten)
        cap.frost = min(target, cap.frost + creepRate * dt)
      elseif cap.frost > target then
        cap.frost = max(target, cap.frost - 0.06 * dt)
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

-- Tests whether particle i, moving from height oldY to (nx, ny), lands on a box. A hit adds to exactly the bin it struck with
-- probability catchProb, up to the limit of that bin; a miss slips past that box, which last[i] remembers. Returns true when
-- it landed (zero allocations).
local function LandOnCap(last, i, nx, oldY, ny, catchProb, add)
  local binsN = CFG.BINS
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and last[i] ~= c and nx >= cap.left and nx <= cap.right then
      local u = (nx - cap.left) / (cap.right - cap.left)
      local bin = Clamp(floor(u * binsN) + 1, 1, binsN)
      if not (cap.cover and cap.cover[bin]) then
        local bins = cap.bins
        local baseY = CapBaseY(cap, u * 2 - 1)
        if oldY >= baseY - 4 and ny <= baseY + bins[bin] then
          local limit = cap.lim[bin]
          last[i] = c
          if bins[bin] > limit * 0.78 then catchProb = catchProb * 0.30 end
          if random() < catchProb then
            bins[bin] = min(limit, bins[bin] + add)
            return true
          end
        end
      end
    end
  end
  return false
end

-- Lets the snow or ash on every visible box slump to its angle of repose, drift downwind in strong gusts and shrink by
-- meltRate px/s, then redraws it. A full dune keeps the slope of its own outline (cap.lim), so slumping never levels the hills.
-- Bins covered by another action bar row take nothing (zero allocations).
local function StepDunes(dt, gustX, meltRate)
  local binsN = CFG.BINS
  local melt = meltRate * dt
  local repose = CFG.REPOSE_SLOPE
  local slumpFrac = min(0.32, CFG.SLUMP_RATE * dt)
  local gustDriftDir = gustX > 22 and 1 or (gustX < -22 and -1 or 0)
  local gustDriftAmt = gustDriftDir ~= 0 and (min(0.45, (abs(gustX) - 22) / 90.0) * 0.9 * dt) or 0

  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible then
      if cap.disturbTimer > 0 then
        cap.disturbTimer = max(0, cap.disturbTimer - dt)
      end
      local bins, cover, lim = cap.bins, cap.cover, cap.lim
      for k = 1, binsN do tmpBins[k] = 0 end

      for k = 1, binsN do
        local hk = bins[k]
        if hk > 0 then
          for nb = k - 1, k + 1, 2 do
            if nb >= 1 and nb <= binsN and not (cover and cover[nb]) then
              local diff = hk - bins[nb]
              local steep = repose + max(0, lim[k] - lim[nb]) * min(1, hk / max(0.1, lim[k]))
              if diff > steep then
                local flow = (diff - steep) * slumpFrac
                tmpBins[k] = tmpBins[k] - flow
                tmpBins[nb] = tmpBins[nb] + flow
              end
              if nb - k == gustDriftDir and hk > 3.2 and diff > 0 then
                local drift = min(diff * 0.25, gustDriftAmt)
                tmpBins[k] = tmpBins[k] - drift
                tmpBins[nb] = tmpBins[nb] + drift
              end
            end
          end
        end
      end

      for k = 1, binsN do
        local h = bins[k] + tmpBins[k]
        bins[k] = h > 0 and Clamp(h - melt, 0, lim[k]) or 0
      end
      RenderCap(cap)
    end
  end
end

-- Shows one particle of blown snow or ash at (x, y): a flat veil of powder, a small grain, or with ash now and then a faint
-- ember. Does nothing when the pool is used up. source is the cap it came from, alpha that element's alpha.
function BL.Emit(x, y, dir, strength, source, alpha)
  local i
  for n = 1, CFG.MAX_GRAINS do
    if not BL.active[n] then i = n break end
  end
  if not i then return end
  local isCinder = S.activeEffect == "cinders"
  local veil = random() < 0.42
  local ember = isCinder and not veil and random() < 0.14
  local w = veil and 13 + random() * 15 or 1.8 + random() * 1.8
  local tex, q = BL.tex[i], FLAKE_QUADS[4]
  BL.active[i], BL.veil[i] = true, veil
  BL.x[i], BL.y[i], BL.w[i], BL.h[i] = x, y, w, veil and 4 + random() * 4 or w
  BL.vx[i] = dir * (42 + random() * 62) * strength
  BL.vy[i] = (veil and 5 or 12) + random() * 16
  BL.age[i], BL.life[i] = 0, (veil and 0.9 or 1.3) + random() * 0.9
  BL.alpha[i] = alpha * (veil and 0.20 + random() * 0.16 or 0.75)
  BL.phase[i], BL.lastBox[i] = random() * 6.28, source
  if ember then
    local col = EMBER_COLORS[random(2, #EMBER_COLORS)]
    BL.w[i], BL.h[i] = w * 2, w * 2
    SetTexArt(tex, TEX_EMBER, col[1], col[2], col[3], "ADD")
    SetTexQuad(tex, 0, 1, 0, 1)
  else
    if isCinder then
      SetTexArt(tex, TEX_FLAKE, 0.42, 0.38, 0.36, "BLEND")
    else
      SetTexArt(tex, TEX_FLAKE, 0.94, 0.98, 1.00, "BLEND")
    end
    SetTexQuad(tex, q[1], q[2], q[3], q[4])
  end
  tex:SetAlpha(0)
  SetTexShown(tex, true)
end

-- Chooses at random a visible box with a fair bank for blow b, and the crest it starts from: uphill from a random bin.
function BL.Begin(b)
  local found, pick = 0, nil
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.maxBin >= 2.5 and cap.alpha > 0.3 and BL.cap[1] ~= c then
      found = found + 1
      if random(1, found) == 1 then pick = c end
    end
  end
  if not pick then return end
  local bins = capPool[pick].bins
  local k = random(1, CFG.BINS)
  while k < CFG.BINS and bins[k + 1] > bins[k] do k = k + 1 end
  while k > 1 and bins[k - 1] > bins[k] do k = k - 1 end
  BL.cap[b], BL.bin[b] = pick, k
  BL.delay[b], BL.left[b], BL.acc[b] = 0.5 + random() * 1.2, 0.6 + random() * 1.3, 0
  BL.strength[b] = 0.7 + random() * 0.6
end

-- Takes a little off the crest of blow b, lays most of it down two bins further on and sends a particle into the wind.
function BL.Lift(b, cap)
  local bins, lim, cover, dir = cap.bins, cap.lim, cap.cover, S.gustDir
  local k = Clamp(BL.bin[b] + random(-1, 1), 1, CFG.BINS)
  if bins[k] < 1 then return end
  bins[k] = bins[k] - 0.08
  local to = k + dir * 2
  if to >= 1 and to <= CFG.BINS and not (cover and cover[to]) then bins[to] = min(lim[to], bins[to] + 0.06) end
  local u = (k - 0.5 + (random() - 0.5)) / CFG.BINS
  BL.Emit(cap.left + u * (cap.right - cap.left), CapBaseY(cap, u * 2 - 1) + bins[k] + 1, dir, BL.strength[b], BL.cap[b], cap.alpha)
end

-- Tests whether blown grain i, moving from height oldY to (nx, ny), settles on a box. Returns true when it did.
function BL.Settle(i, nx, oldY, ny)
  -- After half a second it may also land on the bank it came from.
  if BL.age[i] > 0.5 then BL.lastBox[i] = 0 end
  return LandOnCap(BL.lastBox, i, nx, oldY, ny, 1, 0.12)
end

-- Now and then lets a gust lift powder off one or two banks, and moves what is in the air: veils thin out and fade, grains
-- fall and may settle on the next dune or on an element below (zero allocations).
function BL.Step(dt)
  if S.gustSeq ~= BL.gustSeq then
    BL.gustSeq = S.gustSeq
    if random() < 0.75 then BL.Begin(1) end
    if BL.left[1] > 0 and random() < 0.35 then BL.Begin(2) end
  end
  for b = 1, 2 do
    if BL.left[b] > 0 then
      local cap = capPool[BL.cap[b]]
      if not cap.visible then
        BL.left[b] = 0
      elseif BL.delay[b] > 0 then
        BL.delay[b] = BL.delay[b] - dt
      else
        BL.left[b] = BL.left[b] - dt
        BL.acc[b] = BL.acc[b] + dt * 17 * BL.strength[b]
        while BL.acc[b] >= 1 do
          BL.acc[b] = BL.acc[b] - 1
          BL.Lift(b, cap)
        end
      end
      if BL.left[b] <= 0 then BL.cap[b] = 0 end
    end
  end

  local ov = S.overlay
  for i = 1, CFG.MAX_GRAINS do
    if BL.active[i] then
      local age, life, oldY = BL.age[i] + dt, BL.life[i], BL.y[i]
      BL.age[i] = age
      BL.vy[i] = BL.vy[i] - (BL.veil[i] and 11 or 46) * dt
      local x = BL.x[i] + BL.vx[i] * dt
      local y = oldY + (BL.vy[i] + 7 * sin(age * 5 + BL.phase[i])) * dt
      if age >= life or (not BL.veil[i] and BL.Settle(i, x, oldY, y)) then
        BL.active[i] = false
        SetTexShown(BL.tex[i], false)
      else
        BL.x[i], BL.y[i] = x, y
        local f = age / life
        local w, h = BL.w[i], BL.h[i]
        if BL.veil[i] then w, h = w * (1 + 1.1 * f), h * (1 + 0.5 * f) end
        local tex = BL.tex[i]
        tex:SetSize(w, h)
        tex:SetAlpha(BL.alpha[i] * min(1, age / 0.15) * (1 - f * f))
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", x - w * 0.5, y - h * 0.5)
      end
    end
  end
end

-- Removes all blown snow or ash and ends running blows (zero allocations).
function BL.Clear()
  for b = 1, 2 do BL.left[b], BL.cap[b] = 0, 0 end
  for i = 1, CFG.MAX_GRAINS do
    BL.active[i] = false
    if BL.tex[i] then SetTexShown(BL.tex[i], false) end
  end
end

-- Adds or removes a dozen snowflakes a second until there are as many as wanted; new ones come in from the top.
local function RampFlakes(dt)
  S.flakeDue = S.flakeDue + dt * 12
  while S.flakeDue >= 1 do
    S.flakeDue = S.flakeDue - 1
    local n = S.ambientCount
    if n < S.flakeGoal then
      S.ambientCount = n + 1
      SpawnSnowflake(n + 1, false)
    elseif n > S.flakeGoal then
      P.active[n] = false
      SetTexShown(P.tex[n], false)
      S.ambientCount = n - 1
    end
  end
end

-- Advances the tumbling chunks of a shaken snow bank.
local function StepBursts(dt, windX)
  local ov = S.overlay
  local pActive, pTex, pX, pY, pVX, pVY = P.active, P.tex, P.x, P.y, P.vx, P.vy
  local pSize, pRot, pRotV, pAlpha, pLife, pMaxLife = P.size, P.rot, P.rotV, P.alpha, P.life, P.maxLife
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
end

-- Advances snow particles (3 depth layers + far sky decay), hit-only dunes, UI drips, frost rime, bursts, and screen drops.
local function StepSnow(dt, inten, windX, gustX)
  local ov, screenW, screenH = S.overlay, S.screenW, S.screenH
  local pActive, pTex, pLayer, pSwirl = P.active, P.tex, P.layer, P.swirl
  local pX, pY, pVX, pVY = P.x, P.y, P.vx, P.vy
  local pSize, pPhase, pFreq, pAmp = P.size, P.phase, P.freq, P.amp
  local pRot, pRotV, pAlpha = P.rot, P.rotV, P.alpha
  local pMeltY, pFadeSpan = P.meltY, P.fadeSpan
  local dropsEnabled = Weather.ScreenDrops()
  local thick = 1 + 0.6 * S.snowAmount
  if S.ambientCount ~= S.flakeGoal then RampFlakes(dt) end

  if dropsEnabled then
    GL.UpdateTint(dt)
    local gustBoost = abs(gustX) > 25 and 1.4 or 1.0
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

      if dropsEnabled and layer == 3 and S.dripCooldown <= 0 and ny > screenH * 0.06 and ny < screenH * 0.94
        and GL.Spawn(nx, ny, GL.MELT) then
        S.dripCooldown = GL.MELT.gapMin + random() * (GL.MELT.gapMax - GL.MELT.gapMin)
        SpawnSnowflake(i, false)
        ny = -999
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
          -- True hit-driven buildup: add snow directly to the exact hit bin (no flat global spread).
          local landed = LandOnCap(P.lastBox, i, nx, oldY, ny, SNOW_LAYER_CATCH[layer], (layer == 3 and 2.8 or 2.2) * thick)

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

  -- Keep drops coming when no near flake crossed a suitable spot
  if dropsEnabled and S.dripCooldown <= -0.8 then
    local x, y = GL.PickSpot(GL.MELT)
    GL.Spawn(x, y, GL.MELT)
    S.dripCooldown = GL.MELT.gapMin + random() * (GL.MELT.gapMax - GL.MELT.gapMin)
  end

  if dropsEnabled then GL.Step(dt) end
  SpawnUIDrips(dt, inten)
  StepUIDrips(dt)
  StepFrost(dt, inten, gustX)

  StepBursts(dt, windX)
  HILL.Step(dt)
  StepDunes(dt, gustX, CFG.MELT_RATE)
  BL.Step(dt)
end

-- Lets ash too fine to draw settle on random exposed bins of every visible box, in proportion to its width (zero
-- allocations). Falling flecks alone are too few to build a bank.
local function SettleAsh(dt, inten)
  local binsN = CFG.BINS
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.openBins > 0 then
      local chance = CFG.ASH_SETTLE_RATE * inten * dt * max(0.6, (cap.right - cap.left) / 100)
      if random() < chance then
        local k = random(1, binsN)
        if not (cap.cover and cap.cover[k]) then
          cap.bins[k] = min(cap.lim[k], cap.bins[k] + 1.6)
        end
      end
    end
  end
end

-- Advances cinders mode: rising embers, falling ash flecks that land on boxes, breakup bursts, ash banks, soot corners and
-- glowing flecks under heavy banks (zero allocations).
local function StepCinders(dt, inten)
  local ov, screenW, screenH = S.overlay, S.screenW, S.screenH
  local pActive, pTex, pKind = P.active, P.tex, P.kind
  local pX, pY, pVX, pVY = P.x, P.y, P.vx, P.vy
  local pSize, pPhase, pFreq, pAmp = P.size, P.phase, P.freq, P.amp
  local pRot, pRotV, pAlpha = P.rot, P.rotV, P.alpha
  local _, gust = StepWind(dt)
  local gustX = 18.0 * sin(S.simTime * 0.42) + 10.0 * sin(S.simTime * 1.15) + gust * 0.5

  for i = 1, S.ambientCount do
    if pActive[i] then
      local ph = pPhase[i] + pFreq[i] * dt
      pPhase[i] = ph
      local swirl = sin(ph) * pAmp[i] + 0.45 * sin(ph * 2.3 + i) * pAmp[i]
      local nx = pX[i] + (pVX[i] + gustX * 0.6 + swirl) * dt
      local oldY = pY[i]
      local ny = oldY + pVY[i] * dt
      local isAsh = pKind[i] == 2
      if ny > screenH + 20 or ny < -40 or nx > screenW + 24 or nx < -24
        or (isAsh and LandOnCap(P.lastBox, i, nx, oldY, ny, 0.66, 2.0)) then
        SpawnCinder(i, false)
      else
        pX[i] = nx
        pY[i] = ny
        local tex = pTex[i]
        local half = pSize[i] * 0.5
        tex:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", nx - half, ny - half)
        if not isAsh then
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
      local vy = pVY[i] + (pKind[i] == 1 and 35.0 or -CFG.GRAVITY) * dt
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

  SettleAsh(dt, inten)
  SpawnUIDrips(dt, inten)
  StepUIDrips(dt)
  StepFrost(dt, inten, 0)
  HILL.Step(dt)
  StepDunes(dt, gustX, CFG.MELT_RATE)
  BL.Step(dt)
end

-- Creates the frame behind the interface with the streaks and the condensation, the splashes, and the drops on the glass
-- that only rain needs (once, at the first rain).
function R.Build()
  if R.built then return end
  R.built = true
  local ov = S.overlay
  local back = CreateFrame("Frame", nil, ov)
  back:SetAllPoints(ov)
  back:EnableMouse(false)
  pcall(back.SetFrameStrata, back, "BACKGROUND")
  pcall(back.SetFrameLevel, back, 0)
  R.back = back
  R.fog = back:CreateTexture(nil, "BACKGROUND")
  SetTexArt(R.fog, R.FOG, 1, 1, 1, "BLEND")
  R.fog:SetAllPoints()
  SetTexShown(R.fog, false)
  for i = 1, R.MAX_STREAKS do
    local tex = back:CreateTexture(nil, "ARTWORK")
    SetTexArt(tex, R.STREAKS, 1, 1, 1, "BLEND")
    SetTexQuad(tex, (i - 1) % 8 / 8, ((i - 1) % 8 + 1) / 8, 0, 1)
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(tex, false)
    R.tex[i], R.active[i] = tex, false
  end
  for i = 1, SP.MAX do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 1)
    SetTexArt(tex, SP.ART, 1, 1, 1, "BLEND")
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(tex, false)
    SP.tex[i], SP.active[i] = tex, false
  end
  GL.Build(GL.MELT.beads + 1, GL.MAX_BEADS, GL.MELT.sliders + 1, GL.MAX_SLIDERS)
end

-- Hides everything only rain shows and resets its state (zero allocations).
function R.Clear()
  R.level, R.goal, R.live, R.fogAlpha, R.flakes, R.thaw = 0, 0, 0, 0, 0, false
  if not R.built then return end
  for i = 1, R.MAX_STREAKS do
    R.active[i] = false
    SetTexShown(R.tex[i], false)
  end
  for i = 1, SP.MAX do
    SP.active[i] = false
    SetTexShown(SP.tex[i], false)
  end
  SetTexShown(R.fog, false)
end

-- Starts streak i above the screen, slanted along its own path in the wind of that moment. A third are thin and far away.
-- Every third one is darker than the others, so that some show against a bright sky.
function R.SpawnStreak(i, windX)
  local far = i % 3 == 0
  local dark = i % 3 == 1
  local w = far and 8 + random() * 3 or 11 + random() * 7
  local h = far and 90 + random() * 50 or 140 + random() * 100
  local vy = far and 820 + random() * 180 or 1150 + random() * 350
  local vx = (S.gustDir * 110 + windX * 1.8) * (far and 0.7 or 1)
  local x = -0.12 * S.screenW + random() * 1.24 * S.screenW
  local y = S.screenH + random() * 220
  local shade = dark and 0.50 or 1
  local tex = R.tex[i]
  R.active[i], R.x[i], R.y[i], R.vx[i], R.vy[i], R.h[i] = true, x, y, vx, vy, h
  tex:SetSize(w, h)
  tex:SetAlpha(far and 0.28 + random() * 0.14 or 0.42 + random() * 0.23)
  tex:SetVertexColor(GL.r * shade, GL.g * shade, GL.b * shade, 1)
  if type(tex.SetVertexOffset) == "function" then
    -- Moving the two upper corners (1 left, 3 right) slants the picture without turning its cell
    local lean = -vx / vy * h
    pcall(tex.SetVertexOffset, tex, 1, lean, 0)
    pcall(tex.SetVertexOffset, tex, 3, lean, 0)
  else
    SetTexRot(tex, vx / vy)
  end
  SetTexShown(tex, true)
end

-- Advances the streaks. Their number follows the strength: one that left the screen comes back only while it is wanted.
function R.StepStreaks(dt, level, windX)
  local wanted = level > 0 and floor(10 + level * (R.MAX_STREAKS - 10)) or 0
  if wanted == 0 and R.live == 0 then return end
  local back, active, tex, rx, ry, rvx, rvy, rh = R.back, R.active, R.tex, R.x, R.y, R.vx, R.vy, R.h
  local live = 0
  for i = 1, R.MAX_STREAKS do
    if active[i] then
      local y = ry[i] - rvy[i] * dt
      if y < -rh[i] then
        active[i] = false
        if i <= wanted then R.SpawnStreak(i, windX) else SetTexShown(tex[i], false) end
      else
        rx[i], ry[i] = rx[i] + rvx[i] * dt, y
      end
    elseif i <= wanted then
      R.SpawnStreak(i, windX)
    end
    if active[i] then
      live = live + 1
      tex[i]:SetPoint("BOTTOMLEFT", back, "BOTTOMLEFT", rx[i], ry[i])
    end
  end
  R.live = live
end

-- Plays one splash at a random exposed spot on the top edge of a visible box, wide boxes more often. It lies on the bank where
-- there still is one.
function R.SpawnSplash(level)
  local slot
  for i = 1, SP.MAX do
    if not SP.active[i] then slot = i break end
  end
  if not slot then return end
  local cap, total = nil, 0
  for c = 1, CFG.MAX_BOXES do
    local box = capPool[c]
    if box.visible and box.openBins > 0 then
      local w = min(320, box.right - box.left)
      total = total + w
      if random() * total < w then cap = box end
    end
  end
  if not cap then return end
  local u = 0.03 + random() * 0.94
  local k = floor(u * CFG.BINS) + 1
  if cap.cover and cap.cover[k] then return end
  local size = 24 + random() * 12 + level * 8
  local tex = SP.tex[slot]
  SP.active[slot], SP.age[slot], SP.frame[slot] = true, 0, -1
  tex:SetSize(size, size)
  tex:SetAlpha((0.60 + random() * 0.35) * cap.alpha)
  tex:SetVertexColor(GL.r, GL.g, GL.b, 1)
  tex:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", cap.left + u * (cap.right - cap.left) - size * 0.5,
    CapBaseY(cap, u * 2 - 1) + cap.bins[k] * 0.8 - size * SP.FOOT)
end

-- Spawns splashes by the strength of the rain, up to 45 a second, and steps through their pictures.
function R.StepSplashes(dt, level)
  if level > 0 then
    R.splashDue = R.splashDue - dt * (2 + 43 * level)
    while R.splashDue <= 0 do
      R.splashDue = R.splashDue + 0.4 + random() * 1.2
      R.SpawnSplash(level)
    end
  end
  for i = 1, SP.MAX do
    if SP.active[i] then
      local frame = floor(SP.age[i] * SP.FPS)
      SP.age[i] = SP.age[i] + dt
      if frame >= SP.FRAMES then
        SP.active[i] = false
        SetTexShown(SP.tex[i], false)
      elseif frame ~= SP.frame[i] then
        SP.frame[i] = frame
        local col, row = frame % 4, floor(frame / 4)
        SetTexQuad(SP.tex[i], col / 4, (col + 1) / 4, row / 2, (row + 1) / 2)
        SetTexShown(SP.tex[i], true)
      end
    end
  end
end

-- Hangs drops under the lower edges of random visible boxes that are not at the bottom of the screen.
function R.SpawnDrips(dt, level)
  R.dripDue = R.dripDue - dt * (0.6 + 4.4 * level)
  if R.dripDue > 0 then return end
  R.dripDue = 0.5 + random()
  local found, pick = 0, nil
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and cap.bottom > 30 then
      found = found + 1
      if random(1, found) == 1 then pick = c end
    end
  end
  if pick then TrySpawnUIDrip(pick, true) end
end

-- Puts rain on the screen glass, two to eight drops a second, and in heavy rain out of combat a faint condensation at the
-- edges of the screen, which lies behind the interface to keep it readable.
function R.StepGlass(dt, level)
  local combat = InCombat()
  local drops = Weather.ScreenDrops()
  if drops then
    local cfg = GL.RAIN
    cfg.beads = floor(10 + level * (GL.MAX_BEADS - 10))
    cfg.sliders = floor(1.5 + level * (GL.MAX_SLIDERS - 1))
    if R.goal > 0 and level > 0 then
      R.dropDue = R.dropDue - dt * (1.2 + 6.8 * level)
      while R.dropDue <= 0 do
        R.dropDue = R.dropDue + 0.5 + random()
        local x, y = GL.PickSpot(cfg)
        GL.Spawn(x, y, cfg)
      end
    end
    GL.Step(dt)
  end
  local fog = drops and not combat and 0.60 * Clamp((level - 0.6) / 0.4, 0, 1) or 0
  if fog ~= R.fogAlpha then
    local step = dt * (combat and 0.8 or 0.12)
    R.fogAlpha = fog > R.fogAlpha and min(fog, R.fogAlpha + step) or max(fog, R.fogAlpha - step)
    R.fog:SetAlpha(R.fogAlpha)
    SetTexShown(R.fog, R.fogAlpha > 0)
  end
end

-- Lets the snowflakes that were in the air when the snow ended fall on and fade within three seconds.
function R.FadeFlakes(dt, windX)
  R.flakes = max(0, R.flakes - dt / 3)
  for i = 1, S.ambientCount do
    if P.active[i] then
      local half = P.size[i] * 0.5
      P.x[i], P.y[i] = P.x[i] + windX * dt, P.y[i] + P.vy[i] * dt
      P.tex[i]:SetAlpha(P.alpha[i] * R.flakes)
      P.tex[i]:SetPoint("BOTTOMLEFT", S.overlay, "BOTTOMLEFT", P.x[i] - half, P.y[i] - half)
      if R.flakes == 0 then
        P.active[i] = false
        SetTexShown(P.tex[i], false)
      end
    end
  end
  if R.flakes == 0 then S.ambientCount = 0 end
end

-- Melts what is left of the snow banks, faster in heavy rain, with their frost. Ends when everything is bare.
function R.Thaw(dt, level)
  HILL.Step(dt)
  StepDunes(dt, 0, 0.22 + 0.40 * level)
  S.lastFrostGustSeq = S.gustSeq -- gusts add no frost in rain
  StepFrost(dt, 1, 0)
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.visible and (cap.total > 0 or cap.frost + cap.gustFrost > 0.02) then return end
  end
  R.thaw = false
end

-- Returns true when nothing of the rain or snow is left on the screen.
function R.Done()
  if R.live > 0 or R.flakes > 0 or R.thaw or R.fogAlpha > 0 then return false end
  for d = 1, GL.builtBeads do if D.active[d] then return false end end
  for d = 1, GL.builtSliders do if L.active[d] then return false end end
  for u = 1, CFG.MAX_UI_DRIPS do if U.active[u] then return false end end
  return true
end

-- Advances the rain: its strength moves to the wanted one, from nothing to heavy in seven seconds. When the weather has
-- cleared and everything is gone, the effect for the zone takes over (zero allocations while it rains).
function R.Step(dt)
  local windX = StepWind(dt)
  local level = R.level
  if level < R.goal then level = min(R.goal, level + dt / 7) else level = max(R.goal, level - dt / 5) end
  R.level = level
  GL.UpdateTint(dt)
  R.StepStreaks(dt, level, windX)
  R.StepSplashes(dt, level)
  R.StepGlass(dt, level)
  if level > 0 then R.SpawnDrips(dt, level) end
  StepUIDrips(dt)
  StepBursts(dt, windX)
  if R.flakes > 0 then R.FadeFlakes(dt, windX) end
  if R.thaw then R.Thaw(dt, level) end
  if S.activeEffect == "clearing" and level == 0 and R.Done() then
    S.activeEffect = "none"
    Weather.Refresh()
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
  if compassCap.total <= 0.1 and (compassCap.frost + compassCap.gustFrost) <= 0.05 then return end

  local dropFrac = byWalk and Clamp(0.48 + (spd / 7.0) * 0.16, 0.48, 0.68) or 0.40
  local puffs = byWalk and 9 or 7
  if compassCap.total > 0.1 then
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

  compassCap.frost = compassCap.frost * 0.55
  if compassCap.frost < 0.03 then compassCap.frost = 0 end
  compassCap.gustFrost = compassCap.gustFrost * 0.40
  if compassCap.gustFrost < 0.03 then compassCap.gustFrost = 0 end
  compassCap.disturbTimer = 3.5

  RenderCap(compassCap)
  RenderCapFrost(compassCap)
  S.walkCooldown = CFG.WALK_COOLDOWN
  S.walkMoveAccum = 0
  S.walkTurnAccum = 0
end

-- Zero-allocation per-frame physics step for snow, rain, or cinders, and for what touches the banks.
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

  if Weather.IncludeGameUI() then SC.Step() end
  SyncCaps(runDiscovery)
  PollChatTyping()
  PollMouseClick()

  local inten = Weather.EnsureDB().intensity
  if S.activeEffect == "snow" then
    local windX, gustX = StepWind(dt)
    StepSnow(dt, inten, windX, gustX)
  elseif S.activeEffect == "cinders" then
    StepCinders(dt, inten)
  elseif S.activeEffect ~= "none" then
    R.Step(dt)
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
  ov:SetFrameLevel(3) -- frost frames sit below it, so snow lies on top of the frost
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

  GL.Build(1, GL.MELT.beads, 1, GL.MELT.sliders)
  for i = 1, CFG.MAX_GRAINS do
    local tex = ov:CreateTexture(nil, "OVERLAY")
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(tex, false)
    BL.tex[i], BL.active[i] = tex, false
  end

  for u = 1, CFG.MAX_UI_DRIPS do
    local tex = ov:CreateTexture(nil, "OVERLAY", nil, 1)
    tex:ClearAllPoints()
    SetTexSmooth(tex)
    SetTexShown(tex, false)
    U.tex[u] = tex
    U.active[u] = false
    U.x[u], U.y[u], U.startY[u], U.vy[u] = 0, 0, 0, 0
    U.age[u], U.hangDur[u], U.fallDist[u] = 0, 0.5, 65
    U.baseW[u], U.alpha[u] = 7, 0.80
    U.capIdx[u], U.uPos[u] = 0, 0.5
  end

  for i = 1, CFG.MAX_ICONS do
    FR.frame[i] = FR.NewHost(ov)
    FR.tex[i], FR.glow[i] = FR.NewPair(FR.frame[i])
    FR.tex[i]:SetAllPoints()
    FR.glow[i]:SetAllPoints()
    SetTexShown(FR.tex[i], true)
    SetTexShown(FR.frame[i], false)
    FR.left[i], FR.right[i], FR.bottom[i], FR.top[i], FR.strength[i], FR.col[i] = 0, 0, 0, 0, 1, 0
  end

  for c = 1, CFG.MAX_BOXES do
    local bins, lim, tex = {}, {}, {}
    for k = 1, CFG.BINS do
      bins[k], lim[k] = 0, 0
    end
    for s = 1, CFG.RENDER_SEGS do
      local t = ov:CreateTexture(nil, "ARTWORK")
      SetTexArt(t, TEX_MOUND, 1, 1, 1, "BLEND")
      t:ClearAllPoints()
      SetTexSmooth(t)
      SetTexShown(t, false)
      tex[s] = t
    end
    local ember = {}
    for e = 1, EB.MAX do
      local t = ov:CreateTexture(nil, "ARTWORK", nil, 1)
      local col = EMBER_COLORS[e % 2 + 2]
      SetTexArt(t, TEX_EMBER, col[1], col[2], col[3], "ADD")
      t:ClearAllPoints()
      SetTexSmooth(t)
      SetTexShown(t, false)
      ember[e] = t
    end
    local host = FR.NewHost(ov)
    local frostL, glowL = FR.NewPair(host)
    local frostR, glowR = FR.NewPair(host)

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
      glowL = glowL,
      glowR = glowR,
      cover = nil,
      runL = nil,
      runR = nil,
      openBins = CFG.BINS,
      seed = 0,
      alpha = 1,
      host = host,
      owner = nil,
      icoA = 1,
      icoN = 0,
      coverSig = 0,
      -- What the hills (fit) and the frost (edge) were last laid out for
      fitId = nil, fitSig = 0, fitSpan = 0,
      edgeId = nil, edgeL = 0, edgeR = 0, edgeB = 0, edgeT = 0,
      cornerL = false, cornerR = false, strongL = 1, strongR = 1,
      segN = 0,     -- textures the bank used at its last drawing
      ember = ember,
      emberOn = false,
      art = -1,     -- which picture the bank uses now (see RenderCap)
      open = {},     -- exposed bins, in order
      limTotal = 1,
      limMax = 1,
      lim = lim,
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
  S.gameSnow = false
  S.snowAmount = 0
  if not S.built then return end
  S.overlay:SetScript("OnUpdate", nil)
  for i = 1, CFG.MAX_PARTICLES do
    P.active[i] = false
    SetTexShown(P.tex[i], false)
  end
  R.Clear()
  GL.Clear()
  BL.Clear()
  ClearAllUIDrips()
  ClearAllCaps()
  S.overlay:Hide()
end

-- Starts rain (raining) or lets the weather clear, coming from the effect `was`. After snow the banks, drips and drops stay
-- and the last flakes fade; otherwise everything starts empty.
function R.Enter(was, raining)
  R.Build()
  S.activeEffect = raining and "rain" or "clearing"
  S.isColdZone, S.gameSnow, S.snowAmount = false, false, 0
  if was == "none" or was == "cinders" then
    R.Clear()
    ClearAllCaps()
    GL.Clear()
    BL.Clear()
    ClearAllUIDrips()
    ConfigureCapArt(false)
    for i = 1, CFG.MAX_PARTICLES do
      P.active[i] = false
      SetTexShown(P.tex[i], false)
    end
    S.ambientCount = 0
    SyncCaps(true)
    S.discoverTimer = 0
  else
    SyncCaps(S.discoverTimer >= CFG.DISCOVER_INTERVAL)
    if was == "snow" then
      BL.Clear()
      R.thaw, R.flakes = true, 1
    end
  end
  R.goal = raining and WX.RainStrength() or 0
  if not raining and was ~= "clearing" then GL.LetGo() end
end

-- Re-evaluates mode, game weather, zone, combat state and intensity, starting/updating or stopping the simulation. Rain and
-- snow that end with the game's weather or at a door fade out ("clearing"); a change of mode or combat acts at once.
function Weather.Refresh()
  AttachShakeListener()
  WX.ReadPlace()
  WX.Watch()
  local db = Weather.EnsureDB()
  local was = S.activeEffect
  local want, gameSnow = ResolveEffect()
  if want ~= "rain" and db.mode == "auto" and not (db.pauseCombat and InCombat())
    and (was == "rain" or was == "clearing" or (was == "snow" and want == "none" and (S.gameSnow or WX.kind == "rain"))) then
    want = "clearing"
  end
  if want == "none" then
    StopSimulation()
    return
  end

  EnsureBuilt()
  if not S.built then return end
  UpdateOverlayMetrics()

  if want == "rain" or want == "clearing" then
    R.Enter(was, want == "rain")
    S.overlay:Show()
    S.overlay:SetScript("OnUpdate", OnUpdate)
    return
  end

  local base = floor(Clamp(84 * db.intensity, 28, CFG.AMBIENT_MAX) + 0.5)
  local switching = want ~= was
  S.activeEffect = want
  S.isColdZone = (want == "snow") and IsColdSnowZone() or false
  S.gameSnow = gameSnow == true
  S.snowAmount = want == "snow" and db.mode == "auto" and WX.kind == "snow" and WX.outdoors and WX.amount or 0
  local goal = min(CFG.AMBIENT_MAX, floor(base * (1 + 0.9 * S.snowAmount) + 0.5))

  if switching then
    R.Clear()
    ClearAllCaps()
    GL.Clear()
    BL.Clear()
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
    -- Snow that begins with the game's weather starts from an empty sky
    local first = S.gameSnow and 0 or base
    for i = 1, first do
      if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
    end
    for i = first + 1, CFG.AMBIENT_MAX do
      P.active[i] = false
      SetTexShown(P.tex[i], false)
    end
    S.ambientCount = first
  else
    SyncCaps(S.discoverTimer >= CFG.DISCOVER_INTERVAL)
    if base ~= S.flakeBase then
      for i = S.ambientCount + 1, goal do
        if want == "snow" then SpawnSnowflake(i, true) else SpawnCinder(i, true) end
      end
      for i = goal + 1, S.ambientCount do
        P.active[i] = false
        SetTexShown(P.tex[i], false)
      end
      S.ambientCount = goal
    end
  end
  S.flakeBase, S.flakeGoal = base, goal

  S.overlay:Show()
  S.overlay:SetScript("OnUpdate", OnUpdate)
end

-- Returns the total accumulated snow or ash height across all bins on boxId (0 when none).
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

-- Adds snow or ash directly to one exposed bin on boxId and refreshes its cap (diagnostic/test helper only).
function Weather.AddBinSnow(boxId, binIdx, amount)
  if not S.built then return false end
  local idx = floor(SafeNum(binIdx) or 0)
  local amt = SafeNum(amount)
  if idx < 1 or idx > CFG.BINS or not amt then return false end
  for c = 1, CFG.MAX_BOXES do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      if cap.cover and cap.cover[idx] then return false end
      cap.bins[idx] = Clamp(cap.bins[idx] + amt, 0, cap.lim[idx])
      R.thaw = true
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
    for d = 1, GL.builtBeads do if D.active[d] then drips = drips + 1 end end
    for d = 1, GL.builtSliders do if L.active[d] then drips = drips + 1 end end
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

-- Returns current corner frost or soot level (0..0.85) on boxId (diagnostics/tests only).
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

-- Returns a copy of the height limits (the hills) of boxId and the alpha its weather is drawn with (offline tests and
-- diagnostics only).
function Weather.BoxProfile(boxId)
  for c = 1, S.built and CFG.MAX_BOXES or 0 do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      local out = {}
      for k = 1, CFG.BINS do out[k] = cap.lim[k] end
      return out, cap.alpha
    end
  end
  return nil
end

-- Returns the frost or soot pictures laid out for boxId as a list of { kind, left, right, bottom, top, pattern }, kind being
-- "icon", "disc" or "corner" (offline tests and diagnostics only).
function Weather.BoxEdges(boxId)
  local out = {}
  for c = 1, S.built and CFG.MAX_BOXES or 0 do
    local cap = capPool[c]
    if cap.boxId == boxId and cap.visible then
      for i = cap.icoA, cap.icoA + cap.icoN - 1 do
        out[#out + 1] = { "icon", FR.left[i], FR.right[i], FR.bottom[i], FR.top[i], FR.col[i] }
      end
      if cap.icoN == 0 then FR.Describe(cap, out) end
    end
  end
  return out
end

-- Returns the drops on the screen glass as a list of { x, y, size, slides } (offline tests and diagnostics only).
function Weather.GlassDrops()
  local out = {}
  for d = 1, GL.builtBeads do
    if D.active[d] then out[#out + 1] = { D.x[d], D.y[d], D.size[d], false } end
  end
  for d = 1, GL.builtSliders do
    if L.active[d] then out[#out + 1] = { L.x[d], L.y[d], L.size[d], true } end
  end
  return out
end

-- Returns the state of the rain: strength now and wanted, active streaks, splashes, drips, beads and sliding drops, the alpha
-- of the condensation, and the pool sizes (diagnostics and offline tests only).
function Weather.RainStats()
  local out = {
    level = R.level, goal = R.goal, streaks = R.live, splashes = 0, drips = Weather.UIDripCount(), beads = 0, sliders = 0,
    fog = R.fogAlpha, maxStreaks = R.MAX_STREAKS, maxSplashes = SP.MAX, maxBeads = GL.MAX_BEADS, maxSliders = GL.MAX_SLIDERS,
  }
  for i = 1, SP.MAX do if SP.active[i] then out.splashes = out.splashes + 1 end end
  for d = 1, GL.builtBeads do if D.active[d] then out.beads = out.beads + 1 end end
  for d = 1, GL.builtSliders do if L.active[d] then out.sliders = out.sliders + 1 end end
  return out
end

-- Returns how many particles of blown snow or ash are in the air, and the size of their pool (offline tests only).
function Weather.Blowing()
  local n = 0
  for i = 1, CFG.MAX_GRAINS do
    if BL.active[i] then n = n + 1 end
  end
  return n, CFG.MAX_GRAINS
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

-- Returns a readable name for a frame, or "unnamed" (diagnostics only).
function SC.NameOf(f)
  if not IsFrameObj(f) then return "none" end
  if type(f.GetDebugName) == "function" then
    local okD, name = pcall(f.GetDebugName, f)
    name = okD and SafeStr(name) or nil
    if name then return name end
  end
  if type(f.GetName) == "function" then
    local okN, name = pcall(f.GetName, f)
    name = okN and SafeStr(name) or nil
    if name then return name end
  end
  return "unnamed"
end

-- Explains why frame f carries no bank: "missing", "hidden", "alpha", "no-rect", "no-visual", or "unused" when it could
-- have been used but another frame was chosen or its size did not fit (diagnostics only).
function SC.WhyNot(f)
  if not IsFrameObj(f) then return "missing" end
  local okV, vis = pcall(f.IsVisible, f)
  if not (okV and SafeTrue(vis)) then return "hidden" end
  if not IsVisiblyShown(f) then return "alpha" end
  if not ReadRectRaw(f) then return "no-rect" end
  if not (HasVisiblePaintedVisual(f, 0, 5) or HasVisibleTextDeep(f, 0, 5)) then return "no-visual" end
  return "unused"
end

-- Prints one box of an element with the frame it came from (diagnostics only).
function SC.SayBox(say, label, ex)
  say(string.format("  %s: %s from %s (%.0f..%.0f, T=%.0f, B=%.0f, src=%s)%s", label, ex.id,
    SC.NameOf(ex.partFrame or ex.probe or ex.frame), ex.left, ex.right, ex.top, ex.bottom, ex.source,
    ex.coverN > 0 and string.format(" covered=%d%%", floor(ex.coverN / CFG.BINS * 100 + 0.5)) or ""))
end

-- Prints why none of the named frames and none of the frames in list were used for an element (diagnostics only).
function SC.SaySkipped(say, label, names, list, n)
  local parts = {}
  for i = 1, #names do
    local why = SC.WhyNot(_G[names[i]])
    if why ~= "missing" then parts[#parts + 1] = names[i] .. "=" .. why end
  end
  for i = 1, n do
    local l, r, b, t = ReadRectRaw(list[i])
    parts[#parts + 1] = string.format("%s=%s (%.0f..%.0f, T=%.0f, B=%.0f)", SC.NameOf(list[i]), SC.WhyNot(list[i]), l or 0, r or 0, t or 0, b or 0)
  end
  say(string.format("  %s: none. %s", label, #parts > 0 and table.concat(parts, ", ") or "no such frame on screen"))
end

-- Prints, for the player frame, target frame, quest tracker and action bars, the frame found and its box, or why each
-- candidate was skipped (diagnostics only).
function SC.Report(say)
  say(string.format("  screen scan: %s, walks=%d, frames=%d, units=%d/%d, buttons=%d, panels=%d",
    type(EnumerateFrames) == "function" and "on" or "unavailable", SC.cycles, SC.lastVisited,
    SC.done.unitN.player, SC.done.unitN.target, SC.done.btnN, SC.done.panelN))
  for u = 1, 2 do
    local token = SC.UNITS[u]
    local found = false
    for e = 1, S.extCount do
      if extPool[e].unit == token then
        SC.SayBox(say, token, extPool[e])
        found = true
      end
    end
    if not found then
      if not SafeUnitExists(token) then
        say("  " .. token .. ": none. no unit")
      else
        local names = {}
        for i = 1, #EXT_UNIT_SPECS do
          if EXT_UNIT_SPECS[i].unit == token then names[#names + 1] = EXT_UNIT_SPECS[i].name end
        end
        SC.SaySkipped(say, token, names, SC.done.unit[token], SC.done.unitN[token])
      end
    end
  end

  local quest, rows = false, 0
  for e = 1, S.extCount do
    local ex = extPool[e]
    if ex.partKind == "quest" or ex.id == "ext.quest" then
      SC.SayBox(say, "quest", ex)
      quest = true
    elseif ex.isRow then
      rows = rows + 1
      SC.SayBox(say, "row", ex)
    end
  end
  if not quest then SC.SaySkipped(say, "quest", EXT_QUEST_NAMES, SC.done.panel, SC.done.panelN) end
  if rows == 0 then
    SC.SaySkipped(say, "row", { "ActionButton1", "MultiBarBottomLeftButton1", "MultiBarBottomRightButton1", "MultiBar5Button1" },
      SC.done.btn, min(SC.done.btnN, 4))
  end
  if S.rowBtnRejected > 0 then say(string.format("  buttons without visible art: %d", S.rowBtnRejected)) end
end

-- Prints active weather mode, the frame behind each main element or why it was skipped, and every currently active weather box ID and screen bounds for /gdebug weather.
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
  local r = Weather.RainStats()
  say(string.format("  game weather: api=%s event=%s type=%s intensity=%s read=%s %s rainSetting=%s",
    WX.hasAPI and "yes" or "missing", WX.hasEvent and "yes" or "missing", WX.Describe(WX.rawType), WX.Describe(WX.rawAmount),
    WX.kind and string.format("%s/%.2f", WX.kind, WX.amount) or "none", WX.outdoors and "outdoors" or "indoors",
    db.rain and "on" or "off"))
  say(string.format("  rain: strength=%.2f/%.2f streaks=%d/%d splashes=%d/%d drips=%d beads=%d/%d sliders=%d/%d fog=%.2f",
    r.level, r.goal, r.streaks, r.maxStreaks, r.splashes, r.maxSplashes, r.drips, r.beads, r.maxBeads, r.sliders, r.maxSliders,
    r.fog))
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
  if S.built and db.includeGameUI then SC.Report(say) end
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

-- Registers weather, zone, resting, combat, and Edit Mode layout events to update ambient weather safely (never COMBAT_LOG_EVENT_UNFILTERED).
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
  WX.hasEvent = pcall(ev.RegisterEvent, ev, "WEATHER_CHANGED")
  pcall(ev.RegisterEvent, ev, "MINIMAP_UPDATE_ZOOM") -- sent when the player goes in or out of a building
  WX.LoadTypes()
  ev:SetScript("OnEvent", function(_, event)
    if event == "MINIMAP_UPDATE_ZOOM" then
      if WX.kind and WX.ReadPlace() then Weather.Refresh() end
      return
    end
    WX.Read()
    if event == "EDIT_MODE_LAYOUTS_UPDATED" then
      S.discoverTimer = CFG.DISCOVER_INTERVAL
    end
    Weather.Refresh()
    if ns.IsOpen and ns.IsOpen() and ns.W and ns.W.Refresh then ns.W.Refresh() end
  end)
end

AttachShakeListener()
