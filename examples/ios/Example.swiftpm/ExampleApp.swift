import Monoid
import SwiftUI

@main
struct ExampleApp: App {
    init() {
        let environment = ProcessInfo.processInfo.environment
        var options = Monoid.Options()
        options.debug = true
        options.persistQueue = environment["MONOID_PERSIST"] == "1"
        if let endpoint = environment["MONOID_ENDPOINT"].flatMap(URL.init(string:)) { options.endpoint = endpoint }
        Monoid.start(key: environment["MONOID_KEY"] ?? "mnd_app_00000000000000000000000000000000", options: options)
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    NavigationLink("Pricing") { Text("Pricing").monoidScreen("Pricing") }
                    Button("Buy") { Monoid.event("purchase", value: 9.9) }
                    Button("Allow analytics") { Monoid.setEnabled(true) }
                    Button("Stop analytics") { Monoid.setEnabled(false) }
                }
                .navigationTitle("Example")
                .monoidScreen("Home")
            }
        }
    }
}
