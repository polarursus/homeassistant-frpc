#!/usr/bin/env bash
# Runs frpc/run.sh with stand-ins for frpc and caddy and looks at what they are given.
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
printf '#!/usr/bin/env bash\ncp "${@: -1}" "$OUT/frpc.toml"; echo "$$" > "$OUT/frpc.pid"; exec sleep "${FRPC_LIVES:-0}"\n' > "$work/bin/frpc"
printf '#!/usr/bin/env bash\nwhile [ "$1" != --config ]; do shift; done; cp "$2" "$OUT/Caddyfile"; echo "$$" > "$OUT/caddy.pid"; exec sleep "${CADDY_LIVES:-30}"\n' > "$work/bin/caddy"
chmod +x "$work/bin/"*
failed=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
defaults="$(python3 -c 'import json,sys,yaml; print(json.dumps(yaml.safe_load(open(sys.argv[1]))["options"]))' "$here/frpc/config.yaml")"
# start <changed options as JSON>: leaves $code, $out (the log) and the files in $OUT
start() {
    export OUT="$work/out"; rm -rf "$OUT"; mkdir "$OUT"
    jq -n --argjson d "$defaults" --argjson o "$1" '$d + $o' > "$OUT/options.json"
    out="$(PATH="$work/bin:$PATH" OPTIONS_FILE="$OUT/options.json" GENERATED_CONFIG="$OUT/gen.toml" GENERATED_CADDYFILE="$OUT/gen.Caddyfile" CADDY_DATA="$work/data" \
        timeout 10 bash "$here/frpc/run.sh" 2>&1)"; code=$?
}
has() { grep -qF -- "$2" "$OUT/$1"; }

start '{"serverAddr":"203.0.113.5","authToken":"t","customDomain":"ha.example.test"}'
ok "without end-to-end encryption frpc runs alone" '[ $code = 0 ] && [ -f "$OUT/frpc.toml" ] && [ ! -e "$OUT/Caddyfile" ]'
ok "and leads to Home Assistant as before" 'has frpc.toml "localPort = 8123" && has frpc.toml "type = \"http\"" && ! has frpc.toml proxyProtocol'

e2e='{"serverAddr":"203.0.113.5","authToken":"t","customDomain":"ha.example.test","endToEnd":true'
FRPC_LIVES=1 start "$e2e,\"proxyType\":\"tcp\",\"remotePort\":8444,\"localPort\":80}"
ok "with it frpc leads to caddy, not to Home Assistant" 'has frpc.toml "localPort = 47443" && has frpc.toml "remotePort = 8444"'
ok "a tcp proxy leaves the visitor address to the server" '! has frpc.toml proxyProtocol'
ok "caddy listens on this machine alone and leads to Home Assistant" 'has Caddyfile "default_bind 127.0.0.1" && has Caddyfile "https_port 47443" && has Caddyfile "reverse_proxy 127.0.0.1:80"'
ok "caddy asks for the certificate over 443 alone and keeps it" 'has Caddyfile "https://ha.example.test" && has Caddyfile "disable_http_challenge" && has Caddyfile "storage file_system $work/data"'
ok "a connection without the visitor address is refused" 'has Caddyfile "fallback_policy require" && has Caddyfile "remote_ip private_ranges"'
ok "the add-on ends when frpc ends" '[ $code != 0 ] && [ $code != 124 ] && ! kill -0 "$(cat "$OUT/caddy.pid")" 2>/dev/null'
FRPC_LIVES=30 CADDY_LIVES=1 start "$e2e,\"proxyType\":\"tcp\"}"
ok "and when caddy ends" '[ $code != 0 ] && [ $code != 124 ] && ! kill -0 "$(cat "$OUT/frpc.pid")" 2>/dev/null'
ok "no DNS record is offered before there is an account" '[[ $out != *accounturi* ]]'
mkdir -p "$work/data/acme/acme-v02.api.letsencrypt.org-directory/users/default"
echo '{"status":"valid","location":"https://acme-v02.api.letsencrypt.org/acme/acct/1"}' > "$work/data/acme/acme-v02.api.letsencrypt.org-directory/users/default/default.json"
FRPC_LIVES=1 start "$e2e,\"proxyType\":\"https\"}"
ok "then it is, for this account alone" '[[ $out == *"ha.example.test CAA 0 issue \"letsencrypt.org;accounturi=https://acme-v02.api.letsencrypt.org/acme/acct/1;validationmethods=tls-alpn-01\""* ]]'
ok "an https proxy names the visitor address itself" 'has frpc.toml "transport.proxyProtocolVersion = \"v2\"" && has frpc.toml "customDomains = [\"ha.example.test\"]"'
start "$e2e,\"proxyType\":\"http\"}"
ok "an http proxy is refused with the remedy" '[ $code != 0 ] && [ ! -e "$OUT/frpc.toml" ] && [[ $out == *"Set Proxy type to"* ]]'
start '{"serverAddr":"203.0.113.5","authToken":"t","endToEnd":true,"proxyType":"tcp"}'
ok "so is a missing domain" '[ $code != 0 ] && [ ! -e "$OUT/frpc.toml" ] && [[ $out == *"Public domain"* ]]'
start '{"serverAddr":"203.0.113.5","authToken":"t","endToEnd":true,"proxyType":"tcp","customDomain":"a.test { respond x }"}'
ok "a domain cannot carry anything into the Caddyfile" '[ $code != 0 ] && [ ! -e "$OUT/Caddyfile" ]'
start "{\"serverAddr\":\"203.0.113.5\",\"authToken\":\"SECRET-token\",\"customDomain\":\"ha.example.test\"}"
ok "the token is not in the log" '[[ $out != *SECRET* ]]'
exit $failed
