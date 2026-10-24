#!/usr/bin/env bash
# Richtet ansible-vault für dieses Repo ein und legt das sudo-Passwort des
# Admin-Users verschlüsselt ab. Einmal ausführen, im eigenen Terminal.
#
#   scripts/init-vault.sh
#
# Danach:
#   - Vault-Passwort und Admin-Passwort im Passwort-Manager speichern
#     (ansehen mit: ansible-vault view inventory/group_vars/all/vault.yml)
#   - inventory/group_vars/all/vault.yml darf ins Repo, sie ist verschlüsselt.
#     Die Passwort-Datei NIE.
#
# Das Skript gibt kein Passwort aus, damit es nicht in Logs oder in einer
# KI-Sitzung landet.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PASS_FILE="${VAULT_PASS_FILE:-$HOME/.vault_pass_server_starter}"
VAULT="$ROOT/inventory/group_vars/all/vault.yml"
CFG="$ROOT/ansible.cfg"

command -v ansible-vault >/dev/null || { echo "ansible-vault fehlt (Ansible installieren)"; exit 1; }

# 1. Vault-Passwort
if [ -f "$PASS_FILE" ]; then
  echo "Vault-Passwort existiert schon: $PASS_FILE"
else
  umask 077
  openssl rand -base64 32 >"$PASS_FILE"
  echo "Vault-Passwort angelegt: $PASS_FILE"
fi
chmod 600 "$PASS_FILE"

# 2. In ansible.cfg eintragen (ersetzt die auskommentierte Zeile)
if grep -q '^vault_password_file' "$CFG"; then
  echo "ansible.cfg hat schon vault_password_file"
else
  tmp="$(mktemp)"
  awk -v f="$PASS_FILE" '
    /^# *vault_password_file *=/ && !done { print "vault_password_file = " f; done=1; next }
    { print }
    END { if (!done) print "vault_password_file = " f }
  ' "$CFG" >"$tmp" && mv "$tmp" "$CFG"
  echo "ansible.cfg: vault_password_file = $PASS_FILE"
fi

# 3. vault.yml mit zufälligem Admin-Passwort
if [ -f "$VAULT" ]; then
  echo "$VAULT existiert schon, nichts geändert."
  echo "Ändern mit: ansible-vault edit $VAULT"
else
  # 24 Zeichen ohne Zeichen, die in YAML oder Shells stören
  pw="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-24)"
  plain="$(mktemp)"
  trap 'rm -f "$plain"' EXIT
  printf -- '---\n# Nur Variablen mit Präfix vault_. Verwendet in group_vars/all/main.yml.\nvault_admin_password: "%s"\n' "$pw" >"$plain"
  unset pw
  # Die Passwort-Datei ist jetzt auch in ansible.cfg eingetragen. Ohne
  # --encrypt-vault-id sähe ansible-vault sie doppelt und bräche ab
  # ("vault-ids default,default are available to encrypt").
  ansible-vault encrypt --vault-password-file "$PASS_FILE" --encrypt-vault-id default \
    --output "$VAULT" "$plain" >/dev/null
  echo "Verschlüsselt angelegt: $VAULT"
fi

cat <<EOF

Fertig. Jetzt im eigenen Terminal (nicht in einer KI-Sitzung):
  ansible-vault view inventory/group_vars/all/vault.yml
und das Admin-Passwort sowie den Inhalt von $PASS_FILE im Passwort-Manager
speichern. Ohne das Vault-Passwort lässt sich vault.yml nicht mehr öffnen.
EOF
