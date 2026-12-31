import SwiftUI

struct StoreView: View {
    @EnvironmentObject private var state: AppState
    @State private var mode = 0           // 0 = owned, 1 = search
    @State private var query = ""
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                if !state.account.signedIn {
                    signedOut
                } else {
                    VStack(spacing: 0) {
                        Picker("", selection: $mode) {
                            Text("You own").tag(0)
                            Text("Search").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .padding()
                        if mode == 0 { ownedList } else { searchList }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Store")
            .task(id: state.account.signedIn) { if state.account.signedIn { await state.loadOwnedApps() } }
        }
    }

    private var signedOut: some View {
        VStack(spacing: 16) {
            EmptyHint(systemImage: "person.crop.circle.badge.questionmark",
                      title: "Sign in to your Apple ID",
                      message: "SnoopPeel can only decrypt apps your Apple ID owns. Sign in to list your purchases or search the store.")
            Button("Sign in") { state.showSignIn = true }
                .buttonStyle(PrimaryButton(enabled: true)).padding(.horizontal, 40)
        }
    }

    // MARK: - Owned

    private var ownedList: some View {
        List {
            if state.isLoadingOwned && state.ownedApps.isEmpty {
                HStack { Spacer(); ProgressView("Loading your purchases…"); Spacer() }
                    .listRowBackground(Color.clear)
            } else if let error = state.ownedError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.bad)
            } else if state.ownedApps.isEmpty {
                EmptyHint(systemImage: "bag", title: "No purchases found",
                          message: "This Apple ID has no downloadable iPhone apps in its history.")
                    .listRowBackground(Color.clear)
            } else {
                if !state.paidOwned.isEmpty {
                    Section("Paid (\(state.paidOwned.count))") {
                        ForEach(state.paidOwned) { row($0) }
                    }
                }
                Section("Free (\(state.freeOwned.count))") {
                    ForEach(state.freeOwned) { row($0) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await state.loadOwnedApps(force: true) }
    }

    private func row(_ app: OwnedApp) -> some View {
        AppRow(title: app.name, subtitle: app.subtitle, systemImage: "app.fill",
               tint: app.isPaid ? Theme.warn : Theme.accent) {
            decryptButton(app.asStoreApp)
        }
    }

    // MARK: - Search

    private var searchList: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search the App Store", text: $query)
                    .textInputAutocapitalization(.never)
                    .onChange(of: query) { _ in scheduleSearch() }
                    .onSubmit { scheduleSearch(immediate: true) }
                if !query.isEmpty { Button { query = ""; state.searchResults = [] } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary) }
            }
            .padding(10)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)

            List {
                if state.isSearching {
                    HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
                } else if let error = state.searchError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.bad)
                } else {
                    ForEach(state.searchResults) { app in
                        AppRow(title: app.name, subtitle: app.subtitle, systemImage: "app") {
                            decryptButton(app)
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let term = query
        searchTask = Task {
            if !immediate { try? await Task.sleep(nanoseconds: 350_000_000) }
            if Task.isCancelled { return }
            await state.search(term)
        }
    }

    // MARK: - Decrypt button

    @ViewBuilder private func decryptButton(_ app: StoreApp) -> some View {
        let queued = state.jobs.contains { $0.bundleID == app.bundleID && !$0.isTerminal }
        Button {
            state.enqueue(app: app)
        } label: {
            Image(systemName: queued ? "hourglass" : "lock.open")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(queued ? Color.gray : Theme.accent))
        }
        .disabled(queued || !state.stagingAvailable)
        .buttonStyle(.plain)
    }
}
