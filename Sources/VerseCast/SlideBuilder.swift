import Foundation

enum SlideBuilder {
    /// Title → key points → scripture slides → applications → closing.
    static func build(from notes: SermonNotes, references: [VerseRef]) -> [Slide] {
        var slides: [Slide] = []
        slides.append(Slide(kind: .title, title: notes.title.isEmpty ? "Sermon" : notes.title, body: notes.scriptures.prefix(3).joined(separator: " · ")))
        if !notes.summary.isEmpty { slides.append(Slide(kind: .text, title: "Overview", body: notes.summary)) }
        for (i, point) in notes.keyPoints.enumerated() {
            slides.append(Slide(kind: .point, title: "Point \(i + 1)", body: point))
        }
        var seen = Set<VerseRef>()
        for ref in references where seen.insert(ref).inserted {
            slides.append(Slide(kind: .verse, title: ref.label, ref: ref))
        }
        if !notes.applications.isEmpty {
            slides.append(Slide(kind: .text, title: "Live it out", body: notes.applications.map { "• \($0)" }.joined(separator: "\n")))
        }
        if !notes.questions.isEmpty {
            slides.append(Slide(kind: .text, title: "Discuss", body: notes.questions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")))
        }
        return slides
    }
}
