FROM alpine:3.22
RUN apk add --no-cache openssl
COPY pki.sh /usr/local/bin/pki
ENTRYPOINT ["/bin/sh", "/usr/local/bin/pki"]
