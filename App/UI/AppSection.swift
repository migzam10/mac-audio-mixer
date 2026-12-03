import AppKit
import AudioCore
import SwiftUI

/// Aplicaciones que emiten sonido, cada una con su volumen.
struct AppSection: View {
    let model: MixerModel

    var body: some View {
        if model.apps.isEmpty {
            Text("Ninguna aplicación está emitiendo sonido")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
        } else {
            // Con muchas apps la lista se desplaza en lugar de crecer sin límite.
            let rows = VStack(alignment: .leading, spacing: 2) {
                ForEach(model.apps) { row in
                    AppRowView(model: model, row: row, level: model.levels[row.id])
                }
            }
            if model.apps.count > 7 {
                ScrollView { rows }.frame(height: 7 * 54)
            } else {
                rows
            }
        }
    }
}

private struct AppRowView: View {
    let model: MixerModel
    let row: MixerModel.AppRow
    let level: Float?

    private var displayName: String {
        row.id == AppIdentity.systemSoundsKey ? String(localized: "Sonidos del sistema") : row.identity.name
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AppIcon(identity: row.identity)
                .frame(width: 28, height: 28)
                .opacity(row.isActive ? 1 : 0.55)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(displayName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(row.isActive ? .primary : .secondary)
                    if row.isIgnored {
                        Text("Sin tocar")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Spacer(minLength: 4)
                    if !row.isIgnored && !model.devices.isEmpty {
                        AppOutputPicker(model: model, row: row)
                    }
                }
                HStack(spacing: 8) {
                    VolumeSlider(
                        value: row.volume,
                        symbol: nil,
                        isDimmed: row.isMuted || row.isIgnored,
                        level: row.isIgnored ? nil : level,
                        onChange: { model.setAppVolume(row.id, $0) }
                    )
                    .disabled(row.isIgnored)

                    MuteButton(isMuted: row.isMuted, volume: row.volume) {
                        model.setAppMuted(row.id, !row.isMuted)
                    }
                    .disabled(row.isIgnored)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Restablecer al 100 %") {
                model.setAppVolume(row.id, 1)
                model.setAppMuted(row.id, false)
            }
            if row.outputDeviceUID != nil {
                Button("Usar salida predeterminada") {
                    model.setAppOutput(row.id, nil)
                }
            }
            Divider()
            if row.isIgnored {
                Button("Volver a controlar esta app") { model.setAppIgnored(row.id, false) }
            } else {
                Button("No tocar nunca esta app") { model.setAppIgnored(row.id, true) }
            }
        }
    }
}

/// Selector de dispositivo de salida para una aplicación concreta.
private struct AppOutputPicker: View {
    let model: MixerModel
    let row: MixerModel.AppRow

    private var selectedDevice: OutputDevice? {
        guard let uid = row.outputDeviceUID else { return nil }
        return model.devices.first { $0.id == uid }?.device
    }

    var body: some View {
        Menu {
            Picker("Salida de audio", selection: Binding(
                get: { row.outputDeviceUID },
                set: { model.setAppOutput(row.id, $0) }
            )) {
                Text("Salida predeterminada").tag(String?.none)
                Divider()
                ForEach(model.devices) { deviceRow in
                    Label(deviceRow.device.name, systemImage: deviceRow.device.symbolName)
                        .tag(Optional(deviceRow.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            if let device = selectedDevice {
                Label(device.name, systemImage: device.symbolName)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("Predeterminada")
                    .lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .font(.caption)
        .foregroundStyle(selectedDevice != nil ? .primary : .secondary)
        .frame(maxWidth: 145, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .help("Elegir dispositivo de salida para esta app")
        .accessibilityLabel("Salida de audio")
    }
}

/// Icono de la aplicación, o un símbolo genérico si el proceso no pertenece a ninguna.
private struct AppIcon: View {
    let identity: AppIdentity

    private static let cache = NSCache<NSString, NSImage>()

    private var image: NSImage? {
        guard let url = identity.bundleURL else { return nil }
        if let cached = Self.cache.object(forKey: url.path as NSString) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.cache.setObject(icon, forKey: url.path as NSString)
        return icon
    }

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
        } else {
            Image(systemName: identity.key == AppIdentity.systemSoundsKey ? "bell.fill" : "waveform")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        }
    }
}
