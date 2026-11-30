import SwiftUI

/// First run: access to Downloads, the target folder, LightCraft.
struct OnboardingView: View {
    @Bindable var model: AppModel
    var finish: () -> Void
    @State private var step = 0
    @State private var includeExisting = false
    @State private var refusal: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3) { i in
                    Circle().fill(i <= step ? Color.watcherAccent : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                }
            }
            .padding(.top, 22)

            Group {
                switch step {
                case 0: access
                case 1: target
                default: lightCraft
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            HStack {
                Button("Zurück") { step -= 1 }.disabled(step == 0)
                Spacer()
                Button(step == 2 ? "Fertig" : "Weiter") {
                    if step < 2 { step += 1 } else { model.finishOnboarding(includeExisting: includeExisting); finish() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(step == 0 && model.watchAccess != true)
            }
            .padding(14)
        }
        .frame(width: 560, height: 560)
        .tint(.watcherAccent)
        .onAppear {
            // Suggested, and visible in step 2 to switch off. Sparkle then does not ask itself.
            if model.updates.isAvailable, UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") == nil {
                model.updates.automaticallyChecks = true
            }
        }
    }

    private func heading(_ title: String, _ lead: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title2.weight(.semibold))
            Text(lead).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 16)
        .padding(.bottom, 18)
    }

    private var access: some View {
        VStack(spacing: 14) {
            heading("Welcher Ordner soll beobachtet werden?",
                    "Meist ist das der Download-Ordner. Du kannst auch einen anderen wählen, etwa den Ordner einer Scanner- oder Kamera-App. Die App liest dort nur.")
            Form {
                PathRow(label: "Überwachter Ordner", url: model.prefs.watchFolder) {
                    if let url = chooseFolder("Überwachter Ordner", startingAt: model.prefs.watchFolder) {
                        refusal = model.chooseWatchFolder(url)
                    }
                }
                Toggle("Unterordner einbeziehen", isOn: $model.prefs.includeSubfolders)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 130)
            switch model.watchAccess {
            case nil:
                Button("Zugriff erlauben …") { model.requestWatchAccess() }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                Text("Bei „Downloads“, „Schreibtisch“, „Dokumente“ und externen Laufwerken fragt macOS einmal nach.")
                    .font(.caption).foregroundStyle(.secondary)
            case true?:
                Label("Zugriff erlaubt", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
                if !model.watchesDownloads {
                    Toggle("Nur Dateien, die macOS als Download kennzeichnet", isOn: $model.prefs.onlyDownloaded)
                        .frame(maxWidth: 420)
                    Text("Für einen Scanner- oder Kamera-Ordner ausschalten, sonst bleiben dessen Bilder liegen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case false?:
                VStack(spacing: 8) {
                    Label("Kein Zugriff", systemImage: "xmark.circle.fill").foregroundStyle(.red).font(.headline)
                    Text("Erlaube ihn unter Systemeinstellungen → Datenschutz & Sicherheit → Dateien und Ordner → LightCraft Pic Watcher.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                    HStack {
                        Button("Systemeinstellungen öffnen") { model.openPrivacySettings() }
                        Button("Erneut prüfen") { model.requestWatchAccess() }
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .refusalAlert($refusal)
    }

    private var target: some View {
        VStack(spacing: 0) {
            heading("Wohin sollen die Bilder?",
                    "Neue Bilder werden in diesen Ordner kopiert. Das Original im Download-Ordner bleibt, wenn du nichts anderes einstellst.")
            Form {
                PathRow(label: "Zielordner", url: model.prefs.targetFolder) {
                    if let url = chooseFolder("Zielordner", startingAt: model.prefs.targetFolder) {
                        refusal = model.chooseTargetFolder(url)
                    }
                }
                Toggle("Beim Anmelden starten", isOn: $model.launchAtLogin)
                if model.updates.isAvailable {
                    Toggle(isOn: Binding(get: { model.updates.automaticallyChecks }, set: { model.updates.automaticallyChecks = $0 })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Automatisch nach Updates suchen")
                            Text("Einmal am Tag bei GitHub, ohne Daten über deinen Mac.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle(isOn: $includeExisting) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Bilder, die schon im Ordner liegen, auch übernehmen")
                        Text("Sonst zählen nur Bilder, die ab jetzt ankommen.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
        }
        .refusalAlert($refusal)
    }

    private var lightCraft: some View {
        VStack(spacing: 0) {
            heading("LightCraft verbinden",
                    "LightCraft holt neue Bilder selbst ab, wenn es den Zielordner überwacht. Das stellst du einmal in LightCraft ein; der Haken erscheint hier von allein.")
            LightCraftTab(model: model, compact: true)
        }
    }
}
