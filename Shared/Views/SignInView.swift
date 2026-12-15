import SwiftUI

struct SignInView: View {
    @Bindable var store: UploaderStore
    var compact: Bool = false
    @State private var showServerField: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(compact ? .title2 : .largeTitle)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Galleria Uploader")
                            .font(compact ? .headline : .title2.bold())
                        Text(store.siteHostLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Sign in with your Galleria account to upload photos directly to your albums.")
                    .font(compact ? .caption : .subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 10) {
                TextField("Email or Username", text: $store.usernameInput)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    #endif

                SecureField("Password", text: $store.passwordInput)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .onSubmit { Task { await store.signIn() } }

                if store.needsMFA {
                    TextField("6-Digit MFA Code or Backup Code", text: $store.mfaInput)
                        .textFieldStyle(.roundedBorder)
                        .textContentType(.oneTimeCode)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .onSubmit { Task { await store.signIn() } }
                }

                Toggle("Stay signed in (Keychain)", isOn: $store.rememberCredentials)
                    .font(.caption)
                    .toggleStyle(.switch)

                DisclosureGroup("Server URL", isExpanded: $showServerField) {
                    TextField("https://cmgarcia.com", text: $store.baseURLString)
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        #endif
                        .padding(.top, 4)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let banner = store.bannerMessage {
                Label(banner, systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let error = store.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Task { await store.signIn() }
            } label: {
                HStack {
                    if store.isSigningIn {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(store.needsMFA ? "Verify & Sign In" : "Sign In to \(store.siteHostLabel)")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isSigningIn || store.usernameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.passwordInput.isEmpty)
        }
        .padding(compact ? 16 : 24)
    }
}
