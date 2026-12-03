# HTTPS en la LAN

1. Instala mkcert y OpenSSL en el servidor Linux. Ejecuta `./certificado-lan.sh` como el usuario que administra Homelab. Si el servidor tiene varias interfaces, pasa la IP LAN explícita al script y exporta HOMELAB_LAN_IP con la misma dirección antes de instalar.
2. Transfiere **solo rootCA.pem** desde el directorio que imprime el script e instálalo como autoridad raíz de confianza en los clientes. Conserva rootCA-key.pem fuera de Git y de los contenedores, con acceso limitado. Retira esa confianza cuando dejes de usar la CA.
3. Ejecuta `./install.sh` o `./install.sh --tailscale`. Abre `https://IP_LAN/`. Todos los enlaces de aplicaciones locales conservan HTTPS. El puerto HTTP 80 queda reservado a Tailscale, dentro del túnel. Fuera de casa abre `http://IP_TAILSCALE/`. Las sesiones LAN y VPN están separadas.
4. Si cambia la IP DHCP, vuelve a emitir con la misma CA y reejecuta el instalador. Si la raíz sigue siendo la misma, conserva la confianza instalada en los clientes.

Valida desde un cliente con `curl --cacert rootCA.pem -I https://IP_LAN/` y abre el login en el navegador. Comprueba los puertos 8080, 8090, 3000, 8840 y 8091 según las apps instaladas. Para reconectar Tailscale tras un cambio de IP, conserva el proyecto y su volumen de estado.

[mkcert](https://github.com/FiloSottile/mkcert)
