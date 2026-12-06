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
| `material-outlined.json` | filetype | Curated Material Symbols Outlined icons for file extensions + folder states; preview-only, icons bundled in `material-outlined/icons/` |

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

## File-type themes (`kind: "filetype"`)

A second theme kind maps **file extensions** to icons instead of folder names.
It uses the same plain-JSON format, the same icon resolution rules, and the same
`theme validate` / `theme preview` commands. `material-outlined.json` is the
reference implementation and the supplied example.

```json
{
  "schemaVersion": 1,
  "id": "my-file-icons",
  "kind": "filetype",
  "name": "My file icons",
  "extensions": {
    ".md":  { "icon": "icons/description.svg", "label": "Markdown" },
    ".zip": { "icon": "icons/folder_zip.svg",  "label": "ZIP archive" }
  },
  "directories": {
    "closed": { "icon": "icons/folder.svg",      "label": "Folder (closed)" },
    "open":   { "icon": "icons/folder_open.svg", "label": "Folder (open)" }
  }
}
```

- `extensions` keys must look like `.ext` (lowercase). Each value takes `icon`
  (same resolution as folder rules: `prefix/name` library id, absolute path, or
  path relative to the theme's asset directory) and an optional `label` and
  `color` (`#RRGGBB`).
- `directories` is optional and reserves icons for folder states; it is ignored
  by folder-name `apply`.
- File-type themes are **preview-only** in this release: `apply` does not
  consume `extensions`/`directories` yet. Validate and preview them with:

```
iconkit.ps1 theme validate material-outlined --json
iconkit.ps1 theme preview  material-outlined --sizes 16,32 --out <dir> --json
iconkit.ps1 theme preview  material-outlined --ext .zip --query archive --json
```

`theme validate` checks the schema, resolves every icon, and runs the SVG/ICO
safety validation on each referenced file; it exits 3 with a JSON `errors`
list when the theme is not usable. `theme preview` renders each referenced SVG
at the requested sizes (default 16 and 32 px), writes `manifest.json` and an
offline `index.html` contact sheet under `--out`, and supports `--ext` and
`--query` filters for searching the catalog. Both commands accept a bundled
theme name or a path to any theme JSON, so a human or an agent can add, edit,
validate, and preview a custom theme with the same documented workflow.
