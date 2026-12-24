import AppKit
import SwiftUI

/// Questions from assistants outside Anthem (Claude Code, Codex, Gemini…). Their own apps may be set never to ask, so
/// Anthem asks itself: nothing that changes the screens, the service or removes something runs without a click here.
@MainActor
final class OutsideApprovals: ObservableObject {
    struct Item: Identifiable {
        let id = UUID()
        let question: AssistantPolicy.Question
        let done: (String?) -> Void
    }
    @Published private(set) var waiting: [Item] = []
    /// Shorter than the connector's own wait (40 s in versions up to 1.3.2): a late click must never act on a request that was given up.
    var patience: Duration = .seconds(35)

    /// `done(nil)` = go ahead, else why not, in words for the assistant.
    func ask(_ question: AssistantPolicy.Question, done: @escaping (String?) -> Void) {
        guard waiting.count < 3 else { return done("Anthem is already waiting for the operator to answer. Wait for them before asking for more.") }
        let item = Item(question: question, done: done)
        waiting.append(item)
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }      // one Dock bounce; never steals the front
        Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            self?.finish(item.id, "Nobody clicked Allow in Anthem's window in time, so nothing changed. Tell the operator to watch for the question there, then try again when they say so.")
        }
    }

    func answer(_ id: UUID, _ allow: Bool) {
        finish(id, allow ? nil : "The operator said no in Anthem. Don't try it again unless they ask.")
    }

    private func finish(_ id: UUID, _ refusal: String?) {
        guard let i = waiting.firstIndex(where: { $0.id == id }) else { return }      // already answered
        waiting.remove(at: i).done(refusal)
    }
}

/// Over the bottom of the window, whatever tab or column is open; it never moves the layout.
struct OutsideApprovalCard: View {
    @ObservedObject var approvals: OutsideApprovals
    var body: some View {
        if let item = approvals.waiting.first {
            VStack(alignment: .leading, spacing: 0) {
                Label("An assistant outside Anthem is asking", systemImage: "sparkles").font(.caption).foregroundStyle(UI.dim).padding([.horizontal, .top], 12)
                ApprovalCard(question: item.question) { approvals.answer(item.id, $0) }
            }
            .background(Color.orange.opacity(0.14)).background(UI.panel)
            .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange))
            .shadow(radius: 12).frame(maxWidth: 460).padding(16)
            .id(item.id)
            .task {      // Test runs only: VC_OUTSIDE_ANSWER=yes|no clicks for the operator.
                guard DebugSnapshot.path != nil, let a = ProcessInfo.processInfo.environment["VC_OUTSIDE_ANSWER"] else { return }
                print("outside asked:", item.question.title); fflush(stdout)
                try? await Task.sleep(for: .seconds(1)); approvals.answer(item.id, a == "yes")
            }
        }
    }
}

/// The question and its two buttons. No keyboard shortcut on purpose: a stray Return must not put something in front of the church.
struct ApprovalCard: View {
    let question: AssistantPolicy.Question
    let answer: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.title).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            if !question.detail.isEmpty {
                // A long service order scrolls, so the buttons are always in view.
                if question.detail.filter(\.isNewline).count > 7 { ScrollView { detail }.frame(height: 150) } else { detail }
            }
            HStack {
                Button("Don’t Allow") { answer(false) }
                Button(question.button) { answer(true) }.modifier(InspectorProminent())
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
    private var detail: some View {
        Text(question.detail).font(.callout).foregroundStyle(UI.dim).frame(maxWidth: .infinity, alignment: .leading)
    }
}
