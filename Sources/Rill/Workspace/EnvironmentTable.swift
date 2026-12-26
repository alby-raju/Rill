import RillCore
import SwiftUI

struct EnvironmentTable: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    var body: some View {
        let sets = store.workspace.environments
        let names = Set(sets.flatMap { $0.variables.map(\.name) }).sorted().filter {
            !$0.isEmpty && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("All variables").font(.title2)
                Spacer()
                TextField("Filter variables", text: $query).frame(width: 250)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text(
                "Blank cells without an override inherit the parent value. Remove an override with the minus button. Secret values stay in Keychain."
            )
            .font(.caption).foregroundStyle(.secondary)
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(names, id: \.self) { name in
                            HStack(spacing: 12) {
                                Text(name).lineLimit(1).frame(width: 155, alignment: .leading)
                                    .textSelection(.enabled)
                                ForEach(sets) { set in
                                    cell(name, environment: set).frame(width: 210)
                                }
                            }
                        }
                    } header: {
                        HStack(spacing: 12) {
                            Text("Variable").frame(width: 155, alignment: .leading)
                            ForEach(sets) { set in
                                Text(set.name).lineLimit(1).frame(width: 210, alignment: .leading)
                            }
                        }.font(.headline).padding(.vertical, 8).background(RillPalette.surface)
                    }
                }
            }
        }.frame(minWidth: 700, minHeight: 400).padding(18)
    }
    @ViewBuilder private func cell(_ name: String, environment: RillCore.Environment) -> some View {
        let field = environment.variables.first { $0.name == name }
        if field?.value.contains("{{secret:") == true {
            Label("Named secret", systemImage: "lock")
        } else if field?.isMasked == true {
            Label("Masked", systemImage: "eye.slash")
        } else {
            HStack(spacing: 3) {
                TextField(
                    environment.parentID == nil ? "Not set" : "Inherited if defined",
                    text: Binding(
                        get: { field?.value ?? "" },
                        set: { value in
                            guard
                                let i = store.workspace.environments.firstIndex(where: {
                                    $0.id == environment.id
                                })
                            else { return }
                            if let j = store.workspace.environments[i].variables.firstIndex(where: {
                                $0.name == name
                            }) {
                                store.workspace.environments[i].variables[j].value = value
                            } else {
                                store.workspace.environments[i].variables.append(
                                    Field(name: name, value: value))
                            }
                        })
                ).disabled(field?.enabled == false)
                Button {
                    guard
                        let i = store.workspace.environments.firstIndex(where: {
                            $0.id == environment.id
                        })
                    else { return }
                    store.workspace.environments[i].variables.removeAll { $0.id == field?.id }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.plain).disabled(field == nil).help("Remove local value")
            }
        }
    }
}
