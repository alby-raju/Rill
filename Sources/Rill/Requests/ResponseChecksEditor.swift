import RillCore
import SwiftUI

struct ResponseChecksEditor: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    let showWorkflow: () -> Void
    @ViewState private var expanded = false

    var body: some View {
        GeometryReader { viewport in
            // Keep one set of bound fields as the divider moves.
            let wide = viewport.size.width >= 640
            let regular = viewport.size.height >= (wide ? 160 : 220)
            let spacing: CGFloat = regular ? 12 : 8
            let short = wide && viewport.size.height < 132
            let size: RillControlSize = regular ? .standard : .compact
            let layout =
                wide
                ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: spacing) {
                    if !short {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal")
                                .foregroundStyle(RillPalette.info).frame(width: 22)
                                .accessibilityHidden(true)
                            Text("Response checks").font(.headline).accessibilityAddTraits(
                                .isHeader)
                            Spacer(minLength: 0)
                            expandButton("Expand…")
                                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                        }
                    }
                    layout {
                        numbers(size: size)
                            .frame(width: wide ? max(268, viewport.size.width * 0.4) : nil)
                        VStack(alignment: .leading, spacing: 6) {
                            RequestFieldTitle(title: "Body contains", icon: "text.magnifyingglass")
                            matchField(size: size).rillControlProbe("checks.match")
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            if short {
                                expandButton("Expand…")
                            } else {
                                hint.fixedSize()
                            }
                            Spacer()
                            workflowLink
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            hint
                            workflowLink
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Very short panes still offer the full editor without moving the divider.
                HStack {
                    expandButton("Edit response checks…")
                    if wide {
                        Spacer()
                        workflowLink
                    }
                }
            }
            .padding(.horizontal, RillSpacing.section).padding(.vertical, spacing)
            .rillControls(size: size)
        }
        .sheet(isPresented: $expanded) { editor }
    }

    private var hint: some View {
        Text(hintText).font(.callout).foregroundStyle(.secondary)
    }

    private var hintText: String {
        if store.welcomeDemoNeedsRestart { return "Restart the sample to run it again." }
        if store.isWelcomeDemo && store.response == nil && !store.running {
            return "Choose Send to test your change."
        }
        return "Leave a check blank to skip it."
    }

    private var workflowLink: some View {
        Button(action: showWorkflow) {
            HStack(spacing: 6) {
                Text("JSON and header rules")
                Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
            }
            .font(.callout.weight(.semibold)).foregroundStyle(.tint)
            .padding(.horizontal, 6).frame(minHeight: RillControlSize.compact.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle())
        .accessibilityHint("Open the Workflow tab")
        .fixedSize()
    }

    @ViewBuilder private func matchField(size: RillControlSize) -> some View {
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
                .padding(.horizontal, size.inset)
                .frame(minHeight: size.height)
                .modifier(RillFieldSurface(focused: false))
                .contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle())
            .accessibilityLabel("Edit multiline response body match")
        } else {
            RequestInput(size: size, trailing: 3) {
                TextField("Text to match", text: $request.bodyContains)
                    .accessibilityLabel("Response body contains")
            } accessory: {
                Button {
                    expanded = true
                } label: {
                    Image(systemName: "text.alignleft").foregroundStyle(.secondary)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .accessibilityLabel("Edit multiline response body match")
                .help("Edit a multiline body match")
            }
        }
    }

    private func numbers(size: RillControlSize) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                RequestFieldTitle(title: "Expected status", icon: "waveform.path.ecg")
                RequestInput(size: size) {
                    TextField("e.g. 200", text: $request.expectedStatus)
                        .accessibilityLabel("Expected status")
                } accessory: {
                    if !request.expectedStatus.isEmpty, let response = store.response,
                        response.requestID == request.id
                    {
                        let matches = Int(request.expectedStatus) == response.status
                        let result = matches ? "Matches" : "Does not match"
                        Image(systemName: matches ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(matches ? RillPalette.accent : RillPalette.destructive)
                            .accessibilityLabel("\(result) last response, HTTP \(response.status)")
                            .help("\(result) last response, HTTP \(response.status)")
                    }
                }.rillControlProbe("checks.status")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    RequestFieldTitle(title: "Timeout", icon: "timer")
                    if !(1...300).contains(request.timeout) {
                        Text("1–300 s").font(.caption).foregroundStyle(RillPalette.destructive)
                    }
                }
                RequestInput(size: size) {
                    TextField("Seconds", value: $request.timeout, format: .number)
                        .accessibilityLabel("Timeout in seconds")
                        .accessibilityHint("Enter a value from 1 to 300.")
                        .help("Enter a timeout from 1 to 300 seconds.")
                } accessory: {
                    Text("s").font(.callout).foregroundStyle(.secondary).accessibilityHidden(true)
                }.rillControlProbe("checks.timeout")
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
                    title: "Response checks",
                    subtitle:
                        "Leave a check blank to skip it. Use Workflow for JSON and header rules.",
                    icon: "checkmark.seal")
                Spacer()
                Button("Done") { expanded = false }
                    .keyboardShortcut(.cancelAction)
                    .rillControlProbe("checks.close")
            }
            HStack(alignment: .bottom) {
                numbers(size: .standard)
                VerifyResponseButton(request: $request)
            }
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                HStack {
                    RequestFieldTitle(title: "Response body contains", icon: "text.magnifyingglass")
                    Spacer()
                    PayloadZoom()
                }
                TextEditor(text: $request.bodyContains)
                    .font(.system(size: payloadSize, design: .monospaced))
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
