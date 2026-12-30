# FRP Client

Tunnels Home Assistant out to an [frp](https://github.com/fatedier/frp) server
(`frps`) that you control, so you can reach it from anywhere without opening a
port at home. Useful when your ISP puts you behind CGNAT, when your address
changes constantly, or when you would rather not expose your router at all.

You need an frps server before this add-on is of any use. See
[docs/frps-server.md](https://github.com/polarursus/homeassistant-frpc/blob/main/docs/frps-server.md)
for a walkthrough, including a menu-driven installer.

## Setup

1. Install the add-on and open its **Configuration** tab.
2. Fill in **frps server address**, **frps server port** and **Authentication
   token** to match your server.
3. Pick a **Proxy type**:
   - `http` or `https` if your server has vhost ports and you have a domain
     pointing at it. Fill in **Public domain**.
   - `tcp` if your server has no vhost ports. Fill in **Remote port** and reach
     Home Assistant at `your-server:that-port`.
4. Set **Transport protocol** to whatever your server listens on. `tcp` is the
   usual answer; use `kcp` or `quic` if your server only has the UDP ports open.
5. Save, then start the add-on and check the log.

Leave **Home Assistant address** at `127.0.0.1` and **Home Assistant port** at
`8123` unless you moved Home Assistant somewhere else. The add-on runs on the
host network, so loopback reaches Home Assistant directly.

## Tell Home Assistant about the proxy

Requests now arrive through frp, so Home Assistant sees them coming from
`127.0.0.1` rather than from the real visitor. Without the block below you get
`400 Bad Request` on login, and every login shows up as coming from localhost:

```yaml
http:
  use_x_forwarded_for: true
  trusted_proxies:
    - 127.0.0.1
```

Since Home Assistant 2026.8 these settings are in the user interface instead:
Settings, System, Network, **HTTP server**. Turn on **Trust X-Forwarded-For**
and add `127.0.0.1` to **Trusted proxies**.

Restart Home Assistant afterwards. Never widen `trusted_proxies` to
`0.0.0.0/0` - that lets anyone forge their own client address.

## End-to-end encryption

With proxy type `http` the server holds the certificate, decrypts every request
and could read it. Turn on **End-to-end encryption** and the encryption ends in
this add-on instead: the server passes the connections on unopened.

1. Set **Public domain**. Its DNS record has to point at the server already.
2. Set **Proxy type**:
   - `https` if frps itself takes the visitors on port 443.
   - `tcp` if something in front of frps routes the names and passes the
     visitor's address on (PROXY protocol). Fill in **Remote port**.
3. Leave **Home Assistant address** and **Home Assistant port** as they are, and
   leave the SSL settings of Home Assistant itself empty.
4. Start the add-on. The log says `certificate obtained successfully` within a
   minute. It is renewed without you.

The certificate comes from Let's Encrypt, and its check arrives through the
tunnel on port 443. No other port and no DNS token is needed.

Home Assistant still learns each visitor's real address, so IP bans work. A
connection whose visitor is not named is refused: Home Assistant would take it
for somebody on your own network. If you get a 403 that says so, use the other
proxy type.

Whoever runs the server could get a certificate for your domain as well. To rule
that out, restart the add-on once it has its certificate: the log then shows a
CAA record made out to this add-on alone. Add it to your DNS. After reinstalling
the add-on without its backup, remove the record first.

## Bring your own config

The options above cover one tunnel to Home Assistant. For anything more - two
proxies, `stcp`, plugins, per-proxy bandwidth limits - set **Configuration
mode** to `file` and point **Custom config file** at your own TOML:

```toml
serverAddr = "frp.example.com"
serverPort = 7000
auth.token = "..."

[[proxies]]
name = "homeassistant"
type = "http"
localIP = "127.0.0.1"
localPort = 8123
customDomains = ["ha.example.com"]

[[proxies]]
name = "esphome-ota"
type = "tcp"
localIP = "127.0.0.1"
localPort = 6052
remotePort = 6052
```

The file is passed to frpc untouched, so the full
[frp reference](https://github.com/fatedier/frp#documentation) applies. Both
`/share` and the add-on's own config directory are writable; write the file
with the Samba, File editor or Terminal add-on. The add-on restarts frpc when
you restart it, so restart the add-on after editing.

## Options

| Option | Default | Notes |
| --- | --- | --- |
| `configMode` | `options` | `file` switches to your own TOML |
| `configFile` | `/share/frpc.toml` | only read when `configMode` is `file` |
| `serverAddr` | - | frps hostname or IP |
| `serverPort` | `7000` | `bindPort`, `kcpBindPort` or `quicBindPort` |
| `authToken` | - | must match `auth.token` on the server |
| `protocol` | `tcp` | `tcp`, `kcp`, `quic`, `websocket`, `wss` |
| `tls` | `true` | TLS on the control connection |
| `proxyName` | `homeassistant` | unique per frps server |
| `proxyType` | `http` | `http`, `https` or `tcp` |
| `customDomain` | - | for `http` and `https` |
| `remotePort` | `8123` | for `tcp` |
| `localIP` | `127.0.0.1` | where Home Assistant listens |
| `localPort` | `8123` | Home Assistant port |
| `endToEnd` | `false` | HTTPS ends in the add-on; for `https` and `tcp`, needs `customDomain` |
| `useEncryption` | `true` | encrypt tunnel payload; not used with `endToEnd` |
| `useCompression` | `true` | compress tunnel payload; not used with `endToEnd` |
| `logLevel` | `info` | `trace`, `debug`, `info`, `warn`, `error` |

## When it does not connect

Raise **Log level** to `debug` and read the add-on log. The usual causes:

| Log line | Cause |
| --- | --- |
| `authorization failed` | token differs from the server's |
| `connection refused` / `i/o timeout` | wrong port, or the server's firewall drops it |
| `port already used` | another client holds that `remotePort` |
| `proxy name already exists` | another client uses the same `proxyName` |
| connects, but the browser 404s | the domain does not match `customDomains`, or the server has no vhost port |

More in
[docs/troubleshooting.md](https://github.com/polarursus/homeassistant-frpc/blob/main/docs/troubleshooting.md).
