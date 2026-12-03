# HTTPS en la LAN

1. Instala mkcert y OpenSSL en el servidor Linux. Ejecuta `./certificado-lan.sh` como el usuario que administra Homelab. Si el servidor tiene varias interfaces, pasa la IP LAN explícita al script y exporta HOMELAB_LAN_IP con la misma dirección antes de instalar.
2. Transfiere **solo rootCA.pem** desde el directorio que imprime el script e instálalo como autoridad raíz de confianza en los clientes. Conserva rootCA-key.pem fuera de Git y de los contenedores, con acceso limitado. Retira esa confianza cuando dejes de usar la CA.
3. Ejecuta `./install.sh` o `./install.sh --tailscale`. Abre `https://IP_LAN/`. Todos los enlaces de aplicaciones locales conservan HTTPS. El puerto HTTP 80 queda reservado a Tailscale, dentro del túnel. Fuera de casa abre `http://IP_TAILSCALE/`. Las sesiones LAN y VPN están separadas.
4. Si cambia la IP DHCP, vuelve a emitir con la misma CA y reejecuta el instalador. Si la raíz sigue siendo la misma, conserva la confianza instalada en los clientes.

Valida desde un cliente con `curl --cacert rootCA.pem -I https://IP_LAN/` y abre el login en el navegador. Comprueba los puertos 8080, 8090, 3000, 8840 y 8091 según las apps instaladas. Para reconectar Tailscale tras un cambio de IP, conserva el proyecto y su volumen de estado.

## Avisos de cambio de IP y caducidad

Ejecuta `sh ./comprobar-certificado-lan.sh` desde el checkout de Homelab. La comprobación compara la IP detectada con el certificado local y avisa cuando faltan menos de 30 días para que caduque. Si tienes varias interfaces, define `HOMELAB_LAN_INTERFACE` con el nombre de la interfaz LAN. El script consulta su dirección actual en cada ejecución.

Para comprobarlo cada hora, añade esta línea al `crontab -e` del usuario que puede leer el certificado. Sustituye la ruta por la de tu checkout.

```cron
15 * * * * /bin/sh "/ruta/al/Homelab/comprobar-certificado-lan.sh"
```

Los avisos se registran con la etiqueta `homelab-certificado` y se pueden consultar con `journalctl -t homelab-certificado`. Para recibirlos por correo, configura `MAILTO` en ese crontab si el servidor tiene habilitada la entrega de correo de cron. Mientras persista el problema, se repite el aviso en cada ejecución.

El script lee el certificado público. Ante un aviso, emite el certificado manualmente con la misma CA y vuelve a ejecutar el instalador en el modo que utilizabas.

[mkcert](https://github.com/FiloSottile/mkcert)
