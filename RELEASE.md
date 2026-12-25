# Preparar publicaciones

## Política
Las publicaciones estables son manuales y requieren aprobación del mantenedor. CI nunca crea ni publica una release. No publiques desde un commit sin revisión ni si falla cualquier verificación obligatoria.

## Preparación local
1. Confirma que `VERSION`, `Info.plist`, `CHANGELOG.md` y el artefacto coinciden.
2. En el Mac objetivo ejecuta `bash Empaquetar.command`.
3. Verifica el ZIP, firma, arquitectura y SHA-256 generados en `dist/`.
4. Adjunta el ZIP correcto a una release manual con etiqueta `v2.0.0` y notas revisadas.
5. No anuncies Monterey Intel ni Universal si no se han probado en hardware y sistema correspondientes.

## Artefactos
El empaquetador produce ZIP de la app, archivo SHA-256 y manifiesto JSON con versión, arquitectura, mínimo de macOS, identificador y digest. El actualizador existente consume el ZIP y el digest SHA-256 publicado por GitHub Releases.

## Firma
Actualmente la firma es ad hoc. No hay garantía de identidad de desarrollador ni notarización. No se deben inventar certificados. Una futura firma Developer ID debe usar secretos protegidos de GitHub Environments y nunca imprimir ni guardar claves en el repositorio.
