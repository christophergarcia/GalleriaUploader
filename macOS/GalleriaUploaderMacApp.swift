import SwiftUI

@main
struct GalleriaUploaderMacApp: App {
    @State private var store = UploaderStore()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store)
                .task {
                    if store.connectionState == .checking {
                        await store.bootstrap()
                    }
                }
        } label: {
            Label(
                "Galleria Uploader",
                systemImage: store.isUploading ? "arrow.up.circle.fill" : "photo.badge.plus"
            )
        }
        .menuBarExtraStyle(.window)
    }
}
