import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarPopoverView: View {
    @Bindable var store: UploaderStore
    @Environment(\.openURL) private var openURL
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isDropTargeted = false
    @State private var showingNewAlbum = false
    @State private var newAlbumName = ""
    @State private var isCreatingAlbum = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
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
                .padding(32)

            case .signedOut:
                ScrollView {
                    SignInView(store: store, compact: true)
                }

            case .signedIn:
                uploaderBody
            }
        }
        .frame(width: 380, height: 530)
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let captured = newItems
            pickerItems = []
            Task { await store.enqueuePickerItems(captured) }
        }
        .sheet(isPresented: $showingNewAlbum) {
            newAlbumSheet
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(store.connectionState.isSignedIn ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text("Galleria Uploader")
                    .font(.headline)
                Text(store.connectionState.user.map { "\(store.siteHostLabel) · \($0.displayName)" } ?? store.siteHostLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button("Open \(store.siteHostLabel)", systemImage: "safari") {
                    openURL(store.resolvedBaseURL)
                }
                if store.connectionState.isSignedIn {
                    Button("Refresh Albums", systemImage: "arrow.clockwise") {
                        Task { await store.refreshAlbums() }
                    }
                    Divider()
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right") {
                        Task { await store.signOut() }
                    }
                }
                Divider()
                Button("Quit Galleria Uploader", systemImage: "power") {
                    NSApplication.shared.terminate(nil)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Account and settings")
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var uploaderBody: some View {
        VStack(spacing: 0) {
            // Album selector bar
            HStack(spacing: 8) {
                Text("Album")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if store.albums.isEmpty {
                    Text(store.isLoadingAlbums ? "Loading…" : "No albums yet")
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
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            // Dropzone & file pickers
            VStack(spacing: 10) {
                Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "photo.badge.plus")
                    .font(.system(size: 26))
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)

                Text(isDropTargeted ? "Drop photos to queue" : "Drop photos here to upload")
                    .font(.subheadline.weight(.medium))

                HStack(spacing: 8) {
                    Button("Choose Files…") {
                        openFilePanel()
                    }
                    .controlSize(.small)

                    PhotosPicker(
                        selection: $pickerItems,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        Text("Photo Library")
                    }
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                        style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                    )
            }
            .padding(.horizontal, 14)
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers)
            }

            if store.isImportingPhotos {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Preparing photos…").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }

            if let banner = store.bannerMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(banner).font(.caption).lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            if let error = store.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
            }

            // Queue list or recent uploads
            ScrollView {
                if !store.queue.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Queue (\(store.queue.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if store.completedCount > 0 {
                                Button("Clear Done") { store.clearCompleted() }
                                    .buttonStyle(.plain)
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        ForEach(store.queue) { item in
                            QueueItemRow(item: item) {
                                store.removeItem(item.id)
                            }
                            if item.id != store.queue.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(14)
                } else if !store.recentUploads.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recent Uploads")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(store.recentUploads.prefix(6)) { record in
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(record.filename)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text("\(record.album) · \(record.uploadedAt.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(14)
                } else {
                    Text("JPG, PNG, GIF, or HEIC (auto-converted to JPEG with EXIF preserved).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
            }
            .frame(maxHeight: .infinity)

            Divider()

            // Primary Upload footer
            HStack(spacing: 10) {
                Button {
                    Task { await store.uploadQueuedPhotos() }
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
                    .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isUploading || store.uploadableCount == 0 || store.selectedAlbum.isEmpty)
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
        if count == 0 {
            return "Select Photos to Upload"
        }
        let noun = count == 1 ? "Photo" : "Photos"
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

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "Add to Queue"
        if panel.runModal() == .OK {
            let urls = panel.urls
            Task { await store.enqueueFileURLs(urls) }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else {
                        resolvedURL = nil
                    }
                    if let url = resolvedURL {
                        Task { @MainActor in
                            await store.enqueueFileURLs([url])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data {
                        Task { @MainActor in
                            await store.enqueueRawImageData(data)
                        }
                    }
                }
            }
        }
        return accepted
    }
}
