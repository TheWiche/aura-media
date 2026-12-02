/**
 * VYRO Music Recognition Proxy — Cloudflare Worker
 *
 * Keeps your RapidAPI key completely off the Android APK.
 * Primary:  shazam-api-free.p.rapidapi.com/shazam/recognize/ (100/day free)
 * Fallback: shazam.p.rapidapi.com/songs/v2/detect (500/month free, APIDojo)
 *
 * Required Cloudflare Worker secret (Variables & Secrets -> Secret):
 *   RAPIDAPI_KEY = <your RapidAPI key>
 * Optional secret (only if APIDojo uses a different RapidAPI account/app):
 *   APIDOJO_RAPIDAPI_KEY = <your secondary RapidAPI key>
 */

const SHAZAM_FREE_URL = 'https://shazam-api-free.p.rapidapi.com/shazam/recognize/';
const SHAZAM_FREE_HOST = 'shazam-api-free.p.rapidapi.com';

const APIDOJO_URL =
  'https://shazam.p.rapidapi.com/songs/v2/detect?timezone=America/New_York&locale=es-ES';
const APIDOJO_HOST = 'shazam.p.rapidapi.com';

export default {
  async fetch(request, env) {
    if (request.method === 'GET') {
      return jsonResponse({ ok: true, service: 'vyro-shazam-proxy' }, 200);
    }

    if (request.method !== 'POST') {
      return jsonResponse({ error: 'Method not allowed' }, 405);
    }

    const primaryKey = (env.RAPIDAPI_KEY || '').trim();
    const fallbackKey = (env.APIDOJO_RAPIDAPI_KEY || primaryKey).trim();

    if (!primaryKey) {
      return jsonResponse({ error: 'RAPIDAPI_KEY secret is not configured' }, 500);
    }

    let formData;
    try {
      formData = await request.formData();
    } catch {
      return jsonResponse({ error: 'Expected multipart/form-data with audio file' }, 400);
    }

    const audioFile = formData.get('audio') || formData.get('upload_file') || formData.get('file');
    if (!audioFile || typeof audioFile === 'string') {
      return jsonResponse({ error: 'Missing audio file field' }, 400);
    }

    const wavBuffer = await audioFile.arrayBuffer();

    // 1. Primary: Shazam API Free (100/day, multipart upload_file)
    try {
      const upstreamForm = new FormData();
      upstreamForm.append(
        'upload_file',
        new Blob([wavBuffer], { type: 'audio/wav' }),
        'clip.wav'
      );

      const primaryRes = await fetch(SHAZAM_FREE_URL, {
        method: 'POST',
        headers: {
          'x-rapidapi-key': primaryKey,
          'x-rapidapi-host': SHAZAM_FREE_HOST,
        },
        body: upstreamForm,
      });

      const primaryBody = await primaryRes.text();

      // If primary succeeded (or had a clean no-match 200), return immediately.
      if (primaryRes.ok) {
        return rawJsonResponse(primaryBody, primaryRes.status);
      }

      // Fall back to APIDojo on quota limit (429), auth/subscription mismatch (403), or 5xx.
      if (
        fallbackKey &&
        (primaryRes.status === 429 || primaryRes.status === 403 || primaryRes.status >= 500)
      ) {
        const fallbackRes = await callApiDojoFallback(wavBuffer, fallbackKey);
        if (fallbackRes) return fallbackRes;
      }

      return rawJsonResponse(primaryBody, primaryRes.status);
    } catch (err) {
      if (fallbackKey) {
        try {
          const fallbackRes = await callApiDojoFallback(wavBuffer, fallbackKey);
          if (fallbackRes) return fallbackRes;
        } catch {
          // Fall through to error response
        }
      }
      return jsonResponse({ error: `Proxy upstream error: ${String(err)}` }, 502);
    }
  },
};

async function callApiDojoFallback(wavBuffer, apiKey) {
  const wavBytes = new Uint8Array(wavBuffer);
  // Strip 44-byte RIFF/WAVE header if present to obtain raw 44.1 kHz mono 16-bit PCM.
  const hasRiffHeader =
    wavBytes.length > 44 &&
    wavBytes[0] === 0x52 &&
    wavBytes[1] === 0x49 &&
    wavBytes[2] === 0x46 &&
    wavBytes[3] === 0x46;

  const pcmStart = hasRiffHeader ? 44 : 0;
  const maxPcm = Math.min(wavBytes.length, pcmStart + 480000);
  const pcmSlice = wavBytes.subarray(pcmStart, maxPcm);

  if (pcmSlice.length < 1000) {
    return null;
  }

  const base64Pcm = uint8ToBase64(pcmSlice);
  const res = await fetch(APIDOJO_URL, {
    method: 'POST',
    headers: {
      'content-type': 'text/plain',
      'x-rapidapi-key': apiKey,
      'x-rapidapi-host': APIDOJO_HOST,
    },
    body: base64Pcm,
  });

  const body = await res.text();
  return rawJsonResponse(body, res.status);
}

function uint8ToBase64(bytes) {
  let binary = '';
  const chunkSize = 0x8000;
  for (let i = 0; i < bytes.length; i += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunkSize));
  }
  return btoa(binary);
}

function jsonResponse(payload, status) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}

function rawJsonResponse(bodyText, status) {
  return new Response(bodyText, {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8' },
  });
}
