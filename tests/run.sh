#!/usr/bin/env bash
# Ende-zu-Ende-Test gegen einen Wegwerf-Container mit systemd und sshd.
# Läuft lokal (Docker Desktop, Colima, Linux) und in der CI.
#
#   tests/run.sh                      # Ubuntu 24.04
#   UBUNTU_VERSION=26.04 tests/run.sh
#   SUDO_MODE=nopasswd tests/run.sh   # sudo ohne Passwort statt mit
#   KEEP=1 tests/run.sh               # Container danach stehen lassen
#
# Prüft nicht nur, dass Ansible durchläuft, sondern den Endzustand von außen:
# root- und Passwort-Login abgewiesen, Admin-Login geht, zweiter Lauf ohne
# Änderungen, Audit grün.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UBUNTU_VERSION="${UBUNTU_VERSION:-24.04}"
PORT="${PORT:-2222}"
SUDO_MODE="${SUDO_MODE:-password}"
NAME="baseline-test-${UBUNTU_VERSION//./}-${SUDO_MODE:-password}"
WORK="$(mktemp -d)"

cleanup() {
  if [ "${KEEP:-0}" != "1" ]; then
    docker rm -fv "$NAME" >/dev/null 2>&1 || true
    rm -rf "$WORK"
  else
    echo "Container $NAME bleibt stehen, Arbeitsverzeichnis: $WORK"
  fi
}
trap cleanup EXIT

step() { printf '\n=== %s\n' "$*"; }
fail() { printf '\nFEHLER: %s\n' "$*" >&2; exit 1; }

step "Test-Schlüssel und Container (Ubuntu $UBUNTU_VERSION)"
ssh-keygen -q -t ed25519 -N '' -C baseline-test -f "$WORK/key"
ssh-keygen -q -t ed25519 -N '' -C baseline-test-emergency -f "$WORK/emergency"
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

step "Test-Inventar"
cp -R "$ROOT/inventory" "$WORK/inventory"
cat >"$WORK/inventory/hosts.ini" <<EOF
[servers]
test ansible_host=127.0.0.1 ansible_port=$PORT ansible_ssh_private_key_file=$WORK/key ansible_ssh_common_args="-o UserKnownHostsFile=$WORK/known_hosts -o IdentitiesOnly=yes"
EOF
# Testpasswort für sudo. Liegt hier im Klartext, weil es nur für diesen
# Wegwerf-Container gilt; im echten Betrieb steht es verschlüsselt im Inventar.
ADMIN_PW="test-$(openssl rand -hex 12)"
# Eigene Datei: in group_vars/all/ liest Ansible alphabetisch, test.yml kommt
# nach main.yml und überschreibt dessen Werte.
cat >"$WORK/inventory/group_vars/all/test.yml" <<EOF
---
admin_sudo_mode: $SUDO_MODE
admin_password: "$ADMIN_PW"
admin_ssh_keys:
  - "$(cat "$WORK/key.pub")"
admin_remove_users: ["ubuntu"]
docker_enabled: true
breakglass_enabled: true
breakglass_ssh_keys:
  - "$(cat "$WORK/emergency.pub")"
node_exporter_enabled: true
cadvisor_enabled: true
backup_enabled: true
backup_repository: /var/backups/borg-test
backup_passphrase: "nur-fuer-den-test-0123456789"
docker_firewall_log_only: false
EOF
if [ -f "$ROOT/tests/vars.yml" ]; then
  cat "$ROOT/tests/vars.yml" >>"$WORK/inventory/group_vars/all/test.yml"
fi

cd "$ROOT"
export ANSIBLE_INVENTORY="$WORK/inventory/hosts.ini"
export ANSIBLE_FORCE_COLOR=0

step "Bootstrap"
ansible-playbook playbooks/bootstrap.yml -e ansible_user=root

step "Absicherung, erster Lauf"
ansible-playbook playbooks/site.yml

step "Absicherung, zweiter Lauf (muss changed=0 sein)"
ansible-playbook playbooks/site.yml | tee "$WORK/second.log"
grep -qE '^test +: .*changed=0 ' "$WORK/second.log" \
  || fail "zweiter Lauf hat etwas geändert: eine Rolle ist nicht idempotent"

SSH=(ssh -o "UserKnownHostsFile=$WORK/known_hosts" -o BatchMode=yes -o ConnectTimeout=10 -p "$PORT")
# Befehl als ops mit sudo, Passwort über stdin (nie auf der Kommandozeile)
ops_sudo() {
  if [ "$SUDO_MODE" = nopasswd ]; then
    "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 "sudo -n $1"
  else
    printf '%s\n' "$ADMIN_PW" | "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 "sudo -S -p '' $1"
  fi
}

step "Erstes Backup (sonst meldet das Audit zu Recht: kein Backup)"
ops_sudo 'systemctl start --wait backup.service' || true
[ "$(ops_sudo 'systemctl show -p Result --value backup.service')" = success ] \
  || fail "Backup-Lauf fehlgeschlagen"

step "Audit"
ansible-playbook playbooks/audit.yml

step "Prüfung von außen"
ops_sudo true || fail "Admin-Login mit sudo geht nicht"
if [ "$SUDO_MODE" = password ]; then
  if "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 'sudo -n true' 2>/dev/null; then
    fail "sudo geht für ops ohne Passwort"
  fi
  if printf 'falsch\n' | "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 "sudo -S -p '' true" 2>/dev/null; then
    fail "sudo nimmt ein falsches Passwort an"
  fi
  echo "sudo für ops nur mit dem richtigen Passwort"
else
  echo "sudo für ops ohne Passwort (SUDO_MODE=nopasswd)"
fi
if "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" root@127.0.0.1 true 2>/dev/null; then
  fail "root-Login ist noch möglich"
fi
if "${SSH[@]}" -o PreferredAuthentications=password,keyboard-interactive ops@127.0.0.1 true 2>/dev/null; then
  fail "Passwort-Login ist noch möglich"
fi
"${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/emergency" emergency@127.0.0.1 'sudo -n true' \
  || fail "Notfall-Login mit sudo geht nicht"
if "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" emergency@127.0.0.1 true 2>/dev/null; then
  fail "Notfall-User nimmt den Admin-Schlüssel an"
fi
echo "root- und Passwort-Login abgewiesen, Admin- und Notfall-Login gehen"

step "Metriken nur lokal"
"${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 \
  'curl -sf http://127.0.0.1:9100/metrics | grep -q node_uname_info && curl -sf http://127.0.0.1:9101/metrics | grep -q container_ \
   && ! ss -tlnH | grep -E ":(9100|9101) " | grep -vq "127.0.0.1"' \
  || fail "Exporter liefern nicht oder lauschen nicht nur auf 127.0.0.1"
echo "node-exporter und cadvisor liefern, nur auf 127.0.0.1"


step "Docker-Firewall scharf"
"${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 \
  'docker network create fwtest >/dev/null 2>&1 || true
   docker run --rm --network fwtest alpine:3 wget -qO- -T 10 http://example.com | grep -q "<title>" \
   && docker run --rm alpine:3 wget -qO- -T 10 http://example.com | grep -q "<title>" \
   && docker run -d --name fwtest-web -p 8080:80 nginx:alpine >/dev/null && sleep 3' \
  || fail "Container kommen im Enforce-Modus nicht ins Internet"
IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$NAME")"
if docker run --rm alpine:3 wget -qO- -T 5 "http://$IP:8080" >/dev/null 2>&1; then
  fail "veröffentlichter Container-Port ohne Freigabe ist von außen erreichbar"
fi
echo "Container erreichen das Internet, nicht freigegebener Port ist von außen zu"

step "Restore-Test"
ansible-playbook playbooks/restore-test.yml

step "Alles grün"
