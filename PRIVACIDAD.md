# Operación local

Monitor guarda las métricas localmente y conserva el recolector Docker existente. El envío a Discord queda desactivado por defecto. Si quieres recuperarlo, exporta HOMELAB_DISCORD=1 antes de ejecutar el instalador y conserva los valores del bot en observabilidad/.env. Para pasar una instalación existente a modo local, recrea el stack y detén el servicio salida-monitor si sigue en ejecución. Boletines conserva su propia salida a Internet y Tailscale sigue necesitando su servicio de coordinación.

Para habilitar el apagado ejecuta ./instalar-apagado.sh antes de arrancar Homelab. Configura MONITOR_SETTINGS_TOKEN con una clave larga en observabilidad/.env. La entrada remota requiere la sesión, la clave de Monitor y un código TOTP reciente distinto del empleado para iniciar sesión. Espera al siguiente código si el actual ya se usó. El socket pertenece a root y el helper solo admite una orden fija. Consulta el registro con journalctl -t homelab-poweroff.py. Conserva el acceso al puerto 80 de la tailnet limitado a tu cuenta.

El WAF con CRS queda pendiente de una prueba de integración y consumo. Este cambio no despliega un WAF externo.
