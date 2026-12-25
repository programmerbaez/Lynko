# P08 — Registro de auditoría y consolidación

Estado: en curso. Rama de trabajo: `phase/P08-consolidation-lynko-2.0.0`.
Base: `main` posterior a la integración P07. Esta auditoría no certifica una release.

## Alcance revisado en el repositorio

Se inspeccionaron los manifiestos y el árbol versionado, la compilación y empaquetado, CI, README/CHANGELOG/BUILDING/RELEASE, documentación de procesos y persistencia, actualizador, identidad/migración, capas Swift y Rust, FFI, scripts de servicios, correo, dumps, diagnóstico, CLI y pruebas existentes.

La revisión de código fuente no equivale a ejecutar todos los escenarios en macOS. No se inspeccionaron datos reales del usuario ni se ejecutaron pruebas destructivas.

## Hallazgos confirmados

### P08-001 — Ruta de CLI inconsistente en el empaquetador

P07 movió la CLI a `Lynko.app/Contents/Resources/cli/lynko` para evitar la colisión de nombres en sistemas de archivos macOS que no distinguen mayúsculas. `Compilar.command` y `BUILDING.md` ya utilizaban esa ruta, pero `Empaquetar.command` todavía validaba `Contents/MacOS/lynko`. La compilación podía funcionar mientras el empaquetado fallaba.

Corrección P08: el empaquetador valida la CLI en Resources/cli, comprueba que ambos ejecutables existan y sean distintos, verifica la versión CLI y confirma `CFBundleExecutable=Lynko`. Se añadió `tests/package-layout.sh` y se conectó a CI.

### P08-002 — README con versión anterior

El encabezado del README indicaba 1.5.0 aunque `VERSION` y `Info.plist` identificaban 1.6.0. Corregido a 1.6.0. No se cambia el número de versión durante esta auditoría.

## Riesgos y limitaciones observados que requieren trabajo o validación

- **Supervisión dividida:** Rust supervisa procesos PHP/colas y Swift mantiene procesos auxiliares. La documentación reconoce que aún no existe un único supervisor ni un grafo ejecutable común. Una consolidación completa exige migración incremental y pruebas de ciclo de vida; no se debe hacer como refactor masivo.
- **Persistencia parcialmente consolidada:** SQLite convive con archivos históricos y UserDefaults que todavía son fuente activa para preferencias existentes. Las credenciales históricas copiadas al Keychain no implican que todos los consumidores ya lean desde Keychain. No se debe borrar el origen ni migrar destructivamente en P08 sin pruebas específicas.
- **Compatibilidad de servicios:** algunos motores se resuelven en rutas MacPorts/versiones concretas. La disponibilidad de MacPorts y Homebrew no puede darse por garantizada; la instalación limpia sin ambos requiere pruebas por herramienta.
- **Actualizador:** el flujo valida HTTPS, tamaño, SHA-256, estructura, metadatos, arquitectura y firma local. La firma ad hoc no autentica al editor y el digest publicado junto al artefacto no constituye una firma independiente del manifiesto. No declarar cadena de confianza de publicación.
- **Procesos y UI:** los supervisores son distintos y algunas lecturas de registros/consultas de diagnóstico ocurren en rutas de interfaz. Se requiere perfilado y prueba de cancelación/respuesta en Monterey Intel antes de afirmar límites de CPU, memoria o ausencia de bloqueos.
- **Doctor/Monitor:** el muestreo de métricas ejecuta `ps` por PID; los registros limitan lectura a 256 KiB por archivo, pero se requiere medición con múltiples proyectos y archivos grandes.
- **Accesibilidad:** la revisión estática no certifica VoiceOver, orden real de foco, contraste en todas las vistas ni atajos en cada contexto. Requiere prueba manual en macOS.
- **Arquitecturas:** el empaquetado construye la arquitectura nativa del equipo. CI moderno no certifica Monterey 12.7.6. ARM64 tampoco debe anunciarse como soporte certificado sin pruebas en hardware y sistema objetivo.
- **Distribución:** la firma actual es ad hoc; Developer ID y notarización no están configurados. No se genera ni publica una release automáticamente.

## Política de versión

Se conserva `VERSION=1.6.0` y el build existente durante la auditoría. La versión 2.0.0 solo se asignará después de superar los bloqueos, completar pruebas en hardware objetivo y obtener evidencia reproducible. No crear tag ni publicar release sin autorización expresa.

## Pruebas y evidencia

- La compilación y apertura de la app 1.6.0 en macOS Monterey Intel fue confirmada por el mantenedor en la conversación.
- La corrección de la ruta de empaquetado está cubierta por una prueba estática añadida a CI; requiere ejecución satisfactoria de CI y empaquetado nativo para considerarse validada.
- Las pruebas de Rust, Shell, Perl, Swift, FFI, persistencia, migración, respaldos y actualizador deben ejecutarse en CI y en macOS según corresponda. No se afirma aquí que escenarios no ejecutados hayan pasado.
- No se han medido CPU ni memoria en reposo para esta auditoría.
- No se han ejecutado los escenarios A–F de extremo a extremo en un entorno aislado con runtimes/servicios reales.

## Bloqueos previos a una propuesta de lanzamiento

1. CI completa sin fallos y revisión de todos los cambios P08.
2. Compilación y empaquetado en Monterey 12.7.6 Intel; abrir, cerrar, reiniciar y probar CLI.
3. Pruebas de migración/recuperación con copias sintéticas y fallos inducidos, sin datos reales.
4. Pruebas de actualización y rollback desde paquetes sintéticos y una versión 1.x representativa.
5. Pruebas de servicios/procesos, puertos ocupados y cierre ordenado.
6. Perfilado real de CPU/RAM y comprobación de UI sin bloqueos.
7. Revisión manual de accesibilidad y documentación de limitaciones.

La evaluación ponderada final y la decisión de asignar 2.0.0 quedan pendientes hasta disponer de esta evidencia.

## Corrección adicional: supervisor de proyectos Laravel

Durante el diagnóstico de SGI Billar se identificó un defecto reproducible en el diseño del supervisor: el estado de un proceso PHP se exponía como detenido cuando el health check HTTP fallaba. En Swift, esa ausencia del conjunto de procesos activos detenía el túnel del proyecto. Además, el arranque exigía una respuesta HTTP saludable dentro del timeout y podía terminar PHP aunque el servidor ya estuviera escuchando.

Cambios aplicados en P08:
- La disponibilidad del proceso se separa de la salud HTTP: un proceso vivo en estado `degraded` sigue contando como activo.
- El arranque confirma que PHP abrió el puerto mediante TCP; un error HTTP ya no provoca el cierre automático del proceso.
- El health check utiliza la ruta estándar `/up` de Laravel en lugar de ejecutar la portada `/`.
- El túnel permanece activo mientras el proceso siga vivo, aunque la aplicación esté degradada; el error se conserva para diagnóstico.
- Se añadió una prueba de regresión para asegurar que un proceso degradado no se reporte como detenido y una prueba de que el health check consulta `/up`.
- Se añadió una acción para cambiar la ubicación registrada de un proyecto. Valida la raíz Laravel, conserva el ID, puerto, PHP y preferencias por proyecto, y exige detener el servidor antes de reubicarlo.

La hipótesis del usuario sobre el ejecutor de pruebas no queda confirmada por los registros disponibles. El defecto localizado está en el supervisor/health check, no en PHPUnit: una respuesta HTTP fallida podía hacer que Lynko retirara el sitio de los procesos activos y cerrara su túnel. La corrección evita esa consecuencia. La validación CI y la prueba manual con SGI Billar siguen pendientes.

## Corrección adicional: resolución automática de PHP según Composer

Se amplía el resolvedor por proyecto para que el modo Automático no elija ciegamente el PHP más reciente cuando el repositorio declara requisitos de plataforma.

- Lee en modo de solo lectura `composer.json` (`require.php` y `require-dev.php`) y `composer.lock` (`platform.php`, `platform-dev.php` y requisitos PHP de paquetes y paquetes de desarrollo bloqueados).
- Comprueba la versión real de cada ejecutable PHP detectado y evalúa los rangos de versión Composer habituales: `^`, `~`, comparadores, versiones parciales/wildcard, rangos combinados y alternativas OR.
- Si hay restricciones, selecciona la versión instalada más baja que satisface todos los requisitos; esto evita preferir innecesariamente un PHP más nuevo cuando existe una versión anterior compatible con el proyecto y sus dependencias.
- Si no hay metadatos/requisitos PHP aplicables, conserva el orden de resolución anterior.
- La selección manual por proyecto sigue siendo autoritativa y no se reemplaza silenciosamente.
- El resolvedor devuelve también la versión real ejecutada; Sitios → General e Información muestran «Automático · PHP X.Y.Z» cuando el proyecto está activo. La versión efectiva se mantiene en memoria por puerto y se limpia al detener el proceso.
- Si ninguna versión satisface Composer, Lynko no inicia el proyecto con una versión incompatible y presenta un diagnóstico con las restricciones y versiones detectadas.
- No ejecuta Composer, no instala paquetes y no modifica `composer.json`, `composer.lock` ni `vendor/`. Los archivos JSON inválidos producen un diagnóstico explícito.
- Se añadieron pruebas sintéticas para el escenario PHP 8.2.3 / 8.3.12 / 8.4.0 / 8.6.1, restricciones del proyecto y dependencias bloqueadas, ausencia de una versión compatible, selección manual y comportamiento anterior sin restricciones. CI ejecuta estas pruebas en los runners de scripts y macOS.

Limitación deliberada: Composer permite expresiones de restricciones más amplias que las necesarias en los proyectos habituales. El resolvedor cubre los operadores y formatos comunes de restricciones PHP; una expresión no reconocida falla de forma conservadora y puede requerir selección manual. La selección de la versión más baja compatible es una heurística de compatibilidad, no una garantía de ausencia de avisos `Deprecated` ni una sustitución de las pruebas funcionales del proyecto.

## Corrección adicional: Doctor/Monitor y lectura selectiva de registros

Se corrigió la ruta de Registros de Doctor y Monitor para evitar que al abrir el panel se inspeccionen en lote los archivos de todos los proyectos y servicios.

- La vista inicia sin origen seleccionado; entrar a Doctor y Monitor o cambiar a Registros no lee archivos automáticamente.
- El usuario selecciona un proyecto Laravel o un servicio individual. Solo se abre el archivo asociado a ese origen; se elimina la agregación de todos los registros.
- Cada consulta lee como máximo los últimos 256 KiB del archivo seleccionado y se ejecuta en una cola de utilidad, fuera del hilo principal.
- Al cambiar de origen, filtro, sección o cerrar la vista, se cancela el trabajo anterior y se invalida su resultado para impedir que una lectura antigua reemplace la selección actual.
- La actualización automática solo se ejecuta si hay un origen seleccionado y está activa la opción Seguir.
- La cabecera muestra el origen y tamaño del archivo. Se conservan los filtros por nivel/texto, copiar y exportar con redacción de valores sensibles.
- Se compactó Integraciones: acciones globales agrupadas, una fila por proyecto y menú para abrir IDE/Terminal, con accesos directos a rutas y limpieza de configuración.

Se añadió el test tests/doctor-monitor-logs.sh y se conectó al workflow de CI para comprobar estructuralmente que la carga sea bajo demanda, selectiva, acotada y cancelable, y que Integraciones conserve el diseño compacto.

Limitación de validación: esta prueba es estática; no mide CPU/RAM ni simula la interacción con seis proyectos y archivos grandes. Se requiere compilar y perfilar la vista en macOS Monterey Intel para certificar que no hay beachball y que el cambio de proyecto cancela oportunamente la lectura anterior.
