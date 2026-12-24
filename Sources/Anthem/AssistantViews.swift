import SwiftUI

/// Ask Anthem, in the right-hand column in place of Suggestions, Quick Screens and Media while it is open.
struct AssistantPanel: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var assistant: Assistant
    /// Kept on this Mac only, never in an export: agreeing to send content to Anthropic is each Mac's own choice.
    @AppStorage("assistantOn") private var on = false
    @AppStorage("assistantModel") private var model = "sonnet"
    @State private var draft = ""
    @Environment(\.openSettings) private var openSettings
    @FocusState private var focused: Bool

    /// Starters: they fill the box for the operator to finish, and never send by themselves.
    private static let starters: [(String, String, String)] = [
        ("Check this service", "checklist", "Check the open service: is anything missing or not ready?"),
        ("Service order", "list.number", "Build the service order for this service: "),
        ("Announcements", "megaphone", "Make announcement slides for: "),
        ("Sermon slides", "rectangle.on.rectangle", "Make sermon slides. Title, passage and points: "),
        ("Scripture", "book", "Make slides for this passage: "),
        ("Add a song", "music.note", "Find and add this song (title and artist): "),
        ("Motion background", "sparkles.tv", "Make a calm looping background for song lyrics. Colours and mood: ")
    ]

    var body: some View {
        PanelBox {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Ask Anthem").font(.headline)
                    if on {
                        Menu {
                            Picker("Model", selection: $model) {
                                ForEach(Assistant.models, id: \.id) { Text("\($0.name): \($0.detail)").tag($0.id) }
                            }
                            .pickerStyle(.inline)
                        } label: { Text(Assistant.models.first { $0.id == model }?.name ?? model).font(.callout) }
                        .menuStyle(.borderlessButton).fixedSize().help("Claude model, from your next message").accessibilityLabel("Claude model")
                    }
                    Spacer()
                    if !assistant.messages.isEmpty {
                        Button { assistant.reset() } label: { Image(systemName: "square.and.pencil") }.help("New Chat").accessibilityLabel("New Chat")
                    }
                    Button { state.showAssistant = false } label: { Image(systemName: "xmark") }.help("Close").accessibilityLabel("Close Ask Anthem")
                }
                .buttonStyle(.plain).padding(.horizontal, 14).frame(height: 44)
                Divider().overlay(UI.stroke)
                if !on || !state.settings.remoteControl { turnOn } else { chat }
            }
        }
        .onDisappear { assistant.composing = false }
        .task {
            // Test runs only: `VC_ASSISTANT="<message>"` sends it and prints the chat (launch with `-assistantOn YES`);
            // VC_ASSISTANT_ANSWER=yes|no answers its questions; VC_ASSISTANT_KEYS=1 checks the keys; VC_PAGE opens Settings on that page instead.
            let env = ProcessInfo.processInfo.environment
            guard DebugSnapshot.path != nil, let text = env["VC_ASSISTANT"], !Self.tested else { return }
            Self.tested = true
            if let port = env["VC_REMOTE"].flatMap(Int.init) {      // wait for the test port
                while state.settings.httpPort != port || !state.settings.remoteControl { try? await Task.sleep(for: .milliseconds(200)) }
                try? await Task.sleep(for: .seconds(1))
            }
            if env["VC_PAGE"] != nil { openSettings(); try? await Task.sleep(for: .seconds(1)) }
            if env["VC_ASSISTANT_KEYS"] != nil { await Task { await keyTest() }.value }      // its own task: closing the panel cancels this one
            state.askAssistant(text)
            while assistant.busy, assistant.question == nil || env["VC_ASSISTANT_ANSWER"] != nil {
                if let q = assistant.question { print("asked:", q.title); assistant.answer(env["VC_ASSISTANT_ANSWER"] == "yes") }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if let next = env["VC_ASSISTANT_THEN"] {      // the same chat, on the model named before the colon
                let p = next.split(separator: ":", maxSplits: 1).map(String.init)
                assistant.send(p[1], model: p[0], port: state.settings.httpPort, key: state.settings.remoteKey, planDate: state.planDate)
                while assistant.busy { try? await Task.sleep(for: .milliseconds(200)) }
            }
            print("assistant:", assistant.messages.map { "\($0.kind): \($0.text)" }, "asks:", assistant.question as Any, "live:", state.live as Any)
            print("window", NSApp.windows.first { $0.isVisible && ($0.title == "Anthem") == (env["VC_PAGE"] == nil) && $0.styleMask.contains(.titled) }?.windowNumber ?? 0); fflush(stdout)
        }
    }

    private static var tested = false      // reopening the panel must not start the test again

    /// Real key presses, straight after opening on the Songs tab: none may change what is on Program.
    private func keyTest() async {
        guard let w = NSApp.windows.first(where: { $0.title == "Anthem" }) else { return }
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
        func responder() -> String { "\(w.firstResponder.map { String(describing: type(of: $0)) } ?? "none"), key window \(w.isKeyWindow), composing \(assistant.composing)" }
        print("keytest before opening Songs:", responder())
        state.tab = .songs; state.songID = state.library.songs.first?.id
        // Close and open the panel, as the operator does with the button.
        state.showAssistant = false; try? await Task.sleep(for: .milliseconds(300)); state.showAssistant = true
        func press(_ keys: [(UInt16, String)]) async {
            for (code, c) in keys {
                if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil,
                                            characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        print("keytest after opening the panel:", responder())
        let before = state.live
        await press([(36, "\r"), (124, "\u{F703}"), (125, "\u{F701}"), (48, "\t"), (36, "\r"), (9, "v"), (18, "1"), (8, "c")])
        print("keytest:", state.live == before ? "pass" : "FAIL", "songs:", state.library.songs.count, "typed:", (w.firstResponder as? NSText)?.string ?? "-", responder())
        await press([(53, "\u{1B}"), (36, "\r")])       // control: once the box is left, the same Return does reach the app
        print("keytest control:", state.live != before ? "pass" : "FAIL (keys never arrived)")
    }

    private var turnOn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Prepare songs, slides and services by asking.").font(.title3.weight(.semibold))
                Text("Anthem always asks you before the assistant changes the screens or replaces a service.")
                Text("It uses Claude Code and your own Claude account. Your messages, and the songs, slides and transcript text it reads, are sent to Anthropic.")
                if !state.settings.remoteControl {
                    Text("This also turns on Remote control, which the assistant works through. Phones and controllers on your network can then connect with your key.")
                }
                if Assistant.claude == nil { ClaudeMissing() }
                Button("Turn On") { on = true; state.settings.remoteControl = true }
                    .modifier(InspectorProminent()).disabled(Assistant.claude == nil)
            }
            .font(.callout).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chat: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if assistant.messages.isEmpty { starters }
                        ForEach(assistant.messages) { AssistantBubble(message: $0) }
                        if assistant.busy, assistant.question == nil {
                            ProgressView().controlSize(.small).accessibilityLabel("Working")
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .onChange(of: assistant.messages.last?.text) { scroll.scrollTo("end", anchor: .bottom) }
                .onChange(of: assistant.messages.count) { scroll.scrollTo("end", anchor: .bottom) }
            }
            if let q = assistant.question { ApprovalCard(question: q) { assistant.answer($0) }.background(Color.orange.opacity(0.14)) }
            Divider().overlay(UI.stroke)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask for a song, slides, a service…", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...6).focused($focused).onSubmit(send)
                    .onChange(of: focused) { assistant.composing = focused }
                    // Typing straight after opening must land here, not on the one-key shortcuts. Not onAppear: the column isn't in
                    // the window yet then, and the focus is dropped.
                    .task { try? await Task.sleep(for: .milliseconds(50)); focused = true }
                    .padding(.vertical, 6)
                if assistant.busy {
                    Button { assistant.stop() } label: { Image(systemName: "stop.fill") }.help("Stop").accessibilityLabel("Stop")
                } else {
                    Button(action: send) { Image(systemName: "arrow.up") }.help("Send").accessibilityLabel("Send")
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(10)
        }
    }

    private var starters: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("What do you want to prepare?").font(.title3.weight(.semibold)).padding(.bottom, 6)
            ForEach(Self.starters, id: \.0) { name, icon, text in
                Button { draft = text; focused = true } label: {
                    Label { Text(name) } icon: { Image(systemName: icon).foregroundStyle(UI.accent).frame(width: 22) }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func send() {
        guard !assistant.busy, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        state.askAssistant(draft); draft = ""
        focused = true
    }
}

private struct AssistantBubble: View {
    let message: Assistant.Message
    /// Right-click › Copy, not selectable text: ⌘C outside a text field clears the words from the screens.
    var body: some View {
        content.contextMenu {
            if !message.text.isEmpty { Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(message.text, forType: .string) } }
        }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .operatorSaid:
            Text(message.text).padding(.horizontal, 12).padding(.vertical, 8)
                .background(UI.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 30)
        case .assistant:
            Text(Self.styled(message.text)).frame(maxWidth: .infinity, alignment: .leading)
        case .activity:
            Label(message.text, systemImage: "gearshape").font(.caption).foregroundStyle(UI.dim)
        case .problem:
            Label(message.text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
        case .picture(let image):
            Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Preview")
        }
    }

    private static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

private struct ClaudeMissing: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Claude Code isn't installed on this Mac.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Link("Get Claude Code", destination: URL(string: "https://claude.com/claude-code")!)
        }
        .font(.callout)
    }
}

// MARK: - Settings › AI Assistant

struct AssistantSettings: View {
    @EnvironmentObject var state: AppState
    @AppStorage("assistantOn") private var on = false
    @State private var client = "Claude Code"
    @State private var copied = false

    /// The setup line for each assistant, and what to do with it.
    private var setup: (line: String, how: String) {
        let path = Assistant.connector
        return switch client {
        case "Codex": ("codex mcp add anthem -- '\(path)'", "Run this in Terminal, then start a new Codex session.")
        case "Antigravity": ("agy mcp add anthem '\(path)'", "Run this in Terminal, then restart Antigravity. It covers both the app and its command line.")
        case "Gemini CLI": ("gemini mcp add -s user anthem '\(path)'", "Run this in Terminal, then start Gemini in a folder you trust. It turns connectors off in other folders.")
        case "Claude Desktop": ("{ \"mcpServers\": { \"anthem\": { \"command\": \"\(path)\" } } }",
                                "Add this to ~/Library/Application Support/Claude/claude_desktop_config.json, then restart Claude.")
        case "Other": (path, "For any assistant on this Mac that supports MCP: add a local (stdio) server with this command.")
        default: ("claude mcp add -s user anthem '\(path)'", "Run this in Terminal, then start a new Claude Code session.")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingRow(title: "Ask Anthem", detail: "Prepare songs, slides and services by asking. What you type and what it reads is sent to Anthropic.",
                       info: "Uses the Claude Code on this Mac and your own Claude account. Your messages, and the songs, slides and transcript text the assistant reads, are sent to Anthropic. Anthem asks you before it changes the screens, replaces a service or deletes anything.") {
                Toggle("", isOn: $on).labelsHidden().toggleStyle(.switch).accessibilityLabel("Ask Anthem")
                    .onChange(of: on) { if !on { state.assistant.reset() } }
            }
            SettingRow(title: "Claude Code", detail: Assistant.claude.map { "Installed at \(($0.path as NSString).abbreviatingWithTildeInPath)" } ?? "Not installed on this Mac.") {
                if Assistant.claude == nil { Link("Get Claude Code", destination: URL(string: "https://claude.com/claude-code")!) }
                else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Ready") }
            }
            SettingRow(title: "Remote control", detail: "The assistant works through it. Phones and controllers with your key can connect too.") {
                Toggle("", isOn: $state.settings.remoteControl).labelsHidden().toggleStyle(.switch).accessibilityLabel("Remote control")
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Connect another assistant").font(.headline)
                Picker("", selection: $client) { ForEach(["Claude Code", "Claude Desktop", "Codex", "Antigravity", "Gemini CLI", "Other"], id: \.self) { Text($0) } }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 680)
                Text(setup.how)
                    .font(.callout).foregroundStyle(UI.dim)
                HStack {
                    Text(setup.line).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(setup.line, forType: .string); copied = true
                    }
                    .buttonStyle(PillButtonStyle())
                }
                .padding(12).background(UI.raised, in: RoundedRectangle(cornerRadius: 8))
                Label("Anthem asks you, in its own window, before any of these changes the screens, replaces a service or deletes something. What they read goes to the company behind them.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(UI.dim)
            }
            .onChange(of: client) { copied = false }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
