# Compilar Lynko 1.6.0

## Requisitos macOS
- macOS 12.7.6 o posterior para el producto.
- Xcode Command Line Tools o Xcode con SDK macOS y `swiftc`.
- Rust/Cargo estable compatible con el proyecto (MSRV del crate: 1.70).
- Perl 5, Bash, `lipo`, `codesign`, `PlistBuddy`, `zip` y utilidades estándar de macOS.
- Para pruebas de integración opcionales: PHP/Xdebug y servicios correspondientes.

## Compilación
```sh
bash Compilar.command
```
Genera `dist/Lynko.app`, ejecuta pruebas Rust y validaciones FFI y firma ad hoc. `LYNKO_PACKAGE=1` evita abrir la aplicación. Los registros se escriben en `Compilacion.log`. No compiles con sudo.

## Arquitecturas
El script construye Rust y Swift para la arquitectura nativa detectada. Intel usa `x86_64-apple-darwin`; Apple Silicon usa `aarch64-apple-darwin`. No se crea Universal automáticamente. No reutiliza una biblioteca estática de otra arquitectura. El respaldo Intel precompilado no se elimina mientras no exista una alternativa Intel validada y documentada.

## Validaciones locales
```sh
rustfmt --edition 2021 --check build.rs src/bin/lynko.rs
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
perl tests/updates.pl
perl tests/php-resolver.pl
bash tests/build-script.sh
```

## CLI

El ejecutable se incluye en `Lynko.app/Contents/Resources/cli/lynko`. Para invocarlo como `lynko`, crea un enlace simbólico en un directorio de tu PATH:

```sh
mkdir -p "$HOME/.local/bin"
ln -sf "/Applications/Lynko.app/Contents/Resources/cli/lynko" "$HOME/.local/bin/lynko"
```

Comprueba que `$HOME/.local/bin` esté incluido en `PATH`. La CLI 1.6.0 es de solo lectura; start/stop y logs por proyecto siguen en la interfaz.

## Monterey
GitHub Actions usa un runner macOS moderno. Eso no prueba el comportamiento en Monterey 12.7.6. Antes de una publicación Intel se debe compilar y probar en un Mac Intel real con Monterey: build limpio, inicio, persistencia, FFI, servicios, firma local, ZIP, actualización y reversión. Registrar versiones de Xcode/SDK/Swift/Rust y arquitectura.
