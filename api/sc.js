'use strict';

const API_ORIGIN = 'https://api-v2.soundcloud.com';
const CACHE_SECONDS = 3600;
const CLIENT_ID = /client_id:"([a-zA-Z0-9]{32})"/;
const ASSETS = /https:\/\/a-v2\.sndcdn\.com\/assets\/[a-zA-Z0-9_./-]+\.js/g;
const STREAM_PATH = /^\/media\/(?:[a-zA-Z0-9:_-]+\/)+stream(?:\/(?:progressive|hls))?$/;
const BROWSER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

let cachedClient;
let clientDiscovery;

class ProxyError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function getPublicUrl(value) {
  try {
    return new URL(value);
  } catch {
    return null;
  }
}

function transcodingUrl(value) {
  const url = getPublicUrl(value);
  if (!url || url.origin !== API_ORIGIN || url.username || url.password ||
      url.search || url.hash || !STREAM_PATH.test(url.pathname)) {
    throw new ProxyError(400, 'Invalid SoundCloud transcoding URL');
  }
  return url;
}

async function fetchUpstream(url, options = {}) {
  return fetch(url, {
    redirect: 'error',
    signal: AbortSignal.timeout(8000),
    ...options,
  });
}

async function discoverClientId() {
  const options = {
    headers: { 'User-Agent': BROWSER_AGENT },
    signal: AbortSignal.timeout(12000),
  };
  const homepage = await fetchUpstream('https://soundcloud.com/', options);
  if (!homepage.ok) throw new ProxyError(502, 'SoundCloud website is unavailable');
  const assets = [...new Set((await homepage.text()).match(ASSETS) ?? [])];

  for (const asset of assets.reverse()) {
    if (options.signal.aborted) break;
    try {
      const script = await fetchUpstream(asset, options);
      if (!script.ok) continue;
      const id = CLIENT_ID.exec(await script.text())?.[1];
      if (id) return id;
    } catch {
      // A missing script may be followed by another asset containing the ID.
    }
  }
  throw new ProxyError(502, 'SoundCloud client ID is unavailable');
}

async function getClientId(rejected) {
  if (cachedClient && cachedClient.expires > Date.now() && cachedClient.id !== rejected) {
    return cachedClient.id;
  }
  clientDiscovery ??= discoverClientId()
    .then(id => {
      cachedClient = { id, expires: Date.now() + CACHE_SECONDS * 1000 };
      return id;
    })
    .finally(() => { clientDiscovery = undefined; });
  return clientDiscovery;
}

async function readSoundCloud(url) {
  const clientId = await getClientId();
  url.searchParams.set('client_id', clientId);
  let response = await fetchUpstream(url);
  if (response.status === 401 || response.status === 403) {
    const refreshed = await getClientId(clientId);
    if (refreshed !== clientId) {
      await response.body?.cancel();
      url.searchParams.set('client_id', refreshed);
      response = await fetchUpstream(url);
    }
  }
  if (!response.ok) {
    throw new ProxyError(response.status, 'SoundCloud request failed');
  }
  return response.json();
}

function numberParam(params, name, fallback, min, max) {
  const value = params.get(name);
  if (value === null) return fallback;
  const number = Number(value);
  if (!/^\d+$/.test(value) || !Number.isInteger(number) || number < min || number > max) {
    throw new ProxyError(400, `Invalid ${name}`);
  }
  return number;
}

async function search(params) {
  const query = params.get('q')?.trim();
  if (!query || query.length > 250) throw new ProxyError(400, 'Invalid search query');
  const limit = numberParam(params, 'limit', 40, 1, 40);
  const offset = numberParam(params, 'offset', 0, 0, 10000);
  const url = new URL('/search/tracks', API_ORIGIN);
  url.search = new URLSearchParams({ q: query, limit, offset });
  const body = await readSoundCloud(url);
  if (!Array.isArray(body?.collection)) {
    throw new ProxyError(502, 'Invalid SoundCloud search response');
  }
  return { collection: body.collection, next_href: body.next_href };
}

async function resolve(params) {
  const body = await readSoundCloud(transcodingUrl(params.get('url')));
  const stream = getPublicUrl(body?.url);
  if (!stream || stream.protocol !== 'https:' || stream.username || stream.password) {
    throw new ProxyError(502, 'SoundCloud stream URL is unavailable');
  }
  return { url: stream.href };
}

async function comments(params) {
  const trackId = params.get('track_id');
  if (!trackId || !/^[1-9]\d{0,19}$/.test(trackId)) {
    throw new ProxyError(400, 'Invalid SoundCloud track ID');
  }
  const url = new URL(`/tracks/${trackId}/comments`, API_ORIGIN);
  url.search = new URLSearchParams({
    limit: '50', offset: '0', threaded: '1', linked_partitioning: '1',
  });
  const body = await readSoundCloud(url);
  if (!Array.isArray(body?.collection)) {
    throw new ProxyError(502, 'Invalid SoundCloud comments response');
  }
  return {
    collection: body.collection
      .filter(comment => typeof comment?.body === 'string')
      .map(comment => ({ body: comment.body })),
  };
}

function json(response, status, payload) {
  response.statusCode = status;
  response.setHeader('Content-Type', 'application/json; charset=utf-8');
  response.end(JSON.stringify(payload));
}

module.exports = async function handler(request, response) {
  response.setHeader('Access-Control-Allow-Origin', '*');
  response.setHeader('Access-Control-Allow-Methods', 'GET, OPTIONS');
  response.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  response.setHeader('Cache-Control', 'no-store');
  if (request.method === 'OPTIONS') {
    response.statusCode = 204;
    return response.end();
  }
  if (request.method !== 'GET') {
    response.setHeader('Allow', 'GET, OPTIONS');
    return json(response, 405, { error: 'Method not allowed' });
  }

  const params = new URL(request.url, 'http://localhost').searchParams;
  try {
    switch (params.get('action')) {
      case 'client_id': {
        const clientId = await getClientId();
        response.setHeader('Cache-Control', `public, s-maxage=${CACHE_SECONDS}`);
        return json(response, 200, { client_id: clientId });
      }
      case 'search':
        return json(response, 200, await search(params));
      case 'resolve':
        return json(response, 200, await resolve(params));
      case 'comments':
        return json(response, 200, await comments(params));
      default:
        return json(response, 400, { error: 'Unknown SoundCloud action' });
    }
  } catch (error) {
    if (error instanceof ProxyError) {
      return json(response, error.status, { error: error.message });
    }
    const status = error?.name === 'TimeoutError' ? 504 : 502;
    return json(response, status, { error: 'SoundCloud is unavailable' });
  }
};
