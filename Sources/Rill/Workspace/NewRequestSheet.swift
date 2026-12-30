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
    @ViewState private var selectedTemplate: RequestTemplate = .rest

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "New request", subtitle: "Choose a starting point", icon: "doc.badge.plus",
                guide: .request)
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
            Spacer(minLength: 0)
            RillToolFooter {
                Spacer()
                Button("Blank Request") { create(nil) }
                    .disabled(!store.canEdit)
                    #if DEBUG
                        .background {
                            if RillPreview.checkingControls { ControlProbe(name: "template.Blank") }
                        }
                    #endif
                Button("Create Request") { create(selectedTemplate) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(!store.canEdit)
                    .keyboardShortcut(.defaultAction)
                    .rillControlProbe("template.create")
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true)
    }

    private func template(
        _ template: RequestTemplate, _ title: String, _ icon: String, _ detail: String
    ) -> some View {
        let method = template.make(in: nil).method
        let selected = selectedTemplate == template
        return Button {
            selectedTemplate = template
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.body.weight(.medium))
                        .foregroundStyle(RillPalette.accent).frame(width: 18)
                    Text(title).font(.headline)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark").foregroundStyle(RillPalette.accent)
                            .accessibilityHidden(true)
                    }
                    Text(method.rawValue).font(.system(.caption, design: .monospaced).bold())
                        .foregroundStyle(methodColor(method))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(methodColor(method).opacity(0.10), in: Capsule())
                }
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(
                selected ? RillPalette.accent.opacity(0.12) : Color.primary.opacity(0.035),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? RillPalette.accent : Color.primary.opacity(0.1))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(showsGlass: false))
        .accessibilityLabel(template.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(detail)
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "template." + template.rawValue, selected: selected)
                }
            }
        #endif
    }

    private func create(_ template: RequestTemplate?) {
        dismiss()
        store.newRequest(in: collectionID, template: template)
    }
}
