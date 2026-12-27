import RillCore
import SwiftUI

struct ResponseChecksEditor: View {
    @Binding var request: RequestDraft
    @ViewState private var expanded = false

    private let guidance =
        "Leave a check blank to skip it. Use Workflow for JSON and header rules."

    var body: some View {
        GeometryReader { viewport in
            let wide = viewport.size.width >= 640
            let layout =
                wide
                ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    if !wide || viewport.size.height >= 140 {
                        HStack(spacing: RillSpacing.controls) {
                            Image(systemName: "checkmark.seal")
                                .foregroundStyle(RillPalette.info).accessibilityHidden(true)
                            Text("Response checks").font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            if wide { hint }
                        }
                    }
                    layout {
                        numbers.frame(width: wide ? 268 : nil)
                        HStack(alignment: .bottom, spacing: RillSpacing.controls) {
                            VStack(alignment: .leading, spacing: 6) {
                                fieldTitle("Response body contains")
                                matchField.rillControlProbe("checks.match")
                            }
                            expandButton("Expand…")
                        }
                    }
                    if !wide { hint }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).rillToolPanel()

                // A very short pane still offers the full editor without moving the divider.
                expandButton("Edit response checks…")
            }
            .padding(.horizontal, RillSpacing.section).padding(.vertical, 10)
        }
        .rillControls(size: .compact)
        .sheet(isPresented: $expanded) { editor }
    }

    private var hint: some View {
        Text(guidance).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fieldTitle(_ title: String) -> some View {
        Text(title).font(.callout.weight(.medium))
    }

    @ViewBuilder private var matchField: some View {
        // A single-line field would conceal everything after the first line break.
        if let newline = request.bodyContains.firstIndex(where: \.isNewline) {
            Button {
                expanded = true
            } label: {
                HStack {
                    Text(String(request.bodyContains[..<newline].prefix(200)))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Label("Multiline", systemImage: "text.alignleft")
                        .font(.caption).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, RillControlSize.compact.inset)
                .frame(minHeight: RillControlSize.compact.height)
                .modifier(RillFieldSurface(focused: false))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit multiline response body match")
        } else {
            TextField("Text to match", text: $request.bodyContains)
                .accessibilityLabel("Response body contains")
        }
    }

    private var numbers: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                fieldTitle("Expected status")
                TextField("e.g. 200", text: $request.expectedStatus)
                    .accessibilityLabel("Expected status")
                    .rillControlProbe("checks.status")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    fieldTitle("Timeout")
                    Text("1–300 s").font(.caption)
                        .foregroundStyle(
                            (1...300).contains(request.timeout) ? Color.secondary : .red)
                }
                TextField("Seconds", value: $request.timeout, format: .number)
                    .accessibilityLabel("Timeout in seconds")
                    .accessibilityHint("Enter a value from 1 to 300.")
                    .rillControlProbe("checks.timeout")
            }
        }
    }

    private func expandButton(_ title: String) -> some View {
        Button(title, systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
            .fixedSize().accessibilityLabel("Expand response checks")
            .help("Edit response checks with a larger body match field")
            .rillControlProbe("checks.expand")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Response checks", subtitle: guidance, icon: "checkmark.seal")
                Spacer()
                Button("Done") { expanded = false }
                    .keyboardShortcut(.cancelAction)
                    .rillControlProbe("checks.close")
            }
            numbers
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                fieldTitle("Response body contains")
                TextEditor(text: $request.bodyContains)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden).padding(10).rillToolPanel()
                    .accessibilityLabel("Response body contains")
            }
        }
        .padding(RillSpacing.sheet)
        .rillSheetFrame(width: 760, height: 480)
        .rillToolControls()
    }
}
