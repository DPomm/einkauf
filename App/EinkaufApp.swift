import SwiftUI

@main
struct EinkaufApp: App {
    @StateObject private var controller = ShoppingController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
        }
    }
}
