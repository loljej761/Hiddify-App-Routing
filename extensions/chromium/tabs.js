// Local browser helper. Never send titles, full URLs, or incognito data.
const api = globalThis.browser ?? chrome;
const pages = new Map();
let secret, heartbeat, timeout;
let ws, ready = false, timer;
function host(url) {
  try {
    const u = new URL(url);
    const h = u.hostname.replace(/\.$/, '');
    if (/^https?:$/.test(u.protocol) && /^[a-z0-9.-]+\.[a-z][a-z0-9-]*$/.test(h)
        && !/\.(local|internal|localhost|lan|home|arpa)$/.test(h)) return h;
  } catch {}
}
function schedule() {
  if (!ready || timer) return;
  timer = setTimeout(() => {
    timer = null;
    if (!ready || ws.readyState !== 1 || ws.bufferedAmount > 500000) return;
    let size = 0;
    const rows = [];
    for (const p of [...pages.values()].sort((a,b) => Number(b.active)-Number(a.active))) {
      const row = {host:p.host, deps:[...p.deps], icon:p.icon};
      size += JSON.stringify(row).length;
      if (size > 460000 || rows.length >= 100) break;
      rows.push(row);
    }
    ws.send(JSON.stringify(rows));
  }, 400);
}
function observe(p, h, failed) {
  if (!p || !h || p.host === h || h.endsWith('.'+p.host)) return;
  if (!p.deps.has(h) && p.deps.size >= 64) {
    if (!failed) return;
    p.deps.delete(p.deps.keys().next().value);
  }
  if (p.deps.get(h) === failed) return;
  p.deps.set(h, failed);
  schedule();
}
async function favicon(p, url) {
  if (!api.runtime.getURL?.('/').startsWith('chrome-extension://')) return;
  try {
    const path = new URL(api.runtime.getURL('/_favicon/'));
    path.searchParams.set('pageUrl', url);
    path.searchParams.set('size', '32');
    const data = new Uint8Array(await (await fetch(path)).arrayBuffer());
    if (data.length < 24 || data.length > 6000 || data[0] !== 137) return;
    p.icon = btoa(String.fromCharCode(...data));
    schedule();
  } catch {}
}
// Query resource timing once for tabs that loaded before the helper connected.
// Return only hosts from the isolated world.
async function existing(id, p) {
  try {
    const [frame] = await api.scripting.executeScript({target:{tabId:id}, func:() => {
      const hosts = new Set();
      for (const entry of performance.getEntriesByType('resource')) {
        try {
          const u = new URL(entry.name);
          if (/^https?:$/.test(u.protocol)) hosts.add(u.hostname);
        } catch {}
        if (hosts.size >= 64) break;
      }
      return [location.hostname,...hosts];
    }});
    if (pages.get(id) !== p || frame.result[0] !== p.host) return;
    for (const h of frame.result.slice(1)) {
      if (!p.deps.has(h)) observe(p, host('https://'+h), false);
    }
  } catch {}
}
function track(tab, reset = false) {
  if (!ready) return;
  const h = !tab.incognito && host(tab.url);
  if (!h) {
    if (pages.delete(tab.id)) schedule();
    return;
  }
  let p = pages.get(tab.id);
  if (!p || p.host !== h || reset) {
    p = {host:h, deps:new Map()};
    pages.set(tab.id,p);
    if (!tab.discarded && tab.status === 'complete') existing(tab.id,p);
    favicon(p,tab.url);
  }
  p.active = tab.active;
  schedule();
}
function request(d, failed) {
  if (!ready || d.incognito || d.tabId < 0 || d.type === 'main_frame') return;
  if (failed && !/TIMED_OUT|TIMEOUT|RESET|REFUSED|NAME_NOT_RESOLVED|UNKNOWN_HOST|CONNECTION_CLOSED|UNREACHABLE|CONNECTION_FAILED|NET_INTERRUPT/.test(d.error || '')) return;
  observe(pages.get(d.tabId),host(d.url),failed);
}
const filter = {urls:['http://*/*','https://*/*']};
api.webRequest.onCompleted.addListener(d => {
  if (d.statusCode < 400) request(d,false);
}, filter);
api.webRequest.onErrorOccurred.addListener(d => request(d,true),filter);
api.tabs.onUpdated.addListener((id, change, tab) => {
  if (tab.incognito || change.url || change.status) track(tab, change.status === 'loading');
  const page = pages.get(id);
  if (!page || tab.incognito) return;
  if (change.status === 'complete') existing(id,page);
  if (change.favIconUrl || change.status === 'complete') favicon(page,tab.url);
});
api.tabs.onRemoved.addListener(id => { if (pages.delete(id)) schedule(); });
api.tabs.onActivated.addListener(async ({tabId}) => {
  if (!ready) return;
  const session = ws;
  for (const p of pages.values()) p.active=false;
  try {
    const tab = await api.tabs.get(tabId);
    if (session === ws) track(tab);
  } catch {}
});
async function sign(value) {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey('raw',enc.encode(secret),{name:'HMAC', hash:'SHA-256'},false,['sign']);
  return btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(value)))));
}
function disconnect() {
  const previous = ws;
  ws = null;
  ready = false;
  pages.clear();
  clearTimeout(timer);
  timer = null;
  clearInterval(heartbeat);
  clearTimeout(timeout);
  if (previous && previous.readyState < 2) previous.close();
}
function connect() {
  if (!secret || (ws && ws.readyState <= 1)) return;
  const sock = ws = new WebSocket('ws://127.0.0.1:39761/tabs');
  const nonce = crypto.randomUUID();
  timeout = setTimeout(() => { if (sock === ws && !ready) disconnect(); }, 6000);
  sock.onopen = () => { if (sock === ws) sock.send(nonce); };
  sock.onmessage = async e => {
    if (sock !== ws || ready || typeof e.data !== 'string' || e.data.length > 160) return;
    const [challenge,proof] = e.data.split(' ');
    const msg = nonce+' '+challenge;
    if (proof !== await sign('app '+msg)) return sock.close();
    const response = await sign('browser '+msg);
    if (ws !== sock || ready || sock.readyState !== 1) return;
    sock.send(response);
    ready = true;
    clearTimeout(timeout);
    heartbeat = setInterval(() => {
      if (sock === ws && sock.readyState === 1) sock.send('ping');
    },20000);
    const tabs = await api.tabs.query({});
    if (ws !== sock) return;
    for (const tab of tabs) track(tab);
    schedule();
  };
  sock.onclose = () => { if (ws === sock) disconnect(); };
}
api.storage.local.setAccessLevel?.({accessLevel:'TRUSTED_CONTEXTS'});
let revision = 0;
async function restore(){
  const rev = ++revision;
  const saved = await api.storage.local.get('pair');
  if (rev !== revision) return;
  if (secret !== saved.pair) disconnect();
  secret = saved.pair;
  connect();
}
api.runtime.onMessage.addListener((msg,sender,reply)=>{
  if (sender.id !== api.runtime.id || msg !== 'status') return;
  restore().then(()=>reply({paired:!!secret,ready}),()=>reply({paired:false,ready:false}));
  return true;
});
api.storage.onChanged.addListener((changes,area)=>{
  if(area === 'local' && changes.pair) {
    ++revision;
    secret = undefined;
    disconnect();
    if (changes.pair.newValue) restore();
  }
});
api.runtime.onInstalled.addListener(({reason})=>{
  if(reason === 'install') api.runtime.openOptionsPage();
});
api.action.onClicked.addListener(()=>api.runtime.openOptionsPage());
api.runtime.onStartup.addListener(restore);
api.alarms.onAlarm.addListener(restore);
api.alarms.create('connect',{periodInMinutes:1});
restore();

