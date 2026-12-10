import AppKit
import Combine
import CryptoKit
import Foundation
import PDFKit
import SwiftUI

// MARK: - Commands

/// `manual` subcommands. Page numbers are 1-based PDF page numbers (the `#page=` anchor),
/// not the page numbers printed in the guide.
public enum ManualCommand: Equatable {
    case status
    case fetch(from: String?)
    case search(query: String, limit: Int)
    case text(page: Int)
    case image(page: Int, highlights: ManualHighlightSpec, scale: Double, out: String?)
    case show(page: Int, highlights: ManualHighlightSpec, caption: String?)
    case hide

    public static let usage = "usage: manual <status | fetch [--from <pdf>] | search <query> [--limit N] | text <page> | image <page> [--find <t>]... [--box x,y,w,h]... [--scale N] [--out <png>] | show <page> [--find <t>]... [--box x,y,w,h]... [--text <caption>] | hide>"

    public static func parse(_ args: [String]) -> Result<ManualCommand, Error> {
        guard let sub = args.first else { return .failure(CmdError(usage)) }
        let rest = Array(args.dropFirst())
        switch sub {
        case "status":
            return rest.isEmpty ? .success(.status) : .failure(CmdError("usage: manual status"))
        case "hide":
            return rest.isEmpty ? .success(.hide) : .failure(CmdError("usage: manual hide"))
        case "fetch":
            if rest.isEmpty { return .success(.fetch(from: nil)) }
            guard rest.count == 2, rest[0] == "--from", !rest[1].isEmpty else {
                return .failure(CmdError("usage: manual fetch [--from <pdf>]"))
            }
            return .success(.fetch(from: rest[1]))
        case "search":
            var words: [String] = []
            var limit = 10
            var i = 0
            while i < rest.count {
                if rest[i] == "--limit" {
                    guard i + 1 < rest.count, let n = Int(rest[i + 1]), (1...66).contains(n) else {
                        return .failure(CmdError("--limit expects 1..66"))
                    }
                    limit = n
                    i += 2
                    continue
                }
                if rest[i].hasPrefix("--") { return .failure(CmdError("unknown option: \(rest[i])")) }
                words.append(rest[i])
                i += 1
            }
            let query = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return .failure(CmdError("usage: manual search <query> [--limit N]")) }
            return .success(.search(query: query, limit: limit))
        case "text":
            guard rest.count == 1, let page = Int(rest[0]) else { return .failure(CmdError("usage: manual text <page>")) }
            return .success(.text(page: page))
        case "image", "show":
            guard let first = rest.first, let page = Int(first) else {
                return .failure(CmdError("usage: manual \(sub) <page> [flags]"))
            }
            var spec = ManualHighlightSpec()
            var scale = 2.0
            var out: String?
            var caption: String?
            var i = 1
            func value() -> String? {
                guard i + 1 < rest.count else { return nil }
                i += 1
                return rest[i]
            }
            while i < rest.count {
                let flag = rest[i]
                switch flag {
                case "--find":
                    guard let v = value(), !v.trimmingCharacters(in: .whitespaces).isEmpty else { return .failure(CmdError("--find requires text")) }
                    spec.find.append(v)
                case "--box":
                    guard let v = value(), let rect = ManualHighlightSpec.parseBox(v) else {
                        return .failure(CmdError("--box expects x,y,w,h in page points with positive size"))
                    }
                    spec.boxes.append(rect)
                case "--scale" where sub == "image":
                    guard let v = value(), let s = Double(v), (0.5...4).contains(s) else { return .failure(CmdError("--scale expects 0.5..4")) }
                    scale = s
                case "--out" where sub == "image":
                    guard let v = value(), !v.isEmpty else { return .failure(CmdError("--out requires a path")) }
                    out = v
                case "--text" where sub == "show":
                    guard let v = value() else { return .failure(CmdError("--text requires a value")) }
                    caption = v
                default:
                    return .failure(CmdError("unknown option for manual \(sub): \(flag)"))
                }
                i += 1
            }
            return .success(sub == "image"
                ? .image(page: page, highlights: spec, scale: scale, out: out)
                : .show(page: page, highlights: spec, caption: caption))
        default:
            return .failure(CmdError("unknown manual subcommand: \(sub)"))
        }
    }
}

/// Highlights requested on a page: phrases to find and explicit boxes in page points
/// (top-left origin, y down, as in a rendered page image divided by its scale).
public struct ManualHighlightSpec: Equatable {
    public var find: [String] = []
    public var boxes: [CGRect] = []

    public static func parseBox(_ raw: String) -> CGRect? {
        let parts = raw.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 4, let x = parts[0], let y = parts[1], let w = parts[2], let h = parts[3], w > 0, h > 0 else {
            return nil
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

// MARK: - Library

/// Where a device's official user guide comes from, pinned by checksum so page numbers stay valid.
public struct ManualSource: Equatable {
    public let title: String
    public let url: URL
    public let sha256: String
    /// Name of the cached copy.
    public let fileName: String

    public init(title: String, url: URL, sha256: String, fileName: String) {
        self.title = title
        self.url = url
        self.sha256 = sha256
        self.fileName = fileName
    }
}

/// A device's official user guide, cached outside the repository (which never stores manual
/// PDFs) and verified against its pinned checksum.
@MainActor
public final class ManualLibrary {
    public let source: ManualSource
    public let directory: URL
    public let expectedSHA256: String
    public var download: (URL) async throws -> Data = { url in
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw CmdError("download failed with HTTP \(http.statusCode)")
        }
        return data
    }
    private var cached: PDFDocument?

    /// `expectedSHA256` overrides the source's checksum (tests use synthetic PDFs).
    public init(directory: URL, source: ManualSource, expectedSHA256: String? = nil) {
        self.directory = directory
        self.source = source
        self.expectedSHA256 = expectedSHA256 ?? source.sha256
    }

    public var fileURL: URL { directory.appendingPathComponent(source.fileName) }
    public var rendersDirectory: URL { directory.appendingPathComponent("renders", isDirectory: true) }

    /// The verified document, or `nil` when it has not been fetched.
    public var document: PDFDocument? {
        if let cached { return cached }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        cached = PDFDocument(url: fileURL)
        return cached
    }
}

extension ManualLibrary {
    public func requireDocument() throws -> PDFDocument {
        guard let document else {
            throw CmdError("manual not installed; run `manual fetch` (or `manual fetch --from <pdf>`)")
        }
        return document
    }

    public func statusJSON() -> [String: Any] {
        var obj: [String: Any] = ["installed": document != nil, "title": source.title, "source": source.url.absoluteString, "sha256": expectedSHA256]
        if let document {
            obj["pages"] = document.pageCount
            obj["path"] = fileURL.path
        }
        return obj
    }
}

extension ManualLibrary {
    public func fetch(from path: String?) async throws {
        let data: Data
        if let path {
            let url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
            do {
                data = try Data(contentsOf: url)
            } catch {
                throw CmdError("cannot read \(url.path): \(error.localizedDescription)")
            }
        } else {
            data = try await download(source.url)
        }
        try install(data)
    }

    public func install(_ data: Data) throws {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedSHA256 else {
            throw CmdError("checksum mismatch (got \(digest.prefix(12))…, expected \(expectedSHA256.prefix(12))…); Akai may have published a new guide revision")
        }
        guard PDFDocument(data: data) != nil else { throw CmdError("file is not a readable PDF") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        cached = nil
    }

    public func page(_ number: Int) throws -> PDFPage {
        let document = try requireDocument()
        guard (1...document.pageCount).contains(number), let page = document.page(at: number - 1) else {
            throw CmdError("page out of range (1..\(document.pageCount))")
        }
        return page
    }

    public func text(page number: Int) throws -> String {
        try page(number).string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public struct SearchHit: Equatable {
        public let page: Int
        public let matches: Int
        public let snippet: String

        public init(page: Int, matches: Int, snippet: String) {
            self.page = page
            self.matches = matches
            self.snippet = snippet
        }
    }

    /// Pages containing `query` (case-insensitive), in page order, with the first matching line.
    public func search(_ query: String, limit: Int) throws -> [SearchHit] {
        let document = try requireDocument()
        var hits: [Int: (count: Int, snippet: String)] = [:]
        for selection in document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive]) {
            guard let page = selection.pages.first else { continue }
            let number = document.index(for: page) + 1
            if var hit = hits[number] {
                hit.count += 1
                hits[number] = hit
            } else {
                hits[number] = (1, Self.snippet(for: query, in: page.string ?? ""))
            }
        }
        return hits.keys.sorted().prefix(limit).map { SearchHit(page: $0, matches: hits[$0]!.count, snippet: hits[$0]!.snippet) }
    }

    public static func snippet(for query: String, in text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        let line = lines.first { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            ?? lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 160 ? String(trimmed.prefix(157)) + "..." : trimmed
    }

    /// Boxes (page points, top-left origin) of `phrase` on a page. The most specific matches
    /// win: exact case before case-insensitive, then whole words before word fragments, so
    /// "STEP SEQ" marks the button name rather than every "Step Sequencer".
    public func find(_ phrase: String, onPage number: Int) throws -> [CGRect] {
        let document = try requireDocument()
        let page = try page(number)
        let height = page.bounds(for: .mediaBox).height
        func matches(_ options: NSString.CompareOptions) -> [PDFSelection] {
            document.findString(phrase, withOptions: options).filter { $0.pages.first == page }
        }
        var candidates = matches([])
        if candidates.isEmpty {
            candidates = matches([.caseInsensitive, .diacriticInsensitive])
        }
        let wholeWords = candidates.filter { Self.isWholeWord($0, phrase: phrase) }
        return (wholeWords.isEmpty ? candidates : wholeWords).map { selection in
            let r = selection.bounds(for: page)
            return CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
        }
    }

    /// Whether the characters just outside a match are not letters or digits.
    public static func isWholeWord(_ selection: PDFSelection, phrase: String) -> Bool {
        guard let widened = selection.copy() as? PDFSelection else { return true }
        widened.extend(atStart: 1)
        widened.extend(atEnd: 1)
        let text = widened.string ?? ""
        guard let range = text.range(of: phrase, options: [.caseInsensitive, .diacriticInsensitive]) else { return true }
        let isWordCharacter: (Character) -> Bool = { $0.isLetter || $0.isNumber }
        let before = range.lowerBound > text.startIndex ? text[text.index(before: range.lowerBound)] : nil
        let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
        return !(before.map(isWordCharacter) ?? false) && !(after.map(isWordCharacter) ?? false)
    }

    /// Resolves `--find` phrases and `--box` rectangles to page-point highlight boxes.
    public func highlights(_ spec: ManualHighlightSpec, onPage number: Int) throws -> [CGRect] {
        var boxes: [CGRect] = []
        for phrase in spec.find {
            let found = try find(phrase, onPage: number)
            guard !found.isEmpty else { throw CmdError("\"\(phrase)\" not found on page \(number); try `manual search`") }
            boxes += found
        }
        let size = try pageSize(number)
        for box in spec.boxes {
            guard CGRect(origin: .zero, size: size).intersects(box) else {
                throw CmdError("box \(box) is outside page \(number) (\(Int(size.width))x\(Int(size.height)) points)")
            }
            boxes.append(box)
        }
        return boxes
    }

    public func pageSize(_ number: Int) throws -> CGSize {
        try page(number).bounds(for: .mediaBox).size
    }

    /// Renders a page at `scale` pixels per point with highlight boxes drawn in.
    public func render(page number: Int, scale: CGFloat, highlights: [CGRect]) throws -> CGImage {
        let page = try page(number)
        let bounds = page.bounds(for: .mediaBox)
        let width = Int((bounds.width * scale).rounded())
        let height = Int((bounds.height * scale).rounded())
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CmdError("cannot allocate a \(width)x\(height) render") }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
        for box in highlights {
            // Page boxes are top-left based; the bitmap context is bottom-left based.
            let rect = CGRect(x: box.minX * scale, y: (bounds.height - box.maxY) * scale, width: box.width * scale, height: box.height * scale)
                .insetBy(dx: -1.5 * scale, dy: 0)
            // Highlighter pen: the tint multiplies with the page, so the text stays black, and a
            // thin outline keeps neighbouring letters uncovered.
            context.saveGState()
            context.setBlendMode(.multiply)
            context.setFillColor(CGColor(red: 1, green: 0.86, blue: 0.1, alpha: 1))
            context.fill(rect)
            context.restoreGState()
            context.setStrokeColor(CGColor(red: 0.93, green: 0.55, blue: 0, alpha: 1))
            context.setLineWidth(1.25 * scale)
            context.stroke(rect.insetBy(dx: -0.75 * scale, dy: -0.25 * scale))
        }
        guard let image = context.makeImage() else { throw CmdError("render failed") }
        return image
    }

    public func writePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CmdError("PNG encoding failed") }
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Viewer state

/// A manual page shown to the user in the floating viewer.
public struct ManualView: Equatable {
    public let page: Int
    public let caption: String?
    /// Highlight boxes in page points, top-left origin.
    public let highlights: [CGRect]
    public let pageSize: CGSize
    public let image: CGImage

    public init(page: Int, caption: String?, highlights: [CGRect], pageSize: CGSize, image: CGImage) {
        self.page = page
        self.caption = caption
        self.highlights = highlights
        self.pageSize = pageSize
        self.image = image
    }

    public static func == (lhs: ManualView, rhs: ManualView) -> Bool {
        lhs.page == rhs.page && lhs.caption == rhs.caption && lhs.highlights == rhs.highlights && lhs.image === rhs.image
    }

    public func jsonObject() -> [String: Any] {
        var obj: [String: Any] = ["page": page, "highlights": highlights.map(ScreenPointerJSON.rect)]
        if let caption { obj["caption"] = caption }
        return obj
    }
}

// MARK: - Viewer UI

public struct ManualPageView: View {
    public let view: ManualView
    public let pageCount: Int
    /// Shown in the header when the page has no caption.
    public var title: String = "User Guide"
    public var onClose: () -> Void = {}

    public init(view: ManualView, pageCount: Int, title: String = "User Guide", onClose: @escaping () -> Void = {}) {
        self.view = view
        self.pageCount = pageCount
        self.title = title
        self.onClose = onClose
    }

    /// Compact, regular-weight header text.
    public static let headerFont = AppFonts.nsFont(size: 12)

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("p.\(view.page)/\(pageCount)")
                    .font(Font(Self.headerFont))
                    .foregroundColor(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.yellow))
                    .fixedSize()
                Text(view.caption ?? title)
                    .font(Font(Self.headerFont))
                    .foregroundColor(Color(white: view.caption == nil ? 0.6 : 0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                Text("← →")
                    .font(Font(Self.headerFont))
                    .foregroundColor(Color(white: 0.72))
                    .help("Click the page, then use ←/→ or h/l to turn pages")
                    .fixedSize()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color(white: 0.85))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .help("Close manual page")
            }
            .padding(.horizontal, 10)
            .frame(height: ManualPanelController.headerHeight)
            .background(Color(white: 0.1))

            // Rendered at 2 pixels per point; the window keeps the page's aspect ratio, so the
            // page fills the area below the header exactly.
            Image(decorative: view.image, scale: 2)
                .resizable()
                .interpolation(.high)
                .aspectRatio(view.pageSize, contentMode: .fit)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
        .background(Color(white: 0.16))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.6), lineWidth: 1))
    }
}

/// Floating page viewer. It is a non-activating panel: an agent opening it never takes
/// focus, and clicking it makes it key (for page keys) without activating this app, so
/// the DAW stays the frontmost app.
public final class ManualPanel: NSPanel {
    /// Called with -1 or +1 when the user presses ←/h or →/l while the panel is key.
    public var onTurn: (Int) -> Void = { _ in }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public override func keyDown(with event: NSEvent) {
        guard let delta = Self.pageDelta(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers) else {
            super.keyDown(with: event)
            return
        }
        onTurn(delta)
    }

    public static func pageDelta(keyCode: UInt16, characters: String?) -> Int? {
        switch keyCode {
        case 123: return -1 // left arrow
        case 124: return 1 // right arrow
        default: break
        }
        switch characters?.lowercased() {
        case "h": return -1
        case "l": return 1
        default: return nil
        }
    }
}

public final class ManualHostingView: NSHostingView<ManualPageView> {
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What the manual viewer draws from and reports to.
@MainActor
public protocol ManualViewerSource: AnyObject {
    var manualView: ManualView? { get }
    var manualViewPublisher: AnyPublisher<ManualView?, Never> { get }
    /// Page count of the installed guide, if any.
    var manualPageCount: Int? { get }
    /// The guide's title, shown when a page has no caption.
    var manualTitle: String { get }
    /// Persisted viewer frame.
    var uiState: UIStateStore { get }
    func hideManual(byUser: Bool)
    func turnManualPage(by delta: Int)
}

/// Shows the model's current manual page in a floating, draggable, resizable panel whose
/// frame is saved to the UI state store.
@MainActor
public final class ManualPanelController: NSObject, NSWindowDelegate {
    public static let headerHeight: CGFloat = 30
    public static let minimumWidth: CGFloat = 320

    private let model: ManualViewerSource
    private let anchor: () -> CGRect?
    public private(set) var panel: ManualPanel?
    private var subscription: AnyCancellable?
    private var tracker: WindowFrameTracker?
    private var pageSize = CGSize(width: 595, height: 842)

    /// `anchor` returns the HUD frame; a first-time viewer opens beside it.
    public init(model: ManualViewerSource, anchor: @escaping () -> CGRect? = { nil }) {
        self.model = model
        self.anchor = anchor
        super.init()
        subscription = model.manualViewPublisher.sink { [weak self] view in self?.render(view) }
    }

    public var isShowing: Bool { panel?.isVisible ?? false }

    /// Default panel size for a page: 78% of the visible screen height, keeping the page's aspect ratio.
    public static func panelSize(page: CGSize, visible: CGRect) -> CGSize {
        let pageHeight = max(200, visible.height * 0.78 - headerHeight)
        let width = min((pageHeight * page.width / page.height).rounded(), visible.width * 0.9)
        return fitted(width: width, page: page)
    }

    /// Window size whose area below the header has exactly the page's aspect ratio.
    public static func fitted(width: CGFloat, page: CGSize) -> CGSize {
        let w = max(minimumWidth, width).rounded()
        return CGSize(width: w, height: (headerHeight + w * page.height / page.width).rounded())
    }

    public enum ResizeAxis { case width, height }

    /// The edge a resize from `start` toward `proposed` is driven by, or nil before the pointer
    /// has moved enough to tell.
    public static func resizeAxis(from start: CGSize, to proposed: CGSize, page: CGSize) -> ResizeAxis? {
        let dw = abs(proposed.width - start.width)
        let dh = abs(proposed.height - start.height) * page.width / page.height
        guard max(dw, dh) >= 2 else { return nil }
        return dw >= dh ? .width : .height
    }

    /// Aspect-locked size for `proposed`, with `axis` driving the other edge.
    public static func constrained(_ proposed: CGSize, page: CGSize, axis: ResizeAxis) -> CGSize {
        switch axis {
        case .width: return fitted(width: proposed.width, page: page)
        case .height: return fitted(width: (proposed.height - headerHeight) * page.width / page.height, page: page)
        }
    }

    /// Aspect-locked size for a single resize from `current` toward `proposed`: whichever edge
    /// moved further drives the other.
    public static func constrainedResize(from current: CGSize, to proposed: CGSize, page: CGSize) -> CGSize {
        constrained(proposed, page: page, axis: resizeAxis(from: current, to: proposed, page: page) ?? .width)
    }

    private var liveResizeStart: CGSize?
    private var liveResizeAxis: ResizeAxis?

    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let start = liveResizeStart else {
            return Self.constrainedResize(from: sender.frame.size, to: frameSize, page: pageSize)
        }
        // Pick the driving edge once per drag, measured from where the drag began. Measuring
        // from the last constrained size made the correction itself look like a drag of the
        // other edge, so the window flipped between the two on every event.
        if liveResizeAxis == nil {
            liveResizeAxis = Self.resizeAxis(from: start, to: frameSize, page: pageSize)
        }
        return Self.constrained(frameSize, page: pageSize, axis: liveResizeAxis ?? .width)
    }

    public func windowWillStartLiveResize(_ notification: Notification) {
        liveResizeStart = (notification.object as? NSWindow)?.frame.size ?? panel?.frame.size
        liveResizeAxis = nil
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        liveResizeStart = nil
        liveResizeAxis = nil
    }

    /// First-time frame: left of the HUD on the HUD's screen, top-aligned with it, or the
    /// screen's top-left corner when there is no room beside the HUD.
    public static func defaultFrame(size: CGSize, anchor: CGRect?, screens: [CGRect]) -> CGRect {
        let visible = anchor.flatMap { hud in screens.first { $0.intersects(hud) } } ?? screens.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let top = min(anchor?.maxY ?? visible.maxY - 20, visible.maxY)
        var x = visible.minX + 20
        if let hud = anchor, hud.minX - size.width - 16 >= visible.minX {
            x = hud.minX - size.width - 16
        }
        let y = max(visible.minY, top - size.height)
        return CGRect(x: x, y: y, width: size.width, height: min(size.height, visible.height))
    }

    public func close() {
        model.hideManual(byUser: true)
    }

    private func render(_ view: ManualView?) {
        guard let view else {
            panel?.orderOut(nil)
            return
        }
        pageSize = view.pageSize
        let panel = self.panel ?? makePanel(for: view)
        self.panel = panel
        let pageCount = model.manualPageCount ?? view.page
        let hosting = ManualHostingView(rootView: ManualPageView(view: view, pageCount: pageCount, title: model.manualTitle) { [weak self] in self?.close() })
        // The window sizes the page, never the page's natural pixel size the window.
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.orderFrontRegardless()
    }

    private func makePanel(for view: ManualView) -> ManualPanel {
        let screens = NSScreen.screens.map(\.visibleFrame)
        var frame = model.uiState.state.manualFrame?.usable(on: screens)
            ?? Self.defaultFrame(
                size: Self.panelSize(page: view.pageSize, visible: screens.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)),
                anchor: anchor(),
                screens: screens
            )
        // Re-fit a saved frame to the page's aspect ratio, keeping its top edge in place.
        let size = Self.fitted(width: frame.width, page: view.pageSize)
        frame = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        let panel = ManualPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.minSize = Self.fitted(width: Self.minimumWidth, page: view.pageSize)
        panel.delegate = self
        panel.setFrame(frame, display: false)
        panel.onTurn = { [weak model] (delta: Int) in model?.turnManualPage(by: delta) }
        tracker = WindowFrameTracker(window: panel) { [weak model] (frame: CGRect) in
            model?.uiState.update { $0.manualFrame = StoredRect(frame) }
        }
        return panel
    }
}
