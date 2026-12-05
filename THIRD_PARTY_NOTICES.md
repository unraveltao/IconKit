# Third-party notices

This file covers bundled third-party artwork. The project license is MIT
(`LICENSE`); this notice is separate and must ship with any distribution.

## Lucide - `folder` and the Catppuccin Mocha theme set

Bundled files:

- `resources/samples/lucide-folder.svg` (source: `https://api.iconify.design/lucide/folder.svg`)
- `resources/samples/lucide-folder.ico` (derived from the SVG)
- `resources/themes/catppuccin-mocha/icons/*.svg` (folder-kanban, briefcase,
  library, images, inbox), recolored at conversion time
- Any `.iconkit.icon.ico` copied into a folder by this repository's examples

License: ISC. Source license:
`https://github.com/lucide-icons/lucide/blob/main/LICENSE` (retrieved 2026-12-04).

```
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

Note: Lucide's `LICENSE` also carries an MIT notice for a listed set of icons
derived from Feather. The icon distributed here, `folder`, is **not** in that
list, so only the ISC notice applies to the bundled asset. If other Lucide icons
from that list are added later, include the MIT notice for them as well.

## Phosphor Duotone - theme set

Bundled files (Phosphor Icons, MIT):

- `resources/themes/phosphor-duotone/icons/folder-simple-star-duotone.svg` (
  `https://api.iconify.design/ph/folder-simple-star-duotone.svg`)
- `.../briefcase-duotone.svg` (`https://api.iconify.design/ph/briefcase-duotone.svg`)
- `.../books-duotone.svg` (`https://api.iconify.design/ph/books-duotone.svg`)
- `.../images-duotone.svg` (`https://api.iconify.design/ph/images-duotone.svg`)
- `.../tray-duotone.svg` (`https://api.iconify.design/ph/tray-duotone.svg`)

License: MIT. Upstream license verified 2026-12-05 at
`https://github.com/phosphor-icons/core/blob/main/LICENSE` (SHA-256
`b5b1f1da112d18ea2147decfd48ddc1bf2b5aeb6c265381579340e95b15a2bb2`).

```
MIT License

Copyright (c) 2023 Phosphor Icons

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Phosphor Regular (mono) - theme set

Bundled files (Phosphor Icons, MIT; same license and notice as above):

- `resources/themes/phosphor-regular-mono/icons/folder-simple-star.svg` (
  `https://raw.githubusercontent.com/phosphor-icons/core/main/assets/regular/folder-simple-star.svg`)
- `.../briefcase.svg` (`.../assets/regular/briefcase.svg`)
- `.../books.svg` (`.../assets/regular/books.svg`)
- `.../images.svg` (`.../assets/regular/images.svg`)
- `.../tray.svg` (`.../assets/regular/tray.svg`)

These are the upstream regular weight; no opacity or duotone layer is present.

System-folder trial icons (same Phosphor MIT license):

- `resources/themes/phosphor-regular-mono/system-icons/monitor.svg`
  (`.../assets/regular/monitor.svg`)
- `.../file-text.svg`, `.../download-simple.svg`, `.../music-notes.svg`,
  `.../film-strip.svg`, and a copy of `images.svg`

No other icon sets are bundled. Material Symbols, Fluent, Catppuccin and Simple
Icons are source-list entries only. Papirus, Dashboard Icons and SVG Repo are not
verified and must stay out of any distribution.
