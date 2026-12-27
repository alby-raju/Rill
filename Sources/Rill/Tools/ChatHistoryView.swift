import RillCore
import SwiftUI

struct ChatHistoryView: View {
    @ObservedObject var library: ChatLibrary
    let expanded: Bool
    @ViewState private var search = ""
    @ViewState private var selection: UUID?
    @ViewState private var removing: SavedChat?
    @ViewState private var clearing = false

    var body: some View {
        let filtered = library.chats.filter { $0.matches(search) }
        let selected = filtered.first { $0.id == selection } ?? (expanded ? filtered.first : nil)
        VStack(spacing: 0) {
            if let issue = library.issue {
                HStack {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(RillPalette.destructive)
                    Spacer()
                    Button("Retry", action: library.open).buttonStyle(
                        RillButtonStyle(size: .compact))
                }.font(.callout).padding(12)
            }
            if expanded {
                HStack(spacing: 0) {
                    index(filtered, activeID: selected?.id).frame(width: 306)
                    Divider()
                    if let selected {
                        transcript(selected)
                    } else {
                        empty("Select a chat", icon: "text.bubble")
                    }
                }
            } else if let selected {
                transcript(selected)
            } else {
                index(filtered, activeID: nil)
            }
            Divider()
            controls
        }
        .onAppear { library.open() }
        .onDisappear { library.close() }
        .sheet(item: $removing) { item in
            RillDeleteConfirmation(
                title: "Delete saved chat?",
                message:
                    "This removes this conversation from local history. Your open chat stays on screen.",
                actionTitle: "Delete chat"
            ) {
                library.delete(item.id)
                selection = nil
            }
        }
        .rillConfirmationDialog(
            "Clear chat history?",
            message:
                "Delete all saved chats in this workspace on this Mac. The current chat stays open. This cannot be undone.",
            icon: "trash", isPresented: $clearing, actionTitle: "Clear history", role: .destructive
        ) {
            library.clear()
            selection = nil
        }
    }

    private func index(_ filtered: [SavedChat], activeID: UUID?) -> some View {
        VStack(spacing: 0) {
            WorkspaceFilterField(title: "Search questions and replies", text: $search)
                .padding(.horizontal, 14).padding(.top, 14)
            if library.loading && library.chats.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filtered.isEmpty {
                if library.chats.isEmpty {
                    empty(
                        library.saving ? "No saved chats yet" : "History is paused", icon: "clock")
                } else {
                    empty("No matching chats", icon: "magnifyingglass")
                }
            } else {
                HStack {
                    Text(search.isEmpty ? "Recent" : "Search results")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Text(filtered.count.formatted()).monospacedDigit().font(.caption)
                }.foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 10)
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filtered) { chat in
                            row(chat, active: activeID == chat.id)
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 8)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ chat: SavedChat, active: Bool) -> some View {
        Button {
            selection = chat.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.body).foregroundStyle(active ? RillPalette.accent : RillPalette.info)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: chat.title).font(.body.weight(.medium)).lineLimit(2)
                    HStack(spacing: 6) {
                        if let date = chat.turns.last?.date {
                            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                        }
                        Text("·")
                        Text(chat.turns.count == 1 ? "1 reply" : "\(chat.turns.count) replies")
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if !expanded {
                    Image(systemName: "chevron.right").font(.caption.bold())
                        .foregroundStyle(.tertiary).padding(.top, 9)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(11)
            .background(
                active ? RillPalette.accent.opacity(0.10) : Color.primary.opacity(0.027),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 11))
        .contextMenu {
            Button("Delete chat…", systemImage: "trash", role: .destructive) {
                removing = chat
            }
        }
        .rillControlProbe("history.chat." + chat.id.uuidString)
    }

    private func transcript(_ chat: SavedChat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !expanded {
                    Button("All chats", systemImage: "chevron.left") { selection = nil }
                        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                }
                Spacer()
                Label("Read only", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                Button("Delete chat", systemImage: "trash") { removing = chat }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .labelStyle(.iconOnly).help("Delete this saved chat")
                    .rillControlProbe("history.chat.delete")
            }.padding(.horizontal, 14).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(chat.turns) { turn in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(verbatim: turn.question).padding(12)
                                .background(
                                    RillPalette.info.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 14)
                                )
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.leading, 32)
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles").foregroundStyle(RillPalette.accent)
                                Text(turn.provider).fontWeight(.medium)
                                Spacer()
                                Text(
                                    turn.date,
                                    format: .dateTime.month(.abbreviated).day().hour().minute()
                                )
                                .foregroundStyle(.secondary)
                            }.font(.caption)
                            Text(verbatim: turn.answer)
                                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        }
                        .textSelection(.enabled)
                    }
                }.padding(.horizontal, expanded ? 26 : 18).padding(.vertical, 12)
            }.id(chat.id)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RillPalette.canvas.opacity(0.6))
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                // Swift 6.2 can crash compiling a direct actor-isolated setter reference.
                Toggle(
                    "Save chats",
                    isOn: Binding(get: { library.saving }, set: { library.setSaving($0) })
                )
                .toggleStyle(.switch).controlSize(.small)
                .rillControlProbe("history.chat.toggle")
                Spacer()
                Button("Clear history…", systemImage: "trash") { clearing = true }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .disabled(library.chats.isEmpty && library.issue == nil)
                    .rillControlProbe("history.chat.clear")
            }
            Text(
                library.temporary
                    ? "This preview keeps chats in memory until you quit."
                    : "Encrypted on this Mac for this workspace. Up to 50 chats and 200 replies in total. Omit secrets from messages."
            )
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 18).padding(.vertical, 12)
    }

    private func empty(_ title: String, icon: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 26, weight: .light))
                .foregroundStyle(RillPalette.info)
            Text(title).font(.headline)
            if library.chats.isEmpty && library.saving && library.issue == nil {
                Text("Completed replies will appear here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
