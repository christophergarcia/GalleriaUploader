import AppKit
import SwiftUI
import UniformTypeIdentifiers

@objc(ShareViewController)
final class ShareViewController: NSViewController {
    private let store = UploaderStore()

    override func loadView() {
        preferredContentSize = NSSize(width: 400, height: 500)
        let rootView = ShareExtensionView(
            store: store,
            onCancel: { [weak self] in self?.cancelShare() },
            onComplete: { [weak self] in self?.completeShare() }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: preferredContentSize)
        self.view = hostingView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { @MainActor in
            async let authTask: Void = store.bootstrap()
            async let importTask: Void = importSharedAttachments()
            _ = await (authTask, importTask)
        }
    }

    private func cancelShare() {
        extensionContext?.cancelRequest(
            withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        )
    }

    private func completeShare() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }

    @MainActor
    private func importSharedAttachments() async {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else { return }
        let providers = inputItems.compactMap(\.attachments).flatMap { $0 }
        guard !providers.isEmpty else { return }

        store.isImportingPhotos = true
        defer { store.isImportingPhotos = false }

        var importedAny = false
        var failedCount = 0

        for provider in providers {
            if let loaded = await loadAttachment(from: provider) {
                await store.enqueueRawImageData(loaded.data, suggestedFilename: loaded.filename)
                importedAny = true
            } else {
                failedCount += 1
            }
        }

        if !importedAny && failedCount > 0 {
            store.errorMessage = "Could not load shared photo data from the source app."
        } else if failedCount > 0 {
            store.errorMessage = "\(failedCount) shared item(s) could not be imported as images."
        }
    }

    private func loadAttachment(from provider: NSItemProvider) async -> (data: Data, filename: String?)? {
        // 1. Prefer file URL (Photos.app and Finder pass original or exported image files here)
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let loaded = await loadFileURLItem(from: provider, typeIdentifier: UTType.fileURL.identifier) {
            return loaded
        }

        // 2. Fall back to generic image item (URL, Data, or NSImage)
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let loaded = await loadImageItem(from: provider, typeIdentifier: UTType.image.identifier) {
            return loaded
        }

        return nil
    }

    private func loadFileURLItem(from provider: NSItemProvider, typeIdentifier: String) async -> (data: Data, filename: String?)? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                let url: URL?
                if let resolved = item as? URL {
                    url = resolved
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }

                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }

                if let data = try? Data(contentsOf: url) {
                    let name = url.lastPathComponent.isEmpty ? provider.suggestedName : url.lastPathComponent
                    continuation.resume(returning: (data, name))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadImageItem(from provider: NSItemProvider, typeIdentifier: String) async -> (data: Data, filename: String?)? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: typeIdentifier, options: nil) { item, _ in
                if let url = item as? URL {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        continuation.resume(returning: (data, url.lastPathComponent))
                        return
                    }
                } else if let data = item as? Data {
                    continuation.resume(returning: (data, provider.suggestedName))
                    return
                } else if let image = item as? NSImage, let tiff = image.tiffRepresentation {
                    continuation.resume(returning: (tiff, provider.suggestedName ?? "Photo.tiff"))
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }
}

struct ShareExtensionView: View {
    @Bindable var store: UploaderStore
    let onCancel: () -> Void
    let onComplete: () -> Void

    @State private var showingNewAlbum = false
    @State private var newAlbumName = ""
    @State private var isCreatingAlbum = false
    @State private var finishedAll = false

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "photo.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Share to Galleria")
                        .font(.headline)
                    Text(store.connectionState.user.map { "\(store.siteHostLabel) · \($0.displayName)" } ?? store.siteHostLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            switch store.connectionState {
            case .checking:
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Connecting to \(store.siteHostLabel)…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .signedOut:
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !store.queue.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.stack")
                                    .foregroundStyle(Color.accentColor)
                                Text("\(store.queue.count) shared photo\(store.queue.count == 1 ? "" : "s") ready after sign-in")
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                        }
                        SignInView(store: store, compact: true)
                    }
                }

            case .signedIn:
                signedInBody
            }
        }
        .frame(width: 400, height: 500)
        .sheet(isPresented: $showingNewAlbum) {
            newAlbumSheet
        }
    }

    private var signedInBody: some View {
        VStack(spacing: 0) {
            // Album selector
            HStack(spacing: 8) {
                Text("Album")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if store.albums.isEmpty {
                    Text(store.isLoadingAlbums ? "Loading albums…" : "No albums found")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Picker("Album", selection: $store.selectedAlbum) {
                        ForEach(store.albums) { album in
                            Text(album.published == false ? "\(album.name) (Unpublished)" : album.name)
                                .tag(album.name)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                Button {
                    newAlbumName = ""
                    showingNewAlbum = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("New Album")
                .help("New Album")

                Button {
                    Task { await store.refreshAlbums() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(store.isLoadingAlbums)
                .accessibilityLabel("Refresh Albums")
                .help("Refresh Albums")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if store.isImportingPhotos {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Preparing photos from Photos…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            }

            if let banner = store.bannerMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(banner).font(.caption).lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            if let error = store.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            ScrollView {
                if store.queue.isEmpty && !store.isImportingPhotos {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No images found in selection.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(36)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shared Photos (\(store.queue.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(store.queue) { item in
                            QueueItemRow(item: item) {
                                store.removeItem(item.id)
                            }
                            if item.id != store.queue.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            HStack(spacing: 10) {
                if finishedAll && store.uploadableCount == 0 {
                    Button("Done", action: onComplete)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .frame(maxWidth: .infinity)
                } else {
                    Button {
                        Task {
                            await store.uploadQueuedPhotos()
                            if !store.queue.isEmpty && store.uploadableCount == 0 && store.errorMessage == nil {
                                finishedAll = true
                                try? await Task.sleep(nanoseconds: 900_000_000)
                                onComplete()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if store.isUploading {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "icloud.and.arrow.up.fill")
                            }
                            Text(uploadButtonTitle)
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.isUploading || store.isImportingPhotos || store.uploadableCount == 0 || store.selectedAlbum.isEmpty)
                }
            }
            .padding(12)
        }
    }

    private var uploadButtonTitle: String {
        if store.isUploading {
            let pct = Int((store.overallProgress ?? 0) * 100)
            return "Uploading… \(pct)%"
        }
        let count = store.uploadableCount
        let noun = count == 1 ? "Photo" : "Photos"
        if !store.selectedAlbum.isEmpty {
            return "Upload \(count) \(noun) to \(store.selectedAlbum)"
        }
        return "Upload \(count) \(noun)"
    }

    private var newAlbumSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create Album")
                .font(.headline)
            TextField("Album name", text: $newAlbumName)
                .textFieldStyle(.roundedBorder)
            Text("Use letters, numbers, spaces, hyphens, or underscores.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { showingNewAlbum = false }
                Button("Create") {
                    isCreatingAlbum = true
                    Task {
                        let ok = await store.createAlbum(named: newAlbumName)
                        isCreatingAlbum = false
                        if ok { showingNewAlbum = false }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isCreatingAlbum || newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 300)
    }
}
