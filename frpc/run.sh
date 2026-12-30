#!/usr/bin/env bash
# Generates an frpc configuration from the add-on options, then runs frpc.
# With configMode=file the user-supplied TOML file is used verbatim instead.
#
# Options are read straight from /data/options.json, which the Supervisor
# writes before every start. Going through the Supervisor API instead would
# add a dependency that host-network add-ons cannot always satisfy.
set -euo pipefail

OPTIONS_FILE="${OPTIONS_FILE:-/data/options.json}"
GENERATED_CONFIG="${GENERATED_CONFIG:-/tmp/frpc.toml}"
GENERATED_CADDYFILE="${GENERATED_CADDYFILE:-/tmp/Caddyfile}"
CADDY_DATA="${CADDY_DATA:-/data/caddy}"

# Where Caddy takes the tunnel's connections with endToEnd, on this machine alone.
readonly TLS_PORT=47443

log()   { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fatal() { printf '[%s] FATAL: %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }

# Reads one option, falling back to the given default when it is absent or null.
opt() {
    local key="$1" fallback="${2:-}" value
    value="$(jq -r --arg k "$key" '.[$k] // empty' "$OPTIONS_FILE")"
    printf '%s' "${value:-$fallback}"
}

# Escapes a value for use inside a TOML basic string.
toml_escape() {
    printf '%s' "${1}" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# Caddy ends the encryption here and gets the certificate over the tunnel itself (TLS-ALPN-01), so neither
# port 80 nor a DNS token is needed. Every connection has to name its visitor (PROXY protocol). Without
# that, and with an address of a private network, Home Assistant would take the visitor for somebody at
# home: such a connection is refused.
write_caddyfile() {
    local domain="$1" upstream="$2"
    cat > "${GENERATED_CADDYFILE}" <<EOF
{
	admin off
	persist_config off
	auto_https disable_redirects
	default_bind 127.0.0.1
	https_port ${TLS_PORT}
	storage file_system ${CADDY_DATA}
	servers {
		protocols h1 h2
		listener_wrappers {
			proxy_protocol {
				fallback_policy require
			}
			tls
		}
	}
}

https://${domain} {
	tls {
		issuer acme {
			disable_http_challenge
		}
	}
	@unnamed remote_ip private_ranges
	respond @unnamed "The tunnel server does not name its visitors to this add-on. See End-to-end encryption in its documentation." 403
	reverse_proxy ${upstream}
}
EOF
}

# Whoever runs the server the domain points to could get a certificate for it as well. A CAA record that
# names the account of this add-on rules that out, once there is an account.
offer_caa_record() {
    local domain="$1" file account
    for file in "${CADDY_DATA}"/acme/acme-v02.api.letsencrypt.org-directory/users/*/*.json; do
        [[ -f "${file}" ]] || continue
        account="$(jq -r '.location // empty' "${file}")"
        [[ -n "${account}" ]] || continue
        log "Recommended DNS record, so that nobody else gets a certificate for this domain:"
        log "${domain} CAA 0 issue \"letsencrypt.org;accounturi=${account};validationmethods=tls-alpn-01\""
        return
    done
}

# Runs both programs and ends when either of them does, so that the Supervisor sees it.
run_with_caddy() {
    local caddy_pid frpc_pid stopped=0
    export XDG_DATA_HOME=/data
    caddy run --adapter caddyfile --config "${GENERATED_CADDYFILE}" &
    caddy_pid=$!
    frpc -c "${GENERATED_CONFIG}" &
    frpc_pid=$!
    trap 'stopped=1; kill "${caddy_pid}" "${frpc_pid}" 2>/dev/null || true' TERM INT
    wait -n "${caddy_pid}" "${frpc_pid}" || true
    kill "${caddy_pid}" "${frpc_pid}" 2>/dev/null || true
    wait || true
    [[ "${stopped}" == 1 ]] && exit 0
    fatal "frpc or Caddy ended - the lines above say why."
}

run_with_user_config() {
    local config_file
    config_file="$(opt configFile /share/frpc.toml)"

    if [[ ! -f "${config_file}" ]]; then
        log "ERROR: configMode is 'file' but ${config_file} does not exist."
        fatal "Create the file first, for example via the Samba or File editor add-on."
    fi

    log "Using user-supplied configuration: ${config_file}"
    exec frpc -c "${config_file}"
}

write_generated_config() {
    local server_addr server_port auth_token protocol tls log_level
    local proxy_name proxy_type custom_domain remote_port
    local local_ip local_port use_encryption use_compression end_to_end

    server_addr="$(opt serverAddr)"
    server_port="$(opt serverPort 7000)"
    auth_token="$(opt authToken)"
    protocol="$(opt protocol tcp)"
    tls="$(opt tls true)"
    log_level="$(opt logLevel info)"
    proxy_name="$(opt proxyName homeassistant)"
    proxy_type="$(opt proxyType http)"
    custom_domain="$(opt customDomain)"
    remote_port="$(opt remotePort 8123)"
    local_ip="$(opt localIP 127.0.0.1)"
    local_port="$(opt localPort 8123)"
    use_encryption="$(opt useEncryption true)"
    use_compression="$(opt useCompression true)"
    end_to_end="$(opt endToEnd false)"

    if [[ -z "${server_addr}" ]]; then
        fatal "serverAddr is empty - set the frps server address in the add-on configuration."
    fi

    if [[ "${proxy_type}" != "tcp" && -z "${custom_domain}" ]]; then
        log "ERROR: proxyType '${proxy_type}' needs customDomain to be set."
        fatal "Use proxyType 'tcp' with a remotePort if your frps has no vhost ports."
    fi

    if [[ "${end_to_end}" == true ]]; then
        if [[ "${proxy_type}" == "http" ]]; then
            fatal "End-to-end encryption does not work with an http proxy. Set Proxy type to https or tcp, as your server needs."
        fi
        if [[ ! "${custom_domain}" =~ ^([A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?\.)+[A-Za-z]{2,}$ ]]; then
            fatal "End-to-end encryption needs a Public domain, like ha.example.com: the certificate is made out to it."
        fi
        write_caddyfile "${custom_domain}" "${local_ip}:${local_port}"
        log "end-to-end encryption: ${custom_domain} ends here, then ${local_ip}:${local_port}"
        offer_caa_record "${custom_domain}"
        local_ip="127.0.0.1"
        local_port="${TLS_PORT}"
        # What passes is encrypted already.
        use_encryption=false
        use_compression=false
    fi

    if [[ -z "${auth_token}" ]]; then
        log "WARNING: authToken is empty - connecting without authentication."
        log "WARNING: This only works if your frps server has no token configured."
    fi

    touch "${GENERATED_CONFIG}"
    chmod 600 "${GENERATED_CONFIG}"

    {
        echo "serverAddr = \"$(toml_escape "${server_addr}")\""
        echo "serverPort = ${server_port}"
        if [[ -n "${auth_token}" ]]; then
            echo "auth.method = \"token\""
            echo "auth.token = \"$(toml_escape "${auth_token}")\""
        fi
        echo "transport.protocol = \"${protocol}\""
        echo "transport.tls.enable = ${tls}"
        echo
        echo "log.to = \"console\""
        echo "log.level = \"${log_level}\""
        echo
        echo "[[proxies]]"
        echo "name = \"$(toml_escape "${proxy_name}")\""
        echo "type = \"${proxy_type}\""
        echo "localIP = \"$(toml_escape "${local_ip}")\""
        echo "localPort = ${local_port}"
        echo "transport.useEncryption = ${use_encryption}"
        echo "transport.useCompression = ${use_compression}"
        if [[ "${proxy_type}" == "tcp" ]]; then
            echo "remotePort = ${remote_port}"
        else
            echo "customDomains = [\"$(toml_escape "${custom_domain}")\"]"
            if [[ "${end_to_end}" == true ]]; then
                echo "transport.proxyProtocolVersion = \"v2\""
            fi
        fi
    } > "${GENERATED_CONFIG}"

    log "frps: ${server_addr}:${server_port} over ${protocol} (tls=${tls})"
    if [[ "${proxy_type}" == "tcp" ]]; then
        log "proxy: ${proxy_name} (tcp) ${local_ip}:${local_port} -> remote port ${remote_port}"
    else
        log "proxy: ${proxy_name} (${proxy_type}) ${local_ip}:${local_port} for ${custom_domain}"
    fi
}

[[ -f "${OPTIONS_FILE}" ]] || fatal "${OPTIONS_FILE} is missing - the Supervisor did not pass any options."

if [[ "$(opt configMode options)" == "file" ]]; then
    run_with_user_config
fi

write_generated_config
if [[ "$(opt endToEnd false)" == true ]]; then
    run_with_caddy
fi
exec frpc -c "${GENERATED_CONFIG}"
