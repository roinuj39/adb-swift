import Foundation

enum AppPanel: String, CaseIterable, Identifiable, Hashable {
    case overview
    case files
    case applications
    case processes
    case performance
    case shell
    case layout
    case screenshot
    case screencast
    case logcat
    case webview
    case bugreport

    var id: String { rawValue }

    enum Category: String, CaseIterable, Identifiable {
        case deviceAndStorage = "Dispositivo y Gestión"
        case diagnostics = "Rendimiento y Consola"
        case inspection = "Inspección y Captura"

        var id: String { rawValue }
    }

    var category: Category {
        switch self {
        case .overview, .files, .applications:
            return .deviceAndStorage
        case .processes, .performance, .logcat, .shell, .bugreport:
            return .diagnostics
        case .screenshot, .screencast, .layout, .webview:
            return .inspection
        }
    }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .files: return "Files"
        case .applications: return "Applications"
        case .processes: return "Processes"
        case .performance: return "Performance"
        case .shell: return "Shell"
        case .layout: return "Layout Inspector"
        case .screenshot: return "Screenshot"
        case .screencast: return "Screencast"
        case .logcat: return "Logcat"
        case .webview: return "WebView"
        case .bugreport: return "Bugreport"
        }
    }

    var subtitle: String {
        switch self {
        case .overview:
            return "Información de hardware, almacenamiento, memoria, mapeo de puertos y control rápido."
        case .files:
            return "Explorador del sistema de archivos del dispositivo con soporte para subida y descarga."
        case .applications:
            return "Gestión de paquetes APK instalados, permisos, datos, exportación e instalación."
        case .processes:
            return "Monitor en tiempo real de procesos en ejecución (top/ps) y finalización rápida."
        case .performance:
            return "Gráficas en tiempo real de CPU, memoria RAM y temperatura."
        case .shell:
            return "Terminal interactivo conectado mediante adb shell."
        case .layout:
            return "Inspección de jerarquía de vistas XML (UIAutomator) y límites interactivos."
        case .screenshot:
            return "Captura instantánea de pantalla con zoom, rotación, copiado y exportación."
        case .screencast:
            return "Espejo de pantalla interactivo integrado y lanzador de alta velocidad scrcpy."
        case .logcat:
            return "Flujo de registros del sistema en tiempo real con filtros por nivel, tag y texto."
        case .webview:
            return "Detección e inspección de WebViews y sockets DevTools activos en el dispositivo."
        case .bugreport:
            return "Diagnóstico instantáneo del sistema y generación de paquetes adb bugreport."
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "iphone.gen3"
        case .files: return "folder"
        case .applications: return "square.grid.2x2"
        case .processes: return "cpu"
        case .performance: return "chart.xyaxis.line"
        case .shell: return "terminal"
        case .layout: return "square.stack.3d.up"
        case .screenshot: return "camera.viewfinder"
        case .screencast: return "play.tv"
        case .logcat: return "doc.text.magnifyingglass"
        case .webview: return "globe"
        case .bugreport: return "ladybug"
        }
    }

    static func panels(in category: Category) -> [AppPanel] {
        allCases.filter { $0.category == category }
    }
}
