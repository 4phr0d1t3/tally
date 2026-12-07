# Tally

App de finanzas personales. Primero para iOS, desarrollada desde Windows. Todos los datos se guardan solo en el dispositivo.

## Cómo trabajar con el usuario

- Responde en español, simple, conciso y preciso. Habla poco.
- Ya sabe C y está aprendiendo Rust.
- Filosofía: código rápido, portable y sin desperdicio. Usa el mínimo de dependencias y mide antes de optimizar.

## Stack

- **Rust** para todo.
- **Slint** para la interfaz. En iOS usa winit y el renderer Skia. Se descartó Dioxus porque en móvil usa una vista web, y React Native/Expo por el puente JS.
- **Almacenamiento**: archivo propio de registros binarios de tamaño fijo, sin dependencias. Se descartaron SQLite (interpreta SQL), redb (árbol y transacciones innecesarias), rkyv (reescribe todo el archivo) y bytemuck (no hace falta).
- **Fechas**: `timestamp` en UTC; el día se calcula en hora local con `chrono` (solo en `app/`, ya lo compila Slint, así que no suma crates). La lista de movimientos muestra un periodo (`View` en `main.rs`: día, semana, mes, año, últimos N días o todo; se elige tocando el título de `PeriodBar` y las flechas lo recorren) y se reconstruye completa en cada cambio, ordenada por fecha y agrupada por día. El saldo total está arriba de la pestaña Carteras.
- **Idiomas**: inglés como principal (el texto en los `.slint`) y español. Se agregarán más después.
- **Compilar para iOS**: runner de macOS en GitHub Actions (`.github/workflows/ios.yml`), con cada push: compila Rust para `aarch64-apple-ios`, XcodeGen genera el proyecto desde `ios/project.yml` (el `.xcodeproj` no se guarda), `xcodebuild` lo archiva, lo firma y lo sube a TestFlight. Bundle ID `io.github.4phr0d1t3.tally`, Team `3F58P9B34B`, en la App Store se llama "Money Tally". Los secretos del repositorio son el certificado (`.p12` y su contraseña), el perfil y la llave de API (`.p8`); sus originales están en `C:\Users\sebs\tally-signing`, fuera del repositorio. `ios/PrivacyInfo.xcprivacy` declara las APIs de "razón requerida" que usa la librería estándar de Rust.
- **Ícono**: un brote sobre una moneda de oro, en colores sólidos sin degradados (`ios/icon/tally.svg`; `tally-glass.svg` y `tally-clear.svg` son las bases para Liquid Glass con Icon Composer). Los PNG de `ios/` se generan del SVG: 1024 con Edge sin ventana y los chicos reduciéndolo (Edge no dibuja ventanas tan pequeñas).

## Estructura

- `core/`: modelo de datos y almacenamiento. No depende de la UI y no tiene dependencias en tiempo de ejecución.
  - `record.rs`: un movimiento en 32 bytes little-endian.
  - `store.rs`: archivo de slots de 32 bytes con header, compartido por todos los archivos.
  - `ledger.rs`: el archivo de registros, con el saldo total y el de cada cartera.
  - `catalog.rs`: carteras (`wallets.tly`, `TALW`) y categorías (`categories.tly`, `TALC`): nombre de hasta 24 bytes, flags, `Group` (el tipo, fijo en el código para los insights; nunca reordenar), ícono y color (bytes 26 y 27). El ícono es la posición en `Icons.list` (`app/ui/icons/badge/`, rellenos con detalles calados por máscara, generados con `python app/ui/icons/make_badges.py app/ui/icons/badge`: solo agregar al final de la lista). El color de una categoría sale de su tipo; el de una cartera lo elige el usuario. Ambos son posiciones en `Theme.palette` (solo agregar al final).
  - Tipos (`groups.tly`, `TALG`): un item por `Group`, en orden, con el nombre que puso el usuario (vacío: el de fábrica traducido, `Groups.name`) y su color (`Theme.group-color`). Los tipos en sí no cambian. El índice es el `account` o `category` del movimiento, así que nunca se borran, solo se archivan. La categoría 0 es "Otro" y no se archiva. Las transferencias usan `NO_CATEGORY`.
  - `names.rs`: nombres de los movimientos (`names.tly`, `TALN`), de hasta 32 bytes. El `note` del movimiento es su índice.
  - `money.rs`: conversión de texto a centavos y de centavos a texto. `CURRENCIES` (símbolo y separadores; solo agregar al final) y `typed_cents`, para los campos de monto que se llenan desde la derecha como caja registradora.
  - `settings.rs`: preferencias (`settings.tly`, `TALS`), un slot: la moneda.
- `app/`: interfaz en Slint (`ui/app.slint`) y `main.rs`.
  - `translations/<lang>/LC_MESSAGES/tally.po`: traducciones, que se compilan dentro del binario.

## Reglas

- **Dinero**: siempre en centavos `i64`. Nunca usar `f32` ni `f64`.
- **Formato del archivo**: un header de 8 bytes (`TALY`, versión `u16`, tamaño de registro `u16`) seguido de registros de 32 bytes. Agregar un movimiento escribe solo esos 32 bytes, editarlo sobrescribe su posición, y borrarlo lo marca con una bandera (los índices nunca se recorren). Cambiar el layout implica subir `VERSION` y escribir una migración.
- **Textos de la UI**: todos con `@tr("...")`. Cada texto nuevo se agrega a cada `.po` con `msgctxt` igual al nombre del componente (por ejemplo `"AppWindow"`).
- **Diseño iOS**: estilo `cupertino` (en `build.rs`). Respetar `safe-area-insets` y el teclado (`virtual-keyboard-size`). Áreas táctiles de al menos 44px y colores del sistema de iOS en el global `Theme`. Debe funcionar en el iPhone plegable: menos de 600px de ancho, una página y barra de pestañas; 600px o más, las dos páginas lado a lado; menos de 500px de alto, encabezado compacto. Barra estilo iOS 26: cápsula flotante (imitación de Liquid Glass, porque Slint no desenfoca) con un botón redondo **+** que abre una hoja (`AddSheet`) con el formulario de la pestaña actual. En pantalla ancha cada columna tiene su título y su **+**. Íconos SVG de trazo en `app/ui/icons/`, coloreados con `colorize`.
- **iPhone Duo e iOS 27.1**: el sistema pone sus barras en vertical a la derecha. Slint dibuja todo por su cuenta (no son componentes de UIKit), así que iOS no adapta nuestras barras: cuando el área segura derecha es mayor que la izquierda (la Dynamic Island vertical), las pestañas pasan a un riel a la derecha (`TabBar { vertical }`). Usar la `UITabBarController` oficial exigiría una app anfitriona en Swift y una plataforma propia de Slint dentro de una `UIView`; se descartó por ahora.
- **Colores de acción**: guardar siempre `Theme.save` (verde) y eliminar o archivar siempre `Theme.remove` (rojo, `remove-armed` tras el primer toque), en círculos rellenos con íconos rellenos en blanco. El azul (`accent`) es solo para elegir y navegar.
- **Tipografía y espacio**: tamaños solo del global `Type` (escala de iOS: 34, 22, 20, 17, 15, 13, 11); nunca `font-size` con un número. Texto normal 17 (`default-font-size`), secundario 15, etiquetas 13. Mayúsculas de oración en todos los textos; solo los tipos de movimiento van en mayúsculas. Campos con `TextField`/`MoneyField` (no `LineEdit` ni `ComboBox` del estilo). En filas, la altura viene de `padding` (un `min-height` dentro de un `Rectangle` no llega a la lista), y lo que se centra va en una celda propia, no con `y` calculado.
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings.
- **Tests**: unitarios dentro de cada módulo, de integración en `core/tests/` y benchmarks con criterion en `core/benches/`.
- **Antes de entregar**: confirmar que pasan `cargo build --release` y `cargo test`.

## Comandos

```
cargo test -p tally-core
cargo run -p tally
cargo bench -p tally-core
cargo build --release -p tally
cargo run -p tally --example screens -- <carpeta>
cargo run -p tally --example seed -- <carpeta vacía>
```

`examples/seed.rs` llena una carpeta nueva con ~18 meses de movimientos inventados (siempre los mismos; se niega a usar una carpeta con datos). Para abrir la app con ella: variable `TALLY_DATA_DIR=<carpeta>` (en PowerShell, `$env:TALLY_DATA_DIR="..."`).

`examples/screens.rs` dibuja la UI sin ventana, con datos de muestra, en los tamaños de los iPhone recientes y del plegable (estimados de filtraciones), y guarda un BMP por tamaño con 4 estados. Simula las áreas seguras con `inset-*` de `AppWindow` (que por defecto toman `safe-area-insets`) y dibuja el notch, la Dynamic Island o el orificio de cámara y el indicador de inicio.

En Windows hay que cerrar la app antes de recompilar, porque el `.exe` queda bloqueado. Los datos están en `%APPDATA%\Tally\ledger.tly`.

## Registro automático de gastos

- **Atajo de Wallet** ("nice to have"): una automatización de Atajos con el disparador "Transacción" manda el monto y el comercio a la app. Solo detecta pagos con Apple Pay.
- **FinanceKit**: solo da acceso a Apple Card, Apple Cash y Savings, y requiere un permiso especial de Apple, así que no sirve para tarjetas Santander.
- **Santander México**: no tiene una API pública de movimientos. La opción es importar el estado de cuenta, usando `Ledger::append_all` para guardar todo con una sola escritura.

## Plan

1. ✅ Esqueleto: core con su almacenamiento y una UI mínima con saldo, alta de gastos e ingresos, y la lista de movimientos.
2. Fechas en hora local, categorías, cuentas y notas (estas últimas en un archivo de textos aparte).
   - ✅ Carteras: pestañas Movimientos y Carteras, transferencias, saldo inicial como movimiento, archivar.
   - ✅ Fecha por movimiento (hoy por defecto) y lista agrupada por día con su total.
   - ✅ Nombres y categorías con tipo; pestaña Ajustes para editarlas. Las categorías iniciales están en `default-categories` de `app.slint` y se crean en el idioma del sistema.
3. Una interfaz más completa.
4. GitHub Actions con macOS, XcodeGen y firma para iOS.
5. Instalar en el iPhone con TestFlight.
6. El Atajo de Wallet.
7. La importación de estados de cuenta de Santander.
8. Diseño y publicación.
