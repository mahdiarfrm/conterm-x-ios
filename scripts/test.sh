#!/usr/bin/env bash
# The tests, against a server and an sshd of their own in a folder of their
# own. CX_HELPERS is a folder with cx and cxd from conterm-x; CX_OLD_HELPERS may
# be one from before the op "machines".
set -euo pipefail
cd "$(dirname "$0")/.."
CX_HELPERS=${CX_HELPERS:-$PWD/../conterm-x/.build/debug}
[[ -x $CX_HELPERS/cxd ]] || { echo "set CX_HELPERS to a folder with cx and cxd"; exit 2; }
bash scripts/catalyst.sh test
D=$(mktemp -d /tmp/cxi.XXXX); PIDS=(); mkdir -p $D/home/.config/conterm-x/blocks $D/a $D/b $D/c $D/ssh
# The shells go on without their server, each in a cx-hold named after its folder.
trap 'for p in "${PIDS[@]}"; do kill $p 2>/dev/null || true; done; sleep 0.3
[[ $D == /tmp/cxi.* ]] && { pkill -f "cx-hold $D/" || true; sleep 0.5; rm -rf "$D"; }' EXIT
cp ../conterm-x/Resources/blocks/*.lua $D/home/.config/conterm-x/blocks/
# Pairing needs the real thing for its other end.
NODE=${CX_NODE:-${CX_HELPERS%/*/*}/.build-tailnet/macos-arm64/cx-tailnet}; [[ -x $NODE ]] || NODE=
fake() { # who calls, as Tailscale would say
    cat > $D/tailscale-$1 <<F
#!/bin/sh
case "\$1" in
status) echo '{"BackendState":"Running","Self":{"ID":"1","DNSName":"here.t.ts.net.","HostName":"here","TailscaleIPs":["127.0.0.1"],"UserID":7,"OS":"macOS","Online":true},"Peer":{
"a":{"ID":"2","DNSName":"mini.t.ts.net.","HostName":"mini","TailscaleIPs":["127.0.0.1"],"UserID":$1,"OS":"macOS","Online":true},
"b":{"ID":"3","DNSName":"box.t.ts.net.","HostName":"box","TailscaleIPs":["127.0.0.1"],"UserID":$1,"OS":"linux","Online":true},
"c":{"ID":"4","DNSName":"asleep.t.ts.net.","HostName":"asleep","TailscaleIPs":["127.0.0.2"],"UserID":$1,"OS":"linux","Online":false},
"d":{"ID":"5","DNSName":"phone.t.ts.net.","HostName":"phone","TailscaleIPs":["127.0.0.1"],"UserID":$1,"OS":"iOS","Online":true}}}';;
whois) echo '{"Node":{"Name":"phone.t.ts.net.","User":$1},"UserProfile":{"ID":$1,"LoginName":"who@test"}}';;
esac
F
    chmod +x $D/tailscale-$1
}
serve() { # folder, who, port, helpers
    fake $2
    echo '{"on":true,"allow":[]}' > $D/$1/tailscale.json
    env -i HOME=$D/home CX_INIT=$D/home/.config/conterm-x/init.lua PATH=/usr/bin:/bin SHELL=/bin/zsh CX_SOCKET=$D/$1/s CX_TAILSCALE=$D/tailscale-$2 CX_TAILNET_PORT=$3 CX_TAILNET_SELF=1 CX_IDLE_EXIT=120 CX_PAIR_PORT=$(($3 + 10)) CX_TAILNET_HELPER="$NODE" \
        "${4:-$CX_HELPERS}/cxd" 2> $D/$1/log & PIDS+=($!)
}
P=$((20000 + RANDOM % 20000)); serve a 7 $P; serve b 8 $((P + 1)); serve c 7 $((P + 4))
OLD=(); if [[ -n ${CX_OLD_HELPERS:-} ]]; then mkdir $D/o; serve o 7 $((P + 3)) "$CX_OLD_HELPERS"; OLD=(CX_TEST_OLD=$((P + 3))); fi
for k in host client; do ssh-keygen -q -t ed25519 -f $D/ssh/$k -N '' -C test; done
cp $D/ssh/client.pub $D/ssh/authorized_keys
printf '%s\n' "Port $((P + 2))" "ListenAddress 127.0.0.1" "HostKey $D/ssh/host" "PidFile $D/ssh/pid" "AuthorizedKeysFile $D/ssh/authorized_keys" \
    "StrictModes no" "UsePAM no" "PasswordAuthentication no" > $D/ssh/config
/usr/sbin/sshd -D -f $D/ssh/config -E $D/ssh/log & PIDS+=($!)
sleep 1.5
env ${NODE:+CX_TEST_PAIR=1} CFFIXED_USER_HOME=$D/home HOME=$D/home CX_TEST_PORT=$P CX_TEST_STRANGER=$((P + 1)) CX_TEST_FAR=$((P + 4)) CX_TEST_SSH_PORT=$((P + 2)) CX_TEST_SSH_KEY=$D/ssh/client ${OLD[@]+"${OLD[@]}"} \
    CX_TEST_PROXY="CX_SOCKET=$D/a/s exec '$CX_HELPERS/cx' proxy" build/catalyst/tests
