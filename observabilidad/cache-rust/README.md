# Caché de métricas en Rust

Variante experimental para un entorno de prueba. Combina compose.yml con compose.metrics-rust.yml. Construye metrics-cache con Docker y ejecuta sus pruebas de Cargo durante el build. El proceso Rust no tiene red ni docker.sock. Usa exclusivamente el socket filtrado de docker-metrics. El broker Python sigue montando docker.sock y por tanto conserva su autoridad. El modo normal de despliegue no incluye este archivo.

Comprueba la matriz de Compose con docker compose -f compose.yml -f compose.metrics-rust.yml config. Valida el inventario, CPU, RAM, reinicios, alertas y recuperación tras reiniciar ambos componentes antes de considerar su uso. El límite de caché es independiente del número de contenedores visibles, dado que la respuesta del broker se conserva cuando no cabe en caché.
