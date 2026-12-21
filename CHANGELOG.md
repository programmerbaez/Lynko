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
