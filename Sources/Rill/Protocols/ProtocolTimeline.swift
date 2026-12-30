import RillCore
import SwiftUI

/// One transient, bounded presentation for calls, stream frames and broker messages.
struct ProtocolTimeline: View {
    let records: [StreamRecord]
    let retainedBytes: Int
    let emptyTitle: String
    let emptyDetail: String
    var clear: (() -> Void)?
    var canClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: RillSpacing.controls) {
                Label("Session timeline", systemImage: "clock").font(.headline)
                Spacer(minLength: 4)
                Text(
                    "\(records.count) · \(ByteCountFormatter.string(fromByteCount: Int64(retainedBytes), countStyle: .memory))"
                )
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help("\(records.count) records · \(retainedBytes) bytes retained")
                .accessibilityLabel("\(records.count) records, \(retainedBytes) bytes retained")
                PayloadZoom()
                if let clear {
                    Button(
                        "Clear timeline", systemImage: "trash", role: .destructive, action: clear
                    )
                    .disabled(!canClear || records.isEmpty)
                }
            }.rillControls(size: .compact)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if records.isEmpty {
                        RillToolEmpty(title: emptyTitle, detail: emptyDetail, icon: "waveform.path")
                    }
                    ForEach(records) { record in
                        ProtocolEvent(record: record)
                        if record.id != records.last?.id { Divider() }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .defaultScrollAnchor(records.isEmpty ? .center : .topLeading, for: .alignment)
            .frame(minHeight: 82).rillToolPanel()
        }
    }
}

private struct ProtocolEvent: View {
    @PayloadTextSize private var payloadSize
    let record: StreamRecord

    private var marker: (String, Color) {
        if record.kind == .error { return ("exclamationmark.circle", RillPalette.destructive) }
        switch record.direction {
        case .inbound: return ("arrow.down.left", RillPalette.accent)
        case .outbound: return ("arrow.up.right", .blue)
        case .system: return ("circle.dotted", .secondary)
        }
    }

    private var preview: String {
        if record.kind == .binary {
            return record.data.prefix(8192).base64EncodedString()
                + (record.data.count > 8192 ? "\n(binary preview limited to 8 KiB)" : "")
        }
        return String(decoding: record.data.prefix(65536), as: UTF8.self)
            + (record.data.count > 65536 ? "\n(text preview limited to 64 KiB)" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Label(record.direction.rawValue.capitalized, systemImage: marker.0)
                    .font(.caption.weight(.semibold)).foregroundStyle(marker.1)
                Text(record.kind == .binary ? "binary · Base64" : record.kind.rawValue)
                Spacer()
                Text(record.date, format: .dateTime.hour().minute().second()).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            if let fact = record.observation {
                Text(fact.summary).font(.callout.weight(.medium)).textSelection(.enabled)
            }
            if !record.data.isEmpty {
                Text(verbatim: preview).font(.system(size: payloadSize, design: .monospaced))
                    .textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
