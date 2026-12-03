import AudioCore
import SwiftUI

/// Dispositivos de salida: cuáles están activos y el volumen general de cada uno.
struct DeviceSection: View {
    let model: MixerModel

    private var selectedCount: Int { model.devices.filter(\.isSelected).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if selectedCount > 1 {
                MasterRow(model: model)
            }
            ForEach(model.devices) { row in
                DeviceRowView(model: model, row: row, canDeselect: selectedCount > 1)
            }
            if model.devices.isEmpty {
                Text("No hay dispositivos de salida")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
        }
    }
}

/// Mueve a la vez el volumen de todos los dispositivos activos.
private struct MasterRow: View {
    let model: MixerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Volumen general")
                .font(.callout.weight(.medium))
            VolumeSlider(
                value: model.masterVolume,
                symbol: "speaker.wave.3.fill",
                onChange: { model.setMasterVolume($0) }
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

private struct DeviceRowView: View {
    let model: MixerModel
    let row: MixerModel.DeviceRow
    let canDeselect: Bool
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                // La casilla añade o quita el dispositivo del conjunto; el nombre cambia a ese único dispositivo.
                Button {
                    model.toggleSelection(row.id)
                } label: {
                    Image(systemName: row.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(row.isSelected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
                // El último dispositivo activo no se puede quitar (el modelo lo impide); no se atenúa
                // para que no parezca roto.
                .help(row.isSelected ? "Quitar de la salida" : "Sonar también por este dispositivo")
                .accessibilityLabel(row.isSelected ? "Quitar de la salida" : "Sonar también por este dispositivo")

                Button {
                    model.selectOnly(row.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: row.device.symbolName)
                            .frame(width: 20)
                            .foregroundStyle(row.isSelected ? .primary : .secondary)
                        Text(row.device.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(row.isSelected ? .primary : .secondary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Usar solo este dispositivo")

                if row.isSelected {
                    MuteButton(isMuted: row.isMuted, volume: row.volume) {
                        model.setDeviceMuted(row.id, !row.isMuted)
                    }
                }
            }

            if row.isSelected {
                VolumeSlider(
                    value: row.volume,
                    symbol: nil,
                    isDimmed: row.isMuted,
                    onChange: { model.setDeviceVolume(row.id, $0) }
                )
                .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(isHovering && !row.isSelected ? Color.primary.opacity(0.06) : .clear)
        .onHover { isHovering = $0 }
    }
}

/// Dispositivo de entrada (micrófono) activo y su volumen de entrada.
struct InputSection: View {
    let model: MixerModel

    var body: some View {
        if model.inputDevices.isEmpty {
            Text("No hay dispositivos de entrada")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        } else {
            let selected = model.selectedInput ?? model.inputDevices[0]
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Dispositivo de entrada", selection: Binding(
                            get: { selected.id },
                            set: { model.selectInput($0) }
                        )) {
                            ForEach(model.inputDevices) { row in
                                Label(row.device.name, systemImage: row.device.symbolName)
                                    .tag(row.id)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Label(selected.device.name, systemImage: selected.device.symbolName)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("Elegir micrófono de entrada")
                    .accessibilityLabel("Dispositivo de entrada")

                    Spacer(minLength: 4)

                    if selected.device.hasHardwareMute {
                        MicMuteButton(isMuted: selected.isMuted) {
                            model.setInputMuted(selected.id, !selected.isMuted)
                        }
                    }
                }

                if selected.device.hasHardwareVolume {
                    VolumeSlider(
                        value: selected.volume,
                        symbol: nil,
                        isDimmed: selected.isMuted,
                        onChange: { model.setInputVolume(selected.id, $0) }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
        }
    }
}

private struct MicMuteButton: View {
    let isMuted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isMuted ? "mic.slash.fill" : "mic.fill")
                .frame(width: 22, height: 18)
                .foregroundStyle(isMuted ? Color.red : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isMuted ? "Activar micrófono" : "Silenciar micrófono")
        .accessibilityLabel(isMuted ? "Activar micrófono" : "Silenciar micrófono")
    }
}
