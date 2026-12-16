#!/usr/bin/env bash
# A private test CA for one Debug app and one .local hostname, never installed system-wide.
set -euo pipefail
umask 077
directory="${1:?Usage: bash scripts/phone-cert.sh NEW_PRIVATE_DIRECTORY [PORT]}"
port="${2:-4443}"
name="$(scutil --get LocalHostName | tr '[:upper:]' '[:lower:]')"
[[ "$name" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || { echo 'Invalid Mac local hostname' >&2; exit 1; }
[[ "$port" =~ ^[1-9][0-9]{3,4}$ ]] && ((port >= 1024 && port <= 65535)) || exit 1
mkdir -m 700 "$directory"
cd "$directory"
trap 'rm -f ca.key server.csr ca.cnf leaf.cnf' EXIT
cat > ca.cnf <<'EOF'
[req]
distinguished_name = name
prompt = no
x509_extensions = root
[name]
CN = ResearchPhone private development root
[root]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
EOF
cat > leaf.cnf <<EOF
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:$name.local
authorityKeyIdentifier = keyid
EOF
openssl req -new -x509 -nodes -newkey rsa:2048 -sha256 -days 91 -config ca.cnf -keyout ca.key -out ca.pem
openssl req -new -nodes -newkey rsa:2048 -sha256 -subj "/CN=$name.local" -keyout server.key -out server.csr
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -set_serial "0x$(openssl rand -hex 16)" \
  -days 90 -sha256 -extfile leaf.cnf -out server.pem
openssl verify -CAfile ca.pem -purpose sslserver server.pem
# Base64URL avoids xcconfig's // comment syntax. This is only the public root.
anchor="$(openssl x509 -in ca.pem -outform DER | openssl base64 -A | tr '+/' '-_')"
printf 'API_BASE_URL = https:/$()/%s.local:%s\nPHONE_LAN_CA = %s\n' "$name" "$port" "$anchor" > Phone.xcconfig
echo 'Ready. Use Phone.xcconfig with the ResearchPhone Debug scheme only.'
