const hostname = location.hostname || '192.168.1.94';
document.querySelector('#host').textContent = hostname;
for (const link of document.querySelectorAll('a[data-port]')) {
  link.href = 'http://' + hostname + ':' + link.dataset.port + '/';
}

const statusText = document.querySelector('#telemetry-state');
const graph = document.querySelector('#cpu-path');
const range = document.querySelector('#cpu-range');
const readings = ['cpu', 'ram', 'disk', 'temp'];
let pending = false;
let timer;

function showStatus(message) {
  if (statusText.textContent !== message) statusText.textContent = message;
}

async function refreshMonitor() {
  if (pending || document.hidden) return;
  pending = true;
  try {
    const response = await fetch('/api/system-summary', {
      cache: 'no-store', signal: AbortSignal.timeout(6000),
    });
    if (!response.ok) throw new Error('Monitor no disponible');
    const data = await response.json();
    if (!Number.isFinite(data.updated) || Date.now() / 1000 - data.updated > 45) {
      throw new Error('Monitor sin datos recientes');
    }
    const number = new Intl.NumberFormat('es', { maximumFractionDigits: 1 });
    for (const key of readings) {
      const value = data.metrics?.[key];
      document.getElementById(key).textContent = Number.isFinite(value)
        ? number.format(value) + (key === 'temp' ? ' °C' : ' %') : '—';
    }
    const samples = [];
    let newSegment = true;
    for (const [timestamp, reading] of data.recent ?? []) {
      const age = data.updated - Date.parse(timestamp) / 1000;
      if (!Number.isFinite(age) || age < -1 || age > 3600 || !Number.isFinite(reading?.cpu)) {
        newSegment = true;
        continue;
      }
      const x = 640 * (1 - Math.max(0, age) / 3600);
      const y = 90 - 0.8 * Math.min(100, Math.max(0, reading.cpu));
      samples.push({ value: reading.cpu, command: (newSegment ? 'M' : 'L') + x.toFixed(1) + ' ' + y.toFixed(1) });
      newSegment = false;
    }
    graph.setAttribute('d', samples.map(sample => sample.command).join(' '));
    range.textContent = samples.length > 1
      ? 'Última hora · entre ' + number.format(Math.min(...samples.map(s => s.value))) + ' y ' + number.format(Math.max(...samples.map(s => s.value))) + ' %'
      : 'Recopilando historial de CPU';
    showStatus('Monitor conectado');
  } catch {
    for (const key of readings) document.getElementById(key).textContent = '—';
    graph.removeAttribute('d');
    range.textContent = 'Historial no disponible';
    showStatus('Sin datos recientes de Monitor. Se reintentará automáticamente.');
  } finally {
    pending = false;
    if (!document.hidden) timer = setTimeout(refreshMonitor, 15000);
  }
}

document.addEventListener('visibilitychange', () => {
  clearTimeout(timer);
  if (!document.hidden) refreshMonitor();
});
refreshMonitor();
