FROM alpine:3.22
RUN apk upgrade --no-cache && apk add --no-cache tinyproxy
CMD ["tinyproxy", "-d", "-c", "/etc/tinyproxy/tinyproxy.conf"]
