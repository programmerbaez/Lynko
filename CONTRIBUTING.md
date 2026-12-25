# Contribuir a Lynko

## Flujo de trabajo
- Trabaja en una rama descriptiva basada en `main`.
- Ejecuta `cargo fmt --all -- --check`, `cargo clippy --locked --all-targets -- -D warnings`, `cargo test --locked` y las pruebas Perl/Shell indicadas en BUILDING.md.
- En macOS, ejecuta `bash Compilar.command` y conserva `Compilacion.log` si falla.
- No cambies identificadores, esquemas persistentes, datos de usuario ni firmas sin una migración revisada.
- No publiques releases desde ramas de trabajo.
- Añade pruebas para cada corrección y describe límites de plataforma.

## Cambios de seguridad
No añadas secretos, certificados, perfiles privados, archivos .env ni datos reales. No uses shell para interpolar rutas; pasa argumentos separados a los procesos.
