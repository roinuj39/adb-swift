import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ScreenshotPanelView: View {
    @Bindable var workspace: ADBWorkspaceState
    let device: ADBDevice

    @State private var capturedImage: NSImage?
    @State private var capturedPNGData: Data?
    @State private var captureDate: Date?
    @State private var isCapturing: Bool = false
    @State private var zoomScale: Double = 0.45
    @State private var rotationDegrees: Int = 0
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            controlBar
            Divider()
            canvasArea
        }
        .task(id: device.id) {
            if capturedImage == nil {
                await takeScreenshot()
            }
        }
    }

    // MARK: - Top Control Bar

    private var controlBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await takeScreenshot() }
            } label: {
                Label(isCapturing ? "Capturando…" : "Capturar Pantalla", systemImage: "camera.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isCapturing)

            if let image = capturedImage, let data = capturedPNGData {
                Divider()
                    .frame(height: 18)

                HStack(spacing: 6) {
                    Button {
                        zoomScale = max(0.15, zoomScale - 0.15)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .help("Alejar")

                    Text("\(Int((zoomScale * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 44)

                    Button {
                        zoomScale = min(2.5, zoomScale + 0.15)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .help("Acercar")

                    Button("Ajustar") {
                        zoomScale = 0.45
                        rotationDegrees = 0
                    }
                    .controlSize(.small)
                }

                Divider()
                    .frame(height: 18)

                HStack(spacing: 6) {
                    Button {
                        rotationDegrees = (rotationDegrees - 90) % 360
                    } label: {
                        Image(systemName: "rotate.left")
                    }
                    .help("Rotar 90° a la izquierda")

                    Button {
                        rotationDegrees = (rotationDegrees + 90) % 360
                    } label: {
                        Image(systemName: "rotate.right")
                    }
                    .help("Rotar 90° a la derecha")
                }

                Spacer()

                Text("\(Int(image.size.width)) × \(Int(image.size.height)) px • \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }

                Button {
                    copyToClipboard(image: image)
                } label: {
                    Label("Copiar", systemImage: "doc.on.clipboard")
                }

                Button {
                    saveScreenshotToDisk(data: data)
                } label: {
                    Label("Guardar PNG…", systemImage: "square.and.arrow.down")
                }
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Canvas Area

    @ViewBuilder
    private var canvasArea: some View {
        if let errorMessage {
            ContentUnavailableView {
                Label("Error al capturar pantalla", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Reintentar") {
                    Task { await takeScreenshot() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let image = capturedImage {
            ScrollView([.horizontal, .vertical]) {
                let scaledWidth = max(image.size.width * zoomScale, 120)
                let scaledHeight = max(image.size.height * zoomScale, 120)

                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: scaledWidth, height: scaledHeight)
                    .rotationEffect(.degrees(Double(rotationDegrees)))
                    .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                    .padding(32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
        } else if isCapturing {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Capturando pantalla desde \(device.displayName)…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Sin captura de pantalla", systemImage: "camera.viewfinder")
            } description: {
                Text("Toma una captura instantánea del dispositivo mediante adb exec-out screencap -p.")
            } actions: {
                Button("Capturar Ahora") {
                    Task { await takeScreenshot() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Actions

    private func takeScreenshot() async {
        guard let adbPath = workspace.settings.resolvedADBPath else { return }
        isCapturing = true
        errorMessage = nil
        statusBanner = nil
        defer { isCapturing = false }

        do {
            let pngData = try await workspace.client.captureScreenshotPNG(
                adbPath: adbPath,
                deviceSerial: device.id
            )
            guard let nsImage = NSImage(data: pngData) else {
                throw ADBError.processLaunchFailed(reason: "Los datos recibidos no corresponden a una imagen PNG válida.")
            }
            self.capturedPNGData = pngData
            self.capturedImage = nsImage
            self.captureDate = Date()
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func copyToClipboard(image: NSImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        statusBanner = "Copiada al portapapeles"
        Task {
            try? await Task.sleep(for: .seconds(2))
            if statusBanner == "Copiada al portapapeles" {
                statusBanner = nil
            }
        }
    }

    private func saveScreenshotToDisk(data: Data) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let timestamp = formatter.string(from: captureDate ?? Date())
        let cleanModel = device.displayName.replacingOccurrences(of: " ", with: "_")
        savePanel.nameFieldStringValue = "Screenshot_\(cleanModel)_\(timestamp).png"

        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in
                    self.statusBanner = "Guardada en \(url.lastPathComponent)"
                }
            } catch {
                Task { @MainActor in
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
