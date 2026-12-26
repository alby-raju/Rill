import ImageIO
import RillCore
import SwiftUI

struct ResponseBodyPreview: View {
    let exchange: Exchange
    let pretty: Bool
    let fontSize: Double
    var findTrigger = 0
    @ViewState private var image: CGImage?
    @ViewState private var kind: ResponseKind?
    @ViewState private var preview: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(kind?.rawValue ?? "Preparing preview…").font(.caption).foregroundStyle(
                    .secondary)
                if exchange.bodyWasTruncated == true {
                    Text(
                        "Retained snapshot: \(exchange.body.count) of \(exchange.originalBodyBytes ?? exchange.body.count) bytes"
                    ).font(.caption).foregroundStyle(.orange)
                }
            }.padding(.horizontal, 20)
            if exchange.bodyWasTruncated == true && exchange.body.isEmpty {
                ContentUnavailableView(
                    "Body not retained", systemImage: "archivebox",
                    description: Text(
                        "Snapshot bodies are omitted by default. Metadata and checks remain available."
                    ))
            } else if kind == .image {
                if let image {
                    ScrollView {
                        Image(decorative: image, scale: 1).resizable().scaledToFit().frame(
                            maxWidth: 1024
                        ).padding(20)
                    }
                } else {
                    ContentUnavailableView(
                        "Image preview unavailable", systemImage: "photo",
                        description: Text(
                            "Only complete PNG/JPEG/GIF payloads within preview and pixel limits are decoded. Export retained bytes to inspect."
                        ))
                }
            } else {
                if kind == .html {
                    Text("HTML is shown as source. Scripts and remote resources are never loaded.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20)
                }
                if let preview {
                    ResponseTextView(
                        text: preview, fontSize: fontSize, findTrigger: findTrigger,
                        highlight: kind == .json && pretty
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if kind == .binary {
                    Text("Hex preview: first 4 KiB. Export preserves retained bytes.").font(
                        .caption
                    ).foregroundStyle(.secondary).padding(.horizontal, 20)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    return (kind, text)
                }
                let result = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                guard !Task.isCancelled else { return }
                kind = result.0
                preview = result.1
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
private struct ResponseTextView: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let findTrigger: Int
    let highlight: Bool
    func makeCoordinator() -> ResponseTextCoordinator { ResponseTextCoordinator(findTrigger) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.identifier = NSUserInterfaceItemIdentifier("rill.response.text")
        view.setAccessibilityLabel("Response body")
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.usesFindBar = true
        view.textContainerInset = NSSize(width: 15, height: 10)
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.layoutManager?.allowsNonContiguousLayout = true
        context.coordinator.attach(view, in: scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if view.font != font { view.font = font }
        if context.coordinator.previous != findTrigger {
            context.coordinator.previous = findTrigger
            view.window?.makeFirstResponder(view)
            let command = NSMenuItem()
            command.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
            view.performTextFinderAction(command)
        }
        context.coordinator.update(text: text, highlight: highlight)
    }
}
