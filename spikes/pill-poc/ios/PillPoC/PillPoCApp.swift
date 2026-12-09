import SwiftUI

// Proof of concept (epic #281): search a bundled pill index on the phone, with
// Apple Vision suggesting the imprint from a photo. Nothing leaves the device
// and nothing is saved. Not for clinical use.
@main
struct PillPoCApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
