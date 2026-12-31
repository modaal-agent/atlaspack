# atlaspack

Sprite-atlas packer and validator for SpriteKit projects.

It does four things: packs a directory of PNGs into pages and their name maps,
converts another packer's output onto the same contract, validates committed
artifacts against that contract and against the artwork they came from, and
generates the Swift enum that names every sprite.

```sh
atlaspack pack Art/Backgrounds --out Resources/Atlases
atlaspack verify Resources/Atlases --sources Art/Backgrounds
```

## The contract is the point

The real deliverable is not this tool — it is the **name map format**. One JSON
file per page, sitting next to the page, a subset of the TexturePacker
JSON (hash) format that free-tex-packer and Aseprite also emit:

```json
{
  "frames": {
    "cbg_big_r": {
      "frame": { "x": 1601, "y": 3537, "w": 44, "h": 380 },
      "rotated": true,
      "trimmed": false,
      "spriteSourceSize": { "x": 0, "y": 0, "w": 44, "h": 380 },
      "sourceSize": { "w": 44, "h": 380 }
    }
  },
  "meta": {
    "app": "atlaspack",
    "version": "1.1",
    "image": "Backgrounds.1.pvr.lzfse",
    "format": "RGBA8888",
    "size": { "w": 4056, "h": 3848 },
    "scale": "1",
    "modaal": {
      "atlas": "Backgrounds",
      "page": 1,
      "premultiplied": true,
      "colorSpace": "sRGB",
      "sourceDigest": "sha256:…"
    }
  }
}
```

Because the format is fixed and tool-agnostic, the packer is a reversible
choice: a licensed TexturePacker, this tool, or an OSS packer all produce
something the loader reads without knowing which ran.

### The one rule everything turns on

For `rotated: true`, `frame.w`/`frame.h` stay in **source** orientation while
the sprite occupies the **transposed** rect on the page:

```
sheet rect = rotated ? (x, y, w: frame.h, h: frame.w)
                     : (x, y, w: frame.w, h: frame.h)
```

Read it the other way and a perfectly good 136-sprite export reports 17
overlapping pairs and 2 frames past the page edge. That happened; the export
was fine and the checker was wrong. Every bounds, overlap and coverage
computation in this codebase goes through one `sheetRect` property so there is
exactly one place to get it right, and it is pinned by a test using the real
measured frame.

### Rules worth knowing

| Rule | Why |
| --- | --- |
| Names normalize to extensionless; both forms accepted | TexturePacker's `trimSpriteNames` is **off** by default, so requiring extensionless would reject its own default output. |
| Rotation and trimming are **supported** | Both are real space wins, and the loader vends a configured node rather than a bare texture so callers never learn a sprite was rotated. |
| Identical rects are legal; partial overlap is an error | `autoAliasEnabled` defaults on and collapses duplicate sprites onto one rect under several names. |
| Unknown `meta`/frame keys ignored; unknown `meta.modaal` keys an error | Producers stamp their own extras. `meta.modaal` is ours, so a typo in it is a real mistake. |
| `pivot` is **known**, never ignored; its y origin is the **top** | Enabling *Write pivot points* adds `pivot` to every frame. A non-default pivot that is silently dropped misplaces the sprite by its own size, in a map that passes every other check. `pivot.y` is measured from the top, like every other coordinate in this format, so an anchor is `(x, 1 - y)` — but no consumer applies one yet, so a non-default pivot is refused by name rather than honoured. |
| Pages are premultiplied, and it is checked in the **pixels** | Consumers composite raw page bytes as premultiplied and never premultiply on their own. The header flag is a claim; `r,g,b <= a` is arithmetic that premultiplying cannot violate. |
| `version` is `1.1` for a map whose page is packed, `1.0` for any other | [Packed pages](#how-the-pages-are-stored) are what 1.1 adds. A consumer of 1.0 goes on reading every atlas without them. |
| Pages are numbered from 1, names unique across all of them | An atlas is an ordered set of `(page, map)` pairs. |

## Subcommands

| | What it does |
| --- | --- |
| `pack` | Sprites → pages + maps + name enum, as many pages as the artwork needs. `--rotate` and `--trim` make them smaller. |
| `convert` | Another packer's PNG + JSON (or a legacy APPL plist) → premultiplied page + contract map, one call per page. |
| `verify` | Checks artifacts against the contract, and with `--sources` against the artwork. Exits non-zero on error. |
| `names` | Emits `enum <Atlas>Sprite: String, CaseIterable` for all pages of an atlas. `--check` reports drift without writing; it compares the enum declaration and skips the generated `//` comment header. |

`atlaspack <subcommand> --help` lists what each one takes.

`verify` and `names` take maps or directories. A directory stands for every
atlas in it, and the map of one page for its whole atlas: `verify
Atlases/Backgrounds.1.json` checks every page of `Backgrounds`. `--sources` is
the artwork of one atlas; given with several, it is compared with the atlas that
has the directory's name.

`pack` and `convert` need macOS — they decode images through ImageIO.
**`verify` and `names` run anywhere**, which is what lets CI catch drift on a
machine that could never pack.

### Atlases of several pages

A page is at most 4096 pixels on a side (`--max-size`), which is 64 MiB decoded.
Artwork that needs more goes onto further pages, `<Atlas>.2.pvr.lzfse`,
`<Atlas>.3.pvr.lzfse`, …, each cut to the sprites on it. One enum names the
sprites of all pages, and code asks the atlas for a sprite without knowing its
page.

All pages of an atlas load together, so the split into atlases is still the
decision about memory: pack artwork that is never on screen at the same time as
separate atlases. `--max-pages 1` makes `pack` fail when an atlas outgrows a
page, for projects that want to hear of it.

`pack` removes the pages of an earlier run that the atlas no longer has. A
loader counts pages up from 1 and would load them with the new ones.

### Padding, rotation and trimming

| Option | Default | What it does |
| --- | --- | --- |
| `--padding <n>` | 2 | Keeps `n` pixels between sprites. At least twice `--extrude`. |
| `--extrude <n>` | 1 | Repeats the edge pixels of each sprite `n` times into the padding. A sprite that is drawn scaled or between two pixels then takes its own colour at the edge, and not that of a neighbour. |
| `--border <n>` | 1 | Keeps `n` pixels between the sprites and the page's edge. At least `--extrude`. |
| `--rotate` | off | Lays a sprite on its side, a quarter turn clockwise, where that makes a page smaller. |
| `--trim` | off | Leaves out the transparent margin of each sprite and records its place in the drawing. One transparent pixel stays on each side that has a margin, so the edge stays as soft as it was drawn. |

Rotation and trimming need a loader that undoes them, which is why they are off
by default. A node that shows the sprite can turn it and put it in its place. A
texture cut out of the page can do neither, so an atlas whose sprites a game
uses as plain textures, such as the frames of an animation, stays without both.

That makes them a property of the atlas. An atlas keeps its options in
`atlaspack.json`, beside its artwork:

```json
{ "rotate": true, "trim": true, "padding": 4 }
```

The file takes `max-size`, `max-pages`, `padding`, `extrude`, `border`, `rotate`,
`trim` and `compression`; an option on the command line comes before the one in
the file. `verify --sources` reads `max-size` from it, and reports a changed file
like a changed drawing, because the pages have to be packed again.

What they save depends on the artwork, and is memory: the pixels of a
transparent margin take next to nothing in a packed file. The sprites of a game
with 60 scenes, 3,932 in number, one atlas per scene:

| | Pages | Decoded |
| --- | ---: | ---: |
| `pack` | 90 | 3,485 MiB |
| `pack --rotate` | 88 | 3,435 MiB |
| `pack --trim` | 84 | 3,208 MiB |
| `pack --rotate --trim` | 83 | 3,139 MiB |

### How the pages are stored

A page is a PVR v3 container: a header, then the pixels, premultiplied sRGB, top
row first. `--compression`, or `compression` in `atlaspack.json`, says what the
pixels are and whether the page is packed. The sizes are those of the files, for
the 60 scenes above, which are flat drawings, and for 720 sprites of painted art:

| `--compression` | The page | Flat, 90 pages | Painted, 18 pages |
| --- | --- | ---: | ---: |
| `lzfse`, the default | `<Atlas>.<n>.pvr.lzfse`: RGBA pixels, packed with LZFSE | 69 MiB | 77 MiB |
| `astc4x4` | `<Atlas>.<n>.pvr.lzfse`: ASTC blocks of 4 × 4 pixels, packed with LZFSE | 39 MiB | 34 MiB |
| `none` | `<Atlas>.<n>.pvr`: RGBA pixels | 3,485 MiB | 285 MiB |

`lzfse` keeps every pixel. `astc4x4` keeps them nearly: the painted pages come
back with a signal-to-noise ratio of 45 dB, and single pixels differ in a picture
enlarged four times. It is for painted art, whose files it halves. Whether a
page takes less memory once it is loaded depends on the loader, not on the file.

Packed pages need a loader that reads contract 1.1. So `pack` and `convert` leave
the pages plain in a directory where all of them are, and say so; `--compression
lzfse` packs them once the loader is up to date.

A packed page is one LZFSE stream, and any LZFSE tool turns it into the plain
container:

```sh
compression_tool -decode -a lzfse -i Cards.1.pvr.lzfse -o Cards.1.pvr
```

Its first block is an uncompressed one (`bvx-`, then the length as four bytes)
that holds the header and nothing else. A consumer finds the PVR header at byte 8
of the file, knows the size before it unpacks anything, and unpacks the pixels to
the place where it wants them. `verify` checks the header, the size of the pixels
and the ends of the blocks on every platform. A stream without that first block,
such as `compression_tool -encode` makes, is refused; `atlaspack convert --page
<file>.pvr --out <file>.pvr.lzfse` makes a page of the plain container.

On a page of ASTC blocks every sprite starts, with its extruded edge, at a
multiple of four pixels. No block then has pixels of two sprites, whose colours
would run into each other: over the sprites of the painted pages, the largest
error at an edge falls from 118 to 91 of 255, for 0.9% more area and files that
are 2% smaller.

The blocks come from the texture library of macOS. Its versions of iOS 18.6 to
27.3 and of macOS 26.6 make the same ones on Apple silicon, in every run, and
other ones on an Intel Mac. A team that commits its pages packs `astc4x4` atlases
on one of the two kinds.

### How sprites are placed

`pack` uses the MaxRects method of Jukka Jylänki's survey [*A Thousand Ways to
Pack the Bin*](https://github.com/juj/RectangleBinPack), which keeps the largest
free rectangles of a page and puts each sprite into the corner of one of them.
Which one is decided by a rule, and no rule is best for all artwork. So `pack`
tries four rules (least left over on the short side, on the long side, in area,
and highest on the page) with the sprites in four orders (by area, longest side,
height and width) at every page width in steps of a tenth, and keeps the
smallest page. That takes a few milliseconds for 100 sprites and two seconds for
2,000 (release build, Apple M4 Pro).

With `--rotate` it tries all of that a second time, with each sprite in the
direction the rule likes better, and keeps the turned sprites only where they
make the atlas smaller.

The search depends on the sprites' sizes and names only, so the same artwork
gives the same pages.

### Produce a subset, consume the superset

`verify`, `names` and the loader handle **everything the contract allows**,
because TexturePacker will emit it. `pack` writes less: every sprite has a rect
of its own, where the contract allows several names for one, and it never writes
a `pivot`. That asymmetry keeps this tool small without capping what a project
can ship, and the change to a licensed packer stays a change of one script.

The pages it makes, on 136 sprites of real shipped artwork:

| | Page | Coverage | Decoded |
| --- | --- | ---: | ---: |
| TexturePacker, squared, no rotation | 4096 × 4096 | 89.7% | 64.00 MiB |
| TexturePacker, rotation + trim | 4056 × 3848 | 96.4% | 59.54 MiB |
| `atlaspack pack` | 4096 × 3812 | 96.4% | 59.56 MiB |
| `atlaspack pack --rotate --trim` | 4092 × 3812 | 96.4% | 59.50 MiB |

And the area of the pages for the sprites of 273 sheets that TexturePacker
exported at any size, with the same padding and border, where its own area is 1:

| Sheets | `pack` | `pack --rotate` |
| --- | ---: | ---: |
| 113 without rotated sprites | 0.986 | 0.977 |
| 160 with rotated sprites | 1.002 | 0.985 |

## Using it

### As a package dependency

Take the package by URL, pinned to a tag, and drive it from a script:

```swift
.package(url: "https://github.com/modaal-agent/atlaspack.git", from: "0.2.0")
```

```sh
# Scripts/pack-atlases.sh — this script *is* the versioned packer config,
# replacing the un-versioned .tps files an artist would otherwise pass around.
swift run --package-path "$TOOLS" atlaspack pack Art/Backgrounds \
  --out Sources/Resources/Atlases --names-out Sources/Content
```

The pages, the maps and the generated enum are all **committed**. A fresh
checkout builds and runs with no packer present on any platform; `atlaspack` is
needed only to *change* the artwork.

### As a prebuilt binary

Each tagged release publishes a `.zip` containing a bare universal macOS
binary (arm64 + x86_64), together with the archive's SHA-256. Drop it on
`PATH` and skip the package resolution and compile — useful for a toolchain
that wants the tool available without building it. It is the same tool at the
same version, never a different implementation, so a build that pins the
package and a machine that carries the binary agree by construction.

### The TexturePacker recipe

One required setting: **data format JSON (hash)**. Then:

```sh
atlaspack convert --map sheet.json --page sheet.png \
  --out Resources/Atlases --name Backgrounds --sources Art/Backgrounds
```

An export of several pages takes one call per page, with `--page-index 1`, `2`,
…; the enum names the sprites of every page converted so far. Run `atlaspack
verify` on the directory after the last one.

Rotation on, multipack with an `{n}` placeholder, and trim mode **`Trim`** are
recommended. **Never `Crop`** — `Trim` removes the transparent margin and
records it so the sprite's authored bounds can be restored; `Crop` removes it
and records *nothing*, so sprites silently change size, asymmetrically, with no
trace in the map. Three sprites shipped 1–2 px smaller than the artist drew
them that way. `verify --sources` catches it.

## What `verify` can and cannot see

It reads **artifacts only** — maps, pages, and the sprites in `Art/<Atlas>/`.
It never reads a `.tps` or any other packer project file: a checkout frequently
will not have one, and a project file has been measured disagreeing with the
export sitting beside it. Being explicit about
the split keeps `verify` from implying coverage it does not have.

| Hazard | Caught? |
| --- | --- |
| Encrypted sheet (content protection) | ✅ the page is neither PNG nor PVR |
| A page that is cut, or not in the format its map names | ✅ from the headers, packed pages too |
| Non-default `pivot` | ✅ refused by name |
| Straight alpha under a premultiplied flag | ✅ `r,g,b <= a` over RGBA pixels; packed ones on macOS only, and a note elsewhere |
| `scale != 1`, or any resampling | ✅ `sourceSize` disagrees with the file |
| `Crop` instead of `Trim` | ✅ with `--sources` |
| Trim threshold eating soft edges | ✅ with `--sources`, on macOS |
| Page over the size ceiling | ✅ |
| Stale artwork vs committed page | ✅ via `sourceDigest` |
| Wasteful squared / power-of-two page | ⚠️ warning only |
| Debug outlines drawn into the page | ❌ structurally perfect, visually wrong |
| Artwork that ASTC blocks do not suit | ❌ `convert --page <page> --out page.png` shows the page as a loader gets it |
| A stray normal-map sheet | ❌ nothing references it |
| Multipack enabled without `{n}` | ❌ latent until an atlas outgrows a page |

## Building

```sh
swift build
swift test
```

No third-party dependencies, deliberately: consuming projects take this
package by URL and pre-warm it from their run script, so every dependency would
be a clone and a compile on somebody's first build. SHA-256, JSON and argument
parsing are all in-tree and small. The SHA-256 is pinned against the NIST
vectors; the JSON parser exists because `JSONSerialization` bridges `1` to
`true` through `NSNumber`, and this contract has a `rotated` boolean sitting
next to integer geometry.

`AtlasPackCore` may import **Foundation and nothing else** — CI enforces it,
because that constraint is the only reason `verify` runs where it is needed
most.

## Layout

```
Sources/
  AtlasPackCore/       portable: contract, geometry, validation, containers,
                       SHA-256, name generation
  AtlasPackImaging/    macOS-only: ImageIO decode/encode, premultiply, the page search
  AtlasPackCLI/        the four subcommands
Scripts/
  make-fixture-artwork.py   dependency-free fixture generator, for smoke tests
```

Contributing rules — including the ones that are not obvious, like why the
portable module may not import ImageIO and why `verify` never reads a `.tps` —
are in [CONTRIBUTING.md](CONTRIBUTING.md). Release history and the measurements
behind the decisions are in [CHANGELOG.md](CHANGELOG.md).

## License

MIT ([LICENSE](LICENSE)), copyright Modaal.dev. Contributions are inbound =
outbound; there is no CLA.
