#if canImport(SwiftUI)
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// The readings kept are bounded by bytes, not only by count: a widescreen
/// reading is 14,400 cells, each holding its corners, nine tones and two
/// layers in place, so 64 readings by count alone could pass a hundred
/// megabytes (Codex, round 5 on item 8).
struct LampBackdropCacheCostTests {
    @Test func aReadingCostsItsCellsAndSamples() {
        let columns = 160, rows = 90
        let cell = LampPresentationBackdrop.Cell(
            darkest: .init(red: 0, green: 0, blue: 0), lightest: .init(red: 1, green: 1, blue: 1)
        )
        let rgb = [UInt8](repeating: 128, count: columns * rows * 9 * 3)
        let reading = LampPresentationBackdrop(
            columns: columns, rows: rows, cells: Array(repeating: cell, count: columns * rows)
        ).keeping(.init(perCell: 9, rgb: rgb))
        let cost = LampPresentationAssetImageCache.cost(of: reading)
        #expect(cost == columns * rows * MemoryLayout<LampPresentationBackdrop.Cell>.stride + rgb.count)
        // Enough that the byte limit, not the count, is what binds.
        #expect(cost * 64 > LampPresentationAssetImageCache.backdropBytes, "\(cost) bytes a reading")
        #expect(LampPresentationAssetImageCache.backdropBytes / cost >= 16, "\(cost) bytes a reading")
    }
}

#endif
