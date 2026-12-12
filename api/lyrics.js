'use strict';

const NETEASE = 'https://music.163.com';
const OVH = 'https://api.lyrics.ovh';

function send(response, status, body) {
  response.statusCode = status;
  response.setHeader('Content-Type', 'application/json; charset=utf-8');
  response.end(JSON.stringify(body));
}

async function fetchJson(url, headers) {
  const response = await fetch(url, {
    headers,
    redirect: 'error',
    signal: AbortSignal.timeout(6000),
  });
  if (!response.ok) {
    await response.body?.cancel();
    return { status: response.status, body: { error: 'Lyrics provider request failed' } };
  }
  return { status: 200, body: await response.json() };
}

async function netease(params) {
  const id = params.get('id');
  const query = params.get('q')?.trim();
  const headers = { Referer: NETEASE + '/' };
  if (id !== null) {
    if (!/^[1-9]\d{0,19}$/.test(id)) {
      return { status: 400, body: { error: 'Invalid song ID' } };
    }
    const url = new URL('/api/song/lyric', NETEASE);
    url.search = new URLSearchParams({ id, lv: '1', kv: '1', tv: '-1' });
    return fetchJson(url, headers);
  }
  if (!query || query.length > 250) {
    return { status: 400, body: { error: 'Invalid search query' } };
  }
  const url = new URL('/api/search/get/web', NETEASE);
  url.search = new URLSearchParams({ s: query, type: '1', limit: '5' });
  const result = await fetchJson(url, headers);
  if (result.status !== 200 || result.body?.result?.songs?.length) return result;

  url.pathname = '/api/search/get';
  return fetchJson(url, headers);
}

function ovh(params) {
  const artist = params.get('artist')?.trim();
  const title = params.get('title')?.trim();
  if ([artist, title].some(value => !value || value.length > 250 || /^\.{1,2}$/.test(value))) {
    return { status: 400, body: { error: 'Invalid artist or title' } };
  }
  return fetchJson(new URL('/v1/' + [artist, title].map(encodeURIComponent).join('/'), OVH));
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
    return send(response, 405, { error: 'Method not allowed' });
  }

  const params = new URL(request.url, 'http://localhost').searchParams;
  try {
    let result;
    switch (params.get('provider')) {
      case 'netease':
        result = await netease(params);
        break;
      case 'ovh':
        result = await ovh(params);
        break;
      default:
        return send(response, 400, { error: 'Unknown lyrics provider' });
    }
    return send(response, result.status, result.body);
  } catch (error) {
    return send(response, error?.name === 'TimeoutError' ? 504 : 502, {
      error: 'Lyrics provider unavailable',
    });
  }
};
