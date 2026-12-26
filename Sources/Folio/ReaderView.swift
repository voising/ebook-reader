import SwiftUI

struct ReaderView: View {
    @Bindable var reader: ReaderModel
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var settings = ReaderSettings.shared
    @State private var showAppearance = false
    @State private var paneSize = CGSize.zero
    @State private var columns: NavigationSplitViewVisibility = .detailOnly
    #if os(iOS)
    @State private var nodPager = HeadNodPager()
    @State private var showSidebar = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var singlePane: Bool { UIDevice.current.userInterfaceIdiom == .phone || sizeClass == .compact }
    #endif

    private var theme: ThemeSnapshot { settings.snapshot(scheme) }

    var body: some View {
        navigation
        #if os(iOS)
        .statusBarHidden(!singlePane && reader.isZoomed)
        #endif
        .onReceive(NotificationCenter.default.publisher(for: Platform.didBecomeActive)) { _ in
            reader.reloadFromCloud()
        }
        .onReceive(NotificationCenter.default.publisher(for: Platform.willStop)) { _ in
            reader.flush()
        }
        .onDisappear {
            reader.setZoomed(false)
            reader.flush()
            reader.listen.stop()
            #if os(iOS)
            nodPager.stop()
            #endif
        }
        #if os(iOS)
        .onAppear { setNodPaging(settings.nodToTurn) }
        .onChange(of: settings.nodToTurn) { _, on in setNodPaging(on) }
        #endif
        .onChange(of: reader.search.focusToken) { revealSidebar() }
        .onChange(of: reader.sidebarToken) { revealSidebar() }
        .sheet(isPresented: $reader.showCatchUp) {
            CatchUpPanel(reader: reader, model: reader.catchUp)
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                await reader.captureReadPassage()
            }
        }
    }

    @ViewBuilder private var navigation: some View {
        #if os(iOS)
        if singlePane {
            // Keep the PDF or web view mounted while the user chooses a destination.
            NavigationStack {
                readingPane
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { phoneToolbar }
            }
            .sheet(isPresented: $showSidebar) {
                NavigationStack {
                    SidebarView(reader: reader) {
                        reader.study.tab = nil
                        showSidebar = false
                    }
                    .navigationTitle(reader.sidebarTab.rawValue)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { libraryButton }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSidebar = false }
                        }
                    }
                }
            }
        } else {
            splitReader
        }
        #else
        splitReader
        #endif
    }

    private var readingPane: some View {
        VStack(spacing: 0) {
            if let videoID = reader.videoID, reader.showVideo {
                VideoPlayerView(videoID: videoID, seek: reader.videoSeek)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxHeight: 340)
                    .frame(maxWidth: .infinity)
                    .background(.black)
            }
            ZStack {
                content
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { paneSize = $0 }
                    .overlay(alignment: lookupBelow ? .topLeading : .bottomLeading) { lookupCard }
                if reader.study.tab != nil {
                    StudyPanel(reader: reader, study: reader.study)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: reader.study.tab != nil)
            .overlay(alignment: .bottom) {
                if reader.listen.isVisible {
                    ListenBar(listen: reader.listen).padding(.bottom, 14).padding(.horizontal, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: reader.listen.isVisible)
            footer
        }
        .background(Color(platform: theme.theme.background))
    }

    private var splitReader: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(reader: reader)
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 480)
        } detail: {
            readingPane
            #if os(macOS)
            .toolbar { toolbar }
            #else
            .inspector(isPresented: Platform.hasClaude ? $reader.showChat : .constant(false)) { chatPanel }
            #endif
            #if os(iOS)
            // On iPad the bar belongs to the detail column, so its title and buttons are attached here.
            .navigationTitle(reader.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbar(reader.isZoomed ? .hidden : .automatic, for: .navigationBar)
            #endif
        }
        #if os(macOS)
        // On the split view rather than the detail column: a full-height inspector gets its own toolbar section,
        // so the reader's buttons stop at the chat panel's edge instead of running across it.
        .inspector(isPresented: Platform.hasClaude ? $reader.showChat : .constant(false)) {
            chatPanel.toolbar { ToolbarItem(placement: .primaryAction) { chatToggle } }
        }
        .navigationTitle(reader.title)
        .navigationSubtitle(reader.currentChapterTitle)
        #endif
    }

    private func revealSidebar() {
        #if os(iOS)
        if singlePane {
            showSidebar = true
            return
        }
        #endif
        if columns == .detailOnly { withAnimation { columns = .all } }
    }

    #if os(iOS)
    private func setNodPaging(_ on: Bool) {
        if on { nodPager.start { [reader] in reader.turnPageOnNod() } } else { nodPager.stop() }
    }
    #endif

    /// Where the definition card for a double-clicked word goes: just clear of the word and its selection
    /// bar. The bar sits above the word on the Mac and below it on iPad; the card takes the other side
    /// unless there is no room there. Only the card itself takes clicks, so the page stays usable around it.
    private var lookupBelow: Bool {
        guard let lookup = reader.lookup else { return true }
        return lookup.anchor.maxY + Self.lookupGap.below + 190 < paneSize.height
    }

    #if os(macOS)
    private static let lookupGap = (below: 10.0, above: 64.0)
    #else
    private static let lookupGap = (below: 76.0, above: 60.0)
    #endif

    @ViewBuilder private var lookupCard: some View {
        if let lookup = reader.lookup {
            LookupCard(lookup: lookup, store: app.words) { reader.lookup = nil }
                .offset(x: max(12, min(lookup.anchor.midX - 160, paneSize.width - 332)),
                        y: lookupBelow ? lookup.anchor.maxY + Self.lookupGap.below
                                       : -(paneSize.height - lookup.anchor.minY + Self.lookupGap.above))
                .transition(.opacity)
        }
    }

    @ViewBuilder private var content: some View {
        if reader.epub != nil {
            EPUBReaderView(reader: reader, chapterIndex: reader.chapterIndex, anchorToken: reader.anchorToken, theme: theme)
        } else if let pdf = reader.pdf {
            PDFReaderView(reader: reader, document: pdf, theme: theme)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(reader.positionLabel)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(platform: theme.theme.foreground).opacity(0.1))
                    Capsule().fill(Color(platform: theme.theme.link).opacity(0.7))
                        .frame(width: max(3, geo.size.width * reader.progress))
                }
            }
            .frame(height: 3)
            Text("\(Int((reader.progress * 100).rounded()))%").monospacedDigit()
            if reader.saveBlocked || reader.study.saveBlocked {
                Label("Synced \(reader.saveBlocked ? "highlights" : "study data") couldn't be read — changes aren't being saved", systemImage: "exclamationmark.icloud")
                    .foregroundStyle(.orange)
                    .help("Folio found saved data for this book but couldn't read it, so it is leaving that file untouched. It retries when you switch back to the app.")
            }
        }
        .font(.scaled(size: 10.5, weight: .medium))
        .foregroundStyle(Color(platform: theme.theme.foreground).opacity(0.62))
        .padding(.horizontal, 18)
        .frame(height: 28)
        .animation(.easeOut(duration: 0.3), value: reader.progress)
    }

    #if os(macOS)
    private static let leading = ToolbarItemPlacement.navigation
    #else
    private static let leading = ToolbarItemPlacement.topBarLeading
    #endif

    private var chatPanel: some View {
        ChatView(chat: reader.chat, chrome: .reader(reader))
            .inspectorColumnWidth(min: 300, ideal: 370, max: 560)
    }

    private var chatToggle: some View {
        Button { withAnimation { reader.showChat.toggle() } } label: {
            Label("Ask \(AI.name)", systemImage: reader.showChat ? "bubble.right.fill" : "bubble.right")
        }
        .help("Toggle \(AI.name) chat (⌥⌘C)")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: Self.leading) {
            Button { app.closeBook() } label: { Label("Library", systemImage: "books.vertical") }
                .help("Back to Library")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            readingActions
            appearanceButton
            #if os(macOS)
            if Platform.hasClaude && !reader.showChat { chatToggle }
            #else
            if Platform.hasClaude { chatToggle }
            #endif
        }
    }

    #if os(iOS)
    private var libraryButton: some View {
        Button {
            app.hubTab = .library
            app.closeBook()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.backward")
                Text("Library")
            }
        }
        .accessibilityLabel("Back to Library")
    }

    @ToolbarContentBuilder private var phoneToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { libraryButton }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { reader.showSidebar(.contents) } label: {
                Label("Contents", systemImage: "list.bullet")
            }
            appearanceButton
            Menu {
                Button { reader.beginSearch() } label: { Label("Search", systemImage: "magnifyingglass") }
                Button { reader.showSidebar(.highlights) } label: { Label("Highlights", systemImage: "bookmark") }
                Button { reader.showSidebar(.notes) } label: { Label("Notes", systemImage: "note.text") }
                Divider()
                readingActions
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }
    #endif

    private var appearanceButton: some View {
        Button { showAppearance.toggle() } label: { Label("Appearance", systemImage: "textformat.size") }
            .help("Appearance")
            .popover(isPresented: $showAppearance, arrowEdge: .bottom) {
                AppearancePopover(settings: settings, isPDF: reader.kind == .pdf)
            }
    }

    @ViewBuilder private var readingActions: some View {
        ControlGroup {
            Button { reader.previous() } label: { Label("Previous", systemImage: "chevron.left") }
                .disabled(!reader.canGoPrevious)
                .help(reader.kind == .epub ? "Previous chapter (⌘[)" : "Previous page")
            Button { reader.next() } label: { Label("Next", systemImage: "chevron.right") }
                .disabled(!reader.canGoNext)
                .help(reader.kind == .epub ? "Next chapter (⌘])" : "Next page")
        }
        Menu {
            ForEach(HighlightColor.allCases) { c in
                Button { reader.highlightSelection(c) } label: {
                    Label(c.label, systemImage: "circle.fill")
                }
            }
        } label: {
            Label("Highlight", systemImage: "highlighter")
        } primaryAction: {
            reader.highlightSelection(.yellow)
        }
        .help("Highlight selection (⇧⌘H)")
        Button { reader.openCatchUp() } label: {
            Label("Catch me up", systemImage: "clock.arrow.circlepath")
        }
        .help("Catch me up on my previous reading")
        Menu {
            ForEach(StudyTab.allCases) { tab in
                Button { reader.study.tab = tab } label: { Label(tab.rawValue, systemImage: tab.icon) }
            }
            if reader.study.tab != nil {
                Divider()
                Button("Back to Text") { reader.study.tab = nil }
            }
        } label: {
            Label("Study", systemImage: reader.study.tab == nil ? "graduationcap" : "graduationcap.fill")
        } primaryAction: {
            reader.study.tab = reader.study.tab == nil ? reader.study.defaultTab(for: reader.sectionKey) : nil
        }
        .help("Study this section: primer, concept map, explain-back, flashcards")
        if reader.videoID != nil {
            Button { withAnimation { reader.toggleVideo() } } label: {
                Label("Video", systemImage: reader.showVideo ? "play.rectangle.fill" : "play.rectangle")
            }
            .help("Show or hide the video")
        }
        Button { reader.listen.toggle() } label: {
            Label("Listen", systemImage: reader.listen.isActive ? "headphones.circle.fill" : "headphones")
        }
        .help("Read this chapter aloud (⌥⌘P)")
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Bindable var reader: ReaderModel
    var onNavigate: () -> Void = {}
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $reader.sidebarTab) {
                ForEach(ReaderModel.SidebarTab.allCases, id: \.self) { tab in
                    Group {
                        if tab == .search { Image(systemName: "magnifyingglass") }
                        else { Text(tab == .highlights ? "Highlights (\(reader.highlights.count))" : tab.rawValue) }
                    }
                    .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            switch reader.sidebarTab {
            case .contents: contents
            case .highlights: highlights
            case .notes: NoteEditor(reader: reader)
            case .search: SearchPanel(reader: reader, search: reader.search, onNavigate: onNavigate)
            }
        }
    }

    private var contents: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(reader.toc) { entry in
                    let current = reader.isCurrent(entry)
                    Button {
                        reader.go(to: entry)
                        onNavigate()
                    } label: {
                        Text(entry.title)
                            .font(.scaled(size: entry.level == 0 ? 12.5 : 12, weight: current ? .semibold : .regular))
                            .foregroundStyle(entry.target == nil ? .tertiary : (current ? .primary : .secondary))
                            .lineLimit(2)
                            .padding(.leading, CGFloat(entry.level) * 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(entry.target == nil)
                    .listRowBackground(current ? RoundedRectangle(cornerRadius: 6).fill(Color.folioAccent.opacity(0.12)).padding(.horizontal, 6) : nil)
                    .id(entry.id)
                }
                if reader.toc.isEmpty {
                    Text("This document has no table of contents.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            .onAppear {
                if let cur = reader.toc.first(where: reader.isCurrent) { proxy.scrollTo(cur.id, anchor: .center) }
            }
        }
    }

    private var highlights: some View {
        VStack(spacing: 0) {
            if reader.highlights.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "highlighter").font(.scaled(size: 28)).foregroundStyle(.tertiary)
                    Text("No highlights yet").font(.headline)
                    Text("Select text while reading and pick a color.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(reader.sortedHighlights) { h in
                        HighlightRow(highlight: h)
                            .contentShape(Rectangle())
                            .onTapGesture { reader.reveal(h); onNavigate() }
                            .contextMenu {
                                Button("Go to Highlight") { reader.reveal(h); onNavigate() }
                                Button("Ask \(AI.name) About This") { reader.ask(about: h.text) }
                                Button("Add to Note") { reader.appendToNote(h) }
                                Button("Make Flashcard") { reader.makeCard(from: h) }
                                Button("Copy") {
                                    Platform.copy(h.text)
                                }
                                Menu("Color") {
                                    ForEach(HighlightColor.allCases) { c in
                                        Button(c.label) { reader.recolor(h.id, to: c) }
                                    }
                                }
                                Divider()
                                Button("Delete", role: .destructive) { reader.removeHighlight(h.id) }
                            }
                            // The same actions without a long press or right-click.
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { reader.removeHighlight(h.id) }
                                Button("Add to Note", systemImage: "note.text.badge.plus") { reader.appendToNote(h) }
                            }
                            .swipeActions(edge: .leading) {
                                Button("Flashcard", systemImage: "rectangle.on.rectangle.angled") { reader.makeCard(from: h) }
                                    .tint(Color.folioAccent)
                            }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack {
                    Label(CloudStore.isUsingICloud ? "Synced with iCloud" : "Saved locally",
                          systemImage: CloudStore.isUsingICloud ? "icloud" : "internaldrive")
                        .font(.scaled(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(copied ? "Copied" : "Copy as Markdown") {
                        Platform.copy(reader.markdownExport())
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    .controlSize(.small)
                }
                .padding(10)
            }
        }
    }
}

private struct NoteEditor: View {
    @Bindable var reader: ReaderModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if reader.note.isEmpty {
                    Text("Write your thoughts on this book…\n\nSwipe a highlight left, or right-click it, and choose Add to Note to quote it here.")
                        .font(.scaled(size: 13.5, design: .serif))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $reader.note)
                    .font(.scaled(size: 13.5, design: .serif))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Label(CloudStore.isUsingICloud ? "Synced with iCloud" : "Saved locally",
                      systemImage: CloudStore.isUsingICloud ? "icloud" : "internaldrive")
                Spacer()
                if let date = reader.noteUpdatedAt {
                    Text("Edited \(date.formatted(.relative(presentation: .named)))")
                }
            }
            .font(.scaled(size: 10.5))
            .foregroundStyle(.secondary)
            .padding(10)
        }
        .onAppear { focused = reader.note.isEmpty }
    }
}

private struct HighlightRow: View {
    let highlight: Highlight

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(highlight.color.color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(highlight.text)
                    .font(.scaled(size: 12.5, design: .serif))
                    .lineLimit(5)
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    if let t = highlight.chapterTitle { Text(t).lineLimit(1) }
                    if let p = highlight.page { Text("· p. \(p + 1)") }
                }
                .font(.scaled(size: 10.5))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(highlight.color.label) highlight: \(highlight.text)")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Appearance

struct AppearancePopover: View {
    @Bindable var settings: ReaderSettings
    let isPDF: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ForEach(ReaderTheme.allCases) { t in
                    Button { settings.theme = t } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                if t == .auto {
                                    Circle().fill(LinearGradient(colors: [Color(platform: ReaderTheme.paper.background), Color(platform: ReaderTheme.night.background)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                                } else {
                                    Circle().fill(Color(platform: t.background))
                                }
                                Text("Aa").font(.scaled(size: 13, weight: .medium, design: .serif))
                                    .foregroundStyle(Color(platform: t == .auto ? ReaderTheme.sepia.foreground : t.foreground))
                            }
                            .frame(width: 40, height: 40)
                            .overlay(Circle().strokeBorder(settings.theme == t ? Color.folioAccent : Color.primary.opacity(0.15),
                                                           lineWidth: settings.theme == t ? 2.5 : 1))
                            Text(t.label).font(.scaled(size: 10.5)).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(t.label) theme")
                    .accessibilityAddTraits(settings.theme == t ? .isSelected : [])
                }
            }
            if !isPDF {
                Picker("Font", selection: $settings.font) {
                    ForEach(ReaderFont.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 10) {
                    Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                    Slider(value: $settings.fontSize, in: 14...30, step: 1).accessibilityLabel("Text size")
                    Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Image(systemName: "text.line.first.and.arrowtriangle.forward").foregroundStyle(.secondary)
                    Slider(value: $settings.lineHeight, in: 1.3...2.1).accessibilityLabel("Line spacing")
                    Image(systemName: "text.line.last.and.arrowtriangle.forward").foregroundStyle(.secondary)
                }
                Picker("Width", selection: $settings.width) {
                    ForEach(ReaderWidth.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            #if os(iOS)
            Divider()
            Toggle(isOn: $settings.nodToTurn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nod to turn the page").font(.scaled(size: 13))
                    Text("With AirPods or other head-tracking headphones on.")
                        .font(.scaled(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            #endif
        }
        .padding(18)
        .frame(width: 270)
    }
}
