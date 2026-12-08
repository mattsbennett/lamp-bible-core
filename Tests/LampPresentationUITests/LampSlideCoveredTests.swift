#if canImport(SwiftUI)
import Foundation
import SwiftUI
import Testing
@testable import LampCore
@testable import LampPresentationUI

/// A presented slide covered by something the presenter opened, as a
/// phone's slide list covers it, plays no video and holds its clip.
@MainActor
struct LampSlideCoveredTests {
    @Test("A covered slide plays no video and holds its clip, and goes on as it is uncovered")
    func aCoveredSlidePlaysNoVideo() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-covered-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = folder.appendingPathComponent("loop.mp4")
        try Data(repeating: 1, count: 64).write(to: video)
        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: "still.png", altText: "A loop", placement: .background, video: "loop.mp4"),
            .init(kind: .title, text: "Over a loop"),
        ])
        let canvas = LampPresentationSlideCanvas(
            slide: slide,
            style: .init(theme: LampPresentationTheme.builtIn[0], aspectRatio: .widescreen),
            assetURL: { block in block.assetPath.map { folder.appendingPathComponent($0) } }
        )
        #expect(canvas.presenting().playing?.url == video)
        #expect(!canvas.presenting().clipHeld)
        #expect(canvas.presenting(covered: true).playing == nil, "the video plays under the cover")
        #expect(canvas.presenting(covered: true).clipHeld, "the clip runs under the cover")
        #expect(canvas.presenting(covered: false).playing?.url == video)
    }
}
#endif
