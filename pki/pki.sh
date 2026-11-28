#!/bin/sh
set -eu
umask 077
cd /ca
case "${1:-}" in
init)
 [ ! -e root.key ] && [ ! -e root.crt ] && [ ! -e issuing.key ] || { echo 'CA ya existe o incompleta; no se sobrescribe'; exit 1; }
 openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -aes-256-cbc -out root.key
 openssl req -new -x509 -sha256 -key root.key -days 3650 -subj '/CN=Homelab Root CA' -addext 'basicConstraints=critical,CA:TRUE,pathlen:1' -addext 'keyUsage=critical,keyCertSign,cRLSign' -addext 'subjectKeyIdentifier=hash' -out root.crt
 openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -aes-256-cbc -out issuing.key
 openssl req -new -key issuing.key -subj '/CN=Homelab Issuing CA' -out issuing.csr
 printf '%s\n' 'basicConstraints=critical,CA:TRUE,pathlen:0' 'keyUsage=critical,keyCertSign,cRLSign' 'subjectKeyIdentifier=hash' 'authorityKeyIdentifier=keyid,issuer' > issuing.ext
 openssl x509 -req -in issuing.csr -CA root.crt -CAkey root.key -CAcreateserial -days 1825 -sha256 -extfile issuing.ext -out issuing.crt
 ;;
issue|renew)
 openssl verify -CAfile root.crt issuing.crt
 openssl x509 -in issuing.crt -checkend 31536000 -noout
 mkdir -p /out
 for name in home monitor quizes drive boletines; do
  domain="$name.home.arpa"
  if [ "${1}" = renew ] && [ -f "/out/$name.pem" ] && openssl x509 -in "/out/$name.pem" -checkend 2592000 -noout; then continue; fi
  tmp=$(mktemp -d /out/.cert.XXXXXX)
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$tmp/key"
  openssl req -new -key "$tmp/key" -subj "/CN=$domain" -out "$tmp/csr"
  printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature' 'extendedKeyUsage=serverAuth' "subjectAltName=DNS:$domain" 'subjectKeyIdentifier=hash' 'authorityKeyIdentifier=keyid,issuer' > "$tmp/ext"
  openssl x509 -req -in "$tmp/csr" -CA issuing.crt -CAkey issuing.key -CAcreateserial -days 365 -sha256 -extfile "$tmp/ext" -out "$tmp/crt"
  openssl verify -CAfile root.crt -untrusted issuing.crt -purpose sslserver -verify_hostname "$domain" "$tmp/crt"
  cat "$tmp/crt" issuing.crt > "$tmp/fullchain"
  mv "$tmp/key" "/out/$name.key"
  mv "$tmp/fullchain" "/out/$name.pem"
  rm -rf "$tmp"
 done
 cp root.crt /out/root-ca.crt
 chmod 644 /out/root-ca.crt /out/*.pem
 ;;
*) echo 'Uso: init | issue | renew'; exit 2;;
esac
