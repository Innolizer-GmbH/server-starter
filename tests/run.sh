#!/usr/bin/env bash
# Ende-zu-Ende-Test gegen einen Wegwerf-Container mit systemd und sshd.
# Läuft lokal (Docker Desktop, Colima, Linux) und in der CI.
#
#   tests/run.sh                      # Ubuntu 24.04
#   UBUNTU_VERSION=26.04 tests/run.sh
#   SUDO_MODE=nopasswd tests/run.sh   # sudo ohne Passwort statt mit
#   KEEP=1 tests/run.sh               # Container danach stehen lassen
#
# Szenario: frischer Server. Bestehende Server prüft tests/run-existing.sh.
#
# Prüft nicht nur, dass Ansible durchläuft, sondern den Endzustand von außen:
# root- und Passwort-Login abgewiesen, Admin-Login geht, zweiter Lauf ohne
# Änderungen, Audit grün.
set -euo pipefail

SUDO_MODE="${SUDO_MODE:-password}"
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"
NAME="baseline-test-${UBUNTU_VERSION//./}-$SUDO_MODE"

step "Test-Schlüssel und Container (Ubuntu $UBUNTU_VERSION)"
start_container
ssh-keygen -q -t ed25519 -N '' -C baseline-test-emergency -f "$WORK/emergency"

step "Test-Inventar"
# Testpasswort für sudo. Liegt hier im Klartext, weil es nur für diesen
# Wegwerf-Container gilt; im echten Betrieb steht es verschlüsselt im Inventar.
ADMIN_PW="test-$(openssl rand -hex 12)"
write_inventory <<EOF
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

cd "$ROOT"

step "Bootstrap"
ansible-playbook playbooks/bootstrap.yml -e ansible_user=root

step "Absicherung, erster Lauf"
ansible-playbook playbooks/site.yml

step "Absicherung, zweiter Lauf (muss changed=0 sein)"
assert_idempotent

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

step "Tastaturbelegung der Konsole"
ssh_as ops "$WORK/key" 'grep -qx "XKBLAYOUT=\"de\"" /etc/default/keyboard && test -s /etc/console-setup/cached_setup_keyboard.sh' \
  || fail "Tastaturbelegung de nicht gesetzt oder nicht von setupcon übernommen"
echo "Konsole mit deutscher Belegung"


step "Docker-Firewall scharf"
"${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/key" ops@127.0.0.1 \
  'docker network create fwtest >/dev/null 2>&1 || true
   docker run --rm --network fwtest alpine:3 wget -qO- -T 10 http://example.com | grep -q "<title>" \
   && docker run --rm alpine:3 wget -qO- -T 10 http://example.com | grep -q "<title>" \
   && docker run -d --name fwtest-web -p 8080:80 nginx:alpine >/dev/null && sleep 3' \
  || fail "Container kommen im Enforce-Modus nicht ins Internet"
if docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8080" >/dev/null 2>&1; then
  fail "veröffentlichter Container-Port ohne Freigabe ist von außen erreichbar"
fi
echo "Container erreichen das Internet, nicht freigegebener Port ist von außen zu"

step "Restore-Test"
ansible-playbook playbooks/restore-test.yml

step "Coolify-Modus: Abbruch ohne coolify_enabled"
# Simuliert eine Coolify-Installation: Verzeichnis, Docker-Netz "coolify",
# Coolifys Schlüssel für root. Coolify selbst wird nicht installiert.
ssh-keygen -q -t ed25519 -N '' -C root@coolify -f "$WORK/coolify"
ssh_as ops "$WORK/key" 'cat > /tmp/coolify.pub' <"$WORK/coolify.pub"
ssh_as ops "$WORK/key" 'umask 077; cat > /tmp/coolify' <"$WORK/coolify"
ops_sudo "sh -c 'install -d -m 700 /data/coolify/source /root/.ssh && cat /tmp/coolify.pub >> /root/.ssh/authorized_keys'"
# Fremdes Drop-in, wie es ein Einrichtungsskript anlegt; coolify_enabled ersetzt es
ops_sudo "sh -c 'echo PermitRootLogin prohibit-password > /etc/ssh/sshd_config.d/00-coolify.conf'"
ssh_as ops "$WORK/key" 'docker network create coolify >/dev/null'
if ansible-playbook playbooks/site.yml --tags ssh >"$WORK/coolify-abort.log" 2>&1; then
  fail "ssh_hardening läuft durch, obwohl Coolify installiert und coolify_enabled nicht gesetzt ist"
fi
grep -q "coolify_enabled ist nicht gesetzt" "$WORK/coolify-abort.log" \
  || fail "Abbruch ohne die erwartete Meldung zu Coolify"
ops_sudo "grep -q root@coolify /root/.ssh/authorized_keys" \
  || fail "Coolifys Schlüssel wurde vor dem Abbruch gelöscht"
echo "Abbruch vor jeder Änderung, Coolifys Schlüssel ist noch da"

step "Coolify-Modus: root nur aus dem Docker-Netz coolify"
# Wie auf einem echten Server: Coolify hat sich vor --tags ssh schon selbst
# gebannt. Der Lauf muss das Netz in ignoreip eintragen und den Bann aufheben.
SUBNET="$(ssh_as ops "$WORK/key" "docker network inspect coolify --format '{{range .IPAM.Config}}{{.Subnet}}{{end}}'")"
BANNED="${SUBNET%.*}.4"
ops_sudo "fail2ban-client set sshd banip $BANNED" >/dev/null
ansible-playbook playbooks/site.yml --tags ssh,docker_firewall -e '{"coolify_enabled": true}'
ops_sudo "fail2ban-client get sshd ignoreip" | grep -qF "$SUBNET" \
  || fail "fail2ban nimmt das Netz coolify ($SUBNET) nicht aus"
if ops_sudo "fail2ban-client status sshd" | grep -qF "$BANNED"; then
  fail "Bann für $BANNED aus dem Netz coolify besteht nach --tags ssh noch"
fi
assert_idempotent --tags ssh,docker_firewall -e '{"coolify_enabled": true}'
ops_sudo "grep -q root@coolify /root/.ssh/authorized_keys" \
  || fail "site.yml hat Coolifys Schlüssel aus /root/.ssh/authorized_keys gelöscht"
GW="$(ssh_as ops "$WORK/key" "docker network inspect coolify --format '{{range .IPAM.Config}}{{.Gateway}}{{end}}'")"
ssh_as ops "$WORK/key" "docker run --rm --network coolify -v /tmp/coolify:/k:ro alpine:3 sh -c \
  'apk add -q openssh-client >/dev/null && cp /k /tmp/k && chmod 600 /tmp/k \
   && ssh -i /tmp/k -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=10 root@$GW true'" \
  || fail "root-Login aus dem Docker-Netz coolify geht nicht"
if "${SSH[@]}" -o IdentitiesOnly=yes -i "$WORK/coolify" root@127.0.0.1 true 2>/dev/null; then
  fail "root-Login mit Coolifys Schlüssel geht auch von außen"
fi
ssh_as ops "$WORK/key" 'test ! -e /etc/ssh/sshd_config.d/00-coolify.conf' \
  || fail "fremdes 00-coolify.conf ist noch da"
# Die Proxy-Freigabe gilt für den Host-Port 80, nicht für Port 80 im
# Container: fwtest-web ("8080:80" aus dem Schritt Docker-Firewall) bleibt zu.
if docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8080" >/dev/null 2>&1; then
  fail "Container-Port 80 hinter Host-Port 8080 ist mit Coolify-Freigabe erreichbar"
fi
ansible-playbook playbooks/audit.yml -e '{"coolify_enabled": true}'
echo "root aus dem Coolify-Netz per Schlüssel, von außen abgewiesen, fail2ban nimmt das Netz aus, App-Port zu, Audit grün"

step "Alles grün"
