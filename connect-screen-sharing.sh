#!/bin/bash
# Run on your MacBook to reach the Mac mini's screen from offsite.
#
# Tries a DIRECT connection to the mini first -- fast, no MFA, and it works
# whenever you have a route to the mini's address (e.g. on the ANL VPN). If that
# fails it falls back to the reverse VNC tunnel through homes.cels.anl.gov, which
# works from anywhere but needs a Duo approval and requires start-minion-tunnel.sh
# to already be running on the mini.
#
# The mini posts its current address to #hermes whenever it changes (report-ip.sh).
# Give it to this script in whichever way is least annoying:
#   ./connect-screen-sharing.sh 130.202.141.134   # paste from Discord
#   export MINION_DIRECT_IP=130.202.141.134       # or set it in your shell
#   echo 130.202.141.134 > ~/.minion-direct-ip    # or park it in a file
# With no address at all, the script goes straight to the tunnel as before.
#
# WHY THE TUNNEL PATH IS MORE THAN ONE SSH COMMAND
#
# `homes.cels.anl.gov` is round-robin DNS over TWO hosts (homes-01 140.221.27.2,
# homes-02 140.221.27.3). The mini's reverse tunnel publishes localhost:15900 on
# exactly ONE of them -- whichever it happened to land on. Resolving the plain
# name here is a coin flip: half the time you build a picture-perfect tunnel to
# the node that has no listener, ssh reports success (the -L end is local and
# always "works"), and Screen Sharing then fails with a useless "localhost not
# reachable". That was a real bug in this script, not a broken tunnel.
#
# So: authenticate ONCE to the jump host, then probe each homes node over that
# same connection and forward to the node that actually answers RFB.

REMOTE_USER="rbarik"
REMOTE_NAME="homes.cels.anl.gov"
JUMP_HOST="rbarik@logins.cels.anl.gov"
LOCAL_PORT=5901
REMOTE_VNC_PORT=15900          # reverse-forwarded on the mini's homes node
VNC_PORT=5900                  # the mini's own VNC port (direct route)
DIRECT_TIMEOUT=3               # seconds to decide the direct route is not available
JUMP_CP="/tmp/ssh-vnc-jump-$(id -u)"

# ---------------------------------------------------------------- helpers ---

# Read the first bytes off a TCP port and confirm they are a VNC ("RFB") banner.
# This is the only check that proves the WHOLE chain is alive: a plain port /
# listener test passes happily on a stale forward whose far end is dead.
speaks_rfb_local() {
    local host="$1" port="$2" banner=""
    exec 3<>"/dev/tcp/${host}/${port}" 2>/dev/null || return 1
    read -r -t 4 -n 4 banner <&3 2>/dev/null
    exec 3<&- 2>/dev/null; exec 3>&- 2>/dev/null
    [ "${banner}" = "RFB" ]
}

# Same probe, but executed ON a remote node through the shared jump connection.
#
# CRITICAL -- do not "simplify" this back to `-o ControlPath=<jump> -J <jump>`.
# Handing the jump master's ControlPath to the OUTER ssh makes it reuse that
# socket and silently IGNORE the host you asked for:
#     socket -> homes-01;  ssh ... homes-02 hostname  ==>  prints "homes-01"
# which makes every node probe answer from the same wrong machine. Scope the
# shared connection to the jump leg only, inside ProxyCommand, and force the
# outer connection to open its own channel (ControlPath=none).
speaks_rfb_remote() {
    local node="$1"
    ssh -o ControlMaster=no -o ControlPath=none \
        -o ProxyCommand="ssh -o ControlPath=${JUMP_CP} -o BatchMode=yes -W %h:%p ${JUMP_HOST}" \
        -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 \
        "${REMOTE_USER}@${node}" \
        'exec 3<>/dev/tcp/127.0.0.1/'"${REMOTE_VNC_PORT}"' 2>/dev/null || exit 1
         read -r -t 4 -n 4 b <&3 2>/dev/null
         [ "$b" = "RFB" ]' 2>/dev/null
}

# Every host hiding behind the round-robin name, as UNAMBIGUOUS targets.
#
# Careful: the PTR record for each IP returns BOTH the specific node name and
# the round-robin name, in RANDOM ORDER --
#   140.221.27.2 -> homes.cels.anl.gov.  homes-01.cels.anl.gov.
#   140.221.27.2 -> homes-01.cels.anl.gov.  homes.cels.anl.gov.
# so a naive `head -1` re-introduces the very coin flip this function exists to
# remove. Filter the round-robin name out explicitly, and if a node has no
# distinct name left, use its IP -- an IP can never round-robin on us.
discover_nodes() {
    local ips ip ptr name found=""
    ips=$(dig +short "${REMOTE_NAME}" 2>/dev/null)
    for ip in ${ips}; do
        name=""
        for ptr in $(dig +short -x "${ip}" 2>/dev/null | sed 's/\.$//'); do
            [ "${ptr}" = "${REMOTE_NAME}" ] && continue
            name="${ptr}"
            break
        done
        [ -z "${name}" ] && name="${ip}"
        found="${found} ${name}"
    done
    [ -z "${found}" ] && found="140.221.27.2 140.221.27.3"
    echo ${found}
}

cleanup_stale_tunnel() {
    local pids
    pids=$(lsof -ti :${LOCAL_PORT} -sTCP:LISTEN 2>/dev/null)
    [ -n "${pids}" ] && kill ${pids} 2>/dev/null && sleep 1
}

# ----------------------------------------------------------- direct route ---

DIRECT_IP="${1:-${MINION_DIRECT_IP:-}}"
if [ -z "${DIRECT_IP}" ] && [ -f "$HOME/.minion-direct-ip" ]; then
    DIRECT_IP=$(tr -d '[:space:]' < "$HOME/.minion-direct-ip")
fi

if [ -n "${DIRECT_IP}" ]; then
    echo "Trying direct connection to ${DIRECT_IP}:${VNC_PORT}..."
    if nc -z -G ${DIRECT_TIMEOUT} "${DIRECT_IP}" ${VNC_PORT} 2>/dev/null; then
        echo "Direct route works -- opening Screen Sharing (no MFA needed)."
        open "vnc://${DIRECT_IP}:${VNC_PORT}"
        exit 0
    fi
    echo "No direct route to ${DIRECT_IP} (off the VPN?) -- falling back to the tunnel."
fi

# ----------------------------------------------------------- tunnel route ---

# An existing tunnel is only reusable if it still carries VNC. The old script
# trusted "something is listening on 5901", which is exactly how a tunnel to the
# wrong homes node got reused over and over.
if lsof -i :${LOCAL_PORT} -sTCP:LISTEN &>/dev/null; then
    if speaks_rfb_local localhost ${LOCAL_PORT}; then
        echo "Tunnel already up and carrying VNC on localhost:${LOCAL_PORT}."
        open "vnc://localhost:${LOCAL_PORT}"
        exit 0
    fi
    echo "Stale tunnel on localhost:${LOCAL_PORT} (no VNC behind it) -- replacing it."
    cleanup_stale_tunnel
fi

# One Duo approval for the whole script: hold a ControlMaster to the jump host
# and multiplex the probes and the final tunnel over it.
if ! ssh -O check -o ControlPath="${JUMP_CP}" "${JUMP_HOST}" &>/dev/null; then
    [ -S "${JUMP_CP}" ] && rm -f "${JUMP_CP}"
    echo "Authenticating to ${JUMP_HOST} (approve the Duo push)..."
    if ! ssh -f -N -M -o ControlPath="${JUMP_CP}" -o ControlPersist=10m \
             -o StrictHostKeyChecking=accept-new -o ConnectTimeout=30 \
             "${JUMP_HOST}"; then
        echo "Could not authenticate to the jump host."
        exit 1
    fi
fi

NODES=$(discover_nodes)
echo "Looking for the mini's reverse tunnel across: ${NODES}"

TARGET_NODE=""
for node in ${NODES}; do
    printf '  %s ... ' "${node}"
    if speaks_rfb_remote "${node}"; then
        echo "VNC found."
        TARGET_NODE="${node}"
        break
    fi
    echo "nothing on :${REMOTE_VNC_PORT}."
done

if [ -z "${TARGET_NODE}" ]; then
    echo
    echo "No homes node is publishing the mini's VNC on :${REMOTE_VNC_PORT}."
    echo "The reverse tunnel is probably down. On the mini, run:"
    echo "  ~/argo-shim-lite/start-minion-tunnel.sh"
    exit 1
fi

echo "Opening VNC tunnel via ${TARGET_NODE}..."
# ControlPath=none + ProxyCommand for the same reason as the probe above: with
# the jump master's ControlPath on this ssh, the -L forward would attach to
# whatever node that socket already points at rather than TARGET_NODE.
if ! ssh -f -N -o ControlMaster=no -o ControlPath=none \
         -o ProxyCommand="ssh -o ControlPath=${JUMP_CP} -o BatchMode=yes -W %h:%p ${JUMP_HOST}" \
         -o StrictHostKeyChecking=accept-new -o ExitOnForwardFailure=yes \
         -L ${LOCAL_PORT}:localhost:${REMOTE_VNC_PORT} \
         "${REMOTE_USER}@${TARGET_NODE}"; then
    echo "Tunnel failed to start."
    exit 1
fi

# Prove the tunnel end-to-end before handing it to Screen Sharing, so a failure
# surfaces here with a reason instead of as a blank macOS error dialog.
for _ in 1 2 3 4 5; do
    if speaks_rfb_local localhost ${LOCAL_PORT}; then
        echo "Tunnel up and verified (RFB handshake through ${TARGET_NODE})."
        echo "Opening Screen Sharing..."
        open "vnc://localhost:${LOCAL_PORT}"
        exit 0
    fi
    sleep 1
done

echo "Tunnel started but no VNC came through localhost:${LOCAL_PORT}."
echo "Check that Screen Sharing is enabled on the mini (port ${VNC_PORT})."
exit 1
