import Foundation

enum GalleriaClientError: LocalizedError, Equatable {
    case invalidBaseURL
    case invalidAlbumName
    case unauthorized
    case requiresMFA(String)
    case serverError(String)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Invalid Galleria site URL."
        case .invalidAlbumName:
            return "Album name can only contain letters, numbers, spaces, hyphens, and underscores."
        case .unauthorized:
            return "Your session expired. Please sign in again."
        case .requiresMFA(let message):
            return message
        case .serverError(let message):
            return message
        case .unexpectedResponse:
            return "Unexpected response from Galleria."
        }
    }
}

final class GalleriaClient: Sendable {
    static let defaultBaseURLString = "https://cmgarcia.com"

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.httpCookieAcceptPolicy = .always
            config.httpShouldSetCookies = true
            config.httpCookieStorage = .shared
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            self.session = URLSession(configuration: config)
        }
    }

    static func normalizedBaseURL(from raw: String) throws -> URL {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { trimmed = defaultBaseURLString }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            throw GalleriaClientError.invalidBaseURL
        }
        return url
    }

    static func originHeader(for baseURL: URL) -> String {
        guard let scheme = baseURL.scheme, let host = baseURL.host else {
            return baseURL.absoluteString
        }
        if let port = baseURL.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    func checkAuthStatus(baseURL: URL) async throws -> AuthStatusResponse {
        let url = baseURL.appendingPathComponent("api/auth/status")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw parseError(from: data, fallback: "Could not reach \(baseURL.host ?? "Galleria").")
        }
        return try JSONDecoder().decode(AuthStatusResponse.self, from: data)
    }

    func login(
        baseURL: URL,
        username: String,
        password: String,
        mfaToken: String? = nil
    ) async throws -> GalleriaUser {
        let url = baseURL.appendingPathComponent("api/auth-extended/login")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.originHeader(for: baseURL), forHTTPHeaderField: "Origin")

        var payload: [String: String] = [
            "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ]
        if let mfaToken, !mfaToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["mfaToken"] = mfaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GalleriaClientError.unexpectedResponse
        }

        if http.statusCode == 401 {
            if let loginRes = try? JSONDecoder().decode(LoginResponse.self, from: data),
               loginRes.requiresMFA == true {
                throw GalleriaClientError.requiresMFA(loginRes.message ?? "Enter your 6-digit MFA code.")
            }
            throw parseError(from: data, fallback: "Invalid username or password.")
        }

        guard (200..<300).contains(http.statusCode) else {
            throw parseError(from: data, fallback: "Sign in failed (HTTP \(http.statusCode)).")
        }

        let decoded = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard decoded.success != false, decoded.success == true || decoded.user != nil else {
            throw GalleriaClientError.serverError(decoded.message ?? "Sign in failed.")
        }
        if let user = decoded.user {
            return user
        }
        // A successful response without an account identity cannot own saved history.
        return GalleriaUser(id: nil, email: nil, name: username, role: nil)
    }

    func logout(baseURL: URL) async {
        let url = baseURL.appendingPathComponent("api/auth/logout")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(Self.originHeader(for: baseURL), forHTTPHeaderField: "Origin")
        _ = try? await session.data(for: request)
        if let cookies = session.configuration.httpCookieStorage?.cookies(for: baseURL) {
            for cookie in cookies {
                session.configuration.httpCookieStorage?.deleteCookie(cookie)
            }
        }
    }

    func fetchAlbums(baseURL: URL) async throws -> [GalleriaAlbum] {
        let url = baseURL.appendingPathComponent("api/albums")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GalleriaClientError.unexpectedResponse
        }
        if http.statusCode == 401 {
            throw GalleriaClientError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw parseError(from: data, fallback: "Failed to load albums (HTTP \(http.statusCode)).")
        }

        let decoded = try JSONDecoder().decode(AlbumsResponse.self, from: data)
        return decoded.albums.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func createAlbum(baseURL: URL, name: String) async throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.range(of: "^[a-zA-Z0-9 _-]+$", options: .regularExpression) != nil else {
            throw GalleriaClientError.invalidAlbumName
        }

        let url = baseURL.appendingPathComponent("api/albums")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.originHeader(for: baseURL), forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["name": trimmed])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GalleriaClientError.unexpectedResponse
        }
        if http.statusCode == 401 {
            throw GalleriaClientError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw parseError(from: data, fallback: "Failed to create album.")
        }
        return trimmed
    }

    func uploadPhoto(
        baseURL: URL,
        albumName: String,
        filename: String,
        mimeType: String,
        photoData: Data,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> UploadResponse {
        guard let encodedAlbum = albumName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "\(baseURL.absoluteString)/api/albums/\(encodedAlbum)/upload") else {
            throw GalleriaClientError.invalidAlbumName
        }

        let boundary = "GalleriaUploader-\(UUID().uuidString)"
        let body = Self.makeMultipartBody(
            boundary: boundary,
            fieldName: "photo",
            filename: filename,
            mimeType: mimeType,
            fileData: photoData
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.originHeader(for: baseURL), forHTTPHeaderField: "Origin")

        let delegate = UploadProgressDelegate(onProgress: onProgress)
        let (data, response) = try await session.upload(for: request, from: body, delegate: delegate)
        guard let http = response as? HTTPURLResponse else {
            throw GalleriaClientError.unexpectedResponse
        }
        if http.statusCode == 401 {
            throw GalleriaClientError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw parseError(from: data, fallback: "Upload failed (HTTP \(http.statusCode)).")
        }

        let decoded = try JSONDecoder().decode(UploadResponse.self, from: data)
        guard decoded.success == true else {
            throw GalleriaClientError.serverError(decoded.error ?? "Upload did not succeed.")
        }
        return decoded
    }

    static func makeMultipartBody(
        boundary: String,
        fieldName: String,
        filename: String,
        mimeType: String,
        fileData: Data
    ) -> Data {
        var body = Data()
        let lineBreak = "\r\n"
        body.append(Data("--\(boundary)\(lineBreak)".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\(lineBreak)".utf8))
        body.append(Data("Content-Type: \(mimeType)\(lineBreak)\(lineBreak)".utf8))
        body.append(fileData)
        body.append(Data("\(lineBreak)--\(boundary)--\(lineBreak)".utf8))
        return body
    }

    private func parseError(from data: Data, fallback: String) -> GalleriaClientError {
        if let apiError = try? JSONDecoder().decode(APIErrorResponse.self, from: data) {
            if let message = apiError.message, !message.isEmpty {
                return .serverError(message)
            }
            if let err = apiError.error, !err.isEmpty {
                return .serverError(err)
            }
        }
        return .serverError(fallback)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = min(max(Double(totalBytesSent) / Double(totalBytesExpectedToSend), 0), 1)
        onProgress(fraction)
    }
}
