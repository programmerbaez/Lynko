# Instrucciones para agentes

- Mantén macOS 12.7.6 como mínimo declarado y conserva x86_64 Intel.
- No elimines ni sustituyas una biblioteca Intel precompilada sin alternativa verificada.
- No cambies CFBundleIdentifier ni rutas de datos sin migración aprobada.
- No publiques releases automáticamente ni firmes con credenciales inexistentes.
- Ejecuta pruebas Rust, Perl y Shell; valida Swift en macOS.
- No afirmes que macOS moderno certifica Monterey.
- CLI: no ejecutes comandos de usuario mediante shell ni dupliques el supervisor de procesos.
- Preserva bases de datos y preferencias existentes.
