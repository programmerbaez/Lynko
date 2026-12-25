<img src="Resources/LynkoMark.png" width="100" alt="Lynko">

# Lynko 2.0.0 para macOS

**Local development, simplified.**\n\n## Lynko Doctor y Monitor (1.5.0)\n\nLa sección Doctor y Monitor reúne comprobaciones de solo lectura para el sistema y cada proyecto Laravel, métricas por PID supervisado y consulta de registros recientes. Las comprobaciones se ejecutan localmente y bajo demanda; los informes se guardan solo cuando eliges una ubicación. No se ejecutan migraciones, instalaciones ni reparaciones automáticas. El visor limita la lectura a los últimos 256 KiB de cada archivo. Los procesos que desaparecen durante la medición se muestran como no disponibles.\n

**Migración de identidad (1.2.0, build 20).** Cierra Lynko/Faro con ⌘Q y detén todos sus servicios antes de compilar. En el primer inicio, Lynko traslada la carpeta histórica completa a `~/Library/Application Support/Lynko` y utiliza el identificador `dev.baez.Lynko`. Conserva un enlace simbólico histórico para rutas absolutas existentes y copia las preferencias sin sobrescribir valores nuevos. No ejecutes ambas versiones simultáneamente. Consulta [la guía de migración](docs/IDENTITY-MIGRATION.md) antes de abrir esta compilación.

Aplicación independiente para desarrollo local con Laravel. Rust gestiona PHP, SMTP y el protocolo DBGp. SwiftUI presenta el panel y controla las herramientas externas. `bash Compilar.command` siempre compila Rust desde el código con Cargo, verifica la arquitectura y todos los símbolos FFI de Bridge.h, y enlaza `liblynko.a`. Se retiró la biblioteca Intel obsoleta. No se distribuyen binarios de Herd.


## Persistencia y seguridad (1.2.0)

Lynko inicializa lynko.sqlite dentro de ~/Library/Application Support/Lynko, conserva sites.json como formato de compatibilidad y asigna UUID a cada proyecto. Las preferencias antiguas de UserDefaults se copian como Property Lists codificadas; la interfaz existente sigue leyendo UserDefaults en esta versión. El catálogo y los originales históricos no se eliminan.

La capa SQLite aplica migraciones transaccionales, modo WAL, sincronización FULL, claves foráneas y permisos restrictivos. Lynko copia credenciales históricas detectadas al Keychain sin borrar los archivos originales; los servicios siguen usando esos archivos hasta completar una migración de consumo. Las contraseñas históricas de MySQL/PostgreSQL/Redis y los archivos laravel.env no se borran ni se reemplazan automáticamente.

**Alcance de esta entrega:** P03 introduce la base y herramientas de migración, pero no declara completada la migración de cada almacén histórico. Los respaldos actuales verifican la base SQLite; todavía no constituyen una imagen completa de Mail, runtimes y datos de los motores. No incluyen secretos del Keychain. El actualizador aún no verifica un manifiesto firmado con una clave pública integrada. Consulta docs/PERSISTENCE-SECURITY.md antes de considerar esta versión lista para producción.

## Motor de procesos y servicios (1.1.0)

Lynko supervisa los sitios PHP y sus colas con un registro de procesos Rust. El panel consume sus estados observados y no conserva PID como prueba de que un servicio siga activo. Los procesos auxiliares (Node, bases de datos, Caddy y túneles) se controlan desde el supervisor Swift. Consulta la arquitectura y sus límites en docs/PROCESS-MANAGER.md.

- PHP se marca saludable solo tras recibir una respuesta HTTP local. Una cola se marca activa mientras su proceso hijo siga vivo.
- Detener un servicio solicita SIGTERM y espera. Los workers Laravel disponen de un periodo mayor para terminar el trabajo actual. SIGKILL solo se utiliza después de comprobar el grupo de procesos creado por Lynko.
- No hay reinicios automáticos. Usa Reiniciar de forma explícita para evitar trabajos duplicados y escrituras inesperadas. Lynko no interrumpe la inicialización de MySQL, PostgreSQL o Redis; si todavía no termina, cancela el cierre de la aplicación y te permite intentarlo de nuevo.
- Los estados y registros se reconstruyen al abrir la aplicación; no se reanudan procesos por PID guardados.

## Barra de menús y ejecución en segundo plano

El icono monocromático del gato aparece en la barra superior de macOS. Cerrar la ventana con el botón rojo conserva la aplicación y los sitios. Para volver, haz clic en el Dock o elige Abrir Lynko en el menú superior. Usa Salir de Lynko o ⌘Q antes de recompilar.

- Al abrir Lynko se inician los servidores PHP de los proyectos registrados. Los proyectos que agregues también se inician al guardarlos. Solo registra proyectos de confianza. Los sitios escuchan en 127.0.0.1 y conservan sus puertos.
- En Ajustes (⌘,) puedes desactivar el inicio automático. En Sitios → General puedes excluir proyectos individuales. Detener un sitio lo mantiene apagado durante la sesión. Volver a mostrar la ventana no reinicia proyectos detenidos.
- Si un sitio falla, los demás continúan. General muestra los fallos y permite reintentar. Las comprobaciones de PHP se limitan a tres simultáneas.
- El menú muestra los sitios activos, sus registros, el estado de los servicios gestionados por Lynko y el selector PHP. Cambiar el PHP predeterminado se aplica a sitios nuevos o en modo automático en su siguiente arranque.
- El correo local sigue activo en segundo plano. Las colas, Node, las bases de datos, HTTPS y los túneles públicos solo se inician manualmente. Detener todos los servidores también interrumpe los procesos Node iniciados por Lynko. El inicio de Lynko al iniciar sesión en macOS no se modifica.

## Selección de PHP

El catálogo muestra primero la caché y los ejecutables locales. Consulta las ramas de PHP en paralelo y limita la espera de MacPorts y de cada ejecutable. Si falla la red, usa Actualizar catálogo para reintentar.

Los sitios guardados con el nombre genérico php entran en modo Automático. Lynko prueba primero tu selección global y busca PHP CLI en sus instalaciones privadas, Herd, MacPorts y las demás rutas conocidas. La comprobación se hace en segundo plano. No hace falta desvincular el proyecto. Si una ruta fijada dejó de funcionar, selecciona Sitios → General → Versión de PHP → Automático o elige el ejecutable correcto. Después de iniciar verás la ruta utilizada.

Para comprobar el detector con ejecutables simulados usa `perl tests/php-resolver.pl`.

## Actualizaciones desde GitHub

La instalación que cambia el identificador a dev.baez.Lynko requiere una actualización manual desde el código fuente: la versión anterior verifica el identificador histórico. Ejecuta `bash Compilar.command` una vez. Cierra la versión anterior antes de compilar. El panel Actualizaciones consulta https://api.github.com/repos/programmerbaez/Lynko/releases/latest sin token y sigue hasta cinco redirecciones HTTPS. El botón Buscar ahora funciona bajo demanda. La consulta diaria es opcional y solo se realiza mientras Lynko está abierto. La descarga e instalación requieren tu intervención.

Lynko comprueba etiquetas estables con tres números, por ejemplo v1.1.0. Los commits a main, los borradores, las versiones preliminares y los ZIP de código fuente que genera GitHub no se instalan. Si no hay publicaciones, Lynko lo indica. Cuando hay una versión superior, muestra las notas y el enlace. Selecciona Descargar y luego Instalar y reiniciar para confirmar. Lynko detiene los sitios, las colas y los servicios que gestiona. Si una instalación o inicialización sigue en curso después de 60 segundos o un proceso tarda más de 30 segundos en cerrar, conserva la descarga y permite reintentar.

El actualizador exige un ZIP de hasta 256 MiB del mismo repositorio, con el SHA-256 que informa GitHub. Revisa el identificador de aplicación, la arquitectura, la versión, el mínimo de macOS y la firma local. La firma ad hoc no autentica al responsable del proyecto. El SHA-256 procede del mismo servicio que aloja el archivo. Instala solo si confías en quien controla las publicaciones. No se omiten los controles de macOS.

El reemplazo usa permisos de usuario. Si la carpeta no admite escritura, se puede abrir la descarga verificada y copiar la aplicación manualmente. El asistente deja una copia Lynko-anterior-fecha.app junto a Lynko.app. Si falla la sustitución o el comando de apertura, intenta restaurarla. No detecta fallos posteriores al arranque. Para volver manualmente, cierra Lynko, aparta la versión nueva y renombra la copia a Lynko.app. Los sitios, servicios y correos permanecen en ~/Library/Application Support/Lynko. El registro del reinicio es Actualizacion.log en esa carpeta. Las descargas se conservan en Updates. Puedes retirarlas con Lynko cerrado.

### Preparar una publicación en tu Mac

1. Para la versión 1.2.0, comprueba que Info.plist indica 1.2.0 en CFBundleShortVersionString y 20 en CFBundleVersion. El número de la biblioteca Rust es independiente.
2. Ejecuta `bash Empaquetar.command` desde la carpeta del proyecto. Genera el ZIP de Lynko.app y su archivo .sha256 en dist. No envía archivos a GitHub.
3. En un repositorio con al menos un commit crea una publicación estable en https://github.com/programmerbaez/Lynko/releases/new con la etiqueta v1.2.0. Adjunta el archivo exacto Lynko-1.2.0-macOS-x86_64.zip para Intel. Para Apple Silicon genera y adjunta Lynko-1.2.0-macOS-arm64.zip en un Mac de esa arquitectura. También se acepta un binario universal empaquetado con el sufijo universal. El .sha256 es para comprobación manual. Lynko usa digest de la API. Marca la publicación como la más reciente.
4. Después de instalar manualmente la compilación con identidad nueva, pulsa Buscar ahora para futuras versiones. La prueba local `perl tests/updates.pl` cubre la selección de paquetes sin publicar nada. El reemplazo y la apertura en Monterey requieren una prueba en macOS.

## Cambios en 0.5.0

- Los catálogos agrupan ocho ramas por página y usan el desplazamiento principal. Pulsa una versión para abrir su lista de parches. El filtro se recalcula al cambiar la búsqueda, la opción de disponibilidad o el catálogo. La salida del proceso se lee en segundo plano únicamente al expandirla.
- Correo conserva los archivos EML existentes. Vigila el directorio, agrupa cambios y lee en segundo plano las cabeceras nuevas. Si modificas un EML sin cambiarle el nombre, pulsa la flecha de recarga. La marca de lectura se guarda localmente, separada del mensaje.
- En Correo abre SMTP y Laravel y pulsa Enviar prueba. Busca por asunto, remitente o destinatario. En Acciones puedes guardar una copia o marcar el mensaje sin leer. La papelera pide confirmación.
- La vista HTML es opcional. Usa una sesión temporal de WebKit, deshabilita JavaScript y restringe los recursos externos. Las imágenes remotas y los recursos CID pueden no aparecer. Guarda cada adjunto mediante el selector de destino. No abras adjuntos de procedencia desconocida.
- El lector admite MIME habitual, Base64, quoted-printable y cabeceras codificadas. El índice usa hasta 64 KiB de cabeceras por mensaje. La vista de texto se limita a 100.000 caracteres y el HTML a 512 KiB. El original queda intacto. Para mensajes complejos, cifrados o firmados usa el archivo EML.
- Comprueba el lector con `bash tests/mail.sh` y el catálogo con `bash tests/catalog.sh`. Las pruebas de procesamiento se ejecutaron en Linux. Queda por medir el desplazamiento y comprobar la interfaz, la vigilancia del directorio y la vista HTML en macOS Monterey.

## Catálogos de PHP y Node.js

1. Abre PHP o Node.js. La primera consulta usa internet. Lynko lee los índices oficiales de https://www.php.net/releases/ y https://nodejs.org/dist/index.json, agrupa las publicaciones estables con número de tres componentes y almacena las respuestas durante seis horas. Actualizar catálogo fuerza una consulta y conserva las respuestas previas si falla la red. Puedes desmarcar el filtro para ver también los registros históricos y los incompatibles. No se muestran versiones experimentales.
2. Elige la rama y despliega la versión para escoger un parche concreto. El filtro de búsqueda acepta prefijos como 8.4 o 22.14. El estado local se obtiene ejecutando --version en las ubicaciones conocidas. Instalar o compilar requiere una acción explícita. No cierres Lynko durante la operación. Revisa la salida debajo del panel.
3. **Node.js** usa archivos oficiales darwin-x64 o darwin-arm64 según la arquitectura de Lynko. Para las ramas 24 a 26 se exige macOS 13.5. Otras ramas con archivo y npm son candidatas, sin garantía de ejecución. El instalador verifica SHA-256 con el manifiesto oficial, la versión del ejecutable y el arranque de npm antes de mover el directorio a su ubicación final. Actualizar instala en paralelo. En Intel con Monterey empieza por la última revisión disponible de la rama 22. En Apple Silicon compila Lynko de manera nativa.
4. **PHP** consulta también el índice local de MacPorts. Usa Sincronizar MacPorts si está desactualizado. Instalar desde MacPorts añade extensiones. Actualizar desde MacPorts puede cambiar el ejecutable compartido de la rama para otros proyectos. Los permisos del administrador se solicitan desde macOS. Para parches diferentes, la opción Compilar está disponible para PHP 7 o superior si el índice incluye el SHA-256 del tar.gz. Antes usa Dependencias para compilar. Requiere las herramientas de Apple y MacPorts. Se compila el CLI con dos tareas y se verifican versión y extensiones básicas. El CLI privado no incluye Xdebug ni PDO PostgreSQL. Usa la variante MacPorts si los necesitas. Los fallos por SDK y bibliotecas antiguas se ven en el registro. La existencia de fuentes no acredita compatibilidad.
5. Pulsa Usar para seleccionar un ejecutable local. Node.js se aplica a las próximas tareas de Lynko. El PHP global se aplica a sitios nuevos. Para cambiar uno existente detén PHP y la cola, abre Sitios y elige su ejecutable. Los directorios privados están en ~/Library/Application Support/Lynko/Runtimes. Lynko no edita tu perfil de Terminal. Las versiones antiguas pueden tener vulnerabilidades conocidas.
6. La prueba sin red se ejecuta con `bash tests/catalog.sh`. Comprueba clasificación, filtros, detección y rutas con espacios. Durante el desarrollo se consultaron ambos índices y se descargó y verificó el archivo oficial de Node 22.14.0 Intel. El enlace SwiftUI y las instalaciones en Monterey quedan pendientes de prueba en un Mac.

## Interfaz de Lynko 1.1.0

Cierra Lynko y extrae el ZIP en una carpeta nueva. Conserva la carpeta de datos existente. La app usa el mismo identificador y la misma estructura de sitios que la 0.2.0. El núcleo Rust continúa en 0.2.0.

- Abre la paleta con ⌘K para buscar secciones, proyectos o acciones. Usa las flechas para seleccionar, Intro para ejecutar y Esc para cerrar.
- General muestra los sitios activos, los procesos PHP y los mensajes sin leer. En Ajustes (⌘,) puedes configurar el inicio automático y la apariencia. El control de transparencia afecta a la barra lateral y a la lista de proyectos. Si macOS reduce las transparencias, Lynko deja las superficies opacas.
- Cuando la lista está vacía, arrastra una carpeta Laravel que contenga `artisan` o usa ⌘N.
- La consola distingue errores y avisos por color y permite copiar la salida. Los avisos informativos desaparecen automáticamente.
- Sitios filtra por nombre, carpeta o dominio. General incluye controles de PHP y una vista previa WebKit opcional. La vista carga la URL HTTP local en una sesión temporal y bloquea la navegación a otros orígenes. La página puede solicitar recursos externos. Si el proyecto redirige al dominio .test o requiere una sesión del navegador, usa Abrir sitio. En Información puedes revisar los archivos del proyecto sin abrir su contenido. Herramientas reúne cola, editor, terminal y registros.
- PHP y Node.js muestran los ejecutables detectados. El catálogo consulta --version en rutas conocidas. Usa solo ejecutables de confianza. Node.js reconoce también ~/.nvm/versions/node. La selección de Node es global y la de PHP puede cambiar por sitio.
- La vista previa se desactiva al cambiar de sitio. El historial de correos, la configuración y los datos de los servicios se conservan al actualizar.

## Primera ejecución en Intel con Monterey 12.7.6

1. Extrae la carpeta completa. Cierra la versión anterior. Abre Terminal, escribe `cd `, arrastra la carpeta del proyecto y pulsa Intro.
2. Ejecuta `bash Compilar.command`. Se requieren las herramientas de Apple con un SDK de macOS y Swift 5.7 o compatible. Si no están instaladas, usa `xcode-select --install`. No uses sudo para compilar ni abrir la app.
3. El script requiere Cargo nativo tanto en Intel como en Apple Silicon, ejecuta pruebas Rust, compila la biblioteca desde fuentes, comprueba los símbolos FFI, compila SwiftUI, firma localmente y abre dist/Lynko.app. Puedes copiarla a Aplicaciones. No está notarizada.
4. Si algo falla, consulta Compilacion.log y ejecuta `bash Diagnostico.command`. Revisa Diagnostico.txt antes de compartirlo. Incluye versiones, extensiones y salida del compilador. No recopila el contenido de .env, mensajes o bases de datos.
5. Abre General y luego PHP. Si ya tienes PHP, usa la ruta absoluta que devuelve `which php`. Para instalar herramientas desde los botones se necesita [MacPorts](https://www.macports.org/install.php) para Monterey en /opt/local y acceso a internet. Su disponibilidad depende del catálogo y del sistema. No se requiere Homebrew. Si un paquete falla, revisa Salida de admin. Espera a que termine antes de iniciar otra instalación.

## Prueba recomendada

- PHP permite instalar paquetes de MacPorts y compilar versiones concretas. Pulsa Usar después de instalar. En Sitios puedes cambiar el ejecutable de un proyecto detenido. Si Finder no ve tus comandos, usa rutas absolutas.
- En Sitios agrega una carpeta de confianza con artisan, public/index.php, dependencias de Composer y .env preparado. Inicia PHP, abre el sitio y prueba una ruta secundaria. El servidor de desarrollo escucha en 127.0.0.1 desde el puerto 8100. Si hay conflicto revisa Registros. Desvincular conserva el proyecto. Los registros se identifican por puerto y pueden conservar datos de sitios anteriores.
- En Correo comprueba el estado y ejecuta `bash ProbarCorreo.command`. Abre el mensaje, copia las claves al .env local, revisa MAIL_URL y limpia la configuración desde Integraciones. Reinicia los trabajadores. Lynko solo captura SMTP en 127.0.0.1:1025 sin TLS ni autenticación. Máximo 10 MiB por mensaje. Selecciona el mensaje para leer el texto, ver HTML o inspeccionar las cabeceras. Usa Acciones para abrir el original o guardarlo. Un transporte distinto podría enviar correo real.
- En Node selecciona un binario llamado node con npm en su carpeta. Comprueba Versiones y ejecuta npm install, dev o build. Dev añade --host 127.0.0.1, pensado para Vite. Usa proyectos de confianza. Revisa la salida para conocer el puerto.
- En Integraciones abre la carpeta con VS Code, Terminal o PhpStorm si están instalados. También puedes listar rutas y limpiar la configuración. Los atajos se muestran en Atajos y funcionan dentro de la aplicación.

## Dominios, certificados y túneles

Dominios crea nombres como tienda-8100.test. Agregar dominio y Retirar solicitan autorización para editar /etc/hosts. Retira el dominio antes de desvincular el sitio. Inicia PHP, instala Caddy e inicia HTTPS. Abre https://tienda-8100.test:18443 o el enlace HTTP con el puerto de PHP. Reinicia HTTPS al cambiar la lista. Caddy solo escucha en la interfaz local y no instala confianza por sí mismo.

La opción de confianza añade al llavero de usuario la raíz local de Caddy para SSL. Es una decisión opcional que afecta al usuario completo. Protege la carpeta tls y elimina la raíz correspondiente en Acceso a Llaveros antes de borrar sus claves. Ajusta APP_URL, proxies de confianza y Vite en Laravel si tu aplicación genera enlaces HTTP incorrectos.

Expose usa túneles temporales de Cloudflare mediante cloudflared. Solo publica después de confirmar. No incorpora autenticación adicional. Usa datos de prueba con APP_DEBUG=false, restringe las rutas y desactiva Dumps y Xdebug. El proveedor procesa las solicitudes. Cierra el túnel al terminar. Comprueba que no queden procesos si la app se cierra inesperadamente.

## Servicios

Instala cada motor, pulsa Iniciar, espera el mensaje de disponibilidad en su registro y usa Copiar .env. Reemplaza las variables correspondientes solo en proyectos de desarrollo. Limpia la configuración de Laravel. El portapapeles contendrá credenciales. La interfaz muestra el estado del proceso y el registro permite confirmar la disponibilidad.

| Motor | Puerto local | Base | Directorio de datos |
| --- | --- | --- | --- |
| MySQL 8 | 13306 | lynko (nuevas instalaciones) | mysql |
| PostgreSQL 16 | 15432 | postgres | postgres |
| Redis | 16379 | — | redis |

Las instalaciones de MacPorts se comparten con el sistema. Los datos se crean aparte en ~/Library/Application Support/Lynko. Se generan contraseñas en archivos privados sin cifrar. PostgreSQL usa el administrador del clúster local. Los clústeres nuevos de MySQL y PostgreSQL usan el usuario lynko; los clústeres existentes conservan su identidad SQL anterior para no romper proyectos. MySQL utiliza un administrador separado. Redis requiere un cliente compatible en PHP. No borres las credenciales ni los datos sin respaldo. Detén servicios antes de cerrar y espera a que finalicen. No interrumpas la inicialización.

La cola ejecuta artisan queue:work con un intento y puede modificar datos reales. Usa una cola de desarrollo aislada. Detener PHP o salir puede interrumpir un trabajo en curso.

## Dumps y depurador

Detén PHP y la cola para cambiar estas opciones. Activa la captura y reinicia el sitio. Prueba `lynko_dump(['estado' => 'OK']);` dentro de una ruta local. El ayudante solo existe cuando Lynko activa la captura. La función anterior se mantiene como alias para proyectos existentes. Quita la llamada al terminar. También instala un manejador de Symfony para dump() que el framework puede sustituir. Los archivos .dump rotan al superar aproximadamente 5 MiB. La copia .old no se borra al limpiar la vista.

Instala Xdebug para la misma versión de PHP y verifica que aparezca en el diagnóstico. Activa el sitio en Depurador, inicia PHP, pulsa Escuchar y después Abrir con disparador. Espera la trama inicial, elige el archivo PHP y una línea ejecutable, añade el punto y pulsa Continuar. Usa Pila, Variables y Avanzar. La salida es XML DBGp y algunos valores se muestran codificados en base64. Los puntos se crean por sesión. La escucha es local en el puerto 9003 hasta salir. Cierra otros clientes que ocupen ese puerto.

## Comprobaciones

En Linux se ejecutaron cinco pruebas con PHP 8.4 y Xdebug 3.4.5, incluida una petición HTTP con captura y un punto de interrupción con lectura de variables. Se comprobó también un proxy Caddy con certificado local, un PING autenticado a Redis y una consulta en PostgreSQL 17 con rutas adaptadas al entorno. Se compiló la biblioteca para x86_64-apple-darwin. Se analizó la sintaxis Swift sin el SDK de Apple.

Para repetir las pruebas de integración con PHP y Xdebug cargado usa `LYNKO_PHP=/opt/local/bin/php84 cargo test -- --include-ignored --test-threads=1`. Las pruebas ordinarias se ejecutan con `cargo test --locked`.

Quedan por verificar en macOS la compilación y el enlace de SwiftUI, los permisos, la instalación con MacPorts, MySQL, PostgreSQL 16, el llavero, los túneles y la integración completa con tu proyecto Laravel. No se ha publicado ningún sitio durante las pruebas.

## Correo por proyecto en Lynko 0.9.0

En Correo elige un sitio registrado para filtrar la bandeja. Lynko captura los mensajes en 127.0.0.1, puerto 1025, sin reenviarlos a Internet. La clasificación es local y los archivos .eml originales se conservan. Las bandejas son filtros, no límites de acceso.

- Lynko compara el dominio SMTP con el del proyecto y después el nombre y la dirección del remitente con los valores del archivo .env. Si no hay una coincidencia única, revisa Sin asignar. Usa clic derecho sobre un mensaje para cambiar su proyecto. Pulsa recargar después de editar el .env.
- Si varios sitios usan el mismo remitente, selecciona cada proyecto y abre SMTP y Laravel → Copiar identificador. Agrega o reemplaza la línea MAIL_EHLO_DOMAIN en el .env local y ejecuta `php artisan config:clear`. Reinicia Tinker y los trabajadores activos. Laravel debe usar MAIL_EHLO_DOMAIN como local_domain en config/mail.php. Si mueves la carpeta, vuelve a copiar el identificador.
- Activa Notificaciones y concede permiso a Lynko. Al recibir correo con la app abierta, incluso en segundo plano, el aviso muestra el proyecto y la cantidad sin revelar el contenido. Pulsa el aviso para abrir el mensaje más reciente del grupo. La primera lectura y la reindexación del historial no generan avisos.


## Lynko 2.0.0 — Consolidación, procesos y herramientas

La versión 2.0.0 consolida el supervisor de procesos, la selección automática de PHP compatible con Composer, la reubicación segura de proyectos Laravel, la consulta de registros bajo demanda y la interfaz compacta de Integraciones. También incorpora un CLI inicial de solo lectura. Ejecuta `lynko help`, `lynko doctor`, `lynko status`, `lynko sites list`, `lynko services list` o `lynko php list`. La CLI se incluye en `Lynko.app/Contents/Resources/cli/lynko`. Los comandos start/stop y la consulta de logs por proyecto siguen reservados a la interfaz hasta compartir de forma segura la capa de control y el índice de registros.

Consulta [BUILDING.md](BUILDING.md), [ARCHITECTURE.md](ARCHITECTURE.md), [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md) y [RELEASE.md](RELEASE.md). GitHub Actions valida Rust, Shell, Perl y compila el bundle en macOS moderno. Esta CI no certifica macOS Monterey ni el hardware Intel; la publicación Intel requiere validación en un Mac Intel real con Monterey 12.7.6.


## Licencia del proyecto

El repositorio no contiene actualmente un archivo LICENSE. La licencia de distribución todavía debe ser elegida y autorizada expresamente por el propietario; no se debe asumir MIT ni presentar el proyecto como open source hasta que esa decisión quede documentada.
