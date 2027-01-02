#if DEBUG
    import RillCore
    import SwiftUI

    extension WorkbenchStore {
        func seedPreview(_ preview: String) {
            workspace = Workspace()
            if preview != "empty" && preview != "loading" {
                var request = RequestDraft()
                request.name = "Create a customer"
                request.method = .POST
                request.url = "https://api.example.test/v1/customers"
                request.bodyMode = .text
                request.body = #"{"name":"Alex Morgan","email":"alex@example.test"}"#
                request.auth = preview == "auth" ? .bearer : .none
                if preview.hasPrefix("response-") {
                    if preview == "response-passed" {
                        request.url =
                            "https://api.example.test:8443/v1/customers?page=2&limit=10"
                    }
                    request.name =
                        preview == "response-failed"
                        ? "Intentional assertion failure" : "Inspect a response"
                    request.method = .GET
                    request.bodyMode = RequestBodyMode.none
                    request.body = ""
                    request.expectedStatus =
                        preview == "response-failed"
                        ? "201" : preview == "response-passed" ? "200" : ""
                }
                workspace.requests = [request]
                try? editor.open(request.id)
                selection = request.id
                if preview.hasPrefix("response-") {
                    response = RillPreview.response(for: request, state: preview)

                }
            }
            if ["tabs-close", "tabs-menu-close"].contains(preview) {
                workspace = Workspace()
                editor = EditorSessionState()
                for index in 1...100 {
                    var request = RequestDraft()
                    request.name = "Request \(index)"
                    request.url = "http://127.0.0.1:18990/json"
                    request.bodyMode = RequestBodyMode.none
                    workspace.requests.append(request)
                    try! editor.open(request.id)
                }
                selection = editor.activeID
            }
            persistenceHealth = .saved
            loading = preview == "loading"
        }
    }
#endif
