// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

/// The subcommands, and what each argument list comes to as an exit status.
enum CommandLineTool {
  struct Subcommand: Sendable {
    var spec: CommandSpec
    var run: @Sendable (Arguments) throws -> Int32
  }

  static let subcommands = [
    Subcommand(spec: PackCommand.spec, run: PackCommand.run),
    Subcommand(spec: ConvertCommand.spec, run: ConvertCommand.run),
    Subcommand(spec: VerifyCommand.spec, run: VerifyCommand.run),
    Subcommand(spec: NamesCommand.spec, run: NamesCommand.run),
  ]

  static var usage: String {
    let rows = subcommands.map { CommandSpec.row($0.spec.name, $0.spec.summary, width: 10) }
    return """
      atlaspack — sprite-atlas packer and validator (contract \(ContractVersion.current))

      USAGE
      \(subcommands.flatMap(\.spec.usage).map { "  atlaspack \($0)" }.joined(separator: "\n"))
        atlaspack version

      SUBCOMMANDS
      \(rows.joined(separator: "\n"))

      Run 'atlaspack <subcommand> --help' for its options.

      `pack` and `convert` need macOS — they decode images through ImageIO.
      `verify` and `names` run anywhere, which is what lets CI check for drift.
      """
  }

  static func run(_ arguments: [String]) -> Int32 {
    guard let first = arguments.first else {
      print(usage)
      return 2
    }
    let rest = Array(arguments.dropFirst())
    var helpCall = "atlaspack --help"
    do {
      switch first {
      case "--version", "version":
        print("atlaspack \(atlaspackVersion) (contract \(ContractVersion.current))")
        return 0
      case "--help", "-h", "help":
        print(try rest.first.map { try subcommand($0).spec.help } ?? usage)
        return 0
      default:
        let command = try subcommand(first)
        helpCall = "atlaspack \(first) --help"
        if rest.contains(where: { $0 == "--help" || $0 == "-h" }) {
          print(command.spec.help)
          return 0
        }
        return try command.run(Arguments(rest, for: command.spec))
      }
    } catch let error as Arguments.UsageError {
      Output.error("\(error)\nRun '\(helpCall)' for what it takes.")
      return 2
    } catch {
      Output.error("\(error)")
      return 1
    }
  }

  private static func subcommand(_ name: String) throws -> Subcommand {
    guard let found = subcommands.first(where: { $0.spec.name == name }) else {
      throw Arguments.UsageError("unknown subcommand '\(name)'")
    }
    return found
  }
}
