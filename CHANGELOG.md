# Changelog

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
