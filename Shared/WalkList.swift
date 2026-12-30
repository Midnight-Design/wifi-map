import SurveyKit
import SwiftUI

/// Every walk of the current house: open, rename, share or delete.
struct WalkList: View {
    @ObservedObject var walk: Walk
    let open: (UUID) -> Void, close: () -> Void
    @State private var walks: [Survey]?
    @State private var naming: Survey?
    @State private var name = ""
    @State private var doomed: Survey?
    #if os(macOS)
    private let here = "this Mac", other = "the phone"
    #else
    private let here = "this phone", other = "the Mac"
    #endif

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Walks").font(.title2.bold()); Spacer(); Button("Done", action: close).keyboardShortcut(.cancelAction) }.padding(20)
            if let walks {
                if walks.isEmpty { Text("No walks of this house yet.").foregroundStyle(.secondary).frame(maxHeight: .infinity) }
                else { List(walks, id: \.id) { row($0) }.listStyle(.plain) }
            } else { ProgressView().frame(maxHeight: .infinity) }
        }
        .task { reload() }
        .alert("Rename walk", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { s in
            TextField("Name", text: $name)
            Button("Save") { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { walk.rename(s.id, to: n); reload() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \(doomed?.name ?? "")?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { s in
            Button("Delete", role: .destructive) { walk.delete(s.id); reload() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Its readings are removed from \(here). A copy on \(other) stays.") }
    }

    private func row(_ s: Survey) -> some View {
        let bands = ["2.4", "5", "6"].filter { b in s.live.contains { $0.band == b && $0.rssi != nil } || s.stops.contains { $0.nets.contains { $0.band == b } } }
        let running = walk.recording == s.id
        return HStack {
            Button { open(s.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(.headline).foregroundStyle(Color.primary)
                    Text("\(s.live.count) readings, \(s.stops.count) stop\(s.stops.count == 1 ? "" : "s")" + (bands.isEmpty ? "" : ", \(bands.joined(separator: ", ")) GHz")).font(.callout).foregroundStyle(.secondary)
                    if running { Text("Recording now").font(.callout).foregroundStyle(.tint) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button("Rename") { name = s.name; naming = s }
                ShareLink("Share", item: walk.library.file(s.id))
                Button("Delete", role: .destructive) { doomed = s }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().disabled(running).accessibilityLabel("Actions for \(s.name)")
        }.padding(.vertical, 4)
    }
    private func reload() { walks = walk.house.map(walk.library.walks) ?? [] }
}
