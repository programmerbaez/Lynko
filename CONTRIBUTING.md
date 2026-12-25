# Contribuir a Lynko

## Flujo de trabajo
- Trabaja en una rama descriptiva basada en `main`.
- Ejecuta `rustfmt --edition 2021 --check build.rs src/bin/lynko.rs`, `cargo clippy --locked --all-targets -- -D warnings`, `cargo test --locked` y las pruebas Perl/Shell indicadas en BUILDING.md.
- En macOS, ejecuta `bash Compilar.command` y conserva `Compilacion.log` si falla.
- No cambies identificadores, esquemas persistentes, datos de usuario ni firmas sin una migración revisada.
- No publiques releases desde ramas de trabajo.
- Añade pruebas para cada corrección y describe límites de plataforma.

## Cambios de seguridad
No añadas secretos, certificados, perfiles privados, archivos .env ni datos reales. No uses shell para interpolar rutas; pasa argumentos separados a los procesos.

## Protección recomendada del repositorio

Configurar manualmente en GitHub (no aplicada por esta fase):
- Proteger `main` y exigir Pull Request; prohibir force-push y eliminación de la rama.
- Exigir los checks `Rust quality`, `Shell and Perl` y `Native macOS packaging` antes de integrar.
- Exigir al menos una aprobación independiente cuando haya colaboradores disponibles.
- Descartar aprobaciones obsoletas al actualizar el PR.
- Restringir la creación de etiquetas de versión y la publicación de Releases a mantenedores.
- No activar publicación automática ni auto-merge.
