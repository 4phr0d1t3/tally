# Tally

App de finanzas personales. Primero para iOS, desarrollada desde Windows. Todos los datos se guardan solo en el dispositivo.

## Cómo trabajar con el usuario

- Responde en español, simple, conciso y preciso. Habla poco. Paso a paso.
- Ya sabe C y está aprendiendo Rust.
- Filosofía: código rápido, portable y sin desperdicio. Usa el mínimo de dependencias y mide antes de optimizar.
- Quiere componentes de Apple, no "cosas propias".
- Sin emojis en las respuestas.
- No repetir un mensaje o una propuesta ya dicha, aunque un hook lo pida.
- Cuando pide varios cambios: numerarlos, repetirlos para que los confirme y luego hacerlos.
- No hacer commit ni push por cada cambio: juntarlos y desplegar solo cuando diga "despliega". Desplegar es hacer push a la rama `S`, sin `.claude/settings.json`. El workflow corre con cada push a cualquier rama y sube a TestFlight: no hacer push de ramas de trabajo, y usar `[skip ci]` en commits que solo cambian textos como este.
- Antes de desplegar, revisar todo lo que haría fallar o desperdiciar el build (cada uno gasta minutos de macOS, que son limitados): sobre todo preguntar si la versión de `ios/project.yml` (`MARKETING_VERSION`) ya está aprobada o publicada; si lo está, subirla primero (1.x.1 para arreglos o cambios chicos, 1.x+1.0 para funciones nuevas).
- Solo prueba en el iPhone Duo: cuidar también el diseño del iPhone normal, vertical y horizontal.

## Stack

- **Rust** para los datos y la lógica (`core/` y `ffi/`).
- **SwiftUI** para la interfaz, con componentes nativos: `TabView`, hojas, `Form`, `List`, `DatePicker`, teclado `decimalPad`, modo oscuro, SF Symbols. Se descartó Slint (en iOS no da teclado numérico, ni modo oscuro, ni desplazamiento nativo, y abría en modo de compatibilidad en el Duo), Dioxus (vista web) y React Native/Expo (puente JS).
- **Puente**: UniFFI (`ffi/`, de Mozilla). Genera el código Swift desde los `#[uniffi::export]` del crate.
- **Almacenamiento**: archivo propio de registros binarios de tamaño fijo, sin dependencias. Se descartaron SQLite (interpreta SQL), redb (árbol y transacciones innecesarias), rkyv (reescribe todo el archivo) y bytemuck (no hace falta).
- **Fechas**: `timestamp` en UTC; el día se calcula en hora local con `chrono` (solo en `ffi/`). La lista muestra un periodo (`Period` en `ffi/src/period.rs`: día, semana, mes, año, últimos N días o todo) agrupado por día. Swift escribe las fechas en palabras ("Hoy", "lunes 24 nov").
- **Idiomas**: inglés como principal; español, portugués (Brasil), francés, alemán, italiano, japonés, coreano y chino simplificado. Cada idioma tiene su `Resources/<idioma>.lproj/InfoPlist.strings` (nombre bajo el ícono), su entrada en `project.yml` y en `CFBundleLocalizations` de `Info.plist`. Swift traduce (String Catalog) y le pasa a Rust los nombres de fábrica ya traducidos (`Defaults`).
- **Compilar para iOS**: runner de macOS en GitHub Actions (`.github/workflows/ios.yml`), con cada push: compila Rust para `aarch64-apple-ios`, XcodeGen genera el proyecto desde `ios/project.yml` (el `.xcodeproj` no se guarda), `xcodebuild` lo archiva, lo firma y lo sube a TestFlight. Bundle ID `io.github.4phr0d1t3.tally`, Team `3F58P9B34B`, en la App Store se llama "Money Tally". Los secretos del repositorio son el certificado (`.p12` y su contraseña), el perfil y la llave de API (`.p8`); sus originales están en `C:\Users\sebs\tally-signing`, fuera del repositorio. Nunca subirlos ni mostrarlos. `ios/PrivacyInfo.xcprivacy` declara las APIs de "razón requerida" que usa la librería estándar de Rust. Para el Duo a pantalla completa hace falta el SDK de iOS 27.1 (Xcode 27): el workflow corre en la imagen `xcode-27` de GitHub (sus imágenes de Mac se llaman por la versión de Xcode; `macos-latest` solo trae Xcode 26) y usa su Xcode por defecto, nunca una beta.
- **Ícono**: un brote sobre una moneda de oro, en colores sólidos sin degradados (`ios/icon/tally.svg`; `tally-glass.svg` y `tally-clear.svg` son las bases para Liquid Glass con Icon Composer). `ios/AppIcon.icon` son sus capas para el Liquid Glass de iOS 26: un `icon.json` escrito a mano (colores con `extended-srgb:`, no `srgb:`, o Xcode no lo lee) y un SVG de 1024 por capa, sin sombras ni bordes, que los pone iOS. Los PNG de `ios/` se generan del SVG: 1024 con Edge sin ventana y los chicos reduciéndolo (Edge no dibuja ventanas tan pequeñas).

## Estructura

- `core/`: modelo de datos y almacenamiento. No depende de la UI y no tiene dependencias en tiempo de ejecución.
  - `record.rs`: un movimiento en 32 bytes little-endian.
  - `store.rs`: archivo de slots de 32 bytes con header, compartido por todos los archivos.
  - `ledger.rs`: el archivo de registros, con el saldo total y el de cada cartera.
  - `catalog.rs`: carteras (`wallets.tly`, `TALW`) y categorías (`categories.tly`, `TALC`): nombre de hasta 24 bytes, flags (1 archivada; 2 cartera de ahorro, que en los totales va aparte de las de gasto; 4 borrada: su slot se queda para no mover los índices y ya no sale en ningún lado), `Group` (el tipo, fijo en el código para los insights; nunca reordenar), ícono y color (bytes 26 y 27) y orden de la lista (bytes 28–29, `u16`; las carteras se ordenan por él y luego por índice). El ícono es un número que Swift convierte en SF Symbol; el color, una posición en los colores del usuario (los íconos: solo agregar al final). El color de una categoría sale de su tipo; el de una cartera lo elige el usuario.
  - Tipos (`groups.tly`, `TALG`): un item por `Group`, en orden, y después los tipos propios del usuario (la categoría guarda su posición tal cual en el byte 25), con el nombre que puso el usuario (vacío: el de fábrica traducido) y su color. Los tipos en sí no cambian. El índice es el `account` o `category` del movimiento, así que su slot nunca se quita: se marca borrado. Las categorías no se archivan: se borran desde su formulario, eligiendo a qué categoría pasan sus movimientos, reglas recurrentes y predeterminados (`delete_category`; su presupuesto se va con ella); las que estaban archivadas se borran solas al abrir, hacia "Otro". Las carteras se archivan, y en Carteras, cuando hay archivadas, un botón con una caja (en la barra o en el riel del Duo) abre una hoja con ellas, tenues: al tocar una, junto a su fila, "Desarchivar" o "Eliminar" (`delete_wallet`, solo archivadas: borra sus movimientos y detiene sus reglas, avisando que no se deshace; sus transferencias se quedan y la muestran con su nombre, sin poder cambiarla al editarlas. Una cartera borrada no cuenta en totales, saldo, Insights ni presupuestos, y no es de ahorro). La categoría 0 es "Otro" y no se borra. Las transferencias usan `NO_CATEGORY`.
  - `budget.rs`: el presupuesto, uno solo (`budgets.tly`, `TALB`): cada cambio agrega un plan (categoría o tipo completo, bandera 4; monto, periodo propio, inicio, "solo este periodo" o "desde este periodo", "pasar lo que sobra"); para un día aplica el último plan escrito que lo cubre. Monto 0 quita la categoría.
  - `record.rs`, bandera 4: saldo inicial de una cartera (solo cuenta en su saldo; al abrir se marcan los viejos por su nombre). Bandera 2: fuera de presupuestos (no cuenta en ellos; en Insights, según el ajuste del byte 10 de `settings.tly`). Bytes 28–29 (`u16`): 1 + la regla recurrente que lo hizo (0 ninguna).
  - `recurring.rs`: los movimientos que se repiten (`recurring.tly`, `TALR`), un slot por regla que se reescribe al avanzar: monto, nombre (cada movimiento hecho recibe su propia copia), categoría, carteras, tipo y regla (byte 18: tipo en los 4 bits bajos; regla en los altos: 0 cada N días, 1 semanas, 2 meses; anual es cada 12 meses), flags (1 detenida, 2 fuera de presupuestos, 4 avisa), día (de la semana 1–7 desde el lunes, o del mes 1–31; un mes sin ese día usa el último), cada cuántos, hora y minuto (del aviso y de los movimientos; 9:00 por defecto), el siguiente día y el último (días desde 1970; 0 nunca termina). No se borran, se detienen: los movimientos guardan su índice.
  - `names.rs`: nombres de los movimientos (`names.tly`, `TALN`), de hasta 32 bytes. El `note` del movimiento es su índice.
  - `money.rs`: conversión de texto a centavos y de centavos a texto. `CURRENCIES` (símbolo y separadores; solo agregar al final) y `typed_cents`, para los campos de monto que se llenan desde la derecha como caja registradora.
  - `palette.rs`: los colores del usuario (`colors.tly`, `TALP`): RGB (bytes 0–2) y bandera 1 eliminado (byte 3). La primera vez se llena con `Defaults.colors` (`Look.defaultColors`, en su orden: los archivos viejos apuntan a esas posiciones). Carteras, tipos y el color de la app guardan la posición, así que un color nunca se mueve ni se reutiliza su posición; editarlo cambia todo lo que lo usa, y no se puede eliminar mientras algo lo usa (carteras archivadas incluidas). Máximo 254. Se editan en Ajustes > Colores (`ColorsView.swift`: hoja de formulario con Cancelar/Guardar y el `ColorPicker` de Apple; el selector del sistema metido en la hoja no tenía botones y el gotero cerraba la app).
  - `settings.rs`: preferencias (`settings.tly`, `TALS`), un slot: la moneda (byte 0), la categoría por defecto de gastos e ingresos (bytes 2–5, `u16`), el color de la app (byte 6: 0 el del sistema, n el color n − 1 del usuario, 255 el propio del usuario en RGB, bytes 7–9) y la cartera por defecto de gastos e ingresos (bytes 11–14, `u16`), el bloqueo (byte 15: 1 pide Face ID, Touch ID o el código al abrir), la categoría de los ajustes de saldo (bytes 16–17, `u16`: 1 + su índice; 0 aún no existe) si los ajustes empiezan fuera de presupuestos (byte 18) y las carteras de donde salen y a donde llegan las transferencias (bytes 19–22, `u16`: 1 + su índice; 0 sin elegir: salen de la de gastos y llegan a la primera distinta). El byte 1 era el inicio de semana: ya no se usa (las semanas siempre empiezan en lunes) y archivos viejos pueden tenerlo en 1 o 2, así que no reutilizarlo. Se reescribe el slot completo para no borrar las demás.
  - `backup.rs`: el respaldo, un solo archivo (`TALK`) con todos los `.tly` adentro (nombre y bytes de cada uno). Swift lo guarda como `.tally` (tipo declarado en `Info.plist`).
  - Los campos nuevos van en bytes reservados (ceros en archivos viejos) con un valor 0 que sirva de default; así no hace falta subir `VERSION`.
- `ffi/`: lo que ve Swift. Los nombres evitan chocar con Swift (`Day` y no `Date`; `Book` y no `Tally`, que es el módulo de la app).
  - `book.rs`: `Book`, que abre la carpeta de la app: movimientos por día, carteras con saldo, categorías, tipos, moneda; alta, edición, borrado y archivo. `adjust_wallet` deja una cartera en el saldo que dice el usuario con un movimiento por la diferencia (ingreso si sube, gasto si baja) en la categoría "Ajuste" (tipo Otro), que se crea la primera vez con `Defaults.adjustment_name` (y otra vez si la archivan).
  - `recurring.rs`: las reglas recurrentes: su calendario con `chrono`; `catch_up` (al abrir y al volver a la app) hace de una sola escritura los movimientos que ya tocaban, cada uno en su día a la hora de la regla, y detiene la que pasó su último día; `upcoming` da los próximos días para las notificaciones; `coming`, lo que falta del mes de un día (o todo un mes futuro; nada en uno pasado) y el saldo con que empieza y termina (las transferencias no lo cambian). Agregar o editar una regla ya hace los que tocaban.
  - `model.rs`: los valores que cruzan a Swift (`Movement`, `WalletInfo`, `Defaults`...). `error.rs`: `BookError`. `dates.rs`: días en hora local. `period.rs`: periodos.
  - `budgets.rs`: el presupuesto alrededor de un día: cada categoría planeada en su periodo (gastos, o ingresos esperados), por tipo; sin lo marcado fuera. Lo que entra a una cartera de ahorro (transferencia desde una de gasto o ingreso) cuenta en la primera categoría del tipo Ahorro (`budget_targets`, que también da la lista de cada categoría); el resumen suma todo lo gastado y recibido del mes, planeado o no; lo recibido sin plan sale por categoría (`unplanned_income`) bajo Ingresos. `insights.rs`: gasto por tipo y categoría, 12 meses de ingresos y gastos, proyección del periodo, comparación con el anterior (por categoría y en total) y gasto por día de la semana (total y promedio por cada día que hubo, hasta hoy).
  - `backup.rs`: respaldo, restauración y el bloqueo. Restaurar escribe el respaldo en `restoring/`, lo abre como lo haría la app (si algo falla, no cambia nada), mueve los archivos encima de los actuales y vuelve a abrir el `State`. `Book` guarda su carpeta y sus `Defaults` para eso; `FILES` lista todos los archivos (uno nuevo se agrega ahí).
  - `frequent.rs`: las categorías y carteras más usadas en los últimos seis meses por tipo de movimiento (la última vez desempata), completadas con las demás; el formulario del movimiento las ofrece a un toque (`QuickChoices`) y el resto en "Más".
  - `parse_cents` (en `lib.rs`): montos como texto de fuera (Atajos, Wallet), ignorando símbolos y letras.
  - `tests/session.rs`: un uso completo con el API que ve Swift.
- `appstore.md`: el texto promocional y las novedades de la versión actual para la App Store, en los 9 idiomas (solo lo que cambia; los demás textos están en el historial de git).
- `ios/`: la app de SwiftUI.
  - `Sources/`: el código Swift. `Store` (observable) envuelve a `Book` y recarga tras cada cambio; su `anchor` es el único día alrededor del que están todas las páginas con periodo: Movimientos e Insights con su `period`, y Presupuesto con su mes, así que moverse en una mueve las demás; `Look` tiene los íconos (SF Symbols por número), los colores y las categorías de fábrica (solo agregar al final). `Root` tiene la navegación (`Nav`: pestaña, páginas de Ajustes, hoja abierta) y el riel del Duo. Una vista por pestaña (`MovementsView`, `WalletsView`, `BudgetsView`, `InsightsView` con Swift Charts, `SettingsView`) y los formularios en `Forms.swift`, que se abren como hoja con **+** o tocando un elemento. `TipsView`: propinas con StoreKit (consumibles `io.github.4phr0d1t3.tally.tip.small`, `.medium`, `.large` y `.huge`; no desbloquean nada), abierta con el corazón rosa de Ajustes.
  - Ajustes va en grupos, como los de Apple, cada fila con su SF Symbol de contorno en el color de la app, como en Respaldo y exportación (`SettingsLabel`, un `Label`; nunca los cuadros de Apple): General (moneda), Movimientos (Predeterminados, su propia página; Recurrentes; Recordatorios), Organización (categorías y tipos), Apariencia (color de la app, colores) y Privacidad y datos (versión al pie).
  - Insights: tarjetas que el usuario ordena y esconde (`InsightCard`; las nuevas van al final). Tocar una gráfica muestra sus valores (con `chartOverlay` y un toque, no arrastrando: arrastrar cambia el periodo); la dona lleva el total en el centro; el resumen compara con el periodo anterior y, en un mes, la proyección contra el presupuesto; tocar un día del calendario abre sus movimientos (`DayMovements`).
  - Al final de Ajustes: el bloqueo (`LockView.swift`: con `LocalAuthentication`, una ventana propia encima de todo, hojas incluidas, que también tapa los datos en el selector de apps) y "Respaldo y exportación" (`DataView.swift`: respaldar, restaurar y CSV, con los diálogos de archivos de Apple; el CSV lo arma Swift porque usa los nombres traducidos).
  - Movimientos recurrentes: el formulario del movimiento tiene la fecha entre flechas (un día atrás o adelante, también al futuro) y "Repetir" (nunca, cada día, cada N días, cada semana en un día, cada mes en un día, cada año; con fin opcional). Uno nuevo que se repite se guarda como regla y pregunta si avisar cada vez. Ajustes > Recurrentes (`RecurringView.swift`) las lista para editarlas o detenerlas; un movimiento hecho por una lleva el ícono de repetir y un enlace a ella. `RecurringNotices`: una notificación por cada próximo día (identificadores `tally.recurring.<regla>.<día>`, hasta 48; iOS guarda 64 contando los recordatorios), rehechas cuando cambia lo que muestran; las de hoy se quedan aunque el movimiento ya se haya hecho. `Store.catchUp()` al abrir, al volver a la app y tras restaurar.
  - Editar una cartera muestra su saldo; cambiarlo registra un ajuste por la diferencia (`adjust_wallet`). Predeterminados elige con los íconos del formulario (`IconSwitch`) entre gasto, ingreso y transferencia: categoría y cartera, o las dos carteras de la transferencia; ahí también está el ajuste "fuera de presupuestos" por defecto.
  - `Intents.swift`: la acción "Agregar movimiento" de Atajos (App Intents; monto como texto, sin `Double`). `Shared.opened` es el único `Store`, compartido por las pantallas y los Atajos para que todo escriba por el mismo `Book`.
  - `Resources/Localizable.xcstrings`: traducciones (inglés como base y los demás idiomas). Cada texto nuevo se agrega aquí, en todos los idiomas.
  - `build-rust.sh`: compila `ffi` para iPhone (`libtally_ffi.a`) y genera su lado Swift en `Generated/` (fuera de git). Va antes de XcodeGen.
  - `project.yml` (XcodeGen), `Info.plist`, `ExportOptions.plist`, `PrivacyInfo.xcprivacy`, `Assets.xcassets` e `icon/`.

## Reglas

- **Dinero**: siempre en centavos `i64`. Nunca usar `f32` ni `f64` (en Swift tampoco `Double` para dinero).
- **Formato del archivo**: un header de 8 bytes (`TALY`, versión `u16`, tamaño de registro `u16`) seguido de registros de 32 bytes. Agregar un movimiento escribe solo esos 32 bytes, editarlo sobrescribe su posición, y borrarlo lo marca con una bandera (los índices nunca se recorren). Cambiar el layout implica subir `VERSION` y escribir una migración.
- **Diseño iOS**: componentes nativos de SwiftUI y colores del sistema. Debe funcionar en el iPhone plegable (Duo) y en modo oscuro. **+** abre en una hoja el formulario de la pestaña actual (o de Categorías). En el Duo (área segura derecha mayor que la izquierda) nuestras barras se unen a la columna del sistema a la derecha: de arriba abajo, **+** y atrás cuando aplican, y las pestañas en vertical (Liquid Glass con `glassEffect` en iOS 26). En los demás, la barra de pestañas de Apple y **+** en la barra de navegación. En Split View a la izquierda iOS no da columna: la app reserva una del ancho que recordó (`UserDefaults`, declarado en `PrivacyInfo.xcprivacy`) y usa el mismo layout. El orden de las pestañas, en todos, es el de `Tab`: Movimientos, Insights, Presupuesto, Carteras, Ajustes. Con el Duo abierto, en horizontal y a pantalla completa (`Nav.wide`: clases de tamaño regular en los dos sentidos) hay dos páginas lado a lado que se separan en el doblez (`SideBySide`) y 3 pestañas: Movimientos + Insights (una sola cápsula de periodo), Presupuesto + Carteras y Ajustes (lista + página elegida; Predeterminados al empezar); el riel lleva los botones de las dos, las hojas siguen igual (iOS las centra lejos de la columna, así que sus botones van en la barra de Apple: `SheetStack` mide si la hoja llega a la columna, `reachesColumn`; toda hoja con formulario lo usa en vez de `NavigationStack`) y `Nav.tab` guarda la última página tocada, que es la que queda al cerrar o girar. Búsquedas en el Duo: botones propios en la columna (el buscador del sistema ahí se abre como panel sobre la lista).
- **Colores de acción**: guardar en verde, eliminar o archivar en rojo (con confirmación). El azul es solo para elegir y navegar.
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings.
- **Tests**: unitarios dentro de cada módulo, de integración en `core/tests/` y benchmarks con criterion en `core/benches/`.
- **Antes de entregar**: confirmar que pasan `cargo build --release` y `cargo test`.

## Comandos

```
cargo test
cargo bench -p tally-core
cargo build --release
cargo run -p tally-ffi --example seed -- <carpeta vacía>
```

`ffi/examples/seed.rs` llena una carpeta nueva con ~18 meses de movimientos inventados y un presupuesto, solo con el API público (siempre los mismos; comercios con nombres inventados; se niega a usar una carpeta con datos). La app no trae datos de ejemplo: `Store` borra la carpeta `TallySample` y la llave `sampleData` que dejaron builds de TestFlight anteriores a 1.0.

## Registro automático de gastos

- **Atajo de Wallet** ("nice to have"): una automatización de Atajos con el disparador "Transacción" manda el monto y el comercio a la app. Solo detecta pagos con Apple Pay.
- **FinanceKit**: solo da acceso a Apple Card, Apple Cash y Savings, y requiere un permiso especial de Apple, así que no sirve para tarjetas Santander.
- **Santander México**: no tiene una API pública de movimientos. La opción es importar el estado de cuenta, usando `Ledger::append_all` para guardar todo con una sola escritura.

## Plan

1. ✅ Esqueleto: core con su almacenamiento.
2. ✅ Fechas, carteras, transferencias, categorías con tipo, nombres, moneda.
3. ✅ GitHub Actions con macOS, XcodeGen y firma; instalada con TestFlight.
4. Migración a SwiftUI:
   - ✅ Fase 1: lógica en `ffi/` con UniFFI; se borró la app de Slint (sigue en el historial de git: paleta, íconos, categorías de fábrica y traducciones).
   - ✅ Fase 2: compilar `ffi` como librería estática y generar el Swift en CI.
   - Fase 3: pestañas nativas, movimientos por periodo, carteras con saldo, ajustes de solo lectura y moneda.
   - Fase 4: formularios, carteras, ajustes, SF Symbols y español.
5. Xcode 27 para el Duo a pantalla completa.
6. El Atajo de Wallet: ✅ la acción "Agregar movimiento"; falta probar la automatización con el disparador "Transacción".
7. La importación de estados de cuenta de Santander.
8. Diseño y publicación.
