# Monitor de Debian

Panel local de CPU, RAM, discos, temperatura, contenedores y accesos SSH. Envía informes y alertas a canales de Discord configurados. Puede iniciar un apagado por temperatura.

## Despliegue

1. Crea un bot en el [portal de Discord](https://discord.com/developers/applications). Dale acceso a los canales de informes y alertas y permiso para enviar mensajes. Para mensajes con gráficas, habilita también adjuntos.
2. En `Monitor/.env`, configura `DISCORD_TOKEN`, `REPORT_CHANNEL_ID` y `ALERT_CHANNEL_ID`. Guarda el archivo fuera de Git y limita sus permisos.
3. En [Homelab](https://github.com/Eduu64/Homelab), ejecuta `sh networks.sh` y `sh build-shared.sh`.
4. Desde Monitor, ejecuta `docker compose up -d --build` y revisa `docker compose ps`. Actualiza el frontal de Homelab con `sh install.sh` y abre `http://IP_LAN_DEL_SERVIDOR:8088/`.

## Qué sale del servidor

Monitor envía a Discord los informes y alertas habilitados. Según el formato y la configuración, pueden incluir el nombre del equipo, sus IP privadas, métricas de recursos, estado de contenedores y gráficas. El panel local muestra hasta 20 accesos SSH aceptados con hora, usuario e IP. El aviso a Discord incluye el número de nuevos accesos del lote. Puedes deshabilitar esos avisos con `SSH_DISCORD=0`.

Tinyproxy actúa como proxy de salida sin puerto publicado en el host. La app está en `homelab_monitor`; el proxy añade una red con salida. La [lista de destinos](permitidos) admite `discord.com` y sus subdominios, además del nombre interno que usa la comprobación de salud. La [configuración](tinyproxy.conf) deniega otros destinos y limita CONNECT al puerto 443. Tinyproxy ve y registra datos de conexión. En HTTPS normal reenvía el túnel TLS sin descifrar el token ni el cuerpo, que recibe Discord. Esta política limita destinos, pero un cliente autorizado aún puede enviar datos al dominio permitido.

## Acceso al host y control del panel

El contenedor principal lee archivos y registros concretos del host y comparte el espacio de procesos para el apagado. El servicio `docker-metrics` tiene el socket real de Docker y corre sin red. Expone métricas filtradas al contenedor principal por un socket Unix propio. Aunque el socket de Docker esté montado con `:ro`, el proceso que puede conectarse a él tiene acceso a la API de Docker. Mantén ese componente aislado.

En el panel, **Resumen → Apagar equipo** exige confirmación y `MONITOR_SETTINGS_TOKEN`. La clave también protege Ajustes. Conserva el panel en una red de confianza porque muestra métricas y datos de acceso del host. Homelab aplica el filtro de origen antes de reenviar las peticiones.

## Configuración y diagnóstico

| Variable | Uso |
| --- | --- |
| `REPORT_INTERVAL_MIN` | Intervalo de informes periódicos. Por defecto, 60. Con 0 se desactivan los periódicos. |
| `DISCORD_USER_ID` | Mención opcional en alertas. |
| `DISCORD_CHART` y `MESSAGE_FORMAT` | Gráficas y formato de los mensajes. |
| `WARN_TEMP`, `SHUTDOWN_TEMP`, `SHUTDOWN_STRIKES` | Umbrales de alerta y apagado en °C y número de lecturas consecutivas para el apagado. |
| `DOCKER_IGNORE`, `DOCKER_STATS`, `TOP_PROCESSES` | Exclusiones de contenedores y detalle de los informes. |
| `SSH_AUTH_LOG` y `MONITOR_SSH_LOG_GID` | Ruta del registro SSH y grupo que lo puede leer. Si solo usas journald, el panel requiere un registro de texto accesible. |

Tras cambiar `.env`, ejecuta `docker compose up -d`. Revisa `docker compose logs --tail=80 pcmonitor proxy docker-metrics` si faltan métricas o avisos. Comprueba que el informe llega solo al canal previsto y que el panel se abre desde la LAN autorizada. El historial local vive en el volumen `monitor-history`.
