// swift-tools-version: 6.0
// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import PackageDescription

// atlaspack — the sprite-atlas packer and validator for the Modaal
// ios-ribs-spritekit template.
//
// Three targets, split along one line that matters: AtlasPackCore must build
// and run on Linux with no Apple frameworks, because `verify` is the only
// subcommand a Linux runner can run. AtlasPackImaging is
// macOS-only by construction (ImageIO) and compiles to an empty module
// elsewhere; the CLI keeps `pack`/`convert` registered on every platform and
// fails them with a clear message rather than hiding the subcommands.
//
// No third-party dependencies, deliberately. Scaffolded projects consume this
// package by URL and pre-warm it from their run script, so every dependency is
// a clone and a compile on someone's first build.
let package = Package(
  name: "atlaspack",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "atlaspack", targets: ["AtlasPackCLI"]),
    .library(name: "AtlasPackCore", targets: ["AtlasPackCore"]),
  ],
  targets: [
    .target(name: "AtlasPackCore"),
    .target(name: "AtlasPackImaging", dependencies: ["AtlasPackCore"]),
    .executableTarget(
      name: "AtlasPackCLI",
      dependencies: ["AtlasPackCore", "AtlasPackImaging"]),
    // Fixtures are built at test time rather than committed: a page is a PVR
    // header plus raw bytes, which the portable module can write on any
    // platform. That keeps the Linux CI run free of binary fixtures.
    .testTarget(name: "AtlasPackCoreTests", dependencies: ["AtlasPackCore"]),
    .testTarget(
      name: "AtlasPackImagingTests",
      dependencies: ["AtlasPackImaging", "AtlasPackCore"]),
    .testTarget(
      name: "AtlasPackCLITests",
      dependencies: ["AtlasPackCLI", "AtlasPackImaging", "AtlasPackCore"]),
  ]
)
