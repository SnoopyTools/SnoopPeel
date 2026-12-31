import SwiftUI

struct SignInSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var email = CredentialStore.load()?.email ?? ""
    @State private var password = ""
    @State private var code = ""
    @State private var needs2FA = false
    @State private var stayedSignedIn = CredentialStore.isEnabled
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if state.sessionExpiredNeeds2FA {
                    Section {
                        Label("Your App Store session expired. Your Apple ID is remembered — just enter a new code.",
                              systemImage: "clock.arrow.circlepath")
                            .font(.footnote)
                    }
                }

                Section("Apple ID") {
                    TextField("Apple ID email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                }

                if needs2FA {
                    Section("Two-factor code") {
                        TextField("6-digit code", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                    }
                }

                Section {
                    Toggle("Stay signed in", isOn: $stayedSignedIn)
                } footer: {
                    Text("Saves your Apple ID in this device's Keychain so SnoopPeel can sign back in on its own when the App Store session expires. You'll only be asked for a 2FA code, not the whole login. Nothing leaves the device.")
                }

                if let error {
                    Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.bad).font(.footnote) }
                }

                Section {
                    Button { Task { await submit() } } label: {
                        if busy { ProgressView() } else { Text(needs2FA ? "Verify code" : "Sign in") }
                    }
                    .buttonStyle(PrimaryButton(enabled: canSubmit))
                    .disabled(!canSubmit || busy)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { needs2FA = state.sessionExpiredNeeds2FA }
    }

    private var canSubmit: Bool {
        guard !email.isEmpty, !password.isEmpty else { return false }
        return needs2FA ? code.count >= 4 : true
    }

    private func submit() async {
        busy = true; error = nil
        state.setSaveLogin(stayedSignedIn)
        do {
            let result = try await state.login(email: email, password: password, code: needs2FA ? code : nil)
            if result.requiresTwoFactor {
                needs2FA = true
            } else if result.isAuthenticated {
                dismiss()
                await state.loadOwnedApps(force: true)
            }
        } catch {
            self.error = error.displayMessage
        }
        busy = false
    }
}
