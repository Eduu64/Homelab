# Homelab en la red local

Abre **http://192.168.1.94/** desde un dispositivo conectado a la LAN de confianza. HTTP funciona con la IP, sin configurar DNS ni instalar una CA. El panel utiliza el mismo nombre o IP con el que lo abriste para enlazar a los demás servicios. Si usas un nombre de equipo, el dispositivo debe poder resolverlo.

| Servicio | Dirección HTTP |
| --- | --- |
| Panel | http://192.168.1.94/ |
| Monitor | http://192.168.1.94:8088/ |
| QUIZES | http://192.168.1.94:8080/ |
| Drive-PDF | http://192.168.1.94:8090/ |
| Boletines | http://192.168.1.94:3000/ |
| LaTeX Studio | http://192.168.1.94:8840/ |

HTTP transmite los datos sin cifrar. Usa estos puertos solo en la LAN de confianza y evita redirigirlos en el router. Docker publica el proxy en la IP LAN y Nginx admite peticiones desde `192.168.1.0/24`. Si cambia la IP del servidor, ajusta `HOMELAB_LAN_IP` y `HOMELAB_LAN_CIDR` antes de ejecutar la instalación y las comprobaciones. Una reserva DHCP permite mantener la misma dirección.

## Actualizar el proxy

Copia el contenido de `Homelab/` sobre la carpeta Homelab existente, conservando `.git`, `.env`, `tls/` y `private-pki/`. Ejecuta los comandos con el mismo nombre de proyecto Compose que ya usa el proxy. La instalación valida la configuración y actualiza solo el servicio `proxy`. Usa las redes existentes de las cinco aplicaciones y no requiere reconstruir sus contenedores ni Tinyproxy.

```sh
cd ~/Homelab
sh install.sh
sh doctor.sh
sh dns-info.sh
```

Esta versión publica solo HTTP. Si venías de la versión con HTTPS, el instalador recrea el proxy con el Compose base y retira el puerto 443. Conserva los archivos de certificados como copia.

Desde otro dispositivo de la LAN, abre las seis direcciones HTTP de la tabla.

Los scripts `update.sh` y `build-shared.sh` siguen disponibles para el mantenimiento independiente de las aplicaciones y de la imagen de Tinyproxy.

Para instalar LaTeX Studio, ejecuta primero `sh networks.sh`, después `docker compose up -d --build` en Latex-Studio y finalmente `sh install.sh` en Homelab. Conserva los volúmenes existentes.
