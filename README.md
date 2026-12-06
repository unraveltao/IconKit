# IconKit

IconKit is a Windows folder-icon preview and apply tool for PowerShell 5.1.
It bundles a command-line interface, a WPF UI, offline themes, and an optional
AI skill. This repository is public source preview material for v0.2; Explorer
appearance and Windows integration may require a separate manual check.

No installer or administrator package is required. IconKit does not add
services, drivers, registry settings, file-type associations, Explorer context
menus, Quick Access entries, or app shortcuts.

## Quick start

Open Windows PowerShell 5.1 in the repository root. Choose a new writable
test location outside your Windows user profile and system directories. Pick
a drive that exists on your PC; the example path below is not required.

```powershell
$demo = 'D:\IconKit-Demo'
if (Test-Path -LiteralPath $demo) { throw 'Choose a new demo folder.' }
$target = Join-Path $demo 'Projects'
$state = Join-Path $demo 'IconKit-state'
$icon = '.\resources\themes\ui-light-gray\icons\folder.svg'
New-Item -ItemType Directory -Path $target | Out-Null
```

Preview and apply the same folder; press F5 in Explorer if the icon does not
refresh immediately.

```powershell
.\cli\iconkit.ps1 set $target --icon $icon --color '#D1D5DB' --state $state --dry-run --json
.\cli\iconkit.ps1 set $target --icon $icon --color '#D1D5DB' --state $state --json
```

A preview does not change the target folder or create rollback state. Image
conversion may still populate the ignored local resources/generated/ cache.

```powershell
.\cli\iconkit.ps1 undo $target --state $state --json
```

Keep the state directory until you no longer need rollback. Undo reverses one
apply; restore returns to the first available backup. Use the same state path
each time.

## Windows UI

Launch the WPF UI:

```powershell
powershell.exe -NoProfile -STA `
  -File .\ui\IconKit.UI.ps1
```

Choose a folder, select a row to compare current and proposed icons, then check
the folders you want to change. **Apply** asks for confirmation before changing
checked folders. **Undo** reverses the latest UI application.

The moon/sun button switches between light and dark. The globe switches between
English and Simplified Chinese. Neither changes the folder-icon theme or
selected targets.

The CLI was tested on Windows; independent desktop validation of the full GUI
apply/undo round trip is not complete. This is a source preview, not a release.

## Custom images

`set` applies an icon to one folder:

```powershell
.\cli\iconkit.ps1 set $target `
  --icon .\art\folder.png `
  --dry-run --json

.\cli\iconkit.ps1 set $target `
  --icon .\art\folder.png `
  --state $state --custom --json
```

Supported custom inputs are PNG, SVG, and ICO. PNG input is converted to a
multi-size ICO and the source PNG is not changed. PNGs must be at most 20 MiB,
8192 pixels per side, and 32 million pixels total. Use `--custom` for SVG or ICO
so it is protected from later theme changes. Add `--force` only when you
intend to replace an existing personalized or custom icon.

## Safety and rollback

- Refuses drive roots, protected system folders, reparse points, and real user
  folders unless an override is explicitly supplied.
- Applies only to immediate subfolders unless `--recursive` is selected.
- Skips personalized icons and folders marked custom unless `--force` is used.
- Backs up original `desktop.ini` bytes and attributes before the first write.
- Stores a pre-apply snapshot for undo history.
- Preserves `[.ShellClassInfo]` sections and keys other than IconKit's icon keys.
- Copies an applied icon into the folder by default.
- The CLI writes only icon metadata and folder-local icon files; it does not
  change system-wide settings or file-type associations.

Preview with `--dry-run` before applying. Keep state backups until rollback is
complete. `undo` removes one apply-history layer per call; `restore` uses the
first/original backup.

## CLI reference

| Command | Purpose |
| --- | --- |
| `fetch <prefix/name>` | Download and validate an Iconify icon |
| `import <file.svg>` | Validate and import a local SVG |
| `inspect <file>` | Inspect SVG or ICO metadata |
| `convert <file>` | Convert SVG or PNG to a multi-size ICO |
| `set <folder>` | Apply one custom icon with backup |
| `apply <root> --theme <name>` | Apply one bundled theme to matching subfolders |
| `undo <folder...>` | Restore state from the latest apply snapshot |
| `restore <folder...>` | Restore the first/original backup |
| `list` / `search` | Inspect the local icon library |

All commands support `--help`. Exit codes: `0` success, `2` usage, `3`
validation, `4` safety refusal, `5` I/O, `6` network, and `7` render.

## Offline themes

The following themes are bundled and do not require a network fetch:

- `catppuccin-mocha`
- `phosphor-duotone`
- `phosphor-regular-mono`
- `material-outlined` (file-type theme, preview-only — see below)

Theme rules match folder names with PowerShell `-like` patterns. The first
matching rule wins; unmatched folders remain unchanged. Preview a bundled theme
before apply:

```powershell
.\cli\iconkit.ps1 apply $demo `
  --theme catppuccin-mocha `
  --dry-run --json
```

### Material Outlined file types

`material-outlined` is an offline theme that maps the agreed default file
extensions (`.md`, `.txt`, `.pdf`, `.jpg`, `.png`, `.mp3`, `.m4a`, `.wav`,
`.mp4`, `.zip`) to curated Material Symbols Outlined icons (weight 400). Its
SVGs and Apache-2.0 notices ship with the theme, so no fetch is needed.

```powershell
.\cli\iconkit.ps1 theme validate material-outlined --json
.\cli\iconkit.ps1 theme preview material-outlined --sizes 16,32 --out <dir> --json
.\cli\iconkit.ps1 theme preview material-outlined --ext .zip --query archive --json
```

`theme validate` checks the theme JSON and every referenced SVG and reports
problems as JSON. `theme preview` renders 16/32 px PNGs, a `manifest.json` and
an offline `index.html` contact sheet under `--out`. Both accept a bundled
theme name or a path to your own theme JSON, so people and agents use the same
workflow. See `resources/themes/README.md` for the file-type theme format.

This release is preview/config only: it does not apply file-type icons, change
associations or the registry, or publish anything. File-type Apply and batch
Undo are planned separately. Explorer appearance still needs a human check.

Provenance: `@material-symbols/svg-400@0.50.0` (`outlined/`) plus one icon via
Iconify; the full Apache-2.0 text and per-file sources ship in
`resources/themes/material-outlined/`. See `THIRD_PARTY_NOTICES.md`.

## Source preview limitations

- The SVG renderer is intentionally limited: no CSS or `<style>`, text, images,
  `<use>`, transforms, gradients, filters, or masks.
- The CLI cannot judge Windows Explorer rendering; a human must inspect the
  actual desktop appearance.
- The WPF UI and CLI integration may be exercised by source tests, but UI
  behavior and Explorer visuals remain subject to manual confirmation.
- This preview has no installer, MCP server, cloud sync, database,
  cross-platform build, or file-type/context-menu integration.
- `list` and `search` are local library conveniences, not required by the
  preview workflow.

## Source and test commands

Run the offline CLI test script:

```powershell
powershell.exe -NoProfile -STA -File .\tests\run-tests.ps1 -Offline
```

Run the WPF source self-test:

```powershell
powershell.exe -NoProfile -STA `
  -File .\tests\run-ui-selftest.ps1 -TestRoot (Join-Path $demo "WpfTest")
```

Use a new test directory outside the user profile; otherwise default path protection may refuse test operations. Automated tests do not replace an Explorer visual check.

## License and attribution

Project code is MIT licensed; see `LICENSE`.

Bundled Lucide artwork is used under ISC. Bundled Phosphor artwork is used
under MIT. Bundled Material Symbols artwork is used under Apache-2.0 (license
text ships in `resources/themes/material-outlined/LICENSE`). Required notices
and the complete attribution list are in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
