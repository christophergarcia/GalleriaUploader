import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct IOSUploaderView: View {
    @Bindable var store: UploaderStore
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme

    private let deepGreen = Color(red: 0.04, green: 0.33, blue: 0.16)
    private var actionTint: Color { scheme == .dark ? .mint : deepGreen }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showingFileImporter = false
    @State private var showingNewAlbumAlert = false
    @State private var newAlbumName = ""
    @State private var showingAccountSheet = false

    var body: some View {
        NavigationStack {
            Group {
                switch store.connectionState {
                case .checking:
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Connecting to \(store.siteHostLabel)…")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                case .signedOut:
                    ScrollView {
                        SignInView(store: store, compact: false)
                            .frame(maxWidth: 460)
                            .frame(maxWidth: .infinity)
                    }

                case .signedIn:
                    signedInContent
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .tint(actionTint)
            .navigationTitle("Galleria")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        openURL(store.resolvedBaseURL)
                    } label: {
                        Image(systemName: "safari")
                    }
                    .accessibilityLabel("Open \(store.siteHostLabel)")
                }
                if store.connectionState.isSignedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingAccountSheet = true
                        } label: {
                            Image(systemName: "person.crop.circle")
                        }
                        .accessibilityLabel("Account and settings")
                    }
                }
            }
            .onChange(of: pickerItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                let captured = newItems
                pickerItems = []
                Task { await store.enqueuePickerItems(captured) }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    Task { await store.enqueueFileURLs(urls) }
                }
            }
            .alert("New Album", isPresented: $showingNewAlbumAlert) {
                TextField("Album name", text: $newAlbumName)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let name = newAlbumName
                    newAlbumName = ""
                    Task { _ = await store.createAlbum(named: name) }
                }
            } message: {
                Text("Use letters, numbers, spaces, hyphens, or underscores.")
            }
            .sheet(isPresented: $showingAccountSheet) {
                accountSheet
            }
        }
    }

    @ViewBuilder
    private var signedInContent: some View {
        let isWide = horizontalSizeClass == .regular
        VStack(spacing: 0) {
            ScrollView {
                Group {
                    if isWide {
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 16) {
                                statusMessages
                                albumCard
                                addPhotosCard
                                uploadActionButton
                            }
                            .frame(maxWidth: .infinity)

                            VStack(spacing: 16) {
                                queueCard
                                if !store.recentUploads.isEmpty {
                                    recentUploadsCard
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: 16) {
                            statusMessages
                            albumCard
                            addPhotosCard
                            queueCard
                            if !store.recentUploads.isEmpty {
                                recentUploadsCard
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                await store.refreshAlbums()
            }
            if !isWide {
                VStack(spacing: 0) {
                    Divider()
                    uploadActionButton
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.bar)
                }
            }
        }
    }

    @ViewBuilder
    private var statusMessages: some View {
        if let banner = store.bannerMessage {
            Label(banner, systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if let error = store.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var albumCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Target Album", systemImage: "folder.fill")
                    .font(.headline)
                Spacer()
                Button {
                    newAlbumName = ""
                    showingNewAlbumAlert = true
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if store.albums.isEmpty {
                HStack {
                    if store.isLoadingAlbums {
                        ProgressView().controlSize(.small)
                        Text("Loading albums from \(store.siteHostLabel)…")
                    } else {
                        Text("No albums found. Create one above to upload photos.")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
            } else {
                Picker("Album", selection: $store.selectedAlbum) {
                    ForEach(store.albums) { album in
                        Text(album.published == false ? "\(album.name) (Unpublished)" : album.name)
                            .tag(album.name)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("AlbumPicker")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var addPhotosCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Photos")
                .font(.headline)

            PhotosPicker(
                selection: $pickerItems,
                matching: .images,
                photoLibrary: .shared()
            ) {
                Label("Choose from Photo Library", systemImage: "photo.on.rectangle.angled")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent).tint(deepGreen).foregroundStyle(.white)

            Button {
                showingFileImporter = true
            } label: {
                Label("Import from Files", systemImage: "folder")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)

            if store.isImportingPhotos {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Preparing photos for Galleria…")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            } else {
                Text("HEIC photos are automatically converted to high-quality JPEG with EXIF preserved.")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Upload Queue (\(store.queue.count))")
                    .font(.headline)
                Spacer()
                if store.completedCount > 0 {
                    Button { store.clearCompleted() } label: {
                        Text("Clear completed").font(.subheadline)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
            }

            if store.queue.isEmpty {
                ContentUnavailableView(
                    "No Photos Queued",
                    systemImage: "photo.stack",
                    description: Text("Pick photos from your library or Files to upload them to \(store.siteHostLabel).")
                )
                .frame(minHeight: 160)
            } else {
                ForEach(store.queue) { item in
                    QueueItemRow(item: item) {
                        store.removeItem(item.id)
                    }
                    if item.id != store.queue.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var recentUploadsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Recent Uploads")
                .font(.headline)
            ForEach(store.recentUploads.prefix(8)) { record in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.filename)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("\(record.album) · \(record.uploadedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    Spacer()
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var uploadActionButton: some View {
        Button {
            Task { await store.uploadQueuedPhotos() }
        } label: {
            HStack(spacing: 8) {
                if store.isUploading {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "icloud.and.arrow.up.fill")
                }
                Text(uploadButtonTitle)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .buttonStyle(.borderedProminent).tint(deepGreen).foregroundStyle(.white)
        .disabled(store.isUploading || store.uploadableCount == 0 || store.selectedAlbum.isEmpty)
    }

    private var uploadButtonTitle: String {
        if store.isUploading {
            let pct = Int((store.overallProgress ?? 0) * 100)
            return "Uploading… \(pct)%"
        }
        let count = store.uploadableCount
        guard count > 0 else { return "No photos ready to upload" }
        let noun = count == 1 ? "Photo" : "Photos"
        if !store.selectedAlbum.isEmpty {
            return "Upload \(count) \(noun) to \(store.selectedAlbum)"
        }
        return "Choose an album to upload"
    }

    private var accountSheet: some View {
        NavigationStack {
            Form {
                Section("Connected Site") {
                    LabeledContent("URL", value: store.resolvedBaseURL.absoluteString)
                    if let user = store.connectionState.user {
                        LabeledContent("Account", value: user.displayName)
                        if let role = user.role {
                            LabeledContent("Role", value: role.capitalized)
                        }
                    }
                    Button("Open \(store.siteHostLabel) in browser", systemImage: "globe") {
                        openURL(store.resolvedBaseURL)
                    }
                }
                Section {
                    Button("Sign Out", role: .destructive) {
                        showingAccountSheet = false
                        Task { await store.signOut() }
                    }
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingAccountSheet = false }
                }
            }
        }
    }
}
