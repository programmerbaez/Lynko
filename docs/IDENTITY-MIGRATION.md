# Migración de identidad — Lynko 1.2.0, build 20

## Antes del primer arranque
1. Detén PHP, colas, Node, motores de bases de datos, Caddy y túneles. Espera a que finalicen y sal de la aplicación con ⌘Q.
2. Conserva un respaldo externo y privado de Application Support/Faro, las preferencias y las credenciales importantes. La copia de SQLite desde Acerca de **no** incluye todos esos datos.
3. Actualiza el código y ejecuta Compilar.command con Cargo instalado. No se necesita Homebrew. La compilación exige los símbolos declarados en Bridge.h; el archivo Intel anterior se retiró por incompatibilidad.

## Qué ocurre en el primer inicio
La preparación se ejecuta antes de crear modelos SwiftUI, iniciar SMTP o leer preferencias.
- Instalación nueva: crea únicamente Application Support/Lynko.
- Instalación anterior: traslada la carpeta Faro completa a Lynko dentro del mismo Application Support. Se preservan archivos, permisos inherentes, SQLite y WAL, UUID, correos, registros, datos de motores, cachés, config, tls y runtimes. No se hace copia/merge de bases.
- El traslado deja un enlace simbólico Faro → Lynko, necesario para rutas absolutas guardadas, configuraciones, binarios compilados con el prefijo antiguo y referencias históricas. No es una segunda copia. Si se interrumpe entre el traslado y el enlace, el marcador permite recuperarlo en el siguiente inicio.
- Si ambas carpetas son independientes, existe un enlace ajeno o se detecta una instancia/algún PID de base de datos activo, se detiene el inicio y se informa del conflicto. No se mata ningún proceso. Un PID reutilizado puede exigir revisión manual; esta comprobación no detecta todos los posibles procesos huérfanos. Detén todos los servicios antes de migrar.
- UserDefaults se copia una sola vez de dev.baez.Faro a dev.baez.Lynko sin sobrescribir preferencias presentes. Se conserva el dominio original. Se adapta el tamaño de ventana y las rutas de runtimes administrados. El permiso de notificaciones puede requerir autorización nuevamente por el nuevo Bundle Identifier.
- Keychain copia las cuentas conocidas del servicio histórico al nuevo servicio, verifica la lectura de la copia y conserva originales. macOS puede pedir autorización. No se cambia la contraseña de ningún motor ni se borran archivos privados preexistentes.

## Compatibilidad intencional
Los nombres utilizados por nuevas instalaciones son Lynko: carpeta, Bundle Identifier, biblioteca Rust, variables, prefijo de correo, helpers PHP, etiquetas de hosts y usuarios SQL. Los identificadores históricos de correo siguen siendo válidos; no se renombran EML ni se modifican .env de los proyectos. El alias PHP anterior sigue disponible. Para Xdebug con xdebug.trigger_value fijado al valor histórico, actualiza manualmente el valor a Lynko o conserva el disparador anterior al construir la URL. Las entradas antiguas de /etc/hosts se dejan intactas sin autorización; pueden retirarse desde Lynko. MySQL/PostgreSQL existentes conservan sus usuarios y bases reales, no se ejecutan ALTER USER ni renombres de clústeres por este cambio. Las contraseñas, certificados y claves privadas existentes se conservan.

El actualizador nuevo acepta dev.baez.Lynko. El actualizador de una versión antigua no aceptará ese nuevo identificador; la transición debe hacerse compilando o instalando manualmente una aplicación de confianza. No abrir ambas aplicaciones a la vez. Para volver a la versión anterior, detén todo y restaura un respaldo anterior a la migración; no dependas del alias para revertir preferencias o nuevos clústeres.

## Verificación
En macOS Monterey Intel:
- bash Compilar.command
- bash tests/identity.sh (datos sintéticos: traslado, repetición, recuperación y rutas especiales, rechazo de conflicto y PID activo)
- bash tests/persistence.sh
- bash tests/build-script.sh (simulada)
- bash tests/catalog.sh; bash tests/mail.sh; perl tests/php-resolver.pl; perl tests/updates.pl; bash tests/install-update.sh

Comprueba proyectos y sus versiones PHP/Node, bandeja histórica, preferencias, credenciales, datos de motores, certificados y cierre. No elimines el alias ni el respaldo hasta estar seguro de que ninguna configuración depende de ellos. La compilación y el acceso real al Keychain requieren macOS y no se han validado en el entorno Linux.
