import HamsterometerKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(Monitor.self) private var monitor
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var confirmClear = false

    var body: some View {
        @Bindable var prefs = monitor.prefs
        Form {
            Section("Menu bar") {
                Picker("CPU", selection: $prefs.cpuStyle) {
                    ForEach(Preferences.CPUStyle.allCases) { Text($0.label).tag($0) }
                }
                if prefs.cpuStyle == .cores || prefs.cpuStyle == .graph {
                    Toggle("Show CPU percentage", isOn: $prefs.cpuLabel)
                }
                Toggle("GPU", isOn: $prefs.showGPU)
                Toggle("Memory", isOn: $prefs.showMemory)
                if prefs.showMemory {
                    Picker("Memory shows", selection: $prefs.memoryMetric) {
                        ForEach(Preferences.MemoryMetric.allCases) { Text($0.label).tag($0) }
                    }
                }
                Toggle("Network", isOn: $prefs.showNetwork)
            }

            Section {
                Picker("Sample every", selection: $prefs.sampleInterval) {
                    ForEach(Preferences.intervals, id: \.self) { interval in
                        Text(interval < 1 ? "½ second" : interval == 1 ? "1 second" : "\(Int(interval)) seconds").tag(interval)
                    }
                }
            } header: {
                Text("Sampling")
            } footer: {
                Text("At one sample per second Hamsterometer uses about 1% of one CPU core.")
            }

            Section("General") {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Kept", value: "15 min of every sample · 48 h by minute · 30 days by 15 min")
                Button("Clear History…", role: .destructive) { confirmClear = true }
            } header: {
                Text("History")
            }

            Section("Widget") {
                Text("Right-click the desktop and choose Edit Widgets…, then search for Hamsterometer. Widgets refresh every few minutes; the menu bar is live.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Clear all recorded history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { monitor.clearHistory() }
        } message: {
            Text("Charts start over from now. Recorded sessions are kept.")
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
