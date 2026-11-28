const hostname = location.hostname || '192.168.1.94';
document.querySelector('#host').textContent = hostname;
for (const link of document.querySelectorAll('a[data-port]')) {
  link.href = 'http://' + hostname + ':' + link.dataset.port + '/';
}
