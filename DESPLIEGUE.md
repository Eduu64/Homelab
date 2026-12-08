# Despliegue de Homelab

## Instalación inicial

En el host Linux instala Docker Engine con Compose, Git, Python 3, OpenSSL y mkcert. Usa un usuario autorizado para ejecutar Docker. Clona Homelab y App-Calculo como directorios hermanos. Construye la imagen local desde App-Calculo con `docker compose build calculo`. No arranques ese proyecto por separado si Homelab va a servir el puerto 8091.

Dentro de Homelab:

1. Copia `observabilidad/env.example.txt` a `observabilidad/.env`. Guarda allí el token y canales de Discord. Configura `MONITOR_SETTINGS_TOKEN` si quieres habilitar la administración y el apagado.
2. Crea el login TOTP. Genera el secreto una sola vez, con `umask 077`, usando Python para imprimir `base64.b32encode(secrets.token_bytes(20)).decode()`. Guarda el resultado en `private-access/totp`, con propietario UID/GID 65534 y permiso 0400. Mantén `private-access` privado. Importa el secreto en tu autenticador como TOTP SHA-1, seis dígitos, 30 segundos. Evita sobrescribirlo al actualizar.
3. Ejecuta `./certificado-lan.sh` y sigue [HTTPS en la LAN](HTTPS-LAN.md). Instala en los clientes únicamente la raíz pública que indica mkcert.
4. Si necesitas el apagado, ejecuta `./instalar-apagado.sh` en el host antes de arrancar.
5. Ejecuta `./install.sh`. Si tu subred difiere de 192.168.1.0/24, exporta HOMELAB_LAN_CIDR con el rango real. Abre la dirección HTTPS impresa y prueba el login y el estado de Monitor.

Cada repositorio de aplicación tiene su propia guía. Las redes internas y la imagen de Tinyproxy se crean al instalar Homelab. Arranca las aplicaciones externas después de ese paso.

## Tailscale

En Access controls crea tag:homelab y concede a tu cuenta los puertos remotos que uses: 80 para portada y Monitor, 8080 para QUIZES, 8090 para Drive-PDF, 3000 para Boletines, 8840 para LaTeX y 8091 para App-Cálculo. Revisa las reglas comodín, ya que las concesiones se suman. El despliegue actual usa reenvío TCP dentro de Tailscale. Una política limitada a 443 requiere una migración distinta.

Configura TAILSCALE_IMAGE (imagen oficial fijada por digest) y una clave etiquetada de un uso en TS_AUTHKEY dentro de .env con permisos 0600. Ejecuta `./install.sh --tailscale`. Consulta la IP con `docker compose -f compose.yml -f compose.tailscale.yml exec -T tailscale tailscale ip -4`. Conecta tu móvil a Tailscale y abre `http://IP_TAILSCALE/`. Guarda el volumen tailscale-state y retira la clave de un uso del .env después del registro.

## Actualización y verificación

Ejecuta `git pull --ff-only origin main` y repite el instalador con el mismo modo LAN o Tailscale. Comprueba login LAN y VPN, un informe de Discord y el acceso a cada app. Para migrar un Monitor independiente, conserva una copia del historial y usa `./migrar-monitor.sh /ruta/al/Monitor --tailscale` (omite la opción si solo usas LAN).

El WAF empieza en detección. Valida PDF, LaTeX y los avisos antes de activar el bloqueo. Consulta [WAF](WAF.md) y [privacidad](PRIVACIDAD.md). El recolector predeterminado sigue siendo Python y conserva el socket Docker.


## Caché Rust opcional

Para probar en un entorno de ensayo ejecuta `HOMELAB_RUST_METRICS=1 ./install.sh --tailscale` (omite --tailscale en modo LAN). El instalador conserva el recolector Docker existente. El proceso de caché carece de red y de acceso directo al socket Docker. Comprueba inventario, CPU, RAM, historial y un aviso de Discord.

Para volver al backend predeterminado ejecuta de nuevo el instalador sin HOMELAB_RUST_METRICS y con el modo de LAN o Tailscale habitual. Para detener solo el servicio de caché tras volver, usa `docker compose -f compose.yml -f compose.metrics-rust.yml stop metrics-cache`. Conserva los volúmenes del historial. No uses down -v. Consulta [el detalle del módulo](observabilidad/cache-rust/README.md).


## Métricas sin docker.sock en los contenedores

En Linux con systemd, ejecuta `./instalar-metricas-host.sh` y luego `HOMELAB_HOST_METRICS=1 ./install.sh --tailscale` (omite --tailscale en modo LAN). El servicio local del host publica el mismo protocolo filtrado que Monitor ya usa. El instalador retira el acceso directo al socket Docker de los contenedores activos de métricas al detener el recolector anterior. El servicio del host conserva acceso a Docker. Elige un único modo de métricas: host, Rust o predeterminado.

Verifica `systemctl status homelab-docker-metrics`, inventario, CPU, RAM, historial y un aviso de Discord. Al actualizar el código del recolector, repite el script de instalación del servicio. Para volver al modo predeterminado, repite el instalador sin HOMELAB_HOST_METRICS y, tras comprobar métricas, puedes detener la unidad del host con `sudo systemctl disable --now homelab-docker-metrics.service`.

## Servicio de acceso

Compose construye `acceso` como un binario Rust e incluye el formulario en la imagen. Se comunica con Nginx por la red interna `auth` y monta el mismo fichero TOTP con permiso de solo lectura. Las sesiones siguen viviendo en memoria y al recrear el contenedor se requiere iniciar sesión otra vez.

- La sesión dura 8 horas por defecto. Cámbialo con `ACCESO_SESION_HORAS` (de 1 a 168) en el `.env` de la raíz y repite el instalador. El botón **Cerrar sesión** del portal la revoca en todas las apps.
- Se acepta el código actual y el inmediatamente anterior, para que no falle si cambia mientras lo escribes. Cada código vale una sola vez.
- Tras 10 códigos erróneos en 15 minutos se bloquean los intentos hasta que pase la ventana. El formulario se envía solo al completar los seis dígitos y admite pegar el código con espacio. El servicio atiende hasta 32 conexiones concurrentes. Cada conexión dispone de hasta cuatro segundos para enviar las cabeceras y, en el login, otros cuatro segundos para enviar el formulario.

La construcción ejecuta las pruebas del backend. Con Rust instalado, puedes repetirlas desde la raíz con `cargo test --locked --manifest-path acceso/Cargo.toml`.

## Seguridad: CrowdSec, Trivy y cuarentena de Drive-PDF

Todo cabe en un presupuesto de **800 MB** de RAM. La suma de límites duros es de 488 MB en modo LAN y de 616 MB con Tailscale. Trivy añade 160 MB solo mientras analiza. El uso real es bastante menor: CrowdSec ronda los 45 MB.

### CrowdSec (permanente)

- Corre en un contenedor sin capacidades de Linux, con tope de 128 MB y **sin salida a internet**. Los escenarios (Nginx, ModSecurity, sondeos HTTP, CVE y fuerza bruta del TOTP) se descargan al construir la imagen con `./install.sh`. No usa la API central, así que tus IPs no salen del equipo. Para actualizar los escenarios basta con repetir el instalador.
- Nginx le envía el registro de accesos y los avisos de ModSecurity por syslog (UDP) dentro de la red interna `seguridad`. No se escribe nada en la eMMC.
- El bloqueo lo aplica el servicio `acceso`, que consulta las decisiones cada 10 s. Una IP bloqueada recibe 403 en el portal y en todas las apps. Si CrowdSec se cae, se mantiene la última lista.
- Nunca se bloquea el relé de Tailscale (10.213.119.0/29), porque por él entra todo el tráfico de la VPN. Sí se bloquean las IPs de la LAN: se ha quitado la lista blanca de IPs privadas que CrowdSec trae por defecto.
- Las IPs bloqueadas se ven en la pestaña **Seguridad** del portal.
- Para desbloquear una IP: `docker compose exec crowdsec cscli decisions delete --ip 192.168.1.X`.
- Para ver las alertas: `docker compose exec crowdsec cscli alerts list`.

### Trivy (semanal)

Ejecuta `./instalar-trivy.sh` una vez. Crea un temporizador de systemd que lanza Trivy los domingos a las 18:00. Si el equipo estaba apagado a esa hora, lo lanza en el siguiente arranque, con un margen de hasta 30 minutos.

- El análisis está aislado: Trivy **no recibe el socket de Docker**. Cada imagen se exporta con `docker save` y se analiza en un contenedor sin red, sin capacidades, con la raíz de solo lectura y con un tope de 160 MB (variable `TRIVY_MEMORY`). Solo el paso que descarga la base de vulnerabilidades tiene red.
- La imagen de Trivy está fijada por digest (0.77.0, posterior a las versiones comprometidas en marzo de 2026). Se cambia con `TRIVY_IMAGE`.
- La base de vulnerabilidades ocupa unos 3,3 GB en el volumen `homelab-trivy-cache`.
- El resumen se guarda en `seguridad/trivy.json`. Monitor lo muestra en el portal y avisa por Discord si un análisis nuevo encuentra vulnerabilidades críticas con parche disponible.
- Para lanzarlo a mano: `sudo systemctl start homelab-trivy.service`.

### Cuarentena de Drive-PDF

Si existe `../Drive-PDF/estado` (o la ruta de `HOMELAB_DRIVE_ESTADO`), el instalador monta en Monitor, en solo lectura, el fichero `cuarentena.json` que escribe Drive-PDF. El portal muestra los PDF apartados y Monitor avisa por Discord de cada archivo nuevo. La carpeta de cuarentena nunca se monta ni se incluye en las copias de seguridad.
