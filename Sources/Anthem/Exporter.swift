import AppKit
import CoreText
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum Exporter {
    // MARK: Markdown

    static func markdown(title: String, date: Date, notes: SermonNotes, transcript: String?) -> String {
        var md = "# \(notes.title.isEmpty ? title : notes.title)\n\n*\(date.formatted(date: .long, time: .omitted))*\n\n"
        if !notes.summary.isEmpty { md += "## Summary\n\n\(notes.summary)\n\n" }
        func list(_ heading: String, _ items: [String], numbered: Bool = false) {
            guard !items.isEmpty else { return }
            md += "## \(heading)\n\n" + items.enumerated().map { numbered ? "\($0.offset + 1). \($0.element)" : "- \($0.element)" }.joined(separator: "\n") + "\n\n"
        }
        list("Scripture", notes.scriptures)
        list("Key points", notes.keyPoints, numbered: true)
        list("Applications", notes.applications)
        list("Discussion questions", notes.questions, numbered: true)
        if let transcript, !transcript.isEmpty { md += "## Transcript\n\n\(transcript)\n" }
        return md
    }

    // MARK: Notes PDF (CoreText pagination)

    static func notesPDF(title: String, date: Date, notes: SermonNotes) -> Data? {
        let text = NSMutableAttributedString()
        func add(_ s: String, size: CGFloat, bold: Bool = false, color: NSColor = .black, after: CGFloat = 8) {
            let p = NSMutableParagraphStyle(); p.paragraphSpacing = after; p.lineSpacing = 2
            text.append(NSAttributedString(string: s + "\n", attributes: [
                .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
                .foregroundColor: color, .paragraphStyle: p]))
        }
        func section(_ h: String, _ items: [String], numbered: Bool) {
            guard !items.isEmpty else { return }
            add(h, size: 15, bold: true, color: .systemIndigo, after: 4)
            for (i, item) in items.enumerated() { add(numbered ? "\(i + 1).  \(item)" : "•  \(item)", size: 12, after: 5) }
            add("", size: 6)
        }
        add(notes.title.isEmpty ? title : notes.title, size: 26, bold: true, after: 2)
        add(date.formatted(date: .long, time: .omitted), size: 11, color: .gray, after: 14)
        if !notes.summary.isEmpty { add("Summary", size: 15, bold: true, color: .systemIndigo, after: 4); add(notes.summary, size: 12, after: 12) }
        section("Scripture", notes.scriptures, numbered: false)
        section("Key points", notes.keyPoints, numbered: true)
        section("Applications", notes.applications, numbered: false)
        section("Discussion questions", notes.questions, numbered: true)

        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        var location = 0
        while location < text.length {
            ctx.beginPDFPage(nil)
            let path = CGPath(rect: box.insetBy(dx: 54, dy: 54), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
            let visible = CTFrameGetVisibleStringRange(frame)
            ctx.endPDFPage()
            if visible.length == 0 { break }
            location += visible.length
        }
        ctx.closePDF()
        return data as Data
    }

    // MARK: Slides PDF (one vector page per slide, rendered through the live theme)

    static func slidesPDF(slides: [Slide], translation: Translation?, theme: Theme) -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: OutputCanvas.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        for slide in slides {
            let renderer = ImageRenderer(content: OutputCanvas(content: .slide(slide), translation: translation, theme: theme, animated: false))
            ctx.beginPDFPage(nil)
            renderer.render { _, draw in draw(ctx) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    // MARK: Save panel

    static func save(_ data: Data, suggestedName: String, type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [type]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}
