import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var updates: UpdateChecker
    @State private var showDiagnostics = false

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                stagingSection
                compatibilitySection
                updateSection
                aboutSection
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showDiagnostics) { DiagnosticsSheet() }
        }
    }

    private var accountSection: some View {
        Section("Apple ID") {
            if state.account.signedIn {
                LabeledContent("Account", value: state.account.displayName)
                Toggle("Stay signed in", isOn: Binding(
                    get: { state.saveLogin },
                    set: { state.setSaveLogin($0) }))
                Button(role: .destructive) { Task { await state.logout() } } label: { Text("Sign out") }
            } else {
                Button { state.showSignIn = true } label: { Label("Sign in with Apple ID", systemImage: "person.crop.circle") }
            }
        }
    }

    private var stagingSection: some View {
        Section {
            LabeledContent("Mode") {
                Text(state.staging.mode.title)
                    .foregroundStyle(state.stagingAvailable ? Theme.good : Theme.bad)
            }
            if state.stagingAvailable {
                LabeledContent("Path", value: state.staging.path).font(.caption).lineLimit(1).truncationMode(.middle)
            }
            Button { Task { await state.resolveStaging() } } label: {
                if state.isResolvingStaging { ProgressView() } else { Label("Re-resolve staging", systemImage: "arrow.clockwise") }
            }
            Button { showDiagnostics = true } label: { Label("Diagnostics log", systemImage: "terminal") }
        } header: {
            Text("FairPlay staging")
        } footer: {
            Text("SnoopPeel decrypts in userland (no jailbreak): hotd0g stages the app in a shared App Group where fairplayd will run the FairPlay unwrap. If this shows Unavailable, decryption can't run on this iOS build.")
        }
    }

    private var compatibilitySection: some View {
        Section {
            Toggle("CloudKit fix (NoCloudKit)", isOn: Binding(
                get: { state.cloudKitFix },
                set: { state.setCloudKitFix($0) }))
        } header: {
            Text("Compatibility")
        } footer: {
            Text("Apps that use CloudKit crash once re-signed without iCloud entitlements. When on, SnoopPeel adds the NoCloudKit dylib to each decrypted app so it falls back to a local store. If it can't be linked into the binary, the dylib is still placed in the app's Frameworks for LiveContainer or your signer to inject.")
        }
    }

    private var updateSection: some View {
        Section("Updates") {
            Button { Task { await updates.check() } } label: {
                HStack {
                    Label("Check for updates", systemImage: "arrow.down.circle")
                    Spacer()
                    switch updates.phase {
                    case .checking: ProgressView()
                    case .upToDate(let v): Text("v\(v)").foregroundStyle(.secondary).font(.caption)
                    case .available(let v, _): Text("v\(v) ready").foregroundStyle(Theme.accent).font(.caption)
                    case .failed(let m): Text(m).foregroundStyle(Theme.bad).font(.caption2).lineLimit(1)
                    case .idle: EmptyView()
                    }
                }
            }
            if case let .available(_, url) = updates.phase {
                Link(destination: url) { Label("Open release on GitHub", systemImage: "arrow.up.forward.square") }
            }
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: updates.currentVersion)
            Link(destination: URL(string: "https://github.com/\(UpdateChecker.repo)")!) {
                Label("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        } header: {
            Text("About")
        } footer: {
            Text("SnoopPeel decrypts iPhone apps you own, on-device. Only use it on apps your Apple ID is licensed for. GPL-3.0; built on FairPlayCore, hotd0g, ipatool, Unicorn and ZIPFoundation.")
        }
    }
}

struct DiagnosticsSheet: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(state.diagnostics.joined(separator: "\n"))
                    .font(.caption2.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding()
            }
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: state.diagnostics.joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }
                }
            }
        }
    }
}
