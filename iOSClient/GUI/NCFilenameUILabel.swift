// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Label for file names that keeps the real extension visible right after the truncated basename.
///
/// Basename and extension are separate CoreText lines, so Bidirectional tricks in the name cannot move or hide the extension.
/// Only the basename is truncated, at the end that `lineBreakMode` names. Unsplit names with `numberOfLines != 1` render as a plain UILabel.
final class NCFilenameUILabel: UILabel {
    /// Extension color; `nil` uses `textColor`.
    var extensionColor: UIColor? {
        didSet {
            setNeedsDisplay()
        }
    }

    var hasExtension: Bool {
        parts.fileExtension != nil
    }

    private var parts = NCFilenameParts("", isDirectory: false)
    private var highlightTerm: String?
    private var highlightColor: UIColor?
    private var content: Content?
    private var naturalLayout: (leftToRight: Bool, layout: Layout)?
    private var fittedLayout: (maxWidth: CGFloat, leftToRight: Bool, layout: Layout)?

    private nonisolated static let truncationTokenKey = NSAttributedString.Key("NCFilenameUILabelTruncationToken")
    private nonisolated static let highlightKey = NSAttributedString.Key("NCFilenameUILabelHighlight")
    private nonisolated static let colorFromContextKey = NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String)

    private struct KerningPair: Hashable {
        let font: UIFont
        let characters: String
    }

    private static var kerningCache: [KerningPair: CGFloat] = [:]

    /// Color-free CoreText state for the current name, highlight and font.
    private final class Content {
        let font: UIFont
        let titleText: NSAttributedString
        let titleLine: CTLine
        let graphemeOffsets: [Int]
        let extensionText: NSString?
        let extensionLine: CTLine?
        let extensionWidth: CGFloat
        let extensionInk: CGRect
        let token: NSAttributedString
        let tokenWidth: CGFloat

        private(set) lazy var graphemeAdvances: [CGFloat] = NCFilenameUILabel.graphemeAdvances(of: titleLine, offsets: graphemeOffsets)

        init(parts: NCFilenameParts, highlight: NSRange?, font: UIFont) {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, NCFilenameUILabel.colorFromContextKey: true]
            let titleText = NSMutableAttributedString(string: parts.title, attributes: attributes)

            if let highlight {
                titleText.addAttribute(NCFilenameUILabel.highlightKey, value: true, range: highlight)
            }

            var tokenAttributes = attributes
            tokenAttributes[NCFilenameUILabel.truncationTokenKey] = true

            self.font = font
            self.titleText = titleText
            self.titleLine = CTLineCreateWithAttributedString(titleText)
            self.graphemeOffsets = NCFilenameUILabel.graphemeOffsets(of: parts.title as NSString)
            self.extensionText = parts.fileExtension as NSString?
            self.extensionLine = parts.fileExtension.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attributes)) }
            self.extensionWidth = extensionLine.map(NCFilenameUILabel.width(of:)) ?? 0
            self.extensionInk = extensionLine.map(NCFilenameUILabel.inkBounds(of:)) ?? .null
            self.token = NSAttributedString(string: "\u{2026}", attributes: tokenAttributes)
            self.tokenWidth = NCFilenameUILabel.width(of: CTLineCreateWithAttributedString(token))
        }
    }

    private struct Layout {
        var titleLine: CTLine?
        var extensionLine: CTLine?
        var titleX: CGFloat = 0
        var extensionX: CGFloat = 0
        var width: CGFloat = 0
        var trailingBearing: CGFloat = 0
        /// Ink drawn past the trailing advance (e.g. "_"); the natural size must include it.
        var trailingOverhang: CGFloat = 0

        /// Ink may use the blank side bearing at the free (trailing) edge.
        func fits(_ maxWidth: CGFloat) -> Bool {
            width - trailingBearing <= maxWidth
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        registerForTraitChanges([UITraitLayoutDirection.self, UITraitDisplayScale.self, UITraitLegibilityWeight.self, UITraitPreferredContentSizeCategory.self]) { (label: NCFilenameUILabel, _) in
            label.layoutDidChange()
        }
    }

    // MARK: - Content

    func setFilename(_ filename: String, isDirectory: Bool) {
        let parts = NCFilenameParts(filename, isDirectory: isDirectory)

        guard parts != self.parts || super.text != parts.displayName else { return }

        self.parts = parts

        super.text = parts.displayName
        contentDidChange()
    }

    /// Colors the first case-insensitive match of `term` in the basename (the whole name when it is not split).
    func setHighlight(_ term: String?, color: UIColor?) {
        let term = term?.isEmpty == false ? term : nil

        if term != highlightTerm {
            highlightTerm = term
            resetContent()
            setNeedsDisplay()
        }

        if color != highlightColor {
            highlightColor = color
            setNeedsDisplay()
        }
    }

    /// Plain assignments are treated as a file name, so a real extension still stays separate; they also clear the highlight.
    override var text: String? {
        get { super.text }
        set {
            let name = newValue ?? ""

            guard name != (super.text ?? "") else { return }

            highlightTerm = nil
            setFilename(name, isDirectory: false)
        }
    }

    /// Attributes are ignored; use `setHighlight(_:color:)` and `extensionColor`.
    override var attributedText: NSAttributedString? {
        get { super.attributedText }
        set {
            text = newValue?.string
        }
    }

    override var numberOfLines: Int {
        didSet {
            layoutDidChange()
        }
    }

    override var lineBreakMode: NSLineBreakMode {
        didSet {
            fittedLayout = nil
            setNeedsDisplay()
        }
    }

    override var semanticContentAttribute: UISemanticContentAttribute {
        didSet {
            layoutDidChange()
        }
    }

    /// Multi-line names without an extension (grid folders) keep UILabel's own wrapping.
    private var usesSystemRendering: Bool {
        parts.fileExtension == nil && numberOfLines != 1
    }

    private func contentDidChange() {
        resetContent()
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }

    private func resetContent() {
        content = nil
        naturalLayout = nil
        fittedLayout = nil
    }

    private func layoutDidChange() {
        naturalLayout = nil
        fittedLayout = nil
        invalidateIntrinsicContentSize()
        setNeedsDisplay()
    }

    /// Rebuilt lazily, also when UIKit swaps the font for Dynamic Type or Bold Text.
    private func currentContent() -> Content? {
        guard !parts.displayName.isEmpty else { return nil }

        if let content, content.font.isEqual(font) {
            return content
        }

        var highlight: NSRange?

        if let highlightTerm {
            let range = (parts.title as NSString).range(of: highlightTerm, options: [.caseInsensitive])

            highlight = range.location == NSNotFound ? nil : range
        }

        let content = Content(parts: parts, highlight: highlight, font: font)

        self.content = content
        naturalLayout = nil
        fittedLayout = nil

        return content
    }

    // MARK: - Sizing

    override var intrinsicContentSize: CGSize {
        guard !usesSystemRendering, let naturalSize else { return super.intrinsicContentSize }

        return naturalSize
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard !usesSystemRendering, let naturalSize else { return super.sizeThatFits(size) }

        return naturalSize
    }

    /// Untruncated size, with UILabel's single-line height.
    private var naturalSize: CGSize? {
        guard let content = currentContent() else { return nil }

        let layout = natural(content)

        return CGSize(width: pixelCeil(layout.width + layout.trailingOverhang), height: pixelCeil(content.font.lineHeight))
    }

    private var isLeftToRight: Bool {
        effectiveUserInterfaceLayoutDirection == .leftToRight
    }

    private func natural(_ content: Content) -> Layout {
        let leftToRight = isLeftToRight

        if let naturalLayout, naturalLayout.leftToRight == leftToRight {
            return naturalLayout.layout
        }

        let layout = place(content.titleLine, text: content.titleText.string as NSString, content: content, leftToRight: leftToRight)

        naturalLayout = (leftToRight, layout)

        return layout
    }

    private func fitted(_ content: Content, maxWidth: CGFloat) -> Layout {
        let leftToRight = isLeftToRight
        let full = natural(content)

        if full.fits(maxWidth + 0.5 / scale) {
            return full
        }

        if let fittedLayout, fittedLayout.maxWidth == maxWidth, fittedLayout.leftToRight == leftToRight {
            return fittedLayout.layout
        }

        let layout = truncated(content, maxWidth: maxWidth, leftToRight: leftToRight)

        fittedLayout = (maxWidth, leftToRight, layout)

        return layout
    }

    // MARK: - Drawing

    override func drawText(in rect: CGRect) {
        guard !usesSystemRendering else {
            super.drawText(in: rect)
            return
        }

        guard let content = currentContent(), let context = UIGraphicsGetCurrentContext() else { return }

        let leftToRight = isLeftToRight
        let layout = fitted(content, maxWidth: bounds.width)
        let originX = alignedOriginX(contentWidth: layout.width, leftToRight: leftToRight)
        let textHeight = pixelCeil(content.font.lineHeight)
        let baselineY = pixelRound((bounds.height - textHeight) / 2 + content.font.ascender)
        let titleCGColor = textColor.resolvedColor(with: traitCollection).cgColor
        let extensionCGColor = (extensionColor ?? textColor).resolvedColor(with: traitCollection).cgColor
        let highlightCGColor = (highlightColor ?? textColor).resolvedColor(with: traitCollection).cgColor

        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

        // Only when not even the extension fits.
        if !layout.fits(bounds.width + 0.5 / scale) {
            context.clip(to: bounds.insetBy(dx: 0, dy: -bounds.height))
        }

        if let line = layout.titleLine {
            draw(line, at: CGPoint(x: originX + layout.titleX, y: baselineY), in: context) { attributes in
                attributes[Self.highlightKey] != nil ? highlightCGColor : titleCGColor
            }
        }

        if let line = layout.extensionLine {
            draw(line, at: CGPoint(x: originX + layout.extensionX, y: baselineY), in: context) { _ in extensionCGColor }
        }

        context.restoreGState()
    }

    /// Draws run by run so colors are resolved at draw time instead of being baked into the cached lines.
    private func draw(_ line: CTLine, at origin: CGPoint, in context: CGContext, color: (NSDictionary) -> CGColor) {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return }

        for run in runs {
            context.setFillColor(color(CTRunGetAttributes(run) as NSDictionary))
            context.textPosition = origin
            CTRunDraw(run, context, CFRange(location: 0, length: 0))
        }
    }

    private func alignedOriginX(contentWidth: CGFloat, leftToRight: Bool) -> CGFloat {
        let free = bounds.width - contentWidth

        // Overflowing content keeps its leading edge.
        if free < 0 {
            return leftToRight ? 0 : free
        }

        switch textAlignment {
        case .left:
            return 0

        case .right:
            return free

        case .center:
            return free / 2

        default:
            return leftToRight ? 0 : free
        }
    }

    // MARK: - Truncation

    /// Which ends of the basename survive truncation.
    private var keptEnds: (head: Bool, tail: Bool) {
        switch lineBreakMode {
        case .byTruncatingHead:
            return (false, true)

        case .byTruncatingMiddle:
            return (true, true)

        default:
            return (true, false)
        }
    }

    /// Truncates only the basename so that basename + extension fit into `maxWidth`.
    private func truncated(_ content: Content, maxWidth: CGFloat, leftToRight: Bool) -> Layout {
        let offsets = content.graphemeOffsets
        let advances = content.graphemeAdvances
        let count = advances.count
        let ends = keptEnds
        var budget = maxWidth - (natural(content).width - Self.width(of: content.titleLine)) - content.tokenWidth
        var failed = Set<Int>()

        func measure(_ split: Split) -> Layout? {
            guard !failed.contains(split.key) else { return nil }

            let titleText = content.titleText
            let string = titleText.string as NSString
            var headEnd = offsets[split.head]
            var tailStart = offsets[count - split.tail]

            // No blank next to the ellipsis.
            while headEnd > 0, Self.isWhitespace(string.character(at: headEnd - 1)) {
                headEnd -= 1
            }

            while tailStart < string.length, Self.isWhitespace(string.character(at: tailStart)) {
                tailStart += 1
            }

            let text = NSMutableAttributedString(attributedString: titleText.attributedSubstring(from: NSRange(location: 0, length: headEnd)))

            text.append(content.token)
            text.append(titleText.attributedSubstring(from: NSRange(location: tailStart, length: titleText.length - tailStart)))

            let layout = place(CTLineCreateWithAttributedString(text), text: text.string as NSString, content: content, leftToRight: leftToRight)

            if layout.fits(maxWidth) {
                return layout
            }

            failed.insert(split.key)
            budget = min(budget, split.width) - max(layout.width - layout.trailingBearing - maxWidth, 0.5)

            return nil
        }

        // Estimate from the advances; on overflow, shrink the budget by the measured overshoot.
        var split = Self.initialSplit(advances, budget: budget, ends: ends)
        var fitting = measure(split)

        while fitting == nil, split.head + split.tail > 0 {
            var smaller = Self.initialSplit(advances, budget: budget, ends: ends)

            if smaller.head + smaller.tail >= split.head + split.tail {
                smaller = split.removingLast(advances)
            }

            split = smaller
            fitting = measure(split)
        }

        guard var result = fitting else {
            // Not even the ellipsis fits: keep the extension whole.
            return place(nil, text: "", content: content, leftToRight: leftToRight)
        }

        // Estimates ignore shaping across the cut, so try one more grapheme while the measured slack allows it.
        growing: while split.head + split.tail < count - 1 {
            let slack = maxWidth - result.width + result.trailingBearing
            let order = split.headWidth <= split.tailWidth ? [true, false] : [false, true]

            for addHead in order where addHead ? ends.head : ends.tail {
                let grown = split.adding(head: addHead, advances)

                guard grown.width - split.width <= slack + 1, let layout = measure(grown) else { continue }

                split = grown
                result = layout
                continue growing
            }

            break
        }

        return result
    }

    private struct Split {
        var head = 0
        var tail = 0
        var headWidth: CGFloat = 0
        var tailWidth: CGFloat = 0

        var width: CGFloat {
            headWidth + tailWidth
        }

        var key: Int {
            head << 20 | tail
        }

        func adding(head addHead: Bool, _ advances: [CGFloat]) -> Split {
            var split = self

            if addHead {
                split.headWidth += advances[head]
                split.head += 1
            } else {
                split.tailWidth += advances[advances.count - 1 - tail]
                split.tail += 1
            }

            return split
        }

        /// Drops a grapheme from the wider side.
        func removingLast(_ advances: [CGFloat]) -> Split {
            var split = self

            if tail == 0 || (head > 0 && headWidth >= tailWidth) {
                split.head -= 1
                split.headWidth -= advances[split.head]
            } else {
                split.tail -= 1
                split.tailWidth -= advances[advances.count - 1 - split.tail]
            }

            return split
        }
    }

    /// Fills `budget` from the kept ends, the narrower side first; a side stops at its first grapheme that does not fit.
    private static func initialSplit(_ advances: [CGFloat], budget: CGFloat, ends: (head: Bool, tail: Bool)) -> Split {
        var split = Split()
        var headOpen = ends.head
        var tailOpen = ends.tail

        while headOpen || tailOpen, split.head + split.tail < advances.count - 1 {
            let addHead = headOpen && (!tailOpen || split.headWidth <= split.tailWidth)
            let grown = split.adding(head: addHead, advances)

            if grown.width <= budget {
                split = grown
            } else if addHead {
                headOpen = false
            } else {
                tailOpen = false
            }
        }

        return split
    }

    // MARK: - Placement

    /// Puts the extension after the title (before it in RTL) with the font's pair kerning, but always two pixels clear of the title's ink.
    private func place(_ titleLine: CTLine?, text: NSString, content: Content, leftToRight: Bool) -> Layout {
        let titleWidth = titleLine.map(Self.width(of:)) ?? 0

        guard let extensionLine = content.extensionLine, let extensionText = content.extensionText else {
            return Layout(titleLine: titleLine, width: titleWidth)
        }

        let extensionWidth = content.extensionWidth
        let extensionInk = content.extensionInk
        var layout = Layout(titleLine: titleLine, extensionLine: extensionLine, width: extensionWidth)

        // Glyphs that overhang their advance (e.g. "_") must not count as free space.
        if !extensionInk.isEmpty {
            let bearing = leftToRight ? extensionWidth - extensionInk.maxX : extensionInk.minX

            layout.trailingBearing = min(max(bearing, 0), content.font.pointSize / 4)
            layout.trailingOverhang = min(max(-bearing, 0), content.font.pointSize / 4)
        }

        guard let titleLine else { return layout }

        let titleInk = Self.inkBounds(of: titleLine)
        let separation = 2 / scale

        if leftToRight {
            var offset = titleWidth + kerning(between: titleLine, text, and: extensionLine, extensionText, font: content.font)

            if !titleInk.isEmpty, !extensionInk.isEmpty {
                offset = max(offset, titleInk.maxX + separation - extensionInk.minX)
            }

            layout.extensionX = offset
            layout.width = offset + extensionWidth
        } else {
            var offset = extensionWidth

            if !titleInk.isEmpty, !extensionInk.isEmpty {
                offset = max(offset, extensionInk.maxX + separation - titleInk.minX)
            }

            layout.titleX = offset
            layout.width = offset + titleWidth
        }

        return layout
    }

    /// Pair kerning of the two glyphs that meet at the boundary, as one line of text would apply it.
    private func kerning(between titleLine: CTLine, _ titleText: NSString, and extensionLine: CTLine, _ extensionText: NSString, font: UIFont) -> CGFloat {
        guard let left = Self.edgeCharacter(of: titleLine, text: titleText, trailing: true),
              let right = Self.edgeCharacter(of: extensionLine, text: extensionText, trailing: false),
              left.leftToRight, right.leftToRight else { return 0 }

        let key = KerningPair(font: font, characters: left.character + right.character)

        if let value = Self.kerningCache[key] {
            return value
        }

        func lineWidth(_ string: String) -> CGFloat {
            Self.width(of: CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font])))
        }

        let limit = font.pointSize / 4
        let value = min(max(lineWidth(key.characters) - lineWidth(left.character) - lineWidth(right.character), -limit), limit)

        if Self.kerningCache.count >= 512 {
            Self.kerningCache.removeAll()
        }

        Self.kerningCache[key] = value

        return value
    }

    // MARK: - CoreText helpers

    private var scale: CGFloat {
        max(traitCollection.displayScale, 1)
    }

    private func pixelCeil(_ value: CGFloat) -> CGFloat {
        ceil(value * scale - 0.001) / scale
    }

    private func pixelRound(_ value: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }

    /// The character drawn at the visual left or right end of `line`, and whether its run is left-to-right.
    private nonisolated static func edgeCharacter(of line: CTLine, text: NSString, trailing: Bool) -> (character: String, leftToRight: Bool)? {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return nil }

        for run in trailing ? runs.reversed() : runs {
            let count = CTRunGetGlyphCount(run)

            guard count > 0 else { continue }

            let leftToRight = !CTRunGetStatus(run).contains(.rightToLeft)
            let attributes = CTRunGetAttributes(run) as NSDictionary

            if attributes[truncationTokenKey] != nil {
                return ("\u{2026}", leftToRight)
            }

            var index: CFIndex = 0

            CTRunGetStringIndices(run, CFRange(location: trailing ? count - 1 : 0, length: 1), &index)

            guard index < text.length else { return nil }

            return (text.substring(with: text.rangeOfComposedCharacterSequence(at: index)), leftToRight)
        }

        return nil
    }

    private nonisolated static func isWhitespace(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map(CharacterSet.whitespaces.contains) ?? false
    }

    private nonisolated static func graphemeOffsets(of text: NSString) -> [Int] {
        var offsets: [Int] = []

        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byComposedCharacterSequences, .substringNotRequired]) { _, range, _, _ in
            offsets.append(range.location)
        }

        offsets.append(text.length)

        return offsets
    }

    /// Advance of each grapheme in `line`, attributing every glyph to the grapheme its string index falls in.
    private nonisolated static func graphemeAdvances(of line: CTLine, offsets: [Int]) -> [CGFloat] {
        var advances = [CGFloat](repeating: 0, count: offsets.count - 1)

        guard !advances.isEmpty, let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return advances }

        for run in runs {
            let count = CTRunGetGlyphCount(run)
            var indices = [CFIndex](repeating: 0, count: count)
            var sizes = [CGSize](repeating: .zero, count: count)

            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &sizes)

            for (index, size) in zip(indices, sizes) {
                var low = 0
                var high = advances.count - 1

                while low < high {
                    let mid = (low + high + 1) / 2

                    if offsets[mid] <= index {
                        low = mid
                    } else {
                        high = mid - 1
                    }
                }

                advances[low] += size.width
            }
        }

        return advances
    }

    private nonisolated static func width(of line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private nonisolated static func inkBounds(of line: CTLine) -> CGRect {
        CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    }
}
