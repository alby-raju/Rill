import AppKit
import RillCore
import RillProviders
import SwiftUI

struct RequestEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    // Retain the native split and its divider across request switches. Keep
    // per-request editing state isolated, including on a rapid A → B → A.
    @ViewState private var selectedSection: (id: UUID, name: String)?
    private var section: String {
        get {
            if let selectedSection, selectedSection.id == request.id { return selectedSection.name }
            return initialSection
        }
        nonmutating set { selectedSection = (request.id, newValue) }
    }
    private var initialSection: String {
        if let focus = store.importedRequestFocus, focus.id == request.id { return focus.section }
        if store.reviewTestID == request.id || store.isWelcomeDemo { return "Checks" }
        return RillPreview.section
    }
    @AppStorage("requestLayout") private var requestLayout = "automatic"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RequestAddressBar(request: $request).id(request.id)
            Divider()
            GeometryReader { geometry in
                let horizontal =
                    requestLayout == "horizontal"
                    || (requestLayout == "automatic" && geometry.size.width >= 1050)
                // The header can first be measured with no height left for the editor.
                // Wait for a real viewport before AppKit seeds the divider position.
                if geometry.size.width > 0 && geometry.size.height > 0 {
                    let disabled = store.loading || store.importing || store.closing
                    RequestSplitView(
                        vertical: horizontal, size: geometry.size,
                        composer: .init(request: request, section: section, disabled: disabled),
                        result: .init(
                            id: request.id, exchange: store.response, running: store.running,
                            disabled: disabled),
                        leading: {
                            paneStyle(
                                boundedPane { composition }.background(RillPalette.request)
                            ).environment(\.rillRequestAccent, methodColor(request.method))
                        },
                        trailing: {
                            paneStyle(
                                boundedPane {
                                    // Reset response navigation for each exchange without rebuilding the split view.
                                    ResponseView(
                                        exchange: store.response, running: store.running,
                                        workbench: true
                                    )
                                    .id(store.response?.id)
                                    .overlay(alignment: .top) {
                                        ResponseArrival(
                                            id: store.running ? nil : store.response?.id
                                        )
                                        .frame(height: 34)
                                    }
                                }.background(RillPalette.response))
                        }
                    ).id(horizontal)
                }
            }
        }
        .onChange(of: request.id, initial: true) { _, id in
            if selectedSection?.id != id {
                // The ordinary Parameters tab needs no state write or second
                // layout pass. Capture transient navigation before consuming it.
                let destination = initialSection
                if destination != RillPreview.section || store.importedRequestFocus?.id == id {
                    section = destination
                } else if selectedSection != nil {
                    selectedSection = nil
                }
            }
            if store.importedRequestFocus?.id == id { store.importedRequestFocus = nil }
            if store.reviewTestID == id { store.reviewTestID = nil }
        }
        #if DEBUG
            .onReceive(RillPreview.requestSections) { section = $0 }
        #endif
    }
    private func paneStyle<Content: View>(_ content: Content) -> some View {
        content.environmentObject(store)
            .disabled(store.loading || store.importing || store.closing)
            .defaultAppStorage(RillPreview.preferences)
            .rillControls()
            #if DEBUG
                .background(AppearanceProbe(.pane))
            #endif
    }

    /// Keep the native split item's sizing identity independent of selected tab content.
    /// macOS 15 can otherwise redistribute space even when nested content is clipped.
    private func boundedPane<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let pane = content()
        return GeometryReader { viewport in
            pane.frame(
                width: max(0, viewport.size.width), height: max(0, viewport.size.height),
                alignment: .topLeading
            ).clipped()
        }
    }
    private var composition: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                RillTabs(
                    titles: [
                        "Parameters", "Headers", "Body", "GraphQL", "Auth", "Checks", "Workflow",
                    ],
                    selection: Binding(get: { section }, set: { section = $0 }),
                    badges: [
                        "Parameters": request.parameters.filter(\.enabled).count
                            + (request.pathParameters?.filter(\.enabled).count ?? 0),
                        "Headers": request.headers.filter(\.enabled).count,
                        "Checks": (request.expectedStatus.isEmpty ? 0 : 1)
                            + (request.bodyContains.isEmpty ? 0 : 1),
                    ]
                )
                RillGuideButton(.requestSection(section)).rillControlProbe("request.composer")
            }.padding(.horizontal, RillSpacing.section).padding(.vertical, 2)
            Divider()
            GeometryReader { _ in
                Group {
                    switch section {
                    case "Parameters": RequestParametersView(request: $request)
                    case "Headers":
                        FieldEditor(fields: $request.headers, noun: "header", requestHeaders: true)
                    case "Body": BodyComposer(request: $request)
                    case "Auth":
                        AuthenticationComposer(request: $request)
                    case "GraphQL": GraphQLComposer(request: $request)
                    case "Workflow": WorkflowEditor(request: $request)
                    default: ResponseChecksEditor(request: $request) { section = "Workflow" }
                    }

                }.id(request.id).frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.clipped()

        }
    }
}

/// URL editing and native first-responder changes must not relayout the split panes.
private struct RequestAddressBar: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @FocusState private var urlFocused: Bool
    @ViewState private var addressTarget = RequestAddressField.FocusTarget()
    @ViewState private var prompt = ""
    @ViewState private var beforeTyping: RequestDraft?
    @ViewState private var assistantTarget: RequestDraft?
    private var prompting: Bool { store.composingDescription == request.id }
    private func endPrompt() {
        prompt = ""
        store.composingDescription = nil
        beforeTyping = nil
    }
    private func submitAddress() {
        if prompting {
            if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                assistantTarget = request
            }
        } else {
            store.send()
        }
    }
    private var address: Binding<String> {
        Binding(
            get: { prompting ? prompt : request.url },
            set: { value in
                if prompting {
                    prompt = value
                    return
                }
                let command = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if command.range(
                    of: #"^(?:/usr/bin/)?(?:curl|http|https)\s"#, options: .regularExpression)
                    != nil
                {
                    store.commandImportText = command
                    store.showCommandImport = true
                } else if let description = RequestSuggestion.inlinePrompt(value) {
                    if let previous = beforeTyping, previous.id == request.id {
                        var original = request
                        original.url = previous.url
                        original.pathParameters = previous.pathParameters
                        request = original
                    }
                    prompt = description
                    store.composingDescription = request.id
                } else {
                    var edited = request
                    edited.url = value
                    RequestPathParameters.synchronize(&edited)
                    request = edited
                }
            })
    }
    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            HStack(spacing: RillSpacing.controls) {
                HTTPMethodPicker(method: $request.method).frame(width: RillControlWidth.method)
                Divider().frame(height: 18)
                if !prompting && !request.url.isEmpty && !request.url.contains("://")
                    && !request.url.hasPrefix("{{")
                {
                    RillSelect(
                        title: "Default URL scheme", value: store.defaultRequestScheme + "://",
                        selection: $store.defaultRequestScheme, size: .compact,
                        options: [("https", "HTTPS"), ("http", "HTTP")]
                    ).fixedSize()
                        .help(
                            "Choose the default scheme for bare hosts and localhost shortcuts")
                }
                RequestAddressField(
                    text: address, prompting: prompting, focused: urlFocused, target: addressTarget,
                    submit: submitAddress
                )
                .focused($urlFocused)
                .onChange(of: urlFocused) { _, focused in
                    if focused && !prompting { beforeTyping = request }
                }
                .sheet(item: $assistantTarget) { original in
                    RequestSuggestionView(
                        prompt: prompt, replacing: original, onApplied: { endPrompt() }
                    )
                    .environmentObject(store)
                }
                .frame(maxWidth: .infinity)
                Button {
                    if !prompting && !urlFocused { beforeTyping = request }
                    addressTarget.focus()
                    urlFocused = true
                } label: {
                    Image(systemName: "link")
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .keyboardShortcut("l")
                .help("Focus URL (⌘L)").accessibilityLabel("Focus request URL")
                .contextMenu {
                    Picker("Default URL scheme", selection: $store.defaultRequestScheme) {
                        Text("HTTPS").tag("https")
                        Text("HTTP").tag("http")
                    }
                }
                Button("cURL") {
                    store.commandImportText = ""
                    store.showCommandImport = true
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .help("Enter a cURL or HTTPie command and review it as a new request")
                .accessibilityLabel("Enter a cURL or HTTPie command")
                Button {
                    if prompting {
                        endPrompt()
                    } else {
                        store.composingDescription = request.id
                    }
                    urlFocused = true
                } label: {
                    if prompting {
                        Image(systemName: "xmark.circle.fill")
                    } else {
                        Image(systemName: "wand.and.stars").foregroundStyle(RillPalette.info)
                    }
                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .accessibilityLabel(
                        prompting ? "Cancel description" : "Describe this request"
                    )
                    .help(
                        prompting
                            ? "Return to URL"
                            : "Describe a request in this field, then review it before applying"
                    )
                if !prompting { VariableNavigator(address: $request.url) }
            }
            .padding(5)
            .modifier(RillFieldSurface(focused: urlFocused, radius: 22))
            .overlay {
                RequestActivity(
                    running: store.running, responseID: store.response?.id, focused: urlFocused,
                    visible: !store.agentChatVisible)
            }
            if prompting {
                Button("Review") { submitAddress() }
                    .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))
                    .keyboardShortcut(
                        store.agentChatVisible
                            ? nil : KeyboardShortcut(.return, modifiers: .command)
                    )
                    .disabled(
                        prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || !store.canEdit)
            } else if store.welcomeDemoNeedsRestart && !store.running {
                Button("Restart sample", systemImage: "arrow.clockwise") {
                    store.runWelcomeDemo()
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))
                .keyboardShortcut(
                    store.agentChatVisible
                        ? nil : KeyboardShortcut(.return, modifiers: .command)
                )
                .disabled(!store.canRunWelcomeDemo)
                .help("Restart the sample API on this Mac and send this request.")
            } else if store.running {
                Button {
                    store.cancel()
                } label: {
                    Label("Cancel", systemImage: "stop.fill")
                }.buttonStyle(RillButtonStyle(size: .send))
                    .rillControlProbe("request.cancel")
            } else {
                Button {
                    store.send()
                } label: {
                    Label("Send", systemImage: "arrow.up.right")
                }
                .buttonStyle(
                    RillButtonStyle(
                        emphasis: .primary, size: .send,
                        primaryFill: methodColor(request.method))
                )
                .rillControlProbe("request.send")
                .keyboardShortcut(
                    store.agentChatVisible
                        ? nil : KeyboardShortcut(.return, modifiers: .command)
                ).disabled(
                    request.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !store.canEdit
                ).help(
                    request.url.isEmpty
                        ? "Enter a URL to send this request" : "Send request (⌘↵)")
            }
        }.padding(.horizontal, RillSpacing.section).padding(.vertical, 12)
            .background(RillPalette.request)
    }
}
