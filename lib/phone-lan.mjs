import {request} from 'node:http';
import {createServer} from 'node:https';
import {isIPv4} from 'node:net';
import {once} from 'node:events';

const ipv4 = address => address.split('.').reduce((n, part) => (n << 8) | Number(part), 0) >>> 0;
const blocks = [['10.0.0.0', 8], ['172.16.0.0', 12], ['192.168.0.0', 16]];

// Bind only to the chosen private interface. A wide or malformed mask must not
// inadvertently allow non-LAN addresses.
export function privateSubnet(address, netmask) {
  if (!isIPv4(address) || !isIPv4(netmask)) throw new Error('IPv4 LAN interface required');
  const mask = ipv4(netmask);
  const bits = Math.clz32(~mask);
  const block = blocks.find(([base, prefix]) => bits >= prefix &&
    (ipv4(address) >>> (32 - prefix)) === (ipv4(base) >>> (32 - prefix)));
  if (!block || bits > 30 || (0xffffffff << (32 - bits)) >>> 0 !== mask) {
    throw new Error('Private LAN subnet required');
  }
  return peer => Boolean(isIPv4(peer) && (ipv4(peer) & mask) === (ipv4(address) & mask));
}

// Build a canonical origin-form request. Never forward a user-supplied host,
// URL, cookies, proxy headers, owner routes, or the legacy local workbench.
export function phoneRoute(method, path) {
  if (typeof path !== 'string' || path.length > 3072) return;
  if (method === 'GET') {
    if (/^\/api\/v1\/(diagnostics|pairings\/pair_[a-f0-9-]{36}|watch\/(me|jobs\/job_[a-f0-9-]{36}(\/(brief|report))?))$/.test(path)) return path;
    if (/^\/api\/v1\/watch\/feed(\?[a-zA-Z0-9%&=_+.-]*)?$/.test(path)) return path;
  }
  if (method === 'POST' && ['/api/v1/pairings','/api/v1/watch/captures','/api/v1/watch/asks','/api/v1/watch/search'].includes(path)) return path;
}

export function phoneGateway({address, netmask, authority, backendPort, key, cert, log = () => {}, current = () => true}) {
  const allowed = privateSubnet(address, netmask);
  const server = createServer({key, cert, minVersion:'TLSv1.2', requestTimeout:30000, headersTimeout:10000}, (req, res) => {
    const path = phoneRoute(req.method, req.url);
    if (!current() || !allowed(req.socket.remoteAddress) || !path || req.headers.host !== authority ||
        req.headers.origin !== undefined || req.headers.cookie !== undefined) {
      res.writeHead(403, {'Connection':'close'}).end();
      return;
    }
    const headers = {};
    for (const key of ['authorization','idempotency-key','content-type']) {
      if (req.headers[key] !== undefined) headers[key] = req.headers[key];
    }
    const source = req.socket.remoteAddress === address ? 'Mac' : 'LAN';
    const route = path.split('?')[0].replace(/\/(pair|job)_[a-f0-9-]{36}/g, '/:id');
    const upstream = request({hostname:'127.0.0.1', port:backendPort, method:req.method, path, headers}, response => {
      const outgoing = {'Cache-Control':'no-store'};
      for (const key of ['content-type','x-request-id','retry-after']) {
        if (response.headers[key] !== undefined) outgoing[key] = response.headers[key];
      }
      res.writeHead(response.statusCode, outgoing);
      res.once('finish', () => log({source,route,status:response.statusCode,requestId:outgoing['x-request-id']}));
      response.once('error', () => res.destroy());
      response.pipe(res);
    });
    upstream.setTimeout(25000, () => upstream.destroy());
    upstream.once('error', () => {
      if (res.headersSent) res.destroy();
      else res.writeHead(502).end();
    });
    req.once('error', () => upstream.destroy());
    res.once('close', () => { if (!res.writableFinished) upstream.destroy(); });
    req.pipe(upstream);
  });
  server.on('tlsClientError', error => log({event:'tlsError',code:error.code}));
  return server;
}

// DHCP can change underneath a running Mac. Rebind only the gateway, leaving
// the loopback owner session and the job worker untouched. Fail closed on
// disconnect, unknown networks and the interval before the next refresh.
export function followPhoneInterface({readInterface, port, create, log = () => {}}) {
  let active, closed = false, refreshing;
  function stop() {
    if (!active) return;
    const {server} = active;
    active = undefined;
    server.close();
    server.closeAllConnections();
  }
  const matches = (a,b) => a && b && a.address === b.address && a.netmask === b.netmask;
  async function update() {
    const next = readInterface();
    if (closed || matches(active?.lan, next)) return;
    if (active) { stop(); log({event:'listenerPaused'}); }
    if (!next) return;
    try { privateSubnet(next.address, next.netmask); } catch { return; }
    const server = create(next, () => !closed && matches(next,readInterface()));
    active = {server, lan:next};
    try {
      server.listen(port,next.address);
      await once(server,'listening');
      if (closed) return;
      server.on('error', () => {
        if (server === active?.server) { stop(); log({event:'listenerError'}); }
      });
      log({event:'listenerReady'});
    } catch (error) {
      if (server === active?.server) stop();
      throw error;
    }
  }
  return {
    refresh() {
      if (closed) return Promise.resolve();
      return refreshing ??= update().finally(() => { refreshing = undefined; });
    },
    async close() {
      closed = true;
      try { await refreshing; } finally { stop(); }
    }
  };
}
