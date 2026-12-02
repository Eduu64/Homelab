# Homelab con Monitor integrado

El acceso actual usa HTTP en la LAN, TOTP en el frontal y Tailscale opcional para el acceso remoto. Sigue [la guía de instalación y migración](DESPLIEGUE.md) antes de actualizar una instalación anterior.

## Referencia del despliegue anterior

Nginx sirve el panel principal y recibe las conexiones a las aplicaciones. Docker publica los puertos en la IPv4 LAN indicada por `HOMELAB_LAN_IP`. Usa la dirección real de tu servidor en lugar de la del ejemplo.

| Servicio | Puerto HTTP | Repositorio |
| --- | ---: | --- |
| Panel | 80 | Este repositorio |
| Monitor | 8088 | [Monitor](https://github.com/Eduu64/Monitor) |
| QUIZES | 8080 | [QUIZES](https://github.com/Eduu64/QUIZES) |
| Drive-PDF | 8090 | [Drive-PDF](https://github.com/Eduu64/Drive-PDF) |
| Boletines | 3000 | [Boletines](https://github.com/Eduu64/Boletines) |
| LaTeX Studio | 8840 | [LaTeX Studio](https://github.com/Eduu64/Latex-Studio) |

[App-Calculo](https://github.com/Eduu64/App-Calculo) tiene su propio Nginx de archivos estáticos y usa el puerto 8091 por defecto.

## Qué protege Nginx

Nginx es el **proxy inverso de entrada**. Recibe HTTP y selecciona el backend configurado para cada puerto. Al entrar en las redes Docker internas puede alcanzar los servicios por nombre, sin publicar sus puertos directamente en el host. Esto centraliza el filtro de origen y los controles HTTP. Las redes separadas limitan la comunicación directa entre aplicaciones. Nginx participa en todas ellas, por lo que su contenedor forma parte del perímetro de confianza.

`install.sh` genera `allow <HOMELAB_LAN_CIDR>;` seguido de `deny all;`. El CIDR predeterminado es `192.168.1.0/24`. La decisión se toma con la IP del socket que recibe Nginx. El cliente no puede adelantar su acceso declarando una IP en `X-Forwarded-For`. Antes de reenviar, Nginx reemplaza esa cabecera y `X-Real-IP` con `$remote_addr`. El backend recibe la conexión del proxy y las reglas por IP del backend deben tener en cuenta ese salto.

### NAT, VLAN y acceso desde fuera

| Trayecto hasta Nginx | Resultado esperado |
| --- | --- |
| Conexión desde la LAN autorizada, con IP de origen preservada | El filtro admite la petición. |
| Otra VLAN o red de invitados, con IP de origen preservada fuera del CIDR | Si la petición llega a Nginx, devuelve 403. El router también puede bloquearla antes. |
| DNAT que solo cambia el destino, como una redirección de puerto que conserva el origen | Nginx todavía puede denegar la IP externa. Mantén los puertos web sin redirección en el router. |
| SNAT, NAT de retorno o un proxy intermedio que presenta una IP del CIDR autorizado | Nginx puede admitir la conexión. Aplica la política en el router antes del SNAT o en el proxy que recibe la conexión original. |

Que el puerto se publique en una IP privada limita dónde escucha Docker, pero una red con ruta a esa IP todavía puede intentar entrar. Mantén la red de invitados separada y valida el acceso desde cada red. La versión actual solo publica HTTP y la lista de IP concede acceso a dispositivos de la subred, sin identificar usuarios ni cifrar tráfico. Para acceso remoto, mantén los puertos web fuera de Internet y aplica la política en una VPN privada. Los paneles y editores con datos personales se benefician de autenticación y HTTPS cuando se accede desde redes o dispositivos menos confiables.

- [Configuración común de Nginx](nginx/sites/proxy.conf)
- [Reglas por IP de Nginx](https://nginx.org/en/docs/http/ngx_http_access_module.html)
- [Publicación de puertos y NAT en Docker](https://docs.docker.com/engine/network/port-publishing/)

## Salida a Internet con Tinyproxy

Monitor y Boletines tienen instancias separadas de Tinyproxy, sin puertos publicados. Cada app se conecta a su red interna y usa su proxy para las consultas que necesita. Cada proxy tiene una red de salida y su propia lista de dominios, que por defecto deniega el resto. `ConnectPort 443` limita el puerto de los túneles CONNECT. No convierte el proxy en un filtro de contenido HTTPS ni restringe por sí solo todos los métodos HTTP.

En HTTPS normal, Tinyproxy ve el cliente, el destino y el puerto, y reenvía el túnel TLS. El servicio de destino descifra y recibe los datos que la aplicación le envía. El proxy puede registrar datos de conexión localmente. La imagen común instala el paquete de Alpine y ejecuta el servicio con la configuración montada por cada aplicación. Sigue siendo necesario mantener la imagen actualizada y revisar el acceso a la red del proxy.

- [Política de salida de Monitor](https://github.com/Eduu64/Monitor/blob/main/tinyproxy.conf)
- [Política de salida de Boletines](https://github.com/Eduu64/Boletines/blob/main/tinyproxy.conf)
- [Configuración de Tinyproxy](https://github.com/tinyproxy/tinyproxy/blob/master/docs/man5/tinyproxy.conf.txt.in)

## Instalación y verificación

1. Ejecuta `sh networks.sh` desde Homelab. Si vas a desplegar Monitor o Boletines, ejecuta también `sh build-shared.sh`.
2. Arranca cada aplicación según su README. Conserva los nombres de proyecto Compose y los volúmenes de los despliegues existentes.
3. Ajusta `HOMELAB_LAN_IP` y `HOMELAB_LAN_CIDR` si la red difiere del ejemplo. Una reserva DHCP mantiene estable la dirección del servidor.
4. Ejecuta `sh install.sh` para validar Nginx y actualizar el frontal. Usa `sh doctor.sh` para verificar los servicios desplegados y `sh dns-info.sh` si necesitas comprobar cómo resolver el nombre del servidor.
5. Con el modo de datos móviles activado o desde la VLAN de invitados, comprueba los puertos según la ruta real de acceso. Desde fuera de la LAN, prueba la IP o el nombre que usaría un cliente externo. Si una petición no confiable devuelve la aplicación, revisa las rutas, las reglas de publicación y qué IP llega a Nginx. `doctor.sh` comprueba disponibilidad desde el host y no sustituye esta prueba.

Al actualizar un despliegue existente, conserva `.env`, `tls/` y `private-pki/` si existen. El Compose actual publica HTTP. Al aplicarlo sobre una instalación anterior con HTTPS, se retira la publicación del puerto 443. `update.sh` y `build-shared.sh` sirven para el mantenimiento de las aplicaciones y de la imagen común.
