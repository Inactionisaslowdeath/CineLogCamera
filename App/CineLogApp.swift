import SwiftUI

@main
struct CineLogApp: App {
    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .preferredColorScheme(.dark)
                .tint(.orange)
        }
    }
}
