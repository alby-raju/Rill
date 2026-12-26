#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        /// Render tool roots against the disposable store. No send, import, account
        /// connection or secret hydration is necessary to inspect these surfaces.
        static func toolSurface(_ state: String, store: WorkbenchStore) -> NSView? {
            func host<V: View>(_ view: V) -> NSView {
                NSHostingView(
                    rootView: view.environmentObject(store)
                        .defaultAppStorage(preferences).preferredColorScheme(scheme))
            }
            guard let request = store.selected else { return nil }
            let group = RequestCollection(name: "Customer API")
            switch state {
            case "new-request", "edit-collection", "workspace-library", "collection-overview":
                store.workspace.collections = [group, RequestCollection(name: "Orders")]
                store.workspace.requests[0].collectionID = group.id
                if state == "new-request" { return host(NewRequestSheet(collectionID: group.id)) }
                if state == "edit-collection" {
                    return host(
                        CollectionEditor(edit: CollectionEdit(creating: false, collection: group)))
                }
                if state == "workspace-library" {
                    store.openSpaceTab()
                } else {
                    store.openCollectionTab(group.id)
                }
                return nil
            case "find-request": return host(RequestSearch())
            case "command-import": return host(CommandImportView())
            case "command-export": return host(CommandExportView())
            case "complete-request":
                return host(
                    CompleteRequestPreview(
                        input: .init(
                            request: request, environment: nil, profiles: [], secrets: [],
                            cookies: store.cookieJar)))
            case "session-history":
                let item = response(for: request, state: "response-passed")
                store.workspace.history = [item, response(for: request, state: "response-failed")]
                store.inspectedHistoryID = item.id
                return host(HistoryView())
            case "cookies":
                return host(
                    CookieManagerView(jar: store.cookieJar, request: request, environment: nil))
            case "mock-routes":
                store.workspace.mockProjects = [
                    MockProject(name: "Customers", routes: [MockRoute()])
                ]
                return host(MockWorkbenchView())
            case "runner": return host(RunnerView())
            case "live-streams": return host(LiveStreamsView())
            case "grpc": return host(GRPCWorkbenchView())
            case "brokers": return host(BrokerWorkbenchView())
            case "kafka": return host(KafkaWorkbenchView().frame(width: 980, height: 660))
            case "integrations": return host(WorkspaceToolsView())
            case "offline-help": return host(OfflineHelpView())
            case "updates": return host(RillUpdateView(discovery: ReleaseDiscovery()))
            default: return nil
            }
        }
    }
#endif
