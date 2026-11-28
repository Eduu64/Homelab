const hostname = location.hostname || '192.168.1.94';
document.querySelector('#host').textContent = hostname;
for (const link of document.querySelectorAll('a[data-port]')) {
  const names = {8080: 'quizes', 8090: 'drive', 3000: 'boletines', 8088: 'monitor'};
  link.href = location.protocol === 'https:'
    ? 'https://' + names[link.dataset.port] + '.home.arpa/'
    : 'http://' + hostname + ':' + link.dataset.port + '/';
}
