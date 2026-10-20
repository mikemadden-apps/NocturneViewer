import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DataStore
    @AppStorage("siteURL") private var siteURL = ""
    @State private var token = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://your-name.nocturne.run", text: $siteURL)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("noc_ token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Nocturne site")
                } footer: {
                    Text("Make a token in Nocturne under Settings → Connectors & Apps → API Tokens. Read access to health data is enough.")
                }

                Section {
                    Button {
                        Task { await saveAndTest() }
                    } label: {
                        HStack {
                            Text(testing ? "Testing…" : "Save & test connection")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let testResult {
                        Text(testResult).font(.footnote)
                    }
                }

                Section {
                    Text("Your token is stored in this iPhone's Keychain and is only ever sent to your Nocturne site.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save(); dismiss() }
                }
            }
            .onAppear { token = Keychain.read() ?? "" }
        }
    }

    private func save() {
        siteURL = siteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != (Keychain.read() ?? "") {
            Keychain.save(trimmed)
            UserDefaults.standard.removeObject(forKey: "authMode")
        }
    }

    private func saveAndTest() async {
        save()
        testing = true
        testResult = await store.testConnection()
        testing = false
    }
}
