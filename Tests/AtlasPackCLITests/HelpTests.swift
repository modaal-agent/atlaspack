// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Testing

@testable import AtlasPackCLI

extension CommandLineTests {
  @Suite("Help and calls the tool cannot read")
  struct HelpTests {
    private static let subcommands = CommandLineTool.subcommands.map(\.spec.name)

    @Test(
      "help and the version exit with 0",
      arguments: [["--help"], ["-h"], ["help"], ["version"], ["--version"]]
        + subcommands.flatMap { [["help", $0], [$0, "--help"], [$0, "-h"]] })
    func helpSucceeds(arguments: [String]) {
      #expect(CommandLineTool.run(arguments) == 0)
    }

    /// Help is asked for in the middle of writing a call.
    @Test("--help wins over the rest of a subcommand's arguments")
    func helpInTheMiddle() {
      #expect(CommandLineTool.run(["pack", "Art", "--out", "Atlases", "--help"]) == 0)
      #expect(CommandLineTool.run(["verify", "--strickt", "-h"]) == 0)
    }

    @Test(
      "a call the tool cannot read exits with 2",
      arguments: [
        [], ["paint"], ["help", "paint"], ["--quiet"],
        ["names"], ["verify"], ["convert"], ["convert", "--out", "Atlases"],
        ["verify", "Atlases", "--strickt"], ["verify", "Atlases", "-s"],
        ["verify", "Atlases", "--max-size"], ["verify", "Atlases", "--max-size", "two"],
        ["verify", "Atlases", "--max-size", "--strict"],
      ])
    func usageErrors(arguments: [String]) {
      #expect(CommandLineTool.run(arguments) == 2)
    }

    @Test("a subcommand's help has its calls and every option it reads")
    func helpIsComplete() throws {
      for command in CommandLineTool.subcommands.map(\.spec) {
        #expect(CommandLineTool.usage.contains(command.summary))
        for call in command.usage {
          #expect(CommandLineTool.usage.contains("  atlaspack \(call)"))
          #expect(command.help.contains("  atlaspack \(call)"))
        }
        for option in command.options {
          let spelling = "--\(option.name)" + (option.value.map { " <\($0)>" } ?? "")
          #expect(command.help.contains("  \(spelling) "))
          // The parser takes what the help shows.
          let call = ["--\(option.name)"] + (option.value == nil ? [] : ["1"])
          #expect(try Arguments(call, for: command).has(option.name))
        }
      }
    }

    @Test("values are read after a space or after '='")
    func optionValues() throws {
      let command = PackCommand.spec
      let arguments = try Arguments(
        ["Art", "--out", "Atlases", "--name=Card=Game", "--quiet", "--padding", "4"],
        for: command)
      #expect(arguments.positionals == ["Art"])
      #expect(arguments.string("out") == "Atlases")
      #expect(arguments.string("name") == "Card=Game")
      #expect(arguments.has("quiet"))
      #expect(try arguments.int("padding", default: 2) == 4)
      #expect(try arguments.int("extrude", default: 1) == 1)
      #expect(try arguments.int("max-pages") == nil)
    }
  }
}
