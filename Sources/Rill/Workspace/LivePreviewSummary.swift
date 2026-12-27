import RillCore
import SwiftUI

/// Both sizes display the same masked snapshot. Expanding never prepares a second request.
struct LivePreviewSummary: View {
    let snapshot: RequestPreview
    let expanded: Bool

    private var summary: PreparedRequestSummary { snapshot.summary }
    private var bodyDetail: String {
        if snapshot.deferredUpload { return "Upload at send" }
        if snapshot.deferredSecrets { return "Credentials at send" }
        return summary.bodyBytes.map { "\($0) body bytes" } ?? "No body"
    }

    var body: some View {
        if expanded {
            notice
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    overview(stacked: true, visible: summary.headers.count)
                    Divider()
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(summary.headers.indices, id: \.self) { index in
                            header(summary.headers[index], nameWidth: 220)
                                .rillControlProbe("preview.detail.\(index)")
                        }
                    }
                }
                .padding(RillSpacing.section)
            }.rillToolPanel()
        } else {
            GeometryReader { viewport in
                let stacked = viewport.size.width < 690
                let short = !stacked && viewport.size.height < 160
                let spacing: CGFloat = short ? 4 : 8
                // Use the extra width of a stacked workbench to fit whole header rows
                // alongside each other. Reserve space for the URL, counts and privacy notice.
                let rowHeight: CGFloat = short ? 18 : 21
                let available = max(0, viewport.size.height - (stacked ? 150 : short ? 62 : 88))
                let columns = short ? min(3, Int(viewport.size.width / 345)) : 1
                let visible = min(summary.headers.count, columns * Int(available / rowHeight))
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: spacing) {
                        VStack(alignment: .leading, spacing: spacing) {
                            overview(stacked: stacked, visible: visible)
                            if visible > 0 {
                                Divider()
                                let columnWidth = viewport.size.width / CGFloat(columns)
                                LazyVGrid(
                                    columns: Array(
                                        repeating: GridItem(.flexible(minimum: 0), spacing: 20),
                                        count: columns),
                                    spacing: 0
                                ) {
                                    ForEach(0..<visible, id: \.self) { index in
                                        header(
                                            summary.headers[index],
                                            nameWidth: columnWidth < 390
                                                ? nil : min(190, columnWidth * 0.32)
                                        )
                                        .frame(height: rowHeight)
                                        .rillControlProbe("preview.header.\(index)")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, short ? 6 : 12).rillToolPanel()
                        notice
                    }
                    overview(stacked: stacked, visible: 0)
                }
            }
        }
    }

    private var notice: some View {
        Label(
            "Query and custom header values are masked. Cookies, files and secrets are applied at send. Dynamic values can change.",
            systemImage: "lock.shield"
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .rillControlProbe("preview.notice")
    }

    private func overview(stacked: Bool, visible: Int) -> some View {
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        let count = summary.headers.count
        let number = visible > 0 && visible < count ? "\(visible) of \(count)" : "\(count)"
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                RequestMethodBadge(method: summary.method)
                    .lineLimit(expanded ? nil : 1)
                Text(display(summary.url, limit: 4096))
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .lineLimit(expanded ? nil : stacked ? 2 : 1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 16) {
                Label("\(number) \(count == 1 ? "header" : "headers")", systemImage: "list.bullet")
                Label(bodyDetail, systemImage: "doc.text")
            }
            .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            .fixedSize(horizontal: !stacked, vertical: true)
        }
    }

    private func header(_ field: Field, nameWidth: CGFloat?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(display(field.name, limit: 120)).fontWeight(.medium)
                .frame(width: nameWidth, alignment: .leading)
            Text(display(field.value, limit: 512)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: nameWidth == nil ? .trailing : .leading)
        }
        .font(.system(.callout, design: .monospaced))
        .lineLimit(expanded ? nil : 1)
        .textSelection(.enabled)
    }

    private func display(_ value: String, limit: Int) -> String {
        guard !expanded else { return value }
        let prefix = value.prefix(limit)
        return prefix.endIndex == value.endIndex ? value : String(prefix) + "…"
    }
}
