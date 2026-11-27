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
    /// When true the image scales to the available space; zooming switches to a fixed scale.
    @State private var fitsWindow: Bool = true
    @State private var zoomScale: Double = 0.5
    /// Scale actually used in fit mode, so zooming out of it steps from what is on screen.
    @State private var lastFitScale: Double = 0.5
    @State private var rotationDegrees: Int = 0
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    private static let zoomSteps: [Double] = [0.1, 0.15, 0.25, 0.33, 0.5, 0.67, 0.75, 1, 1.25, 1.5, 2, 3]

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
                Label(isCapturing ? "Capturing…" : "Take Screenshot", systemImage: "camera.fill")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(isCapturing)

            if let image = capturedImage, let data = capturedPNGData {
                Divider()
                    .frame(height: 18)

                HStack(spacing: 6) {
                    Button {
                        zoom(step: -1)
                    } label: {
                        Label("Zoom Out", systemImage: "minus.magnifyingglass")
                            .labelStyle(.iconOnly)
                    }
                    .help("Zoom Out (⌘−)")
                    .keyboardShortcut("-", modifiers: .command)

                    Text(fitsWindow ? String(localized: "Fit") : "\(Int((zoomScale * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 44)

                    Button {
                        zoom(step: 1)
                    } label: {
                        Label("Zoom In", systemImage: "plus.magnifyingglass")
                            .labelStyle(.iconOnly)
                    }
                    .help("Zoom In (⌘+)")
                    .keyboardShortcut("=", modifiers: .command)

                    Button("Fit") {
                        fitsWindow = true
                        rotationDegrees = 0
                    }
                    .controlSize(.small)
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(fitsWindow && rotationDegrees == 0)

                    Button("100%") {
                        fitsWindow = false
                        zoomScale = 1
                    }
                    .controlSize(.small)
                }

                Divider()
                    .frame(height: 18)

                HStack(spacing: 6) {
                    Button {
                        rotationDegrees = (rotationDegrees - 90 + 360) % 360
                    } label: {
                        Label("Rotate 90° Left", systemImage: "rotate.left")
                            .labelStyle(.iconOnly)
                    }
                    .help("Rotate 90° Left")

                    Button {
                        rotationDegrees = (rotationDegrees + 90) % 360
                    } label: {
                        Label("Rotate 90° Right", systemImage: "rotate.right")
                            .labelStyle(.iconOnly)
                    }
                    .help("Rotate 90° Right")
                }

                Spacer()

                Text("\(Int(image.size.width)) × \(Int(image.size.height)) px • \(Formatters.bytes(Int64(data.count)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }

                Button {
                    copyToClipboard(image: image)
                } label: {
                    Label("Copy", systemImage: "doc.on.clipboard")
                }
                .keyboardShortcut("c", modifiers: .command)

                Button {
                    saveScreenshotToDisk(data: data)
                } label: {
                    Label("Save PNG…", systemImage: "square.and.arrow.down")
                }
                .keyboardShortcut("s", modifiers: .command)
            } else {
                Spacer()
            }
        }
        .animation(.default, value: statusBanner == nil)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Canvas Area

    @ViewBuilder
    private var canvasArea: some View {
        if let errorMessage {
            ContentUnavailableView {
                Label("Screenshot Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Try Again") {
                    Task { await takeScreenshot() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let image = capturedImage {
            GeometryReader { geo in
                let isSideways = rotationDegrees % 180 != 0
                let rotatedSize = isSideways
                    ? CGSize(width: image.size.height, height: image.size.width)
                    : image.size
                let fitScale = max(0.05, min((geo.size.width - 64) / rotatedSize.width, (geo.size.height - 64) / rotatedSize.height))
                let scale = fitsWindow ? fitScale : zoomScale
                let scaledWidth = max(image.size.width * scale, 40)
                let scaledHeight = max(image.size.height * scale, 40)

                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: scaledWidth, height: scaledHeight)
                        .rotationEffect(.degrees(Double(rotationDegrees)))
                        .frame(
                            width: isSideways ? scaledHeight : scaledWidth,
                            height: isSideways ? scaledWidth : scaledHeight
                        )
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                        .padding(32)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                        .animation(.snappy, value: rotationDegrees)
                        .accessibilityLabel("Screenshot of \(device.displayName)")
                }
                .onChange(of: fitScale, initial: true) { _, newValue in
                    lastFitScale = newValue
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
        } else if isCapturing {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("Capturing screen from \(device.displayName)…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("No Screenshot", systemImage: "camera.viewfinder")
            } description: {
                Text("Take an instant screenshot of the device using adb exec-out screencap -p.")
            } actions: {
                Button("Capture Now") {
                    Task { await takeScreenshot() }
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Actions

    private func zoom(step: Int) {
        let current = fitsWindow ? lastFitScale : zoomScale
        let steps = Self.zoomSteps
        let next: Double
        if step > 0 {
            next = steps.first(where: { $0 > current + 0.001 }) ?? steps.last!
        } else {
            next = steps.last(where: { $0 < current - 0.001 }) ?? steps.first!
        }
        fitsWindow = false
        zoomScale = next
    }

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
                throw ADBError.processLaunchFailed(reason: String(localized: "The received data is not a valid PNG image."))
            }
            self.capturedPNGData = pngData
            self.capturedImage = nsImage
            self.captureDate = Date()
        } catch is CancellationError {
            // Superseded by a newer load; not an error.
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func copyToClipboard(image: NSImage) {
        Pasteboard.copy(image)
        showStatus(String(localized: "Copied to clipboard"))
    }

    private func showStatus(_ text: String) {
        statusBanner = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if statusBanner == text {
                statusBanner = nil
            }
        }
    }

    private func saveScreenshotToDisk(data: Data) {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        let cleanModel = device.displayName.replacingOccurrences(of: " ", with: "_")
        savePanel.nameFieldStringValue = "Screenshot_\(cleanModel)_\(Formatters.fileStamp(captureDate ?? .now)).png"

        savePanel.begin { response in
            guard response == .OK, let url = savePanel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in
                    showStatus(String(localized: "Saved to \(url.lastPathComponent)"))
                }
            } catch {
                Task { @MainActor in
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }
}
