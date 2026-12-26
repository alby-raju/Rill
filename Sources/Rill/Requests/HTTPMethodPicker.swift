import RillCore
import SwiftUI

struct HTTPMethodPicker: View {
    @Binding var method: HTTPMethod
    @State private var editing = false
    @State private var token = ""

    var body: some View {
        Menu {
            ForEach(HTTPMethod.allCases, id: \.self) { choice in
                Button(choice.rawValue) { method = choice }
            }
            Divider()
            Button("Custom method…") {
                token = HTTPMethod.allCases.contains(method) ? "" : method.rawValue
                editing = true
            }
        } label: {
            Text(method.rawValue).lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(methodColor(method))
        .accessibilityLabel("HTTP method")
        .accessibilityValue(method.rawValue)
        .help(method.rawValue)
        .alert("Custom HTTP method", isPresented: $editing) {
            TextField("PROPFIND", text: $token)
            Button("Cancel", role: .cancel) {}
            Button("Apply") {
                if let value = HTTPMethod(rawValue: token) { method = value }
            }.disabled(HTTPMethod(rawValue: token) == nil)
        } message: {
            Text("Enter an HTTP token of up to 64 ASCII characters. Case is preserved.")
        }
    }
}
