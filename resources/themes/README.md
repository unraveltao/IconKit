# Themes

Themes are plain JSON. `apply` evaluates rules top to bottom and uses the first
match on the folder name (`-like` glob). A rule may carry an `icon`, a `color`,
and free-form intent fields (`semantic`, `style`, `note`).

```json
{
  "schemaVersion": 1,
  "id": "semantic-basic",
  "kind": "semantic",
  "name": "Semantic: common folders",
  "rules": [
    { "match": "*Docs*", "icon": "lucide/folder", "color": "#4C8BF5" }
  ]
}
```

## Precedence

1. **Custom override** - the folder has `.iconkit.json` with `"custom": true`.
2. **Personalized icon** - `desktop.ini` has an `IconResource`/`IconFile` that
   IconKit did not write (no marker).
3. **Theme rule** - first match wins.

Batch `apply` skips (1) and (2) unless `--force` is passed. This prevents a batch
theme from replacing a hand-picked icon.

## Files

| File | Kind | Purpose |
| --- | --- | --- |
| `style.json` | style | Catch-all base look (V0.1 uses the single verified Lucide icon) |
| `catppuccin-mocha.json` | semantic | First usable set: Projects / Workspace / Library / Assets / Inbox in Catppuccin Mocha colors; icons bundled in `catppuccin-mocha/icons/` |
| `phosphor-duotone.json` | semantic | Second set: same five folders and same Mocha colors, official Phosphor **Duotone** icons (MIT) bundled in `phosphor-duotone/icons/` |
| `phosphor-regular-mono.json` | semantic | Same five folders, official Phosphor **Regular** icons, one gray `#D1D5DB`; bundled in `phosphor-regular-mono/icons/` |
| `semantic.json` | semantic | Common folder names -> intent/color |
| `custom-override.json` | custom-override | Example of the precedence rule |

Colors are applied to `currentColor` strokes at conversion time. An `icon` that
is not a source id or an absolute path is resolved **relative to the theme
file's asset directory** (`themes/<id>/`), so a theme can bundle its SVGs and
work offline. `catppuccin-mocha.json`, `phosphor-duotone.json` and
`phosphor-regular-mono.json` use this: `icons/*.svg` live beside them. Duotone
icons keep their secondary fill at `opacity=".2"` in the ICO (alpha ~51), by
design. The mono theme uses the upstream Regular weight (no opacity) and one
gray for every rule; do not remove the Duotone layer to imitate it.
Source-listed ids such as `lucide/folder` still require the icon to be in
`resources/library/` (run `fetch` first).
