#if DEBUG || targetEnvironment(simulator) || GALLERIA_UI_TESTS
import Foundation

/// Used by the hosted unit tests, UI automation, and manual Simulator replay.
enum OfflineFixture {
    @MainActor
    static func makeStore() -> UploaderStore {
        let domain = "GalleriaUploader.OfflineFixture"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineProtocol.self]
        let store = UploaderStore(
            client: GalleriaClient(session: URLSession(configuration: config)),
            defaults: defaults,
            keychain: nil
        )
        store.baseURLString = "https://gallery.invalid"
        store.connectionState = .signedIn(GalleriaUser(id: 1, email: nil, name: "Sample User", role: "editor"))
        store.albums = [GalleriaAlbum(name: "Coast"), GalleriaAlbum(name: "Studio")]
        store.selectedAlbum = "Studio"
        store.queue = (1...64).map { index in
            let name = "Sample \(index).jpg"
            let status: UploadItemStatus = index.isMultiple(of: 4) ? .uploaded(name)
                : index.isMultiple(of: 7) ? .failed("Retry") : .queued
            return PendingPhoto(filename: name, mimeType: "image/jpeg", data: Data(count: 512),
                                thumbnailData: nil, status: status)
        }
        if ProcessInfo.processInfo.arguments.contains("-GalleriaStatusPair") {
            store.queue = [store.queue[0], store.queue[3]]
        }
        return store
    }
}

private final class OfflineProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.path == "/api/albums", request.httpMethod == "GET" else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let json = #"{"albums":[{"name":"Coast"},{"name":"Studio"}]}"#
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
#endif
