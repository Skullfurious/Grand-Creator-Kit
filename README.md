# Grand Creator Kit

**The theme maker for the Grand addons on World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`).**

Grand Creator Kit makes themes for **Grand Compass HUD**, **Grand Navigator**, **Grand Notifier**, **Grand Radar** and **Grand Spotlight**. Each of those has a theme picker and the same 24 built-in themes. This addon is where you make your own. The others work without it.

---

## Highlights

- **One theme for every addon** — Set the background, accent, text, font and opacity once. Each addon takes the colors it needs.
- **Live preview** — Your addons show the changes while you edit and go back to their own themes when you close the window. A picture in the window shows the compass bar, the XP window, an alert and the radar, also for addons you do not have.
- **Compass and radar settings** — Size, layout, markers, icons and experience colors of the compass bar, and every single color of the bar and the radar. They follow the general colors until you change one; **Auto** makes them follow again.
- **Match All Grand Addons** — One switch shared by every Grand addon you have. While it is on, a theme picked in any of them is picked in all. No addon leads, and it works without this addon too.
- **Sharing** — Export a theme as one line of text, and import the ones others send you. Codes from Grand Compass HUD work as well.
- **Languages** — English, German, Spanish, French, Korean, Brazilian Portuguese, Russian, Simplified and Traditional Chinese.

---

## Installation & Access

1. Copy `GrandCreatorKit` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Creator Kit** on the character select screen's AddOns list.
3. Open it with `/gcre` or `/grandcreator`, from the Addon Compartment menu, or with the create button beside any Grand addon's theme picker. Run `/gdebug` for a concise status of every installed Grand addon (`/gdebug creator` for Creator Kit details).

## Making a theme

1. Pick a theme at the left and press **Copy**, or change a built-in theme and save it under a new name.
2. Change it in the middle. Tick **Live Preview In The Game** to see it on your addons.
3. Press **Save**, then **Use** beside an addon, or **Use In All**.

---

## What a Theme Holds

| Page | Used by |
|---|---|
| General: colors, background opacity, font, flat text | All five addons |
| Compass Layout, Compass Colors | Grand Compass HUD |
| Radar Colors | Grand Radar |

A page for an addon you do not have says so. Its settings are saved all the same, so a theme you share is complete.

---

## Your Existing Themes

- Themes saved in Grand Compass HUD are copied the first time both addons run. The originals stay where they are.
- If you remove Grand Creator Kit, your addons keep the theme they are using.
- Fonts are not part of a theme code, because they may not exist on another computer.

---

## Architecture

| File | Role |
|---|---|
| `ThemeKit.lua` | Shared with every Grand addon: built-in themes, the theme format, matching, the link to this addon |
| `Core.lua` | Saved themes, running addons, checks on values, theme codes |
| `Draft.lua` | The theme being edited and the live preview |
| `Widgets.lua` | Controls |
| `Preview.lua` | The picture in the window |
| `Window.lua` | The window, slash commands and the options page |
| `Locales/` | Language choice and one translation file per language |

---

## Status

Version `0.1.0` (early release). Tested against an offline Lua harness with all six addons loaded; in-game validation is ongoing.

License: GPL-3.0-or-later.
