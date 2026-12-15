import SwiftUI

@main
struct GalleriaUploaderIOSApp: App {
    @State private var store = UploaderStore()

    var body: some Scene {
        WindowGroup {
            IOSUploaderView(store: store)
                .task {
                    if store.connectionState == .checking {
                        await store.bootstrap()
                    }
                }
        }
    }
}
