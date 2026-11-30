# Copias de seguridad

Ejecuta `bash backup.sh /ruta/externa/copias` con los cinco servicios activos. Se detiene y reinicia cada servicio individualmente para obtener una copia consistente. Guarda los archivos fuera de las carpetas de datos, preferiblemente en otro disco. Verifica con `sha256sum -c SHA256SUMS`. La restauración es manual: detén el servicio, conserva una copia de sus datos actuales y extrae el archivo en su volumen correspondiente. No se incluyen secretos ni configuración del host. Prueba la restauración en un entorno separado antes de confiar en las copias.
