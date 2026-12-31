# Next steps: Grand Creator Kit

Ordered. The item being worked on is under "Next" in `AGENTS.md`; when it is done, move the first one here up.

- **Fix scanline scroll speed mismatch & subpixel flicker (`ThemeKit.lua` / `GrandCompassHUD`):** verify `GrandCompassHUD`'s exact pixel scroll speed vs `ThemeKit.lua` `scanlineSpeed` (Notifier and other addons currently scroll noticeably faster than Compass HUD) and unify the default speed to match Compass HUD 1:1; fix scanline subpixel flicker and stairstepping across all addons (especially noticeable on `GrandRadar` as shimmering/overlapping scanline flicker) by snapping scanline line positions and heights to physical pixels (`SetSnapToPixelGrid` / `SetTexelSnappingBias` when available, plus physical-pixel Y snapping via effective scale) and verifying there are no double scanline layers or `maskScanlines()` conflicts on `GrandRadar`.
- **True hit-driven snow dunes, wind gusts & swirling faster flakes (`Weather.lua`):** replace uniform flat cross-surface snow spreading with local hit-driven accumulation and angle-of-repose slumping so snow builds only where flakes land and piles into organic snow dunes/hills; add periodic wind gusts and random swirling faster-falling flakes.
- **Fix external UI detection (Action Bars, Flare UI Chat/Quests/Damage Meter/Minimap, Player/Target/Focus HUDs):** restore Action Bar detection (investigate why buttons stopped catching snow), target Flare UI's outer Chat container instead of inner `ChatFrame1` below tabs, and accurately support Flare UI Quests, Damage Meter, Minimap, Player portrait/health/resource frame, and Focus frame without re-introducing ghost boxes.
- **High-quality optional screen-glass melt & drip droplets (`Weather.lua`):** make screen-glass snowdrop melt/drip effects optional and rare with dedicated high-quality droplet and fading streak visuals.
- **First-run Weather prompt & optional Snow in Towns (`Weather.lua` / `Window.lua`):** add a one-time first-run popup in Grand Creator Kit asking whether the player wants snow effects in towns; replace any blanket December/January snow-everywhere behavior with an explicit optional "Snow in Towns" setting.
- Dynamic metallic floral flourishes and decorative border system: toggleable, separately colorable metallic accents with sharp separators and looping border bases adaptable to any frame size, potentially paired with an offline generator tool to export tiled or nine-slice metallic TGA elements.

## To test in game (maintainer)

- Make, edit, rename, export, import and delete a theme; see it live on each addon.
- "Match All Grand Addons" follows a theme picked in any addon, also after a relog.
- Themes from Compass HUD are copied once. The window fits in every language.
