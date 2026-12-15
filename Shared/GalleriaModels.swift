import Foundation

struct GalleriaUser: Codable, Equatable, Sendable {
    let id: Int?
    let email: String?
    let name: String?
    let role: String?

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return email ?? "Signed In"
    }
}

struct GalleriaAuthMethods: Codable, Equatable, Sendable {
    let google: Bool?
    let passkey: Bool?
    let password: Bool?
}

struct AuthStatusResponse: Codable, Equatable, Sendable {
    let authenticated: Bool
    let user: GalleriaUser?
    let availableAuthMethods: GalleriaAuthMethods?
}

struct LoginResponse: Codable, Equatable, Sendable {
    let success: Bool?
    let user: GalleriaUser?
    let requiresMFA: Bool?
    let message: String?
    let error: String?
}

struct GalleriaAlbum: Codable, Identifiable, Equatable, Hashable, Sendable {
    let name: String
    let published: Bool?
    let showOnHomepage: Bool?
    let downloadsEnabled: Bool?
    let folderId: Int?

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case published
        case showOnHomepage = "show_on_homepage"
        case downloadsEnabled = "downloads_enabled"
        case folderId = "folder_id"
    }

    init(name: String, published: Bool? = true, showOnHomepage: Bool? = nil, downloadsEnabled: Bool? = nil, folderId: Int? = nil) {
        self.name = name
        self.published = published
        self.showOnHomepage = showOnHomepage
        self.downloadsEnabled = downloadsEnabled
        self.folderId = folderId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        published = Self.decodeFlexibleBool(from: container, forKey: .published)
        showOnHomepage = Self.decodeFlexibleBool(from: container, forKey: .showOnHomepage)
        downloadsEnabled = Self.decodeFlexibleBool(from: container, forKey: .downloadsEnabled)
        folderId = try container.decodeIfPresent(Int.self, forKey: .folderId)
    }

    private static func decodeFlexibleBool(from container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Bool? {
        if let value = try? container.decodeIfPresent(Bool.self, forKey: key) {
            return value
        }
        if let intValue = try? container.decodeIfPresent(Int.self, forKey: key) {
            return intValue != 0
        }
        return nil
    }
}

struct AlbumsResponse: Codable, Equatable, Sendable {
    let albums: [GalleriaAlbum]
}

struct UploadResponse: Codable, Equatable, Sendable {
    let success: Bool?
    let filename: String?
    let mediaType: String?
    let error: String?
}

struct APIErrorResponse: Codable, Equatable, Sendable {
    let error: String?
    let message: String?
}

enum UploadItemStatus: Equatable, Sendable {
    case queued
    case uploading(Double)
    case uploaded(String)
    case failed(String)

    var isUploading: Bool {
        if case .uploading = self { return true }
        return false
    }

    var isCompleted: Bool {
        if case .uploaded = self { return true }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

struct PendingPhoto: Identifiable, Equatable, Sendable {
    let id: UUID
    let filename: String
    let mimeType: String
    let data: Data
    let thumbnailData: Data?
    var status: UploadItemStatus

    init(
        id: UUID = UUID(),
        filename: String,
        mimeType: String,
        data: Data,
        thumbnailData: Data?,
        status: UploadItemStatus = .queued
    ) {
        self.id = id
        self.filename = filename
        self.mimeType = mimeType
        self.data = data
        self.thumbnailData = thumbnailData
        self.status = status
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }
}

struct RecentUploadRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let album: String
    let filename: String
    let uploadedAt: Date

    init(id: UUID = UUID(), album: String, filename: String, uploadedAt: Date = Date()) {
        self.id = id
        self.album = album
        self.filename = filename
        self.uploadedAt = uploadedAt
    }
}
