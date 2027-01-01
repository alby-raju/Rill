import ImageIO
import RillCore
import SwiftUI

struct ResponseBodyPreview: View {
    @EnvironmentObject private var store: WorkbenchStore
    let exchange: Exchange
    let pretty: Bool
    let fontSize: Double
    let scale: Double
    let compactZoom: PayloadZoom?
    var findTrigger = 0
    @ViewState private var image: CGImage?
    @ViewState private var kind: ResponseKind?
    @ViewState private var preview: String?
    @ViewState private var completeText: String?
    @ViewState private var render = false
    @ViewState private var simple = false
    @ViewState private var live = false
    @ViewState private var styled: IsolatedHTML?
    @ViewState private var rendered: RenderedHTML?
    @ViewState private var renderError: String?
    private func menu(_ url: URL) -> NSMenu {
        store.responseLinkMenu(url, for: exchange)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: RillSpacing.controls) {
                Text(render ? "Offline HTML" : kind?.rawValue ?? "Preparing preview…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                // In a short split the Body toolbar shares its row with the tabs.
                compactZoom
                if let preview, let kind, kind != .binary {
                    MessageToolsButton(
                        readOnly: completeText ?? preview, kind: kind, baseURL: exchange.url,
                        incomplete: completeText == nil
                            && (exchange.previewIsTruncated || exchange.bodyWasTruncated == true),
                        zoom: .response, linkMenu: menu)
                }
                if kind == .html {
                    Button {
                        live = true
                    } label: {
                        Image(systemName: "globe")
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .help(
                        "Review a fresh GET in a private browser with interactive forms and JavaScript"
                    )
                    .accessibilityLabel("Open live web session")
                    .disabled(InteractivePage(exchange.url) == nil)
                    .sheet(isPresented: $live) { InteractivePageView(address: exchange.url) }
                    if render {
                        Toggle("Reader", isOn: $simple).rillExplain("Reader")
                            .help("Use the native text reader without document styling")
                    }
                    Toggle("Render", isOn: $render).rillExplain("Render")
                        .help(
                            "Toggle source and offline HTML with local styles. Scripts and external resources are blocked."
                        )
                        .disabled(
                            exchange.body.count > 2 * 1024 * 1024
                                || exchange.bodyWasTruncated == true)
                }
            }.font(.callout).padding(.horizontal, RillSpacing.section)
            if exchange.bodyWasTruncated == true {
                Text(
                    "Retained \(exchange.body.count) of \(exchange.originalBodyBytes ?? exchange.body.count) bytes in this snapshot"
                )
                .font(.caption).foregroundStyle(.orange).padding(.horizontal, RillSpacing.section)
            }
            if exchange.bodyWasTruncated == true && exchange.body.isEmpty {
                RillScrollView {
                    RillToolEmpty(
                        title: "Body not retained",
                        detail:
                            "Snapshot bodies are omitted by default. Metadata and checks remain available.",
                        icon: "archivebox")
                }
            } else if kind == .image {
                if let image {
                    GeometryReader { viewport in
                        let width = min(1024, max(0, viewport.size.width - 40)) * scale
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                                .frame(width: width).padding(20)
                                .frame(minWidth: viewport.size.width)
                        }
                    }
                } else {
                    RillScrollView {
                        RillToolEmpty(
                            title: "Image preview unavailable",
                            detail:
                                "Only complete PNG, JPEG and GIF payloads within preview and pixel limits can be shown. Export the retained bytes to inspect the image.",
                            icon: "photo")
                    }
                }
            } else {
                if render && kind == .html {
                    if !simple, let styled {
                        IsolatedHTMLView(
                            html: styled, fontSize: fontSize, findTrigger: findTrigger, menu: menu)
                    } else if simple, let rendered {
                        ResponseTextView(
                            text: rendered.runs.map(\.text).joined(), fontSize: fontSize,
                            findTrigger: findTrigger, highlight: false, linkMenu: menu,
                            rendered: rendered)
                    } else if let renderError {
                        Text(renderError).foregroundStyle(.orange).padding(
                            .horizontal, RillSpacing.section)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if let preview {
                    ResponseTextView(
                        text: preview, fontSize: fontSize, findTrigger: findTrigger,
                        highlight: kind == .json && pretty, baseURL: exchange.url, linkMenu: menu
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if kind == .binary {
                    Text("Hex preview: first 4 KiB. Export preserves retained bytes.").font(
                        .caption
                    ).foregroundStyle(.secondary).padding(.horizontal, RillSpacing.section)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: render ? (simple ? 2 : 1) : 0) {
                guard render, simple ? rendered == nil : styled == nil else { return }
                renderError = nil
                let work = Task.detached(priority: .userInitiated) {
                    [exchange, simple] () throws -> (RenderedHTML?, IsolatedHTML?) in
                    if simple {
                        return (try RenderedHTML(exchange.text, baseURL: exchange.url), nil)
                    }
                    return (nil, try IsolatedHTML(exchange.text, baseURL: exchange.url))
                }
                let result = await withTaskCancellationHandler {
                    await work.result
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let result):
                    if let html = result.0 { rendered = html }
                    if let document = result.1 { styled = document }
                case .failure(let error): renderError = error.localizedDescription
                }
            }
            .task(id: pretty) {
                // The parent keys this view by exchange ID. Keep the last render visible
                // during a mode change and never publish a cancelled formatter's result.
                let work = Task.detached(priority: .userInitiated) { [exchange, pretty] in
                    let kind = ResponseInspection.kind(exchange)
                    let text: String?
                    switch kind {
                    case .image: text = nil
                    case .binary: text = ResponseInspection.hex(exchange.body)
                    default: text = exchange.previewText(pretty: pretty)
                    }
                    let complete =
                        exchange.bodyWasTruncated != true
                            && exchange.body.count <= 8 * 1024 * 1024 && kind != .image
                            && kind != .binary
                        ? String(data: exchange.body, encoding: .utf8) : nil
                    return (kind, text, complete)
                }
                let result = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else { return }
                kind = result.0
                preview = result.1
                completeText = result.2
                guard kind == .image, image == nil, !exchange.previewIsTruncated,
                    exchange.bodyWasTruncated != true
                else { return }
                let data = exchange.body
                let decode = Task.detached(priority: .userInitiated) { Self.decodeImage(data) }
                let decoded = await withTaskCancellationHandler {
                    await decode.value
                } onCancel: {
                    decode.cancel()
                }
                if !Task.isCancelled { image = decoded }
            }
    }
    nonisolated private static func decodeImage(_ data: Data) -> CGImage? {
        guard !Task.isCancelled,
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let type = CGImageSourceGetType(source) as String?,
            ["public.png", "public.jpeg", "com.compuserve.gif"].contains(type),
            CGImageSourceGetCount(source) <= 1000,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
            width.doubleValue > 0, height.doubleValue > 0,
            width.doubleValue * height.doubleValue <= 16_000_000
        else { return nil }
        guard !Task.isCancelled else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
    }
}

/// Lay out only the visible text in a bounded native viewport. A single fixed-size
/// SwiftUI Text can exceed the drawing surface for a long line or many JSON rows.
struct ResponseTextView: View {
    let text: String
    let fontSize: Double
    let findTrigger: Int
    let highlight: Bool
    var baseURL: String?
    var linkMenu: ((URL) -> NSMenu)?
    var selection: NSRange?
    var previewLabel: String?
    var rendered: RenderedHTML?
    var requestFormat: RequestRepresentation?
    @ViewState private var finder = RillTextFinder()

    var body: some View {
        VStack(spacing: 0) {
            if finder.isPresented {
                RillTextFindBar(
                    finder: finder, text: text,
                    label: "Find in " + (previewLabel ?? "response")
                )
                .padding(.horizontal, RillSpacing.section).padding(.vertical, 5)
            }
            if let rendered {
                RenderedMessageView(
                    html: rendered, fontSize: fontSize, linkMenu: linkMenu, finder: finder)
            } else {
                NativeResponseText(
                    text: text, fontSize: fontSize, highlight: highlight,
                    baseURL: baseURL, linkMenu: linkMenu, selection: selection,
                    previewLabel: previewLabel, requestFormat: requestFormat, finder: finder)
            }
        }
        .onChange(of: findTrigger) { finder.open() }
    }
}

private final class ResponseMessageTextView: MessageTextView {
    weak var coordinator: ResponseTextCoordinator?

    override func viewWillDraw() {
        super.viewWillDraw()
        coordinator?.prepareForDisplay()
    }
}

private struct NativeResponseText: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let highlight: Bool
    let baseURL: String?
    let linkMenu: ((URL) -> NSMenu)?
    let selection: NSRange?
    let previewLabel: String?
    let requestFormat: RequestRepresentation?
    let finder: RillTextFinder
    func makeCoordinator() -> ResponseTextCoordinator { ResponseTextCoordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        Self.scrollView(context.coordinator, finder: finder)
    }

    static func scrollView(_ coordinator: ResponseTextCoordinator, finder: RillTextFinder)
        -> NSScrollView
    {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        let view = ResponseMessageTextView(frame: .zero)
        view.coordinator = coordinator
        view.minSize = .zero
        view.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = view
        view.identifier = NSUserInterfaceItemIdentifier("rill.response.text")
        view.setAccessibilityLabel("Response body")
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.attachFinder(finder)
        view.textContainerInset = NSSize(width: 15, height: 10)
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.layoutManager?.allowsNonContiguousLayout = true
        coordinator.attach(view, in: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MessageTextView else { return }
        view.baseURL = baseURL
        view.linkMenu = linkMenu
        view.identifier = NSUserInterfaceItemIdentifier(
            previewLabel == nil ? "rill.response.text" : "rill.preview.text")
        view.setAccessibilityLabel(previewLabel ?? "Response body")
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if view.font != font { view.font = font }
        context.coordinator.update(text: text, highlight: highlight, requestFormat: requestFormat)
        if let selection, view.selectedRange() != selection,
            NSMaxRange(selection) <= view.string.utf16.count
        {
            view.setSelectedRange(selection)
            view.scrollRangeToVisible(selection)
        }
    }
}

private struct RenderedMessageView: NSViewRepresentable {
    var html: RenderedHTML
    var fontSize: Double
    var linkMenu: ((URL) -> NSMenu)?
    let finder: RillTextFinder
    func makeCoordinator() -> ResponseTextCoordinator { ResponseTextCoordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        NativeResponseText.scrollView(context.coordinator, finder: finder)
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MessageTextView else { return }
        view.rendered = true
        view.linkMenu = linkMenu
        guard context.coordinator.renderSize != fontSize else { return }
        context.coordinator.renderSize = fontSize
        view.renderedLinks = []
        let text = NSMutableAttributedString()
        for run in html.runs {
            let size = fontSize + 2 + (run.heading == 0 ? 0 : Double(7 - run.heading) * 2)
            let weight: NSFont.Weight = run.bold ? .bold : .regular
            var font: NSFont =
                run.code
                ? .monospacedSystemFont(ofSize: size, weight: weight)
                : .systemFont(ofSize: size, weight: weight)
            if run.italic {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: NSColor.textColor,
            ]
            if let link = run.link {
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.foregroundColor] = NSColor.linkColor
                view.renderedLinks.append(
                    (NSRange(location: text.length, length: run.text.utf16.count), link))
            }
            text.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        view.isRichText = true
        view.textStorage?.setAttributedString(text)
    }
}
