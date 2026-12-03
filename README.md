# Mezclador de audio by Racks

Mezclador de volumen por aplicación para macOS, en la barra de menús. En inglés se llama *Audio Mixer by Racks*; en el Mac aparece como «Mezclador de audio» o «Audio Mixer», según el idioma del sistema.

- Cada app que emite sonido aparece sola en la lista, con su propio volumen y silencio.
- **Salida independiente por aplicación:** redirige cada app al dispositivo de salida que quieras (por ejemplo, música por audífonos y llamadas por bocinas) sin cambiar la salida general.
- **Entrada (micrófono):** cambia el micrófono activo del sistema, ajusta su nivel de entrada y siléncialo desde el mezclador.
- Cambia de dispositivo de salida con un clic, o saca el audio por varios a la vez.
- Cada dispositivo activo tiene su volumen general, y un deslizador maestro los mueve todos.
- Las teclas de volumen del teclado suben y bajan todos los dispositivos activos.
- Se abre desde el icono de la barra de menús, con un atajo global (por defecto **⌃⌥V**, se cambia en el propio mezclador) o volviendo a abrir la app.

**Descarga (v1.1.0):** [GitHub Releases](https://github.com/migzam10/mac-audio-mixer/releases/latest) · [AudioMixer-1.1.0.dmg](https://github.com/migzam10/mac-audio-mixer/releases/download/v1.1.0/AudioMixer-1.1.0.dmg) (universal Apple Silicon e Intel).

> **Nota al abrir por primera vez:** esta compilación comunitaria no está notarizada con Developer ID de Apple. Tras arrastrar **Audio Mixer.app** a `/Applications`, si macOS muestra un aviso de desarrollador no verificado, ejecuta una vez:
> ```bash
> xattr -cr "/Applications/Audio Mixer.app"
> ```
> o ábrela desde **Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente**.

### Mejoras añadidas (v1.1.0)

- **Enrutamiento de salida por aplicación:** cada fila en *Aplicaciones* incluye un selector desplegable (`Predeterminada` o cualquier dispositivo conectado) para elegir por dónde sale el sonido de esa app de forma independiente. La preferencia se recuerda entre sesiones y vuelve automáticamente al dispositivo elegido cuando se reconecta.
- **Gestión de entrada (micrófono):** nueva sección *Entrada* para elegir el micrófono predeterminado del sistema, ajustar su ganancia de entrada y silenciarlo con un clic, sincronizada con los cambios externos de macOS.

Requiere macOS 14.2 o posterior. No instala drivers ni extensiones: usa la API pública de Core Audio (*process taps*) y funciona dentro del sandbox.

## Compilar

Hace falta Xcode y [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
scripts/build.sh            # compila en Debug → "build.noindex/Build/Products/Debug/Audio Mixer.app"
scripts/build.sh Release    # compila en Release
scripts/test.sh             # tests de la lógica de audio
```

También se puede abrir `Mixer.xcodeproj` en Xcode. El proyecto se genera desde `project.yml`; tras cambiarlo, ejecuta `xcodegen generate`.

El identificador (`com.rackslabs.mixer`) y el nombre en inglés se definen en `project.yml`; el nombre en español, en `App/InfoPlist.xcstrings`.

## Cómo funciona

| Pieza | Dónde | Qué hace |
| --- | --- | --- |
| Núcleo en tiempo real | `Packages/AudioCore/Sources/RTKernel` | C puro en el hilo de audio: aplica la ganancia de la app y la de cada dispositivo con rampa, y mide niveles. No reserva memoria ni bloquea. |
| Cadena por aplicación | `Engine/AppTapPipeline.swift` | Captura el audio de una app con un *process tap*, silencia su salida original y lo reemite por un dispositivo agregado privado que reúne los dispositivos activos. |
| Motor | `Engine/MixerEngine.swift` | Mantiene una cadena por app y la ajusta a lo que se le pide. |
| Detección de apps | `Processes/` | Vigila los procesos de audio del sistema y agrupa los auxiliares (pestañas del navegador, servicios de WebKit) bajo su aplicación. |
| Modelo | `Model/MixerModel.swift` | Estado de la interfaz: dispositivos, apps, volúmenes, enlace con las teclas y comprobación del permiso. |
| Interfaz | `App/UI` | Ventana de SwiftUI que se abre desde el icono de la barra de menús. |

Dos decisiones que conviene conocer:

- **Solo se interviene lo necesario.** Una app al 100 %, con un único dispositivo que tiene volumen propio, no se toca: suena por la vía normal de macOS. La cadena se monta cuando hay algo que cambiar y queda a la espera, sin consumo, hasta que la app suena.
- **Las teclas de volumen no se interceptan.** macOS ya mueve con ellas la salida por defecto, que es el dispositivo principal de Mixer. La app observa ese cambio y aplica la misma variación al resto de dispositivos activos. Así no hacen falta permisos de Accesibilidad.

## Permiso de audio

La primera vez que se cambia el volumen de una app, macOS pide permiso para acceder al audio del sistema. Antes de silenciar nada, Mixer comprueba que de verdad recibe sonido; si no lo recibe, avisa y deja todas las apps como estaban. El audio no se graba ni sale del equipo.

## Siempre abierta

La casilla «Mantener siempre abierto» registra un agente de macOS (`SMAppService.agent`, archivo `App/LaunchAgents/com.rackslabs.mixer.agent.plist`) que abre la app al iniciar sesión y la vuelve a abrir si se cierra por cualquier motivo: un fallo, otra app que la cierra o el sistema. La única forma de cerrarla del todo es «Salir del mezclador», que termina con código 0; cualquier otro cierre termina con 1 y macOS la reabre en segundos.

Solo hay una copia en marcha: la que vigila macOS. Si se abre otra a mano, le pide mostrar el mezclador y se cierra.

La app guarda un registro técnico en su contenedor (`~/Library/Containers/com.rackslabs.mixer/Data/Library/Application Support/Audio Mixer/registro.log`): arranques, cierres con su motivo, señales, reposo y la posición del icono. `vivo.txt`, en la misma carpeta, se actualiza cada minuto y dice hasta cuándo estuvo viva.

## Mac con notch

Cuando la barra de menús está llena, macOS esconde detrás de la cámara los iconos que no caben, sin avisar. Mixer lo detecta comparando la posición de su icono con las zonas visibles a cada lado del notch (`NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`). En ese caso:

- el mezclador se abre en un panel flotante arriba a la derecha en lugar de colgar del icono;
- el panel avisa de que el icono está escondido y explica cómo hacer sitio (⌘ + arrastrar fuera los iconos que no se usen);
- la primera vez que lo detecta, se abre solo para que se sepa cómo llegar a la app.

Para que no llegue a pasar, la primera vez la app coloca su icono a la derecha, junto al Centro de Control, que es la zona que nunca tapa la cámara. Si el usuario lo mueve (⌘ + arrastrar), macOS recuerda su posición.

El atajo usa la API de atajos de Carbon, que funciona dentro del sandbox sin permisos de Accesibilidad. Se elige en el pie del mezclador; si otra app ya usa la combinación, avisa y conserva la anterior. El panel se cierra al hacer clic fuera o con Esc.

## Limitaciones conocidas

- Si el dispositivo principal no tiene volumen propio (por ejemplo, un monitor por HDMI) o ya está al 0 % o al 100 %, las teclas no generan cambio y los demás dispositivos no se mueven. Cuando entre los activos hay alguno con volumen propio, Mixer lo usa como principal.
- AirPlay y Bluetooth dentro de un conjunto de varios dispositivos pueden ir con retardo entre sí.
- Interceptar apps de llamadas puede afectar a su cancelación de eco. Con el menú contextual de cada app se puede marcar «No tocar nunca esta app».
- Otras utilidades que también capturan el audio de las apps pueden interferir entre sí.

## Publicación

- `AppStore/ficha-app-store.md` y `ficha-app-store-en.md`: la ficha para App Store Connect, campo a campo, en español e inglés. `python3 AppStore/comprobar-limites.py` comprueba que cada texto cabe en su límite.
- `AppStore/capturas/`: capturas de 2560 × 1600 en español e inglés (se regeneran con `--selftest screenshots`).
- `AppStore/assets/`: icono y logo a 1024 px. El icono se dibuja con `scripts/make-icon.swift`.
- `docs/`: páginas de soporte y privacidad para GitHub Pages.
- `scripts/install.sh`: compila en Release, instala en `/Applications` y abre la app.
- `scripts/upload.sh`: archiva, firma y sube la compilación a App Store Connect con la cuenta de Xcode.
- `scripts/release-dmg.sh`: firma con Developer ID, notariza con Apple y crea el DMG de descarga en `docs/descargas/`, que GitHub Pages publica en https://eljommys.github.io/mac-audio-mixer/. Actualiza también el enlace de la página.
