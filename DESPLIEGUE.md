Consulta [HTTPS en la LAN](HTTPS-LAN.md) para generar el certificado antes de arrancar Homelab. Tailscale sigue usando su entrada privada.

## Instalación en Linux
Fusiona Homelab con tu checkout de Homelab y el Compose de Drive-PDF con su proyecto. Conserva los archivos .env y datos reales fuera de Git. En una migración usa ./migrar-monitor.sh /ruta/al/Monitor --tailscale después de preparar las imágenes y el secreto TOTP. En instalaciones nuevas copia observabilidad/env.example.txt a observabilidad/.env y configura los valores del bot y canales Discord. El repositorio remoto de Monitor sigue disponible para volver atrás.
Para Drive-PDF comprueba con id node en la imagen que UID/GID son 1000 y concede a ese usuario lectura y escritura solo en library y annotations. Conserva una copia independiente y verifica lectura, subida y restauración. El servicio ya no cambia propietarios al arrancar.
Desde Homelab crea private-access con permisos 0700. Genera el secreto en el servidor con umask 077 y python3 -c 'import base64,secrets;print(base64.b32encode(secrets.token_bytes(20)).decode())' > private-access/totp. Da acceso de lectura al UID 65534 del contenedor (por ejemplo chown 65534:65534 y chmod 0400 al fichero). Importa la clave de forma privada en tu aplicación TOTP, SHA1, seis dígitos, periodo 30 segundos. Sincroniza el reloj del servidor y móvil. Es una cuenta personal con un único factor. El formulario crea una sesión de una hora. En la LAN, abre `https://IP_LAN/` y confía en la raíz pública de la CA local en cada cliente. La sesión LAN usa una cookie `Secure`. Desde fuera, usa la IP de Tailscale. El túnel cifra el acceso remoto y el navegador recibe una cookie de sesión distinta.
Construye la imagen de App-Calculo desde su proyecto y det?n su instancia independiente que usa 8091. En Homelab ejecuta ./install.sh --tailscale con la etiqueta y los permisos por puerto del paquete LAN anterior; para LAN solamente, sh install.sh. Revisa antes que no exista otro frontal ni el piloto VPN anterior exponiendo aplicaciones directamente. El primer acceso abre el login. El portal muestra el estado de Monitor.

## Servicio de acceso

Compose construye `acceso` como un binario Rust e incluye el formulario en la imagen. Se comunica con Nginx por la red interna `auth` y monta el mismo fichero TOTP con permiso de solo lectura. Las sesiones siguen viviendo en memoria y al recrear el contenedor se requiere iniciar sesión otra vez. El servicio atiende hasta 32 conexiones concurrentes. Cada conexión dispone de hasta cuatro segundos para enviar las cabeceras y, en el login, otros cuatro segundos para enviar el formulario.

La construcción ejecuta las pruebas del backend. Con Rust instalado, puedes repetirlas desde la raíz con `cargo test --locked --manifest-path acceso/Cargo.toml`.

## Permisos de Monitor

`pcmonitor` consulta un socket Unix privado del colector `docker-metrics`. El colector carece de red y solo devuelve el listado y estado de los contenedores, el número de reinicios y las métricas de CPU y memoria. El socket real de Docker está montado en el colector. El montaje `:ro` protege el fichero del socket frente a cambios desde el contenedor, pero las operaciones permitidas por la API dependen del daemon. Las funciones de apagado requieren permisos sobre el host.

## Acceso remoto

Configura en el .env local de Homelab TAILSCALE_IMAGE (imagen oficial fijada por digest), TS_AUTHKEY (clave de un uso con tag:homelab) y HOMELAB_LAN_IP (IP actual si usas Compose directamente). Concede a tu identidad únicamente tcp:80, tcp:8080, tcp:8090, tcp:3000, tcp:8840 y tcp:8091 de tag:homelab; revisa las reglas comodín. El puerto 80 de la tailnet sirve el portal y el estado remoto de Monitor. El apagado remoto requiere un código TOTP nuevo. El nodo usa Serve TCP y conserva su identidad en tailscale-state. Obtén su dirección con `docker compose -f compose.yml -f compose.tailscale.yml exec -T tailscale tailscale ip -4`. Conecta tu móvil a Tailscale y abre `http://IP_TAILSCALE/`. El acceso privado funciona mediante Serve TCP.
