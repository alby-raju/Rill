import RillCore
import SwiftUI

struct RillAboutView: View {
    @ViewState private var document: RillLegalDocument?

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 80, height: 80)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Rill").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("Version \(RillUpdates.currentTag.dropFirst()) (\(RillVersion.build))")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("A workspace for testing APIs on your Mac.")
            HStack(spacing: 18) {
                ForEach(RillLegalDocument.allCases) { item in
                    Button(item.rawValue) { document = item }
                        .rillControlProbe("about." + item.rawValue)
                }
            }.buttonStyle(.link)
        }
        .multilineTextAlignment(.center)
        .rillDialogFrame(.decision).fixedSize()
        .sheet(item: $document) { LegalDocumentView(document: $0) }
    }
}

enum RillLegalDocument: String, CaseIterable, Identifiable, Sendable {
    case license = "License"
    case notices = "Third-Party Notices"

    var id: Self { self }

    @concurrent func read() async throws -> String {
        let url =
            switch self {
            case .license: RillResources.url(forResource: "LICENSE")
            case .notices:
                RillResources.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt")
            }
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        let data = try BoundedFileInput.read(url, limit: 8 * 1024 * 1024)
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text
    }
}

private struct LegalDocumentView: View {
    let document: RillLegalDocument
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var text: String?
    @ViewState private var findTrigger = 0

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(document.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Find") { findTrigger += 1 }.keyboardShortcut("f")
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let text {
                ResponseTextView(
                    text: text, fontSize: 12, findTrigger: findTrigger, highlight: false,
                    previewLabel: document.rawValue
                ).rillToolPanel()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(RillSpacing.sheet).rillSheetFrame(width: 700, height: 500)
        .task(id: document) {
            do {
                text = try await document.read()
            } catch {
                text = "This document is missing or unreadable. Reinstall Rill to restore it."
            }
        }
    }
}
