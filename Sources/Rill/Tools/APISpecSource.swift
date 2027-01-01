import RillCore
import SwiftUI

struct APIDownloadAccess {
    var signIn = APIDocumentSignIn()
    var trust = APIImportAccess.Trust()
    var savedID: UUID?
}

struct APISpecSource: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var address = ""
    @ViewState private var mode = APISpecLocation.Mode.automatic
    @ViewState private var access = APIDownloadAccess()
    @ViewState private var pasted = ""
    @ViewState private var pasting = false
    @FocusState private var editingSpec: Bool
    @FocusState private var editingAddress: Bool
    @ViewState private var showLocations = false
    @ViewState private var targeted = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showAccess: Bool
    @Binding var denied: String?
    let choose: () -> Void
    let drop: (URL) -> Void
    let parse: (String) -> Void
    let fetch: (APISpecLocation, APIDownloadAccess) -> Void

    var body: some View {
        let plan = try? APISpecLocation(address, mode: mode)
        let spacing: CGFloat = 12
        VStack(alignment: .leading, spacing: spacing) {
            if pasting {
                HStack {
                    heading("Paste your spec")
                    Spacer()
                    pasteButton
                }
                Text("Copy the full OpenAPI or Swagger document here in JSON or YAML.")
                    .foregroundStyle(.secondary)
                TextEditor(text: $pasted).font(.callout.monospaced()).frame(height: 200)
                    .accessibilityLabel("OpenAPI or Swagger text")
                    .focused($editingSpec).onAppear { editingSpec = true }
                    .padding(8).background(
                        RillPalette.canvas, in: RoundedRectangle(cornerRadius: 12))
                Button("Read spec", systemImage: "arrow.right") { parse(pasted) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                // Animate only the space above the field. A form-wide transaction
                // moves the AppKit field and SwiftUI focus ring at different speeds.
                FileSectionLayout(fraction: address.isEmpty ? 1 : 0) {
                    VStack(alignment: .leading, spacing: spacing) {
                        HStack {
                            heading("Start with a file")
                            Spacer()
                            pasteButton
                        }
                        fileTarget
                        HStack {
                            RillPalette.line.frame(height: 1)
                            Text("or").foregroundStyle(.secondary)
                            RillPalette.line.frame(height: 1)
                        }
                    }.padding(.bottom, spacing)
                }
                .clipped()
                .opacity(address.isEmpty ? 1 : 0)
                .allowsHitTesting(address.isEmpty)
                .disabled(!address.isEmpty)
                .accessibilityHidden(!address.isEmpty)
                .animation(
                    RillMotion.enabled(reduceMotion) ? .easeInOut(duration: 0.48) : nil,
                    value: address.isEmpty
                )
                .padding(.bottom, -spacing)
                HStack {
                    heading("Use an application or spec URL")
                    Spacer(minLength: 0)
                    HStack {
                        Button("Choose file", systemImage: "folder", action: choose)
                            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                        if !address.isEmpty { pasteButton }
                    }
                    .opacity(address.isEmpty ? 0 : 1)
                    .disabled(address.isEmpty)
                    .accessibilityHidden(address.isEmpty)
                }
                HStack(spacing: 10) {
                    Image(systemName: "link").font(.title3).foregroundStyle(RillPalette.accent)
                        .accessibilityHidden(true)
                    TextField(
                        "localhost:8080 or https://api.example.com/openapi.json", text: $address
                    )
                    .textFieldStyle(.plain)
                    .focused($editingAddress)
                    .accessibilityLabel("Application or spec address")
                    .help(
                        "Enter an application address to search, or a direct link to load one document."
                    )
                    .onSubmit { if let plan { fetch(plan, access) } }
                    Button {
                        if let plan { fetch(plan, access) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(plan?.searches == true ? "Find spec" : "Load spec")
                            Image(systemName: "arrow.right")
                        }
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(plan == nil)
                    .help(
                        plan?.searches == true
                            ? "Check the listed documentation paths in order"
                            : "Load this document without sending an API request")
                }
                .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
                .modifier(RillFieldSurface(focused: editingAddress, radius: 22))
                .transaction { $0.disablesAnimations = true }
                .overlay {
                    if plan != nil && !editingAddress {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(RillPalette.accent.opacity(0.65), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
                if address.isEmpty {
                    Text(
                        "Paste an app address, an OpenShift route or a local address with its port."
                    )
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack {
                        RillSelect(
                            title: "Address type", value: mode.rawValue, selection: $mode,
                            options: APISpecLocation.Mode.allCases.map { ($0, $0.rawValue) }
                        ).frame(width: 172).help(
                            "Automatic recognizes links to documents. Choose Application URL to search under a path."
                        )
                        Text(hint(plan)).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let plan {
                    if plan.searches || plan.secure {
                        options(plan)
                    }
                    if !plan.secure {
                        Label(
                            "HTTP is unencrypted. Use test data only. Use HTTPS to sign in.",
                            systemImage: "lock.open"
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Label(
                "Files and text stay on this Mac. Rill only fetches documentation and skips redirects and external references. Check for secrets before saving.",
                systemImage: "lock.shield"
            ).font(.callout).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true
            )
        }
        .animation(RillMotion.transition(reduceMotion), value: showLocations)
        .animation(RillMotion.transition(reduceMotion), value: showAccess)
        #if DEBUG
            .onAppear {
                guard RillPreview.isRendering else { return }
                if CommandLine.arguments.contains("api-locations")
                    || CommandLine.arguments.contains("api-private")
                {
                    address = "https://orders.example.test/v2/"
                    mode = .application
                    showAccess = CommandLine.arguments.contains("api-private")
                    showLocations = !showAccess
                } else if CommandLine.arguments.contains("api-signin") {
                    address = "https://orders.example.test/v2/swagger.json"
                    showAccess = true
                } else if CommandLine.arguments.contains("api-address") {
                    address = "localhost:8080"
                    editingAddress = true
                }
            }
        #endif
        .onChange(of: showAccess) { _, open in
            if open { showLocations = false }
        }
        .onChange(of: denied) { _, link in
            guard let link else { return }
            address = link
            mode = .document
            showAccess = true
            denied = nil
        }
        .onChange(of: plan?.urls) { old, new in
            if plan?.searches != true { showLocations = false }
            if plan?.secure != true { showAccess = false }
            // A 401 during discovery switches to the exact URL. Keep the CA for that server.
            let ca = access.trust.certificate
            access = APIDownloadAccess()
            if let before = old?.first, let after = new?.first,
                let previous = try? APISpecLocation(before, mode: .document),
                let next = try? APISpecLocation(after, mode: .document),
                next.origin == previous.origin
            {
                access.trust.certificate = ca
            }
        }
    }

    private func options(_ plan: APISpecLocation) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            if plan.searches {
                section(
                    "Spec locations", guide: .specLocations, icon: "list.number",
                    detail: "\(plan.urls.count) paths in order", open: showLocations
                ) {
                    showAccess = false
                    showLocations.toggle()
                }.rillControlProbe("api.locations")
                if showLocations {
                    locations(plan).padding(.horizontal, 16).padding(.bottom, 16)
                }
            }
            if plan.secure {
                if plan.searches { Divider().padding(.horizontal, 16) }
                section(
                    "Private API access", guide: .privateSpec, icon: "lock.shield",
                    detail: "Sign-in and certificates",
                    open: showAccess
                ) {
                    showAccess.toggle()
                }.rillControlProbe("api.access")
                if showAccess {
                    accessOptions(plan).padding(.horizontal, 16).padding(.bottom, 16)
                }
            }
        }
        .background(.primary.opacity(0.035), in: shape)
        .overlay { shape.strokeBorder(RillPalette.line).allowsHitTesting(false) }
    }

    private func section(
        _ title: String, guide: RillGuide, icon: String, detail: String, open: Bool,
        toggle: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    RillToolIcon(icon: icon, side: 30, tint: RillPalette.accent)
                    Text(title).font(.headline)
                    Spacer()
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(open ? "Expanded" : "Collapsed")
                .rillExplain(title)
            RillGuideButton(guide)
        }.padding(.horizontal, 16)
    }

    private func locations(_ plan: APISpecLocation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: plan.origin).font(.callout.monospaced()).textSelection(.enabled)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach(Array(plan.urls.enumerated()), id: \.element) { index, url in
                    let path = String(url.dropFirst(plan.origin.count))
                    Button {
                        mode = .document
                        address = url
                    } label: {
                        HStack(spacing: 8) {
                            Text("\(index + 1)").font(.caption.bold()).foregroundStyle(
                                RillPalette.accent
                            )
                            .frame(width: 16)
                            Text(verbatim: path).font(.callout.monospaced()).lineLimit(1)
                                .truncationMode(.middle)
                        }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                .primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(RillInlineButtonStyle(radius: 8))
                        .help(url).accessibilityHint("Use this address without downloading")
                        .rillControlProbe("api.location.\(index)")
                }
            }
            Text("Rill stops at the first spec it finds. Select a path to check only that address.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func accessOptions(_ plan: APISpecLocation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to download").font(.headline).rillExplain("Sign in to download")
            if plan.searches {
                Text("Sign-in and client certificates require an exact HTTPS spec URL.")
                    .foregroundStyle(.secondary)
                Button("Choose a spec path", systemImage: "list.number") {
                    showAccess = false
                    showLocations = true
                }.buttonStyle(.plain).foregroundStyle(RillPalette.accent)
            } else {
                signIn
                Text(
                    "Sign-in applies to this download only. You can reuse it on the same server during import."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            Divider().padding(.vertical, 2)
            Text("Server certificate").font(.headline).rillExplain("Server certificate")
            APITrustPicker(choice: $access.trust, allowIdentity: !plan.searches)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text).rillExplain(text.contains("URL") ? "Application or spec URL" : "OpenAPI").font(
            .system(size: 20, weight: .bold, design: .rounded)
        )
        .accessibilityAddTraits(.isHeader)
    }

    private var pasteButton: some View {
        Button(
            pasting ? "Back to file or URL" : "Paste text",
            systemImage: pasting ? "chevron.left" : "doc.on.clipboard"
        ) {
            withAnimation(RillMotion.transition(reduceMotion)) { pasting.toggle() }
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
        .foregroundStyle(RillPalette.accent)
        .help(
            pasting
                ? "Return to your file and URL options"
                : "Paste a complete JSON or YAML document"
        )
        .rillControlProbe("api.paste")
    }

    private var fileTarget: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button(action: choose) {
            HStack(spacing: 14) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 25, weight: .medium)).foregroundStyle(
                        RillPalette.accent)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Drop a JSON or YAML file here").font(.headline).foregroundStyle(.primary)
                    Text("OpenAPI 3.x or Swagger 2.0").foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Label("Choose file", systemImage: "folder")
                    .font(.callout.bold()).padding(.horizontal, 18).frame(height: 34)
                    .foregroundStyle(RillPalette.request).background(
                        RillPalette.accent, in: Capsule())
            }
            .padding(.horizontal, 20).padding(.vertical, 24)
            .background(RillPalette.accent.opacity(targeted ? 0.15 : 0.045), in: shape)
            .overlay {
                shape.strokeBorder(
                    RillPalette.accent.opacity(targeted ? 1 : 0.5),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            .contentShape(shape)
        }
        .buttonStyle(RillInlineButtonStyle(radius: 18, showsGlass: false))
        .scaleEffect(targeted && RillMotion.enabled(reduceMotion) ? 0.97 : 1)
        .animation(RillMotion.selection(reduceMotion), value: targeted)
        .help("Drop a file here or click to choose an OpenAPI or Swagger document.")
        .accessibilityLabel("Choose a JSON or YAML file")
        .accessibilityHint("Open an OpenAPI 3 or Swagger 2 spec on this Mac")
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            drop(url)
            return true
        } isTargeted: {
            targeted = $0
        }
    }

    private var signIn: some View {
        let profiles = (store.workspace.authProfiles ?? []).filter { $0.kind != .none }
        return VStack(alignment: .leading, spacing: 8) {
            if !profiles.isEmpty {
                RillSelect(
                    title: "Saved sign-in",
                    value: profiles.first(where: { $0.id == access.savedID })?.name
                        ?? "Download access",
                    selection: $access.savedID,
                    options: [(nil, "Download access")]
                        + profiles.map { (Optional($0.id), $0.name) })
            }
            if access.savedID == nil {
                RillSelect(
                    title: "Sign in to download",
                    value: access.signIn.kind == .basic
                        ? "Username and password" : access.signIn.kind.rawValue,
                    selection: $access.signIn.kind,
                    options: AuthKind.allCases.map {
                        ($0, $0 == .basic ? "Username and password" : $0.rawValue)
                    }
                )
                .onChange(of: access.signIn.kind) { access.signIn.input = .init() }
                if access.signIn.kind == .apiKey {
                    HStack {
                        TextField("Key name", text: $access.signIn.key)
                        RillSelect(
                            title: "Location", value: access.signIn.location.rawValue,
                            selection: $access.signIn.location,
                            options: APIKeyLocation.allCases.map { ($0, $0.rawValue) })
                    }
                }
                if access.signIn.kind != .none {
                    APISignInFields(
                        method: access.signIn.method, input: $access.signIn.input, allowSaved: false
                    )
                }
            }
        }
    }

    private func hint(_ plan: APISpecLocation?) -> String {
        guard let plan else { return APISpecLocation.Problem.address.localizedDescription }
        if plan.searches { return "Look for API documentation on this server." }
        if mode == .automatic {
            return "Load this document only. For an app under a path, choose Application URL."
        }
        return "Load only the document at this address."
    }
}

/// Reserve the measured height at each frame and slide the file controls
/// through the top edge without resizing their contents or losing text focus.
private struct FileSectionLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.init(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * fraction)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
            proposal: .init(width: bounds.width, height: nil))
    }
}
