# CLAUDE.md: Grand Creator Kit

The theme maker of the Grand addons for World of Warcraft Forever (Interface 16001). It is the only place where themes are made, edited, imported and exported. Every other Grand addon has a theme picker only.

## Where you are, and where builds go

| What | Where |
|---|---|
| Source (edit and commit here) | This folder: the whole addon, at the root |
| Deploy script | `..\deploy.ps1`, one folder above this one. It is not part of this repository |
| Game folder (build output) | The `-AddOns` default inside `..\deploy.ps1` |
| Zip builds | Written next to `..\deploy.ps1` |

Do not read, write or run git in the game's `Interface\AddOns` folder; deploying with the script is the only contact with it. It holds deployed copies, which the next deploy overwrites. `Interface\AddOns\...` paths inside Lua and TOC files are the game client's runtime paths; keep them.

When you give the user a command to run, start the block with `cd` to the full path of the folder it runs in (here `cd D:\dev\mods\wowf\GrandCreatorKit`), so it can be pasted from anywhere.

Run from this folder, in PowerShell, when the user asks for a deploy or an in-game test:

```powershell
# cd: go to the folder the script path is relative to
cd D:\dev\mods\wowf\GrandCreatorKit
# -ExecutionPolicy Bypass: lets this unsigned script run, for this one process only
# -File: the script to run; what follows goes to the script
# -DryRun: list what would be copied and removed, and change nothing
powershell -ExecutionPolicy Bypass -File ..\deploy.ps1 GrandCreatorKit -DryRun
# no switch: copy into the game, then write a timestamped zip
powershell -ExecutionPolicy Bypass -File ..\deploy.ps1 GrandCreatorKit
```

- `-Clean` deletes this addon's game folders and copies everything fresh, discarding edits made there. Use it only when the user asks.
- `-ZipOnly` packages without touching the game folder. `-NoZip` deploys without packaging.
- If the script reports newer files in the game folder, stop and show the user. `-Force` overwrites them.
- A Lua change needs `/reload`. A new file or a TOC change needs a full client restart.

## Facts

- Slash commands: `/gcreator`, `/gck`. Saved variables: `GrandCreatorKitDB` (`themes`, `copied`, `live`, `language`). Licence: GPL-3.0-or-later (`LICENSE`).
- Version: `## Version` in `GrandCreatorKit.toc` and `ns.version` in `Core.lua`; history in `CHANGELOG.txt`.
- One global table, `GrandCreatorKit` (`Themes()`, `Register(client)`, `Open(id)`), and `GrandCreatorKit_Click` for the addon list.

## How it fits together

| File | Role |
|---|---|
| `ThemeKit.lua` | Shared with every Grand addon: the theme format, built-in themes, reading saved themes, drawing colors, the link to this addon. The master copy is `..\theme-kit\ThemeKit.lua`; change that one and run `python ..\theme-kit\sync.py` |
| `Core.lua` | Saved themes, running addons, checks on values, theme codes |
| `Draft.lua` | The theme being edited, and live preview |
| `Widgets.lua`, `Preview.lua`, `Window.lua` | Controls, the picture, the window |

- The other addons load after this one (`OptionalDeps`) and call `Kit.Connect`. They must work without this addon: a picked theme is copied into their own saved settings (`themeCache`; the compass stores every value).
- Settings that several addons share are general colors of the theme. Settings of one addon go into `compass` or `radar` and hold only what differs from the general colors.
- Matching: `ThemeKit.lua` keeps one switch and one theme id for all running addons in the global `GrandThemeLink`, and a copy with a time in each addon's settings (`themeLink`); at login the newest wins. No addon leads. An addon's picker must end with `Kit.Picked(id)`.
- `Preview.lua` follows the drawing rules of `GrandCompassHUD.lua` (bar, notch, XP color, ripple). When those change, change both.
- To give another addon settings of its own: add its block to the theme format in `ThemeKit.lua`, to `ns.Clean` in `Core.lua`, and a page in `PAGES` in `Window.lua`.

## Fixed rules

- Saved themes are never lost or changed by an update. New theme keys are optional and have a default. Old codes (`GCH-THEME:1:`, `CHUD-THEME:1:`) stay readable.
- The themes saved in Grand Compass HUD (`GrandCompassHUDDB.themes`) are copied once and never written to.
- Nothing in a pasted code is run as Lua. Every value goes through `ns.Clean`.
- Change only this addon. Other addons are changed only through `Kit.Connect`.
- Do not taint the game's UI or assign to client globals. Lua 5.1 only.
- Do not push, tag or publish unless the user asks.

## Full deploy

`full-deploy.ps1` (double-click `full-deploy.cmd`) pushes `main` when everything is committed, deploys into the game, writes a new zip beside `..\deploy.ps1` and deletes this addon's older zips there. It takes `-DryRun` and `-Clean`. Because it pushes, run it only when the user asks for a full deploy.

## Testing and writing

- After a change run `python ..\theme-kit\test.py` (needs `pip install lupa`). It loads all six addons into a stubbed client and checks themes, preview, saving, codes and every control of the window. In-game behavior is verified by the author; say what was not verified.
- Public text is plain and factual, with no emojis or marketing tone.

## Release checklist

1. Bump `## Version` in `GrandCreatorKit.toc` and `ns.version` in `Core.lua`.
2. Update `CHANGELOG.txt`, `RELEASE_NOTES.md`, `README.md` and `CURSEFORGE.md`.
3. Run `python ..\theme-kit\test.py` and `python ..\locale-kit\locales.py check GrandCreatorKit --strict`. Both must pass.
4. Confirm saved themes and old theme codes still work.
5. Commit, confirm `git status --short` is clean, then build the zip with `..\deploy.ps1 GrandCreatorKit -ZipOnly`.
6. Push, tag and publish only when the user asks. Pushing a tag runs `.github/workflows/release.yml`, which builds with `.pkgmeta`. `RELEASE_NOTES.md` is the release body. The CurseForge upload needs a project ID in the TOC (`## X-Curse-Project-ID`) and the `CF_API_TOKEN` secret; neither is set yet. `CURSEFORGE.md` is the master copy of the project page; paste it into CurseForge by hand.

## Working with the user

- The user tests in game and reports back. Say plainly what was and was not verified.
- Be direct and realistic. No flattery. Group questions as a bulleted list at the end of a message.
- When explaining multi-step work or command-line steps, explain why each step is taken, and explain flags.

## Localization (standing rule)

Every text a player sees is translated. Do this for each new or changed feature without being asked; a feature is not finished until it is done.

1. Never put plain English in the UI, chat replies, tooltips, alerts, menus, setup tour or key binding names. Use `L["English text"]`, `LocText` for text set once on a widget, and `LocKey("English text")` for text kept in a table.
2. Use whole sentences with `%s`/`%d` in one key. Never join translated pieces. Text kept in tables at load time is translated when it is shown.
3. Set fonts through `LocFont`/`LocaleFont`, never a bare `SetFont`, so Chinese, Korean and Russian letters appear.
4. In the same change, write the translation in every file in `Locales\`, matching the terms already used there. When an English text changes, its key changes in every language. When a text goes away, remove its key.
5. Changing the language must update the new text without a reload, and long translations must fit the control.
6. Check from the folder above this one: `python locale-kit\locales.py check GrandCreatorKit --strict`. It must report no problems. Rules, fixed terms and steps for new languages are in `..\locale-kit` (`README.md`, `GLOSSARY.md`, `TRANSLATE.md`), which is not part of this repository. A new helper that translates its own arguments goes into `..\locale-kit\projects\GrandCreatorKit.json`.
7. Errors, logs and debug output meant for the author stay in English.
