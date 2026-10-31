import SwiftUI

/// Book → chapter → verse, by clicking. Each pick moves the chapter list and Preview straight away.
struct BookPicker: View {
    @EnvironmentObject var state: AppState

    private var book: Int { state.browseBook }
    private var chapter: Int { state.browseChapter }
    private var chapters: Int { state.translation?.lastChapter(book) ?? 0 }
    private var verses: Int { state.translation?.lastVerse(book, chapter) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                List(selection: Binding<Int?>(get: { book }, set: { if let b = $0 { state.goTo(VerseRef(book: b, chapter: 1, start: 1)) } })) {
                    Section("Old Testament") { ForEach(1...39, id: \.self) { Text(Canon.name($0)).tag($0).id($0) } }
                    Section("New Testament") { ForEach(40...66, id: \.self) { Text(Canon.name($0)).tag($0).id($0) } }
                }
                .task { try? await Task.sleep(for: .milliseconds(80)); proxy.scrollTo(book, anchor: .center) }   // after the list has laid out
            }
            .frame(width: 200)
            Divider()
            numbers("Chapter", count: chapters, selected: chapter) { state.goTo(VerseRef(book: book, chapter: $0, start: 1)) }
            Divider()
            numbers("Verse", count: verses, selected: state.selStart ?? 0) { state.goTo(VerseRef(book: book, chapter: chapter, start: $0)) }
        }
        .frame(width: 680, height: 440)
    }

    private func numbers(_ title: String, count: Int, selected: Int, pick: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).padding(.horizontal, 12).padding(.top, 10)
            if count == 0 {
                Text("Not in this translation").font(.callout).foregroundStyle(UI.dim).padding(12)
                Spacer()
            } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36), spacing: 4)], spacing: 4) {
                    ForEach(1...count, id: \.self) { n in
                        Button("\(n)") { pick(n) }
                            .buttonStyle(.plain).font(.callout.monospacedDigit())
                            .frame(width: 36, height: 30)
                            .background(n == selected ? Color.accentColor : UI.raised, in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(n == selected ? Color(nsColor: .selectedMenuItemTextColor) : .primary)
                    }
                }
                .padding(10)
            }
            }
        }
        .frame(width: 236)
    }
}
