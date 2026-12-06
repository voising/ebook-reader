import PDFKit
import SwiftUI

struct PDFReaderView: PlatformViewRepresentable {
    let reader: ReaderModel
    let document: PDFDocument
    let theme: ThemeSnapshot

    func makeView(context: Context) -> FolioPDFView {
        let view = FolioPDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = true
        view.backgroundColor = theme.theme.background
        view.reader = reader
        reader.pdfView = view
        view.reinstallAnnotations(reader.highlights)
        let start = reader.pageIndex
        DispatchQueue.main.async {
            if let page = document.page(at: start) { view.go(to: page) }
            view.startTrackingPages()
        }
        return view
    }

    func updateView(_ view: FolioPDFView, context: Context) {
        view.claimReader()
        if view.backgroundColor != theme.theme.background {
            view.backgroundColor = theme.theme.background
        }
    }
}

final class FolioPDFView: PDFView {
    weak var reader: ReaderModel?
    private var bar: PlatformView?
    #if os(iOS)
    private var barHost: UIHostingController<SelectionBar>?
    private weak var watchedScroll: UIScrollView?
    private weak var edgePullScroll: UIScrollView?
    private let tapDelegate = SimultaneousTapDelegate()
    private let threeFingerDelegate = OwnsThreeFingerTap()
    private var pageDown: PageDownTap?
    /// The zoom set by the last fit-to-text, to tell whether the view is still fitted (a pinch undoes it).
    private var textFitScale: CGFloat?
    #endif
    private var pendingShow: DispatchWorkItem?
    private var activeHighlightID: String?
    /// Click count of the last mouse-down in this view; 2 means the selection is a double-clicked word.
    private var lastClickCount = 0
    /// True from a mouse-down in this view until the button comes back up. While the button is held, PDFKit
    /// keeps reporting the selection on timer ticks as well as on drags, so the kind of event in flight says
    /// nothing reliable about where a selection came from; this flag does.
    private var isMouseSelecting = false
    /// Set once a mouse drag changes the selection, until the bar for it is shown. PDFKit can post the last
    /// selection change after the button is up, which must not turn the drag into a bar-only selection.
    private var mouseSelectionPending = false
    private static let prefix = "folio:"

    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: self)
        #if os(iOS)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = tapDelegate
        addGestureRecognizer(tap)
        pageDown = PageDownTap(on: self) { [weak self] in self?.firstScrollView() }
        let threeFingers = UITapGestureRecognizer(target: self, action: #selector(toggleTextFit))
        threeFingers.numberOfTouchesRequired = 3
        threeFingers.delegate = threeFingerDelegate
        addGestureRecognizer(threeFingers)
        // Two-finger swipe turns the page, keeping a trimmed-margin zoom, so a zoomed page can be left
        // without first scrolling to its edge.
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 2
            swipe.delegate = tapDelegate
            addGestureRecognizer(swipe)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: self)
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The reader finds this view through a weak reference. SwiftUI can build a second copy of the view and
    /// throw it away, which would leave that reference empty, so the view on screen re-registers itself.
    func claimReader() {
        if window != nil, reader?.pdfView !== self { reader?.pdfView = self }
    }

    #if os(macOS)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        claimReader()
    }
    #else
    override func didMoveToWindow() {
        super.didMoveToWindow()
        claimReader()
        silenceEditingMenu()
        DispatchQueue.main.async { [weak self] in self?.silenceEditingMenu() }
    }
    #endif

    func startTrackingPages() {
        NotificationCenter.default.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: self)
        pageChanged()
        #if os(iOS)
        silenceEditingMenu()
        watchEdgePulls()
        #endif
    }

    @objc private func pageChanged() {
        guard let doc = document, let page = currentPage else { return }
        reader?.updatePage(doc.index(for: page))
    }

    // MARK: Annotations

    func reinstallAnnotations(_ highlights: [Highlight]) {
        guard let doc = document else { return }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for a in page.annotations where (a.userName ?? "").hasPrefix(Self.prefix) { page.removeAnnotation(a) }
        }
        highlights.forEach(addAnnotations)
    }

    func addAnnotations(for h: Highlight) {
        guard let doc = document else { return }
        for r in h.rects ?? [] {
            guard let page = doc.page(at: r.page) else { continue }
            let a = PDFAnnotation(bounds: r.cgRect, forType: .highlight, withProperties: nil)
            a.color = h.color.nsColor.withAlphaComponent(0.42)
            a.userName = Self.prefix + h.id
            page.addAnnotation(a)
        }
    }

    func removeAnnotations(for id: String) {
        guard let doc = document else { return }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for a in page.annotations where a.userName == Self.prefix + id { page.removeAnnotation(a) }
        }
    }

    func flash(_ id: String) {
        guard let doc = document else { return }
        var anns: [PDFAnnotation] = []
        for i in 0..<doc.pageCount {
            anns += doc.page(at: i)?.annotations.filter { $0.userName == Self.prefix + id } ?? []
        }
        let original = anns.first?.color
        anns.forEach { $0.color = ($0.color.withAlphaComponent(0.85)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            anns.forEach { if let original { $0.color = original } }
        }
    }

    // MARK: Selection → highlight

    /// Text of the highlight whose bar is showing; menu commands fall back to it when nothing is selected.
    var focusedText: String? {
        activeHighlightID.flatMap { id in reader?.highlights.first { $0.id == id }?.text }
    }

    @discardableResult
    func highlightSelection(_ color: HighlightColor) -> String? {
        if currentSelection?.string?.isEmpty != false, let id = activeHighlightID {
            reader?.recolor(id, to: color)
            hideBar()
            return id
        }
        guard let sel = currentSelection, let doc = document,
              let text = sel.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        var rects: [PageRect] = []
        for line in sel.selectionsByLine() {
            for page in line.pages {
                let b = line.bounds(for: page)
                if b.width > 0.5, b.height > 0.5 { rects.append(PageRect(page: doc.index(for: page), rect: b)) }
            }
        }
        guard !rects.isEmpty else { return nil }
        let id = reader?.addPDFHighlight(text: text, rects: rects, color: color)
        clearSelection()
        hideBar()
        return id
    }

    func askAboutSelection() {
        guard let text = (currentSelection?.string ?? focusedText)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        reader?.ask(about: text)
        hideBar()
    }

    @objc private func selectionChanged() {
        pendingShow?.cancel()
        guard currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            if activeHighlightID == nil { hideBar() }
            return
        }
        #if os(macOS)
        // Only a mouse selection highlights on its own; Select All or find results just get the bar.
        if isMouseSelecting { mouseSelectionPending = true }
        scheduleSelectionBar(autoHighlight: isMouseSelecting || mouseSelectionPending)
        #else
        // Touch selections are adjusted with handles, so they only get the bar: highlighting is a tap on a colour.
        scheduleSelectionBar(autoHighlight: false)
        #endif
    }

    private func scheduleSelectionBar(autoHighlight: Bool) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            #if os(macOS)
            if NSEvent.pressedMouseButtons != 0 { self.scheduleSelectionBar(autoHighlight: autoHighlight); return }
            #endif
            self.mouseSelectionPending = false
            guard let sel = self.currentSelection, let page = sel.pages.first else { return }
            var rect = self.convert(sel.bounds(for: page), from: page)
            if let last = sel.pages.last, last != page { rect = rect.union(self.convert(sel.bounds(for: last), from: last)) }
            self.activeHighlightID = nil
            // A single word only gets the bar; longer mouse selections are highlighted straight away.
            let words = (sel.string ?? "").split(whereSeparator: \.isWhitespace).count
            // A double-clicked word goes to the word list, with the text around it as context.
            if autoHighlight, words == 1, self.lastClickCount == 2 {
                self.lastClickCount = 0
                let around = sel.copy() as? PDFSelection
                around?.extend(atStart: 140)
                around?.extend(atEnd: 140)
                if let saved = self.reader?.saveWord(sel.string ?? "", context: around?.string, anchor: self.paneRect(rect)) {
                    self.showBar(above: rect, active: nil, savedWord: saved)
                    return
                }
            }
            if autoHighlight, words > 1, let id = self.highlightSelection(.yellow) {
                self.activeHighlightID = id
                self.showBar(above: rect, active: .yellow)
            } else {
                self.showBar(above: rect, active: nil, offerWord: words == 1)
            }
        }
        pendingShow = work
        // On touch the selection keeps changing while its handles are dragged, so wait for it to settle.
        #if os(macOS)
        let delay = 0.2
        #else
        let delay = 0.55
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Saves the selected word to the word list (the touch equivalent of double-clicking it).
    private func saveSelectedWord() {
        guard let sel = currentSelection, let page = sel.pages.first else { return }
        let rect = convert(sel.bounds(for: page), from: page)
        let around = sel.copy() as? PDFSelection
        around?.extend(atStart: 140)
        around?.extend(atEnd: 140)
        if let saved = reader?.saveWord(sel.string ?? "", context: around?.string, anchor: paneRect(rect)) {
            showBar(above: rect, active: nil, savedWord: saved)
        }
    }

    /// A rect of this view measured from the top-left corner, which is how SwiftUI overlays place things.
    private func paneRect(_ rect: CGRect) -> CGRect {
        #if os(macOS)
        isFlipped ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        #else
        rect
        #endif
    }

    private func showBar(above rect: CGRect, active: HighlightColor?, savedWord: String? = nil, offerWord: Bool = false) {
        // A bar that confirms a saved word keeps that word's definition card open.
        hideBar(keepLookup: savedWord != nil)
        let isMark = activeHighlightID != nil
        let content = SelectionBar(
            activeColor: active,
            isExisting: isMark,
            onSaveWord: offerWord && savedWord == nil ? { [weak self] in self?.saveSelectedWord() } : nil,
            onUndoWord: savedWord.map { word in { [weak self] in self?.reader?.undoSaveWord(word); self?.hideBar() } },
            onColor: { [weak self] c in
                guard let self else { return }
                if let id = self.activeHighlightID { self.reader?.recolor(id, to: c); self.hideBar() } else { self.highlightSelection(c) }
            },
            onAsk: { [weak self] in
                guard let self else { return }
                if let id = self.activeHighlightID, let h = self.reader?.highlights.first(where: { $0.id == id }) {
                    self.reader?.ask(about: h.text); self.hideBar()
                } else { self.askAboutSelection() }
            },
            onCopy: { [weak self] in
                guard let self else { return }
                let marked = self.activeHighlightID.flatMap { id in self.reader?.highlights.first { $0.id == id }?.text }
                if let s = marked ?? self.currentSelection?.string {
                    Platform.copy(s)
                }
                self.hideBar()
            },
            onRemove: { [weak self] in
                guard let self else { return }
                if let id = self.activeHighlightID { self.reader?.removeHighlight(id) }
                self.hideBar()
            }
        )
        #if os(macOS)
        let view = NSHostingView(rootView: content)
        let size = view.fittingSize
        var origin = NSPoint(x: rect.midX - size.width / 2, y: isFlipped ? rect.minY - size.height - 10 : rect.maxY + 10)
        let outOfTop = isFlipped ? origin.y < 4 : origin.y + size.height > bounds.height - 4
        if outOfTop { origin.y = isFlipped ? rect.maxY + 10 : rect.minY - size.height - 10 }
        origin.x = max(8, min(origin.x, bounds.width - size.width - 8))
        view.frame = NSRect(origin: origin, size: size)
        view.alphaValue = 0
        addSubview(view)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; view.animator().alphaValue = 1 }
        bar = view
        #else
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        let size = host.sizeThatFits(in: CGSize(width: bounds.width, height: 200))
        // The system edit menu (Copy, Look Up…) sits above a selection, so the bar goes below it.
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.maxY + 14)
        if origin.y + size.height > bounds.height - 8 { origin.y = rect.minY - size.height - 14 }
        origin.x = max(8, min(origin.x, bounds.width - size.width - 8))
        host.view.frame = CGRect(origin: origin, size: size)
        host.view.alpha = 0
        addSubview(host.view)
        UIView.animate(withDuration: 0.12) { host.view.alpha = 1 }
        bar = host.view
        barHost = host
        watchScrolling()
        #endif
    }

    func hideBar(keepLookup: Bool = false) {
        if !keepLookup, reader?.lookup != nil { reader?.lookup = nil }
        bar?.removeFromSuperview()
        bar = nil
        #if os(iOS)
        barHost = nil
        #endif
    }

    /// The highlight under a point in this view, if any.
    private func highlight(at point: CGPoint) -> (id: String, rect: CGRect)? {
        guard let page = page(for: point, nearest: false) else { return nil }
        let p = convert(point, to: page)
        guard let hit = page.annotations.first(where: { ($0.userName ?? "").hasPrefix(Self.prefix) && $0.bounds.contains(p) }),
              let id = hit.userName?.dropFirst(Self.prefix.count) else { return nil }
        return (String(id), convert(hit.bounds, from: page))
    }

    private func focusHighlight(_ id: String, rect: CGRect) {
        activeHighlightID = id
        clearSelection()
        showBar(above: rect, active: reader?.highlights.first { $0.id == id }?.color)
    }

    #if os(iOS)
    /// A three-finger tap fits the text to the width here, so the system's three-finger editing menu
    /// (undo, copy, paste) must not appear on top of it. Asked of the responder chain, which passes through
    /// this view from PDFKit's own views.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    /// iOS asks the first responder, not this view, whether to show the three-finger editing menu, and the
    /// first responder is one of PDFKit's views inside this one. Those classes are told to say no as well.
    /// Only PDFKit's own classes are touched, so text fields elsewhere keep the menu.
    private func silenceEditingMenu() {
        let pdfKit = Bundle(for: PDFView.self)
        func visit(_ view: UIView) {
            let cls: AnyClass = type(of: view)
            if Bundle(for: cls) == pdfKit, !(view is PDFView) { Self.disableEditingMenu(on: cls) }
            view.subviews.forEach(visit)
        }
        subviews.forEach(visit)
    }

    private static var silencedClasses = Set<ObjectIdentifier>()

    private static func disableEditingMenu(on cls: AnyClass) {
        guard silencedClasses.insert(ObjectIdentifier(cls)).inserted else { return }
        let sel = #selector(getter: UIResponder.editingInteractionConfiguration)
        let none: @convention(block) (AnyObject) -> Int = { _ in UIEditingInteractionConfiguration.none.rawValue }
        let imp = imp_implementationWithBlock(none)
        if !class_addMethod(cls, sel, imp, "q@:") { class_replaceMethod(cls, sel, imp, "q@:") }
    }

    /// Zoomed in, dragging the page well past its right edge turns to the next page, and past its left
    /// edge to the previous one, as in Books.
    private func watchEdgePulls() {
        guard edgePullScroll == nil, let scroll = firstScrollView() else { return }
        edgePullScroll = scroll
        scroll.panGestureRecognizer.addTarget(self, action: #selector(edgePulled(_:)))
    }

    @objc private func edgePulled(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended, let scroll = edgePullScroll, !autoScales,
              scaleFactor > scaleFactorForSizeToFit + 0.01 else { return }
        let threshold: CGFloat = 70
        let inset = scroll.adjustedContentInset
        let maxX = scroll.contentSize.width + inset.right - scroll.bounds.width
        if scroll.contentOffset.x > maxX + threshold {
            turnPage(forward: true)
        } else if scroll.contentOffset.x < -inset.left - threshold {
            turnPage(forward: false)
        }
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        turnPage(forward: gesture.direction == .left)
    }

    @objc private func scaleChanged() {
        reader?.setZoomed(!autoScales && scaleFactor > scaleFactorForSizeToFit + 0.01)
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.removeSelectionMenu()
    }

    var isFittedToText: Bool {
        guard let textFitScale, !autoScales else { return false }
        return abs(scaleFactor - textFitScale) < 0.001
    }

    /// Turns the page. A trimmed-margin zoom is kept and lined up on the new page's text; any other zoom
    /// (a pinch) is undone, as a double tap would, so the new page opens fitted rather than off to one side.
    func turnPage(forward: Bool) {
        let fitted = isFittedToText
        if forward { goToNextPage(nil) } else { goToPreviousPage(nil) }
        guard let page = currentPage else { return }
        if fitted {
            fitText(of: page)
        } else if !autoScales || scaleFactor > scaleFactorForSizeToFit + 0.001 {
            textFitScale = nil
            autoScales = true
            go(to: page)
        }
    }

    /// Three-finger tap: zoom so the page's text fills the width, margins trimmed; again to fit the page.
    @objc private func toggleTextFit() {
        silenceEditingMenu()
        if isFittedToText {
            textFitScale = nil
            let page = currentPage
            autoScales = true
            if let page { go(to: page) }
        } else if let page = currentPage {
            fitText(of: page)
        }
    }

    /// Zooms so the inked area of the page spans the view's width less a small gutter, and puts the top of
    /// that area just under the top of the view.
    func fitText(of page: PDFPage) {
        let ink = Self.inkBounds(of: page)
        guard ink.width > 20, let scroll = firstScrollView() else { return }
        let gutter: CGFloat = 20
        let scale = (bounds.width - 2 * gutter) / ink.width
        autoScales = false
        scaleFactor = scale
        textFitScale = scaleFactor
        layoutIfNeeded()
        let corner = convert(CGPoint(x: ink.minX, y: ink.maxY), from: page)
        let wanted = CGPoint(x: gutter, y: safeAreaInsets.top + gutter)
        var offset = scroll.contentOffset
        offset.x += corner.x - wanted.x
        offset.y += corner.y - wanted.y
        scroll.setContentOffset(offset, animated: false)
    }

    /// The part of the page that has anything drawn on it, in page space. Found from a small rendering so
    /// it works for scanned pages too; the full page if nothing stands out.
    private static func inkBounds(of page: PDFPage) -> CGRect {
        let box = page.bounds(for: .cropBox)
        guard page.rotation % 360 == 0, box.width > 0 else { return box }
        let w = 500, h = max(1, Int(CGFloat(w) * box.height / box.width))
        var pixels = [UInt8](repeating: 255, count: w * h)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            guard let image = page.thumbnail(of: CGSize(width: w, height: h), for: .cropBox).cgImage else { return false }
            // The thumbnail keeps the page's aspect ratio, so it fills the context exactly.
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return box }
        // Ignore a thin border, where scans often have dark edges.
        let edgeX = w / 100, edgeY = h / 100
        var minX = w, maxX = -1, minRow = h, maxRow = -1
        for row in edgeY..<(h - edgeY) {
            let base = row * w
            for x in edgeX..<(w - edgeX) where pixels[base + x] < 160 {
                minX = min(minX, x); maxX = max(maxX, x)
                minRow = min(minRow, row); maxRow = max(maxRow, row)
            }
        }
        guard maxX > minX, maxRow > minRow else { return box }
        // Rows in memory run top-down; page space runs bottom-up.
        let sx = box.width / CGFloat(w), sy = box.height / CGFloat(h)
        return CGRect(x: box.minX + CGFloat(minX) * sx, y: box.maxY - CGFloat(maxRow + 1) * sy,
                      width: CGFloat(maxX - minX + 1) * sx, height: CGFloat(maxRow - minRow + 1) * sy)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        hideBar()
        activeHighlightID = nil
        if let hit = highlight(at: gesture.location(in: self)) { focusHighlight(hit.id, rect: hit.rect) }
    }

    /// Hides the bar as soon as the page is dragged.
    private func watchScrolling() {
        guard watchedScroll == nil else { return }
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        guard let scroll = find(self) else { return }
        scroll.panGestureRecognizer.addTarget(self, action: #selector(scrolled(_:)))
        watchedScroll = scroll
    }

    @objc private func scrolled(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began, bar != nil { hideBar(); activeHighlightID = nil }
    }
    #else
    override func mouseDown(with event: NSEvent) {
        hideBar()
        activeHighlightID = nil
        lastClickCount = event.clickCount
        mouseSelectionPending = false
        // A double-click selects the word even inside a highlight, so it can be saved to the word list.
        if event.clickCount < 2, let hit = highlight(at: convert(event.locationInWindow, from: nil)) {
            focusHighlight(hit.id, rect: hit.rect)
            return
        }
        isMouseSelecting = true
        // PDFKit tracks the whole drag inside this call, so the button is normally up when it returns.
        super.mouseDown(with: event)
        if NSEvent.pressedMouseButtons & 1 == 0 { isMouseSelecting = false }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        isMouseSelecting = false
    }

    override func scrollWheel(with event: NSEvent) {
        if bar != nil { hideBar(); activeHighlightID = nil }
        super.scrollWheel(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard currentSelection?.string?.isEmpty == false else { return menu }
        let ask = NSMenuItem(title: "Ask Claude About Selection", action: #selector(menuAsk), keyEquivalent: "")
        ask.target = self
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(ask, at: 0)
        for color in HighlightColor.allCases.reversed() {
            let item = NSMenuItem(title: "Highlight \(color.label)", action: #selector(menuHighlight(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color.rawValue
            item.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [color.nsColor]))
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    @objc private func menuHighlight(_ item: NSMenuItem) {
        highlightSelection(HighlightColor(rawValue: item.representedObject as? String ?? "") ?? .yellow)
    }

    @objc private func menuAsk() { askAboutSelection() }
    #endif
}

#if os(iOS)
/// Lets the highlight tap run alongside PDFKit's own gestures.
/// The system's three-finger editing menu (undo, copy, paste) is driven by recognizers outside this view,
/// on the window. They wait for the view's three-finger tap, which wins, so the menu never opens over a
/// fit-to-text. Recognizers inside the view (scrolling, PDFKit's own) are left alone.
final class OwnsThreeFingerTap: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let host = gestureRecognizer.view, let view = other.view else { return false }
        return !view.isDescendant(of: host)
    }
}

final class SimultaneousTapDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif

struct SelectionBar: View {
    var activeColor: HighlightColor?
    var isExisting: Bool
    /// Set when the selection is a word that was just saved to the word list.
    var onSaveWord: (() -> Void)?
    var onUndoWord: (() -> Void)?
    var onColor: (HighlightColor) -> Void
    var onAsk: () -> Void
    var onCopy: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(HighlightColor.allCases) { c in
                Button { onColor(c) } label: {
                    Circle().fill(c.color).frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(.white.opacity(activeColor == c ? 1 : 0.18), lineWidth: activeColor == c ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help("Highlight \(c.label)")
            }
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 16).padding(.horizontal, 2)
            if Platform.hasClaude {
                Button(action: onAsk) { Label("Ask Claude", systemImage: "sparkle").labelStyle(.titleAndIcon) }
                    .buttonStyle(BarButtonStyle())
            }
            Button("Copy", action: onCopy).buttonStyle(BarButtonStyle())
            if let onSaveWord {
                Button("Save Word", action: onSaveWord).buttonStyle(BarButtonStyle())
            }
            if let onUndoWord {
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 16).padding(.horizontal, 2)
                Text("✓ Saved to Words").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                Button("Undo", action: onUndoWord).buttonStyle(BarButtonStyle())
            }
            if isExisting {
                Button("Remove", action: onRemove)
                    .buttonStyle(BarButtonStyle(tint: Color(red: 1, green: 0.54, blue: 0.5)))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.11).opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .padding(14)
        .environment(\.colorScheme, .dark)
    }
}

struct BarButtonStyle: ButtonStyle {
    var tint: Color = .white
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(tint.opacity(0.92))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7).fill(.white.opacity(configuration.isPressed ? 0.18 : 0.0001)))
            .contentShape(Rectangle())
    }
}
