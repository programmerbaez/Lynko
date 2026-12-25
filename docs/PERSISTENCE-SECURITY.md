# Persistencia, migraciones y seguridad — P03

## Inventario del repositorio

Desde 1.2.0 build 20, la identidad activa es dev.baez.Lynko y ~/Library/Application Support/Lynko. Consulta [la guía de migración](IDENTITY-MIGRATION.md) para el traslado y los mecanismos de compatibilidad históricos.

| Almacén | Ubicación / clave | Tipo y criticidad | Tratamiento |
|---|---|---|---|
| Catálogo | sites.json | Crítico, estructurado | Se conserva; se añade UUID y se importa en SQLite |
| Correos | Mail/*.eml | Crítico, archivos de usuario | Permanecen fuera de SQLite |
| Logs PHP | <puerto>.log y dumps | Diagnóstico | Se conservan |
| Logs herramientas | tool-*.log y Actualizacion.log | Diagnóstico | Se conservan |
| Runtimes | Runtimes/php y Runtimes/node | Reconstruible, costoso | Fuera de SQLite |
| Catálogos | catalog/* | Caché reconstruible | Se conservan |
| Motores | mysql, postgres, redis | Datos críticos | No se toca automáticamente |
| Secretos | mysql/password, mysql/admin, redis/password, laravel.env, client.cnf | Secretos | Se trasladan con la carpeta de datos; nunca se registran |
| Certificados | certs y archivos de confianza local | Sensibles | No se modifica automáticamente |
| Actualizador | Updates, Actualizacion.log, temporales | Temporal/recuperable | No es fuente de datos de proyectos |
| Preferencias | UserDefaults: php, autoSites, autoUpdates, checkedAt, glass, lastSite y otras | Configuración | Copia compatible a SQLite |
| Preferencias por proyecto | debug.<root>, dumps.<root>, startup.<root> | Configuración | Copia desde UserDefaults; aún activa allí |
| Correo | openedMail, mailAssignments, mailAlerts | Metadatos de usuario | Copia desde UserDefaults |

Los nombres de preferencias pueden variar y pueden existir claves adicionales. La importación copia la representación actual de UserDefaults excepto claves que contengan password, token, secret o credential. No se inspeccionó el equipo del usuario ni se movieron datos durante el inventario.

## SQLite

- Archivo lynko.sqlite en Application Support/Lynko.
- SQLite del sistema; sin paquete externo.
- WAL, foreign_keys, synchronous FULL y busy timeout.
- Directorio 0700 y archivo 0600.
- PRAGMA user_version controla esquema; migración inicial en BEGIN IMMEDIATE/COMMIT con rollback.
- Tablas: projects, project_preferences, runtimes, services, ports, preferences, operations, mail_metadata (esquema preparado; todavía no se importa el índice del buzón), migration_history y backup_history.
- Se rechaza una versión de esquema futura.
- sites.json permanece como espejo compatible; SQLite aún no es la única fuente de verdad.

## Identidad de proyectos

Se agrega UUID al modelo Codable. Un catálogo antiguo recibe UUID al importarse y se copia antes de reescribirse. La identidad se conserva mientras el objeto Site con ese UUID se conserve. No se ha implementado un marcador dentro de las carpetas de proyectos ni una reconciliación automática al mover directorios. No se fusionan proyectos por nombre.

## Keychain y secretos

LynkoKeychain usa Generic Password con servicio dev.baez.Lynko (copia de las cuentas conocidas desde dev.baez.Faro, sin eliminar las originales) y accesibilidad AfterFirstUnlock. La API permite almacenar, leer y eliminar por cuenta. En el primer inicio copia las credenciales heredadas detectadas (mysql/password, mysql/admin, postgres/password, redis/password y valores *_PASSWORD de laravel.env) al Keychain cuando no existe ya una entrada. Los servicios todavía leen los archivos históricos; la copia no los elimina ni los reemplaza. Se conserva el origen para evitar interrupciones. El diagnóstico informa de esos archivos sin leer ni mostrar su contenido. Los respaldos no incluyen secretos de Keychain.

## Respaldos

La API actual crea una copia SQLite, fuerza checkpoint WAL y ejecuta PRAGMA integrity_check sobre el archivo temporal. Comprueba espacio libre y registra metadatos en backup_history. Un JSON lateral indica versión y que no incluye secretos de Keychain. La restauración requiere confirmación explícita, valida integridad y conserva una copia previa. La pantalla Acerca de permite crear un respaldo manual.

Limitación: es un respaldo de SQLite, no un paquete completo de recuperación. No incluye Mail, runtimes, motores de datos, certificados, secretos ni todos los logs. No debe ser el único respaldo de instalación.

## Correo

El parser Perl recibe la raíz del buzón, resuelve rutas y rechaza enlaces simbólicos, archivos fuera de Mail y archivos mayores al límite solicitado. El visor WebKit ya utiliza almacén no persistente, JavaScript desactivado, CSP restrictiva y bloquea navegación no local. SMTP sigue limitado a loopback y 10 MiB por mensaje. Faltan pruebas de regresión MIME adversarial.

## Actualizaciones

El flujo existente verifica URL de GitHub Releases, tamaño, SHA-256, Bundle Identifier, versión, arquitectura, sistema mínimo y firma de código. El SHA-256 proviene del mismo proveedor que entrega el ZIP; no es una firma independiente del manifiesto. No se añadió clave pública porque no hay clave privada de publicación aprovisionada fuera del repositorio. Protección anti-downgrade, primer arranque y rollback automático completo siguen pendientes.

## Compatibilidad y estado

- macOS 12.7.6+; Intel x86_64 y Apple Silicon según artefactos existentes.
- Bundle Identifier nuevo; rutas históricas válidas mediante alias de compatibilidad.
- Esquema SQLite 2; build 20, versión 1.2.0.
- La compilación y pruebas deben ejecutarse en macOS. No se certifica hasta ejecutar bash Compilar.command, cargo test --locked, bash tests/mail.sh, bash tests/persistence.sh y ensayos de migración/restauración con copias aisladas. Las pruebas Bash/Perl y la simulación de compilación pasaron en Linux; la migración Swift, Keychain y compilación nativa deben verificarse en macOS.
