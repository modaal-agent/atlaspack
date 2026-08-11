// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// A JSON value with exact types.
///
/// Hand-parsed rather than routed through `JSONSerialization` for one specific
/// reason: `JSONSerialization` yields `NSNumber` for every scalar, and
/// `NSNumber` bridges leniently — a JSON `1` reads as `true` through `as? Bool`
/// on Darwin, and a JSON `true` reads as `1` through `as? Int`. This contract
/// has a `rotated` boolean sitting next to integer geometry, and a producer
/// that writes `"rotated": 1` must be told so rather than quietly accepted.
/// Distinguishing `int` from `double` also keeps the writer from emitting
/// `1.0` where the schema says `1`.
public enum JSONValue: Equatable, Sendable {
  case null
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])
}

extension JSONValue {
  public var asObject: [String: JSONValue]? {
    if case .object(let o) = self { return o }
    return nil
  }

  public var asString: String? {
    if case .string(let s) = self { return s }
    return nil
  }

  public var asBool: Bool? {
    if case .bool(let b) = self { return b }
    return nil
  }

  /// Integers only. A JSON `2.0` is not an integer here: producers that mean
  /// pixels write pixels, and a fractional coordinate is a defect worth naming.
  public var asInt: Int? {
    if case .int(let i) = self { return i }
    return nil
  }

  /// Accepts `int` or `double`, for the genuinely fractional fields (`pivot`).
  public var asDouble: Double? {
    switch self {
    case .int(let i): return Double(i)
    case .double(let d): return d
    default: return nil
    }
  }

  /// `meta.scale` is `"1"` in TexturePacker and `1` in some other producers.
  public var asScalarString: String? {
    switch self {
    case .string(let s): return s
    case .int(let i): return String(i)
    case .double(let d): return String(d)
    default: return nil
    }
  }

  public var typeName: String {
    switch self {
    case .null: return "null"
    case .bool: return "boolean"
    case .int, .double: return "number"
    case .string: return "string"
    case .array: return "array"
    case .object: return "object"
    }
  }
}

public struct JSONParseError: Error, CustomStringConvertible {
  public let message: String
  public let line: Int
  public let column: Int

  public var description: String { "\(line):\(column): \(message)" }
}

extension JSONValue {
  public static func parse(_ data: Data) throws -> JSONValue {
    var parser = JSONParser(bytes: [UInt8](data))
    let value = try parser.parseValue()
    try parser.skipWhitespace()
    guard parser.isAtEnd else { throw parser.error("unexpected trailing content") }
    return value
  }
}

private struct JSONParser {
  let bytes: [UInt8]
  var index = 0

  init(bytes: [UInt8]) { self.bytes = bytes }

  var isAtEnd: Bool { index >= bytes.count }

  func error(_ message: String) -> JSONParseError {
    var line = 1
    var column = 1
    for byte in bytes[0..<min(index, bytes.count)] {
      if byte == 0x0A {
        line += 1
        column = 1
      } else {
        column += 1
      }
    }
    return JSONParseError(message: message, line: line, column: column)
  }

  mutating func skipWhitespace() throws {
    while index < bytes.count {
      switch bytes[index] {
      case 0x20, 0x09, 0x0A, 0x0D: index += 1
      default: return
      }
    }
  }

  mutating func parseValue() throws -> JSONValue {
    try skipWhitespace()
    guard index < bytes.count else { throw error("unexpected end of input") }
    switch bytes[index] {
    case UInt8(ascii: "{"): return try parseObject()
    case UInt8(ascii: "["): return try parseArray()
    case UInt8(ascii: "\""): return .string(try parseString())
    case UInt8(ascii: "t"):
      try expect("true")
      return .bool(true)
    case UInt8(ascii: "f"):
      try expect("false")
      return .bool(false)
    case UInt8(ascii: "n"):
      try expect("null")
      return .null
    default: return try parseNumber()
    }
  }

  mutating func expect(_ literal: String) throws {
    let expected = [UInt8](literal.utf8)
    guard index + expected.count <= bytes.count,
      Array(bytes[index..<(index + expected.count)]) == expected
    else { throw error("expected '\(literal)'") }
    index += expected.count
  }

  mutating func parseObject() throws -> JSONValue {
    index += 1  // '{'
    var result: [String: JSONValue] = [:]
    try skipWhitespace()
    if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
      index += 1
      return .object(result)
    }
    while true {
      try skipWhitespace()
      guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else {
        throw error("expected a key string")
      }
      let key = try parseString()
      try skipWhitespace()
      guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else {
        throw error("expected ':' after key '\(key)'")
      }
      index += 1
      let value = try parseValue()
      // A duplicate key is a defect worth naming rather than a last-one-wins.
      guard result.updateValue(value, forKey: key) == nil else {
        throw error("duplicate key '\(key)'")
      }
      try skipWhitespace()
      guard index < bytes.count else { throw error("unterminated object") }
      if bytes[index] == UInt8(ascii: ",") {
        index += 1
        continue
      }
      if bytes[index] == UInt8(ascii: "}") {
        index += 1
        return .object(result)
      }
      throw error("expected ',' or '}'")
    }
  }

  mutating func parseArray() throws -> JSONValue {
    index += 1  // '['
    var result: [JSONValue] = []
    try skipWhitespace()
    if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
      index += 1
      return .array(result)
    }
    while true {
      result.append(try parseValue())
      try skipWhitespace()
      guard index < bytes.count else { throw error("unterminated array") }
      if bytes[index] == UInt8(ascii: ",") {
        index += 1
        continue
      }
      if bytes[index] == UInt8(ascii: "]") {
        index += 1
        return .array(result)
      }
      throw error("expected ',' or ']'")
    }
  }

  mutating func parseString() throws -> String {
    index += 1  // opening quote
    var scalars: [UInt8] = []
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: "\"") {
        index += 1
        guard let string = String(bytes: scalars, encoding: .utf8) else {
          throw error("string is not valid UTF-8")
        }
        return string
      }
      if byte == UInt8(ascii: "\\") {
        index += 1
        guard index < bytes.count else { throw error("unterminated escape") }
        switch bytes[index] {
        case UInt8(ascii: "\""): scalars.append(UInt8(ascii: "\""))
        case UInt8(ascii: "\\"): scalars.append(UInt8(ascii: "\\"))
        case UInt8(ascii: "/"): scalars.append(UInt8(ascii: "/"))
        case UInt8(ascii: "b"): scalars.append(0x08)
        case UInt8(ascii: "f"): scalars.append(0x0C)
        case UInt8(ascii: "n"): scalars.append(0x0A)
        case UInt8(ascii: "r"): scalars.append(0x0D)
        case UInt8(ascii: "t"): scalars.append(0x09)
        case UInt8(ascii: "u"):
          let scalar = try parseUnicodeEscape()
          scalars.append(contentsOf: Array(String(scalar).utf8))
          continue
        default: throw error("invalid escape sequence")
        }
        index += 1
        continue
      }
      scalars.append(byte)
      index += 1
    }
    throw error("unterminated string")
  }

  /// Consumes `uXXXX`, plus a low surrogate when the first is a high surrogate.
  mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
    let first = try parseHexQuad()
    if first >= 0xD800, first <= 0xDBFF {
      guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
        bytes[index + 1] == UInt8(ascii: "u")
      else { throw error("unpaired high surrogate") }
      index += 1
      let second = try parseHexQuad()
      guard second >= 0xDC00, second <= 0xDFFF else { throw error("invalid low surrogate") }
      let combined = 0x1_0000 + (UInt32(first - 0xD800) << 10) + UInt32(second - 0xDC00)
      guard let scalar = Unicode.Scalar(combined) else { throw error("invalid scalar") }
      return scalar
    }
    guard let scalar = Unicode.Scalar(UInt32(first)) else { throw error("invalid scalar") }
    return scalar
  }

  /// Called with `index` on the `u`; leaves it just past the four hex digits.
  mutating func parseHexQuad() throws -> UInt16 {
    index += 1  // 'u'
    guard index + 4 <= bytes.count else { throw error("truncated \\u escape") }
    var value: UInt16 = 0
    for byte in bytes[index..<(index + 4)] {
      let digit: UInt16
      switch byte {
      case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt16(byte - UInt8(ascii: "0"))
      case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt16(byte - UInt8(ascii: "a")) + 10
      case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt16(byte - UInt8(ascii: "A")) + 10
      default: throw error("invalid hex digit in \\u escape")
      }
      value = value << 4 | digit
    }
    index += 4
    return value
  }

  mutating func parseNumber() throws -> JSONValue {
    let start = index
    var isInteger = true
    if index < bytes.count, bytes[index] == UInt8(ascii: "-") { index += 1 }
    while index < bytes.count {
      switch bytes[index] {
      case UInt8(ascii: "0")...UInt8(ascii: "9"):
        index += 1
      case UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E"),
        UInt8(ascii: "+"), UInt8(ascii: "-"):
        isInteger = false
        index += 1
      default:
        return try finishNumber(from: start, isInteger: isInteger)
      }
    }
    return try finishNumber(from: start, isInteger: isInteger)
  }

  func finishNumber(from start: Int, isInteger: Bool) throws -> JSONValue {
    guard start < index, let text = String(bytes: bytes[start..<index], encoding: .utf8) else {
      throw error("malformed number")
    }
    if isInteger, let value = Int(text) { return .int(value) }
    guard let value = Double(text) else { throw error("malformed number '\(text)'") }
    return .double(value)
  }
}

/// A deterministic JSON writer with explicit key ordering.
///
/// The contract requires `atlaspack`'s output to be byte-identical across runs
/// over the same sources, and readable next to the format's documented
/// example. Dictionary
/// iteration order gives neither, so keys are written in the order the caller
/// states them rather than sorted or hashed.
public struct JSONWriter {
  private var out = ""
  private var depth = 0

  public init() {}

  public static func object(_ body: (inout JSONWriter) -> Void) -> String {
    var writer = JSONWriter()
    writer.beginObject()
    body(&writer)
    writer.endObject()
    return writer.out + "\n"
  }

  private var indent: String { String(repeating: "\t", count: depth) }
  private var needsComma = false
  private var commaStack: [Bool] = []

  public mutating func beginObject() {
    out += "{"
    commaStack.append(needsComma)
    needsComma = false
    depth += 1
  }

  public mutating func endObject() {
    depth -= 1
    if needsComma { out += "\n" + indent }
    out += "}"
    // Restore the enclosing scope's state: `writeKey` already set it to true
    // before this object was opened as a value.
    needsComma = commaStack.removeLast()
  }

  private mutating func writeKey(_ key: String) {
    if needsComma { out += "," }
    out += "\n" + indent + Self.quote(key) + ": "
    needsComma = true
  }

  public mutating func write(_ key: String, _ value: String) {
    writeKey(key)
    out += Self.quote(value)
  }

  public mutating func write(_ key: String, _ value: Int) {
    writeKey(key)
    out += String(value)
  }

  public mutating func write(_ key: String, _ value: Bool) {
    writeKey(key)
    out += value ? "true" : "false"
  }

  public mutating func write(_ key: String, _ value: Double) {
    writeKey(key)
    out += Self.number(value)
  }

  public mutating func writeObject(_ key: String, _ body: (inout JSONWriter) -> Void) {
    writeKey(key)
    beginObject()
    body(&self)
    endObject()
  }

  /// `{ "x": 0, "y": 0, "w": 1, "h": 1 }` on one line — the shape is fixed and
  /// small, and a map of 136 frames is far more readable this way.
  public mutating func writeRect(_ key: String, x: Int, y: Int, w: Int, h: Int) {
    writeKey(key)
    out += "{\"x\":\(x),\"y\":\(y),\"w\":\(w),\"h\":\(h)}"
  }

  public mutating func writeSize(_ key: String, w: Int, h: Int) {
    writeKey(key)
    out += "{\"w\":\(w),\"h\":\(h)}"
  }

  public mutating func writePoint(_ key: String, x: Double, y: Double) {
    writeKey(key)
    out += "{\"x\":\(Self.number(x)),\"y\":\(Self.number(y))}"
  }

  /// Shortest round-trippable form, with a `.0` kept off whole numbers so a
  /// pivot of 0.5/0 reads the way an author wrote it.
  static func number(_ value: Double) -> String {
    if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
    return String(value)
  }

  static func quote(_ string: String) -> String {
    var result = "\""
    for scalar in string.unicodeScalars {
      switch scalar {
      case "\"": result += "\\\""
      case "\\": result += "\\\\"
      case "\n": result += "\\n"
      case "\r": result += "\\r"
      case "\t": result += "\\t"
      default:
        if scalar.value < 0x20 {
          result += String(format: "\\u%04x", scalar.value)
        } else {
          result.unicodeScalars.append(scalar)
        }
      }
    }
    return result + "\""
  }
}
