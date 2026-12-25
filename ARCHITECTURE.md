# Arquitectura

## Componentes
- Aplicación macOS: SwiftUI/AppKit, persistencia SQLite y servicios locales.
- Núcleo Rust: biblioteca estática `liblynko.a`, supervisor de procesos y SMTP, expuesta mediante `Bridge.h`.
- Recursos: scripts Shell/Perl/PHP invocados con rutas absolutas y argumentos separados.
- Datos: `~/Library/Application Support/Lynko`; SQLite `lynko.sqlite`, servicios, runtimes y registros.
- CLI inicial: binario Rust `lynko`, solo consultas seguras; no crea un segundo supervisor.

## Límites de plataforma
El mínimo declarado permanece macOS 12.7.6. La CI en macOS 14 valida compilación con SDK moderno, no ejecución ni compatibilidad completa en Monterey. Se requiere equipo Intel real con Monterey 12.7.6 para certificación x86_64, firma, instalación y actualización. ARM64 es un artefacto de CI, no una garantía de soporte validado.
