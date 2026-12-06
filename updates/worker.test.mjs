import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, sign } from 'node:crypto';
import test from 'node:test';

import worker from './worker.mjs';

test('keeps one publicly readable release and gates the edge cache by the live version', async t => {
  const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
  const atOrigin = path => 'https://diplayer.example' + path;
  const bearer = value => ({ Authorization: 'Bearer ' + value });
  const cached = new Map();
  const writes = [];
  const releases = new Map();
  const bucket = {
    async head(key) {
      assert.ok(['diplayer/latest.apk', 'diplayer/latest-macos-arm64.pkg'].includes(key));
      return releases.get(key);
    },
    async put(key, body, options) {
      const latest = await this.head(key);
      assert.deepEqual(options.onlyIf, latest ? { etagMatches: latest.etag } : { etagDoesNotMatch: '*' });
      const bytes = Buffer.from(await new Response(body).arrayBuffer());
      if (sha256(bytes) !== options.sha256) throw new Error('invalid digest');
      const version = String(writes.length + 1);
      const next = { etag: version, httpEtag: '"' + version + '"', version,
        size: bytes.length, bytes, customMetadata: options.customMetadata };
      releases.set(key, next);
      writes.push(key);
      return next;
    },
    async get(key, options) {
      const current = await this.head(key);
      return current.etag === options.onlyIf.etagMatches
        ? { ...current, body: new Response(current.bytes).body }
        : current;
    },
  };

  const pair = generateKeyPairSync('rsa', { modulusLength: 2048 });
  const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');
  const publicKey = { ...pair.publicKey.export({ format: 'jwk' }), kid: 'test' };
  const now = Math.floor(Date.now() / 1000);
  function identity(overrides) {
    const payload = encode({ iss: 'https://token.actions.githubusercontent.com',
      aud: 'diplayer-update-publisher', repository_id: '1470173270', repository: 'iPotatow/DiPlayer',
      ref: 'refs/heads/main', workflow_ref: 'iPotatow/DiPlayer/.github/workflows/flutter-android.yml@refs/heads/main',
      event_name: 'workflow_dispatch', nbf: now, exp: now + 60, ...overrides });
    const data = encode({ alg: 'RS256', kid: 'test' }) + '.' + payload;
    return data + '.' + sign('sha256', Buffer.from(data), pair.privateKey).toString('base64url');
  }

  t.mock.method(globalThis, 'fetch', async (url, options) => {
    assert.equal(url, 'https://token.actions.githubusercontent.com/.well-known/jwks');
    assert.equal(options.redirect, 'manual');
    return Response.json({ keys: [publicKey] });
  });
  t.after(() => { delete globalThis.caches; });
  globalThis.caches = { default: {
    async match(key) { return cached.get(key)?.clone(); },
    async put(key, value) { cached.set(key, value); },
  } };
  const env = { UPDATES: bucket };
  const context = { waitUntil(promise) { pending.push(promise); } };
  const pending = [];
  const get = (path, key) => worker.fetch(
    new Request(atOrigin(path), key ? { headers: bearer(key) } : {}), env, context,
  );
  const route = (code, bytes) => '/apk/' + code + '-' + sha256(bytes) + '.apk';
  function put(code, bytes, jwt = identity(), path = route(code, bytes)) {
    return worker.fetch(new Request(atOrigin(path), {
      method: 'PUT',
      headers: { ...bearer(jwt), 'Content-Length': String(Buffer.byteLength(bytes)),
        'X-DiPlayer-Version': '0.0.' + code, 'X-DiPlayer-Notes': Buffer.from('更新说明').toString('base64') },
      body: bytes,
    }), env, context);
  }

  assert.equal((await get('/latest.json', '00'.repeat(24))).status, 404);
  assert.equal((await get('/latest.json')).status, 404);
  assert.equal((await put(2, 'apk 2', '12'.repeat(24))).status, 401);
  assert.equal((await put(2, 'apk 2', identity({ ref: 'refs/heads/other' }))).status, 401);
  assert.equal((await put(2, 'apk 2')).status, 201);
  assert.deepEqual(await (await get('/latest.json')).json(), {
    versionCode: 2, versionName: '0.0.2', size: 5, sha256: sha256('apk 2'), notes: '更新说明',
  });
  const download = await get(route(2, 'apk 2'));
  assert.equal(download.headers.get('Cache-Control'), 'private, no-store');
  assert.equal(await download.text(), 'apk 2');
  await Promise.all(pending);
  assert.equal(cached.size, 1);
  assert.equal((await get(route(2, 'apk 2'), '00'.repeat(24))).status, 200);
  assert.equal(await (await get(route(2, 'apk 2'))).text(), 'apk 2');
  assert.equal((await put(2, 'apk 2')).status, 204);
  assert.equal((await put(1, 'old')).status, 409);
  assert.equal((await put(3, 'apk 3')).status, 201);
  assert.equal((await get(route(2, 'apk 2'))).status, 412);
  assert.equal(await (await get(route(3, 'apk 3'))).text(), 'apk 3');
  assert.equal((await get('/macos/latest.json')).status, 404);
  const macRoute = '/macos/pkg/2-' + sha256('mac 2') + '.pkg';
  assert.equal((await put(2, 'mac 2', identity(), macRoute)).status, 201);
  assert.equal((await (await get('/macos/latest.json')).json()).versionCode, 2);
  assert.equal((await (await get('/latest.json')).json()).versionCode, 3);
  const macDownload = await get(macRoute);
  assert.match(macDownload.headers.get('Content-Disposition'), /macOS-arm64\.pkg/);
  assert.equal(await macDownload.text(), 'mac 2');
  await Promise.all(pending);
  assert.deepEqual(writes, ['diplayer/latest.apk', 'diplayer/latest.apk', 'diplayer/latest-macos-arm64.pkg']);
});
