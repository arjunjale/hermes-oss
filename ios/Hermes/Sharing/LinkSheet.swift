import SwiftUI
import HermesCore
import HermesSync

/// Editing this trip on a computer on the same Wi-Fi, in its web browser. Opening the sheet
/// turns the link on; it stays on while Hermes is open, until you turn it off.
struct LinkSheet: View {
    let store: TripStore
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var link: TripLink { model.link }

    var body: some View {
        NavigationStack {
            Form {
                if case .failed(let why) = link.phase {
                    Section {
                        Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Button("Try again") { Task { await link.start(store) } }
                    }
                } else if let url = link.url, let site = link.site {
                    address(site, url)
                } else if link.phase == .on {
                    Section {
                        Label("This phone isn't on Wi-Fi", systemImage: "wifi.slash")
                    } footer: {
                        Text("Join the Wi-Fi your computer is on. With none around, turn on this phone's Personal Hotspot and connect the computer to it.")
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                Section {
                    Button("Make a new link") {
                        link.renew()
                        copied = false
                    }
                    Button("Turn off", role: .destructive) {
                        Task {
                            await link.stop()
                            dismiss()
                        }
                    }
                } footer: {
                    Text("Anyone with the link can see and change this trip while it's on. A new link shuts out every computer that used the old one.")
                }
            }
            .navigationTitle("Edit on a computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await link.start(store) }
        }
    }

    @ViewBuilder private func address(_ site: String, _ url: URL) -> some View {
        Section {
            ShareLink(item: url) { Label("Send the link to your computer", systemImage: "square.and.arrow.up") }
            Button {
                UIPasteboard.general.string = url.absoluteString
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy the link", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .imageScale(.small)
                    .foregroundStyle(link.computers > 0 ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                Text(link.computers > 0 ? "Open on a computer" : "Waiting for a computer")
            }
        } footer: {
            Text("With a Mac, AirDrop opens it right away. Your computer has to be on the same Wi-Fi as this phone.")
        }
        Section("Or type it into a web browser") {
            LabeledContent("Address") {
                Text(site.replacingOccurrences(of: "http://", with: ""))
                    .monospaced()
                    .textSelection(.enabled)
            }
            LabeledContent("Code") {
                Text(link.codeLabel)
                    .font(.title3.weight(.semibold).monospaced())
                    .textSelection(.enabled)
                    .accessibilityLabel(link.keys.code.map(String.init).joined(separator: " "))
            }
        }
        Section {
            Label("Keep Hermes open on this phone while you use the computer. The screen stays on for you.", systemImage: "iphone")
            Label("Use it on Wi-Fi you trust, like at home: the connection isn't encrypted.", systemImage: "lock.open")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
