import Foundation
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class UploaderStore {
    enum ConnectionState: Equatable {
        case checking
        case signedOut
        case signedIn(GalleriaUser)

        var isSignedIn: Bool {
            if case .signedIn = self { return true }
            return false
        }

        var user: GalleriaUser? {
            if case .signedIn(let user) = self { return user }
            return nil
        }
    }

    private static let serverKey = "galleria.baseURL"

    // Separate each component so user input cannot alias another server or account.
    // Legacy entries lack a verified owner. Leave them untouched and never read them.
    private static func component(_ value: String) -> String {
        Data(value.utf8).base64EncodedString()
    }

    private static func usernameKey(_ server: URL) -> String {
        "galleria.username.v2.\(component(server.absoluteString))"
    }

    private static func passwordKey(_ server: URL, _ username: String) -> String {
        "galleria.password.v2.\(component(server.absoluteString)).\(component(username))"
    }

    private var accountScope: String?
    private var queueOwner: String?
    private var revision = 0
    var recentUploadsKey: String? { accountScope.map { "galleria.recentUploads.v2.\($0)" } }
    private var albumKey: String? { accountScope.map { "galleria.selectedAlbum.v2.\($0)" } }

    let client: GalleriaClient
    private let defaults: UserDefaults
    private let keychain: CredentialStorage?

    var baseURLString: String {
        didSet {
            guard oldValue != baseURLString else { return }
            defaults.set(baseURLString, forKey: Self.serverKey)
            revision &+= 1
            connectionState = .signedOut
            usernameInput = ""
            clearChallenge()
        }
    }
    var connectionState: ConnectionState = .checking {
        didSet {
            guard oldValue != connectionState else { return }
            revision &+= 1
            switchAccount()
        }
    }
    var albums: [GalleriaAlbum] = []
    var selectedAlbum = "" {
        didSet {
            if let key = albumKey, defaults.string(forKey: key) != selectedAlbum {
                defaults.set(selectedAlbum, forKey: key)
            }
        }
    }
    var queue: [PendingPhoto] = []
    var recentUploads: [RecentUploadRecord] = []

    var usernameInput = "" {
        didSet {
            guard oldValue != usernameInput else { return }
            revision &+= 1
            clearChallenge()
        }
    }
    var passwordInput: String = ""
    var mfaInput: String = ""
    var needsMFA: Bool = false
    var rememberCredentials: Bool = true

    var isSigningIn: Bool = false
    var isLoadingAlbums: Bool = false
    var isUploading: Bool = false
    var isImportingPhotos: Bool = false
    var errorMessage: String?
    var bannerMessage: String?

    init(
        client: GalleriaClient = GalleriaClient(),
        defaults: UserDefaults = .standard,
        keychain: CredentialStorage? = KeychainStore()
    ) {
        self.keychain = keychain
        self.client = client
        self.defaults = defaults
        self.baseURLString = defaults.string(forKey: Self.serverKey) ?? GalleriaClient.defaultBaseURLString
    }

    private func clearChallenge() {
        passwordInput = ""
        mfaInput = ""
        needsMFA = false
        bannerMessage = nil
        errorMessage = nil
    }

    private func switchAccount() {
        isUploading = false
        isLoadingAlbums = false
        albums = []
        accountScope = nil
        recentUploads = []
        if let user = connectionState.user,
           let server = try? GalleriaClient.normalizedBaseURL(from: baseURLString) {
            let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let identity: String? = user.id.map { "id.\($0)" } ?? (email.isEmpty ? nil : "email.\(Self.component(email))")
            if let identity {
                accountScope = "\(Self.component(server.absoluteString)).\(identity)"
            }
            // Preserve a new Share extension batch and retries for the same account only.
            if let owner = queueOwner, owner != accountScope { queue = [] }
            queueOwner = accountScope ?? UUID().uuidString
            if let key = recentUploadsKey, let data = defaults.data(forKey: key),
               let history = try? JSONDecoder().decode([RecentUploadRecord].self, from: data) {
                recentUploads = history
            }
        } else {
            for i in queue.indices where queue[i].status.isUploading { queue[i].status = .queued }
        }
        selectedAlbum = albumKey.flatMap { defaults.string(forKey: $0) } ?? ""
    }

    var resolvedBaseURL: URL {
        (try? GalleriaClient.normalizedBaseURL(from: baseURLString))
            ?? URL(string: GalleriaClient.defaultBaseURLString)!
    }

    var siteHostLabel: String {
        resolvedBaseURL.host ?? "cmgarcia.com"
    }

    var queuedCount: Int {
        queue.filter { !$0.status.isCompleted }.count
    }

    var uploadableCount: Int {
        queue.filter {
            switch $0.status {
            case .queued, .failed: return true
            case .uploading, .uploaded: return false
            }
        }.count
    }

    var completedCount: Int {
        queue.filter(\.status.isCompleted).count
    }

    var overallProgress: Double? {
        guard isUploading, !queue.isEmpty else { return nil }
        let total = queue.reduce(0.0) { partial, item in
            switch item.status {
            case .queued, .failed: return partial
            case .uploading(let p): return partial + p
            case .uploaded: return partial + 1.0
            }
        }
        return total / Double(queue.count)
    }

    // MARK: - Auth & Connection

    func bootstrap() async {
        connectionState = .checking
        let attempt = revision
        clearChallenge()
        do {
            let server = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let status = try await client.checkAuthStatus(baseURL: server)
            guard revision == attempt else { return }
            if status.authenticated {
                let user = status.user ?? GalleriaUser(id: nil, email: nil, name: nil, role: nil)
                connectionState = .signedIn(user)
                await refreshAlbums()
                return
            }

            if let username = defaults.string(forKey: Self.usernameKey(server)), !username.isEmpty,
               let password = keychain?.read(account: Self.passwordKey(server, username)), !password.isEmpty {
                do {
                    let user = try await client.login(baseURL: server, username: username, password: password)
                    guard revision == attempt else { return }
                    connectionState = .signedIn(user)
                    await refreshAlbums()
                    return
                } catch {
                    guard revision == attempt else { return }
                    usernameInput = username
                    if case GalleriaClientError.requiresMFA(let msg) = error {
                        passwordInput = password
                        needsMFA = true
                        bannerMessage = msg
                    }
                }
            }
            connectionState = .signedOut
        } catch {
            guard revision == attempt else { return }
            connectionState = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    private func forgetLogin(for server: URL) {
        let key = Self.usernameKey(server)
        if let previous = defaults.string(forKey: key) {
            keychain?.delete(account: Self.passwordKey(server, previous))
            defaults.removeObject(forKey: key)
        }
    }

    func signIn() async {
        guard !isSigningIn else { return }
        errorMessage = nil
        bannerMessage = nil
        let userText = usernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordInput
        let token = mfaInput
        let attempt = revision
        guard !userText.isEmpty, !password.isEmpty else {
            errorMessage = "Enter your username/email and password."
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            let server = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let user = try await client.login(baseURL: server, username: userText,
                                              password: password, mfaToken: needsMFA ? token : nil)
            guard revision == attempt, passwordInput == password, mfaInput == token else { return }
            forgetLogin(for: server)
            if rememberCredentials, let keychain {
                keychain.save(value: password, account: Self.passwordKey(server, userText))
                defaults.set(userText, forKey: Self.usernameKey(server))
            }
            clearChallenge()
            connectionState = .signedIn(user)
            await refreshAlbums()
        } catch {
            guard revision == attempt, passwordInput == password, mfaInput == token else { return }
            if case GalleriaClientError.requiresMFA(let msg) = error {
                needsMFA = true
                bannerMessage = msg
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    func signOut() async {
        let server = try? GalleriaClient.normalizedBaseURL(from: baseURLString)
        connectionState = .signedOut
        queue = []
        queueOwner = nil
        usernameInput = ""
        clearChallenge()
        if let server {
            forgetLogin(for: server)
            isSigningIn = true
            defer { isSigningIn = false }
            await client.logout(baseURL: server)
        }
    }

    // MARK: - Albums

    func refreshAlbums() async {
        guard connectionState.isSignedIn else { return }
        let session = revision
        isLoadingAlbums = true
        defer { if session == revision { isLoadingAlbums = false } }
        errorMessage = nil
        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let fetched = try await client.fetchAlbums(baseURL: baseURL)
            guard session == revision else { return }
            albums = fetched
            if !fetched.contains(where: { $0.name == selectedAlbum }) {
                selectedAlbum = fetched.first?.name ?? ""
            }
        } catch GalleriaClientError.unauthorized {
            guard session == revision else { return }
            connectionState = .signedOut
            errorMessage = GalleriaClientError.unauthorized.errorDescription
        } catch {
            guard session == revision else { return }
            errorMessage = error.localizedDescription
        }
    }

    func createAlbum(named rawName: String) async -> Bool {
        guard connectionState.isSignedIn else { return false }
        let session = revision
        errorMessage = nil
        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let created = try await client.createAlbum(baseURL: baseURL, name: rawName)
            guard session == revision else { return false }
            await refreshAlbums()
            guard session == revision else { return false }
            selectedAlbum = created
            bannerMessage = "Created album \"\(created)\" (unpublished until you publish it in Galleria)."
            return true
        } catch GalleriaClientError.unauthorized {
            guard session == revision else { return false }
            connectionState = .signedOut
            errorMessage = GalleriaClientError.unauthorized.errorDescription
            return false
        } catch {
            guard session == revision else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Adding Photos

    func enqueueFileURLs(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        let owner = queueOwner
        isImportingPhotos = true
        defer { isImportingPhotos = false }
        errorMessage = nil

        var failedNames: [String] = []
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let rawData = try Data(contentsOf: url)
                let filename = url.lastPathComponent
                let normalized = try await Task.detached(priority: .userInitiated) {
                    try ImageNormalizer.normalize(data: rawData, originalFilename: filename)
                }.value
                guard owner == nil || owner == queueOwner else { return }
                queue.append(PendingPhoto(
                    filename: normalized.filename,
                    mimeType: normalized.mimeType,
                    data: normalized.data,
                    thumbnailData: normalized.thumbnailData
                ))
            } catch {
                failedNames.append(url.lastPathComponent)
            }
        }

        guard owner == nil || owner == queueOwner else { return }
        if !failedNames.isEmpty {
            errorMessage = "Could not import: \(failedNames.joined(separator: ", "))"
        }
    }

    func enqueuePickerItems(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        let owner = queueOwner
        isImportingPhotos = true
        defer { isImportingPhotos = false }
        errorMessage = nil

        var skipped = 0
        for (index, item) in items.enumerated() {
            do {
                guard let rawData = try await item.loadTransferable(type: Data.self) else {
                    skipped += 1
                    continue
                }
                let suggestedExt = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                let baseStamp = Self.filenameStamp()
                let suggestedName = "Photo \(baseStamp) \(index + 1).\(suggestedExt)"
                let normalized = try await Task.detached(priority: .userInitiated) {
                    try ImageNormalizer.normalize(data: rawData, originalFilename: suggestedName)
                }.value
                guard owner == nil || owner == queueOwner else { return }
                queue.append(PendingPhoto(
                    filename: normalized.filename,
                    mimeType: normalized.mimeType,
                    data: normalized.data,
                    thumbnailData: normalized.thumbnailData
                ))
            } catch {
                skipped += 1
            }
        }

        if skipped > 0 {
            errorMessage = skipped == 1
                ? "1 selected photo could not be read."
                : "\(skipped) selected photos could not be read."
        }
    }

    func enqueueRawImageData(_ data: Data, suggestedFilename: String? = nil) async {
        let owner = queueOwner
        isImportingPhotos = true
        defer { isImportingPhotos = false }
        do {
            let normalized = try await Task.detached(priority: .userInitiated) {
                try ImageNormalizer.normalize(data: data, originalFilename: suggestedFilename)
            }.value
            guard owner == nil || owner == queueOwner else { return }
            queue.append(PendingPhoto(
                filename: normalized.filename,
                mimeType: normalized.mimeType,
                data: normalized.data,
                thumbnailData: normalized.thumbnailData
            ))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeItem(_ id: UUID) {
        queue.removeAll { $0.id == id && !$0.status.isUploading }
    }

    func clearCompleted() {
        queue.removeAll { $0.status.isCompleted }
    }

    func clearQueue() {
        guard !isUploading else { return }
        queue.removeAll()
    }

    // MARK: - Uploading

    func uploadQueuedPhotos() async {
        guard connectionState.isSignedIn, !isUploading else { return }
        let session = revision
        let targetAlbum = selectedAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetAlbum.isEmpty else {
            errorMessage = "Select or create an album first."
            return
        }

        let idsToUpload = queue.compactMap { item -> UUID? in
            switch item.status {
            case .queued, .failed: return item.id
            case .uploading, .uploaded: return nil
            }
        }
        guard !idsToUpload.isEmpty else { return }

        isUploading = true
        errorMessage = nil
        bannerMessage = nil
        defer { if session == revision { isUploading = false } }

        let baseURL: URL
        do {
            baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        var succeeded = 0
        for id in idsToUpload {
            guard let index = queue.firstIndex(where: { $0.id == id }) else { continue }
            let item = queue[index]
            queue[index].status = .uploading(0.05)

            do {
                let response = try await client.uploadPhoto(
                    baseURL: baseURL,
                    albumName: targetAlbum,
                    filename: item.filename,
                    mimeType: item.mimeType,
                    photoData: item.data
                ) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, session == self.revision, let idx = self.queue.firstIndex(where: { $0.id == id }) else { return }
                        if case .uploading = self.queue[idx].status {
                            self.queue[idx].status = .uploading(max(0.05, fraction))
                        }
                    }
                }
                guard session == revision else { return }
                let finalName = response.filename ?? item.filename
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .uploaded(finalName)
                }
                recordRecentUpload(album: targetAlbum, filename: finalName)
                succeeded += 1
            } catch GalleriaClientError.unauthorized {
                guard session == revision else { return }
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .queued
                }
                connectionState = .signedOut
                errorMessage = GalleriaClientError.unauthorized.errorDescription
                return
            } catch {
                guard session == revision else { return }
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .failed(error.localizedDescription)
                }
            }
        }

        if succeeded > 0 {
            let noun = succeeded == 1 ? "photo" : "photos"
            bannerMessage = "Uploaded \(succeeded) \(noun) to \"\(targetAlbum)\"."
        }
    }

    private func recordRecentUpload(album: String, filename: String) {
        recentUploads.insert(RecentUploadRecord(album: album, filename: filename), at: 0)
        if recentUploads.count > 20 {
            recentUploads = Array(recentUploads.prefix(20))
        }
        if let key = recentUploadsKey, let encoded = try? JSONEncoder().encode(recentUploads) {
            defaults.set(encoded, forKey: key)
        }
    }

    private static func filenameStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd HHmmss"
        return f.string(from: Date())
    }
}
