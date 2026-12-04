FROM rust:1.85-alpine AS build
WORKDIR /src
COPY Cargo.toml ./
COPY src ./src
RUN cargo test --offline && cargo build --release --offline
FROM alpine:3.22
COPY --from=build /src/target/release/homelab-metrics-cache /usr/local/bin/
ENTRYPOINT ["/usr/local/bin/homelab-metrics-cache"]
