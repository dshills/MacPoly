import AppKit
import SwiftUI
import PolyCore

@MainActor
final class TextStudioCommands {
    weak var field: NSTextView?

    func find(replace: Bool) {
        guard let field else { return }
        field.window?.makeFirstResponder(field)
        let sender = NSMenuItem()
        sender.tag = (replace ? NSTextFinder.Action.showReplaceInterface : .showFindInterface).rawValue
        field.performTextFinderAction(sender)
    }

    func reveal(_ number: Int) {
        guard let field, let range = TextLineMap(field.string).range(line:number) else { return }
        field.window?.makeFirstResponder(field)
        field.setSelectedRange(range)
        field.scrollRangeToVisible(range)
    }
}

private final class TextNumberRuler: NSRulerView {
    var lines = TextLineMap("")

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let text = clientView as? NSTextView, let layout = text.layoutManager,
              let container = text.textContainer else { return }
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs = layout.glyphRange(forBoundingRect:visible,in:container)
        let chars = layout.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil)
        let first = lines.number(at:chars.location)
        let last = lines.number(at:NSMaxRange(chars))
        let attributes: [NSAttributedString.Key:Any] = [
            .font:NSFont.monospacedDigitSystemFont(ofSize:11,weight:.regular),
            .foregroundColor:NSColor.secondaryLabelColor
        ]
        for number in first...last {
            let index = lines.starts[number-1]
            let fragment: NSRect
            if index >= text.string.utf16.count {
                fragment = layout.extraLineFragmentRect
            } else {
                fragment = layout.lineFragmentRect(forGlyphAt:layout.glyphIndexForCharacter(at:index),effectiveRange:nil)
            }
            let point = convert(NSPoint(x:0,y:fragment.midY + origin.y),from:text)
            let label = String(number) as NSString
            let size = label.size(withAttributes:attributes)
            label.draw(at:NSPoint(x:ruleThickness-size.width-7,y:point.y-size.height/2),withAttributes:attributes)
        }
    }
}

/// Local undo, native Find/Replace and temporary syntax attributes. The
/// attributed presentation never enters a command or the package.
struct TextStudioBuffer: NSViewRepresentable {
    @Binding var text: String
    let python: Bool
    let commands: TextStudioCommands
    let help: String

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: TextStudioBuffer
        private let undo = UndoManager()
        init(_ owner: TextStudioBuffer) {
            self.owner = owner
            undo.levelsOfUndo = 100
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textView(_ view: NSTextView, shouldChangeTextInRanges ranges: [NSValue],
                      replacementStrings strings: [String]?) -> Bool {
            guard let strings, !strings.isEmpty else { return true }
            var size = view.string.utf8.count
            let existing = view.string as NSString
            for (index,value) in ranges.enumerated() {
                let string = strings[min(index,strings.count-1)], range = value.rangeValue
                guard range.location >= 0, range.location <= existing.length,
                      range.length <= existing.length-range.location,
                      !string.utf8.contains(0), string.utf8.count <= TextBlock.maximumBytes else {
                    NSSound.beep()
                    return false
                }
                size += string.utf8.count - existing.substring(with:range).utf8.count
                if size > TextBlock.maximumBytes { NSSound.beep(); return false }
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextView else { return }
            owner.text = field.string
            decorate(field)
        }

        func decorate(_ field: NSTextView) {
            let map = TextLineMap(field.string,colorPython:owner.python)
            if let ruler = field.enclosingScrollView?.verticalRulerView as? TextNumberRuler {
                ruler.lines = map
                ruler.needsDisplay = true
            }
            guard let layout = field.layoutManager else { return }
            layout.removeTemporaryAttribute(.foregroundColor,forCharacterRange:NSRange(location:0,length:map.length))
            for (range,style) in map.tokens {
                let color: NSColor
                switch style {
                case .comment: color = .systemGreen
                case .keyword: color = .systemPurple
                case .string: color = .systemRed
                case .number: color = .systemBlue
                }
                layout.addTemporaryAttribute(.foregroundColor,value:color,forCharacterRange:range)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let field = scroll.documentView as? NSTextView else { return scroll }
        field.isRichText = false
        field.importsGraphics = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isAutomaticDataDetectionEnabled = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.allowsUndo = true
        field.usesFindBar = true
        field.isIncrementalSearchingEnabled = true
        field.font = NSFont.monospacedSystemFont(ofSize:13,weight:.regular)
        field.textContainerInset = NSSize(width:6,height:7)
        field.setAccessibilityHelp(help)
        field.setAccessibilityLabel("Text block contents")
        field.setAccessibilityIdentifier("textStudio.source")
        field.string = text
        field.delegate = context.coordinator
        commands.field = field
        let ruler = TextNumberRuler(scrollView:scroll,orientation:.verticalRuler)
        ruler.clientView = field
        ruler.ruleThickness = 56
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.decorate(field)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let previous = context.coordinator.owner.python
        context.coordinator.owner = self
        guard let field = scroll.documentView as? NSTextView else { return }
        field.setAccessibilityHelp(help)
        if !field.string.utf8.elementsEqual(text.utf8) {
            field.string = text
            field.undoManager?.removeAllActions()
            context.coordinator.decorate(field)
        } else if previous != python {
            context.coordinator.decorate(field)
        }
    }
}
