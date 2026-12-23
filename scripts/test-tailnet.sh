#!/usr/bin/env bash
# The real node, end to end, on a tailnet of its own: a headscale in Docker,
# two computers that are processes here, and the app's own code signing in.
# Nothing of it reaches Tailscale. Needs Docker, and `cx-tailnet` for the Mac:
# conterm-x/scripts/build-tailnet.sh macos-arm64.
set -euo pipefail
cd "$(dirname "$0")/.."
X=${CONTERM_X:-$PWD/../conterm-x}; CX_HELPERS=${CX_HELPERS:-$X/.build/debug}; NODE=$X/.build-tailnet/macos-arm64/cx-tailnet
[[ -x $NODE ]] || { echo "build cx-tailnet for macos-arm64 first"; exit 2; }
bash scripts/catalyst.sh test
D=$(mktemp -d /tmp/cxi.XXXX); PIDS=(); HS=cxi-hs-$$; mkdir -p $D/home $D/hs $D/a $D/app
trap 'for p in "${PIDS[@]}"; do kill $p 2>/dev/null || true; done; docker rm -f $HS > /dev/null 2>&1 || true; sleep 0.5; [[ $D == /tmp/cxi.* ]] && rm -rf "$D"' EXIT
P=$((20000 + RANDOM % 20000)); H=$((P + 1)); URL=http://127.0.0.1:$H
cat > $D/hs/config.yaml <<Y
server_url: $URL
listen_addr: 0.0.0.0:$H
metrics_listen_addr: 127.0.0.1:9090
noise: {private_key_path: /var/lib/headscale/noise.key}
prefixes: {v4: 100.64.0.0/10, v6: fd7a:115c:a1e0::/48, allocation: sequential}
derp:
  server: {enabled: true, region_id: 999, region_code: t, region_name: t, stun_listen_addr: "0.0.0.0:$((P + 2))", private_key_path: /var/lib/headscale/derp.key, automatically_add_embedded_derp_region: true}
  urls: []
  auto_update_enabled: false
disable_check_updates: true
database: {type: sqlite, sqlite: {path: /var/lib/headscale/db.sqlite}}
dns: {magic_dns: true, base_domain: test.lan, override_local_dns: false, nameservers: {global: []}}
unix_socket: /var/run/headscale/headscale.sock
policy: {mode: file, path: ""}
Y
# There is no TLS on this network.
export TS_DEBUG_USE_DERP_HTTP=1
docker run -d --name $HS -p 127.0.0.1:$H:$H -p 127.0.0.1:$((P + 2)):$((P + 2))/udp -v $D/hs:/etc/headscale:ro headscale/headscale:stable serve > /dev/null
for _ in $(seq 50); do docker exec $HS headscale users create me > /dev/null 2>&1 && break; sleep 0.3; done
approve() { # file with a login page: what the user would do on it
    for _ in $(seq 150); do [[ -s $1 ]] && break; sleep 0.1; done
    docker exec $HS headscale auth register --user me --auth-id "$(sed 's|.*/||' "$1" | tr -d '\n')" > $D/approve.log 2>&1 || { cat $D/approve.log; return 1; }
}
cat > $D/tailscale <<'F'
#!/bin/sh
case "$1" in
status) echo '{"BackendState":"Running","Self":{"ID":"1","DNSName":"here.t.ts.net.","HostName":"here","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"macOS","Online":true},"Peer":{}}';;
whois) echo '{"Node":{"Name":"phone.t.ts.net.","User":7},"UserProfile":{"ID":7,"LoginName":"who@test"}}';;
esac
F
chmod +x $D/tailscale; echo '{"on":true,"allow":[]}' > $D/a/tailscale.json
env -i HOME=$D/home PATH=/usr/bin:/bin SHELL=/bin/zsh CX_SOCKET=$D/a/s CX_TAILSCALE=$D/tailscale CX_TAILNET_PORT=$P CX_TAILNET_SELF=1 CX_IDLE_EXIT=300 \
    "$CX_HELPERS/cxd" 2> $D/a/log & PIDS+=($!)
peer() { python3 -I Tests/tailnet-peer.py "$NODE" $D/$1 $1-cx $URL $2 & PIDS+=($!); }
peer studio $P; approve $D/studio/login
peer shut 0; approve $D/shut/login
for n in studio shut; do for _ in $(seq 200); do [[ -e $D/$n/up ]] && break; sleep 0.1; done; done
(approve $D/app/login) & PIDS+=($!)
if [[ -n ${1:-} ]]; then D=$D URL=$URL P=$P HS=$HS "$@"; exit; fi
R=0
env CFFIXED_USER_HOME=$D/home HOME=$D/home CX_TEST_REAL=$D/app CX_TAILNET_CONTROL=$URL CX_TAILNET_HOSTNAME="Test Phone" build/catalyst/tests || R=$?
echo "- the devices the network still knows:"
docker exec $HS headscale nodes list -o json 2>/dev/null | python3 -I -c 'import json,sys; print(sorted(n["given_name"] for n in json.load(sys.stdin)))'
exit $R
