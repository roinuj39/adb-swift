import SwiftUI

struct PortMappingSheet: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice
    var onRulesChanged: (([PortMappingRule]) -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var rules: [PortMappingRule] = []
    @State private var direction: PortMappingRule.Direction = .forward
    @State private var localPortOrSpec: String = "8080"
    @State private var remotePortOrSpec: String = "8080"
    @State private var isLoading = false
    @State private var feedbackMessage: String?
    @State private var isErrorFeedback = false

    var body: some View {
        NavigationStack {
            Form {
                addRuleSection
                activeRulesSection

                if let feedbackMessage {
                    Section {
                        Label(
                            feedbackMessage,
                            systemImage: isErrorFeedback ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(isErrorFeedback ? .red : .green)
                        .font(.callout)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Mapeo de Puertos (\(device.displayName))")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await loadRules() }
                    } label: {
                        Label("Actualizar", systemImage: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                }
            }
            .task {
                await loadRules()
            }
        }
        .frame(minWidth: 580, minHeight: 460)
    }

    private var addRuleSection: some View {
        Section("Nueva Regla de Redirección") {
            Picker("Dirección", selection: $direction) {
                ForEach(PortMappingRule.Direction.allCases) { dir in
                    Text(dir.title).tag(dir)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(direction == .forward ? "Puerto / Socket en Mac" : "Puerto / Socket en Android")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Ej. 8080 o tcp:8080", text: $localPortOrSpec)
                        .textFieldStyle(.roundedBorder)
                }

                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 4) {
                    Text(direction == .forward ? "Puerto / Socket en Android" : "Puerto / Socket en Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Ej. 8080 o tcp:8080", text: $remotePortOrSpec)
                        .textFieldStyle(.roundedBorder)
                }

                Button("Añadir") {
                    Task { await addRule() }
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 16)
                .disabled(
                    localPortOrSpec.trimmingCharacters(in: .whitespaces).isEmpty ||
                    remotePortOrSpec.trimmingCharacters(in: .whitespaces).isEmpty ||
                    isLoading
                )
            }

            Text("Si introduces solo un número (ej. 8080), se convertirá automáticamente a 'tcp:8080'. También puedes usar 'localabstract:nombre' o 'jdwp:pid'.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var activeRulesSection: some View {
        Section {
            if rules.isEmpty {
                ContentUnavailableView(
                    "Sin redirecciones activas",
                    systemImage: "arrow.left.arrow.right.circle",
                    description: Text("No hay reglas de adb forward ni adb reverse activas en este dispositivo.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                ForEach(rules) { rule in
                    HStack(spacing: 12) {
                        Text(rule.direction.badgeTitle)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(rule.direction == .forward ? .blue : .purple)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                (rule.direction == .forward ? Color.blue : Color.purple).opacity(0.14),
                                in: Capsule()
                            )

                        Text(rule.localSpec)
                            .font(.body.monospaced())

                        Image(systemName: "arrow.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(rule.remoteSpec)
                            .font(.body.monospaced())

                        Spacer()

                        Button(role: .destructive) {
                            Task { await removeRule(rule) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Eliminar regla")
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            HStack {
                Text("Reglas Activas (\(rules.count))")
                Spacer()
                if !rules.isEmpty {
                    Button("Eliminar todas", role: .destructive) {
                        Task { await removeAllRules() }
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                }
            }
        }
    }

    // MARK: - Helpers

    private func normalizedSpec(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if Int(trimmed) != nil {
            return "tcp:\(trimmed)"
        }
        return trimmed
    }

    private func loadRules() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let fetched = try await workspace.client.listPortMappings(adbPath: adbPath, deviceSerial: device.id)
            rules = fetched
            onRulesChanged?(fetched)
        } catch {
            feedbackMessage = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func addRule() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        let local = normalizedSpec(localPortOrSpec)
        let remote = normalizedSpec(remotePortOrSpec)

        isLoading = true
        defer { isLoading = false }

        do {
            try await workspace.client.addPortMapping(
                direction: direction,
                localSpec: local,
                remoteSpec: remote,
                adbPath: adbPath,
                deviceSerial: device.id
            )
            feedbackMessage = "Regla \(direction.rawValue) (\(local) → \(remote)) creada."
            isErrorFeedback = false
            await loadRules()
        } catch {
            feedbackMessage = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func removeRule(_ rule: PortMappingRule) async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            try await workspace.client.removePortMapping(rule: rule, adbPath: adbPath, deviceSerial: device.id)
            feedbackMessage = "Regla eliminada."
            isErrorFeedback = false
            await loadRules()
        } catch {
            feedbackMessage = error.localizedDescription
            isErrorFeedback = true
        }
    }

    private func removeAllRules() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            try? await workspace.client.removeAllPortMappings(direction: .forward, adbPath: adbPath, deviceSerial: device.id)
            try? await workspace.client.removeAllPortMappings(direction: .reverse, adbPath: adbPath, deviceSerial: device.id)
            feedbackMessage = "Todas las redirecciones fueron eliminadas."
            isErrorFeedback = false
            await loadRules()
        } catch {
            feedbackMessage = error.localizedDescription
            isErrorFeedback = true
        }
    }
}
