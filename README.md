# Grand Creator Kit

**The theme studio and optional ambient weather addon for the Grand addons on World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`).**

Grand Creator Kit makes themes for **Grand Compass HUD**, **Grand Navigator**, **Grand Notifier**, **Grand Radar**, and **Grand Spotlight**. Each of those addons ships with a theme picker and the same 24 built-in themes and works standalone if Grand Creator Kit is not installed or later removed.

---

## Highlights

- **One theme for every addon** — Set background, accent, text, north, and XP colors, font, background opacity, and flat text once. Each installed Grand addon maps those colors to its own interface.
- **General Effects: Scanlines & Corner Ornaments** — Configure horizontal scanlines (enable/disable, opacity, pixel spacing, automatic or custom tint color), **Scroll Scanlines** with a **Scanline Speed** slider (2–60 px/s, default 8 px/s downward), and a **Corner Ornaments** toggle. All effect settings round-trip through exported theme codes while keeping legacy codes compatible.
- **Compass and radar settings** — Size, layout, markers, icons, and experience colors of the compass bar, every color of the compass bar and radar, plus an independent **Overlay Map Scanlines** toggle on the Radar tab. Per-addon settings follow the general colors until overridden; **Auto** makes them follow again.
- **Live preview** — Installed addons show changes while you edit and revert to their own themes when you close the window without applying. The built-in preview panel renders the compass bar, XP tooltip, alert card, and radar map (including scanlines, scrolling, corner ornaments, and overlay map scanlines), also for addons you do not have installed.
- **Ambient Weather** — Optional **Weather** tab (`Off`, `Auto by zone`, `Snow`, `Rain`, `Ashes & Cinders`) with an intensity slider, **Pause in Combat**, and **Include Game & Other UI**.
  - **Snow:** three-layer crystalline snowflakes with wind gusts, water beads on the screen glass, hilly snowbanks that wander with the wind on visible Grand and game UI frames (`GrandRadar` always exempt), and shake-off snow puffs triggered by chat typing, bell clicks in Grand Notifier, or typing in Grand Spotlight.
  - **Rain:** in Auto mode, when it rains in the game and you are outdoors: streaks behind the interface, splashes and drips on UI elements, drops on the screen glass, and melting snowbanks. Snow in the game makes the snowfall heavier and also shows outside cold zones.
  - **Ashes & Cinders:** rising embers and falling ash in volcanic zones. Ash piles up on the same UI elements as snow, with soot and a faint ember glow on the edges, and breaks up when shaken.
  - Run `/gdebug weather` to inspect active weather boxes.
- **Match All Grand Addons, Shared Hub & Spotlight Integration** — Shares **Match All Grand Addons** and the movable **Grand Minimap Button** hub across all six Grand addons, and registers live boolean toggles (including `Scroll Scanlines` and weather controls) in `GrandThemeLink.settings` for **Grand Spotlight** `[Setting]` search.
- **Sharing** — Export a theme as one line of text and import codes sent by other players. Legacy theme codes from Grand Compass HUD import cleanly.
- **Languages** — English, German (`deDE`), Spanish (`esES` / `esMX`), French (`frFR`), Korean (`koKR`), Brazilian Portuguese (`ptBR` / `ptPT`), Russian (`ruRU`), Simplified Chinese (`zhCN`), and Traditional Chinese (`zhTW`). Switches live without a reload.

---

## Installation & Access

1. Copy `GrandCreatorKit` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Creator Kit** on the character select screen's AddOns list.
3. Open it with `/gcre`, `/grandcreator`, `/gck`, or `/gcreate` (append `setup` to reopen the first-run setup wizard), from the shared **Grand Minimap Button**, from the Addon Compartment menu, or with the **Create Themes** button beside any Grand addon's theme picker.
4. Run `/gdebug` for a concise status of every installed Grand addon (`/gdebug creator` for Creator Kit details, `/gdebug weather` for ambient weather box diagnostics).

## Making a theme

1. Pick a theme on the left and press **Copy**, or change a built-in theme and save it under a new name.
2. Adjust colors, layout, and effects in the middle. Tick **Live Preview In The Game** to see changes on your addons.
3. Press **Save**, then **Use** beside an addon, or **Use In All**.

---

## What a Theme Holds

| Page | Used by |
|---|---|
| General: colors, background opacity, font, flat text, scanlines (toggle, opacity, spacing, color, scroll, speed), corner ornaments | All five other Grand addons and Grand Creator Kit |
| Compass Layout, Compass Colors | Grand Compass HUD |
| Radar Colors, Overlay Map Scanlines | Grand Radar |
| Weather (window setting, saved per account) | Optional ambient weather on Grand and game UI frames (Grand Radar exempt) |

A page for an addon you do not have says so. Its settings are saved all the same, so a theme you share is complete.

---

## Your Existing Themes

- Themes saved in Grand Compass HUD are copied the first time both addons run. The originals stay where they are.
- If you remove Grand Creator Kit, your addons keep the theme (and saved scanline/ornament effects) they are using.
- Fonts are omitted from exported theme codes because they may not exist on another computer.

---

## The Grand Addons Suite

All six standalone addons for WoW Forever share the 24 built-in themes, **Match All Grand Addons**, scanline/ornament styling, and the **Grand Minimap Button**:

- **Grand Compass HUD** — Rotating compass bar with integrated XP fill, party portrait arrows, and world markers.
- **Grand Creator Kit** — Theme studio and optional zone-aware ambient weather.
- **Grand Navigator** — Navmesh pathfinding and multi-leg travel planning across Eastern Kingdoms, Kalimdor, and Zephras Isle.
- **Grand Notifier** — Real-time combat, whisper, auction, mail, group, and character alerts with a swipeable tray and movable bell.
- **Grand Radar** — Standalone see-through vector overlay map with walls, roads, solid objects, contours, and quest or service marks.
- **Grand Spotlight** — Quick-search bar (`Ctrl+Space`) for slash commands, addon settings, live `[Setting]` and `[CVar]` toggles, and optional QuestieDB NPCs, quests, services, and places.

---

## Architecture

| File | Role |
|---|---|
| `ThemeKit.lua` | Shared with every Grand addon: built-in themes, scanline scroll driver, shared settings/weather registries, matching, minimap hub |
| `Core.lua` | Saved themes, running addons, value validation, theme codes |
| `Draft.lua` | The theme being edited and live preview |
| `Weather.lua` | Optional zone-aware ambient snow, rain, ashes & cinders, snowbanks, screen droplets, and shake-off effects |
| `Widgets.lua` | UI controls |
| `Preview.lua` | Built-in preview panel (compass bar, XP tooltip, alert card, radar map) |
| `Window.lua` | Main window, slash commands (`/gcre`, `/grandcreator`, `/gck`, `/gcreate`), and options page |
| `Locales/` | Language choice and translation files for all 9 languages |

---

## Status

Version `0.1.1`. Verified against an offline Lua harness with all six addons loaded; in-game validation is ongoing.

License: GPL-3.0-or-later.
