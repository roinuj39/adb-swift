# AYA for macOS (Native SwiftUI Edition) — Arquitectura y Hoja de Ruta

> **Referencia original:** [liriliri/aya](https://github.com/liriliri/aya) ([Documentación oficial](https://aya.liriliri.io/guide/))
> **Objetivo:** Construir una versión 100 % nativa para macOS que replique todas las capacidades de **AYA (Android ADB Desktop App)** reemplazando Electron/React por **SwiftUI moderno, Liquid Glass, Swift Charts y Swift Concurrency (`async/await`)**.

---

## 1. Análisis de Funcionalidad de AYA Original

AYA es un entorno gráfico de escritorio sobre **ADB (Android Debug Bridge)** y **scrcpy**. Sus módulos principales son:

| Módulo / Panel | Funcionalidad en AYA | Comandos / Protocolo Base |
| :--- | :--- | :--- |
| **Device & AVD Manager** | Selección de dispositivos USB/Wi-Fi, emparejamiento inalámbrico (`adb pair`/`connect`), modo TCP/IP (`adb tcpip`), arranque y wipe de emuladores Android (AVD). | `adb devices -l`, `adb pair`, `adb connect`, `emulator -list-avds` |
| **Overview (Resumen)** | Información detallada del dispositivo (nombre comercial, marca, modelo, serie, versión Android, SoC/CPU, resolución, almacenamiento, RAM, estado root) + acciones rápidas (reiniciar servidor ADB, modo root, mapeo de puertos `forward`/`reverse`, control remoto). | `adb shell getprop`, `adb shell df`, `adb shell cat /proc/meminfo`, `adb forward/reverse` |
| **Screencast & Control** | Espejo de pantalla de baja latencia, control con ratón/teclado, grabación de pantalla, captura rápida, sincronización de portapapeles, arrastrar APK para instalar, ventana flotante y mando de botones físicos (Home, Back, App Switch, Power, Volumen). | Protocolo `scrcpy` / `adb exec-out screenrecord` / `adb shell input` |
| **File Explorer** | Navegador de archivos del dispositivo (incluyendo `/sdcard` y `/data`), barra de rutas interactiva, subida/descarga de archivos y carpetas (drag & drop), vista previa de archivos, permisos POSIX, eliminación y creación de carpetas. | `adb shell ls -la`, `adb pull`, `adb push` |
| **Application Manager** | Lista y cuadrícula de apps instaladas (usuario y sistema), búsqueda/filtrado, detalles (package name, versión, fechas, tamaño de APK/datos/caché), instalar múltiples APKs (drag & drop), desinstalar, forzar detención, limpiar datos, habilitar/deshabilitar y exportar APK. | `adb shell pm list packages`, `adb shell dumpsys package`, `adb install-multiple`, `adb uninstall` |
| **Process Monitor** | Monitor en tiempo real de procesos en ejecución (PID, usuario, % CPU, tiempo CPU, RAM/RES, nombre de proceso) y terminación con un clic (`kill`). | `adb shell top -b` / `adb shell ps -A` |
| **Performance Monitor** | Gráficas en tiempo real de uso total de CPU, frecuencia y carga por núcleo, uso de memoria RAM y tasa de cuadros por segundo (FPS). | `/proc/stat`, `/sys/devices/system/cpu/*/cpufreq`, `/proc/meminfo`, `dumpsys SurfaceFlinger --latency` |
| **Logcat Viewer** | Visor gráfico de `adb logcat` en tiempo real con filtrado por nivel (Verbose, Debug, Info, Warn, Error, Fatal), etiqueta (Tag), PID/paquete, búsqueda de texto, pausa, limpieza y exportación. | `adb logcat -v threadtime` via `AsyncThrowingStream` |
| **Interactive Shell** | Terminal interactivo multi-sesión (`adb shell`) con historial de comandos, atajos rápidos, copiar/pegar y reconexión automática. | `adb shell` |
| **Layout Inspector** | Volcado de la jerarquía de vistas de la pantalla actual (`uiautomator dump`), árbol DOM/XML expandible, cálculo de XPath, vista previa con resaltado de bounds y zoom. | `adb shell uiautomator dump` + `XMLDocument` |
| **Screenshot** | Captura de pantalla en un clic, zoom/pan libre con ratón/trackpad, rotación, copiado al portapapeles (`NSPasteboard`) y guardado rápido. | `adb exec-out screencap -p` |
| **Webview Inspector** | Detección de sockets de WebViews depurables activos en el dispositivo y conexión con herramientas de inspección. | `adb shell cat /proc/net/unix` (`@webview_devtools_remote_*`) + `adb forward` |

---

## 2. Plan de Desarrollo Paso a Paso (Progresivo)

### Fase 1: Cimientos, Configuración macOS, Shell de Navegación y Detección de Dispositivos ✅
- [x] Ajustar el target de Xcode exclusivamente a macOS y configurar permisos (`ENABLE_APP_SANDBOX = NO` para permitir invocar `adb`, `emulator` y `scrcpy`).
- [x] Crear `AppSettings` con detección automática de `adb`, `emulator` y `scrcpy` en rutas del SDK de Android y Homebrew, más ventana nativa de `Settings` (`⌘,`).
- [x] Construir el actor `ADBClient` con ejecución concurrente sin bloqueos de pipes (`executeProcess`, `runADB`, `runADBData`, `streamADBLines`) y operaciones de conexión USB, Wi-Fi (`connect`/`pair`/`tcpip`) y AVD.
- [x] Diseñar `MainWorkspaceView` con `NavigationSplitView`, los 10 paneles organizados por categoría, selector de dispositivos en vivo y `DeviceManagerSheet`.

### Fase 2: Panel Overview + Acciones Rápidas de ADB + Panel Screenshot ✅
- [x] Implementar el **Panel Overview** que consulta e interpreta las propiedades reales del dispositivo (`getprop`, almacenamiento `df`, memoria `/proc/meminfo`, batería `dumpsys battery`, resolución `wm size`, densidad, IP Wi-Fi) con clic para copiar.
- [x] Añadir las herramientas rápidas del Overview: alternar Root (`adb root`/`unroot`), gestor de **Port Mapping** (`adb forward` / `adb reverse`) y **Controlador Remoto** (botones físicos de encendido, volumen, navegación, barra de estado, envío de texto y reinicio).
- [x] Implementar el **Panel Screenshot** (`adb exec-out screencap -p`) con vista interactiva (zoom, pan, rotación), copiar al portapapeles de macOS (`NSPasteboard`) y exportar PNG.

### Fase 3: Explorador de Archivos (File) y Gestor de Aplicaciones (Application) ✅
- [x] **Panel File**: Navegación por directorios (`/sdcard`, `/`, `/data/local/tmp`, etc.) con barra de ruta y marcadores rápidos, tabla nativa ordenable con permisos/tamaño/fecha, subida y descarga (`push`/`pull`) con soporte de **Drag & Drop**, crear carpeta, renombrar, eliminar y visor de vista previa rápida para texto e imágenes.
- [x] **Panel Application**: Listado de paquetes de usuario y sistema (`pm list packages -f -u`), selector de vista en lista (`Table`) y cuadrícula (`LazyVGrid`), panel inspector con versión, SDK, fechas de instalación y permisos, instalar APK arrastrando archivos o mediante diálogo del sistema (`pm install -r`), desinstalar, iniciar app (`monkey`), detener proceso (`am force-stop`), limpiar datos de app (`pm clear`), habilitar/inhabilitar y exportar APK al Mac (`adb pull`).

### Fase 4: Diagnóstico en Tiempo Real (Logcat, Process, Performance y Shell) ✅
- [x] **Panel Logcat**: Lector en streaming (`AsyncThrowingStream`) de `adb logcat -v threadtime`, coloreado por severidad (`V`, `D`, `I`, `W`, `E`, `F`), filtros por nivel/tag/texto, pausa, limpieza y exportación.
- [x] **Panel Process**: Monitor de procesos en vivo con uso de CPU y memoria, búsqueda y botón para terminar proceso (`kill -9` / `am force-stop`).
- [x] **Panel Performance**: Monitoreo en tiempo real usando **Swift Charts** para carga global de CPU, memoria RAM y temperatura térmica.
- [x] **Panel Shell**: Terminal interactivo sobre `adb shell` con directorio de trabajo persistente (`pwd`), historial de comandos y atajos comunes.

### Fase 5: Herramientas Avanzadas (Layout Inspector, Screencast y Bugreport) ✅
- [x] **Panel Layout Inspector**: Captura simultánea de pantalla + jerarquía XML (`uiautomator dump`), visor de árbol plegable, resaltado visual interactivo del nodo seleccionado sobre la captura (con selección al hacer clic en la imagen), inspector de propiedades y simulación de Tap.
- [x] **Panel Screencast**: Espejo interactivo integrado en vivo (con envío de toques y barra de botones físicos) + lanzador configurable de alta velocidad para `scrcpy` (resolución, bitrate, FPS, stay-awake, turn-screen-off, always-on-top).
- [x] **Panel Bugreport**: Inspector rápido de diagnóstico del sistema (`logcat -b crash`, `dumpsys activity`, `dumpsys meminfo`, `battery`, `ip addr/route`, `getprop`) y generador de archivos completos `.zip` mediante `adb bugreport`.
