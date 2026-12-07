// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
import UIKit
@testable import Nextcloud

@Suite("NCFilenameUILabel")
@MainActor
struct NCFilenameUILabelTests {

    private static let combo = "Combo 01x01 Il segreto della montagna incantata manuale.avi"

    private nonisolated static let attacks = [
        "invoice\u{202E}fdp.exe",
        "photo\u{2067}gpj.exe",
        "x\u{2069}\u{202E}fdp.scr",
        "report\u{202B}txt.exe",
        "\u{202E}\u{2066}safe_document\u{2069}cod.exe"
    ]

    @Test("Bidi attacks end with the complete real extension", arguments: attacks, [60.0, 140.0, 400.0])
    func attackNames(name: String, width: Double) throws {
        let fileExtension = try #require(NCFilenameParts(name, isDirectory: false).fileExtension)

        for rtl in [false, true] {
            let ink = Self.ink(of: Self.label(name, width: width, rtl: rtl))
            let reference = Self.ink(of: Self.label("a" + fileExtension, width: 400, rtl: rtl))
            let firstRed = try #require(ink.red.min())
            let lastRed = try #require(ink.red.max())

            #expect(abs(ink.red.count - reference.red.count) <= 1)

            if rtl {
                #expect(ink.other.allSatisfy { $0 > lastRed })
            } else {
                #expect(ink.other.allSatisfy { $0 < firstRed })
            }
        }
    }

    @Test("Truncation keeps the extension whole", arguments: [100.0, 160.0, 240.0])
    func truncatedExtension(width: Double) {
        let ink = Self.ink(of: Self.label(Self.combo, width: width))
        let reference = Self.ink(of: Self.label("a.avi", width: 400))

        #expect(abs(ink.red.count - reference.red.count) <= 1)
        #expect((ink.other.max() ?? 0) < (ink.red.min() ?? 0))
    }

    @Test("A name that fits is drawn in full", arguments: ["SETUP.EX_", "notes.txt_", "Combo 01x01.avi", "تقرير.pdf"])
    func fitsAtIntrinsicWidth(name: String) {
        let probe = Self.label(name, width: 0)
        let tight = Self.ink(of: Self.label(name, width: probe.intrinsicContentSize.width))
        let wide = Self.ink(of: Self.label(name, width: probe.intrinsicContentSize.width + 100))

        #expect(tight.red.count == wide.red.count)
        #expect(tight.other.count == wide.other.count)
    }

    @Test("Highlight colors the match without changing the size")
    func highlight() {
        let label = Self.label(Self.combo, width: 200)
        let size = label.intrinsicContentSize

        label.setHighlight("combo", color: .blue)

        #expect(!Self.ink(of: label).blue.isEmpty)
        #expect(label.intrinsicContentSize == size)
        #expect(label.textColor == .black)
    }

    @Test("Resetting the text clears the highlight")
    func resetClearsHighlight() {
        let label = Self.label(Self.combo, width: 200)

        label.setHighlight("combo", color: .blue)
        label.text = ""
        label.setFilename(Self.combo, isDirectory: false)

        #expect(Self.ink(of: label).blue.isEmpty)
    }

    @Test("Plain text assignments still split off the real extension")
    func textSetter() {
        let label = Self.label("seed.txt", width: 300)

        label.text = "invoice\u{202E}fdp.exe"

        #expect(label.hasExtension)
        #expect(label.text == "invoice\u{202E}fdp.exe")

        label.attributedText = NSAttributedString(string: "Combo.avi", attributes: [.foregroundColor: UIColor.blue])

        #expect(label.hasExtension)
        #expect(Self.ink(of: label).blue.isEmpty)
    }

    @Test("lineBreakMode picks the end of the basename that stays", arguments: [true, false])
    func truncationEnd(keepsHead: Bool) {
        let label = Self.label(Self.combo, width: 160, mode: keepsHead ? .byTruncatingTail : .byTruncatingHead)

        label.setHighlight("Combo", color: .blue)

        #expect(Self.ink(of: label).blue.isEmpty == !keepsHead)
    }

    @Test("Multi-line names without an extension size like a UILabel")
    func multiLineFolder() {
        let name = "Holiday photos from the summer 2026 trip"
        let label = NCFilenameUILabel()
        let plain = UILabel()

        for view in [label, plain] {
            view.numberOfLines = 2
            view.lineBreakMode = .byWordWrapping
            view.textAlignment = .center
            view.font = .preferredFont(forTextStyle: .callout)
        }

        label.setFilename(name, isDirectory: true)
        plain.text = name

        let fitting = CGSize(width: 120, height: CGFloat.greatestFiniteMagnitude)

        #expect(!label.hasExtension)
        #expect(label.sizeThatFits(fitting) == plain.sizeThatFits(fitting))
    }

    // MARK: - Helpers

    private static func label(_ name: String, width: Double, rtl: Bool = false, mode: NSLineBreakMode = .byTruncatingMiddle) -> NCFilenameUILabel {
        let label = NCFilenameUILabel()
        // Keep layout and rasterization on the same pixel grid for these offscreen labels.
        label.traitOverrides.displayScale = 3
        label.contentScaleFactor = label.traitOverrides.displayScale

        if rtl {
            label.semanticContentAttribute = .forceRightToLeft
        }

        label.lineBreakMode = mode
        label.font = .preferredFont(forTextStyle: .callout)
        label.textColor = .black
        label.extensionColor = .red
        label.setFilename(name, isDirectory: false)
        label.frame = CGRect(x: 0, y: 0, width: width, height: label.intrinsicContentSize.height)

        return label
    }

    /// Pixel columns holding extension (red), highlight (blue) and other ink at the layer's backing scale.
    private static func ink(of view: UIView) -> (red: [Int], blue: [Int], other: [Int]) {
        let scale = view.layer.contentsScale
        let width = max(Int(ceil(view.bounds.width * scale)), 1)
        let height = max(Int(ceil(view.bounds.height * scale)), 1)

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return ([], [], [])
        }

        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)

        UIGraphicsPushContext(context)
        view.layer.render(in: context)
        UIGraphicsPopContext()

        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return ([], [], []) }

        var red = Set<Int>()
        var blue = Set<Int>()
        var other = Set<Int>()

        for y in 0..<height {
            for x in 0..<width {
                let pixel = data + (y * width + x) * 4
                let (r, g, b) = (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))

                if r == 255, g == b, g < 200 {
                    red.insert(x)
                } else if b == 255, r == g, r < 200 {
                    blue.insert(x)
                } else if min(r, g, b) < 200 {
                    other.insert(x)
                }
            }
        }

        return (red.sorted(), blue.sorted(), other.sorted())
    }
}
