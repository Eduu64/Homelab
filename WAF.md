# WAF local

El frontal usa ModSecurity y OWASP CRS instalado con paquetes Debian. Empieza en DetectionOnly para conservar las funciones y medir falsos positivos. Prueba el login, Drive-PDF con subida y anotaciones, LaTeX con compilación y los avisos de Discord. Después activa el bloqueo con `HOMELAB_WAF_MODE=On ./install.sh --tailscale` (omite --tailscale si solo usas LAN). El modo se fija al construir la imagen.

El frontal está conectado a redes internas. En VPN, Tailscale comparte espacio de red con un relay separado, que tiene salida para la coordinación y reenvía al frontal por la red interna. El WAF guarda en el registro local de Docker solo la cabecera y el cierre de auditoría de ModSecurity. No guarda las cabeceras HTTP, cookies, documentos ni cuerpos. Las descargas de paquetes ocurren durante el build. Los archivos PDF declarados como application/pdf se pasan sin inspeccionar el cuerpo para conservar las subidas grandes. Las otras peticiones tienen inspección parcial con límites. El WAF no sustituye un escáner de archivos.

Boletines sigue usando su propio Tinyproxy de salida con lista cerrada y CONNECT HTTPS. El WAF solo protege las peticiones que llegan a las interfaces. Consulta Estado > Comprobar conexión en Boletines para verificar las fuentes y envía un aviso de prueba a Discord. Monitor conserva la salida de Discord mediante su Tinyproxy y sigue leyendo las credenciales de observabilidad/.env.

Consulta los registros locales con docker compose logs --tail=100 proxy. Si encuentras un falso positivo, conserva solo el ID de regla y la ruta sin parámetros para crear una excepción estrecha. Puedes volver a detección ejecutando el instalador sin HOMELAB_WAF_MODE=On.
