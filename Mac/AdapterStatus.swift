import SwiftUI

/// One small block about the USB adapter. Nothing at all while none is plugged in.
struct AdapterStatus: View {
    @ObservedObject var adapter: Adapter
    var body: some View {
        switch adapter.stage {
        case .absent, .off: EmptyView()
        case .needsOrbStack: block("Install OrbStack to use the \(adapter.name)", "It is free for personal use. macOS cannot run this adapter by itself.", "externaldrive.badge.questionmark") { Link("Get OrbStack", destination: URL(string: "https://orbstack.dev/download")!) }
        case .needsSetup: block("Set up the \(adapter.name)", "Makes a small Linux machine in OrbStack. Takes about a minute.", "externaldrive.badge.plus") { Button("Set up", action: adapter.setUp) }
        case .settingUp: block("Setting up the \(adapter.name)", "Downloading what it needs.", "externaldrive") { ProgressView().controlSize(.small) }
        case .starting: block("Starting the \(adapter.name)", "This takes a few seconds.", "externaldrive") { EmptyView() }
        case .listening: block("\(adapter.name) is listening", "\(adapter.networks) networks on \(adapter.bands.formatted(.list(type: .and))) GHz.", "externaldrive.badge.wifi") { EmptyView() }
        case let .failed(why): block("\(adapter.name) is not working", why, "exclamationmark.triangle") { EmptyView() }
        }
    }
    private func block(_ title: String, _ help: String, _ icon: String, @ViewBuilder _ action: () -> some View) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) { Text(title).fixedSize(horizontal: false, vertical: true); Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true); action() }
        } icon: { Image(systemName: icon).foregroundStyle(.secondary) }
    }
}
