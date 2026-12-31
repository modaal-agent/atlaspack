# Changelog

## [0.2.0] — not released yet

### Added

- **`pack` puts artwork that outgrows a page onto several.** It fills pages of
  the largest size until the rest fits one, and cuts each page to the sprites on
  it. Every page carries the digest of the whole artwork, and one enum names the
  sprites of all of them. The contract is the same: an atlas has always been an
  ordered set of pages in it, and loaders that follow it need no change.

  All pages of an atlas load together. `--max-pages <n>` makes `pack` fail when
  the artwork needs more, for projects that hold an atlas to a memory budget;
  `--max-pages 1` is what 0.1 did.

- **`pack --rotate` and `pack --trim`.** The first lays a sprite on its side, a
  quarter turn clockwise, where that makes a page smaller. The second leaves out
  the transparent margin of each sprite and records its place in the drawing.
  The contract has had both from the start, so a loader that follows it draws
  such a sprite as the artist drew it. They are off by default: a texture cut
  out of the page can undo neither, only a node can.

- **Pages are packed.** `pack` and `convert` write `<Atlas>.<n>.pvr.lzfse`, the
  PVR container packed with LZFSE, and every pixel comes back as it was. The 90
  pages of the game below take 69 MiB of files in place of 3,485, and 18 pages of
  painted art 77 MiB in place of 285. `--compression astc4x4` stores blocks of
  4 × 4 pixels in the ASTC format, packed the same way: 39 and 34 MiB, for
  small differences in the picture. `--compression none` writes the `.pvr` files
  of 0.1.

  **A packed page needs a loader that reads contract 1.1.** Its map says
  `"version": "1.1"`, and its `format` is `RGBA8888` or `ASTC_4x4`; the map of a
  plain page still says `1.0`. In a directory whose pages are all plain, `pack`
  and `convert` write plain ones and say so, until `--compression lzfse` or the
  atlas's `atlaspack.json` asks for another form.

  `verify` checks packed pages on every platform, from the headers of the page
  and of its LZFSE blocks. It reports a page in another format than its map names
  as `meta.format`. Whether the pixels are premultiplied is checked where LZFSE
  is there to unpack them, and elsewhere the note `page.pixels-not-checked` says
  that it was not.

- **`atlaspack.json` beside the artwork** holds the options of its atlas, such
  as `{"rotate": true, "padding": 4}`. An option on the command line comes
  before the one in the file. `verify --sources` reads `max-size` from it and
  reports a changed file like a changed drawing.

- **`--names-out <dir>` for `pack` and `convert`**, and a directory for `names
  --out`: the enum goes there under the file name that belongs to its type. The
  file of the atlas `Level_2` is `Level2Sprite.swift`, which a script that moves
  `<Atlas>Sprite.swift` does not find.

- **`atlaspack <subcommand> --help`** and `atlaspack help <subcommand>`, with
  every option the subcommand takes. The parser reads the same list.

### Changed

- **The page search tries four rules and four orders.** 0.1 placed the sprites
  by area, largest first, with the best-short-side-fit rule. `pack` now also uses
  the best-long-side-fit, best-area-fit and bottom-left rules, sorts the sprites
  by area, longest side, height and width, tries more page widths, and keeps the
  smallest page. An atlas that is packed again gets new pages. Committed pages
  stay valid: `verify` compares them with the artwork, not with a layout.

- **The map of one page stands for its atlas** in `verify` and `names`:
  `verify Atlases/Cards.1.json` checks every page of `Cards`, and `names` writes
  the enum of all of them.

- **`verify --sources` with several atlases compares the one that has the
  directory's name.** 0.1 compared every atlas with that artwork and reported
  the others as drifted. A name that none of the atlases has is a usage error.

- In the library `AtlasPackCore`, `SourceDigest.compute(for:in:)` takes the
  directory of the artwork too, for its `atlaspack.json`. `PageFile` reads a page
  in every form, in place of `PVR.decodePixels` and `PVR.readHeader(ofFileAt:)`.
  `AtlasLayout.pageFilename` takes the compression of the page.

### Fixed

- **`convert --page-index 2` failed on every export** and left an enum with the
  names of that page only. Each call now checks its own page and writes an enum
  of all pages in the output directory.

- `pack` checks that the enum can name the sprites apart before it writes a file.
  Two names that give one case, such as `leaf0` and `leaf_0`, leave the atlas as
  it was.

- **`convert` reads the rows of another packer's `.pvr` in the order that its
  metadata gives.** TexturePacker can store the bottom row first. Such a page was
  read as if its top row came first, so each sprite of the converted atlas showed
  another part of the page, and no check reported it.

- **The orientation metadata of a page says that its top row comes first**, which
  is the order the contract has. The pages of 0.1 have the same order and say the
  opposite. Loaders that follow the contract do not read this metadata, and a
  viewer that does shows a page the right way up.

- `pack` refuses a sprite that fits no page with the largest size one can have.

### Measured

A game of 60 scenes, 3,932 sprites, one atlas per scene:

| | 0.1.2 | 0.2.0 |
| --- | ---: | ---: |
| Scenes that pack | 43 | 58 |
| Pages of the 43 scenes, decoded | 1,598 MiB | 1,373 MiB |
| Covered by sprites, in the 43 scenes | 79.8% | 92.8% |

The largest scene takes four pages and 239 MiB. The two scenes that still fail
have sprites whose names give one enum case. The scene that gained most has a
strip as wide as the page over small sprites: 55.6 MiB before, 12.4 MiB now.

All 60 scenes, without an enum:

| | Pages | Decoded |
| --- | ---: | ---: |
| `pack` | 90 | 3,485 MiB |
| `pack --rotate` | 88 | 3,435 MiB |
| `pack --trim` | 84 | 3,208 MiB |
| `pack --rotate --trim` | 83 | 3,139 MiB |

The rules are the ones TexturePacker's documentation names for its MaxRects
algorithm. On 113 sheets that TexturePacker exported at any size without
rotation, `pack` needs 1.4% less area in total for the same sprites, padding and
border: less for 44 sheets, more for 57. On 160 sheets with rotated sprites,
`pack --rotate` needs 1.5% less: less for 112, more for 34.

The 136 sprites measured for 0.1.0 take a page of 4096 × 3812 (59.56 MiB, 96.4%
covered), against 3900 × 4096 (60.94 MiB) before and 4056 × 3848 (59.54 MiB) for
TexturePacker with rotation and trimming. With `--rotate --trim` the page is
4092 × 3812 (59.50 MiB).

## [0.1.2] — 2026-12-08

### Changed

- **The generated enum's header names no script.** 0.1.1 wrote
  `Regenerate with Scripts/pack-atlases.sh` into every `<Atlas>Sprite.swift`.
  That path was an example, and a project whose pack script sits at another
  path or takes other arguments got a header pointing at a file it does not
  have. The header now names atlaspack's own subcommands:

  ```swift
  // Generated by atlaspack. Do not edit.
  //
  // Regenerate it by re-packing the atlas, or with `atlaspack names` on the
  // atlas's name maps. `atlaspack names --check` reports a stale file.
  ```

  It also stops crediting `verify` with the drift check: `names --check` is the
  command that compares the enum.

- **`names --check` compares the enum declaration, not the comment header.**
  Leading `//` comment lines and the blank lines among them are skipped in both
  the committed file and the fresh output; everything from the first other line
  is compared byte for byte, the `///` doc comment included. A file written by
  0.1.1 therefore passes `--check` under 0.1.2 unchanged, and re-packing
  replaces its header. A changed, missing or added case still fails.

  Without this, the header change above would report every committed enum as
  stale the day a project moved its pin, though each one still named its
  artwork correctly.

## [0.1.1] — 2026-08-11

### Added

- **`verify` now checks that a page is premultiplied in fact, not only in its
  header** (`page.pixels-not-premultiplied`). The PVR flag is written by
  whoever wrote the file, so a converter that stamps it and skips the
  arithmetic produced a page that satisfied every check in this tool and still
  rendered wrong. Premultiplying leaves a signature that cannot be forged —
  scaling a channel by its own alpha can never raise it above that alpha — so
  the test is `r,g,b <= a`, with no tolerance to tune and no false positive to
  trade against.

  It earns the scan because the failure is quiet. A consumer composites raw
  page bytes as premultiplied and does not premultiply on its own, so a page
  that skipped the multiply draws every antialiased edge at the sprite's own
  colour, full strength: a **bright halo**, not the dark fringe this is usually
  described as. A dark fringe is the signature of the opposite mistake. The
  error is worst where the backdrop is darkest — measured at 254/255 worst
  channel error against black and 34/255 against white — so artwork reviewed on
  a light background looks slightly bold rather than broken, which is how such
  a page reaches a release.

  The scan reads raw bytes out of an uncompressed container, so unlike the
  `--sources` checks it needs no image decoder and runs everywhere `verify`
  does. Measured on a 4056 × 3848 page with 1.4 M partially transparent pixels:
  clean output passes, and the same page with the multiply undone reports
  852,965 offending pixels and names the first one.

### Changed

- The message for `frame.pivot-unsupported` no longer says the y origin is
  unsettled. It is the **top** — the same corner and direction as `frame` and
  `spriteSourceSize` — and that is now stated in the message and in the
  contract documentation. Producers declare the origin per target format, so
  exporting one project to formats that declare opposite origins separates
  them; the JSON (hash) format sits on the top-left side.

  The diagnostic itself is unchanged: a non-default pivot is still refused by
  name, because no consumer applies one yet, and a key that is recorded and
  then ignored misplaces the sprite by its own size with nothing on screen to
  say so. Knowing the convention makes honouring it *possible*, not automatic.

## [0.1.0] — 2026-08-11

First release. The tool, its contract, and the pipeline that publishes the
prebuilt binary.

### Added — the name-map contract

A tool-agnostic JSON name map, one file per page, a subset of the TexturePacker
JSON (hash) format that free-tex-packer and Aseprite also emit. The format is
the deliverable; the packer behind it is a reversible choice. Validated against
a licensed TexturePacker export of 136 sprites from a shipped game, which
amended four of the draft's rules — each one a product *default* the draft would
have rejected.

- **Rotation and trimming are supported, not banned.** For `rotated: true`,
  `frame.w`/`frame.h` stay in *source* orientation and the sprite occupies the
  **transposed** rect. Every bounds, overlap and coverage computation goes
  through one `Frame.sheetRect` property, pinned by a test using the real
  measured frame — read the other way, that export reports 17 overlapping pairs
  and 2 frames past the page edge, and the checker is what's wrong.
- **Names normalize to extensionless**, both forms accepted, because
  TexturePacker's `trimSpriteNames` is off by default and a contract that fails
  on a producer's defaults is a contract nobody meets.
- **Identical rects are legal** (aliasing is on by default and is a real space
  win); partial overlap is an error.
- **Unknown `meta` and frame keys are ignored; unknown `meta.modaal` keys are an
  error** — producers stamp their own extras, but `meta.modaal` is ours, so a
  typo in it is a mistake rather than somebody else's extension.
- **`pivot` is a *known* key, never ignored.** Enabling *Write pivot points*
  adds it to every frame; a non-default value that is silently dropped
  misplaces the sprite by its own size, in a map that passes every other check.
  Only `(0.5, 0.5)` is accepted for now — which corner `(0, 0)` denotes is not
  settled, and both readings verify identically, so guessing is not on. Anything
  else is refused **by name**.
- **`meta.modaal`** records what the page's bytes actually are — premultiplied,
  colour space, atlas, page index, and a `sourceDigest` over the artwork. The
  digest is optional: migrating a shipped atlas whose sources are long gone is a
  real case, and `verify` says plainly that drift cannot be checked without one.

### Added — `atlaspack`

Four subcommands, three modules, **zero third-party dependencies** (consuming
projects take this package by URL and pre-warm it, so every dependency would be
a clone and a compile on someone's first build).

- **`pack`** — sprites → page + map + name enum. Flat, unrotated, untrimmed,
  single page: the tool produces the contract's simplest corner while everything
  else consumes all of it. Deterministic by construction; largest-first
  placement with every tie broken down to position. Searches candidate page
  widths and keeps the smallest area that fits, which is worth 25 points of
  coverage on small atlases over packing into the ceiling and shrinking.
  Extrudes edge pixels into the gutter against linear-filter bleed, and refuses
  overflow with an error that names the sprite and suggests where to split.
- **`convert`** — another producer's PNG + JSON, or a legacy `APPL` plist,
  onto the contract. Premultiplication, sRGB tagging and orientation metadata
  live here rather than in each producer's settings dialog, which collapses the
  TexturePacker recipe to a single required setting.
- **`verify`** — the contract, the page headers, the geometry, and — with
  `--sources` — the artwork: Crop-shaped output, resampling, over-trimming, and
  digest drift. Exits non-zero. Takes **artifacts only**, never a `.tps`; a
  project file has been measured disagreeing with the export beside it, and the
  README states which hazards are undetectable rather than implying coverage.
- **`names`** — the `enum <Atlas>Sprite: String, CaseIterable` naming every
  sprite. `pack` runs it implicitly so its own output can never ship a stale
  enum; `--check` reports drift without writing, for CI.

`pack` and `convert` need macOS (ImageIO). **`verify` and `names` run
anywhere** — `AtlasPackCore` imports Foundation and nothing else, enforced as a
CI job, because that is the only reason drift can be caught on a Linux runner.

### Added — receipts

100 tests on macOS, 79 on Linux. What they are pinned to, rather than what they
assert about themselves:

- **SHA-256 against the FIPS 180-4 vectors**, including the million-character
  case and streaming across every block boundary. It is hand-written because
  CryptoKit is unavailable where `verify` must run and swift-crypto would put a
  BoringSSL build in every consuming project.
- **The PVR v3 header against a real shipped page.** Flags, sRGB colour space,
  height-before-width, and 15 bytes of `PVR\3` orientation metadata (`y: Down`),
  all read off an artifact a real pipeline produced — so `convert` reproduces
  that shape rather than a plausible one.
- **Vertical orientation against a reference whose row order is defined**, not
  inferred. A flip here would not crash or warn; every sprite would just be
  upside down and the map would still validate.
- **Packed pixels against the artist's originals.** Each sprite is cropped back
  out of the page and compared byte for byte — the map being self-consistent is
  exactly what let three sprites ship at the wrong size.
- **The rotated-frame regression** and **the Crop signature**, both as tests,
  because both were real.
- **Determinism**: two runs, byte-identical page, map and enum.
- A JSON parser written in-tree rather than `JSONSerialization`, because
  `NSNumber` bridges `1` to `true` and this contract has a `rotated` boolean
  sitting next to integer geometry — with a test that a numeric `rotated` is
  refused rather than coerced.

### Added — release pipeline

- CI: macOS build/test plus an end-to-end pack → verify → names → determinism
  smoke; a Linux job that proves `verify` runs without Apple frameworks and that
  `pack` refuses there with a sentence rather than a crash; and a lint holding
  `AtlasPackCore` to Foundation only.
- Release on a bare semver tag: universal (arm64 + x86_64) macOS binary, both
  slices asserted, zipped with the bare executable at the root, smoke-tested,
  and published with the archive SHA-256, which is what a downstream toolchain
  pins. The job fails if the tag and the version the binary reports disagree.
- **MIT** ([LICENSE](LICENSE)), copyright Modaal.dev, inbound = outbound, no
  CLA. Contribution rules in [CONTRIBUTING.md](CONTRIBUTING.md).

### Measured

Packing 136 sprites of real shipped artwork, against the same sprites through a
licensed TexturePacker:

| | Page | Coverage | Resident |
| --- | --- | ---: | ---: |
| TexturePacker, squared, no rotation | 4096 × 4096 | 89.7% | 64.00 MiB |
| `atlaspack pack` | 3900 × 4096 | 94.2% | 60.94 MiB |
| TexturePacker, rotation + trim | 4056 × 3848 | 96.4% | 59.54 MiB |

Rotation was previously credited with the whole 4.46 MiB gap between the first
and last rows. Most of it was dropping the squared page constraint: rotation
alone is worth about **1.4 MiB / 2.3%** here. Still real, still free with a
licence, and still not worth teaching this packer to do — but the cost of not
having it is a third of what it was thought to be.
