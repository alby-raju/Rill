import SwiftUI

struct SpecWalkthrough: View {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    var status: String?
    let sampleEnabled: Bool
    @ViewState private var appeared = false
    let trySample: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SpecIllustration(walkthrough: true, loading: status != nil).frame(maxWidth: .infinity)
                .frame(
                    minHeight: 75, idealHeight: 142, maxHeight: 148)
            step(
                "1", status ?? "Open the spec",
                "Rill turns the API description into a list of requests.")
            step(
                "2", "Pick a request",
                "Check an example offline or set up several requests together.")
            step(
                "3", "Review and send",
                "Check the server and sign in once for matching requests. You choose when to send.")
            Spacer(minLength: 0)
            Divider()
            Button("Try a sample spec", systemImage: "play.circle", action: trySample)
                .font(.headline).foregroundStyle(RillPalette.accent)
                .buttonStyle(RillInlineButtonStyle())
                .help("Explore two example requests offline without saving anything")
                .disabled(!sampleEnabled || status != nil)
                .rillControlProbe("api.sample")
        }
        .padding(24).frame(width: 308).frame(maxHeight: .infinity, alignment: .topLeading)
        .background(
            LinearGradient(
                colors: [RillPalette.accent.opacity(0.16), RillPalette.accent.opacity(0.04)],
                startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22)
        )
        .onAppear { appeared = true }
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        let arriving = RillMotion.enabled(reduceMotion) && !appeared
        return HStack(alignment: .top, spacing: 12) {
            Text(number).font(.headline.monospacedDigit())
                .frame(width: 26, height: 26)
                .foregroundStyle(number == "1" ? RillPalette.request : RillPalette.accent)
                .background(RillPalette.accent.opacity(number == "1" ? 1 : 0.13), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 16, weight: .semibold, design: .rounded))
                    .contentTransition(.opacity)
                    .animation(RillMotion.transition(reduceMotion), value: title)
                Text(detail).foregroundStyle(.secondary).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .combine)
            .offset(y: arriving ? 16 : 0).opacity(arriving ? 0.15 : 1)
            .animation(
                RillMotion.enabled(reduceMotion)
                    ? .easeOut(duration: 0.32).delay((Double(number) ?? 1) * 0.07) : nil,
                value: appeared)
    }

    static let sample = """
        openapi: 3.0.3
        info: {title: Sample orders, version: '1.0'}
        servers: [{url: 'https://example.invalid'}]
        paths:
          /orders/{id}:
            get:
              summary: Look up an order
              parameters:
                - {name: id, in: path, required: true, schema: {type: integer}, example: 42}
              responses:
                '200':
                  description: Order found
                  content:
                    application/json:
                      example: {id: 42, status: shipped}
                      schema:
                        type: object
                        required: [id, status]
                        properties:
                          id: {type: integer}
                          status: {type: string}
          /orders:
            post:
              summary: Create an order
              requestBody:
                required: true
                content:
                  application/json:
                    example: {item: notebook, quantity: 2}
                    schema:
                      type: object
                      properties:
                        item: {type: string}
                        quantity: {type: integer}
              responses:
                '201': {description: Order created}
        """
}
