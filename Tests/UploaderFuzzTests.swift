import Foundation
import XCTest
@testable import GalleriaUploader

// SplitMix64, independent of the platform's random number distribution.
private struct Generator {
    var state: UInt64

    mutating func draw(_ limit: Int) -> Int {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Int((z ^ (z >> 31)) % UInt64(limit))
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[draw(values.count)]
    }
}

final class UploaderFuzzTests: XCTestCase {
    @MainActor
    func testSeededUploaderCases() async throws {
        let input = ProcessInfo.processInfo.environment["GALLERIA_FUZZ_SEED"] ?? ""
        let seed = try XCTUnwrap(UInt64(input.isEmpty ? "20261224" : input), "Expected a decimal UInt64 seed")
        print("Galleria fuzz seed=\(seed)")
        var random = Generator(state: seed)
        let suite = "GalleriaChecks.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GalleriaStubProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = GalleriaClient(session: session)
        let store = UploaderStore(client: client, defaults: defaults, keychain: nil)
        store.baseURLString = "https://gallery.invalid"
        let samples = (0..<12).map { index in
            PendingPhoto(
                id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index))),
                filename: "Photo \(index).jpg", mimeType: "image/jpeg",
                data: Data([0, UInt8(index), 255]), thumbnailData: nil
            )
        }

        let full = ProcessInfo.processInfo.environment["GALLERIA_FUZZ_FULL"] == "1"
        let queueCases = full ? 80_000 : 4_000
        let filenameCases = full ? 10_000 : 500
        let albumCases = full ? 9_750 : 475
        let recoveryCases = full ? 250 : 25

        for i in 0..<queueCases {
            let count = random.draw(samples.count + 1)
            let active = random.draw(count + 2)
            let progress = random.pick([0, 0.05, 0.5, 1, Double(random.draw(1001)) / 1000])
            var expected = Array(samples.prefix(count))
            var done = 0
            for index in expected.indices {
                if index == active {
                    expected[index].status = .uploading(progress)
                } else {
                    switch random.draw(3) {
                    case 0:
                        expected[index].status = .uploaded(expected[index].filename)
                        done += 1
                    case 1: expected[index].status = .failed("Retry")
                    default: break
                    }
                }
            }
            store.queue = expected
            store.isUploading = active < count
            // Accumulating fractional progress before completed items can round differently.
            let correctProgress = active < count
                ? abs((store.overallProgress ?? -1) - (Double(done) + progress) / Double(count)) < 1e-12
                : store.overallProgress == nil
            guard store.completedCount == done, store.queuedCount == count - done,
                  store.uploadableCount == count - done - (active < count ? 1 : 0),
                  correctProgress else {
                return XCTFail("seed=\(seed) queue=\(i) active=\(active) input=\(expected)")
            }

            let target = random.draw(samples.count)
            store.removeItem(samples[target].id)
            if target < count && target != active { expected.remove(at: target) }
            let clearAll = random.draw(2) == 0
            if clearAll {
                store.clearQueue()
                if active >= count { expected = [] }
            } else {
                store.clearCompleted()
                expected.removeAll { if case .uploaded = $0.status { return true }; return false }
            }
            guard store.queue == expected else {
                return XCTFail("seed=\(seed) queue=\(i) active=\(active) remove=\(target) clearAll=\(clearAll) expected=\(expected) got=\(store.queue)")
            }
        }

        for i in 0..<filenameCases {
            let stem = String(repeating: "a", count: random.pick([1, 78, 79, 80, 81, random.draw(100) + 1]))
            let separator = random.pick(["_", "-", ",", "   ", "&"])
            let suffix = "東京\(random.draw(1000))"
            let name = "📷\(stem)\(separator)\(suffix).HEIC"
            let (requested, ext) = random.pick([(".PNG", "png"), ("JPEG", "jpeg"), ("gif", "gif"), ("heic", "jpg"), ("", "jpg")])
            let full = stem + (separator == "&" ? " and " : " ") + suffix
            let expected = full.prefix(80).trimmingCharacters(in: .whitespaces) + "." + ext
            let actual = ImageNormalizer.sanitizeFilename(name, forcedExtension: requested)
            guard actual == expected else {
                return XCTFail("seed=\(seed) filename=\(i) input=\(name) forced=\(requested) expected=\(expected) got=\(actual)")
            }
        }

        let flags: [(String, Bool?)] = [("false", false), ("true", true), ("1", true), ("0", false), ("null", nil)]
        let decoder = JSONDecoder()
        for i in 0..<albumCases {
            let (published, expectedPublished) = random.pick(flags)
            let (home, expectedHome) = random.pick(flags)
            let (download, expectedDownload) = random.pick(flags)
            let folder = random.pick([0, 1, Int.max, random.draw(1_000_000)])
            let json = """
            {"name":"Album \(i)","published":\(published),"show_on_homepage":\(home),"downloads_enabled":\(download),"folder_id":\(folder)}
            """
            let expected = GalleriaAlbum(name: "Album \(i)", published: expectedPublished, showOnHomepage: expectedHome,
                                         downloadsEnabled: expectedDownload, folderId: folder)
            guard (try? decoder.decode(GalleriaAlbum.self, from: Data(json.utf8))) == expected else {
                return XCTFail("seed=\(seed) album=\(i) json=\(json)")
            }
        }

        let user = GalleriaUser(id: 1, email: nil, name: "Sample", role: nil)
        store.connectionState = .signedIn(user)
        let historyKey = try XCTUnwrap(store.recentUploadsKey)
        for i in 0..<recoveryCases {
            let corrupt = random.draw(5) == 0
            let history = (0..<random.pick([0, 1, 19, 20])).map {
                RecentUploadRecord(album: "Prior", filename: "Old \($0).jpg", uploadedAt: Date(timeIntervalSince1970: Double($0)))
            }
            let data = try corrupt ? Data("[{".utf8) : JSONEncoder().encode(history)
            defaults.set(data, forKey: historyKey)
            store.selectedAlbum = random.pick(["", "Missing", "Coast"])
            let loaded = UploaderStore(client: client, defaults: defaults, keychain: nil)
            loaded.connectionState = .signedIn(user)
            let prior = corrupt ? [] : history
            let context = "seed=\(seed) recovery=\(i) corrupt=\(corrupt) history=\(history.count) selection=\(store.selectedAlbum)"
            guard loaded.recentUploads == prior, loaded.selectedAlbum == store.selectedAlbum else {
                return XCTFail(context)
            }
            await loaded.refreshAlbums()
            guard loaded.selectedAlbum == (store.selectedAlbum == "Coast" ? "Coast" : "Bakersfield") else {
                return XCTFail(context)
            }
            loaded.selectedAlbum = "Coast"
            loaded.queue = Array(samples.prefix(1 + random.draw(samples.count)))
            var names: [String] = []
            for index in loaded.queue.indices {
                switch random.draw(3) {
                case 0: loaded.queue[index].status = .uploaded("Already sent")
                case 1:
                    loaded.queue[index].status = .failed("Retry")
                    names.append(loaded.queue[index].filename)
                default: names.append(loaded.queue[index].filename)
                }
            }
            await loaded.uploadQueuedPhotos()
            let restored = UploaderStore(client: client, defaults: defaults, keychain: nil)
            restored.connectionState = .signedIn(user)
            let expected = Array((names.reversed() + prior.map(\.filename)).prefix(20))
            guard restored.recentUploads.map(\.filename) == expected, restored.selectedAlbum == "Coast",
                  restored.recentUploads == loaded.recentUploads, !loaded.isUploading,
                  loaded.completedCount == loaded.queue.count else {
                return XCTFail("\(context) batch=\(names) expected=\(expected) got=\(restored.recentUploads.map(\.filename))")
            }
        }
        let total = queueCases + filenameCases + albumCases + recoveryCases
        print("Galleria passed \(total) cases seed=\(seed) (\(queueCases) queue, \(filenameCases) filename, \(albumCases) album, \(recoveryCases) recovery)")
    }
}
