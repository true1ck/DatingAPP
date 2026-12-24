#!/usr/bin/env bash
# What the front door passes on, and in what shape: the real Caddyfile, run as in
# tunnel mode, in front of an echo standing in for the stack. Needs Docker, curl
# and the proxy image (check.sh builds it).
#   deploy/test/door.sh <proxy image>
set -euo pipefail
umask 022

MILA_DEPLOY=$(cd "$(dirname "$0")/.." && pwd)
image=${1:?usage: door.sh <proxy image>}
name=mila-door-$$
work=$(mktemp -d)
# shellcheck disable=SC2329  # run by the trap
cleanup() {
  docker rm -f -v "$name" "$name-echo" >/dev/null 2>&1 || true
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
failed=0

cat >"$work/echo" <<'EOF'
{
	admin off
	auto_https off
}
:8000, :3000 {
	respond "{http.request.method} {http.request.uri} from={http.request.header.X-Forwarded-For} client={http.request.header.X-Mila-Client-IP} type={http.request.header.Content-Type}"
}
EOF

docker network create "$name" >/dev/null
docker run -d --name "$name-echo" --network "$name" --network-alias api-gw --network-alias web \
  -v "$work/echo:/etc/caddy/Caddyfile:ro" "$image" >/dev/null
# The capabilities compose.yml leaves the proxy, so that it is known to start.
docker run -d --name "$name" --network "$name" -p 127.0.0.1::8080 \
  --cap-drop ALL --cap-add NET_BIND_SERVICE --security-opt no-new-privileges \
  -v "$MILA_DEPLOY/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" \
  -e API_SITE=http://api.mila.test:8080 -e WEB_SITE=http://app.mila.test:8080 \
  -e TLS_DIRECTIVE= -e ACME_EMAIL_DIRECTIVE= -e MILA_HTTP_PORT=8080 -e MILA_HTTPS_PORT=8443 \
  -e API_ORIGIN=https://api.mila.test -e API_WS_ORIGIN=wss://api.mila.test \
  -e TRUSTED_PROXIES=0.0.0.0/0 "$image" >/dev/null
port=$(docker port "$name" 8080/tcp | head -n 1)
port=${port##*:}

# door <method> <path> [curl options]: what reached the echo, then the status.
door() {
  local method=$1 path=$2
  shift 2
  curl -sS --noproxy '*' --path-as-is -m 10 -X "$method" -H 'Host: api.mila.test' \
    -w ' %{http_code}' "$@" "http://127.0.0.1:$port$path"
}

# expect <what> <pattern> <method> <path> [curl options]
expect() {
  local what=$1 pattern=$2 got
  shift 2
  got=$(door "$@") || got="no answer"
  # shellcheck disable=SC2053  # a pattern on purpose
  if [[ $got != $pattern ]]; then
    printf 'FAIL  front door, %s: %s %s gave "%s"\n' "$what" "$1" "$2" "$got"
    failed=1
  fi
}

for _ in $(seq 50); do
  [ "$(door GET / 2>/dev/null || true)" != " 404" ] || break
  sleep 0.2
done

expect "the caller's address is the one the tunnel names" \
  '* from=203.0.113.9 client=203.0.113.9 * 200' GET /rest/v1/cities \
  -H 'Cf-Connecting-Ip: 203.0.113.9' -H 'X-Forwarded-For: 198.51.100.7' \
  -H 'x-forwarded-for: 198.51.100.8' -H 'X-Mila-Client-IP: 198.51.100.9'

for entry in \
  'POST /auth/v1/token' \
  'POST /auth/v1/token?grant_type=password' \
  'POST /AUTH/V1/TOKEN?grant_type=password' \
  'POST /auth/v1/token?grant_type=pkce' \
  'POST /auth/v1/token?grant_type=password&grant_type=refresh_token' \
  'POST /auth/v1/token?grant_type=refresh_token&grant_type=password' \
  'PUT /auth/v1/user' 'POST /auth/v1/user' 'PATCH /auth/v1/user' 'DELETE /auth/v1/user' \
  'POST /storage/v1/render/image/sign/photos/a.jpg' \
  'PUT /storage/v1/render/image/authenticated/photos/a.jpg' \
  'POST /functions/v1/storage-sign/photos' 'POST /functions/v1/auth-otp'; do
  read -r method path <<<"$entry"
  expect "refused" ' 404' "$method" "$path"
done

expect "a session is renewed, as JSON whatever the caller says" \
  'POST /auth/v1/token?grant_type=refresh_token *type=application/json 200' \
  POST '/auth/v1/token?grant_type=refresh_token' -H 'content-type: application/x-www-form-urlencoded' -d x=1
expect "a browser may ask first" 'OPTIONS /auth/v1/token?grant_type=refresh_token * 200' \
  OPTIONS '/auth/v1/token?grant_type=refresh_token'
expect "the account is read" 'GET /auth/v1/user * 200' GET /auth/v1/user
expect "codes are asked for through the function" \
  'POST /functions/v1/auth-otp?redirect_to=x * 200' POST '/auth/v1/otp?redirect_to=x'
expect "however the address is written" 'POST /functions/v1/auth-otp * 200' POST /AUTH/V1/%6Ftp
head -c 20000 /dev/zero | tr '\0' x >"$work/long"
expect "a code request is a short one" '* 413' POST /auth/v1/otp --data-binary "@$work/long"

photo=photos/11111111-1111-4111-8111-111111111111/checked/a.jpg
expect "one link is signed by the function" "POST /functions/v1/storage-sign/$photo * 200" \
  POST "/storage/v1/object/sign/$photo"
expect "several links are signed by the function" 'POST /functions/v1/storage-sign/photos * 200' \
  POST /storage/v1/object/sign/photos
for path in "/storage/v1/object/%73ign/$photo" "/storage/v1/object/SIGN/$photo" \
  "/Storage/v1/object/sign/$photo" "/storage/v1/object/./sign/$photo"; do
  expect "no other way to sign" 'POST /functions/v1/storage-sign* 200' POST "$path"
done
expect "a signed link is read from storage" "GET /storage/v1/object/sign/$photo?token=t * 200" \
  GET "/storage/v1/object/sign/$photo?token=t"
expect "a smaller copy is the original" "GET /storage/v1/object/sign/$photo?token=t * 200" \
  GET "/storage/v1/render/image/sign/$photo?token=t"
expect "a photo is uploaded to storage" 'POST /storage/v1/object/photos/a/b.jpg * 200' \
  POST /storage/v1/object/photos/a/b.jpg

# A code is checked by POST only.
for method in GET HEAD PUT DELETE PATCH; do
  for path in /rest/v1/rpc/check_code '/rest/v1/rpc/check_code?code=ABCD2345' \
    /rest/v1/rpc/check%5Fcode /REST/v1/rpc/Check_Code; do
    case $method in
      HEAD) got=$(curl -sS --noproxy '*' -m 10 -I -o /dev/null -w '%{http_code}' \
        -H 'Host: api.mila.test' "http://127.0.0.1:$port$path") || got="no answer" ;;
      *) got=$(door "$method" "$path" || echo "no answer") ;;
    esac
    case $got in
      *405) ;;
      *)
        printf 'FAIL  front door, a code is checked by POST alone: %s %s gave "%s"\n' \
          "$method" "$path" "$got"
        failed=1
        ;;
    esac
  done
done
expect "a browser may ask before it posts" 'OPTIONS /rest/v1/rpc/check_code * 200' \
  OPTIONS /rest/v1/rpc/check_code
for _ in $(seq 20); do
  door POST /rest/v1/rpc/check_code -H 'Cf-Connecting-Ip: 203.0.113.50' >/dev/null || true
done
expect "one address posts twenty codes a minute" '* 429' POST /rest/v1/rpc/check_code \
  -H 'Cf-Connecting-Ip: 203.0.113.50'

live='/realtime/v1/websocket?apikey=k&vsn=1.0.0'
for _ in $(seq 120); do
  door GET "$live" -H 'Cf-Connecting-Ip: 203.0.113.60' >/dev/null || true
done
expect "one address opens 120 live connections a minute" '* 429' GET "$live" \
  -H 'Cf-Connecting-Ip: 203.0.113.60'
expect "another address is not held up" 'GET /realtime/v1/websocket* 200' GET "$live" \
  -H 'Cf-Connecting-Ip: 203.0.113.61'

if [ "$failed" = 0 ]; then
  echo "ok    the front door passes on what it should, and nothing else"
else
  docker logs "$name" 2>&1 | tail -n 5
fi
exit "$failed"
