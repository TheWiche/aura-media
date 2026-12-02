/**
 * VYRO Music Recognition Proxy — Cloudflare Worker
 *
 * Keeps your RapidAPI keys completely off the Android APK.
 * Primary:  shazam.p.rapidapi.com/songs/v2/detect (APIDojo · Shazam)
 * Fallback: shazam-api-free.p.rapidapi.com/shazam/recognize/ (Shazam API Free)
 *
 * Cloudflare Worker secrets (Variables & Secrets -> Secret):
 *   APIDOJO_RAPIDAPI_KEY = <your RapidAPI key for apidojo/shazam>
 *   RAPIDAPI_KEY         = <your RapidAPI key (also used as fallback / if single account)>
 */

const APIDOJO_URL =
  'https://shazam.p.rapidapi.com/songs/v2/detect?timezone=America/New_York&locale=es-ES';
const APIDOJO_HOST = 'shazam.p.rapidapi.com';

const SHAZAM_FREE_URL = 'https://shazam-api-free.p.rapidapi.com/shazam/recognize/';
const SHAZAM_FREE_HOST = 'shazam-api-free.p.rapidapi.com';

export default {
  async fetch(request, env) {
    if (request.method === 'GET') {
      return jsonResponse({ ok: true, service: 'vyro-shazam-proxy' }, 200);
    }

    if (request.method !== 'POST') {
      return jsonResponse({ error: 'Method not allowed' }, 405);
    }

    const apidojoKey = (env.APIDOJO_RAPIDAPI_KEY || env.RAPIDAPI_KEY || '').trim();
    const shazamFreeKey = (env.RAPIDAPI_KEY || env.APIDOJO_RAPIDAPI_KEY || '').trim();

    if (!apidojoKey && !shazamFreeKey) {
      return jsonResponse(
        { error: 'APIDOJO_RAPIDAPI_KEY or RAPIDAPI_KEY secret is not configured' },
        500
      );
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

    // 1. Primary: Shazam (APIDojo — raw 44.1 kHz mono 16-bit PCM base64)
    let primaryRes = null;
    let primaryBody = '';

    if (apidojoKey) {
      try {
        primaryRes = await callApiDojo(wavBuffer, apidojoKey);
        if (primaryRes) {
          primaryBody = await primaryRes.text();
          if (primaryRes.ok && hasTrackMatch(primaryBody)) {
            return rawJsonResponse(primaryBody, primaryRes.status);
          }
        }
      } catch {
        primaryRes = null;
      }
    }

    // 2. Fallback: Shazam API Free (multipart upload_file WAV)
    // Triggered if APIDojo errored (429/403/401/5xx/network) OR returned no track match.
    const shouldTryFallback =
      Boolean(shazamFreeKey) &&
      (!primaryRes ||
        !primaryRes.ok ||
        primaryRes.status === 429 ||
        primaryRes.status === 403 ||
        primaryRes.status === 401 ||
        primaryRes.status >= 500 ||
        !hasTrackMatch(primaryBody));

    if (shouldTryFallback) {
      try {
        const fallbackRes = await callShazamFreeFallback(wavBuffer, shazamFreeKey);
        const fallbackBody = await fallbackRes.text();
        if (fallbackRes.ok || !primaryRes) {
          return rawJsonResponse(fallbackBody, fallbackRes.status);
        }
      } catch (err) {
        if (!primaryRes) {
          return jsonResponse({ error: `Proxy upstream error: ${String(err)}` }, 502);
        }
      }
    }

    if (primaryRes) {
      return rawJsonResponse(primaryBody, primaryRes.status);
    }

    return jsonResponse({ error: 'All upstream recognition providers failed' }, 502);
  },
};

async function callApiDojo(wavBuffer, apiKey) {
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
  return fetch(APIDOJO_URL, {
    method: 'POST',
    headers: {
      'content-type': 'text/plain',
      'x-rapidapi-key': apiKey,
      'x-rapidapi-host': APIDOJO_HOST,
    },
    body: base64Pcm,
  });
}

async function callShazamFreeFallback(wavBuffer, apiKey) {
  const upstreamForm = new FormData();
  upstreamForm.append(
    'upload_file',
    new Blob([wavBuffer], { type: 'audio/wav' }),
    'clip.wav'
  );

  return fetch(SHAZAM_FREE_URL, {
    method: 'POST',
    headers: {
      'x-rapidapi-key': apiKey,
      'x-rapidapi-host': SHAZAM_FREE_HOST,
    },
    body: upstreamForm,
  });
}

function hasTrackMatch(bodyText) {
  if (!bodyText || !bodyText.trim()) return false;
  try {
    const data = JSON.parse(bodyText);
    if (!data || typeof data !== 'object') return false;
    if (data.track && typeof data.track === 'object' && data.track.title) return true;
    if (data.result && typeof data.result === 'object') {
      if (data.result.track && data.result.track.title) return true;
      if (data.result.title) return true;
    }
    if (data.data && typeof data.data === 'object') {
      if (data.data.track && data.data.track.title) return true;
      if (data.data.title) return true;
    }
    if (Array.isArray(data.matches) && data.matches.length > 0) {
      const m = data.matches[0];
      if (m && typeof m === 'object' && ((m.track && m.track.title) || m.title)) {
        return true;
      }
    }
    if (Array.isArray(data.results) && data.results.length > 0) {
      const r = data.results[0];
      if (r && typeof r === 'object' && ((r.track && r.track.title) || r.title)) {
        return true;
      }
    }
    return false;
  } catch {
    return false;
  }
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
