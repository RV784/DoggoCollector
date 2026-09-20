//
//  CardRenderer.swift
//  DoggoCollector
//

import SwiftUI

@MainActor
enum CardRenderer {
    /// The scale shared output is rasterized at.
    ///
    /// Deliberately a constant rather than the device's display scale: this
    /// image leaves the device, so its quality should not depend on which
    /// display happened to render it. On a two-display device like iPhone Duo
    /// `UIScreen.main.scale` is ambiguous anyway (and is being deprecated), and
    /// 3× matches every current iPhone, so nothing about the output changes.
    private static let exportScale: CGFloat = 3

    /// Rasterizes any SwiftUI view (a `DoggoCardView`, typically) into a
    /// shareable image.
    static func renderImage<V: View>(_ view: V, size: CGSize) -> UIImage? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = exportScale
        return renderer.uiImage
    }

    /// Rasterizes a view straight into a one-page PDF at `url` (the Shelter
    /// Pass's printable content, typically).
    @discardableResult
    static func renderPDF<V: View>(_ view: V, size: CGSize, to url: URL) -> Bool {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        var done = false
        renderer.render { rSize, render in
            var box = CGRect(origin: .zero, size: rSize)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            render(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            done = true
        }
        return done
    }
}
