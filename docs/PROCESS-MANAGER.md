# Motor de procesos y servicios de Lynko

## Arquitectura incremental

La gestión se divide en dos supervisores coordinados por la interfaz:

- **Rust (src/process.rs)** administra los procesos PHP de sitios y queue:work. Posee el std::process::Child, su grupo de procesos, identidad interna, propietario, ejecutable, puerto, archivo de registro, instante de inicio, estado, código de salida y error. El Child es la referencia primaria de identidad; el PID solo es un dato asociado mientras ese hijo siga supervisado.
- **Swift (Tools.swift)** administra procesos auxiliares que ya se iniciaban mediante Foundation Process: Node.js, MySQL, PostgreSQL, Redis, Caddy, cloudflared, instaladores y utilidades. Conserva el objeto Process y verifica que siga siendo el mismo objeto antes de escalar una detención.
- **SwiftUI (Lynko.swift, MenuBar.swift, Panels.swift)** muestra el snapshot de Rust y el estado del supervisor Swift. No controla procesos con killall, pkill ni PID recuperados de preferencias.

La separación evita una migración de alto riesgo de todos los servicios en una sola fase. El siguiente paso arquitectónico será hacer que los servicios auxiliares registren sus dependencias y capacidades en el mismo contrato, sin cambiar de golpe los comandos existentes.

## Interfaz FFI

Bridge.h expone:

- run_job(...): crea el sitio PHP o la cola Laravel, registra el proceso y devuelve error hasta que el proceso se confirme.
- job_state(port, stop): consulta el estado o solicita detención. En el caso de detención devuelve si el proceso continúa activo.
- job_snapshot(): devuelve un arreglo JSON con identidad, propietario, ejecutable, PID, puerto, tipo, estado, inicio, uptime, código de salida, último error, registro y política de reinicio.
- shutdown_jobs(): solicita el cierre ordenado de todos los procesos Rust y devuelve errores en texto.
- mail_state(port): comprueba el saludo SMTP local.
- mail_stop(): solicita el cierre del listener SMTP.
- debug_action("stop"): cancela la escucha DBGp.

Swift libera las cadenas FFI con release_reply. Las operaciones potencialmente lentas se ejecutan en una cola serial de ciclo de vida, fuera del hilo principal.

## Estados y transiciones

| Estado | Significado |
| --- | --- |
| starting | El proceso se creó y todavía no pasó su comprobación inicial. |
| running | El proceso supervisado sigue vivo; no implica salud de red. |
| healthy | La comprobación de disponibilidad específica tuvo éxito. |
| degraded | El proceso sigue vivo, pero la comprobación de disponibilidad falló. |
| stopping | Se solicitó cierre y se espera su terminación. |
| stopped | El cierre solicitado fue confirmado. |
| failed | Terminación inesperada o error al supervisar. |

Las transiciones se validan. Un proceso que sigue vivo pero no responde HTTP no se presenta como saludable. Un proceso que terminó con código cero sin que Lynko solicitara su cierre se clasifica como terminación inesperada.

## Inicio y comprobaciones

- **PHP:** se verifica la raíz Laravel, se comprueba el puerto y se inicia el servidor. La operación solo informa éxito tras una respuesta HTTP válida en loopback. La espera inicial tiene límite de cinco segundos.
- **Cola Laravel:** se inicia queue:work --sleep=2 --tries=1. No hay reinicio automático; el estado depende del proceso hijo.
- **MySQL:** el supervisor Swift comprueba el saludo inicial del servidor en 127.0.0.1:13306.
- **PostgreSQL:** se comprueba la conectividad TCP en 127.0.0.1:15432. No se ejecuta una consulta autenticada en este paso.
- **Redis:** se envía PING; cuando hay contraseña local, se autentica primero.
- **Caddy:** se exige proceso activo y conexión TCP al listener HTTPS local. La validez completa del archivo Caddyfile no se vuelve a analizar durante cada comprobación.
- **SMTP:** se comprueba el saludo 220 en 127.0.0.1:1025.
- **Node y túneles:** se supervisa el proceso. La comprobación HTTP no es universal porque el puerto de desarrollo es dinámico y los comandos install/build son trabajos finitos.
- **DBGp:** el listener se puede detener explícitamente. La conexión de Xdebug tiene timeouts propios.

Las comprobaciones se ejecutan fuera del hilo principal y se actualizan con frecuencia moderada. No se usa un ciclo de polling continuo de alta frecuencia.

## Detención, grupos y seguridad

Rust inicia cada proceso en un grupo propio mediante CommandExt::process_group(0). Para detenerlo:

1. Comprueba el objeto hijo supervisado y su estado.
2. Verifica que el grupo del PID coincide con el grupo creado para ese proceso.
3. Envía SIGTERM.
4. Espera un plazo limitado (dos segundos para servicios ordinarios; hasta treinta segundos para workers Laravel).
5. Si sigue vivo, vuelve a verificar el grupo y envía SIGKILL.
6. Confirma la terminación con try_wait; conserva error si no puede confirmarla.

Swift solicita terminación al objeto Process. La escalada comprueba el mismo objeto y PID antes de enviar SIGKILL. Las bases de datos disponen de hasta treinta segundos para cerrar y no se detienen mientras service.sh no haya completado su inicialización (marcador service.pid posterior al inicio). Si la inicialización sigue en curso, el cierre de Lynko se cancela en lugar de matar el servicio. No se usa un PID guardado en disco para terminar procesos. Si la identidad no se puede verificar, el supervisor prefiere informar un error a terminar un proceso ajeno.

## Políticas de recuperación

La política predeterminada es **sin reinicio automático**. No se reintentan automáticamente PHP, colas, bases de datos ni tareas Node. Los reinicios manuales comprueban que la instancia anterior haya terminado antes de crear otra. Esto evita duplicar trabajos, migraciones, compilaciones o escrituras.

## Persistencia y reconciliación

sites.json sigue siendo la fuente de configuración de proyectos. No se persisten PID ni se restauran estados de ejecución desde disco. El snapshot Rust se crea desde los hijos supervisados de la instancia actual; los procesos que sobrevivieran a un cierre inesperado no se adoptan ni se terminan por coincidencia de PID.

## Registros y diagnóstico

- PHP y workers escriben en el registro por puerto.
- Los servicios auxiliares usan tool-<clave>.log.
- La interfaz muestra PID, estado, uptime y último código/error cuando está disponible.
- El snapshot JSON permite inspeccionar el estado Rust desde un diagnóstico local.
- No compartas registros sin revisar rutas, datos de proyectos y posibles credenciales.

## Responsabilidades pendientes / límites de 1.1.0

Esta fase establece el contrato y mejora el ciclo de vida de PHP/colas y del supervisor Swift, pero no completa todavía un backend único para todos los procesos. El estado de PostgreSQL/Caddy se limita a TCP, Node no tiene health endpoint configurable, las dependencias no están modeladas como grafo ejecutable y la rotación de registros activos requiere una fase posterior. Las sesiones SMTP existentes tienen timeouts individuales. La validación de compilación y ejecución real debe hacerse en macOS Monterey Intel.

## Pruebas

Ejecuta cargo test --locked. Los tests usan procesos de fixture y puertos efímeros/controlados, sin detener bases de datos o servicios del usuario. Las pruebas SwiftUI/FFI y las pruebas reales de servicios deben repetirse en macOS.
