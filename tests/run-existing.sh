#!/usr/bin/env bash
# Ende-zu-Ende-Test: Übernahme eines gewachsenen Servers.
#
#   tests/run-existing.sh
#   KEEP=1 tests/run-existing.sh
#
# Der Test-Server hat vor der Übernahme, was echte Server oft haben:
#   - einen weiteren User "deploy" mit eigenem SSH-Schlüssel
#   - einen Dienst direkt auf dem Host, öffentlich auf Port 8080
#   - Docker aus dem Ubuntu-Paket docker.io mit eigener daemon.json
#     (registry-mirrors) und einem Container auf Port 8081
#   - ein Cloud-Init-Drop-in, das SSH-Passwörter erlaubt
#
# Geprüft wird, dass discover.yml das alles findet, dass site.yml abbricht,
# statt deploy auszusperren oder Port 8080 abzuschneiden, und dass nach den
# Entscheidungen im Inventar alles weiterläuft, was weiterlaufen soll.
set -euo pipefail

# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"
NAME="baseline-test-existing-${UBUNTU_VERSION//./}"

step "Container (Ubuntu $UBUNTU_VERSION)"
start_container
ssh-keygen -q -t ed25519 -N '' -C deploy-test -f "$WORK/deploy"

step "Gewachsenen Zustand herstellen"
docker cp "$WORK/deploy.pub" "$NAME:/tmp/deploy.pub"
docker exec "$NAME" bash -euc '
  export DEBIAN_FRONTEND=noninteractive
  # Weiterer User mit Schlüssel
  useradd -m -s /bin/bash deploy
  install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
  install -m 600 -o deploy -g deploy /tmp/deploy.pub /home/deploy/.ssh/authorized_keys
  # Dienst direkt auf dem Host, öffentlich auf 8080
  mkdir -p /srv/legacy && echo "legacy ok" >/srv/legacy/index.html
  cat >/etc/systemd/system/legacy-web.service <<UNIT
[Unit]
Description=Alter Webdienst
[Service]
ExecStart=/usr/bin/python3 -m http.server 8080 --bind 0.0.0.0 --directory /srv/legacy
[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload && systemctl enable --now legacy-web
  # Backup-Cronjob mit Passwort in der Zeile (darf nie im Bericht landen)
  echo "0 3 * * * root mysqldump -pGEHEIM-TESTWERT-42 app >/var/backups/app.sql" >/etc/cron.d/legacy-backup
  # Cloud-Init-Drop-in, das Passwörter erlaubt
  echo "PasswordAuthentication yes" >/etc/ssh/sshd_config.d/50-cloud-init.conf
  systemctl restart ssh
  # Docker aus dem Ubuntu-Paket mit eigener Konfiguration und einem Container
  apt-get update -qq && apt-get install -y -qq docker.io >/dev/null
  echo "{\"registry-mirrors\": [\"https://mirror.gcr.io\"]}" >/etc/docker/daemon.json
  systemctl restart docker
  docker run -d --name legacy-app --restart unless-stopped -p 8081:80 nginx:alpine >/dev/null
'
for _ in $(seq 1 20); do
  docker run --rm alpine:3 wget -qO- -T 3 "http://$SERVER_IP:8081" >/dev/null 2>&1 && break
  sleep 1
done
docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8080" | grep -q "legacy ok" \
  || fail "Vorbereitung: Dienst auf 8080 nicht erreichbar"
ssh_as deploy "$WORK/deploy" true || fail "Vorbereitung: deploy kommt nicht rein"
echo "deploy, Dienst auf 8080, docker.io mit Container auf 8081 eingerichtet"

cd "$ROOT"
ADMIN_PW="test-$(openssl rand -hex 12)"
BASE_VARS="---
admin_password: \"$ADMIN_PW\"
admin_ssh_keys:
  - \"$(cat "$WORK/key.pub")\"
admin_remove_users: [\"ubuntu\"]
docker_enabled: true
docker_firewall_log_only: true"

step "Bestandsaufnahme (nur lesen)"
write_inventory <<<"$BASE_VARS"
ansible-playbook playbooks/discover.yml -e ansible_user=root -e "discover_report_dir=$WORK/reports"
REPORT="$WORK/reports/test.md"
grep -q '\[Übernahme\]\*\* User `deploy`' "$REPORT" || fail "Bericht: deploy fehlt"
grep -q 'öffentlich auf tcp/8080' "$REPORT" || fail "Bericht: Port 8080 fehlt"
grep -q 'Ubuntu-Paket `docker.io`' "$REPORT" || fail "Bericht: docker.io fehlt"
grep -q 'eigene `/etc/docker/daemon.json`' "$REPORT" || fail "Bericht: daemon.json fehlt"
grep -q 'SSH nimmt Passwörter an' "$REPORT" || fail "Bericht: SSH-Passwörter fehlen"
grep -q 'Container `legacy-app` veröffentlicht Ports' "$REPORT" || fail "Bericht: Container-Port fehlt"
grep -qF 'Backup-Spuren gefunden (1 Cronjobs)' "$REPORT" || fail "Bericht: Backup-Cronjob fehlt"
if grep -rq 'GEHEIM-TESTWERT' "$WORK/reports"; then
  fail "Bericht oder Rohdaten enthalten das Passwort aus dem Cronjob"
fi
echo "Bericht nennt deploy, 8080, docker.io, daemon.json, SSH-Passwörter, Container-Port, Backup-Cronjob, ohne dessen Passwort"

step "Bootstrap"
ansible-playbook playbooks/bootstrap.yml -e ansible_user=root

step "Ohne Entscheidung: Abbruch statt deploy auszusperren"
if ansible-playbook playbooks/site.yml >"$WORK/run1.log" 2>&1; then
  fail "site.yml lief durch, obwohl deploy ausgesperrt würde"
fi
grep -q "AllowUsers würde sie aussperren" "$WORK/run1.log" || { tail -30 "$WORK/run1.log"; fail "falscher Abbruchgrund"; }
ssh_as deploy "$WORK/deploy" true || fail "deploy wurde trotz Abbruch ausgesperrt"
echo "Abbruch vor AllowUsers, deploy kommt weiter rein"

step "deploy darf bleiben: Abbruch statt Port 8080 abzuschneiden"
write_inventory <<<"$BASE_VARS
ssh_allow_users_extra: [deploy]"
if ansible-playbook playbooks/site.yml >"$WORK/run2.log" 2>&1; then
  fail "site.yml lief durch, obwohl Port 8080 geschlossen würde"
fi
grep -q "unerreichbar: 8080" "$WORK/run2.log" || { tail -30 "$WORK/run2.log"; fail "falscher Abbruchgrund"; }
docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8080" | grep -q "legacy ok" \
  || fail "Port 8080 wurde trotz Abbruch geschlossen"
echo "Abbruch vor dem Einschalten von UFW, 8080 weiter erreichbar"

step "Port 8080 bleibt offen: Übernahme"
write_inventory <<<"$BASE_VARS
ssh_allow_users_extra: [deploy]
firewall_open_ports:
  - { port: 8080, proto: tcp, comment: Alter Webdienst }"
ansible-playbook playbooks/site.yml

step "Zweiter Lauf (muss changed=0 sein)"
assert_idempotent

step "Audit"
ansible-playbook playbooks/audit.yml

step "Nach der Übernahme"
ssh_as deploy "$WORK/deploy" true || fail "deploy kommt nicht mehr rein"
if ssh_as root "$WORK/key" true 2>/dev/null; then fail "root-Login ist noch möglich"; fi
if "${SSH[@]}" -o PreferredAuthentications=password,keyboard-interactive deploy@127.0.0.1 true 2>/dev/null; then
  fail "Passwort-Login ist noch möglich"
fi
docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8080" | grep -q "legacy ok" \
  || fail "Dienst auf 8080 nicht mehr erreichbar"
docker run --rm alpine:3 wget -qO- -T 5 "http://$SERVER_IP:8081" | grep -q "nginx" \
  || fail "Container auf 8081 nicht mehr erreichbar (Docker-Firewall ist nur im Log-Modus)"
ssh_as deploy "$WORK/deploy" 'grep -q mirror.gcr.io /etc/docker/daemon.json && grep -q live-restore /etc/docker/daemon.json' \
  || fail "daemon.json: eigene Einstellung verloren oder live-restore fehlt"
ssh_as deploy "$WORK/deploy" "dpkg-query -W -f='\${Status}' docker.io | grep -q 'install ok installed' && ! dpkg-query -W docker-ce >/dev/null 2>&1" \
  || fail "docker.io wurde ersetzt oder docker-ce zusätzlich installiert"
echo "deploy, 8080, 8081, daemon.json und docker.io unverändert nutzbar; root und Passwörter abgewiesen"

step "Bestandsaufnahme danach (als ops)"
ansible-playbook playbooks/discover.yml -e "discover_report_dir=$WORK/reports-after"
AFTER="$WORK/reports-after/test.md"
grep -E '^- \*\*\[' "$AFTER" || true
if grep -qE '^- \*\*\[Übernahme\]\*\* (User `deploy`|`[^`]*` lauscht öffentlich auf tcp/8080)' "$AFTER"; then
  fail "deploy oder Port 8080 gelten nach der Übernahme noch als offen"
fi
if grep -qE 'root-Login per SSH ist erlaubt|SSH nimmt Passwörter an|Keine aktive Firewall|Kernel-Parameter nicht gehärtet' "$AFTER"; then
  fail "Sicherheitsbefunde bestehen nach der Übernahme weiter"
fi
echo "Nach der Übernahme: keine offenen Entscheidungen zu deploy und 8080, Sicherheitsbefunde behoben"

step "Alles grün"
