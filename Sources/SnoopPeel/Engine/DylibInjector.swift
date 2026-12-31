import Foundation

/// Inserts an `LC_LOAD_DYLIB` load command into a Mach-O executable so a bundled
/// dylib is loaded at launch — the mechanism used to attach NoCloudKit.
///
/// It uses the standard *no-resize* technique: the new command is written into
/// the zero padding that linkers leave between the end of the load commands and
/// the first section's file data, then `ncmds`/`sizeofcmds` are bumped. The file
/// size never changes, so section/segment offsets stay valid — this is what
/// `insert_dylib` does without `--inplace` resizing.
///
/// It is deliberately conservative: any slice it cannot patch safely (no 64-bit
/// Mach-O, not enough padding, padding not actually free, inconsistent headers)
/// is skipped with a logged reason rather than risking corruption. A later
/// re-sign (Feather/AltStore/SideStore) regenerates the signature that this
/// invalidates, which is expected for an unsigned IPA.
enum DylibInjector {
    private static let FAT_MAGIC: UInt32 = 0xCAFE_BABE
    private static let FAT_MAGIC_64: UInt32 = 0xCAFE_BABF
    private static let MH_MAGIC_64: UInt32 = 0xFEED_FACF
    private static let LC_SEGMENT_64: UInt32 = 0x19
    private static let LC_LOAD_DYLIB: UInt32 = 0x0C
    private static let LC_LOAD_WEAK_DYLIB: UInt32 = 0x8000_0018

    enum SliceResult { case patched, alreadyPresent, skipped(String) }

    struct Summary {
        var patched = 0
        var already = 0
        var skipped: [String] = []
        var anyChange: Bool { patched > 0 }
    }

    /// Adds `loadPath` (e.g. `@executable_path/Frameworks/NoCloudKit.dylib`) to
    /// every 64-bit slice of the Mach-O at `url`. Returns a per-slice summary.
    @discardableResult
    static func addLoadCommand(to url: URL, loadPath: String) throws -> Summary {
        var data = try Data(contentsOf: url)
        guard data.count >= 8 else { throw Failure.tooSmall }

        var summary = Summary()
        let slices = try sliceOffsets(in: data)
        for slice in slices {
            switch patchSlice(&data, sliceOffset: slice.offset, sliceSize: slice.size, loadPath: loadPath) {
            case .patched: summary.patched += 1
            case .alreadyPresent: summary.already += 1
            case .skipped(let why): summary.skipped.append(why)
            }
        }
        if summary.anyChange {
            try data.write(to: url, options: .atomic)
        }
        return summary
    }

    // MARK: - Fat / thin discovery

    private struct Slice { let offset: Int; let size: Int }

    private static func sliceOffsets(in data: Data) throws -> [Slice] {
        let magic = u32be(data, 0)
        if magic == MH_MAGIC_64 || magic == u32swap(MH_MAGIC_64) {
            return [Slice(offset: 0, size: data.count)]
        }
        guard magic == FAT_MAGIC || magic == FAT_MAGIC_64 else {
            // Little-endian thin 64-bit shows FEEDFACF when read big-endian-swapped;
            // handle the common LE thin case explicitly.
            if u32le(data, 0) == MH_MAGIC_64 { return [Slice(offset: 0, size: data.count)] }
            throw Failure.notMachO
        }
        let is64 = (magic == FAT_MAGIC_64)
        let count = Int(u32be(data, 4))
        guard count > 0, count < 64 else { throw Failure.badFat }
        var slices: [Slice] = []
        var cursor = 8
        for _ in 0..<count {
            if is64 {
                guard cursor + 32 <= data.count else { throw Failure.badFat }
                let off = Int(u64be(data, cursor + 8))
                let size = Int(u64be(data, cursor + 16))
                slices.append(Slice(offset: off, size: size))
                cursor += 32
            } else {
                guard cursor + 20 <= data.count else { throw Failure.badFat }
                let off = Int(u32be(data, cursor + 8))
                let size = Int(u32be(data, cursor + 12))
                slices.append(Slice(offset: off, size: size))
                cursor += 20
            }
        }
        for s in slices where s.offset < 0 || s.offset + s.size > data.count {
            throw Failure.badFat
        }
        return slices
    }

    // MARK: - Per-slice patch

    private static func patchSlice(_ data: inout Data, sliceOffset: Int, sliceSize: Int, loadPath: String) -> SliceResult {
        guard sliceOffset + 32 <= data.count, u32le(data, sliceOffset) == MH_MAGIC_64 else {
            return .skipped("not a 64-bit Mach-O slice")
        }
        let ncmds = Int(u32le(data, sliceOffset + 16))
        let sizeofcmds = Int(u32le(data, sliceOffset + 20))
        let cmdsStart = sliceOffset + 32
        let cmdsEnd = cmdsStart + sizeofcmds
        guard ncmds > 0, sizeofcmds > 0, cmdsEnd <= sliceOffset + sliceSize, cmdsEnd <= data.count else {
            return .skipped("load-command region out of bounds")
        }

        // Walk the commands: detect an existing identical dylib, and find the
        // lowest section file offset (start of content after the header).
        var minSectionOffset = Int.max
        var cursor = cmdsStart
        for _ in 0..<ncmds {
            guard cursor + 8 <= cmdsEnd else { return .skipped("truncated load command") }
            let cmd = u32le(data, cursor)
            let cmdsize = Int(u32le(data, cursor + 4))
            guard cmdsize >= 8, cursor + cmdsize <= cmdsEnd else { return .skipped("bad load command size") }

            if cmd == LC_SEGMENT_64 {
                guard cursor + 72 <= cmdsEnd else { return .skipped("truncated segment command") }
                let nsects = Int(u32le(data, cursor + 64))
                var sectCursor = cursor + 72
                for _ in 0..<nsects {
                    guard sectCursor + 80 <= cmdsEnd else { return .skipped("truncated section") }
                    let secOffset = Int(u32le(data, sectCursor + 64))
                    if secOffset > 0 { minSectionOffset = min(minSectionOffset, secOffset) }
                    sectCursor += 80
                }
            } else if cmd == LC_LOAD_DYLIB || cmd == LC_LOAD_WEAK_DYLIB {
                let nameOff = Int(u32le(data, cursor + 8))
                if nameOff >= 8, cursor + nameOff < cursor + cmdsize {
                    let nameBytes = data[(cursor + nameOff)..<(cursor + cmdsize)]
                    if let existing = String(bytes: nameBytes.prefix { $0 != 0 }, encoding: .utf8),
                       existing == loadPath {
                        return .alreadyPresent
                    }
                }
            }
            cursor += cmdsize
        }
        guard minSectionOffset != Int.max else {
            return .skipped("no sections found to bound the header padding")
        }

        let newCmdSize = align8(24 + loadPath.utf8.count + 1)
        let writeStart = cmdsEnd                              // absolute, == sliceOffset+32+sizeofcmds
        let writeEnd = writeStart + newCmdSize
        let contentStart = sliceOffset + minSectionOffset    // absolute start of first section data
        guard writeEnd <= contentStart else {
            return .skipped("not enough header padding (need \(newCmdSize) bytes)")
        }
        // The padding we are about to use must currently be all zero.
        for i in writeStart..<writeEnd where data[i] != 0 {
            return .skipped("header padding is not free")
        }

        // Write the LC_LOAD_DYLIB command.
        setU32le(&data, writeStart + 0, LC_LOAD_DYLIB)
        setU32le(&data, writeStart + 4, UInt32(newCmdSize))
        setU32le(&data, writeStart + 8, 24)          // dylib.name.offset
        setU32le(&data, writeStart + 12, 2)          // timestamp
        setU32le(&data, writeStart + 16, 0)          // current_version
        setU32le(&data, writeStart + 20, 0)          // compatibility_version
        let pathBytes = Array(loadPath.utf8)
        for (i, b) in pathBytes.enumerated() { data[writeStart + 24 + i] = b }
        // remaining bytes are already zero (verified above)

        // Bump header counts.
        setU32le(&data, sliceOffset + 16, UInt32(ncmds + 1))
        setU32le(&data, sliceOffset + 20, UInt32(sizeofcmds + newCmdSize))
        return .patched
    }

    // MARK: - Helpers

    enum Failure: LocalizedError {
        case tooSmall, notMachO, badFat
        var errorDescription: String? {
            switch self {
            case .tooSmall: return "File is too small to be a Mach-O."
            case .notMachO: return "Not a Mach-O executable."
            case .badFat: return "Malformed fat (universal) header."
            }
        }
    }

    private static func align8(_ v: Int) -> Int { (v + 7) & ~7 }
    private static func u32swap(_ v: UInt32) -> UInt32 { v.byteSwapped }

    private static func u32le(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }
    private static func u32be(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
    private static func u64be(_ d: Data, _ o: Int) -> Int {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(d[o + i]) }
        return Int(v)
    }
    private static func setU32le(_ d: inout Data, _ o: Int, _ v: UInt32) {
        d[o] = UInt8(v & 0xff)
        d[o + 1] = UInt8((v >> 8) & 0xff)
        d[o + 2] = UInt8((v >> 16) & 0xff)
        d[o + 3] = UInt8((v >> 24) & 0xff)
    }
}
