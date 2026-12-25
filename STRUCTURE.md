# Estructura del repositorio

- `Lynko.swift`, `Tools.swift`, `Panels.swift`, `Catalog.swift`, `Mail.swift`, `Persistence.swift`, `Identity.swift`, `Updates.swift`, `PHPResolver.swift`, `RuntimeEnvironment.swift`, `ProjectManifest.swift`, `ServiceDatabase.swift`, `DoctorMonitor.swift`, `MenuBar.swift`, `Commands.swift`, `DesignSystem.swift`, `Design.swift`: aplicación macOS.
- `src/`: biblioteca y CLI Rust.
- `Bridge.h`: contrato FFI Swift/Rust.
- `Resources/`: scripts, recursos e icono.
- `tests/`: pruebas Rust, Shell, Perl y Swift.
- `.github/workflows/ci.yml`: integración continua.
- `VERSION`, `Info.plist`, `Cargo.toml`: versión de app, metadatos del bundle y versión independiente del núcleo Rust.
- `Compilar.command`, `Empaquetar.command`: compilación y preparación local.
