//
//  CodeTextView.swift
//  RCProxy Desktop
//

import AppKit
import SwiftUI

/// Monospaced text with line numbers and JSON colors. Read-only, or editable when given a binding.
///
/// Backed by `NSTextView`, which copes with very long texts and brings the standard find bar (⌘F).
struct CodeTextView: NSViewRepresentable {

    private let text: String
    private let binding: Binding<String>?
    private let highlightsJSON: Bool
    /// 1-based line to point out in the gutter (where the JSON stops being valid).
    private let errorLine: Int?
    /// Occurrences to highlight (custom find bar); the current one is selected and scrolled to.
    private var findMatches: [NSRange] = []
    private var currentFindMatch: Int?
    /// Changes when the find bar moves to an occurrence: only then is it selected and scrolled to (not while typing).
    private var findNavigation = 0
    /// Text of a node picked in the tree, highlighted and scrolled to when `revealNavigation` changes.
    private var revealedRange: NSRange?
    private var revealNavigation = 0
    /// The standard find bar (⌘F) of the text view; off when the screen has its own.
    private var usesNativeFindBar = true

    /// Read-only text.
    init(text: String, highlightsJSON: Bool = true) {
        self.text = text
        self.binding = nil
        self.highlightsJSON = highlightsJSON
        self.errorLine = nil
    }

    /// Editable text.
    init(text: Binding<String>, errorLine: Int? = nil) {
        self.text = text.wrappedValue
        self.binding = text
        self.highlightsJSON = true
        self.errorLine = errorLine
    }

    /// Highlights occurrences found by a find bar of the screen, which replaces the text view's own.
    func findHighlights(_ matches: [NSRange], current: Int?, navigation: Int) -> CodeTextView {
        var copy = self
        copy.findMatches = matches
        copy.currentFindMatch = current
        copy.findNavigation = navigation
        copy.usesNativeFindBar = false
        return copy
    }

    /// Highlights the text of a node picked in the tree, and scrolls to it each time `navigation` changes.
    func revealHighlight(_ range: NSRange?, navigation: Int) -> CodeTextView {
        var copy = self
        copy.revealedRange = range
        copy.revealNavigation = navigation
        return copy
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> CodeEditorView {
        let view = CodeEditorView(isEditable: binding != nil)
        view.textView.delegate = context.coordinator
        context.coordinator.view = view
        context.coordinator.binding = binding
        context.coordinator.lastHandedOver = text
        view.highlightsJSON = highlightsJSON
        view.setText(text)
        view.errorLine = errorLine
        view.textView.usesFindBar = usesNativeFindBar
        view.setHighlights(findMatches, current: currentFindMatch, navigation: findNavigation,
                           revealed: revealedRange, revealNavigation: revealNavigation)
        return view
    }

    func updateNSView(_ view: CodeEditorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.binding = binding
        view.highlightsJSON = highlightsJSON
        if coordinator.hasPendingText {
            // Typed text not handed over yet: the binding is older than the view, unless it was changed
            // from outside (a file reloaded or discarded), which wins.
            if text != coordinator.lastHandedOver {
                coordinator.cancelPendingText()
                coordinator.lastHandedOver = text
                view.setText(text)
            }
        } else if view.textView.string != text {
            coordinator.lastHandedOver = text
            view.setText(text)
        }
        view.errorLine = errorLine
        view.textView.usesFindBar = usesNativeFindBar
        view.setHighlights(findMatches, current: currentFindMatch, navigation: findNavigation,
                           revealed: revealedRange, revealNavigation: revealNavigation)
    }

    /// Asks the editors to hand what was typed over to their bindings now, rather than after the pause.
    static let commitPendingTextNotification = Notification.Name("CodeTextView.commitPendingText")

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var view: CodeEditorView?
        var binding: Binding<String>?
        /// The text last given to, or received from, the binding.
        var lastHandedOver: String?
        private var pendingText: Task<Void, Never>?
        private var commitObserver: (any NSObjectProtocol)?

        /// Below this length, the binding gets every keystroke; above, after a pause in the typing:
        /// copying a large text into the binding at every keystroke makes the typing lag.
        static let immediateLength = 100_000

        var hasPendingText: Bool { pendingText != nil }

        override init() {
            super.init()
            commitObserver = NotificationCenter.default.addObserver(
                forName: CodeTextView.commitPendingTextNotification, object: nil, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handOver() }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let view else { return }
            view.textDidChange()
            guard binding != nil else { return }
            if view.textView.textStorage?.length ?? 0 <= Self.immediateLength {
                handOver()
                return
            }
            pendingText?.cancel()
            pendingText = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self?.handOver()
            }
        }

        /// Gives the text of the view to the binding, now.
        func handOver() {
            pendingText?.cancel()
            pendingText = nil
            guard let view, let binding else { return }
            let text = view.textView.string
            lastHandedOver = text
            if binding.wrappedValue != text {
                binding.wrappedValue = text
            }
        }

        func cancelPendingText() {
            pendingText?.cancel()
            pendingText = nil
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard textView.isEditable else { return false }
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Keep the indentation of the current line.
                let string = textView.string as NSString
                let lineRange = string.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
                var indentation = ""
                var index = lineRange.location
                while index < min(NSMaxRange(lineRange), textView.selectedRange().location) {
                    let character = string.character(at: index)
                    guard character == 0x20 || character == 0x09 else { break }
                    indentation.append(character == 0x20 ? " " : "\t")
                    index += 1
                }
                textView.insertText("\n" + indentation, replacementRange: textView.selectedRange())
                return true
            case #selector(NSResponder.insertTab(_:)):
                textView.insertText("  ", replacementRange: textView.selectedRange())
                return true
            default:
                return false
            }
        }
    }
}

/// A text view in a scroll view, with a gutter of line numbers on its left.
final class CodeEditorView: NSView {

    let textView: NSTextView
    private let scrollView = NSScrollView()
    private let gutter = LineNumberGutterView()
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let isEditable: Bool
    /// Bumped at every change of the text: colors computed for an older text are dropped.
    private var generation = 0
    private var pendingHighlight: Task<Void, Never>?

    var highlightsJSON = true {
        didSet { if highlightsJSON != oldValue { highlight() } }
    }

    var errorLine: Int? {
        didSet {
            guard errorLine != oldValue else { return }
            gutter.errorLine = errorLine
            gutter.needsDisplay = true
        }
    }

    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: Self.font, .foregroundColor: NSColor.labelColor]
    }

    init(isEditable: Bool) {
        self.isEditable = isEditable

        // TextKit 1: the gutter asks the layout manager where each line is.
        storage.addLayoutManager(layoutManager)
        layoutManager.allowsNonContiguousLayout = true
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        textView = NSTextView(frame: .zero, textContainer: container)

        super.init(frame: .zero)

        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = isEditable
        textView.drawsBackground = isEditable
        textView.backgroundColor = .textBackgroundColor
        textView.font = Self.font
        textView.textColor = .labelColor
        textView.typingAttributes = baseAttributes
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        gutter.textView = textView
        gutter.drawsBackground = isEditable
        addSubview(gutter)
        addSubview(scrollView)

        // The gutter follows the text: scrolling, and lines moving when the width changes.
        scrollView.contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(textGeometryDidChange), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(textGeometryDidChange), name: NSView.frameDidChangeNotification, object: textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let width = gutter.requiredWidth
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scrollView.frame = NSRect(x: width, y: 0, width: max(0, bounds.width - width), height: bounds.height)
    }

    @objc private func textGeometryDidChange() {
        gutter.needsDisplay = true
    }

    // MARK: Highlights

    private var appliedFindMatches: [NSRange] = []
    private var appliedCurrentMatch: Int?
    private var appliedNavigation = 0
    private var appliedRevealed: NSRange?
    private var appliedRevealNavigation = 0

    /// Temporary background colors (the JSON colors stay): the node picked in the tree in the accent color, find
    /// occurrences in yellow and the current one in orange. A node or an occurrence is scrolled to when its
    /// navigation counter changes, not when the text is edited.
    func setHighlights(_ matches: [NSRange], current: Int?, navigation: Int, revealed: NSRange?, revealNavigation: Int) {
        guard matches != appliedFindMatches || current != appliedCurrentMatch || navigation != appliedNavigation
                || revealed != appliedRevealed || revealNavigation != appliedRevealNavigation else { return }
        let findNavigated = navigation != appliedNavigation
        let revealNavigated = revealNavigation != appliedRevealNavigation
        appliedFindMatches = matches
        appliedCurrentMatch = current
        appliedNavigation = navigation
        appliedRevealed = revealed
        appliedRevealNavigation = revealNavigation

        let length = storage.length
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        let revealedRange = revealed.flatMap { NSMaxRange($0) <= length ? $0 : nil }
        if let revealedRange {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.22), forCharacterRange: revealedRange)
        }
        for range in matches where NSMaxRange(range) <= length {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), forCharacterRange: range)
        }
        var currentRange: NSRange?
        if let current, matches.indices.contains(current), NSMaxRange(matches[current]) <= length {
            currentRange = matches[current]
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.55), forCharacterRange: matches[current])
        }

        if revealNavigated, let revealedRange {
            // Caret at the start of the node; a long node is scrolled to its beginning.
            textView.setSelectedRange(NSRange(location: revealedRange.location, length: 0))
            textView.scrollRangeToVisible(NSRange(location: revealedRange.location, length: min(revealedRange.length, 300)))
            textView.showFindIndicator(for: NSRange(location: revealedRange.location, length: min(revealedRange.length, 2_000)))
        } else if findNavigated, let currentRange {
            textView.setSelectedRange(currentRange)
            textView.scrollRangeToVisible(currentRange)
            textView.showFindIndicator(for: currentRange)
        }
    }

    /// Replaces the whole text (new body, or text changed from outside of the view).
    func setText(_ text: String) {
        let selection = textView.selectedRange()
        textView.string = text
        if isEditable {
            // Keep the caret where it was when the text is reloaded under the user.
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        } else {
            textView.scrollToBeginningOfDocument(nil)
        }
        pendingRefresh?.cancel()
        refreshLinesAndColors()
    }

    /// Above this length, lines and colors follow the typing after a pause rather than at every keystroke.
    private static let deferredLength = 100_000
    private var pendingRefresh: Task<Void, Never>?

    /// The characters changed: lines and colors have to follow.
    func textDidChange() {
        textView.typingAttributes = baseAttributes
        guard storage.length > Self.deferredLength else {
            refreshLinesAndColors()
            return
        }
        // Large texts: the characters typed show right away, in the plain color; numbers and colors
        // are computed again once the typing pauses.
        generation += 1
        pendingHighlight?.cancel()
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.refreshLinesAndColors()
        }
    }

    private func refreshLinesAndColors() {
        pendingRefresh = nil
        let previousWidth = gutter.requiredWidth
        gutter.updateLines(for: textView.string)
        if gutter.requiredWidth != previousWidth {
            needsLayout = true
        }
        gutter.needsDisplay = true
        highlight()
    }

    private func highlight() {
        generation += 1
        pendingHighlight?.cancel()
        let text = textView.string
        let length = (text as NSString).length
        textView.typingAttributes = baseAttributes

        guard highlightsJSON, length > 0, length <= JSONSyntax.maxHighlightedLength else {
            resetColors(length: length)
            return
        }

        if length <= 200_000 {
            apply(JSONSyntax.tokens(in: text), expectedLength: length)
        } else {
            // Large bodies: find the tokens away from the main thread; the colors shown meanwhile stay.
            let generation = generation
            pendingHighlight = Task { [weak self] in
                let tokens = await Task.detached(priority: .userInitiated) { JSONSyntax.tokens(in: text) }.value
                guard !Task.isCancelled, let self, self.generation == generation else { return }
                self.apply(tokens, expectedLength: length)
            }
        }
    }

    private func resetColors(length: Int) {
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: length))
        storage.endEditing()
    }

    /// Resets the colors and applies the new ones in a single edit: one layout pass, not two.
    private func apply(_ tokens: [JSONSyntax.Token], expectedLength: Int) {
        guard storage.length == expectedLength else { return }
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: NSRange(location: 0, length: expectedLength))
        for token in tokens where token.location + token.length <= expectedLength {
            storage.addAttribute(.foregroundColor, value: JSONSyntax.color(for: token.kind), range: NSRange(location: token.location, length: token.length))
        }
        storage.endEditing()
    }
}

/// Draws the number of each line next to its first row of text.
final class LineNumberGutterView: NSView {

    weak var textView: NSTextView?
    var errorLine: Int?
    var drawsBackground = false

    /// UTF-16 offset of the first character of each line.
    private var lineStarts: [Int] = [0]
    private var textLength = 0

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    private static let padding: CGFloat = 8

    override var isFlipped: Bool { true }

    /// Wide enough for the largest line number.
    var requiredWidth: CGFloat {
        let digits = max(2, String(lineStarts.count).count)
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: Self.font]).width
        return ceil(CGFloat(digits) * digitWidth) + Self.padding * 2
    }

    func updateLines(for text: String) {
        var starts = [0]
        var offset = 0
        for unit in text.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
        lineStarts = starts
        textLength = offset
    }

    /// The index, in `lineStarts`, of the line holding a character.
    private func lineIndex(containing location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= location {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    override func draw(_ dirtyRect: NSRect) {
        if drawsBackground {
            NSColor.textBackgroundColor.setFill()
            bounds.fill()
        }
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()

        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }

        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        var line = lineIndex(containing: characters.location)
        while line < lineStarts.count {
            let start = lineStarts[line]
            if start > NSMaxRange(characters) { break }

            let fragment: NSRect
            if start >= textLength {
                // The empty line after the last line break (or an empty text).
                fragment = layoutManager.extraLineFragmentRect
                if fragment.height == 0 { break }
            } else {
                let glyph = layoutManager.glyphIndexForCharacter(at: start)
                fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }

            let y = convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: textView).y
            if y > bounds.maxY { break }
            let isError = errorLine == line + 1
            let label = String(line + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: isError ? NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold) : Self.font,
                .foregroundColor: isError ? NSColor.systemRed : NSColor.tertiaryLabelColor
            ]
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: bounds.maxX - Self.padding - size.width, y: y + (fragment.height - size.height) / 2),
                withAttributes: attributes
            )
            line += 1
        }
    }
}
