// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

let usage = """
atlaspack — sprite-atlas packer and validator (contract \
\(ContractVersion.current))

USAGE
  atlaspack pack <sources-dir> --out <dir> [options]
  atlaspack convert --map <file> [--page <file>] --out <path> [options]
  atlaspack convert --page <in.png|in.pvr> --out <out.pvr|out.png>
  atlaspack verify <map-or-dir>... [--sources <dir>] [options]
  atlaspack names <map.json>... --out <file.swift> [options]

SUBCOMMANDS
  pack      Pack a directory of sprites into a page, a map and a name enum.
            Writes flat, unrotated, untrimmed, single-page atlases.
  convert   Bring another packer's output onto the contract: premultiply the
            page into a PVR, normalize the map, stamp the metadata. The main
            road for TexturePacker, free-tex-packer and Aseprite.
  verify    Check committed artifacts against the contract and, with --sources,
            against the artwork they were packed from. Exits non-zero on error.
  names     Emit the Swift enum naming every sprite in an atlas.

COMMON OPTIONS
  --out <path>        Output directory or file, depending on the subcommand.
  --name <atlas>      Atlas name; defaults to the source directory's name.
  --sources <dir>     The artist's originals, e.g. Art/<Atlas>/.
  --max-size <n>      Page ceiling per side (default 4096; 64 MiB decoded).
  --quiet             Only print warnings and errors.

`pack` and `convert` need macOS — they decode images through ImageIO.
`verify` and `names` run anywhere, which is what lets CI check for drift.
"""

func run() -> Int32 {
  var arguments = Array(CommandLine.arguments.dropFirst())
  guard let subcommand = arguments.first else {
    print(usage)
    return 2
  }
  arguments.removeFirst()

  do {
    switch subcommand {
    case "pack":
      return try PackCommand.run(arguments)
    case "convert":
      return try ConvertCommand.run(arguments)
    case "verify":
      return try VerifyCommand.run(arguments)
    case "names":
      return try NamesCommand.run(arguments)
    case "--version", "version":
      print("atlaspack \(atlaspackVersion) (contract \(ContractVersion.current))")
      return 0
    case "--help", "-h", "help":
      print(usage)
      return 0
    default:
      FileHandle.standardError.write(
        Data("error: unknown subcommand '\(subcommand)'\n\n".utf8))
      print(usage)
      return 2
    }
  } catch let error as Arguments.UsageError {
    FileHandle.standardError.write(Data("error: \(error.description)\n\n".utf8))
    print(usage)
    return 2
  } catch let error as ContractError {
    FileHandle.standardError.write(Data("error: \(error.description)\n".utf8))
    return 1
  } catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    return 1
  }
}

exit(run())
