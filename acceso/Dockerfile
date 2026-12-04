FROM rust:1-alpine AS build
RUN apk add --no-cache musl-dev
WORKDIR /app
COPY Cargo.toml Cargo.lock login.html ./
COPY src ./src
RUN cargo test --locked \
 && cargo build --release --locked \
 && strip target/release/homelab-acceso

FROM scratch
COPY --from=build /app/target/release/homelab-acceso /homelab-acceso
USER 65534:65534
EXPOSE 9090
ENTRYPOINT ["/homelab-acceso"]
