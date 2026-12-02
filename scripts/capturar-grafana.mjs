// Captura de un tablero de Grafana local con Chrome sin ventana y CDP, para
// las figuras del informe de A11 y A12 (las capturas originales de cada corrida
// quedan como evidencia). Chrome corre con un perfil propio en la carpeta
// temporal, la hora se fija en America/Argentina/Buenos_Aires (la de la
// estación) y la sesión se abre en el Grafana del ensayo con el usuario por
// defecto del entorno local. Solo lee: no cambia tableros ni datos.
// Uso: node scripts/capturar-grafana.mjs <url> <ancho> <alto> <escala> <salida.png> [hasta:<texto>]
//   ancho y alto en px CSS; escala es el factor de píxeles del dispositivo.
//   hasta:<texto> recorta desde arriba hasta el panel cuyo título contiene
//   <texto>; sin él, captura la ventana entera.
// Requiere Node 22 o posterior (WebSocket incluido) y Chrome instalado.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

const [, , url, ancho, alto, escala, salida, recorte] = process.argv;
const perfil = path.join(os.tmpdir(), 'capturar-grafana-perfil');
const puerto = 9333;
const chrome = spawn('C:/Program Files/Google/Chrome/Application/chrome.exe', [
  '--headless=new', `--remote-debugging-port=${puerto}`, `--user-data-dir=${perfil}`,
  '--no-first-run', '--no-default-browser-check', '--hide-scrollbars', 'about:blank'], { stdio: 'ignore' });
const espera = (ms) => new Promise(r => setTimeout(r, ms));

try {
  let ws;
  for (let k = 0; k < 50 && !ws; k++) {
    try {
      const t = await (await fetch(`http://127.0.0.1:${puerto}/json/list`)).json();
      const p = t.find(x => x.type === 'page');
      if (p) ws = p.webSocketDebuggerUrl;
    } catch { }
    if (!ws) await espera(200);
  }
  const s = new WebSocket(ws);
  await new Promise(r => s.addEventListener('open', r));
  let n = 0; const pend = new Map();
  s.addEventListener('message', ev => { const m = JSON.parse(ev.data); if (m.id && pend.has(m.id)) { pend.get(m.id)(m); pend.delete(m.id); } });
  const cdp = (method, params = {}) => new Promise((res, rej) => { const id = ++n; pend.set(id, m => m.error ? rej(new Error(method + ': ' + m.error.message)) : res(m.result)); s.send(JSON.stringify({ id, method, params })); });
  const evalua = async (expr) => (await cdp('Runtime.evaluate', { expression: expr, awaitPromise: true, returnByValue: true })).result.value;

  await cdp('Page.enable');
  await cdp('Emulation.setTimezoneOverride', { timezoneId: 'America/Argentina/Buenos_Aires' });
  await cdp('Emulation.setDeviceMetricsOverride', { width: +ancho, height: +alto, deviceScaleFactor: +escala, mobile: false });
  // Sesión en el Grafana local del ensayo (usuario por defecto del entorno).
  await cdp('Page.navigate', { url: 'http://127.0.0.1:3000/login' }); await espera(3000);
  const login = await evalua(`fetch('/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({user:'admin',password:'admin'})}).then(r=>r.status)`);
  if (login !== 200) throw new Error('login: ' + login);
  await cdp('Page.navigate', { url });
  // Espera a que no haya paneles cargando.
  await espera(4000);
  for (let k = 0; k < 40; k++) {
    const cargando = await evalua(`document.querySelectorAll('[aria-label="Panel loading bar"], [data-testid="Spinner"]').length`);
    if (!cargando) break; await espera(500);
  }
  await espera(2000);
  let clip;
  if (recorte && recorte.startsWith('hasta:')) {
    const texto = recorte.slice(6);
    const y = await evalua(`(()=>{const h=[...document.querySelectorAll('h2,h6,[data-testid*="header"]')].find(e=>e.textContent.includes(${JSON.stringify(texto)}));if(!h)return null;let e=h;while(e&&!(e.getBoundingClientRect().height>100&&e.getBoundingClientRect().width>300))e=e.parentElement;return e?e.getBoundingClientRect().top:null})()`);
    if (y == null) throw new Error('no se encontró el panel ' + texto);
    clip = { x: 0, y: 0, width: +ancho, height: Math.floor(y) - 4, scale: 1 };
  }
  const img = await cdp('Page.captureScreenshot', { format: 'png', ...(clip ? { clip } : {}) });
  fs.writeFileSync(salida, Buffer.from(img.data, 'base64'));
  console.log('escrita', salida, clip ? `recorte ${clip.height}` : '');
  s.close();
} finally {
  chrome.kill();
}
