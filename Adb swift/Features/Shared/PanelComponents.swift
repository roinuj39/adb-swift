import AppKit
import SwiftUI

// MARK: - Inline status banner

/// One-line status strip used under panel toolbars for progress, success and error messages.
struct InlineBanner: View {
    enum Kind {
        case info, success, warning, error, progress

        var symbol: String {
            switch self {
            case .info: "info.circle.fill"
            case .success: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "xmark.octagon.fill"
            case .progress: "circle.dotted"
            }
        }

        var tint: Color {
            switch self {
            case .info: .blue
            case .success: .green
            case .warning: .orange
            case .error: .red
            case .progress: .blue
            }
        }
    }

    let kind: Kind
    let text: String
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            if kind == .progress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: kind.symbol)
                    .foregroundStyle(kind.tint)
            }

            Text(text)
                .font(.callout)
                .lineLimit(2)
                .textSelection(.enabled)

            Spacer(minLength: 0)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Label("Dismiss", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(kind.tint.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Panel chrome

extension View {
    /// The compact control strip at the top (or bottom) of every panel.
    func panelBar() -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
    }

    /// Subtle card used for grouped content inside panels.
    func panelCard(cornerRadius: CGFloat = 12) -> some View {
        self
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Pasteboard

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    static func copy(pngData: Data) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(pngData, forType: .png)
    }
}

// MARK: - Formatting

enum Formatters {
    static func bytes(_ count: Int64, style: ByteCountFormatStyle.Style = .file) -> String {
        count.formatted(.byteCount(style: style))
    }

    static func percent(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(1)))
    }

    /// `yyyyMMdd-HHmmss` stamp for file names (fixed format, independent of locale).
    static func fileStamp(_ date: Date = .now) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d%02d%02d-%02d%02d%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }
}
