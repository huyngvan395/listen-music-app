'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');

const handlerPath = require.resolve('../api/sc.js');
const originalId = '0123456789abcdefghijklmnopqrstuv';
const freshId = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef';
const streamPath = '/media/soundcloud:tracks:42/uuid/stream/hls';

function setup(t, upstream) {
  t.mock.method(globalThis, 'fetch', (url, options) => {
    assert.equal(options.redirect, 'error');
    return upstream(new URL(url), options);
  });
  delete require.cache[handlerPath];
  return require(handlerPath);
}

async function request(handler, params, method = 'GET') {
  let body;
  const headers = new Map();
  const response = {
    statusCode: 0,
    setHeader: (name, value) => headers.set(name, value),
    end: text => { body = text ? JSON.parse(text) : undefined; },
  };
  await handler({ method, url: '/api/sc?' + new URLSearchParams(params) }, response);
  return { status: response.statusCode, headers, body };
}

test('handles preflight and rejects arbitrary upstream URLs without fetching them', async t => {
  const handler = setup(t, () => assert.fail('No upstream requests are permitted'));
  const preflight = await request(handler, {}, 'OPTIONS');
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get('Access-Control-Allow-Origin'), '*');
  assert.equal((await request(handler, {}, 'POST')).status, 405);

  for (const url of [
    'http://api-v2.soundcloud.com' + streamPath,
    'https://api-v2.soundcloud.com.example.com' + streamPath,
    'https://localhost' + streamPath,
    'https://api-v2.soundcloud.com@localhost' + streamPath,
    'https://name@api-v2.soundcloud.com' + streamPath,
    'https://api-v2.soundcloud.com/search/tracks',
    'https://api-v2.soundcloud.com' + streamPath + '?client_id=caller',
  ]) {
    const reply = await request(handler, { action: 'resolve', url });
    assert.equal(reply.status, 400, url);
  }
  assert.equal((await request(handler, { action: 'search', q: 'Song', limit: 1000 })).status, 400);
});

test('discovers and caches the public ID and forwards search and stream resolution', async t => {
  let discoveries = 0;
  const handler = setup(t, async url => {
    if (url.hostname === 'soundcloud.com') {
      discoveries++;
      return new Response('<script src="https://a-v2.sndcdn.com/assets/app.js"></script>');
    }
    if (url.hostname === 'a-v2.sndcdn.com') {
      return new Response(`client_id:"${originalId}"`);
    }
    assert.equal(url.hostname, 'api-v2.soundcloud.com');
    assert.equal(url.searchParams.get('client_id'), originalId);
    if (url.pathname === '/search/tracks') {
      assert.equal(url.searchParams.get('q'), 'Hà Nhi');
      assert.equal(url.searchParams.get('limit'), '20');
      assert.equal(url.searchParams.get('offset'), '40');
      return Response.json({ collection: [{ id: 42 }], next_href: null });
    }
    if (url.pathname === '/tracks/42/comments') {
      assert.equal(url.searchParams.get('limit'), '50');
      assert.equal(url.searchParams.get('threaded'), '1');
      assert.equal(url.searchParams.get('offset'), '0');
      assert.equal(url.searchParams.get('linked_partitioning'), '1');
      return Response.json({ collection: [{ body: '00:00 Bài đầu', user: { id: 7 } }] });
    }
    assert.equal(url.pathname, streamPath);
    return Response.json({ url: 'https://playback.media-streaming.soundcloud.cloud/full.m3u8' });
  });

  const [id, search] = await Promise.all([
    request(handler, { action: 'client_id' }),
    request(handler, { action: 'search', q: 'Hà Nhi', limit: '20', offset: '40' }),
  ]);
  const resolved = await request(handler, {
    action: 'resolve',
    url: 'https://api-v2.soundcloud.com' + streamPath,
  });
  assert.equal(discoveries, 1);
  assert.deepEqual(id.body, { client_id: originalId });
  assert.match(id.headers.get('Cache-Control'), /s-maxage=3600/);
  assert.deepEqual(search.body, { collection: [{ id: 42 }], next_href: null });
  assert.match(resolved.body.url, /full\.m3u8$/);
  assert.equal(resolved.headers.get('Cache-Control'), 'no-store');
  const comments = await request(handler, { action: 'comments', track_id: '42' });
  assert.deepEqual(comments.body, { collection: [{ body: '00:00 Bài đầu' }] });
});

test('refreshes a rejected ID once and returns persistent upstream denial', async t => {
  let discoveries = 0;
  const usedIds = [];
  const handler = setup(t, async url => {
    if (url.hostname === 'soundcloud.com') {
      discoveries++;
      return new Response('<script src="https://a-v2.sndcdn.com/assets/app.js"></script>');
    }
    if (url.hostname === 'a-v2.sndcdn.com') {
      const id = discoveries === 1 ? originalId : freshId;
      return new Response(`client_id:"${id}"`);
    }
    usedIds.push(url.searchParams.get('client_id'));
    return new Response(null, { status: 403 });
  });

  const result = await request(handler, { action: 'search', q: 'Hà Nhi' });
  assert.equal(result.status, 403);
  assert.equal(discoveries, 2);
  assert.deepEqual(usedIds, [originalId, freshId]);
});
