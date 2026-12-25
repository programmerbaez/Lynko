# Seguridad

## Reportar vulnerabilidades
No publiques detalles explotables en issues públicos. Contacta al mantenedor mediante los canales privados de seguridad que GitHub muestre en la pestaña **Security** del repositorio. Si no hay canal privado configurado, solicita primero un medio de contacto privado sin incluir el exploit.

Incluye versión, sistema, arquitectura, pasos mínimos de reproducción e impacto. No adjuntes bases de datos, archivos .env, tokens ni registros con secretos.

## Garantías y límites
- El actualizador valida origen GitHub, tamaño, SHA-256, identidad de bundle, versión, arquitectura, mínimo de macOS y firma local.
- La firma ad hoc solo verifica integridad local de la firma; no autentica al autor ni sustituye Developer ID, notarización o una cadena de confianza.
- El digest de GitHub protege frente a corrupción y discrepancias entre el manifiesto y el artefacto, pero no sustituye una firma criptográfica independiente del editor.
- No se deben guardar claves privadas ni certificados en Git. Para una futura firma Developer ID se usarán secretos protegidos del entorno de publicación.
