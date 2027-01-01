# Grand Creator Kit

The theme maker of the Grand addons for World of Warcraft Forever (Interface 16001): the only place where themes are made, edited, imported and exported. Every other Grand addon has a picker only. Rules shared by every Grand addon are in `..\AGENTS.md` (the maintainer's working folder, not part of this repository). Read it first unless it is already in context.

## Status

- `v0.1.1` tagged and published (GitHub Release + CurseForge project `1917629`). An `Unreleased` section is open in `CHANGELOG.txt`.
- Latest: `Weather.lua` finds elements by what is on screen (`SC`), confirmed in game. Each bank fills up to its own outline (`HILL`, limits in `cap.lim`) that wanders with the wind; `BL` blows powder off crests; `FR` cuts frost to panels, portraits and action icons (`media\weather_frost.tga`, `weather_soot.tga`); everything takes the element's alpha. Drops on the glass are in `GL`, their settings in `GL.MELT`. Checked offline only: hills, blowing snow, frost placement, drops.
- Rain and the game's weather are built and checked offline only. `WX` in `Weather.lua` reads `C_Weather.GetCurrentWeather()` and `WEATHER_CHANGED`; the call, its type numbers (`WX.TYPES`, inferred) and the scale of its strength are not yet confirmed in the client. `WX.Wanted` decides between mode, game weather and zone; `R` draws the rain; `clearing` is the effect while rain or reported snow fades out. `EB` draws the embers on ash.
- The edge sheets and the snow ball were drawn by a script kept outside this repository; the drop sheets come from the maintainer's rain-on-glass tool.
- **Next:** dynamic metallic floral flourishes and decorative border system (see `NEXT_STEPS.md`).
- Backlog: `NEXT_STEPS.md`.

## Facts

- Commands: `/gcre`, `/grandcreator`, `/gck`, `/gcreate` (append `setup` to open the setup wizard; plus shared `/gdebug` / `/gdebug creator` / `/gdebug weather`). Saved variables: `GrandCreatorKitDB` (`themes`, `copied`, `live`, `language`, `weather`, `installed`). Licence: GPL-3.0-or-later.
- Version: `## Version` in the TOC and `ns.version` in `Core.lua`.
- Globals: `GrandCreatorKit` (`Themes()`, `Register(client)`, `Open(id)`) and `GrandCreatorKit_Click` for the addon list.

## Where things live

| File | Role |
|---|---|
| `ThemeKit.lua` | Copy; change only the master in `..\theme-kit`. Theme format, built-in themes, reading saved themes, drawing colors, the link to this addon |
| `Core.lua` | Saved themes, running addons, checks on values, theme codes |
| `Weather.lua` | Ambient snow, rain and ashes/cinders by zone and game weather: particle engine with bounding-box accumulation and shake-off |
| `Draft.lua` | The theme being edited, and live preview |
| `Widgets.lua`, `Preview.lua`, `Window.lua`, `Install.lua` | Controls, the picture, the window, and the 3-page first-run setup wizard |

- The other addons load after this one (`OptionalDeps`), call `Kit.Connect`, and must work without it: a picked theme is copied into their own settings (`themeCache`; the compass stores every value).
- Settings shared by several addons are general colors. Settings of one addon go into `compass` or `radar` and hold only what differs.
- Matching: `ThemeKit.lua` keeps one switch and theme id in the global `GrandThemeLink` and a timed copy in each addon's settings (`themeLink`); at login the newest wins. A picker must end with `Kit.Picked(id)`.
- `Preview.lua` follows the drawing rules of `GrandCompassHUD.lua` (bar, notch, XP color, ripple). Change both together.
- Settings for another addon: add its block to the format in `ThemeKit.lua`, to `ns.Clean` in `Core.lua`, and a page in `PAGES` in `Window.lua`.

## Fixed rules

- Saved themes are never lost or changed by an update. New keys are optional with a default. Old codes (`GCH-THEME:1:`, `CHUD-THEME:1:`) stay readable.
- `GrandCompassHUDDB.themes` is copied once and never written to.
- Nothing in a pasted code is run as Lua. Every value goes through `ns.Clean`.
- Other addons are changed only through `Kit.Connect`.

## Adding an addon

Copy the locale runtime first, then `ThemeKit.lua` (add the folder to `sync.py`), list it in the TOC after the locale files, add `GrandCreatorKit` to `OptionalDeps`, draw with `Kit.Palette(id, db)`, fill the picker from `Kit.Ids()` and `Kit.Label(id)`, end it with `Kit.Picked(id)`, add a "Match All Grand Addons" checkbox (`Kit.Linked`, `Kit.SetLinked`, `Kit.LinkHelp`), call `Kit.Connect`, and add it to `ns.ADDONS` in `GrandCreatorKit/Core.lua` and to `theme-kit/test.py`. Add `.pkgmeta` and `.github/workflows/release.yml` modelled on `GrandCompassHUD`.

## Release checklist

1. Update `CHANGELOG.txt` and `README.md`.
2. Run the full check and confirm saved themes and old theme codes still work.
3. When asked: run `..\publish.ps1 GrandCreatorKit <Version>` (bumps both version places, promotes `CHANGELOG.txt`, generates `RELEASE_NOTES.md`, commits, tags, pushes, and runs `.github/workflows/release.yml` for GitHub Release + CurseForge once `CF_API_TOKEN` is set via `..\publish.ps1 -SetCurseToken`).
