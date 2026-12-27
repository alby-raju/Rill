import RillCore
import SwiftUI

struct NewRequestControl: View {
    @EnvironmentObject private var store: WorkbenchStore
    var collectionID: UUID?
    var emphasis: RillButtonStyle.Emphasis = .primary

    var body: some View {
        Button {
            store.chooseNewRequest(in: collectionID)
        } label: {
            Label("New request", systemImage: "plus")
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RillButtonStyle(emphasis: emphasis))
        .disabled(!store.canEdit)
        .help("Choose a template or start blank. Press ⌘N for a blank request.")
        #if DEBUG
            .background {
                if RillPreview.checkingControls { ControlProbe(name: "newRequest") }
            }
        #endif
    }
}

struct NewRequestSheet: View {
    struct Destination: Identifiable {
        let id = UUID()
        let collectionID: UUID?
    }

    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState var collectionID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            Text("New request").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if !store.workspace.collections.isEmpty {
                HStack {
                    Text("Collection")
                    RillSelect(
                        title: "Collection",
                        value: store.workspace.collections.first(where: {
                            $0.id == collectionID
                        })?.name ?? "Unfiled",
                        selection: $collectionID,
                        options: [(nil, "Unfiled")]
                            + store.workspace.collections.map { (Optional($0.id), $0.name) }
                    )
                }
            }
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                Text("Start from a template").font(.headline)
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow {
                        template(.rest, "REST", "globe", "Fetch a resource from {{baseUrl}}.")
                        template(.json, "JSON", "curlybraces", "Send a sample JSON body.")
                    }
                    GridRow {
                        template(.bearer, "Bearer token", "key", "Authenticate with {{token}}.")
                        template(
                            .graphql, "GraphQL", "point.3.connected.trianglepath.dotted",
                            "Send a sample query and variables.")
                    }
                }
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Blank request", systemImage: "plus") { create(nil) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .keyboardShortcut(.defaultAction)
                    #if DEBUG
                        .background {
                            if RillPreview.checkingControls { ControlProbe(name: "template.Blank") }
                        }
                    #endif
            }
        }
        .padding(RillSpacing.sheet)
        .frame(width: 540)
        .rillControls().background(RillGlassBackdrop())
    }

    private func template(
        _ template: RequestTemplate, _ title: String, _ icon: String, _ detail: String
    ) -> some View {
        let method = template.make(in: nil).method
        return Button {
            create(template)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.body.weight(.medium))
                        .foregroundStyle(RillPalette.accent).frame(width: 18)
                    Text(title).font(.headline)
                    Spacer()
                    Text(method.rawValue).font(.system(.caption, design: .monospaced).bold())
                        .foregroundStyle(methodColor(method))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(methodColor(method).opacity(0.10), in: Capsule())
                }
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6).frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        }
        .buttonStyle(RillButtonStyle(size: .row))
        .accessibilityLabel(template.rawValue)
        .accessibilityHint(detail)
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "template." + template.rawValue)
                }
            }
        #endif
    }

    private func create(_ template: RequestTemplate?) {
        dismiss()
        store.newRequest(in: collectionID, template: template)
    }
}
