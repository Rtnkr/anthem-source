import SwiftUI
import UniformTypeIdentifiers

struct SermonsView: View {
    @EnvironmentObject var state: AppState
    @State private var selection: UUID?
    @State private var deleting: UUID?

    var body: some View {
        HSplitView {
            List(state.sessions, selection: $selection) { s in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(s.title).lineLimit(1)
                        if s.id == state.currentID { Text("Current").font(.caption2).padding(.horizontal, 5).background(.green.opacity(0.25), in: Capsule()) }
                    }
                    Text(when(s.started)).font(.caption).foregroundStyle(.secondary)
                }
                .tag(s.id)
                .contextMenu { Button("Delete…", role: .destructive) { deleting = s.id } }
            }
            .frame(minWidth: 220, maxWidth: 280)
            .confirmationDialog("Delete this sermon?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Move to Trash", role: .destructive) { if let id = deleting { state.delete(id) }; deleting = nil }
            } message: {
                Text("Its transcript and notes go to the Trash, so you can still get them back from Finder.")
            }
            .safeAreaInset(edge: .bottom) {
                Button { state.newSession() } label: { Label("New Sermon", systemImage: "plus") }.padding(8)
            }

            Group {
                if let id = selection ?? state.currentID as UUID?, let session = state.sessions.first(where: { $0.id == id }) {
                    SermonDetail(session: session).id(session.id)
                } else {
                    Text("Select a sermon").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 560)
        }
        .onAppear { selection = selection ?? state.currentID }
    }
}

/// "Sun 22 Nov 2026 · 12:30 AM"
func when(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) + " · " + date.formatted(date: .omitted, time: .shortened)
}

private struct SermonDetail: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var speech: SpeechEngine   // observed directly: transcript updates don't redraw the whole app
    let session: SermonSession
    @State private var slideIndex = 0
    @State private var showTranscript = false

    private func binding<T>(_ kp: WritableKeyPath<SermonSession, T>) -> Binding<T> {
        Binding(get: { state.sessions.first { $0.id == session.id }?[keyPath: kp] ?? session[keyPath: kp] },
                set: { v in state.update(session.id) { $0[keyPath: kp] = v } })
    }

    private var live: SermonSession { state.sessions.first { $0.id == session.id } ?? session }

    private func notes() -> Binding<SermonNotes> {
        Binding(get: { live.notes ?? SermonNotes() }, set: { v in state.update(session.id) { $0.notes = v } })
    }

    private func lines(_ kp: WritableKeyPath<SermonNotes, [String]>) -> Binding<String> {
        Binding(get: { notes().wrappedValue[keyPath: kp].joined(separator: "\n") },
                set: { text in
                    var n = notes().wrappedValue
                    n[keyPath: kp] = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                    notes().wrappedValue = n
                })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                TextField("Title", text: binding(\.title)).font(.title2.bold()).textFieldStyle(.plain)
                Text("\(when(live.started)) · \(live.transcript.split(separator: " ").count.formatted()) words · \(live.references.count) verses shown")
                    .font(.caption).foregroundStyle(.secondary)

                DisclosureGroup("Transcript", isExpanded: $showTranscript) {
                    Text(live.id == state.currentID && !speech.displayText.isEmpty ? speech.displayText : live.transcript)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                }

                HStack {
                    Button { state.generateNotes(for: session.id) } label: { Label(live.notes == nil ? "Generate Notes" : "Regenerate Notes", systemImage: "sparkles") }
                        .disabled(state.notesBusy || !state.isPro).help(state.isPro ? "" : "Requires Anthem Pro")
                    if state.notesBusy { ProgressView().controlSize(.small) }
                    Text(state.notesStatus).font(.caption).foregroundStyle(.secondary)
                }

                if live.notes != nil { notesEditor }
                if live.notes != nil { slidesSection }
            }
            .padding(20)
        }
        // AppState retitles "Sermon · <date>" sessions; also retitle ones the old basic summary named generically.
        .onChange(of: live.notes?.generatedAt) {
            if let t = live.notes?.title, !t.isEmpty, ["Sermon notes", "Untitled message"].contains(live.title) {
                state.update(session.id) { $0.title = t }
            }
        }
    }

    private var notesEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Notes").font(.title3.bold())
                Text(live.notes?.generatedByAI == true ? "Written by on-device AI. Review before sharing." : "Basic summary")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Export Markdown") {
                    let md = Exporter.markdown(title: live.title, date: live.started, notes: live.notes ?? SermonNotes(), transcript: nil)
                    Exporter.save(Data(md.utf8), suggestedName: "\(live.title).md", type: .plainText)
                }
                Button("Export PDF") {
                    if let pdf = Exporter.notesPDF(title: live.title, date: live.started, notes: live.notes ?? SermonNotes()) {
                        Exporter.save(pdf, suggestedName: "\(live.title).pdf", type: .pdf)
                    }
                }
            }
            field("Title", TextField("", text: notes().title))
            field("Summary", TextEditor(text: notes().summary).frame(minHeight: 70))
            field("Key points", TextEditor(text: lines(\.keyPoints)).frame(minHeight: 120))
            field("Applications", TextEditor(text: lines(\.applications)).frame(minHeight: 80))
            field("Discussion questions", TextEditor(text: lines(\.questions)).frame(minHeight: 80))
            field("Scripture", TextEditor(text: lines(\.scriptures)).frame(minHeight: 50))
        }
    }

    private func field<V: View>(_ title: String, _ view: V) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            view.textFieldStyle(.roundedBorder).scrollContentBackground(.hidden)
                .padding(4).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    // MARK: Slides

    private var slidesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Slides").font(.title3.bold())
                Spacer()
                Button(live.slides.isEmpty ? "Build Slides from Notes" : "Rebuild Slides") { state.buildSlides(for: session.id); slideIndex = 0 }
                if !live.slides.isEmpty {
                    Button("Export Slides PDF") {
                        if let pdf = Exporter.slidesPDF(slides: live.slides, translation: state.outputTranslation("main"), theme: state.outputTheme("main")) {
                            Exporter.save(pdf, suggestedName: "\(live.title) slides.pdf", type: .pdf)
                        }
                    }
                }
            }
            if !live.slides.isEmpty {
                HStack {
                    Button { go(-1) } label: { Image(systemName: "chevron.left") }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    Text("Slide \(slideIndex + 1) of \(live.slides.count)").font(.callout)
                    Button { go(1) } label: { Image(systemName: "chevron.right") }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    Button("Present") { present(slideIndex) }
                    Button("Clear Screen") { state.clear() }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                    ForEach(Array(live.slides.enumerated()), id: \.element.id) { i, slide in
                        VStack(spacing: 4) {
                            ScaledCanvas(content: .slide(slide), translation: state.outputTranslation("main"),
                                         theme: state.outputTheme("main"), animated: false)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(i == slideIndex ? UI.accent : .clear, lineWidth: 3))
                                .onTapGesture { slideIndex = i }
                                .onTapGesture(count: 2) { present(i) }
                            HStack {
                                Text("\(i + 1). \(slide.title)").font(.caption).lineLimit(1)
                                Spacer()
                                Button { state.update(session.id) { $0.slides.removeAll { $0.id == slide.id } } } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if live.slides.indices.contains(slideIndex) { slideEditor(live.slides[slideIndex]) }
            }
        }
    }

    private func slideEditor(_ slide: Slide) -> some View {
        let bind = { (kp: WritableKeyPath<Slide, String>) in
            Binding(get: { slide[keyPath: kp] }, set: { v in
                state.update(session.id) { s in if let i = s.slides.firstIndex(where: { $0.id == slide.id }) { s.slides[i][keyPath: kp] = v } }
            })
        }
        return VStack(alignment: .leading) {
            field("Slide title", TextField("", text: bind(\.title)))
            if slide.kind != .verse { field("Slide text", TextEditor(text: bind(\.body)).frame(minHeight: 70)) }
        }
    }

    private func go(_ d: Int) {
        guard !live.slides.isEmpty else { return }
        slideIndex = min(max(slideIndex + d, 0), live.slides.count - 1)
        present(slideIndex)
    }

    private func present(_ i: Int) {
        guard live.slides.indices.contains(i) else { return }
        slideIndex = i
        state.present(slides: live.slides, at: i)
    }
}
