// Host-side implementation of the LX Music custom-source script interface.
(() => {
  const host = window.LxSourceHost;
  const events = Object.freeze({request: 'request', inited: 'inited', updateAlert: 'updateAlert'});
  const callbacks = new Map();
  let nextRequest = 0;
  let handler;
  let initialized = false;
  const post = (message) => host.post(JSON.stringify(message));

  function from(value, encoding = 'utf8') {
    if (typeof value !== 'string') return new Uint8Array(value?.data ?? value);
    if (encoding === 'base64') return Uint8Array.from(atob(value), (c) => c.charCodeAt(0));
    if (encoding === 'hex') return Uint8Array.from(value.match(/[a-f0-9]{2}/gi) ?? [], (s) => parseInt(s, 16));
    if (encoding === 'binary' || encoding === 'latin1') return Uint8Array.from(value, (c) => c.charCodeAt(0));
    return new TextEncoder().encode(value);
  }

  function bufToString(value, encoding = 'utf8') {
    const bytes = from(value, 'binary');
    if (encoding === 'hex') return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    if (encoding === 'base64' || encoding === 'binary' || encoding === 'latin1') {
      let binary = '';
      for (let start = 0; start < bytes.length; start += 8192) {
        binary += String.fromCharCode(...bytes.subarray(start, start + 8192));
      }
      return encoding === 'base64' ? btoa(binary) : binary;
    }
    return new TextDecoder().decode(bytes);
  }

  function utility(operation, ...args) {
    const response = JSON.parse(host.utility(operation, JSON.stringify(args)));
    if (response.error) throw new Error(response.error);
    return response.value;
  }

  function request(url, options, callback) {
    if (typeof options === 'function') [options, callback] = [{}, options];
    const id = ++nextRequest;
    callbacks.set(id, callback);
    post({kind: 'http', id, url, options: options ?? {}});
    return () => {
      callbacks.delete(id);
      post({kind: 'abort', id});
    };
  }

  window.__lxHttpResult = ({id, error, response}) => {
    const callback = callbacks.get(id);
    if (!callbacks.delete(id)) return;
    if (error) callback(new Error(error), null, null);
    else {
      response.raw = from(response.raw, 'base64');
      callback(null, response, response.body);
    }
  };

  window.__lxStart = (script, scriptInfo) => {
    const lx = {
      EVENT_NAMES: events,
      currentScriptInfo: Object.freeze({...scriptInfo, rawScript: script}),
      version: '2.0.0',
      env: 'desktop',
      on: async (event, listener) => {
        if (event !== events.request || typeof listener !== 'function') throw new Error('Unsupported LX event');
        handler = listener;
      },
      send: async (event, info) => {
        if (event === events.updateAlert) return;
        if (event !== events.inited || initialized) throw new Error('Unsupported LX event');
        initialized = true;
        const kg = info?.sources?.kg;
        post({kind: 'inited', qualities: kg?.type === 'music' &&
          kg.actions?.includes('musicUrl') && typeof handler === 'function' ? kg.qualitys : []});
      },
      request,
      utils: {
        buffer: {from, bufToString},
        crypto: {
          md5: (value) => bufToString(from(utility('md5', bufToString(typeof value === 'string' ? from(value) : value, 'base64')), 'base64'), 'hex'),
          randomBytes: (size) => from(utility('random', size), 'base64'),
          aesEncrypt: (buffer, mode, key, iv) => from(utility('aes', mode,
            bufToString(buffer, 'base64'), bufToString(key, 'base64'), iv == null ? '' : bufToString(iv, 'base64')), 'base64'),
          rsaEncrypt: (buffer, key) => from(utility('rsa', bufToString(buffer, 'base64'), key), 'base64'),
        },
        zlib: {
          inflate: async (buffer) => from(utility('inflate', bufToString(buffer, 'base64')), 'base64'),
          deflate: async (buffer) => from(utility('deflate', bufToString(buffer, 'base64')), 'base64'),
        },
      },
    };
    Object.defineProperty(window, 'lx', {value: Object.freeze(lx)});
    const initFailed = () => {
      if (!initialized) post({kind: 'initError'});
    };
    window.addEventListener('error', initFailed);
    window.addEventListener('unhandledrejection', initFailed);
    try {
      (0, eval)(script);
    } catch (_) {
      initFailed();
    }
  };

  window.__lxResolve = async (id, info) => {
    try {
      const url = await handler({source: 'kg', action: 'musicUrl', info});
      post({kind: 'resolved', id, url: typeof url === 'string' ? url : null});
    } catch (_) {
      post({kind: 'resolved', id});
    }
  };
})();
