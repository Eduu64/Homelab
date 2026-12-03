Consulta [HTTPS en la LAN](HTTPS-LAN.md) para generar el certificado antes de arrancar Homelab. Tailscale sigue usando su entrada privada.

# Homelab

Una web para aplicaciones, recursos, Docker, historial, SSH, Discord y ajustes. El frontal y la observabilidad pertenecen al mismo proyecto Compose. El backend de métricas sirve la API interna.

Consulta [el despliegue y la configuración del acceso](DESPLIEGUE.md). Ejecuta `./install.sh` para LAN o `./install.sh --tailscale` para activar la entrada privada. Para trasladar un despliegue independiente existente usa primero `./migrar-monitor.sh /ruta/al/Monitor --tailscale`. El script identifica el volumen de historial del contenedor pcmonitor, copia el entorno si hace falta y detiene el proyecto antiguo antes del arranque unificado. Haz una copia de seguridad antes de la migración. Tras comprobar el historial y las alertas puedes retirar el checkout anterior.
