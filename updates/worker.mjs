const latestKey = 'diplayer/latest.apk';
const maxBytes = 64 * 1024 * 1024;
const digestPattern = /^[0-9a-f]{64}$/;
const apkPath = /^\/apk\/([1-9][0-9]{0,9})-([0-9a-f]{64})\.apk$/;
const privateResponse = { 'Cache-Control': 'private, no-store' };
const issuer = 'https://token.actions.githubusercontent.com';
const audience = 'diplayer-update-publisher';
const workflow = 'ipotatow/diplayer/.github/workflows/flutter-android.yml@refs/heads/main';

function status(code, message = null) {
  return new Response(message, { status: code, headers: privateResponse });
}

function decodeBase64(value) {
  return Uint8Array.from(atob(value.replaceAll('-', '+').replaceAll('_', '/')), char => char.charCodeAt(0));
}

function validVersionCode(code) {
  return Number.isInteger(code) && code > 0 && code <= 2100000000;
}

async function canRead(request, env) {
  const token = request.headers.get('Authorization')?.match(/^Bearer ([a-f0-9]{48})$/)?.[1];
  if (!token || !digestPattern.test(env.READ_TOKEN_HASH ?? '')) return false;
  const actual = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  const expected = Uint8Array.from(env.READ_TOKEN_HASH.match(/../g), byte => parseInt(byte, 16));
  return crypto.subtle.timingSafeEqual(actual, expected);
}

function rejectPublisher(outcome, details = {}) {
  console.warn(JSON.stringify({ action: 'publish-auth', outcome, ...details }));
  return false;
}

async function canPublish(request) {
  const token = request.headers.get('Authorization')?.match(/^Bearer ([\w.-]+)$/)?.[1];
  if (!token || token.length > 8192) return rejectPublisher('invalid-authorization-header');
  try {
    const [encodedHeader, encodedClaims, signature, extra] = token.split('.');
    if (!encodedHeader || !encodedClaims || !signature || extra !== undefined) return rejectPublisher('malformed-jwt');
    const parse = value => JSON.parse(new TextDecoder().decode(decodeBase64(value)));
    const header = parse(encodedHeader);
    const claims = parse(encodedClaims);
    const now = Math.floor(Date.now() / 1000);
    if (header.alg !== 'RS256' || typeof header.kid !== 'string' ||
        claims.iss !== issuer || claims.aud !== audience ||
        String(claims.repository_id) !== '1470173270' || claims.repository?.toLowerCase() !== 'ipotatow/diplayer' ||
        claims.ref !== 'refs/heads/main' || claims.workflow_ref?.toLowerCase() !== workflow ||
        claims.event_name !== 'workflow_dispatch' ||
        !Number.isInteger(claims.exp) || claims.exp <= now ||
        !Number.isInteger(claims.nbf) || claims.nbf > now + 30) {
      return rejectPublisher('invalid-claims');
    }

    const response = await fetch(issuer + '/.well-known/jwks', {
      redirect: 'manual',
      headers: { 'User-Agent': 'DiPlayer-Updates/1.0' },
    });
    if (!response.ok) return rejectPublisher('jwks-unavailable', { status: response.status });
    const { keys } = await response.json();
    const jwk = keys.find(key => key.kid === header.kid && key.kty === 'RSA');
    if (!jwk) return rejectPublisher('signer-key-missing', { keyCount: keys.length });
    const algorithm = 'RSASSA-PKCS1-v1_5';
    const key = await crypto.subtle.importKey('jwk', jwk, { name: algorithm, hash: 'SHA-256' }, false, ['verify']);
    const verified = await crypto.subtle.verify(
      algorithm, key, decodeBase64(signature), new TextEncoder().encode(encodedHeader + '.' + encodedClaims),
    );
    return verified || rejectPublisher('invalid-signature');
  } catch (error) {
    return rejectPublisher('verification-failed', { error: String(error) });
  }
}

function releaseMetadata(object) {
  if (!object) return null;
  const metadata = object.customMetadata ?? {};
  const versionCode = Number(metadata['version-code']);
  const versionName = metadata['version-name'];
  const sha256 = metadata.sha256;
  if (!validVersionCode(versionCode) || !versionName ||
      !digestPattern.test(sha256 ?? '') || object.size <= 0 || object.size > maxBytes) {
    return null;
  }
  const notes = new TextDecoder().decode(decodeBase64(metadata['notes-base64'] ?? ''));
  return { versionCode, versionName, sha256, notes, size: object.size };
}

async function publish(request, bucket, apk) {
  if (!await canPublish(request)) return status(401);
  const versionCode = Number(apk[1]);
  const sha256 = apk[2];
  const versionName = request.headers.get('X-DiPlayer-Version') ?? '';
  const notes = request.headers.get('X-DiPlayer-Notes') ?? '';
  const size = Number(request.headers.get('Content-Length'));
  if (!validVersionCode(versionCode) ||
      !/^\d{1,8}\.\d{1,8}\.\d{1,8}$/.test(versionName) ||
      !/^[A-Za-z0-9+/]{0,1368}={0,2}$/.test(notes) ||
      !Number.isInteger(size) || size <= 0 || size > maxBytes || !request.body) {
    return status(400, 'Invalid release metadata');
  }
  try {
    if (decodeBase64(notes).length > 1024) return status(400, 'Release notes are too long');
  } catch {
    return status(400, 'Invalid release notes');
  }

  const previous = await bucket.head(latestKey);
  const current = releaseMetadata(previous);
  if (previous && !current) return status(409, 'Existing release metadata is invalid');
  if (current?.versionCode === versionCode && current.sha256 === sha256) return status(204);
  if (current && current.versionCode >= versionCode) return status(409, 'Use a higher versionCode');

  const written = await bucket.put(latestKey, request.body, {
    sha256,
    onlyIf: previous ? { etagMatches: previous.etag } : { etagDoesNotMatch: '*' },
    customMetadata: { 'version-code': apk[1], 'version-name': versionName, sha256, 'notes-base64': notes },
    httpMetadata: { contentType: 'application/vnd.android.package-archive' },
  });
  return written ? status(201) : status(409, 'Release changed during upload');
}

export default {
  async fetch(request, env, context) {
    const url = new URL(request.url);
    const manifest = url.pathname === '/latest.json';
    const apk = apkPath.exec(url.pathname);
    if (!manifest && !apk) return status(404);

    try {
      if (apk && request.method === 'PUT') return await publish(request, env.UPDATES, apk);
      if (request.method !== 'GET' && request.method !== 'HEAD') return status(405);
      if (!await canRead(request, env)) return status(401);

      const latest = await env.UPDATES.head(latestKey);
      const release = releaseMetadata(latest);
      if (!release) return status(latest ? 503 : 404);

      const head = request.method === 'HEAD';
      if (manifest) {
        return head
          ? new Response(null, { headers: { ...privateResponse, 'Content-Type': 'application/json' } })
          : Response.json(release, { headers: privateResponse });
      }
      if (apk[1] !== String(release.versionCode) || apk[2] !== release.sha256) return status(412);

      const headers = new Headers({
        ...privateResponse,
        'Content-Type': 'application/vnd.android.package-archive',
        'Content-Disposition': 'attachment; filename="DiPlayer-arm64.apk"',
        'Content-Length': String(latest.size),
        ETag: latest.httpEtag,
      });
      if (head) return new Response(null, { headers });

      const cacheKey = new URL(url.pathname, url.origin).href;
      const cache = caches.default;
      const cached = await cache.match(cacheKey);
      if (cached) return new Response(cached.body, { headers });

      const object = await env.UPDATES.get(latestKey, { onlyIf: { etagMatches: latest.etag } });
      if (!object?.body || object.version !== latest.version) return status(412);
      const response = new Response(object.body, { headers });
      const cachedResponse = response.clone();
      cachedResponse.headers.set('Cache-Control', 'public, max-age=3600');
      context.waitUntil(cache.put(cacheKey, cachedResponse).catch(error => {
        console.warn(JSON.stringify({ action: 'cache-apk', error: String(error) }));
      }));
      return response;
    } catch (error) {
      console.error(JSON.stringify({ action: 'serve-update', error: String(error) }));
      return status(503);
    }
  },
};
