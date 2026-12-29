import CryptoKit
import Foundation

// MARK: - Keccak-256 (Original Keccak padding 0x01)
nonisolated enum Keccak256 {
    private static let rc: [UInt64] = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
        0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
        0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
        0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
        0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
        0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008
    ]
    private static let rot: [Int] = [
        0, 1, 62, 28, 27, 36, 44, 6, 55, 20, 3, 10, 43, 25, 39, 41, 45, 15, 21, 8, 18, 2, 61, 56, 14
    ]

    private static func rotl(_ x: UInt64, _ n: Int) -> UInt64 {
        n == 0 ? x : ((x << n) | (x >> (64 - n)))
    }

    private static func keccakF(_ st: inout [UInt64]) {
        var bc = [UInt64](repeating: 0, count: 5)
        for round in 0..<24 {
            for i in 0..<5 {
                bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20]
            }
            for i in 0..<5 {
                let t = bc[(i + 4) % 5] ^ rotl(bc[(i + 1) % 5], 1)
                for j in stride(from: 0, to: 25, by: 5) {
                    st[j + i] ^= t
                }
            }
            var t = st[1]
            for i in 0..<24 {
                let j = pi[i]
                bc[0] = st[j]
                st[j] = rotl(t, rotc[i])
                t = bc[0]
            }
            for j in stride(from: 0, to: 25, by: 5) {
                for i in 0..<5 { bc[i] = st[j + i] }
                for i in 0..<5 {
                    st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5]
                }
            }
            st[0] ^= rc[round]
        }
    }

    private static let pi: [Int] = [
        10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1
    ]
    private static let rotc: [Int] = [
        1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44
    ]

    static func hash(_ data: Data) -> Data {
        let rate = 136 // 1088 bits for Keccak-256
        var padded = Array(data)
        let rem = padded.count % rate
        let padLen = rate - rem
        if padLen == 1 {
            padded.append(0x81)
        } else {
            padded.append(0x01)
            if padLen > 2 {
                padded.append(contentsOf: repeatElement(UInt8(0), count: padLen - 2))
            }
            padded.append(0x80)
        }
        var st = [UInt64](repeating: 0, count: 25)
        for offset in stride(from: 0, to: padded.count, by: rate) {
            for i in 0..<(rate / 8) {
                let idx = offset + i * 8
                var word: UInt64 = 0
                for b in 0..<8 {
                    word |= UInt64(padded[idx + b]) << (b * 8)
                }
                st[i] ^= word
            }
            keccakF(&st)
        }
        var out = Data(count: 32)
        for i in 0..<4 {
            let w = st[i]
            for b in 0..<8 {
                out[i * 8 + b] = UInt8((w >> (b * 8)) & 0xff)
            }
        }
        return out
    }
}

// MARK: - 256-bit Unsigned Integer (4 x UInt64 little-endian limbs)
nonisolated struct U256: Equatable, Comparable {
    var w0: UInt64
    var w1: UInt64
    var w2: UInt64
    var w3: UInt64

    static let zero = U256(w0: 0, w1: 0, w2: 0, w3: 0)
    static let one = U256(w0: 1, w1: 0, w2: 0, w3: 0)

    init(w0: UInt64, w1: UInt64, w2: UInt64, w3: UInt64) {
        self.w0 = w0; self.w1 = w1; self.w2 = w2; self.w3 = w3
    }

    init(bigEndianBytes bytes: Data) {
        var padded = [UInt8](repeating: 0, count: 32)
        let slice = bytes.suffix(32)
        let start = 32 - slice.count
        for (i, b) in slice.enumerated() { padded[start + i] = b }
        func readWord(_ offset: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in 0..<8 { v = (v << 8) | UInt64(padded[offset + i]) }
            return v
        }
        self.w3 = readWord(0)
        self.w2 = readWord(8)
        self.w1 = readWord(16)
        self.w0 = readWord(24)
    }

    var bigEndianData: Data {
        var d = Data(count: 32)
        func writeWord(_ w: UInt64, _ offset: Int) {
            for i in 0..<8 { d[offset + i] = UInt8((w >> ((7 - i) * 8)) & 0xff) }
        }
        writeWord(w3, 0)
        writeWord(w2, 8)
        writeWord(w1, 16)
        writeWord(w0, 24)
        return d
    }

    static func < (lhs: U256, rhs: U256) -> Bool {
        if lhs.w3 != rhs.w3 { return lhs.w3 < rhs.w3 }
        if lhs.w2 != rhs.w2 { return lhs.w2 < rhs.w2 }
        if lhs.w1 != rhs.w1 { return lhs.w1 < rhs.w1 }
        return lhs.w0 < rhs.w0
    }

    var isZero: Bool { (w0 | w1 | w2 | w3) == 0 }
    var isOdd: Bool { (w0 & 1) == 1 }

    func bit(at index: Int) -> Bool {
        let wordIdx = index >> 6
        let bitIdx = index & 63
        let w: UInt64
        switch wordIdx {
        case 0: w = w0
        case 1: w = w1
        case 2: w = w2
        default: w = w3
        }
        return ((w >> bitIdx) & 1) == 1
    }

    static func addWithCarry(_ a: U256, _ b: U256) -> (sum: U256, carry: Bool) {
        let (s0, c0) = a.w0.addingReportingOverflow(b.w0)
        let (s1a, c1a) = a.w1.addingReportingOverflow(b.w1)
        let (s1, c1b) = s1a.addingReportingOverflow(c0 ? 1 : 0)
        let c1 = c1a || c1b
        let (s2a, c2a) = a.w2.addingReportingOverflow(b.w2)
        let (s2, c2b) = s2a.addingReportingOverflow(c1 ? 1 : 0)
        let c2 = c2a || c2b
        let (s3a, c3a) = a.w3.addingReportingOverflow(b.w3)
        let (s3, c3b) = s3a.addingReportingOverflow(c2 ? 1 : 0)
        return (U256(w0: s0, w1: s1, w2: s2, w3: s3), c3a || c3b)
    }

    static func subWithBorrow(_ a: U256, _ b: U256) -> (diff: U256, borrow: Bool) {
        let (d0, b0) = a.w0.subtractingReportingOverflow(b.w0)
        let (d1a, b1a) = a.w1.subtractingReportingOverflow(b.w1)
        let (d1, b1b) = d1a.subtractingReportingOverflow(b0 ? 1 : 0)
        let br1 = b1a || b1b
        let (d2a, b2a) = a.w2.subtractingReportingOverflow(b.w2)
        let (d2, b2b) = d2a.subtractingReportingOverflow(br1 ? 1 : 0)
        let br2 = b2a || b2b
        let (d3a, b3a) = a.w3.subtractingReportingOverflow(b.w3)
        let (d3, b3b) = d3a.subtractingReportingOverflow(br2 ? 1 : 0)
        return (U256(w0: d0, w1: d1, w2: d2, w3: d3), b3a || b3b)
    }

    static func addMod(_ a: U256, _ b: U256, _ m: U256) -> U256 {
        let (s, carry) = addWithCarry(a, b)
        if carry || s >= m { return subWithBorrow(s, m).diff }
        return s
    }

    static func subMod(_ a: U256, _ b: U256, _ m: U256) -> U256 {
        if a >= b { return subWithBorrow(a, b).diff }
        let (sum, carry) = addWithCarry(a, m)
        let (d, _) = subWithBorrow(sum, b)
        _ = carry
        return d
    }

    static func mulMod(_ a: U256, _ b: U256, _ m: U256) -> U256 {
        let aMod = a >= m ? subWithBorrow(a, m).diff : a
        var res = U256.zero
        for i in stride(from: 255, through: 0, by: -1) {
            res = addMod(res, res, m)
            if b.bit(at: i) {
                res = addMod(res, aMod, m)
            }
        }
        return res
    }

    static func powMod(_ base: U256, _ exp: U256, _ m: U256) -> U256 {
        var res = U256.one
        var cur = base >= m ? subWithBorrow(base, m).diff : base
        for i in 0..<256 {
            if exp.bit(at: i) {
                res = mulMod(res, cur, m)
            }
            if i < 255 {
                cur = mulMod(cur, cur, m)
            }
        }
        return res
    }

    static func invMod(_ a: U256, _ m: U256) -> U256 {
        let exp = subWithBorrow(m, U256(w0: 2, w1: 0, w2: 0, w3: 0)).diff
        return powMod(a, exp, m)
    }
}

// MARK: - secp256k1
nonisolated enum Secp256k1 {
    static let p = U256(w0: 0xFFFFFFFEFFFFFC2F, w1: 0xFFFFFFFFFFFFFFFF, w2: 0xFFFFFFFFFFFFFFFF, w3: 0xFFFFFFFFFFFFFFFF)
    static let n = U256(w0: 0xBFD25E8CD0364141, w1: 0xBAAEDCE6AF48A03B, w2: 0xFFFFFFFFFFFFFFFE, w3: 0xFFFFFFFFFFFFFFFF)
    static let halfN = U256(w0: 0xDFE92F46681B20A0, w1: 0x5D576E7357A4501D, w2: 0xFFFFFFFFFFFFFFFF, w3: 0x7FFFFFFFFFFFFFFF)
    static let gx = U256(w0: 0x59F2815B16F81798, w1: 0x029BFCDB2DCE28D9, w2: 0x55A06295CE870B07, w3: 0x79BE667EF9DCBBAC)
    static let gy = U256(w0: 0x9C47D08FFB10D4B8, w1: 0xFD17B448A6855419, w2: 0x5DA4FBFC0E1108A8, w3: 0x483ADA7726A3C465)

    struct JacobianPoint {
        var x: U256
        var y: U256
        var z: U256
        static let infinity = JacobianPoint(x: .zero, y: .one, z: .zero)
        var isInfinity: Bool { z.isZero }
    }

    static func doublePoint(_ pt: JacobianPoint) -> JacobianPoint {
        if pt.isInfinity || pt.y.isZero { return .infinity }
        let xx = U256.mulMod(pt.x, pt.x, p)
        let yy = U256.mulMod(pt.y, pt.y, p)
        let yyyy = U256.mulMod(yy, yy, p)
        let xy2 = U256.addMod(pt.x, yy, p)
        let sRaw = U256.subMod(U256.mulMod(xy2, xy2, p), U256.addMod(xx, yyyy, p), p)
        let s = U256.addMod(sRaw, sRaw, p)
        let m = U256.addMod(U256.addMod(xx, xx, p), xx, p)
        let x3 = U256.subMod(U256.mulMod(m, m, p), U256.addMod(s, s, p), p)
        let yyyy8 = U256.addMod(yyyy, yyyy, p)
        let yyyy8b = U256.addMod(yyyy8, yyyy8, p)
        let yyyy8c = U256.addMod(yyyy8b, yyyy8b, p)
        let y3 = U256.subMod(U256.mulMod(m, U256.subMod(s, x3, p), p), yyyy8c, p)
        let yz = U256.mulMod(pt.y, pt.z, p)
        let z3 = U256.addMod(yz, yz, p)
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    static func addPoint(_ a: JacobianPoint, _ b: JacobianPoint) -> JacobianPoint {
        if a.isInfinity { return b }
        if b.isInfinity { return a }
        let z1z1 = U256.mulMod(a.z, a.z, p)
        let z2z2 = U256.mulMod(b.z, b.z, p)
        let u1 = U256.mulMod(a.x, z2z2, p)
        let u2 = U256.mulMod(b.x, z1z1, p)
        let s1 = U256.mulMod(a.y, U256.mulMod(b.z, z2z2, p), p)
        let s2 = U256.mulMod(b.y, U256.mulMod(a.z, z1z1, p), p)
        if u1 == u2 {
            return s1 == s2 ? doublePoint(a) : .infinity
        }
        let h = U256.subMod(u2, u1, p)
        let h2 = U256.addMod(h, h, p)
        let i = U256.mulMod(h2, h2, p)
        let j = U256.mulMod(h, i, p)
        let sDiff = U256.subMod(s2, s1, p)
        let r = U256.addMod(sDiff, sDiff, p)
        let v = U256.mulMod(u1, i, p)
        let x3 = U256.subMod(U256.subMod(U256.mulMod(r, r, p), j, p), U256.addMod(v, v, p), p)
        let y3 = U256.subMod(
            U256.mulMod(r, U256.subMod(v, x3, p), p),
            U256.mulMod(U256.addMod(s1, s1, p), j, p),
            p
        )
        let zSum = U256.addMod(a.z, b.z, p)
        let z3 = U256.mulMod(U256.subMod(U256.mulMod(zSum, zSum, p), U256.addMod(z1z1, z2z2, p), p), h, p)
        return JacobianPoint(x: x3, y: y3, z: z3)
    }

    static func mulG(_ k: U256) -> (x: U256, y: U256) {
        let g = JacobianPoint(x: gx, y: gy, z: .one)
        var acc = JacobianPoint.infinity
        for i in stride(from: 255, through: 0, by: -1) {
            acc = doublePoint(acc)
            if k.bit(at: i) {
                acc = addPoint(acc, g)
            }
        }
        let zInv = U256.invMod(acc.z, p)
        let zInv2 = U256.mulMod(zInv, zInv, p)
        let zInv3 = U256.mulMod(zInv2, zInv, p)
        return (U256.mulMod(acc.x, zInv2, p), U256.mulMod(acc.y, zInv3, p))
    }

    static func ethereumAddress(privateKey: Data) -> String {
        let d = U256(bigEndianBytes: privateKey)
        let (px, py) = mulG(d)
        var pub = Data()
        pub.append(px.bigEndianData)
        pub.append(py.bigEndianData)
        let hash = Keccak256.hash(pub)
        return "0x" + hash.suffix(20).map { String(format: "%02x", $0) }.joined()
    }

    static func signDigest(_ digest: Data, privateKey: Data) -> (r: Data, s: Data, v: Int) {
        let x = U256(bigEndianBytes: privateKey)
        var h1 = U256(bigEndianBytes: digest)
        if h1 >= n { h1 = U256.subWithBorrow(h1, n).diff }
        let xOctets = x.bigEndianData
        let h1Octets = h1.bigEndianData

        var vBytes = Data(repeating: 0x01, count: 32)
        var kBytes = Data(repeating: 0x00, count: 32)

        func hmac(_ key: Data, _ msg: Data) -> Data {
            Data(HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: key)))
        }

        kBytes = hmac(kBytes, vBytes + Data([0x00]) + xOctets + h1Octets)
        vBytes = hmac(kBytes, vBytes)
        kBytes = hmac(kBytes, vBytes + Data([0x01]) + xOctets + h1Octets)
        vBytes = hmac(kBytes, vBytes)

        while true {
            vBytes = hmac(kBytes, vBytes)
            let k = U256(bigEndianBytes: vBytes)
            if !k.isZero && k < n {
                let (rx, ry) = mulG(k)
                let r = rx >= n ? U256.subWithBorrow(rx, n).diff : rx
                if !r.isZero {
                    let kInv = U256.invMod(k, n)
                    let rxMul = U256.mulMod(r, x, n)
                    let sum = U256.addMod(h1, rxMul, n)
                    var s = U256.mulMod(kInv, sum, n)
                    if !s.isZero {
                        var recId = (ry.isOdd ? 1 : 0) | (rx >= n ? 2 : 0)
                        if s > halfN {
                            s = U256.subWithBorrow(n, s).diff
                            recId ^= 1
                        }
                        return (r.bigEndianData, s.bigEndianData, 27 + recId)
                    }
                }
            }
            kBytes = hmac(kBytes, vBytes + Data([0x00]))
            vBytes = hmac(kBytes, vBytes)
        }
    }
}

// MARK: - Ordered MsgPack
nonisolated enum MsgPackValue {
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case string(String)
    case array([MsgPackValue])
    case map([(String, MsgPackValue)])

    func encode(into out: inout Data) {
        switch self {
        case .bool(let b):
            out.append(b ? 0xc3 : 0xc2)
        case .int(let v):
            if v >= 0 {
                MsgPackValue.uint(UInt64(v)).encode(into: &out)
            } else if v >= -32 {
                out.append(UInt8(bitPattern: Int8(v)))
            } else if v >= Int64(Int8.min) {
                out.append(0xd0); out.append(UInt8(bitPattern: Int8(v)))
            } else if v >= Int64(Int16.min) {
                out.append(0xd1); var be = Int16(v).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            } else if v >= Int64(Int32.min) {
                out.append(0xd2); var be = Int32(v).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            } else {
                out.append(0xd3); var be = v.bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            }
        case .uint(let v):
            if v <= 0x7f {
                out.append(UInt8(v))
            } else if v <= 0xff {
                out.append(0xcc); out.append(UInt8(v))
            } else if v <= 0xffff {
                out.append(0xcd); var be = UInt16(v).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            } else if v <= 0xffff_ffff {
                out.append(0xce); var be = UInt32(v).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            } else {
                out.append(0xcf); var be = v.bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            }
        case .string(let s):
            let bytes = Data(s.utf8)
            let count = bytes.count
            if count <= 31 {
                out.append(0xa0 | UInt8(count))
            } else if count <= 0xff {
                out.append(0xd9); out.append(UInt8(count))
            } else {
                out.append(0xda); var be = UInt16(count).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            }
            out.append(bytes)
        case .array(let items):
            let count = items.count
            if count <= 15 {
                out.append(0x90 | UInt8(count))
            } else {
                out.append(0xdc); var be = UInt16(count).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            }
            for item in items { item.encode(into: &out) }
        case .map(let pairs):
            let count = pairs.count
            if count <= 15 {
                out.append(0x80 | UInt8(count))
            } else {
                out.append(0xde); var be = UInt16(count).bigEndian; withUnsafeBytes(of: &be) { out.append(contentsOf: $0) }
            }
            for (k, v) in pairs {
                MsgPackValue.string(k).encode(into: &out)
                v.encode(into: &out)
            }
        }
    }
}
