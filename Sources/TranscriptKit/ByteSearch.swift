import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#elseif canImport(Darwin)
    import Darwin
#endif

/// Finding words in a line nobody has decoded. A machine that has been used holds gigabytes of
/// transcript and nearly none of it answers the question being asked, so a line is only parsed once
/// its bytes say it might.
public enum ByteSearch {
    public static func contains(_ line: UnsafeRawBufferPointer, _ word: String) -> Bool {
        offset(of: word, in: line) != nil
    }

    public static func offset(of word: String, in line: UnsafeRawBufferPointer) -> Int? {
        var word = word
        return word.withUTF8 { offset(of: UnsafeRawBufferPointer($0), in: line) }
    }

    /// Where a run of bytes first occurs in another, by the two calls every C library has: the
    /// next place its scarcest byte stands, then a comparison there. `memmem` would say it in one,
    /// and the library a release is linked against statically does not offer it.
    public static func offset(
        of needle: UnsafeRawBufferPointer, in haystack: UnsafeRawBufferPointer
    ) -> Int? {
        guard let hay = haystack.baseAddress, let word = needle.baseAddress, needle.count > 0,
            haystack.count >= needle.count
        else { return nil }
        let anchor = scarcest(in: needle)
        let scarce = Int32(needle[anchor])
        let end = haystack.count - needle.count + anchor + 1
        var from = anchor
        while from < end {
            guard let hit = memchr(hay + from, scarce, end - from) else { return nil }
            let at = hay.distance(to: UnsafeRawPointer(hit)) - anchor
            if memcmp(hay + at, word, needle.count) == 0 { return at }
            from = at + anchor + 1
        }
        return nil
    }

    /// Which byte of a word to look for. Punctuation is scarce in prose and in code, and a picture
    /// written as base64 holds none of it but `+`, `/` and `=`, so the search crosses a megabyte of
    /// picture in one step. A quote stands around every JSON key and is only taken for want of
    /// anything scarcer.
    private static func scarcest(in needle: UnsafeRawBufferPointer) -> Int {
        var quote: Int?
        for (index, byte) in needle.enumerated() {
            switch byte {
            case 0x22: quote = quote ?? index
            case 0x20, 0x2B, 0x2F, 0x3D, 0x30...0x39, 0x41...0x5A, 0x61...0x7A: continue
            default: return index
            }
        }
        return quote ?? 0
    }

    /// Where a byte next stands.
    static func next(_ byte: UInt8, in bytes: UnsafeRawBufferPointer, from: Int = 0) -> Int? {
        guard from < bytes.count, let base = bytes.baseAddress,
            let hit = memchr(base + from, Int32(byte), bytes.count - from)
        else { return nil }
        return base.distance(to: UnsafeRawPointer(hit))
    }

    /// Where a byte last stands before `end`, eight bytes at a step: `memrchr` is not everywhere.
    static func last(_ byte: UInt8, in bytes: UnsafeRawBufferPointer, before end: Int) -> Int? {
        var at = end
        let sought = UInt64(byte) &* 0x0101_0101_0101_0101
        while at >= 8 {
            let word = bytes.loadUnaligned(fromByteOffset: at - 8, as: UInt64.self) ^ sought
            if (word &- 0x0101_0101_0101_0101) & ~word & 0x8080_8080_8080_8080 != 0 { break }
            at -= 8
        }
        while at > 0 {
            at -= 1
            if bytes[at] == byte { return at }
        }
        return nil
    }
}
