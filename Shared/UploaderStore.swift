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

    private enum DefaultsKey {
        static let baseURL = "galleria.baseURL"
        static let selectedAlbum = "galleria.selectedAlbum"
        static let recentUploads = "galleria.recentUploads"
        static let savedUsername = "galleria.savedUsername"
    }

    private enum KeychainAccount {
        static let password = "galleria.password"
    }

    let client: GalleriaClient
    private let defaults: UserDefaults

    var baseURLString: String {
        didSet { defaults.set(baseURLString, forKey: DefaultsKey.baseURL) }
    }
    var connectionState: ConnectionState = .checking
    var albums: [GalleriaAlbum] = []
    var selectedAlbum: String = "" {
        didSet { defaults.set(selectedAlbum, forKey: DefaultsKey.selectedAlbum) }
    }
    var queue: [PendingPhoto] = []
    var recentUploads: [RecentUploadRecord] = []

    var usernameInput: String = ""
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

    init(client: GalleriaClient = GalleriaClient(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        self.baseURLString = defaults.string(forKey: DefaultsKey.baseURL) ?? GalleriaClient.defaultBaseURLString
        self.selectedAlbum = defaults.string(forKey: DefaultsKey.selectedAlbum) ?? ""
        self.usernameInput = defaults.string(forKey: DefaultsKey.savedUsername) ?? ""
        if let rawRecent = defaults.data(forKey: DefaultsKey.recentUploads),
           let decoded = try? JSONDecoder().decode([RecentUploadRecord].self, from: rawRecent) {
            self.recentUploads = decoded
        }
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
        errorMessage = nil
        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let status = try await client.checkAuthStatus(baseURL: baseURL)
            if status.authenticated {
                let user = status.user ?? GalleriaUser(id: nil, email: usernameInput, name: usernameInput, role: nil)
                connectionState = .signedIn(user)
                await refreshAlbums()
                return
            }

            // Try silent re-login if credentials were saved in Keychain.
            let savedUser = defaults.string(forKey: DefaultsKey.savedUsername) ?? ""
            if !savedUser.isEmpty, let savedPass = KeychainStore.read(account: KeychainAccount.password), !savedPass.isEmpty {
                do {
                    let user = try await client.login(baseURL: baseURL, username: savedUser, password: savedPass)
                    connectionState = .signedIn(user)
                    await refreshAlbums()
                    return
                } catch GalleriaClientError.requiresMFA(let msg) {
                    usernameInput = savedUser
                    passwordInput = savedPass
                    needsMFA = true
                    bannerMessage = msg
                } catch {
                    // Fall through to normal sign-in screen.
                }
            }
            connectionState = .signedOut
        } catch {
            connectionState = .signedOut
            errorMessage = error.localizedDescription
        }
    }

    func signIn() async {
        errorMessage = nil
        bannerMessage = nil
        let userText = usernameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userText.isEmpty, !passwordInput.isEmpty else {
            errorMessage = "Enter your username/email and password."
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }

        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let user = try await client.login(
                baseURL: baseURL,
                username: userText,
                password: passwordInput,
                mfaToken: needsMFA ? mfaInput : nil
            )
            defaults.set(userText, forKey: DefaultsKey.savedUsername)
            if rememberCredentials {
                KeychainStore.save(value: passwordInput, account: KeychainAccount.password)
            } else {
                KeychainStore.delete(account: KeychainAccount.password)
            }
            passwordInput = ""
            mfaInput = ""
            needsMFA = false
            connectionState = .signedIn(user)
            await refreshAlbums()
        } catch GalleriaClientError.requiresMFA(let msg) {
            needsMFA = true
            bannerMessage = msg
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        let baseURL = resolvedBaseURL
        await client.logout(baseURL: baseURL)
        KeychainStore.delete(account: KeychainAccount.password)
        albums = []
        queue = []
        passwordInput = ""
        mfaInput = ""
        needsMFA = false
        errorMessage = nil
        bannerMessage = nil
        connectionState = .signedOut
    }

    // MARK: - Albums

    func refreshAlbums() async {
        isLoadingAlbums = true
        defer { isLoadingAlbums = false }
        errorMessage = nil
        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let fetched = try await client.fetchAlbums(baseURL: baseURL)
            albums = fetched
            if !fetched.contains(where: { $0.name == selectedAlbum }) {
                selectedAlbum = fetched.first?.name ?? ""
            }
        } catch GalleriaClientError.unauthorized {
            connectionState = .signedOut
            errorMessage = GalleriaClientError.unauthorized.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createAlbum(named rawName: String) async -> Bool {
        errorMessage = nil
        do {
            let baseURL = try GalleriaClient.normalizedBaseURL(from: baseURLString)
            let created = try await client.createAlbum(baseURL: baseURL, name: rawName)
            await refreshAlbums()
            selectedAlbum = created
            bannerMessage = "Created album \"\(created)\" (unpublished until you publish it in Galleria)."
            return true
        } catch GalleriaClientError.unauthorized {
            connectionState = .signedOut
            errorMessage = GalleriaClientError.unauthorized.errorDescription
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Adding Photos

    func enqueueFileURLs(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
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

        if !failedNames.isEmpty {
            errorMessage = "Could not import: \(failedNames.joined(separator: ", "))"
        }
    }

    func enqueuePickerItems(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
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
        isImportingPhotos = true
        defer { isImportingPhotos = false }
        do {
            let normalized = try await Task.detached(priority: .userInitiated) {
                try ImageNormalizer.normalize(data: data, originalFilename: suggestedFilename)
            }.value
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
        guard !isUploading else { return }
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
        defer { isUploading = false }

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
                        guard let self, let idx = self.queue.firstIndex(where: { $0.id == id }) else { return }
                        if case .uploading = self.queue[idx].status {
                            self.queue[idx].status = .uploading(max(0.05, fraction))
                        }
                    }
                }
                let finalName = response.filename ?? item.filename
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .uploaded(finalName)
                }
                recordRecentUpload(album: targetAlbum, filename: finalName)
                succeeded += 1
            } catch GalleriaClientError.unauthorized {
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .queued
                }
                connectionState = .signedOut
                errorMessage = GalleriaClientError.unauthorized.errorDescription
                return
            } catch {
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
        if let encoded = try? JSONEncoder().encode(recentUploads) {
            defaults.set(encoded, forKey: DefaultsKey.recentUploads)
        }
    }

    private static func filenameStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd HHmmss"
        return f.string(from: Date())
    }
}
