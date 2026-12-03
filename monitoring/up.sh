#!/bin/bash
# Start (or update) the monitoring stack. Run inside WSL.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# Grafana admin password lives outside the repo (anonymous users can already view dashboards)
mkdir -p ~/.homelab && chmod 700 ~/.homelab
if [ ! -s ~/.homelab/grafana_admin_password ]; then
  python3 -c 'import secrets; print(secrets.token_urlsafe(18))' > ~/.homelab/grafana_admin_password
  chmod 644 ~/.homelab/grafana_admin_password   # read by the grafana container user
  echo "created ~/.homelab/grafana_admin_password (admin login)"
fi

docker compose up -d
# Use 127.0.0.1, not "localhost": Windows resolves localhost to ::1 first and the
# mirrored WSL loopback only answers on IPv4 here.
echo "Grafana:          http://127.0.0.1:3000"
echo "VictoriaMetrics:  http://127.0.0.1:8428/targets"
