import RillCore
import SwiftUI

/// Each pane owns its query, navigation and selection, even in a two-editor split.
@Observable @MainActor final class RillTextFinder {
    @ObservationIgnored weak var view: MessageTextView?
    var isPresented: Bool { focusRequest > 0 }
    var focusRequest = 0
    var query = ""
    var matchCase = false
    private var result: MessageSearch?
    private var index = 0
    private var limited = false

    var canNavigate: Bool { (result?.ranges.count ?? 0) > 0 }
    var status: String? {
        guard !query.isEmpty else { return nil }
        if limited { return "Refine search" }
        guard let result else { return "…" }
        return result.ranges.isEmpty ? "No matches" : "\(index + 1) of \(result.ranges.count)"
    }

    func open() {
        focusRequest &+= 1
    }

    func close() {
        focusRequest = 0
        result = nil
        query = ""
        if let view { view.window?.makeFirstResponder(view) }
    }

    struct Input: Equatable {
        let text: String
        let query: String
        let matchCase: Bool

        static func == (a: Self, b: Self) -> Bool {
            a.matchCase == b.matchCase && a.query.utf8.elementsEqual(b.query.utf8)
                && a.text.utf8.elementsEqual(b.text.utf8)
        }
    }

    func search(_ input: Input) async {
        if let result, result.ranges.indices.contains(index), let view,
            view.selectedRange() == result.ranges[index]
        {
            view.setSelectedRange(NSRange(location: result.ranges[index].location, length: 0))
        }
        result = nil
        limited = false
        guard !input.query.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(120))
            let worker = Task.detached(priority: .userInitiated) {
                try MessageSearch(
                    input.text, query: input.query, regex: false, matchCase: input.matchCase)
            }
            let matches = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let view,
                view.string.utf8.elementsEqual(matches.text.utf8)
            else { return }
            result = matches
            index = 0
            // Editing a draft while Find is open must never move the insertion point.
            if view.window?.firstResponder !== view { reveal() }
        } catch {
            if !Task.isCancelled { limited = true }
        }
    }

    func advance(_ step: Int) {
        guard let count = result?.ranges.count, count > 0 else { return }
        index = (index + step + count) % count
        reveal()
    }

    private func reveal() {
        guard let view, let result, result.ranges.indices.contains(index),
            view.string.utf8.elementsEqual(result.text.utf8)
        else { return }
        let range = result.ranges[index]
        view.setSelectedRange(range)
        view.scrollRangeToVisible(range)
    }
}

struct RillTextFindBar: View {
    @Bindable var finder: RillTextFinder
    let text: String
    let label: String
    var showsDone = true

    var body: some View {
        let input = RillTextFinder.Input(
            text: finder.query.isEmpty ? "" : text, query: finder.query, matchCase: finder.matchCase
        )
        RillFindBar(
            label: label, query: $finder.query, matchCase: $finder.matchCase,
            status: finder.status, canNavigate: finder.canNavigate,
            focusRequest: finder.focusRequest, showsDone: showsDone,
            advance: { finder.advance($0) }, close: { finder.close() }
        )
        .task(id: input) { await finder.search(input) }
    }
}

struct RillFindBar: View {
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    let label: String
    @Binding var query: String
    @Binding var matchCase: Bool
    var status: String?
    let canNavigate: Bool
    let focusRequest: Int
    var showsDone = true
    let advance: (Int) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            RillSearchField(
                "Find", text: $query, focus: $focused, size: .compact,
                accessibilityName: label, status: status
            )
            .findNavigation(advance)
            .onChange(of: focusRequest, initial: true) {
                if focusRequest > 0 { focused = true }
            }
            Button {
                matchCase.toggle()
                focused = true
            } label: {
                Text("Aa").font(.callout.weight(.semibold))
                    .foregroundStyle(matchCase ? accent : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background(accent.opacity(matchCase ? 0.13 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(RillInlineButtonStyle(radius: 14))
            .accessibilityLabel("Match case").accessibilityAddTraits(matchCase ? .isSelected : [])
            .help("Match case").rillControlProbe("find.case")
            RillMatchNavigation(enabled: canNavigate, advance: advance)
            if showsDone {
                Button("Done", action: close)
                    .buttonStyle(RillButtonStyle(size: .compact))
                    .fixedSize().rillControlProbe("find.close")
            }
        }
        .onExitCommand(perform: close)
    }
}

extension RillSearchField {
    func findNavigation(_ advance: @escaping (Int) -> Void) -> some View {
        self
            .onSubmit { advance(1) }
            .onKeyPress(keys: [.return, "g", "G"], phases: .down) { press in
                if press.key == .return {
                    guard press.modifiers == .shift else { return .ignored }
                } else {
                    guard press.modifiers == .command || press.modifiers == [.command, .shift]
                    else { return .ignored }
                }
                advance(press.modifiers.contains(.shift) ? -1 : 1)
                return .handled
            }
    }
}

struct RillMatchNavigation: View {
    let enabled: Bool
    let advance: (Int) -> Void
    var body: some View {
        HStack(spacing: 0) {
            arrow(-1)
            Divider().frame(height: 13)
            arrow(1)
        }
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay(RillOutline(shape: Capsule()))
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }

    private func arrow(_ step: Int) -> some View {
        let next = step > 0
        let title = next ? "Next match" : "Previous match"
        return Button {
            advance(step)
        } label: {
            Image(systemName: next ? "chevron.down" : "chevron.up")
                .font(.caption.weight(.semibold)).frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 14))
        .accessibilityLabel(title).help(next ? "Next match (⌘G)" : "Previous match (⇧⌘G)")
        .rillControlProbe(next ? "find.next" : "find.previous")
    }
}
