//
//  HandwrittenText.swift
//  DoggoCollector
//
//  A string turned into a real vector Shape (glyph outlines via Core Text),
//  so it can be stroked with `.trim(from:to:)` and appear to write itself,
//  then filled. Uses Caveat — the handwritten face the app already bundles
//  for the Poster Maker (registered at launch by PosterFont.register()).
//
//  The path is built once per string and scaled to fit whatever rect it's
//  given, so animating the frame (the word shrinking down into the pill
//  button) redraws crisply at every size instead of scaling a bitmap.
//

import CoreText
import SwiftUI

nonisolated struct HandwrittenText: Shape {
    let text: String
    private let glyphs: Path

    init(_ text: String, fontName: String = "Caveat-Bold") {
        self.text = text
        self.glyphs = Path(Self.makePath(text, fontName: fontName))
    }

    /// Width / height of the text's own outline — use for `.aspectRatio`.
    var aspectRatio: CGFloat {
        let box = glyphs.boundingRect
        return box.height > 0 ? box.width / box.height : 3
    }

    func path(in rect: CGRect) -> Path {
        let box = glyphs.boundingRect
        guard box.width > 0, box.height > 0 else { return Path() }
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - box.midX * scale
        let dy = rect.midY - box.midY * scale
        return glyphs.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy))
    }

    private static func makePath(_ text: String, fontName: String) -> CGPath {
        let font = CTFontCreateWithName(fontName as CFString, 100, nil)
        let string = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ])
        let line = CTLineCreateWithAttributedString(string)
        let path = CGMutablePath()
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = attributes[kCTFontAttributeName as String] as! CTFont? ?? font
            var glyphIDs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphIDs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for index in 0..<count {
                guard let glyph = CTFontCreatePathForGlyph(runFont, glyphIDs[index], nil) else { continue }
                // Core Text is y-up; flip into SwiftUI's y-down space.
                let transform = CGAffineTransform(translationX: positions[index].x, y: positions[index].y)
                    .scaledBy(x: 1, y: -1)
                path.addPath(glyph, transform: transform)
            }
        }
        return path
    }
}
