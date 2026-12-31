// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// LZFSE streams: what the headers of their blocks say, on every platform, and
/// packing and unpacking where Foundation has the codec.
///
/// A stream is a row of blocks. Each starts with a name of four characters, and
/// `bvx$` ends the stream. The headers are described in the source of Apple's
/// reference implementation, https://github.com/lzfse/lzfse.
public enum LZFSE {
  /// An uncompressed block: its name, the number of its bytes, and the bytes.
  static func plainBlock(_ bytes: Data) -> Data {
    var block = Data(plainBlockName.utf8)
    withUnsafeBytes(of: UInt32(bytes.count).littleEndian) { block.append(contentsOf: $0) }
    block.append(bytes)
    return block
  }

  static let plainBlockName = "bvx-"
  static let plainBlockHeaderLength = 8

  /// The number of bytes a stream unpacks to, which takes no unpacking.
  public static func unpackedSize(of stream: Data) throws -> Int {
    var size = 0
    var start = 0

    func field(_ offset: Int, bytes: Int = 4) throws -> Int {
      guard let value = stream.number(at: start + offset, bytes: bytes) else {
        throw ContractError("", "its LZFSE stream is cut off")
      }
      return value
    }

    while true {
      _ = try field(0)
      switch String(decoding: stream.dropFirst(start).prefix(4), as: UTF8.self) {
      case "bvx$":
        guard stream.count == start + 4 else {
          throw ContractError("", "bytes follow the end of its LZFSE stream")
        }
        return size
      case plainBlockName:
        size += try field(4)
        start += plainBlockHeaderLength + (try field(4))
      case "bvxn":
        size += try field(4)
        start += 12 + (try field(8))
      case "bvx2":
        size += try field(4)
        // Three words of packed numbers. The lengths of the block's two parts
        // have 20 bits each; the length of this header counts itself.
        let literals = try field(8, bytes: 8) >> 20 & 0xF_FFFF
        let matches = try field(16, bytes: 8) >> 40 & 0xF_FFFF
        let header = try field(24)
        guard header >= 32 else {
          throw ContractError("", "its LZFSE stream has a block without a header")
        }
        start += header + literals + matches
      default:
        throw ContractError("", "its LZFSE stream has a block of an unknown kind")
      }
    }
  }

  // MARK: - Packing, on Apple's platforms

  public static var isAvailable: Bool {
    #if canImport(Darwin)
      return true
    #else
      return false
    #endif
  }

  static func pack(_ bytes: Data) throws -> Data {
    #if canImport(Darwin)
      return try (bytes as NSData).compressed(using: .lzfse) as Data
    #else
      throw ContractError("", "LZFSE needs macOS")
    #endif
  }

  static func unpack(_ stream: Data) throws -> Data {
    #if canImport(Darwin)
      return try (stream as NSData).decompressed(using: .lzfse) as Data
    #else
      throw ContractError("", "LZFSE needs macOS")
    #endif
  }
}

extension Data {
  /// The little-endian number at `offset` from the start of the data, or nil
  /// when the data ends before it does.
  func number(at offset: Int, bytes: Int = 4) -> Int? {
    guard offset + bytes <= count else { return nil }
    return dropFirst(offset).prefix(bytes).reversed().reduce(0) { $0 << 8 | Int($1) }
  }
}
