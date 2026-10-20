import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("windowDays") private var days: Int = 14
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if store.isConfigured {
                    ReportView(days: $days)
                } else {
                    ContentUnavailableView {
                        Label("Connect Nocturne", systemImage: "chart.xyaxis.line")
                    } description: {
                        Text("Add your Nocturne address and a token to see your glucose patterns.")
                    } actions: {
                        Button("Open Settings") { showSettings = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("Glucose patterns")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                store.reloadClient()
                Task { await store.load(days: days) }
            }) {
                SettingsView()
            }
        }
        .task {
            store.reloadClient()
            await store.load(days: days)
        }
        .onChange(of: days) { _, newValue in
            Task { await store.load(days: newValue) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.load(days: days) } }
        }
    }
}
