// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

/// This implementation exists because `verify` must run without Apple
/// frameworks, so it is pinned to the FIPS 180-4 vectors. A digest that is
/// merely self-consistent would still make every `sourceDigest` wrong.
@Suite("SHA-256 against the NIST vectors")
struct SHA256Tests {
  @Test("empty input")
  func empty() {
    #expect(
      SHA256.hex([UInt8]())
        == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  }

  @Test("abc")
  func abc() {
    #expect(
      SHA256.hex(Array("abc".utf8))
        == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  }

  @Test("two-block message")
  func twoBlocks() {
    let message = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
    #expect(
      SHA256.hex(Array(message.utf8))
        == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
  }

  @Test("a million 'a's — exercises the block loop and the length encoding")
  func millionAs() {
    let input = [UInt8](repeating: UInt8(ascii: "a"), count: 1_000_000)
    #expect(
      SHA256.hex(input)
        == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
  }

  /// The streaming path is what hashes a 28 MB page, and it must agree with the
  /// one-shot path across every possible block boundary.
  @Test("incremental updates match one-shot", arguments: [1, 7, 63, 64, 65, 127, 1000])
  func incrementalMatchesOneShot(chunkSize: Int) {
    let input = (0..<5000).map { UInt8($0 % 251) }
    var hasher = SHA256()
    var offset = 0
    while offset < input.count {
      let end = min(offset + chunkSize, input.count)
      hasher.update(input[offset..<end])
      offset = end
    }
    let streamed = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    #expect(streamed == SHA256.hex(input))
  }

  @Test("Data and array inputs agree")
  func dataMatchesArray() {
    let bytes = (0..<300).map { UInt8($0 % 256) }
    var hasher = SHA256()
    hasher.update(Data(bytes))
    let viaData = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    #expect(viaData == SHA256.hex(bytes))
  }
}
