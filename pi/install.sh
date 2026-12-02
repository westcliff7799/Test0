#!/usr/bin/env bash
# Installs (or updates) the Readout web app on a Raspberry Pi and connects it
# to its Cloudflare tunnel, so it's served at https://readout.vortigernindustries.com
#
# First install:  curl -fsSL https://raw.githubusercontent.com/westcliff7799/test0/claude/sleepy-volta-v040c1/pi/install.sh | sudo bash -s -- <TUNNEL_TOKEN>
# Update later:   curl -fsSL https://raw.githubusercontent.com/westcliff7799/test0/claude/sleepy-volta-v040c1/pi/install.sh | sudo bash
#
# Creates its own systemd units and leaves any other cloudflared tunnels alone:
#   readout-web     serves the app on 127.0.0.1:8420 (only reachable through the tunnel)
#   readout-tunnel  runs the "readout-pi" Cloudflare tunnel
#   readout-update  timer that fetches the latest app files every 10 minutes
set -euo pipefail

REPO="westcliff7799/test0"
BRANCH="${READOUT_BRANCH:-claude/sleepy-volta-v040c1}"
PORT=8420
DIR=/opt/readout
TOKEN="${1:-}"

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "Run it with sudo (see the usage line at the top of this script)."
command -v systemctl >/dev/null || die "This script needs systemd (Raspberry Pi OS has it)."
command -v python3 >/dev/null || { say "Installing python3"; apt-get update -qq && apt-get install -y -qq python3; }
command -v curl >/dev/null || die "curl is missing: sudo apt-get install -y curl"

# Port 8420 must be free (or already ours).
if ! systemctl is-active --quiet readout-web 2>/dev/null && ss -ltn "sport = :$PORT" | grep -q LISTEN; then
  die "Something else is already using port $PORT on this Pi. Tell Claude, and it will move Readout to another port."
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

say "Downloading the latest Readout"
mkdir -p "$DIR"
# update.sh only fetches the app's static files (docs/) and swaps them in; it never
# runs code from the download. A timer runs it every 10 minutes so fixes arrive by themselves.
cat > "$DIR/update.sh" <<UPD
#!/usr/bin/env bash
set -euo pipefail
tmp=\$(mktemp -d)
trap 'rm -rf "\$tmp"' EXIT
curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH" -o "\$tmp/src.tgz"
mkdir -p "\$tmp/src"
tar xzf "\$tmp/src.tgz" -C "\$tmp/src" --strip-components=1
[ -f "\$tmp/src/docs/index.html" ] || { echo "download is missing docs/index.html" >&2; exit 1; }
if [ -d "$DIR/site" ] && diff -rq "\$tmp/src/docs" "$DIR/site" >/dev/null 2>&1; then exit 0; fi
rm -rf "$DIR/site.new" "$DIR/site.old"
cp -r "\$tmp/src/docs" "$DIR/site.new"
chmod -R a+rX "$DIR/site.new"
if [ -d "$DIR/site" ]; then mv "$DIR/site" "$DIR/site.old"; fi
mv "$DIR/site.new" "$DIR/site"
rm -rf "$DIR/site.old"
echo "Readout updated"
UPD
chmod 755 "$DIR/update.sh"
"$DIR/update.sh" || die "Couldn't download the app from GitHub."
chmod a+rX "$DIR"

cat > "$DIR/serve.py" <<'PY'
"""Tiny static file server for Readout (bound to localhost; Cloudflare tunnel in front)."""
import functools
import http.server
import sys

PORT, ROOT = int(sys.argv[1]), sys.argv[2]


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        ".webmanifest": "application/manifest+json",
        ".js": "text/javascript",
        ".md": "text/plain; charset=utf-8",
    }

    def end_headers(self):
        # Always check for a newer version; the service worker handles offline use.
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        super().end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), functools.partial(Handler, directory=ROOT)).serve_forever()
PY

say "Setting up the web server service (readout-web)"
cat > /etc/systemd/system/readout-web.service <<EOF
[Unit]
Description=Readout web app (static files on 127.0.0.1:$PORT)
After=network-online.target

[Service]
ExecStart=$(command -v python3) $DIR/serve.py $PORT $DIR/site
DynamicUser=yes
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/readout-update.service <<EOF
[Unit]
Description=Fetch the latest Readout web app files
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$DIR/update.sh
EOF

cat > /etc/systemd/system/readout-update.timer <<EOF
[Unit]
Description=Check for Readout updates every 10 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min

[Install]
WantedBy=timers.target
EOF

if [ -n "$TOKEN" ]; then
  if ! command -v cloudflared >/dev/null; then
    say "Installing cloudflared"
    arch=$(dpkg --print-architecture)
    curl -fsSL -o "$tmp/cloudflared.deb" "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch.deb"
    dpkg -i "$tmp/cloudflared.deb"
  fi
  say "Setting up the Cloudflare tunnel service (readout-tunnel)"
  mkdir -p /etc/readout
  umask 077
  printf 'TUNNEL_TOKEN=%s\n' "$TOKEN" > /etc/readout/tunnel.env
  umask 022
  cat > /etc/systemd/system/readout-tunnel.service <<EOF
[Unit]
Description=Cloudflare tunnel for Readout (readout-pi)
After=network-online.target readout-web.service
Wants=network-online.target

[Service]
EnvironmentFile=/etc/readout/tunnel.env
ExecStart=$(command -v cloudflared) --no-autoupdate tunnel run
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
fi

systemctl daemon-reload
systemctl enable --now readout-web >/dev/null
systemctl restart readout-web
systemctl enable --now readout-update.timer >/dev/null
if [ -f /etc/systemd/system/readout-tunnel.service ]; then
  systemctl enable --now readout-tunnel >/dev/null
  [ -n "$TOKEN" ] && systemctl restart readout-tunnel
else
  echo "No tunnel token given and no tunnel set up yet; the app is only reachable on this Pi."
fi

say "Checking"
ok=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsS "http://127.0.0.1:$PORT/" | grep -q "<title>Readout</title>"; then ok=1; break; fi
  sleep 1
done
[ "$ok" = 1 ] || die "The web server didn't start. Run: journalctl -u readout-web -n 50"
echo "Web server: OK (127.0.0.1:$PORT)"
if systemctl is-active --quiet readout-tunnel 2>/dev/null; then
  echo "Tunnel:     running"
  echo
  echo "Done! Open https://readout.vortigernindustries.com on your phone (it can take a minute the first time)."
else
  echo "Tunnel:     NOT running. Check: journalctl -u readout-tunnel -n 50"
fi
