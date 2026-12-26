import SwiftUI

struct QueueItemRow: View {
    let item: PendingPhoto
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ThumbnailImageView(data: item.thumbnailData)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.08), lineWidth: 0.75)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.filename)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)

                switch item.status {
                case .queued:
                    Text("Ready · \(item.formattedSize)")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                case .uploading(let fraction):
                    VStack(alignment: .leading, spacing: 3) {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                        Text("Uploading \(Int(fraction * 100))% · \(item.formattedSize)")
                            .font(.caption2)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .uploaded(let serverName):
                    Label("Uploaded as \(serverName)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                case .failed(let reason):
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !item.status.isUploading {
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.primary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(item.filename)")
            }
        }
        .padding(.vertical, 4)
    }
}
