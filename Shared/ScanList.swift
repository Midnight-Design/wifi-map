import SurveyKit
import SwiftUI

/// Every saved house scan: open, rename or delete.
struct ScanList: View {
    @ObservedObject var walk: Walk
    let open: (House) -> Void, delete: (House) -> Void, close: () -> Void
    /// A walk is running, here or on the Mac.
    var busy = false
    /// Only the phone names scans, because it sends its own copy to the Mac at every connection.
    var rename: ((House, String) -> Void)?
    @State private var counts: [UUID: Int] = [:]
    @State private var naming: House?
    @State private var name = ""
    @State private var doomed: House?
    #if os(macOS)
    private let warning = "Its map and all its walks move to the Trash. Copies on the phone stay."
    #else
    private let warning = "Its map and all its walks are removed from this phone, and it cannot be undone. Copies on the Mac stay."
    #endif

    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("My scans").font(.title2.bold()); Spacer(); Button("Done", action: close).keyboardShortcut(.cancelAction) }.padding(20)
            if locked { Text("A walk is being recorded. End it to open or change scans.").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 8) }
            if walk.houses.isEmpty { Text("No house scans yet.").foregroundStyle(.secondary).frame(maxHeight: .infinity) }
            else { List(walk.houses, id: \.id) { row($0) }.listStyle(.plain) }
        }
        .task(id: walk.houses.map(\.id)) { counts = walk.library.walkCounts() }
        .alert("Rename scan", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { h in
            TextField("Name", text: $name)
            Button("Save") { rename?(h, name.trimmingCharacters(in: .whitespaces)) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \(doomed?.title ?? "")?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), presenting: doomed) { h in
            Button("Delete", role: .destructive) { delete(h) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text(warning) }
    }

    private var locked: Bool { busy || walk.recording != nil }
    private func row(_ h: House) -> some View {
        let n = counts[h.id] ?? 0, current = h.id == walk.house?.id
        return HStack {
            Button { open(h) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.title).font(.headline).foregroundStyle(Color.primary)
                        Text((h.name == nil ? "" : h.scanned.formatted(date: .abbreviated, time: .shortened) + ", ") + "\(n) walk\(n == 1 ? "" : "s")").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if current { Label("Open", systemImage: "checkmark").font(.callout).foregroundStyle(.tint) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                if rename != nil { Button("Rename") { name = h.name ?? ""; naming = h } }
                Button("Delete", role: .destructive) { doomed = h }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Actions for \(h.title)")
        }.padding(.vertical, 4).disabled(locked)
    }
}
