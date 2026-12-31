// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("LZFSE streams")
struct LZFSETests {
  private static func number(_ value: Int, bytes: Int) -> Data {
    Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
  }

  private static let end = Data("bvx$".utf8)
  private static let plain = LZFSE.plainBlock(Data(repeating: 7, count: 20))
  /// Stands for 300 bytes in 9.
  private static let small =
    Data("bvxn".utf8) + number(300, bytes: 4) + number(9, bytes: 4) + Data(count: 9)
  /// Stands for 1000 bytes in 5 and 7, after a header of 40 bytes. The fields
  /// around the two lengths are not zero.
  private static let large = large(header: 40) + Data(count: 8 + 5 + 7)

  private static func large(header: Int) -> Data {
    Data("bvx2".utf8) + number(1000, bytes: 4)
      + number(0x0FFF_FF00_0000_0000 | 5 << 20 | 0x1_2345, bytes: 8)
      + number(0x3 << 60 | 7 << 40 | 0xFF_FFFF, bytes: 8)
      + number(0x15 << 32 | header, bytes: 8)
  }

  @Test("the size of a stream is the sum of what the headers of its blocks say")
  func unpackedSize() throws {
    #expect(try LZFSE.unpackedSize(of: Self.end) == 0)
    #expect(try LZFSE.unpackedSize(of: Self.plain + Self.end) == 20)
    #expect(try LZFSE.unpackedSize(of: Self.small + Self.end) == 300)
    #expect(try LZFSE.unpackedSize(of: Self.large + Self.end) == 1000)
    #expect(
      try LZFSE.unpackedSize(of: Self.large + Self.plain + Self.small + Self.large + Self.end)
        == 2320)
  }

  /// `verify` reads files that anything can have happened to, and the lengths
  /// in them.
  @Test("a damaged stream is an error, and never an endless loop")
  func damagedStreams() {
    let cut: Data = (Self.plain + Self.end).dropLast(10)
    let cutInItsEnd: Data = Self.large + Self.end.dropLast()
    let longer: Data = Self.end + Data([0])
    let unknownBlock: Data = Data("bvx9".utf8) + Self.end
    let emptyHeader: Data = Self.large(header: 0) + Self.end
    let longBlock: Data = Data("bvx-".utf8) + Self.number(0xFFFF_FFFF, bytes: 4) + Self.end
    for stream in [
      Data(), Self.plain, cut, cutInItsEnd, longer, unknownBlock, emptyHeader, longBlock,
    ] {
      #expect(throws: ContractError.self) { try LZFSE.unpackedSize(of: stream) }
    }
  }

  #if canImport(Darwin)
    /// The codec picks the kind of its blocks by their length and content.
    @Test(
      "what the codec packs has the size its headers say",
      arguments: [1, 100, 5000, 1_000_000], [1, 64, 256])
    func realStreams(count: Int, differentBytes: UInt32) throws {
      var state: UInt32 = 1
      let bytes = Data(
        (0..<count).map { _ in
          state = state &* 1_103_515_245 &+ 12345
          return UInt8((state >> 16) % differentBytes)
        })
      let stream = try LZFSE.pack(bytes)
      #expect(try LZFSE.unpackedSize(of: stream) == count)
      #expect(try LZFSE.unpack(stream) == bytes)
    }
  #endif
}

@Suite("Packed pages")
struct PackedPageTests {
  private func container(_ format: PixelFormat = .rgba8888) throws -> Data {
    let pixels = TemporaryDirectory.rampPixels(width: 8, height: 4, premultiplied: true)
    return try PVR.encode(
      pixels: pixels.prefix(format.byteCount(PixelSize(w: 8, h: 4))), width: 8, height: 4,
      format: format)
  }

  @Test("a packed page is the plain one in another file", arguments: PixelFormat.allCases)
  func readsLikeAPlainPage(format: PixelFormat) throws {
    let plain = try PageFile(container(format))
    let packed = try PageFile(TemporaryDirectory.packed(container(format)))

    #expect(packed.isPacked && !plain.isPacked)
    #expect(packed.header == plain.header)
    #expect(try packed.pixelByteCount() == plain.pixelByteCount())
    if LZFSE.isAvailable {
      #expect(try packed.pixels() == plain.pixels())
    } else {
      #expect(throws: ContractError.self) { try packed.pixels() }
    }
  }

  @Test("the first bytes of a packed page are enough for its header")
  func readsTheHeaderAlone() throws {
    let start = try TemporaryDirectory.packed(container()).prefix(75)
    let (header, isPacked) = try PageFile.readHeader(start)
    #expect(header.size == PixelSize(w: 8, h: 4))
    #expect(isPacked)
  }

  @Test("a packed page that is cut anywhere is refused")
  func cutFiles() throws {
    let file = try TemporaryDirectory.packed(container())
    for length in 0..<file.count {
      #expect(throws: ContractError.self) {
        try PageFile(file.prefix(length)).pixelByteCount()
      }
    }
  }

  /// Packed as a whole, by another tool, a page unpacks to the same bytes. Its
  /// header is then in a block with pixels, where only unpacking finds it.
  @Test("a stream without the header in a block of its own is refused, with the way out")
  func headerWithPixels() throws {
    let inOneBlock = try LZFSE.plainBlock(container()) + Data("bvx$".utf8)
    #expect(throws: ContractError.self) { try PageFile(inOneBlock) }

    var others = [Data("bvx2".utf8) + Data(count: 80), Data("bvx$".utf8)]
    if LZFSE.isAvailable { others.append(try LZFSE.pack(container())) }
    for stream in others {
      do {
        _ = try PageFile(stream)
        Issue.record("expected a refusal")
      } catch let error as ContractError {
        #expect(error.description.contains("atlaspack convert"))
      }
    }
  }

  #if canImport(Darwin)
    @Test("any LZFSE tool turns a packed page into the plain one", arguments: PixelFormat.allCases)
    func isOneStream(format: PixelFormat) throws {
      let file = try PageFile.pack(container(format))
      #expect(try LZFSE.unpack(file) == container(format))
      #expect(try PageFile(file).pixels() == PageFile(container(format)).pixels())
    }
  #endif
}
