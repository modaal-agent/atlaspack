# Contributing

This guide is for **contributors to atlaspack itself**. If you're using it to
pack or check an atlas, start from the [README](README.md).

> **Status: pre-release.** The tool (`pack` / `convert` / `verify` / `names`),
> its test suite and its release pipeline have landed. The rules below are the
> standing contract every PR is reviewed against.

## The contribution gate: the contract

atlaspack's correctness story is the **name-map contract**, not the packer. The
format is what the loader, the generated enum, TexturePacker, free-tex-packer
and Aseprite all have to agree on; the tool is a reversible choice sitting
behind it.

1. **The format is a public commitment.** `meta.version` is versioned with the
   code. Adding an optional key is a minor event; changing what an existing key
   *means* is a major one with a migration note — never a patch, and never a
   quiet widening of what the parser tolerates.

2. **A new key is either known or ignored — decide, and write it down.**
   Unknown `meta` and frame keys are ignored so a producer's own extras cannot
   fail a valid map. `meta.modaal` keys are ours, so an unrecognized one is an
   error. `pivot` is the standing example of the third case: a key that *looks*
   ignorable and is not, because dropping it silently misplaces a sprite in a
   map that passes every other check. When you meet a new key, put it in one of
   those three buckets explicitly.

3. **Every new rule ships with the failure it prevents.** Each row of the
   contract traces to a measurement or a defect that actually happened. A rule
   with no story behind it is a rule nobody can safely relax later.

## Development rules

1. **`AtlasPackCore` imports Foundation and nothing else.** CI enforces it as a
   job. This is not tidiness: `verify` is the only subcommand a Linux CI runner
   can run, and it stays that way only because nothing in the
   portable module can reach for ImageIO. Anything that touches pixels belongs
   in `AtlasPackImaging`, guarded by `#if canImport(ImageIO)`. What Foundation
   has on Apple's platforms alone, such as LZFSE, stays behind a check like
   `LZFSE.isAvailable`, and `verify` says what it leaves out without it.

2. **Deterministic output, by construction.** The same sources must produce
   byte-identical pages, maps and enums. No timestamps, no absolute paths, no
   dictionary iteration order in anything that reaches a file. Every comparison
   in the packer breaks ties all the way down to position for this reason — the
   determinism test is a gate, and a "mostly stable" packer makes committed
   artifacts unreviewable.

3. **Rotation geometry goes through `Frame.sheetRect`, always.** For a rotated
   frame the packed rect is the frame *transposed*. Reading it the other way
   turns a valid 136-sprite export into 17 overlaps and 2 out-of-bounds frames,
   and the checker is what's wrong. One property, one place to be right, and a
   test pinned to the real measured frame.

4. **`verify` reads artifacts only.** Maps, pages, and the sprites in
   `Art/<Atlas>/`. Never a `.tps` or any other packer project file: we often
   won't have one, users frequently don't either, and a project file has been
   measured disagreeing with the export sitting beside it. If a hazard is not
   detectable from what was produced, `verify` says so rather than implying a
   coverage it lacks — see the README's table, and keep it honest as checks are
   added.

5. **Pixel assertions compare against the artist's original.** A map that is
   internally consistent proves nothing; that is exactly how three sprites
   shipped 1–2 px smaller than they were drawn. Tests that exercise packing or
   conversion crop the result and demand byte-equality with the source file.

6. **No third-party dependencies.** Consuming projects take this package by URL
   and pre-warm it from their run script, so every dependency is a clone and a
   compile on somebody's first build. SHA-256, JSON and argument parsing are
   in-tree and small. Adding a dependency needs a reason that survives that
   sentence.

7. **`pack` produces a subset; everything else consumes the superset.** `pack`
   gives every sprite a rect of its own and writes no `pivot`; TexturePacker can
   put several names on one rect and write pivots. `verify`, `names` and the
   loader must handle what the contract allows. Do not "simplify" a consumer to
   match the producer.

   Rotation and trimming stay off unless an atlas asks for them, because only
   the code that draws the sprites can tell whether it undoes them.

8. **This repository is public, and nothing in it names a private consumer.**
   No internal product or repository names, no internal file paths, no
   private-spec decision IDs or section numbers, and no instructions for wiring
   the tool into one particular downstream toolchain. That covers commit
   messages, code comments, test names and the generated **release notes** —
   the release job publishes its body to a public page, so whatever is pasted
   there is published. Write for someone who found this repo on its own and has
   never heard of the projects that use it: "a consuming toolchain", not which
   one. This is a rule because it was already broken once — the first release
   shipped a paste-ready internal vendoring snippet in its notes.

   The one deliberate exception is `meta.modaal`, the name map's own vendor
   namespace. It is part of the format, it is in the code and in every map
   already written, and renaming it would break the contract — so it stays, and
   it is not licence to reintroduce the rest. `Modaal.dev` likewise stands as
   the copyright holder, which is what a licence is for.

9. **Keep CI green.** Breakages on `main` block all PRs until fixed.

10. **A release cut sets the reported version, in the commit that gets tagged.**
    `atlaspackVersion` in `Sources/AtlasPackCLI/Support.swift` is a string with
    no automatic relationship to the tag, and it is what a user sees when a
    bundled binary and a project's pinned dependency disagree. Cutting `X.Y.Z`
    means: set the string, update [CHANGELOG.md](CHANGELOG.md), commit, **then**
    tag that commit. The release workflow fails the build if the tag and the
    string disagree, so the failure mode is a red release rather than a published
    binary that lies about itself. Tags are bare semver — `0.1.0`, not `v0.1.0`.

## Licensing of contributions

atlaspack is MIT-licensed. Contributions are accepted under the same terms
(inbound = outbound); submitting a PR means you agree your contribution is
licensed under the [MIT License](LICENSE). There is no CLA.

## Code style

- Copyright header: `// Copyright (c) 2026 Modaal.dev`
- MIT license reference in the header
- Swift 6 language mode; the public surface is documented
- Diagnostic **codes** are a stable, greppable API (`frame.out-of-bounds`,
  `sources.drift`) — scripts and CI match on them. Messages are for humans and
  may be reworded freely; codes may not.
- Error messages name the sprite, the file, or the setting at fault, and say
  what to do about it. "Overflow" is not a message; naming the sprite that did
  not fit and suggesting where to split is.

## Building

A standard SwiftPM package:

```sh
swift build
swift test                 # 173 tests on macOS
swift build -c release
```

The portability constraint (development rule 1) is worth checking locally
before it fails in CI, because it is the one rule that cannot be verified on a
Mac:

```sh
docker run --rm -v "$PWD":/src -w /src swift:6.1 \
  bash -lc 'swift build --scratch-path /tmp/lb --build-tests &&
            swift test --scratch-path /tmp/lb'
```

That runs the 113 portable tests — the Imaging target, its tests and the tests of
`pack` and `convert` compile to nothing where ImageIO is absent, which is the
intended shape rather than a gap.

Fixtures are generated, never committed as binaries:

```sh
Scripts/make-fixture-artwork.py sprites /tmp/Art 10   # input for `pack`
Scripts/make-fixture-artwork.py atlas   /tmp/Atlas    # a page + map, no decoder needed
Scripts/make-fixture-artwork.py atlas   /tmp/Packed Smoke lzfse   # the same, packed
```

The generator is standard-library-only Python so it runs on a bare CI runner,
and the `atlas` mode writes a PVR page by hand — which is how the Linux job
gets something for `verify` to check on a machine that could never pack it. A
packed page is made of LZFSE's uncompressed blocks there, which take no codec.

CI runs exactly the commands above: [`.github/workflows/ci.yml`](.github/workflows/ci.yml)
(macOS build/test plus an end-to-end pack→verify→names→determinism smoke, the
Linux portability job, and the Foundation-only lint). The release job is
[`.github/workflows/release.yml`](.github/workflows/release.yml) — it publishes
the universal binary and the archive SHA-256 that downstream toolchains pin.
