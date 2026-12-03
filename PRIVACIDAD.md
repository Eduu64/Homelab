# Operación local

Monitor guarda las métricas localmente y conserva el recolector Docker existente. El instalador habilita Discord de forma predeterminada. Conserva los valores del bot y canales en observabilidad/.env. Para pasar Monitor a modo local, ejecuta con HOMELAB_DISCORD=0 y detén salida-monitor si ya estaba levantado. Boletines conserva su propia salida a Internet y Tailscale sigue necesitando su servicio de coordinación.

Para habilitar el apagado ejecuta ./instalar-apagado.sh antes de arrancar Homelab. Configura MONITOR_SETTINGS_TOKEN con una clave larga en observabilidad/.env. La entrada remota requiere la sesión, la clave de Monitor y un código TOTP reciente distinto del empleado para iniciar sesión. Espera al siguiente código si el actual ya se usó. El socket pertenece a root y el helper solo admite una orden fija. Consulta el registro con journalctl -t homelab-poweroff.py. Conserva el acceso al puerto 80 de la tailnet limitado a tu cuenta.

El frontal usa ModSecurity y OWASP CRS localmente. Consulta [WAF](WAF.md) para el modo detección y bloqueo.
