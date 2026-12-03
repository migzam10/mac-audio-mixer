import AppKit
import AudioCore
import SwiftUI

/// La ventana del mezclador que se abre desde la barra de menús.
struct MixerPopover: View {
    let model: MixerModel
    let presentation: Presentation
    @AppStorage(Preferences.hasSeenWelcome) private var hasSeenWelcome = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if presentation.isIconHidden {
                HiddenIconCard()
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
            } else if !hasSeenWelcome {
                WelcomeCard { hasSeenWelcome = true }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
            }
            if model.audioAccess == .missing {
                AccessBanner(model: model)
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
            }

            SectionHeader("Salida")
            DeviceSection(model: model)

            Divider().padding(.vertical, 8)

            SectionHeader("Entrada")
            InputSection(model: model)

            Divider().padding(.vertical, 8)

            SectionHeader("Aplicaciones")
            AppSection(model: model)

            Divider().padding(.top, 8)
            Footer()
        }
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        // Estética en blanco y negro: los controles no toman el color de acento del sistema.
        .tint(.primary)
    }
}

private struct SectionHeader: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 4)
    }
}

// MARK: Bienvenida y permiso

private struct WelcomeCard: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("El mezclador vive aquí, en la barra de menús")
                .font(.headline)
            Text("Cada app que suene aparecerá sola en la lista. La primera vez que cambies el volumen de una, macOS te pedirá permiso para acceder al audio del sistema: hace falta para ajustarlo. El sonido no se graba ni sale de tu Mac.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let shortcut = HotKeySettings.shared.displayString {
                Text("También puedes abrirlo desde cualquier sitio con \(shortcut).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                // Una app de barra de menús solo sirve si está en marcha: se ofrece, pero lo decide el usuario.
                // Se abre al iniciar sesión y macOS la reabre si se cierra por algo que no sea «Salir».
                if !LoginItem.shared.isEnabled {
                    Button("Mantener siempre abierto") {
                        LoginItem.shared.set(true)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                Button(LoginItem.shared.isEnabled ? "Entendido" : "Ahora no", action: dismiss)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// El icono no cabe en la barra de menús y macOS lo ha escondido detrás de la cámara.
private struct HiddenIconCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("El icono del mezclador está detrás de la cámara", systemImage: "eye.slash")
                .font(.headline)
            Group {
                if let shortcut = HotKeySettings.shared.displayString {
                    Text("La barra de menús está llena y macOS esconde los iconos que no caben. Abre el mezclador cuando quieras con \(shortcut), o haz sitio: mantén pulsada ⌘ y arrastra fuera de la barra los iconos que no uses.")
                } else {
                    Text("La barra de menús está llena y macOS esconde los iconos que no caben. Ábrelo desde Spotlight o ponle un atajo abajo, o haz sitio: mantén pulsada ⌘ y arrastra fuera de la barra los iconos que no uses.")
                }
            }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct AccessBanner: View {
    let model: MixerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("El mezclador no está recibiendo audio", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .symbolRenderingMode(.multicolor)
            Text("Si hay alguna app sonando, falta el permiso «Grabación de audio del sistema». Actívalo para Mezclador de audio en Ajustes del Sistema y vuelve a abrir la app. Mientras tanto no se cambia el volumen de ninguna app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Abrir Ajustes") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Reintentar") { model.retryAudioAccess() }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: Pie

private struct Footer: View {
    private let loginItem = LoginItem.shared
    private let hotKeys = HotKeySettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Atajo para abrir el mezclador")
                    .font(.callout)
                Spacer()
                ShortcutRecorder()
            }
            if let problem = hotKeys.problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Toggle("Mantener siempre abierto", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.set($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.callout)
                .onAppear { loginItem.refresh() }

                Spacer()

                Menu {
                    Button("Ajustes de sonido del sistema…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Divider()
                    // Sin ⌘Q: el panel flotante recibe el teclado aunque estés en otra app, y un ⌘Q pensado
                    // para esa app cerraría Mixer. Salir solo con un clic explícito.
                    Button("Salir del mezclador") {
                        AppLifecycle.shared.userRequestedQuit = true
                        NSApp.terminate(nil)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Más opciones")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
