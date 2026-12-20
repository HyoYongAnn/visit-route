/* 암호 잠금 + 이 기기 저장소(localStorage). claude.ai 없이 쓰기 위한 대체 층.
   data.bin = [salt 16][iv 16][HMAC-SHA256 32][AES-256-CBC(gzip(JSON))]
   키 = PBKDF2-SHA256(암호, salt, IT회) 64바이트 → 앞 32 암호화, 뒤 32 HMAC */
{
const IT = 310000, P = 'vr1:', KB = 'vr1key';
const of = window.fetch.bind(window);
let ready, DATA = null;
const dbP = new Promise(r => ready = r);
window.claude = { use: async () => dbP };
window.fetch = async (u, o) => String(u).endsWith('graph.json') ? (await dbP, new Response(DATA.graphText)) : of(u, o);

const b2u = s => Uint8Array.from(atob(s), c => c.charCodeAt(0));
const u2b = a => btoa(String.fromCharCode(...a));
let BUF = null;
async function unlock(pw, bits){
  if (!BUF) { const r = await of('data.bin', {cache:'no-cache'}); if (!r.ok) throw new Error('데이터 파일을 받지 못했어요 (' + r.status + ')'); BUF = new Uint8Array(await r.arrayBuffer()); }
  const salt = BUF.slice(0, 16), iv = BUF.slice(16, 32), mac = BUF.slice(32, 64), ct = BUF.slice(64);
  if (!bits){
    const k = await crypto.subtle.importKey('raw', new TextEncoder().encode(pw), 'PBKDF2', false, ['deriveBits']);
    bits = new Uint8Array(await crypto.subtle.deriveBits({name:'PBKDF2', salt, iterations:IT, hash:'SHA-256'}, k, 512));
  }
  const mk = await crypto.subtle.importKey('raw', bits.slice(32), {name:'HMAC', hash:'SHA-256'}, false, ['verify']);
  const signed = new Uint8Array(16 + ct.length); signed.set(iv); signed.set(ct, 16);
  if (!await crypto.subtle.verify('HMAC', mk, mac, signed)) return null;
  const ek = await crypto.subtle.importKey('raw', bits.slice(0, 32), 'AES-CBC', false, ['decrypt']);
  const gz = await crypto.subtle.decrypt({name:'AES-CBC', iv}, ek, ct);
  const txt = await new Response(new Blob([gz]).stream().pipeThrough(new DecompressionStream('gzip'))).text();
  return {txt, bits};
}

const ls = {
  get(k){ try { return JSON.parse(localStorage.getItem(P + k)); } catch { return null; } },
  set(k, v){ localStorage.setItem(P + k, JSON.stringify(v)); },
  del(k){ localStorage.removeItem(P + k); },
  keys(pre){ const r = []; for (let i = 0; i < localStorage.length; i++){ const k = localStorage.key(i); if (k && k.startsWith(P + pre)) r.push(k.slice(P.length)); } return r; }
};
function mkDb(d){
  const fixed = {}; d.roster.forEach((x, i) => fixed['roster/c' + i] = x); fixed['config/start'] = d.start;
  const get = p => p in fixed ? fixed[p] : ls.get(p);
  const L = new Set(), fire = () => L.forEach(f => f());
  const on = f => { L.add(f); setTimeout(f, 0); return () => L.delete(f); };
  addEventListener('storage', fire);
  const colSnap = c => { const ids = new Set([...Object.keys(fixed).filter(k => k.startsWith(c + '/')), ...ls.keys(c + '/')]);
    return {docs:[...ids].map(p => ({id:p.slice(c.length + 1), data:() => get(p)})), metadata:{fromCache:false}}; };
  const docSnap = p => { const v = get(p); return {exists:v != null, data:() => v, metadata:{fromCache:false}}; };
  return {
    collection: c => ({ onSnapshot(cb){ return on(() => cb(colSnap(c))); } }),
    doc: p => ({ onSnapshot(cb){ return on(() => cb(docSnap(p))); },
      async set(v){ ls.set(p, v); fire(); }, async delete(){ ls.del(p); fire(); } })
  };
}
function open(r){
  const all = JSON.parse(r.txt);
  DATA = {graphText: JSON.stringify(all.graph)};
  ready(mkDb(all));
  document.getElementById('gate')?.remove();
}

/* 기록 백업: 이 기기의 방문 기록·설정·경로를 파일로 내보내고 다른 기기에서 가져오기 */
window.vrBackup = () => { const o = {}; for (const k of ls.keys('')) o[k] = ls.get(k);
  const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([JSON.stringify(o)], {type:'application/json'}));
  const d = new Date(); a.download = `방문기록_${d.getFullYear()}${String(d.getMonth()+1).padStart(2,'0')}${String(d.getDate()).padStart(2,'0')}.json`; a.click(); };
window.vrRestore = file => file.text().then(t => { const o = JSON.parse(t); for (const k in o) if (/^(visits|plans|config)\//.test(k) && k !== 'config/start') ls.set(k, o[k]); location.reload(); });

addEventListener('DOMContentLoaded', async () => {
  const g = document.createElement('div'); g.id = 'gate';
  g.innerHTML = `<form><h1>방문 경로</h1><p>암호를 입력하세요.</p>
    <input id="gpw" type="password" autocomplete="current-password" aria-label="암호" required>
    <label><input id="grem" type="checkbox" checked> 이 기기에서 기억</label>
    <button>열기</button><p id="gmsg" role="status"></p></form>`;
  document.body.appendChild(g);
  const msg = t => g.querySelector('#gmsg').textContent = t;
  try { const kb = localStorage.getItem(KB); if (kb){ msg('여는 중…'); const r = await unlock(null, b2u(kb)); if (r) return open(r); localStorage.removeItem(KB); msg(''); } } catch(e){ msg(e.message); }
  g.querySelector('form').addEventListener('submit', async e => { e.preventDefault();
    msg('확인하는 중…');
    try { const r = await unlock(g.querySelector('#gpw').value);
      if (!r) return msg('암호가 틀렸어요.');
      if (g.querySelector('#grem').checked) try { localStorage.setItem(KB, u2b(r.bits)); } catch {}
      open(r);
    } catch(err){ msg('열지 못했어요: ' + err.message); } });
});
window.vrLock = () => { localStorage.removeItem(KB); location.reload(); };
}
