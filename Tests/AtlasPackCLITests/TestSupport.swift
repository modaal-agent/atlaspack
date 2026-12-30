// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Testing

/// The suites that run commands are extensions of this one: `Output.quiet`
/// belongs to the process, so one command runs at a time.
@Suite("The command line", .serialized)
struct CommandLineTests {}
