// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// SHA-256 (FIPS 180-4), implemented here rather than taken from CryptoKit or
/// swift-crypto.
///
/// Two reasons, in order. `verify` must run on Linux with no Apple frameworks,
/// which rules out CryptoKit; and swift-crypto would put a vendored BoringSSL
/// build into every scaffolded project that takes this package by URL, on the
/// critical path of the run script's pre-warm. This is a content digest for
/// staleness detection, not a security boundary, and it is pinned against the
/// NIST test vectors in the test suite.
public struct SHA256 {
  private var state: [UInt32] = [
    0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a,
    0x510e_527f, 0x9b05_688c, 0x1f83_d9ab, 0x5be0_cd19,
  ]
  /// Bytes not yet forming a complete 64-byte block.
  private var buffer: [UInt8] = []
  private var totalBytes: UInt64 = 0
  /// The message schedule, kept alive across blocks — a 20 MB page is 320k
  /// blocks, and re-allocating a 64-word array for each one dominates the cost.
  private var schedule = [UInt32](repeating: 0, count: 64)

  private static let k: [UInt32] = [
    0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5,
    0x3956_c25b, 0x59f1_11f1, 0x923f_82a4, 0xab1c_5ed5,
    0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3,
    0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7, 0xc19b_f174,
    0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc,
    0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da,
    0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7,
    0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967,
    0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13,
    0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85,
    0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3,
    0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070,
    0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5,
    0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
    0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208,
    0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7, 0xc671_78f2,
  ]

  public init() {}

  public mutating func update(_ bytes: some Sequence<UInt8>) {
    let handled: Void? = bytes.withContiguousStorageIfAvailable { region in
      self.update(region)
    }
    guard handled == nil else { return }
    // Fallback for sequences without contiguous storage.
    update([UInt8](bytes))
  }

  public mutating func update(_ data: Data) {
    data.withUnsafeBytes { raw in
      update(raw.bindMemory(to: UInt8.self))
    }
  }

  private mutating func update(_ region: UnsafeBufferPointer<UInt8>) {
    totalBytes &+= UInt64(region.count)
    var offset = 0

    // Top up a partial block first.
    if !buffer.isEmpty {
      let wanted = min(64 - buffer.count, region.count)
      buffer.append(contentsOf: region[0..<wanted])
      offset = wanted
      if buffer.count == 64 {
        buffer.withUnsafeBufferPointer { compress($0, at: 0) }
        buffer.removeAll(keepingCapacity: true)
      }
    }

    // Then consume whole blocks straight out of the caller's storage.
    while offset + 64 <= region.count {
      compress(region, at: offset)
      offset += 64
    }

    if offset < region.count {
      buffer.append(contentsOf: region[offset...])
    }
  }

  public mutating func finalize() -> [UInt8] {
    let bitCount = totalBytes &* 8
    var padding: [UInt8] = [0x80]
    let remainder = (buffer.count + 1) % 64
    let zeros = remainder <= 56 ? 56 - remainder : 120 - remainder
    padding.append(contentsOf: [UInt8](repeating: 0, count: zeros))
    for shift in stride(from: 56, through: 0, by: -8) {
      padding.append(UInt8((bitCount >> UInt64(shift)) & 0xFF))
    }
    update(padding)

    var digest: [UInt8] = []
    digest.reserveCapacity(32)
    for word in state {
      digest.append(UInt8((word >> 24) & 0xFF))
      digest.append(UInt8((word >> 16) & 0xFF))
      digest.append(UInt8((word >> 8) & 0xFF))
      digest.append(UInt8(word & 0xFF))
    }
    return digest
  }

  private mutating func compress(_ block: UnsafeBufferPointer<UInt8>, at offset: Int) {
    for i in 0..<16 {
      let base = offset + i * 4
      schedule[i] =
        UInt32(block[base]) << 24 | UInt32(block[base + 1]) << 16
        | UInt32(block[base + 2]) << 8 | UInt32(block[base + 3])
    }
    for i in 16..<64 {
      let a = schedule[i - 15]
      let b = schedule[i - 2]
      let s0 = rotr(a, 7) ^ rotr(a, 18) ^ (a >> 3)
      let s1 = rotr(b, 17) ^ rotr(b, 19) ^ (b >> 10)
      schedule[i] = schedule[i - 16] &+ s0 &+ schedule[i - 7] &+ s1
    }
    let w = schedule

    var a = state[0]
    var b = state[1]
    var c = state[2]
    var d = state[3]
    var e = state[4]
    var f = state[5]
    var g = state[6]
    var h = state[7]

    for i in 0..<64 {
      let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
      let ch = (e & f) ^ (~e & g)
      let temp1 = h &+ s1 &+ ch &+ Self.k[i] &+ w[i]
      let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 &+ maj

      h = g
      g = f
      f = e
      e = d &+ temp1
      d = c
      c = b
      b = a
      a = temp1 &+ temp2
    }

    state[0] = state[0] &+ a
    state[1] = state[1] &+ b
    state[2] = state[2] &+ c
    state[3] = state[3] &+ d
    state[4] = state[4] &+ e
    state[5] = state[5] &+ f
    state[6] = state[6] &+ g
    state[7] = state[7] &+ h
  }

  private func rotr(_ value: UInt32, _ amount: UInt32) -> UInt32 {
    (value >> amount) | (value << (32 - amount))
  }

  // MARK: - Convenience

  public static func digest(_ bytes: some Sequence<UInt8>) -> [UInt8] {
    var hasher = SHA256()
    hasher.update(bytes)
    return hasher.finalize()
  }

  public static func hex(_ bytes: some Sequence<UInt8>) -> String {
    digest(bytes).map { String(format: "%02x", $0) }.joined()
  }

  public static func hex(ofFileAt url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
      if chunk.isEmpty { break }
      hasher.update(chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
