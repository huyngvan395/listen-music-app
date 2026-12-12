'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const handler = require('../api/lyrics.js');

async function request(params, method = 'GET') {
  let body;
  const headers = new Map();
  const response = {
    setHeader: (name, value) => headers.set(name, value),
    end: text => { body = text ? JSON.parse(text) : undefined; },
  };
  await handler({ method, url: '/api/lyrics?' + new URLSearchParams(params) }, response);
  return { status: response.statusCode, headers, body };
}

test('handles CORS preflight and validates lyrics provider inputs', async t => {
  t.mock.method(globalThis, 'fetch', () => assert.fail('No upstream requests are allowed'));
  const preflight = await request({}, 'OPTIONS');
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get('Access-Control-Allow-Origin'), '*');
  assert.equal((await request({ provider: 'netease', id: '1/../2' })).status, 400);
  assert.equal((await request({ provider: 'ovh', artist: '..', title: 'Track' })).status, 400);
  assert.equal((await request({ provider: 'unknown' })).status, 400);
});

test('uses fixed NetEase and Lyrics.ovh URLs and handles empty NetEase search results', async t => {
  t.mock.method(globalThis, 'fetch', (url, options) => {
    assert.equal(options.redirect, 'error');
    if (url.hostname === 'music.163.com') {
      if (url.pathname === '/api/search/get/web') return Response.json({ code: 200 });
      if (url.pathname === '/api/search/get') {
        assert.equal(url.searchParams.get('s'), 'Hà Nhi');
        return Response.json({ result: { songs: [{ id: 42 }] } });
      }
      assert.equal(url.pathname, '/api/song/lyric');
      assert.equal(url.search, '?id=42&lv=1&kv=1&tv=-1');
      return Response.json({ lrc: { lyric: '[00:02.10] Lời thử' } });
    }
    assert.equal(url.hostname, 'api.lyrics.ovh');
    assert.equal(url.pathname, '/v1/AC%2FDC/Track%20Name');
    return Response.json({ lyrics: 'Văn bản thử' });
  });
  const search = await request({ provider: 'netease', q: 'Hà Nhi' });
  assert.equal(search.body.result.songs[0].id, 42);
  const lrc = await request({ provider: 'netease', id: '42' });
  assert.match(lrc.body.lrc.lyric, /^\[00:02.10\]/);
  const plain = await request({ provider: 'ovh', artist: 'AC/DC', title: 'Track Name' });
  assert.equal(plain.body.lyrics, 'Văn bản thử');
});
