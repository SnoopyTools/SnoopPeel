import SwiftUI

struct RootView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var updates: UpdateChecker
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Decrypt", systemImage: "lock.open") }.tag(0)
            StoreView()
                .tabItem { Label("Store", systemImage: "bag") }.tag(1)
            LibraryView()
                .tabItem { Label("Library", systemImage: "square.stack.3d.up") }.tag(2)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .overlay(alignment: .top) { updateBanner }
        .overlay(alignment: .bottom) { errorBanner }
        .sheet(isPresented: $state.showSignIn) { SignInSheet() }
        .animation(.spring(duration: 0.3), value: state.banner)
    }

    @ViewBuilder private var updateBanner: some View {
        if case let .available(version, url) = updates.phase {
            Link(destination: url) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("SnoopPeel \(version) is available").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Get").font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.25)))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.white)
                .padding(.horizontal).padding(.top, 6)
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder private var errorBanner: some View {
        if let banner = state.banner {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(banner).font(.subheadline).lineLimit(3)
                Spacer()
                Button { state.banner = nil } label: { Image(systemName: "xmark") }
            }
            .padding(14)
            .background(Theme.bad.opacity(0.95), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .foregroundStyle(.white)
            .padding(.horizontal).padding(.bottom, 54)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
