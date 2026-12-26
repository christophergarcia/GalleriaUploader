import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GalleriaUploader

final class GalleriaUploaderTests: XCTestCase {
    private func makeSampleImage(type: UTType, withEXIF: Bool = false) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: 32,
            height: 24,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage() else {
            XCTFail("Failed to allocate sample CGImage")
            throw ImageNormalizerError.conversionFailed
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, type.identifier as CFString, 1, nil) else {
            throw ImageNormalizerError.conversionFailed
        }
        var props: [CFString: Any] = [:]
        if withEXIF {
            props[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifUserComment: "East Bakersfield"
            ]
        }
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    func testImageNormalizerPreservesJPEGAndSanitizesFilename() throws {
        let jpeg = try makeSampleImage(type: .jpeg)
        let normalized = try ImageNormalizer.normalize(data: jpeg, originalFilename: "IMG_1234 (Sunset & Dust).JPG")
        XCTAssertEqual(normalized.mimeType, "image/jpeg")
        XCTAssertEqual(normalized.filename, "IMG 1234 Sunset and Dust.jpg")
        XCTAssertEqual(normalized.data, jpeg)
        XCTAssertNotNil(normalized.thumbnailData)
    }

    func testImageNormalizerConvertsTIFFToJPEGAndPreservesEXIF() throws {
        let tiff = try makeSampleImage(type: .tiff, withEXIF: true)
        let normalized = try ImageNormalizer.normalize(data: tiff, originalFilename: "studio_shot.tiff")
        XCTAssertEqual(normalized.mimeType, "image/jpeg")
        XCTAssertEqual(normalized.filename, "studio shot.jpg")
        let source = try XCTUnwrap(CGImageSourceCreateWithData(normalized.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(props[kCGImagePropertyExifDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifUserComment] as? String, "East Bakersfield")
    }

    func testImageNormalizerFallbackFilenameForEmptyOrEmojiNames() {
        let fallback = ImageNormalizer.sanitizeFilename("📸🌅.heic", forcedExtension: "jpg")
        XCTAssertTrue(fallback.hasPrefix("Photo "))
        XCTAssertTrue(fallback.hasSuffix(".jpg"))
    }

    // Seed 20261224, filename case 1. Truncation must not leave a separator before the dot.
    func testFilenameAtWordBoundaryIsStableAcrossRepeatedNormalization() {
        let prefix = String(repeating: "a", count: 79)
        let first = ImageNormalizer.sanitizeFilename(prefix + "_b", forcedExtension: "jpg")
        XCTAssertEqual(first, prefix + ".jpg")
        XCTAssertEqual(ImageNormalizer.sanitizeFilename(first, forcedExtension: "jpg"), first)
    }

    func testBaseURLNormalizationAndOriginHeader() throws {
        let url1 = try GalleriaClient.normalizedBaseURL(from: "gallery.invalid/")
        XCTAssertEqual(url1.absoluteString, "https://gallery.invalid")
        XCTAssertEqual(GalleriaClient.originHeader(for: url1), "https://gallery.invalid")

        let url2 = try GalleriaClient.normalizedBaseURL(from: "")
        XCTAssertEqual(url2.absoluteString, "https://cmgarcia.com")
    }

    @MainActor
    func testSavedLoginRequiresMatchingServerAndUsernameEvenDuringMFA() async throws {
        let suite = "UploaderCredentials.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = TestCredentials()
        let client = makeOfflineClient()
        let store = UploaderStore(client: client, defaults: defaults, keychain: vault)
        store.baseURLString = "gallery.invalid/"
        store.usernameInput = "declined@gallery.invalid"
        store.passwordInput = "sample"
        await store.signIn()
        XCTAssertEqual(store.connectionState, .signedOut)
        XCTAssertTrue(vault.items.isEmpty)
        store.usernameInput = "  mfa@gallery.invalid  "
        store.passwordInput = "sample"
        await store.signIn()
        XCTAssertTrue(store.needsMFA)
        XCTAssertTrue(vault.items.isEmpty)
        store.mfaInput = "123456"
        await store.signIn()
        XCTAssertTrue(store.connectionState.isSignedIn)
        let originalKey = try XCTUnwrap(vault.items.keys.first)

        let relaunched = UploaderStore(client: client, defaults: defaults, keychain: vault)
        relaunched.baseURLString = "https://gallery.invalid"
        await relaunched.bootstrap()
        XCTAssertEqual(vault.reads, [originalKey])
        XCTAssertEqual(relaunched.usernameInput, "mfa@gallery.invalid")
        XCTAssertEqual(relaunched.passwordInput, "sample")
        XCTAssertTrue(relaunched.needsMFA)
        relaunched.mfaInput = "123456"
        relaunched.baseURLString = "https://other.invalid"
        XCTAssertFalse(relaunched.needsMFA)
        XCTAssertTrue(relaunched.passwordInput.isEmpty && relaunched.mfaInput.isEmpty)
        XCTAssertTrue(relaunched.usernameInput.isEmpty)
        await relaunched.bootstrap()
        XCTAssertEqual(relaunched.connectionState, .signedOut)
        XCTAssertNil(relaunched.errorMessage)
        XCTAssertEqual(vault.reads, [originalKey])

        relaunched.baseURLString = "gallery.invalid"
        await relaunched.bootstrap()
        XCTAssertTrue(relaunched.needsMFA)
        relaunched.usernameInput = "other@gallery.invalid"
        XCTAssertFalse(relaunched.needsMFA)
        XCTAssertTrue(relaunched.passwordInput.isEmpty)
        relaunched.passwordInput = "different"
        await relaunched.signIn()
        XCTAssertTrue(relaunched.connectionState.isSignedIn)
        XCTAssertNil(vault.items[originalKey])
        XCTAssertEqual(vault.items.count, 1)
        await relaunched.signOut()
        XCTAssertTrue(vault.items.isEmpty)
    }

    @MainActor
    func testEditingServerWhileSigningInDiscardsResponseEvenAfterReturning() async throws {
        let suite = "UploaderInFlight.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = TestCredentials()
        let store = UploaderStore(client: makeOfflineClient(), defaults: defaults, keychain: vault)
        store.baseURLString = "gallery.invalid"
        store.usernameInput = "during@gallery.invalid"
        store.passwordInput = "sample"
        var edited = false
        GalleriaStubProtocol.beforeLoginResponse = {
            store.baseURLString = "other.invalid"
            store.baseURLString = "gallery.invalid"
            store.usernameInput = "during@gallery.invalid"
            store.passwordInput = "sample"
            edited = true
        }
        defer { GalleriaStubProtocol.beforeLoginResponse = nil }
        await store.signIn()
        XCTAssertTrue(edited)
        XCTAssertEqual(store.connectionState, .signedOut)
        XCTAssertFalse(store.isSigningIn)
        XCTAssertTrue(vault.items.isEmpty)
        XCTAssertTrue(store.albums.isEmpty)
    }

    @MainActor
    func testOnlyVerifiedAccountsRestoreHistoryAndKeepUnscopedEntriesUntouched() async throws {
        let suite = "UploaderHistory.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vault = TestCredentials()
        let client = makeOfflineClient()
        let legacy = try JSONEncoder().encode([RecentUploadRecord(album: "Old", filename: "Legacy.jpg")])
        defaults.set(legacy, forKey: "galleria.recentUploads")
        defaults.set("Old", forKey: "galleria.selectedAlbum")
        defaults.set("old@gallery.invalid", forKey: "galleria.savedUsername")
        defaults.set("gallery.invalid", forKey: "galleria.baseURL")
        vault.items["galleria.password"] = "legacy"
        let store = UploaderStore(client: client, defaults: defaults, keychain: vault)
        await store.bootstrap()
        XCTAssertEqual(store.connectionState, .signedOut)
        XCTAssertTrue(vault.reads.isEmpty && store.usernameInput.isEmpty)
        XCTAssertTrue(store.recentUploads.isEmpty && store.selectedAlbum.isEmpty)

        // Share can queue attachments before the user authenticates.
        store.queue = [PendingPhoto(filename: "Sample.jpg", mimeType: "image/jpeg",
                                    data: Data([0, 1, 2]), thumbnailData: nil)]
        store.usernameInput = "sample@gallery.invalid"
        store.passwordInput = "sample"
        await store.signIn()
        let first = try XCTUnwrap(store.connectionState.user)
        store.selectedAlbum = "Coast"
        await store.uploadQueuedPhotos()
        XCTAssertEqual(store.recentUploads.map(\.filename), ["Sample.jpg"])
        await store.signOut()
        XCTAssertTrue(store.recentUploads.isEmpty && store.queue.isEmpty && store.selectedAlbum.isEmpty)

        let next = UploaderStore(client: client, defaults: defaults, keychain: vault)
        next.connectionState = .signedIn(GalleriaUser(id: 2, email: nil, name: first.name, role: nil))
        XCTAssertTrue(next.recentUploads.isEmpty && next.selectedAlbum.isEmpty)
        next.connectionState = .signedIn(GalleriaUser(id: nil, email: nil, name: first.name, role: nil))
        XCTAssertNil(next.recentUploadsKey)
        XCTAssertTrue(next.recentUploads.isEmpty)
        next.baseURLString = "https://gallery.invalid/other"
        next.connectionState = .signedIn(first)
        XCTAssertTrue(next.recentUploads.isEmpty && next.selectedAlbum.isEmpty)
        next.baseURLString = "https://gallery.invalid/"
        next.connectionState = .signedIn(first)
        XCTAssertEqual(next.recentUploads.map(\.filename), ["Sample.jpg"])
        XCTAssertEqual(next.selectedAlbum, "Coast")
        XCTAssertEqual(defaults.data(forKey: "galleria.recentUploads"), legacy)
        XCTAssertEqual(defaults.string(forKey: "galleria.selectedAlbum"), "Old")
        XCTAssertEqual(defaults.string(forKey: "galleria.savedUsername"), "old@gallery.invalid")
        XCTAssertEqual(vault.items, ["galleria.password": "legacy"])
    }

    private func makeOfflineClient() -> GalleriaClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GalleriaStubProtocol.self]
        return GalleriaClient(session: URLSession(configuration: config))
    }

    func testMultipartBodyMatchesGalleriaMulterContract() {
        let payload = Data("hello-image".utf8)
        let body = GalleriaClient.makeMultipartBody(
            boundary: "TestBoundary",
            fieldName: "photo",
            filename: "Sunset.jpg",
            mimeType: "image/jpeg",
            fileData: payload
        )
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("--TestBoundary\r\n"))
        XCTAssertTrue(text.contains("Content-Disposition: form-data; name=\"photo\"; filename=\"Sunset.jpg\"\r\n"))
        XCTAssertTrue(text.contains("Content-Type: image/jpeg\r\n\r\nhello-image\r\n--TestBoundary--\r\n"))
    }

    func testAlbumsDecodingHandlesSQLiteIntegerBooleans() throws {
        let json = Data("""
        {
          "albums": [
            {"name": "Bakersfield", "published": 1, "show_on_homepage": 1, "downloads_enabled": 0, "folder_id": null},
            {"name": "Drafts", "published": false, "show_on_homepage": false, "downloads_enabled": true, "folder_id": 2}
          ]
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(AlbumsResponse.self, from: json)
        XCTAssertEqual(decoded.albums.count, 2)
        XCTAssertEqual(decoded.albums[0].published, true)
        XCTAssertEqual(decoded.albums[0].downloadsEnabled, false)
        XCTAssertEqual(decoded.albums[1].published, false)
        XCTAssertEqual(decoded.albums[1].folderId, 2)
    }

    func testGalleriaClientLoginMFAAlbumsAndUploadContract() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GalleriaStubProtocol.self]
        let client = GalleriaClient(session: URLSession(configuration: config))
        let baseURL = URL(string: "https://gallery.invalid")!

        // 1. Login requiring MFA
        do {
            _ = try await client.login(baseURL: baseURL, username: "mfa@gallery.invalid", password: "secret")
            XCTFail("Expected MFA requirement")
        } catch GalleriaClientError.requiresMFA {
            // expected
        }

        // 2. Successful login
        let user = try await client.login(baseURL: baseURL, username: "sample@gallery.invalid", password: "secret")
        XCTAssertEqual(user.name, "Sample User")

        // 3. Fetch albums
        let albums = try await client.fetchAlbums(baseURL: baseURL)
        XCTAssertEqual(albums.map(\.name), ["Bakersfield", "Coast"])

        // 4. Upload photo
        let jpeg = try makeSampleImage(type: .jpeg)
        let result = try await client.uploadPhoto(
            baseURL: baseURL,
            albumName: "Bakersfield",
            filename: "Sunset.jpg",
            mimeType: "image/jpeg",
            photoData: jpeg,
            onProgress: { _ in }
        )
        XCTAssertEqual(result.success, true)
        XCTAssertEqual(result.filename, "Sunset.jpg")
    }
}

private final class TestCredentials: CredentialStorage {
    var items: [String: String] = [:]
    var reads: [String] = []
    func save(value: String, account: String) { items[account] = value }
    func read(account: String) -> String? {
        reads.append(account)
        return items[account]
    }
    func delete(account: String) { items[account] = nil }
}

final class GalleriaStubProtocol: URLProtocol {
    @MainActor static var beforeLoginResponse: (() -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if url.path == "/api/auth/status" {
            respond(status: 200, body: ["authenticated": false], url: url)
            return
        }
        if url.path == "/api/auth-extended/login" {
            guard request.value(forHTTPHeaderField: "Origin") == "https://gallery.invalid" else {
                respond(status: 403, body: ["error": "Request origin not allowed"], url: url)
                return
            }
            let bodyData = readBody(request)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: String]) ?? [:]
            if json["username"] == "declined@gallery.invalid" {
                respond(status: 200, body: ["success": false, "message": "Declined"], url: url)
            } else if json["username"] == "during@gallery.invalid" {
                DispatchQueue.main.async {
                    Self.beforeLoginResponse?()
                    self.respond(status: 200, body: ["success": true, "user": ["id": 2]], url: url)
                }
            } else if json["username"] == "mfa@gallery.invalid", json["mfaToken"] == nil {
                respond(status: 401, body: ["requiresMFA": true, "message": "MFA required"], url: url)
            } else {
                respond(status: 200, body: ["success": true, "user": ["id": 1, "email": "sample@gallery.invalid", "name": "Sample User"]], url: url)
            }
            return
        }

        if url.path == "/api/albums", request.httpMethod == "GET" {
            respond(status: 200, body: ["albums": [["name": "Coast", "published": true], ["name": "Bakersfield", "published": true]]], url: url)
            return
        }

        if url.path == "/api/albums/Coast/upload", request.httpMethod == "POST" {
            // A successful response without a replacement name keeps the queued filename.
            respond(status: 200, body: ["success": true], url: url)
            return
        }

        if url.path == "/api/albums/Bakersfield/upload", request.httpMethod == "POST" {
            guard request.value(forHTTPHeaderField: "Origin") == "https://gallery.invalid",
                  let contentType = request.value(forHTTPHeaderField: "Content-Type"),
                  contentType.hasPrefix("multipart/form-data; boundary=") else {
                respond(status: 400, body: ["error": "Missing headers"], url: url)
                return
            }
            respond(status: 200, body: ["success": true, "filename": "Sunset.jpg", "mediaType": "photo"], url: url)
            return
        }

        respond(status: 404, body: ["error": "Not found"], url: url)
    }

    private func readBody(_ req: URLRequest) -> Data {
        if let d = req.httpBody { return d }
        guard let stream = req.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 { data.append(buffer, count: count) } else { break }
        }
        return data
    }

    private func respond(status: Int, body: Any, url: URL) {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
