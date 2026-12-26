import SwiftUI

@main
struct GalleriaUploaderIOSApp: App {
    @State private var store: UploaderStore

    init() {
        #if DEBUG || targetEnvironment(simulator)
        let process = ProcessInfo.processInfo
        if process.arguments.contains("-GalleriaOffline") ||
            process.environment["XCTestConfigurationFilePath"] != nil ||
            process.environment["XCTestBundlePath"] != nil {
            _store = State(initialValue: OfflineFixture.makeStore())
            return
        }
        #endif
        _store = State(initialValue: UploaderStore())
    }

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
