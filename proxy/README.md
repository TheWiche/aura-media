# VYRO Music Recognition Proxy (Cloudflare Workers)

Este proxy mantiene tu `X-RapidAPI-Key` fuera del APK para que cualquier usuario pueda instalar **VYRO** y usar **Escuchar ahora** sin configurar nada.

## Cómo funciona
1. **Motor principal:** `shazam.p.rapidapi.com/songs/v2/detect` (APIDojo · Shazam, extrayendo PCM 44.1 kHz).
2. **Respaldo automático:** si el principal alcanza su límite (`429`), falla (`401`/`403`/`5xx`) o no encuentra coincidencia, reenvía automáticamente el clip WAV a `shazam-api-free.p.rapidapi.com/shazam/recognize/`.

---

## Despliegue en 3 minutos (sin instalar nada)

1. Crea una cuenta gratuita en [Cloudflare Workers](https://workers.cloudflare.com/).
2. Ve a **Compute (Workers)** → **Create** → **Create Worker** (ej. nombre: `vyro-shazam-proxy`) y pulsa **Deploy**.
3. Pulsa **Edit Code**, borra el código de ejemplo, pega el contenido de `proxy/cloudflare-worker.js` y pulsa **Deploy**.
4. Ve a **Settings** → **Variables and Secrets** → **+ Add**:
   - **Type:** `Secret`
   - **Variable name:** `RAPIDAPI_KEY`
   - **Value:** tu `X-RapidAPI-Key` de RapidAPI *(recuerda regenerar tu clave en RapidAPI si la llegaste a pegar en algún chat o archivo)*.
   - *(Opcional)* Si usaste otra cuenta distinta para APIDojo, agrega también el secreto `APIDOJO_RAPIDAPI_KEY`.
5. Abre en el navegador la URL de tu Worker (ej. `https://vyro-shazam-proxy.tu-usuario.workers.dev`). Deberías ver:
   ```json
   {"ok":true,"service":"vyro-shazam-proxy"}
   ```

---

## Compilar el APK listo para los usuarios

Cuando compiles **VYRO** desde la raíz del proyecto:

```powershell
flutter build apk --release --target-platform android-arm64 --dart-define=SHAZAM_PROXY_URL=https://vyro-shazam-proxy.tu-usuario.workers.dev
```

Al compilar con `SHAZAM_PROXY_URL`:
- Los usuarios **no** tienen que configurar API Keys ni URLs.
- La pantalla de **Ajustes** oculta automáticamente los campos técnicos y muestra **Reconocimiento integrado**.
