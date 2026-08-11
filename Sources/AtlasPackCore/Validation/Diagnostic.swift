// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

public struct Diagnostic: Sendable, Equatable {
  public enum Severity: String, Sendable, Comparable {
    case note
    case warning
    case error

    private var rank: Int {
      switch self {
      case .note: return 0
      case .warning: return 1
      case .error: return 2
      }
    }

    public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rank < rhs.rank }
  }

  public var severity: Severity
  /// A stable, greppable identifier — `frame.out-of-bounds`, `sources.drift`.
  /// Messages are for humans and may be reworded; codes are for scripts and CI
  /// and are not.
  public var code: String
  public var message: String
  /// The file this is about, when there is one.
  public var location: String?

  public init(_ severity: Severity, _ code: String, _ message: String, location: String? = nil) {
    self.severity = severity
    self.code = code
    self.message = message
    self.location = location
  }

  public static func error(_ code: String, _ message: String, location: String? = nil)
    -> Diagnostic
  {
    Diagnostic(.error, code, message, location: location)
  }

  public static func warning(_ code: String, _ message: String, location: String? = nil)
    -> Diagnostic
  {
    Diagnostic(.warning, code, message, location: location)
  }

  public static func note(_ code: String, _ message: String, location: String? = nil)
    -> Diagnostic
  {
    Diagnostic(.note, code, message, location: location)
  }

  public var formatted: String {
    let prefix = location.map { "\($0): " } ?? ""
    return "\(prefix)\(severity.rawValue): \(message) [\(code)]"
  }
}

extension Array where Element == Diagnostic {
  public var hasErrors: Bool { contains { $0.severity == .error } }

  public var errorCount: Int { lazy.filter { $0.severity == .error }.count }
  public var warningCount: Int { lazy.filter { $0.severity == .warning }.count }
}
