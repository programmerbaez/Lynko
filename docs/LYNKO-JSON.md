# Formato opcional lynko.json

El archivo `lynko.json` se ubica en la raíz del proyecto. Su ausencia conserva el comportamiento previo.

## Schema 1

```json
{
  "schema": 1,
  "runtime": { "php": "8.4", "node": "22" },
  "services": { "database": "mysql", "redis": false },
  "web": { "public": "public" }
}
```

- `schema`: entero obligatorio; actualmente solo se admite `1`.
- `runtime.php` / `runtime.node`: versión o rama requerida; no instala ni cambia runtimes por sí solo.
- `services.database`: identificador declarativo mysql, postgres o sqlite.
- `services.redis`: indica si el proyecto requiere Redis.
- `web.public`: ruta relativa del directorio público.

El manifiesto no admite comandos, hooks, scripts, URLs de descarga, ejecutables ni secretos. No ejecuta Composer, npm, migraciones ni servicios durante la importación. Toda instalación o ejecución requiere autorización explícita.

Las rutas absolutas, segmentos `..` y separadores inversos se rechazan. Los enlaces simbólicos se resuelven y el destino debe permanecer dentro de la raíz del proyecto. Los campos omitidos no sustituyen las preferencias existentes. Los schemas futuros se rechazan sin reescribir el archivo.

Ejemplo mínimo: `{ "schema": 1 }`.

Las credenciales deben residir en el llavero de macOS, nunca en el manifiesto.
