# Registro de cambios\n\n## 1.6.0 — Automatización, CLI, integración continua y distribución (P07)\n\n- Se centraliza la versión visible de la aplicación en `VERSION` y se valida contra `Info.plist`; build interno incrementado a 24.\n- Se endurece la compilación macOS con comprobaciones de dependencias, Swift, SDK, arquitectura, target mínimo, FFI, recursos, metadatos, Mach-O y firma ad hoc.\n- Se añade CLI Rust inicial de solo lectura: versión, ayuda, Doctor, estado, listado de proyectos/servicios y detección PHP; salida JSON en consultas compatibles. Las acciones start/stop y logs quedan explícitamente fuera del alcance inicial.\n- Se incorpora CI para formato, Clippy, pruebas y build Rust, validaciones Shell/Perl, auditoría de dependencias y compilación del bundle en macOS 14.\n- Se automatiza ZIP, SHA-256 y manifiesto de distribución. No se publican releases automáticamente.\n- Se documentan límites de firma ad hoc, validación Intel/Monterey y el proceso manual de publicación.\n

## 1.5.0 — Lynko Doctor, Monitor y herramientas profesionales (P06)

- Se agrega Lynko Doctor con comprobaciones locales de macOS, arquitectura, espacio, Application Support, herramientas Apple, Swift, Rust/Cargo, MacPorts, Homebrew opcional, PHP, Node.js, npm, Composer, extensiones PHP, certificados, hosts, servicios, almacenamiento y proyectos.
- Diagnóstico de proyecto Laravel: ruta, artisan, .env sin exponer su contenido, APP_KEY por presencia, public, storage, bootstrap/cache, dependencias y puerto local.
- Resultados con estado, severidad, evidencia, causa probable y solución sugerida.
- Monitor con CPU, memoria y tiempo transcurrido por PID supervisado; se deduplican PID compartidos entre supervisores y se omiten procesos que ya no existen.
- Visor unificado de registros con límite de lectura de 256 KiB por archivo, búsqueda, filtros por origen y nivel, seguimiento pausado/reanudado y exportación local con redacción de valores sensibles.
- Informe de diagnóstico local bajo demanda, sin envío remoto y con rutas de proyectos omitidas por privacidad.
- Las comprobaciones son de solo lectura: no ejecutan migraciones, instalaciones ni comandos destructivos. Las reparaciones automáticas quedan para la siguiente iteración.
- Build 23, versión 1.5.0, compatible con objetivo macOS 12.7.6 Intel y Apple Silicon.
- Alcance aún pendiente: diagnóstico autenticado de motores/HTTP, estado real de migraciones y scheduler/colas, detección y gestión profunda de Xdebug/DBGp, reparación adicional, filtros y paginación avanzada, mejoras específicas del visor de correo y Dumps, y auditoría integral de accesibilidad.

## 1.4.0 — Administración de servicios y bases de datos (P05)

- Panel central de inventario y diagnóstico de servicios existentes, reutilizando Tools como único supervisor de procesos.
- Detección de ejecutables, versión, arquitectura, origen de instalación, puertos, rutas de datos, uptime y último error cuando está disponible.
- Respaldos lógicos manuales MySQL y PostgreSQL por proyecto con `mysqldump` / `pg_dump`, credenciales en archivos temporales 0600, archivos de respaldo 0600, SHA-256 y metadata independiente; no usa root para el dump.
- Catálogo de respaldos con validación básica de archivo/metadata, eliminación confirmada y asociación no secreta de motor/base/usuario/host/puerto por proyecto. No se modifican .env ni se almacenan contraseñas en perfiles.
- No se copian directorios de datos activos como si fueran respaldos consistentes. Restauración SQL automática, gestión avanzada de usuarios/roles, conexión Keychain, importación destructiva controlada, retención, diagnóstico profundo de Caddy/certificados y cierre automático de túneles siguen pendientes.
- No se modifican archivos .env de proyectos ni se exponen túneles automáticamente.


## 1.3.0 — Gestión de entornos y runtimes (P04)

- Inventario de PHP y Node.js con comprobación de ejecución, arquitectura, origen, php.ini y extensiones activas.
- Clasificación de runtimes Lynko, MacPorts, manuales, sistema, externos, incompatibles y dañados. Instalaciones externas de solo lectura.
- Perfil PHP/Node por proyecto sin sustituir la preferencia global.
- Parser versionado de lynko.json schema 1 con validación de rutas públicas y protección contra traversal/enlaces simbólicos.
- Se conservan los catálogos existentes. No se ejecutan instalaciones npm/Composer al importar proyectos.
- Validación nativa en macOS Monterey Intel y pruebas integrales pendientes en equipo de destino.


## 1.2.0 — Persistencia y seguridad (en desarrollo)

- Base SQLite local con migraciones transaccionales y esquema versionado para proyectos, preferencias, runtimes, servicios, puertos, operaciones y respaldos.
- UUID persistentes para proyectos; el catálogo JSON histórico se conserva y se respalda antes de reescribirlo para añadir identidad.
- Importación de preferencias UserDefaults en Property Lists codificadas, excluyendo claves cuyo nombre sugiera secretos. UserDefaults sigue siendo la fuente activa para vistas existentes.
- Copia de credenciales históricas detectadas al Keychain, sin borrar los archivos originales ni cambiar todavía el consumo de servicios.
- Validación de integridad SQLite, checkpoint WAL y restauración controlada con copia previa.
- Parser de correo restringido al directorio Mail, con rechazo de enlaces simbólicos, rutas externas y mensajes por encima del límite.
- Build 20: nueva identidad dev.baez.Lynko y carpeta Application Support/Lynko. Traslado inicial de la carpeta histórica, enlace de compatibilidad recuperable, migración no destructiva de preferencias y copia de credenciales conocidas a Keychain con el nuevo servicio.
- Compilar.command reconstruye Rust automáticamente, verifica arquitectura y exportaciones FFI. Se retira el archivo Intel obsoleto que no incluía job_snapshot y mail_state.
- Identidad activa Lynko en Cargo, scripts, correo, dumps, depuración y nuevos clústeres SQL. Compatibilidad con identificadores históricos de correo, llamadas PHP, rutas y usuarios SQL existentes; la edición de hosts sigue requiriendo autorización.
- Se corrige la llamada tools.local inexistente en el menú de cierre. La primera actualización desde otra identidad es manual; no se ha publicado una release.
- Límites: migración histórica incompleta; respaldos no empaquetan aún todos los archivos externos; servicios siguen leyendo credenciales históricas; actualizador depende de HTTPS + SHA-256 de GitHub Releases + validación local de firma de código, sin manifiesto firmado independiente.

# Lynko 1.1.0

Motor de procesos y servicios con supervisión explícita, control de ciclo de vida y comprobaciones de disponibilidad.

## Novedades

- Se incorpora un Process Manager en Rust para sitios PHP y trabajadores de cola Laravel. Mantiene identidad interna, propietario, ejecutable, PID asociado a un Child supervisado, puerto, grupo propio, inicio, uptime, código de salida, estado y último error.
- Se expone un snapshot JSON por FFI para que SwiftUI consuma el estado observado en vez de inferirlo únicamente desde PID o memoria local.
- Los estados incluyen starting, running, healthy, degraded, stopping, failed y stopped; las transiciones se validan y los procesos fallidos no se reinician automáticamente.
- PHP no se considera listo hasta responder a una petición HTTP local. Las colas se consideran activas solo mientras el proceso supervisado permanezca vivo.
- Los procesos Rust se inician en su propio grupo. La detención envía SIGTERM, espera un plazo acotado y solo escala a SIGKILL si el grupo sigue siendo verificable como propio. Las colas Laravel reciben hasta 30 segundos para terminar el trabajo en curso.
- Las llamadas de inicio, detención y cierre del motor se ejecutan fuera del hilo principal. Command+Q y el actualizador esperan el cierre del motor antes de continuar, con un límite global.
- El supervisor Swift registra PID, inicio, salida y error de los procesos auxiliares. Incorpora detención escalonada (hasta 30 segundos para bases de datos), comprobaciones de MySQL, PostgreSQL, Redis y Caddy, y reinicio manual sin crear una segunda instancia. No interrumpe una inicialización de base de datos.
- SMTP conserva su listener con cierre ordenado y comprobación de saludo. El listener DBGp ahora acepta cancelación explícita.
- No se persisten PID como prueba de actividad. Los estados de procesos se reconstruyen desde procesos hijos supervisados al iniciar Lynko.

## Límites conocidos de esta entrega

- La arquitectura es incremental: Rust administra PHP y queue:work; Swift administra Node.js, bases de datos, Caddy, túneles y utilidades. No se ha trasladado todavía cada servicio a un único backend FFI.
- La comprobación de PostgreSQL y Caddy confirma conectividad TCP local; no sustituye una consulta autenticada ni una validación completa de Caddyfile. Node y los workers se supervisan por vida del proceso porque sus puertos pueden ser dinámicos o inexistentes.
- No hay recuperación automática. La política predeterminada es desactivada para evitar duplicar trabajos o escrituras. El grafo de dependencias todavía es declarativo/manual y no se almacena en una base de datos.
- La detención del listener SMTP espera a su hilo de aceptación; las sesiones SMTP existentes tienen sus propios timeouts y no se bloquean durante el cierre de la interfaz.
- La compilación Swift/FFI, las pruebas de servicios y la ejecución en macOS Monterey Intel deben validarse en el Mac de destino. Esta rama no publica una release.

## Pruebas añadidas

- Doble arranque y exclusión mutua del identificador/puerto.
- Proceso terminado inesperadamente.
- Detención de un grupo propio y escalado tras ignorar SIGTERM.
- Validación de respuesta HTTP y transiciones inválidas.
- Snapshot de identidad y política de reinicio desactivada.

# Lynko 1.0.2

Estabilización integral enfocada en límites de espera de procesos, manejo de errores y confiabilidad de operaciones externas.

## Correcciones

- El resolvedor de PHP captura la salida en un archivo temporal en lugar de esperar la tubería hasta EOF; impone un límite global de 8 segundos y finaliza procesos que exceden ese plazo.
- El actualizador captura la salida sin depender de una tubería y aplica un límite de ejecución explícito; las descargas verificadas disponen de hasta 330 segundos para completar.
- Se incrementa la compilación a 17 y se mantiene la compatibilidad mínima con macOS Monterey 12.7.6.

## Validación pendiente en macOS

La compilación Swift/AppKit, la integración FFI y el comportamiento de los procesos de servicios deben validarse en un Mac. No se publica una release en esta fase.

# Lynko 1.0.1

Actualización con mejoras de análisis de proyectos, interfaz y compatibilidad al compilar PHP.

## Novedades

- Analizador masivo en Sitios para incorporar proyectos Laravel de forma secuencial con progreso; las rutas se normalizan para evitar duplicados.
- Detección recursiva de proyectos Laravel.
- Interfaz renovada con identidad azul adaptable y superficies unificadas. La apariencia claro/oscuro puede configurarse en Ajustes.
- Corregidos los atajos y el ciclo de eliminación de sitios.
- El catálogo PHP usa la consulta rápida de paquetes instalados en MacPorts para evitar esperas agotadas.
- Compilación de PHP compatible con iconv y libxml2 recientes de MacPorts; PHP 7.0 usa libxml2 y zlib de MacPorts.
- Biblioteca Rust empaquetada para Intel actualizada con el símbolo `mail_stop` faltante.

## Compatibilidad

Requiere macOS Monterey 12.7.6 o posterior. Se conservan el identificador de la aplicación, las preferencias y la carpeta de datos de las versiones anteriores.

# Lynko 1.0.0

Lynko reúne tus proyectos Laravel, las versiones de PHP y Node.js, los servicios locales y el correo de prueba en una aplicación nativa para macOS.

## Novedades

- Consulta los sitios activos, los procesos PHP y el correo sin leer desde el nuevo panel General.
- Pulsa ⌘K para abrir un proyecto, cambiar de sección o ejecutar una acción sin dejar el teclado.
- Arrastra tu primer proyecto Laravel a Sitios y recarga la vista previa desde su barra de navegación.
- Identifica errores y advertencias en la consola, copia la salida y consulta avisos sin que se desplace el contenido.
- Personaliza la transparencia y el inicio automático desde Ajustes (⌘,). La interfaz respeta las preferencias de movimiento y transparencia de macOS.

## Compatibilidad

Requiere macOS Monterey 12.7.6 o posterior. Se conservan el identificador de la aplicación, las preferencias y la carpeta de datos de las versiones anteriores.
