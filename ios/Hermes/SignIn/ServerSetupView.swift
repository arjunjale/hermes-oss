import SwiftUI
import HermesCore

/// Connecting a Hermes server, for sharing trips live. Optional: trips live on the phone.
struct ServerSetupView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(.plane)
                        .resizable()
                        .scaledToFit()
                        .padding(13)
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .background(Kind.sights.color, in: RoundedRectangle(cornerRadius: 16))
                    Text("Hermes")
                        .font(.largeTitle.bold())
                    Text("A Hermes server lets the people on a trip see it and every change live, on their phones or the web. Your trips on this phone don't need one.")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Your Hermes server")
                        .font(.headline)
                    TextField("trips.example.com", text: $address)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(connect)
                        .padding(12)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12))
                    Text("The address you open Hermes at in a browser. You'll sign in with the code Hermes emails you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button(action: connect) {
                    HStack {
                        if model.loading { ProgressView() }
                        Text("Continue").bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .prominentButton()
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || model.loading)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { focused = true }
    }

    private func connect() {
        guard !address.isEmpty else { return }
        Task { await model.connect(to: address) }
    }
}
