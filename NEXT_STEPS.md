# Next steps: Grand Creator Kit

Ordered. The item being worked on is under "Next" in `AGENTS.md`; when it is done, move the first one here up.

- **Animated scrolling scanlines across all Grand addons (`ThemeKit.lua`):** add a single shared zero-allocation drift driver to `Kit.ApplyScanlines` matching `GrandCompassHUD`'s scrolling scanlines so `GrandNotifier` (panels + popup alerts), `GrandSpotlight`, `GrandRadar`, `GrandNavigator`, and `GrandCreatorKit` all animate smoothly (skipping hidden frames).
- Dynamic metallic floral flourishes and decorative border system: toggleable, separately colorable metallic accents with sharp separators and looping border bases adaptable to any frame size, potentially paired with an offline generator tool to export tiled or nine-slice metallic TGA elements.

## To test in game (maintainer)

- Make, edit, rename, export, import and delete a theme; see it live on each addon.
- "Match All Grand Addons" follows a theme picked in any addon, also after a relog.
- Themes from Compass HUD are copied once. The window fits in every language.
