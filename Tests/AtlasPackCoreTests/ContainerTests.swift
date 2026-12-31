// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("PVR v3 container")
struct PVRTests {
  /// The bytes that TexturePacker writes for a page of 3792×1858, but for the
  /// order of the rows: its page has the bottom row first and says so.
  @Test("the header matches the shape shipped pages use")
  func headerMatchesShippedPages() throws {
    let header = PVR.header(width: 3792, height: 1858, premultiplied: true, sRGB: true)
    let bytes = [UInt8](header)

    #expect(bytes.count == 52 + 15)
    #expect(Array(bytes[0..<4]) == [0x50, 0x56, 0x52, 0x03])  // 'PVR' 3
    #expect(Array(bytes[4..<8]) == [0x02, 0, 0, 0])  // premultiplied
    #expect(Array(bytes[8..<12]) == Array("rgba".utf8))
    #expect(Array(bytes[12..<16]) == [8, 8, 8, 8])
    #expect(Array(bytes[16..<20]) == [0x01, 0, 0, 0])  // sRGB
    #expect(Array(bytes[20..<24]) == [0, 0, 0, 0])  // UnsignedByteNorm
    // Height precedes width — reversing them yields a plausible, wrong page.
    #expect(Array(bytes[24..<28]) == [0x42, 0x07, 0, 0])  // 1858
    #expect(Array(bytes[28..<32]) == [0xD0, 0x0E, 0, 0])  // 3792
    #expect(Array(bytes[48..<52]) == [15, 0, 0, 0])  // metadata length
    // Orientation: fourCC 'PVR\3', key 3, 3 bytes, y = down (top row first).
    #expect(Array(bytes[52..<56]) == [0x50, 0x56, 0x52, 0x03])
    #expect(Array(bytes[56..<60]) == [3, 0, 0, 0])
    #expect(Array(bytes[60..<64]) == [3, 0, 0, 0])
    #expect(Array(bytes[64..<67]) == [0x00, 0x00, 0x00])
  }

  @Test("the orientation metadata says which row comes first")
  func rowOrder() throws {
    func saysBottomRowFirst(_ metadata: some Collection<UInt8>) throws -> Bool {
      var data = PVR.header(width: 4, height: 4, premultiplied: true, sRGB: true).prefix(48)
      data.append(contentsOf: [UInt8(metadata.count), 0, 0, 0] + metadata)
      return try PVR.readHeader(data).saysBottomRowFirst
    }
    let other: [UInt8] = [0x50, 0x56, 0x52, 0x03, 4, 0, 0, 0, 2, 0, 0, 0, 1, 1]
    let up = PVR.orientationMetadata.dropLast(2) + [1, 0]
    #expect(try !saysBottomRowFirst(PVR.orientationMetadata))
    #expect(try saysBottomRowFirst(up))
    #expect(try saysBottomRowFirst(other + up))
    #expect(try !saysBottomRowFirst(other))
    #expect(try !saysBottomRowFirst([]))
    #expect(try !saysBottomRowFirst(up.dropLast(2)))
  }

  @Test("a page round-trips through encode and decode")
  func roundTrip() throws {
    let width = 7
    let height = 5
    let pixels = (0..<(width * height * 4)).map { UInt8($0 % 256) }
    let page = try PageFile(PVR.encode(pixels: pixels, width: width, height: height))

    #expect(!page.isPacked)
    #expect(page.header.width == width)
    #expect(page.header.height == height)
    #expect(page.header.format == .rgba8888)
    #expect(page.header.premultiplied)
    #expect(page.header.isSRGB)
    #expect(page.header.pixelDataOffset == 67)
    #expect(try [UInt8](page.pixels()) == pixels)
  }

  /// PVR numbers its compressed formats; ASTC 4×4 is 27.
  @Test("an ASTC page has a block of 16 bytes per 4×4 pixels, also at its edges")
  func astcHeader() throws {
    let pixels = [UInt8](repeating: 0, count: 3 * 2 * 16)
    let data = try PVR.encode(pixels: pixels, width: 9, height: 8, format: .astc4x4)
    #expect([UInt8](data)[8..<16] == [27, 0, 0, 0, 0, 0, 0, 0])
    #expect(try PageFile(data).header.format == .astc4x4)
    #expect(try PageFile(data).pixels().count == 96)
    #expect(throws: ContractError.self) {
      try PVR.encode(pixels: pixels, width: 8, height: 8, format: .astc4x4)
    }
  }

  @Test("a wrong-sized pixel buffer is refused")
  func rejectsWrongPixelCount() {
    #expect(throws: ContractError.self) {
      try PVR.encode(pixels: [UInt8]([0, 0, 0]), width: 4, height: 4)
    }
  }

  @Test("a non-PVR file is refused")
  func rejectsForeignContainer() {
    var data = Data([0x89, 0x50, 0x4E, 0x47])
    data.append(contentsOf: [UInt8](repeating: 0, count: 64))
    #expect(throws: ContractError.self) { try PVR.readHeader(data) }
  }

  @Test("a truncated file is refused rather than mis-read")
  func rejectsTruncatedFile() throws {
    let data = try PVR.encode(pixels: [UInt8](repeating: 0, count: 64), width: 4, height: 4)
    for length in [0, 51, 60, 80] {
      #expect(throws: ContractError.self) { try PageFile(data.prefix(length)).pixels() }
    }
  }

  @Test("the premultiplied flag survives being off")
  func straightAlphaHeader() throws {
    let data = try PVR.encode(
      pixels: [UInt8](repeating: 0, count: 64), width: 4, height: 4,
      premultiplied: false, sRGB: true)
    #expect(try PVR.readHeader(data).premultiplied == false)
  }
}

@Suite("PNG header")
struct PNGTests {
  /// Hand-built: signature, then an IHDR chunk for 258×130 RGBA8.
  private func pngHeader(width: UInt32, height: UInt32) -> Data {
    var data = Data(PNG.signature)
    data.append(contentsOf: [0, 0, 0, 13])
    data.append(contentsOf: Array("IHDR".utf8))
    for value in [width, height] {
      data.append(
        contentsOf: [
          UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
          UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF),
        ])
    }
    data.append(contentsOf: [8, 6, 0, 0, 0])  // depth 8, truecolour+alpha
    data.append(contentsOf: [0, 0, 0, 0])  // CRC placeholder
    return data
  }

  @Test("dimensions come out of IHDR")
  func readsDimensions() throws {
    let header = try PNG.readHeader(pngHeader(width: 258, height: 130))
    #expect(header.width == 258)
    #expect(header.height == 130)
    #expect(header.hasAlpha)
  }

  @Test("a file that is neither PNG nor PVR is named as such")
  func rejectsUnknownContainer() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    let url = try directory.write("this is not an image at all, at all", to: "sheet.png")
    do {
      _ = try ImageHeader.size(ofFileAt: url)
      Issue.record("expected a contract error")
    } catch let error as ContractError {
      // Encryption is the realistic cause, so the message says so.
      #expect(error.description.contains("content-protection"))
    }
  }

  @Test("ImageHeader reads both containers")
  func readsBothContainers() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    for compression in PageCompression.allCases {
      let page = try directory.writePage("page", width: 12, height: 9, compression: compression)
      #expect(try ImageHeader.size(ofFileAt: page) == PixelSize(w: 12, h: 9))
    }

    let png = directory.file("page.png")
    try pngHeader(width: 21, height: 17).write(to: png)
    #expect(try ImageHeader.size(ofFileAt: png) == PixelSize(w: 21, h: 17))
  }
}

@Suite("APPL plist migration")
struct PlistConversionTests {
  private func plist(subimages: String, size: String = "{3792,1858}") -> Data {
    Data(
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
      "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>format</key><string>APPL</string>
        <key>images</key>
        <array>
          <dict>
            <key>path</key><string>Backgrounds.1.pvr</string>
            <key>size</key><string>\(size)</string>
            <key>subimages</key>
            <array>
            \(subimages)
            </array>
          </dict>
        </array>
      </dict>
      </plist>
      """.utf8)
  }

  /// Copied from the shipped `Backgrounds.plist`.
  @Test("an untrimmed subimage converts")
  func convertsUntrimmed() throws {
    let data = plist(
      subimages: """
        <dict>
          <key>aliases</key><array/>
          <key>isFullyOpaque</key><false/>
          <key>name</key><string>big_board.png</string>
          <key>spriteOffset</key><string>{0,0}</string>
          <key>spriteSourceSize</key><string>{1130,1130}</string>
          <key>textureRect</key><string>{{0,0},{1130,1130}}</string>
          <key>textureRotated</key><false/>
        </dict>
        """)

    let pages = try PlistMapConverter.convert(data: data, atlasName: "Backgrounds")
    #expect(pages.count == 1)
    let map = pages[0].map
    #expect(map.names == ["big_board"])
    #expect(map["big_board"]?.frame == PixelRect(x: 0, y: 0, w: 1130, h: 1130))
    #expect(map["big_board"]?.trimmed == false)
    #expect(map.meta.size == PixelSize(w: 3792, h: 1858))
  }

  /// `spriteOffset` is the trimmed content's centre relative to the untrimmed
  /// centre, measured y-up — so converting it is the exact inverse of the
  /// loader's anchoring arithmetic.
  @Test("a trimmed subimage's centre offset becomes a top-left origin")
  func convertsTrimOffset() throws {
    // 100×100 original, 60×40 content, shifted +10 right and +20 up.
    let data = plist(
      subimages: """
        <dict>
          <key>name</key><string>hero.png</string>
          <key>spriteOffset</key><string>{10,20}</string>
          <key>spriteSourceSize</key><string>{100,100}</string>
          <key>textureRect</key><string>{{5,7},{60,40}}</string>
          <key>textureRotated</key><false/>
        </dict>
        """)

    let map = try PlistMapConverter.convert(data: data, atlasName: "A")[0].map
    let frame = try #require(map["hero"])
    #expect(frame.trimmed)
    #expect(frame.sourceSize == PixelSize(w: 100, h: 100))
    // x = 10 + (100-60)/2 = 30; y = (100-40)/2 - 20 = 10
    #expect(frame.spriteSourceSize == PixelRect(x: 30, y: 10, w: 60, h: 40))
  }

  @Test("aliases become extra names for the same rect")
  func convertsAliases() throws {
    let data = plist(
      subimages: """
        <dict>
          <key>aliases</key><array><string>button_alt.png</string></array>
          <key>name</key><string>button.png</string>
          <key>spriteOffset</key><string>{0,0}</string>
          <key>spriteSourceSize</key><string>{20,20}</string>
          <key>textureRect</key><string>{{0,0},{20,20}}</string>
          <key>textureRotated</key><false/>
        </dict>
        """)

    let map = try PlistMapConverter.convert(data: data, atlasName: "A")[0].map
    #expect(map.names == ["button", "button_alt"])
    #expect(map["button"]?.frame == map["button_alt"]?.frame)
  }

  /// The APPL rotation convention was never checked against a sample the way
  /// the JSON one was, so the converter says so instead of implying it knows.
  @Test("a rotated subimage warns that the convention is unverified")
  func warnsOnRotation() throws {
    let data = plist(
      subimages: """
        <dict>
          <key>name</key><string>strip.png</string>
          <key>spriteOffset</key><string>{0,0}</string>
          <key>spriteSourceSize</key><string>{44,380}</string>
          <key>textureRect</key><string>{{100,200},{44,380}}</string>
          <key>textureRotated</key><true/>
        </dict>
        """)

    let page = try PlistMapConverter.convert(data: data, atlasName: "A")[0]
    #expect(page.diagnostics.codes(.warning).contains("plist.rotation-unverified"))
    #expect(page.map["strip"]?.rotated == true)
  }

  @Test("a non-APPL plist is refused")
  func rejectsForeignFormat() {
    let data = Data(
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict>
        <key>format</key><string>RBGA8888</string>
        <key>images</key><array/>
      </dict></plist>
      """.utf8)
    #expect(throws: ContractError.self) {
      try PlistMapConverter.convert(data: data, atlasName: "A")
    }
  }

  @Test("brace-wrapped numbers parse", arguments: [
    ("{0,0}", 2), ("{{0,1},{2,3}}", 4), ("{-5,10}", 2), ("{0.5,-0.5}", 2),
  ])
  func parsesNumbers(text: String, count: Int) throws {
    let values = try PlistMapConverter.numbers(in: text, expected: count, at: "t")
    #expect(values.count == count)
  }
}
