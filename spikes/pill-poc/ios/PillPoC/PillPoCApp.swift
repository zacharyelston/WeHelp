import SwiftUI

// Proof of concept (epic #281): search a bundled pill index on the phone, with
// Apple Vision and the on-device model reading the imprint from photos or a
// movie picked from the library. Nothing leaves the device; tests the person
// saves stay in the app's Documents folder. Not for clinical use.
@main
struct PillPoCApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
