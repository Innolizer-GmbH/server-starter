# Gemeinsame Teile der Ende-zu-Ende-Tests. Wird von tests/run.sh und
# tests/run-existing.sh eingebunden (source), nicht direkt ausgeführt.
#
# Umgebung:
#   UBUNTU_VERSION  Ubuntu im Container (Standard 24.04)
#   PORT            SSH-Port auf 127.0.0.1 (Standard 2222)
#   KEEP=1          Container und Arbeitsverzeichnis danach stehen lassen

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UBUNTU_VERSION="${UBUNTU_VERSION:-24.04}"
PORT="${PORT:-2222}"
WORK="$(mktemp -d)"

step() { printf '\n=== %s\n' "$*"; }
fail() { printf '\nFEHLER: %s\n' "$*" >&2; exit 1; }

cleanup() {
  if [ "${KEEP:-0}" != "1" ]; then
    docker rm -fv "$NAME" >/dev/null 2>&1 || true
    rm -rf "$WORK"
  else
    echo "Container $NAME bleibt stehen, Arbeitsverzeichnis: $WORK"
  fi
}

# Wegwerf-"Server" starten: Ubuntu mit systemd und sshd, root mit Test-Schlüssel.
# Erwartet NAME. Legt $WORK/key an (der Schlüssel für root und später ops).
start_container() {
  trap cleanup EXIT
  ssh-keygen -q -t ed25519 -N '' -C baseline-test -f "$WORK/key"
  cp "$ROOT/tests/Dockerfile" "$WORK/"
  docker build -q --build-arg "UBUNTU_VERSION=$UBUNTU_VERSION" -t "$NAME" "$WORK" >/dev/null
  docker rm -fv "$NAME" >/dev/null 2>&1 || true
  # Eigene Volumes für Docker im Container: overlay auf overlay geht nicht.
  docker run -d --name "$NAME" --privileged --cgroupns=host \
    -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
    -v /var/lib/docker -v /var/lib/containerd \
    -p "127.0.0.1:$PORT:22" "$NAME" >/dev/null
  # node-exporter bindet / mit rslave ein; das verlangt eine shared Mount-
  # Propagation, die ein Docker-Container von sich aus nicht hat.
  docker exec "$NAME" mount --make-rshared /

  for _ in $(seq 1 30); do
    ssh-keyscan -p "$PORT" 127.0.0.1 >"$WORK/known_hosts" 2>/dev/null && [ -s "$WORK/known_hosts" ] && break
    sleep 1
  done
  [ -s "$WORK/known_hosts" ] || fail "sshd im Container antwortet nicht"

  SSH=(ssh -o "UserKnownHostsFile=$WORK/known_hosts" -o BatchMode=yes -o ConnectTimeout=10 -p "$PORT")
  # Adresse des Test-Servers aus Sicht anderer Container (Prüfung "von außen")
  SERVER_IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NAME")"
}

# Test-Inventar: Kopie von inventory/ mit dem Container als einzigem Server.
# Zusätzliche Variablen kommen per stdin und landen in group_vars/all/test.yml
# (alphabetisch nach main.yml, überschreibt also dessen Werte).
write_inventory() {
  rm -rf "$WORK/inventory"
  cp -R "$ROOT/inventory" "$WORK/inventory"
  cat >"$WORK/inventory/hosts.ini" <<EOF
[servers]
test ansible_host=127.0.0.1 ansible_port=$PORT ansible_ssh_private_key_file=$WORK/key ansible_ssh_common_args="-o UserKnownHostsFile=$WORK/known_hosts -o IdentitiesOnly=yes"
EOF
  cat >"$WORK/inventory/group_vars/all/test.yml"
  export ANSIBLE_INVENTORY="$WORK/inventory/hosts.ini"
  export ANSIBLE_FORCE_COLOR=0
}

# Befehl als <user> mit <schlüssel> auf dem Test-Server
ssh_as() {
  local user="$1" key="$2"
  shift 2
  "${SSH[@]}" -o IdentitiesOnly=yes -i "$key" "$user@127.0.0.1" "$@"
}

# Der zweite Lauf von site.yml darf nichts ändern
assert_idempotent() {
  ansible-playbook playbooks/site.yml "$@" | tee "$WORK/second.log"
  grep -qE '^test +: .*changed=0 ' "$WORK/second.log" \
    || fail "zweiter Lauf hat etwas geändert: eine Rolle ist nicht idempotent"
}
