import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        NavigationStack {
            Group {
                if state.library.isEmpty {
                    EmptyHint(systemImage: "square.stack.3d.up.slash",
                              title: "No decrypted IPAs yet",
                              message: "Decrypted apps are saved here and in Files → On My iPhone → SnoopPeel → Decrypted.")
                } else {
                    List {
                        Section {
                            ForEach(state.library) { item in
                                AppRow(title: item.filename,
                                       subtitle: "\(item.bytes.byteCountText) · \(item.modified.relativeText)",
                                       systemImage: "doc.zipper", tint: Theme.good) {
                                    ShareLink(item: item.url) { Image(systemName: "square.and.arrow.up") }
                                }
                                .swipeActions {
                                    Button(role: .destructive) { delete(item) } label: { Label("Delete", systemImage: "trash") }
                                }
                            }
                        } footer: {
                            Text("\(state.library.count) file(s) · \(Library.totalBytes(state.library).byteCountText). Sign unsigned IPAs with Feather / AltStore / SideStore before installing, or open in LiveContainer.")
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Library")
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button { state.refreshLibrary() } label: { Image(systemName: "arrow.clockwise") }
            } }
        }
    }

    private func delete(_ item: LibraryItem) {
        do { try Library.delete(item); state.refreshLibrary() }
        catch { state.banner = "Could not delete: \(error.localizedDescription)" }
    }
}
