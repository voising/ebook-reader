import SwiftUI

/// The words around a chat: what it's about and what to suggest.
struct ChatChrome {
    /// Defaults to "Ask <assistant>", following the Settings choice.
    var title: String?
    var subtitle: String
    var emptyTitle: String
    var emptyDetail: String
    var placeholder: String
    var suggestions: [String]
    var maxWidth: CGFloat? = nil

    @MainActor static func reader(_ reader: ReaderModel) -> ChatChrome {
        let unit = reader.kind == .pdf ? "section" : (reader.videoID != nil ? "part" : "chapter")
        return ChatChrome(
            subtitle: reader.currentChapterTitle,
            emptyTitle: "Ask anything about what you're \(reader.videoID != nil ? "watching" : "reading").",
            emptyDetail: "\(AI.name) reads the current \(unit) along with your question. Select a passage and choose **Ask \(AI.name)** to ask about it specifically.",
            placeholder: "Ask about this \(unit)…",
            suggestions: ["Summarize this \(unit)", "Explain anything tricky in this part", "Who are the important people or concepts?"])
    }
}

struct ChatView: View {
    @Bindable var chat: ChatModel
    let chrome: ChatChrome
    @FocusState private var inputFocused: Bool

    private var suggestions: [String] { [chat.mode.starter] + chrome.suggestions }

    /// Observed so the panel restyles as soon as the assistant is switched in Settings.
    private var provider: AIProvider { ReaderSettings.shared.aiProvider }

    private var badgeColors: [Color] {
        switch provider {
        case .claude: [Color(red: 0.85, green: 0.47, blue: 0.34), Color(red: 0.75, green: 0.36, blue: 0.27)]
        case .codex: [Color(red: 0.40, green: 0.46, blue: 0.66), Color(red: 0.25, green: 0.29, blue: 0.47)]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if chat.messages.isEmpty { emptyState }
                        ForEach(chat.messages) { m in
                            MessageRow(message: m).id(m.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                    .frame(maxWidth: chrome.maxWidth)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: chat.messages.last?.text) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: chat.messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            composer
                .frame(maxWidth: chrome.maxWidth)
                .frame(maxWidth: .infinity)
        }
        .background(.background)
        .onChange(of: chat.focusToken) { _, _ in inputFocused = true }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: chat.mode.icon)
                .font(.scaled(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(LinearGradient(colors: badgeColors, startPoint: .topLeading, endPoint: .bottomTrailing)))
            VStack(alignment: .leading, spacing: 1) {
                Text(chrome.title ?? "Ask \(provider.name)").font(.scaled(size: 13, weight: .semibold))
                Text(chrome.subtitle)
                    .font(.scaled(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Picker("Mode", selection: $chat.mode) {
                    ForEach(TutorMode.allCases) { m in
                        Label(m.label, systemImage: m.icon).tag(m)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(chat.mode.label).font(.scaled(size: 11.5, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(chat.mode.blurb)
            if !chat.messages.isEmpty {
                Button { chat.reset() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless)
                    .help("New conversation")
                    .accessibilityLabel("New conversation")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(chrome.emptyTitle)
                .font(.scaled(size: 20, weight: .semibold, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
            Text(.init(chrome.emptyDetail))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("**\(chat.mode.label):** \(chat.mode.blurb)")
                .font(.scaled(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { s in
                    Button { chat.send(s) } label: {
                        HStack {
                            Text(s).font(.scaled(size: 12.5)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.scaled(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.6)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 4)
        }
        .padding(.top, 18)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let quote = chat.quote {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.folioAccent).frame(width: 3)
                    Text(quote)
                        .font(.scaled(size: 12, design: .serif))
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                    Button { chat.quote = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove quoted passage")
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(chat.quote == nil ? chrome.placeholder : "Ask about this passage…",
                          text: $chat.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.scaled(size: 13))
                    .lineLimit(1...8)
                    .focused($inputFocused)
                    .onSubmit { chat.send() }
                    .padding(.vertical, 4)
                if chat.isRunning {
                    Button { chat.stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.scaled(size: 22))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Stop")
                    .accessibilityLabel("Stop")
                } else {
                    Button { chat.send() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.scaled(size: 22))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(chat.draft.trimmingCharacters(in: .whitespaces).isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.folioAccent))
                    .disabled(chat.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Send")
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(inputFocused ? Color.folioAccent.opacity(0.5) : .clear, lineWidth: 1))
        }
        .padding(12)
        .animation(.easeOut(duration: 0.18), value: chat.quote)
    }
}

private struct MessageRow: View {
    let message: ChatModel.Message

    var body: some View {
        switch message.role {
        case .note:
            HStack(spacing: 8) {
                line
                Label(message.text, systemImage: "book.pages")
                    .font(.scaled(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                line
            }
            .padding(.vertical, 2)
        case .user:
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    if let q = message.quote {
                        Text("“\(q)”")
                            .font(.scaled(size: 11.5, design: .serif))
                            .italic()
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                            .multilineTextAlignment(.trailing)
                    }
                    Text(message.text)
                        .font(.scaled(size: 13))
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.folioAccent.opacity(0.14)))
                }
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                if message.text.isEmpty && message.isStreaming {
                    TypingIndicator().padding(.vertical, 6)
                } else if message.isError {
                    Label(message.text, systemImage: "exclamationmark.triangle.fill")
                        .font(.scaled(size: 12))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else {
                    MarkdownText(text: message.text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var line: some View {
        Rectangle().fill(.quaternary).frame(height: 1)
    }
}

private struct TypingIndicator: View {
    @State private var phase = false
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { i in
                Circle().fill(.secondary).frame(width: 6, height: 6)
                    .opacity(phase ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.18), value: phase)
            }
            Text("Reading…").font(.scaled(size: 11)).foregroundStyle(.tertiary).padding(.leading, 4)
        }
        .onAppear { phase = true }
    }
}

/// Markdown for answers: headings, nested lists, quotes, code blocks, tables and rules, with bold,
/// italics, links and `code` inline. Unfinished syntax while an answer streams in shows as plain text.
struct MarkdownText: View {
    let text: String

    enum Block {
        case heading(String, level: Int)
        case list([ListItem])
        case quote(String)
        case code(String, language: String?)
        case table([[String]])
        case rule
        case paragraph(String)
    }

    struct ListItem {
        var marker: String
        var text: String
        var depth: Int
        var ordered: Bool
    }

    static func parse(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var items: [ListItem] = []
        var indents: [Int] = []
        var quote: [String] = []
        var table: [[String]] = []
        var code: (lines: [String], language: String?)?

        func flush() {
            if !para.isEmpty {
                // A line ending in two spaces or a backslash is a hard break; any other line break is a space.
                var joined = ""
                for (n, line) in para.enumerated() {
                    var piece = line.trimmingCharacters(in: .whitespaces)
                    let hard = line.hasSuffix("  ") || piece.hasSuffix("\\")
                    if piece.hasSuffix("\\") { piece.removeLast() }
                    joined += piece
                    if n < para.count - 1 { joined += hard ? "\n" : " " }
                }
                out.append(.paragraph(joined))
                para = []
            }
            if !items.isEmpty { out.append(.list(items)); items = []; indents = [] }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))); quote = [] }
            if !table.isEmpty { out.append(.table(table)); table = [] }
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if line.hasPrefix("```") {
                    out.append(.code(code!.lines.joined(separator: "\n"), language: code!.language))
                    code = nil
                } else {
                    code!.lines.append(raw)
                }
                continue
            }
            if line.hasPrefix("```") {
                flush()
                let language = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                code = ([], language.isEmpty ? nil : language)
                continue
            }
            if line.isEmpty { flush(); continue }

            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }

            if line.wholeMatch(of: #/(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}/#) != nil {
                flush(); out.append(.rule)
            } else if let m = line.wholeMatch(of: #/(#{1,6})\s+(.*?)\s*#*/#) {
                flush(); out.append(.heading(String(m.2), level: m.1.count))
            } else if line.hasPrefix("|") {
                if !para.isEmpty || !items.isEmpty || !quote.isEmpty { flush() }
                // The row of dashes under the header carries only alignment, which a narrow panel ignores.
                if line.wholeMatch(of: #/\|?(\s*:?-+:?\s*\|)+\s*(:?-+:?\s*)?/#) != nil { continue }
                var cells = line
                cells.removeFirst()
                if cells.hasSuffix("|") { cells.removeLast() }
                table.append(cells.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) })
            } else if let (marker, body, ordered) = listMarker(line) {
                if items.isEmpty { flush() }
                while let last = indents.last, indent < last { indents.removeLast() }
                if indents.isEmpty || indent > indents.last! { indents.append(indent) }
                items.append(ListItem(marker: marker, text: body, depth: min(indents.count - 1, 3), ordered: ordered))
            } else if let m = line.wholeMatch(of: #/>\s?(.*)/#) {
                if quote.isEmpty { flush() }
                quote.append(String(m.1))
            } else if !items.isEmpty {
                // A plain line right after a list item carries on that item.
                items[items.count - 1].text += " " + line
            } else if !quote.isEmpty {
                quote[quote.count - 1] += " " + line
            } else {
                if !table.isEmpty { flush() }
                para.append(raw)
            }
        }
        if let c = code { out.append(.code(c.lines.joined(separator: "\n"), language: c.language)) }
        flush()
        return out
    }

    private static func listMarker(_ line: String) -> (String, String, Bool)? {
        if let m = line.wholeMatch(of: #/[-*+•]\s+(.*)/#) {
            let body = String(m.1)
            if body.hasPrefix("[ ] ") { return ("☐", String(body.dropFirst(4)), false) }
            if body.lowercased().hasPrefix("[x] ") { return ("☑", String(body.dropFirst(4)), false) }
            return ("•", body, false)
        }
        if let m = line.wholeMatch(of: #/(\d{1,3})[.)]\s+(.*)/#) { return ("\(m.1).", String(m.2), true) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.parse(text).enumerated()), id: \.offset) { index, block in
                view(for: block, first: index == 0)
            }
        }
        .font(.scaled(size: 13))
        .lineSpacing(3)
        .tint(.folioAccent)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func view(for block: Block, first: Bool) -> some View {
        switch block {
        case .heading(let s, let level):
            Text(Self.inline(s, size: Self.headingSize(level)))
                .font(.scaled(size: Self.headingSize(level), weight: .semibold))
                .foregroundStyle(level >= 4 ? .secondary : .primary)
                .padding(.top, first ? 0 : (level <= 2 ? 8 : 4))

        case .list(let items):
            let width: CGFloat = items.contains { $0.marker.count >= 3 } ? 22 : (items.contains { $0.ordered } ? 15 : 11)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Group {
                            if item.ordered {
                                Text(item.marker).foregroundStyle(.secondary).monospacedDigit()
                            } else if item.marker == "•" {
                                Text(item.depth == 0 ? "•" : "◦")
                                    .font(.scaled(size: 15, weight: .heavy))
                                    .foregroundStyle(Color.folioAccent)
                            } else {
                                Image(systemName: item.marker == "☑" ? "checkmark.square.fill" : "square")
                                    .font(.scaled(size: 11.5))
                                    .foregroundStyle(item.marker == "☑" ? AnyShapeStyle(Color.folioAccent) : AnyShapeStyle(.secondary))
                            }
                        }
                        .frame(width: width, alignment: .trailing)
                        Text(Self.inline(item.text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }

        case .quote(let s):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.folioAccent.opacity(0.55)).frame(width: 3)
                Text(Self.inline(s, size: 13.5))
                    .font(.scaled(size: 13.5, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
            .fixedSize(horizontal: false, vertical: true)

        case .code(let s, let language):
            VStack(alignment: .leading, spacing: 0) {
                if let language {
                    Text(language.uppercased())
                        .font(.scaled(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.top, 8)
                }
                // Long lines wrap rather than scroll: the panel is narrow and answers are read, not run.
                Text(s)
                    .font(.scaled(size: 11.5, design: .monospaced))
                    .lineSpacing(2)
                    .padding(.horizontal, 11)
                    .padding(.top, language == nil ? 10 : 5)
                    .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))

        case .table(let rows):
            let columns = rows.map(\.count).max() ?? 0
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                    if r > 0 {
                        Rectangle().fill(Color.primary.opacity(r == 1 ? 0.14 : 0.06)).frame(height: 1)
                            .gridCellUnsizedAxes(.horizontal)
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        ForEach(0..<columns, id: \.self) { c in
                            Text(Self.inline(c < row.count ? row[c] : "", size: 12))
                                .font(.scaled(size: 12, weight: r == 0 ? .semibold : nil))
                                .foregroundStyle(r == 0 ? .secondary : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))

        case .rule:
            Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1).padding(.vertical, 4)

        case .paragraph(let s):
            Text(Self.inline(s))
        }
    }

    private static func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: 17
        case 2: 15
        case 3: 13.5
        default: 13
        }
    }

    /// Bold, italics, strikethrough and links come from Foundation; inline code gets a tinted chip.
    static func inline(_ s: String, size: CGFloat = 13) -> AttributedString {
        guard var a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(s)
        }
        let code = a.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for range in code {
            a[range].font = .scaled(size: size - 1, design: .monospaced)
            a[range].backgroundColor = Color.primary.opacity(0.08)
        }
        return a
    }
}
