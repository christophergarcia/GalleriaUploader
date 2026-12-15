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

    func testBaseURLNormalizationAndOriginHeader() throws {
        let url1 = try GalleriaClient.normalizedBaseURL(from: "cmgarcia.com/")
        XCTAssertEqual(url1.absoluteString, "https://cmgarcia.com")
        XCTAssertEqual(GalleriaClient.originHeader(for: url1), "https://cmgarcia.com")

        let url2 = try GalleriaClient.normalizedBaseURL(from: "")
        XCTAssertEqual(url2.absoluteString, "https://cmgarcia.com")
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
        let baseURL = URL(string: "https://cmgarcia.com")!

        // 1. Login requiring MFA
        do {
            _ = try await client.login(baseURL: baseURL, username: "mfa@cmgarcia.com", password: "secret")
            XCTFail("Expected MFA requirement")
        } catch GalleriaClientError.requiresMFA {
            // expected
        }

        // 2. Successful login
        let user = try await client.login(baseURL: baseURL, username: "chris@cmgarcia.com", password: "secret")
        XCTAssertEqual(user.name, "Christopher Garcia")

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

private final class GalleriaStubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if url.path == "/api/auth-extended/login" {
            guard request.value(forHTTPHeaderField: "Origin") == "https://cmgarcia.com" else {
                respond(status: 403, body: ["error": "Request origin not allowed"], url: url)
                return
            }
            let bodyData = readBody(request)
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: String]) ?? [:]
            if json["username"] == "mfa@cmgarcia.com", json["mfaToken"] == nil {
                respond(status: 401, body: ["requiresMFA": true, "message": "MFA required"], url: url)
            } else {
                respond(status: 200, body: ["success": true, "user": ["id": 1, "email": "chris@cmgarcia.com", "name": "Christopher Garcia"]], url: url)
            }
            return
        }

        if url.path == "/api/albums", request.httpMethod == "GET" {
            respond(status: 200, body: ["albums": [["name": "Coast", "published": true], ["name": "Bakersfield", "published": true]]], url: url)
            return
        }

        if url.path == "/api/albums/Bakersfield/upload", request.httpMethod == "POST" {
            guard request.value(forHTTPHeaderField: "Origin") == "https://cmgarcia.com",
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
