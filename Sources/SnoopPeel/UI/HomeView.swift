import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @Binding var tab: Int
    @EnvironmentObject private var state: AppState
    @State private var importing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gap) {
                    statusCard
                    actionsCard
                    if !state.jobs.isEmpty { queueSection }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("SnoopPeel")
            .fileImporter(isPresented: $importing, allowedContentTypes: ipaTypes, allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { importLocal(urls) }
            }
        }
    }

    // MARK: - Status

    private var statusCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Apple ID", systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if state.account.signedIn {
                        Pill(text: "Signed in", color: Theme.good)
                    } else {
                        Button("Sign in") { state.showSignIn = true }.font(.subheadline.weight(.semibold))
                    }
                }
                if state.account.signedIn {
                    Text(state.account.displayName).font(.footnote).foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Label("FairPlay staging", systemImage: "externaldrive.connected.to.line.below")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Pill(text: state.staging.mode.title,
                         color: state.stagingAvailable ? Theme.good : Theme.bad)
                }
                Text(state.stagingAvailable ? "Userland decrypt ready — no jailbreak needed."
                                            : state.staging.detail)
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Actions

    private var actionsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Decrypt an app").font(.headline)
                Text("Pick an app you own from the Store tab, or decrypt an encrypted IPA you already have in Files.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { tab = 1 } label: { Label("Browse apps you own", systemImage: "bag") }
                    .buttonStyle(PrimaryButton(enabled: true))
                Button { importing = true } label: {
                    Label("Choose IPA from Files", systemImage: "folder")
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    // MARK: - Queue

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack {
                Text("Queue").font(.headline)
                Spacer()
                let active = state.jobs.filter(\.isActive).count
                if active > 0 { Pill(text: "\(active) running") }
            }
            ForEach(state.jobs.reversed()) { job in
                JobCard(job: job)
            }
        }
    }

    private var ipaTypes: [UTType] {
        [UTType(filenameExtension: "ipa") ?? .data, .data]
    }

    private func importLocal(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("import-\(UUID().uuidString).ipa")
            do {
                try? FileManager.default.removeItem(at: temp)
                try FileManager.default.copyItem(at: url, to: temp)
                let title = url.deletingPathExtension().lastPathComponent
                state.enqueueLocal(ipaURL: temp, title: title)
            } catch {
                state.banner = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
    }
}

/// One job in the queue — progress, log tail, and result actions.
struct JobCard: View {
    @EnvironmentObject private var state: AppState
    let job: DecryptJob
    @State private var showLog = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(job.title).font(.body.weight(.semibold)).lineLimit(1)
                        Text(job.stageTitle).font(.caption).foregroundStyle(stageColor)
                    }
                    Spacer()
                    trailing
                }
                if job.isActive {
                    ProgressView(value: job.progress).tint(Theme.accent)
                    Text(job.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if job.stage == .done {
                    Text(job.detail).font(.caption).foregroundStyle(.secondary)
                    resultActions
                }
                if let error = job.error {
                    Text(error).font(.caption).foregroundStyle(Theme.bad)
                }
                if state.activeJobID == job.id && !state.jobLog.isEmpty {
                    DisclosureGroup(isExpanded: $showLog) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.jobLog.suffix(8).enumerated()), id: \.offset) { _, line in
                                Text(line.text).font(.caption2.monospaced())
                                    .foregroundStyle(color(for: line.kind))
                            }
                        }
                    } label: { Text("Log").font(.caption.weight(.semibold)) }
                }
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        switch job.stage {
        case .queued, .downloading, .decrypting, .saving:
            Button { state.cancelJob(job.id) } label: { Image(systemName: "stop.circle") }
                .foregroundStyle(.secondary)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.good)
        case .failed:
            Button { state.removeJob(job.id) } label: { Image(systemName: "xmark.circle") }
                .foregroundStyle(Theme.bad)
        case .cancelled:
            Button { state.removeJob(job.id) } label: { Image(systemName: "xmark.circle") }
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var resultActions: some View {
        if let item = state.completed[job.id] {
            HStack {
                ShareLink(item: item.url) { Label("Share IPA", systemImage: "square.and.arrow.up") }
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button { state.removeJob(job.id) } label: { Text("Clear").font(.subheadline) }
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var stageColor: Color {
        switch job.stage {
        case .done: return Theme.good
        case .failed: return Theme.bad
        case .cancelled: return .secondary
        default: return Theme.accent
        }
    }

    private func color(for kind: DecryptLogLine.Kind) -> Color {
        switch kind {
        case .ok: return Theme.good
        case .warn: return Theme.warn
        case .fail: return Theme.bad
        default: return .secondary
        }
    }
}
