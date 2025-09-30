#!/usr/bin/env bash
set -eu

# ---- Config (env overridable) ----
STD_USER="${STD_USER:-OTee}"
VNC_DISPLAY="${VNC_DISPLAY:-:1}"
VNC_GEOMETRY="${VNC_GEOMETRY:-1280x800}"
VNC_DEPTH="${VNC_DEPTH:-24}"
NOVNC_WEB_DIR="${NOVNC_WEB_DIR:-/usr/share/novnc}"
NOVNC_PORT="${NOVNC_PORT:-6080}"
DOCKER_DATA_ROOT="${DOCKER_DATA_ROOT:-/var/lib/dind}"
DOCKER_HOST_SOCK="${DOCKER_HOST_SOCK:-/var/run/docker.sock}"
DOCKER_STORAGE_DRIVER="${DOCKER_STORAGE_DRIVER:-vfs}"   # overlay2 may fail in DinD without proper mounts

log() { printf '[%s] %s\n' "$(date +'%F %T')" "$*" >&2; }
need() { command -v "$1" >/dev/null 2>&1 || { log "Missing binary: $1"; exit 127; }; }

need tigervncpasswd
need vncserver
need websockify
need dockerd

sudo mkdir -p "$DOCKER_DATA_ROOT"

# ---- Secrets helpers ----
read_secret() { local f="/run/secrets/$1"; [ -f "$f" ] && cat "$f" || true; }

# Prefer Swarm secrets; fall back to env vars if not present
VNC_PASSWORD="${VNC_PASSWORD:-$(read_secret vnc_password)}"
USER_PASSWORD="${OTEE_PASSWORD:-${USER_PASSWORD:-$(read_secret otee_password)}}"

# ---- Ensure user exists ----
if ! id "$STD_USER" >/dev/null 2>&1; then
  log "Creating user $STD_USER"
  useradd -ms /bin/bash "$STD_USER"
  echo "$STD_USER ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers
fi

user_home="$(getent passwd "$STD_USER" | cut -d: -f6)"
[ -n "$user_home" ] || { log "Cannot resolve home for $STD_USER"; exit 1; }

# ---- Set/rotate the user's login password if provided ----
if [ -n "${USER_PASSWORD:-}" ]; then
  echo "${STD_USER}:${USER_PASSWORD}" | chpasswd
  log "Updated password for ${STD_USER}"
fi

# Start chrony (time sync daemon)
if command -v chronyd >/dev/null 2>&1; then
    echo "[startup] Starting chronyd..."
    chronyd -d -s </dev/null &
fi

# ---- Prepare VNC config ----
vnc_dir="${user_home}/.vnc"
mkdir -p "$vnc_dir"
chown -R "$STD_USER:$STD_USER" "$vnc_dir"

# xstartup (lowercase) – create if missing
xstartup="${vnc_dir}/xstartup"
if [ ! -f "$xstartup" ]; then
  cat > "$xstartup" <<'EOF'
#!/bin/sh
set -eu
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
[ -r "$HOME/.Xresources" ] && xrdb "$HOME/.Xresources"
command -v vncconfig >/dev/null 2>&1 && vncconfig -iconic &
export XDG_RUNTIME_DIR="$HOME/.xdg"; mkdir -p "$XDG_RUNTIME_DIR"
# Start a minimal session: Openbox + a terminal
xterm &
firefox "https://app.otee.io" &
dbus-launch --exit-with-session openbox-session
EOF
  chown -R "$STD_USER:$STD_USER" "$xstartup"
  chmod +x "$xstartup"
fi

# VNC password file – create/update if a secret/env is provided
if [ -n "${VNC_PASSWORD:-}" ]; then
  printf '%s\n' "$VNC_PASSWORD" | tigervncpasswd -f > "${vnc_dir}/passwd"
  chown "$STD_USER:$STD_USER" "${vnc_dir}/passwd"
  chmod 600 "${vnc_dir}/passwd"
  log "Wrote VNC password for ${STD_USER}"
elif [ ! -f "${vnc_dir}/passwd" ]; then
  log "ERROR: No VNC password provided (secret vnc_password or env VNC_PASSWORD), and none exists at ${vnc_dir}/passwd"
  exit 1
fi

# ---- Add $STD_USER to docker group ----
groupadd -f docker
usermod -aG docker "$STD_USER"

# ---- Cleanup handling ----
DOCKERD_PID=""
WEBSOCKIFY_PID=""
VNC_NEEDS_CLEANUP=0
cleanup() {
  set +e
  if [ -n "$WEBSOCKIFY_PID" ] && kill -0 "$WEBSOCKIFY_PID" 2>/dev/null; then
    log "Stopping noVNC (PID $WEBSOCKIFY_PID)"
    kill "$WEBSOCKIFY_PID"
    wait "$WEBSOCKIFY_PID" 2>/dev/null || true
  fi
  if [ "$VNC_NEEDS_CLEANUP" -eq 1 ]; then
    log "Killing VNC server ${VNC_DISPLAY}"
    runuser -l "$STD_USER" -c "vncserver -kill ${VNC_DISPLAY}" || true
  fi
  if [ -n "$DOCKERD_PID" ] && kill -0 "$DOCKERD_PID" 2>/dev/null; then
    log "Stopping dockerd ($DOCKERD_PID)"
    kill "$DOCKERD_PID"
    wait "$DOCKERD_PID" 2>/dev/null || true
  fi
  log "Cleanup complete."
}
trap cleanup INT TERM

# ---- Start dockerd (background) ----
log "Starting dockerd (storage-driver=${DOCKER_STORAGE_DRIVER}, data-root=${DOCKER_DATA_ROOT})"
dockerd \
  --host="unix://$DOCKER_HOST_SOCK" \
  --storage-driver="$DOCKER_STORAGE_DRIVER" \
  --data-root="$DOCKER_DATA_ROOT" \
  --pidfile=/var/run/dockerd.pid \
  >/var/log/dockerd.log 2>&1 &
DOCKERD_PID=$!

# Wait for the docker socket to appear (basic readiness)
for i in {1..30}; do
  if [ -S "$DOCKER_HOST_SOCK" ]; then
    log "dockerd socket is up."
    break
  fi
  log "Waiting for dockerd socket... ($i/30)"
  sleep 1
done
[ -S "$DOCKER_HOST_SOCK" ] || { log "dockerd failed to start (see ~/home/OTee/logs/dockerd.log)"; exit 1; }

# ---- Start VNC server as $STD_USER ----
log "Starting VNC server for ${STD_USER} on ${VNC_DISPLAY} (${VNC_GEOMETRY}, depth ${VNC_DEPTH})"
runuser -l "$STD_USER" -c "vncserver ${VNC_DISPLAY} -localhost no -geometry ${VNC_GEOMETRY} -depth ${VNC_DEPTH}"
VNC_NEEDS_CLEANUP=1


# Derive VNC TCP port from display (e.g., :1 -> 5901)
disp_num="${VNC_DISPLAY#:}"
VNC_PORT=$((5900 + ${disp_num:-1}))

# wait for the VNC port to become reachable
for i in {1..30}; do
  if ss -lnt 2>/dev/null | grep -q ":${VNC_PORT}"; then
    log "VNC server is listening on ${VNC_PORT}."
    break
  fi
  log "Waiting for VNC server port ${VNC_PORT}... ($i/30)"
  sleep 1
done

# Wait for the TCP port to accept connections
# nc -z 127.0.0.1 "$VNC_PORT" || { 
#   log "VNC did not become ready. Recent log:" 
#   tail -n 100 "${user_home}/.vnc/"*.log || true
#   exit 1
# }
# for i in $(seq 1 30); do
#   if nc -z 127.0.0.1 "$VNC_PORT"; then
#     log "VNC server is listening on ${VNC_PORT}."
#     break
#   fi
#   log "Waiting for VNC server port ${VNC_PORT}... ($i/30)"
#   sleep 1
# done

# ---- Start noVNC ----
[ -d "$NOVNC_WEB_DIR" ] || { log "noVNC web dir not found: $NOVNC_WEB_DIR"; exit 1; }
log "Starting noVNC on 0.0.0.0:${NOVNC_PORT} → 127.0.0.1:${VNC_PORT}"
websockify --web="${NOVNC_WEB_DIR}" 0.0.0.0:"${NOVNC_PORT}" 127.0.0.1:"${VNC_PORT}" >/var/log/websockify.log 2>&1 &
WEBSOCKIFY_PID=$!

# --- Foreground wait (PID 1 should not exit) ---
echo "[$(date '+%F %T')] Services started. Tailing logs. Press Ctrl+C to stop."
tail -F "/var/log/dockerd.log" "/var/log/websockify.log" &
TAIL_PID=$!

# POSIX: watch processes; exit when either one dies
while :; do
  d_alive=0; w_alive=0
  kill -0 "$DOCKERD_PID" 2>/dev/null && d_alive=1
  kill -0 "$WEBSOCKIFY_PID" 2>/dev/null && w_alive=1
  if [ "$d_alive" -eq 0 ] || [ "$w_alive" -eq 0 ]; then
    dead="unknown"
    [ "$d_alive" -eq 0 ] && dead="dockerd"
    [ "$w_alive" -eq 0 ] && dead="${dead}${dead:+ and }websockify"
    log "Detected exit: $dead"
    log "--- dockerd.log (last 60 lines) ---"; tail -n 60 /var/log/dockerd.log || true
    log "--- websockify.log (last 60 lines) ---"; tail -n 60 /var/log/websockify.log || true
    break
  fi
  sleep 1
done

echo "[$(date '+%F %T')] One of the services exited; stopping..."
kill "$TAIL_PID" 2>/dev/null || true
exit 0

# ---- Keep PID 1 alive ----
log "VNC ready. Open noVNC at http://localhost:${NOVNC_PORT}/"
wait