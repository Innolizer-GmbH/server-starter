# Der erste Server

Von einem frisch bestellten Server bis zum abgesicherten Zustand. Plane
30 Minuten ein. Die Reihenfolge ist wichtig: erst ein funktionierender neuer
Zugang, dann wird der alte abgeschaltet.

## 0. Vorbereitung auf deinem Rechner

```bash
# Ansible installieren (eine Variante)
brew install ansible          # macOS
pipx install ansible          # Linux, oder: sudo apt install ansible

# Collections für dieses Repo
ansible-galaxy collection install -r requirements.yml

# SSH-Schlüssel, falls noch keiner da ist
ssh-keygen -t ed25519 -C "vorname@laptop"
```

Tipp: Ein Hardware-Schlüssel (YubiKey, Nitrokey) mit
`ssh-keygen -t ed25519-sk` bindet den Login an ein Gerät, das nicht kopiert
werden kann.

## 1. Server bestellen

- Ubuntu 24.04 LTS oder neuer.
- Beim Provider deinen öffentlichen SSH-Schlüssel hinterlegen, wenn möglich.
  Dann kommt kein root-Passwort per Mail.
- Notiere dir, wie du an die **Konsole des Providers** kommst (Web-Konsole,
  VNC, Rescue-System). Das ist dein Notzugang, wenn SSH nicht mehr geht.

## 2. Inventar ausfüllen

`inventory/hosts.ini`:

```ini
[servers]
web01 ansible_host=203.0.113.10
```

`inventory/group_vars/all/main.yml`, mindestens:

```yaml
admin_user: ops
admin_ssh_keys:
  - "ssh-ed25519 AAAAC3Nza...  vorname@laptop"      # Inhalt von ~/.ssh/id_ed25519.pub
trusted_networks:
  - "198.51.100.7/32"                                # deine Büro-IP, falls fest
firewall_open_ports:
  - { port: 80, proto: tcp, comment: "HTTP" }        # nur wenn Webserver
  - { port: 443, proto: tcp, comment: "HTTPS" }
```

Trage **mindestens zwei Schlüssel** ein (z. B. Laptop und Hardware-Schlüssel
oder ein zweiter Admin). Geht einer verloren, kommst du mit dem anderen
noch rein.

Deine öffentliche IP findest du mit `curl -4 ifconfig.me`. Nur eintragen,
wenn sie fest ist. Eine wechselnde IP in `trusted_networks` hilft heute und
öffnet morgen einem Fremden die Tür.

### sudo-Passwort anlegen

sudo verlangt standardmäßig ein Passwort (Abwägung in
[Absicherung](03-absicherung.md#sudo-mit-oder-ohne-passwort)). Einmal pro
Repo:

```bash
scripts/init-vault.sh
```

Das Skript legt ein Vault-Passwort an, erzeugt ein zufälliges Admin-Passwort
und speichert es verschlüsselt in `inventory/group_vars/all/vault.yml`. Es
zeigt das Passwort nicht an. Sieh es dir in deinem eigenen Terminal an und
lege beides im Passwort-Manager ab:

```bash
ansible-vault view inventory/group_vars/all/vault.yml
cat ~/.vault_pass_server_starter
```

Du brauchst das Admin-Passwort für sudo auf dem Server und für die Konsole
des Providers. Ansible gibt es bei jedem Lauf selbst weiter.

Wer bewusst ohne sudo-Passwort arbeiten will (ein einzelner Admin mit
Hardware-Schlüssel): `admin_sudo_mode: nopasswd` in
`inventory/group_vars/all/main.yml`, dann entfällt dieser Schritt.

## 3. Host-Key prüfen

```bash
ssh root@203.0.113.10
```

SSH zeigt beim ersten Kontakt einen Fingerprint. Vergleiche ihn mit dem, den
der Provider in seiner Oberfläche oder in der Konsole anzeigt
(`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`). Stimmt er, mit `yes`
bestätigen. Ansible prüft Host-Keys (`host_key_checking = True`) und
verweigert sonst die Verbindung.

## 4. Bootstrap: Admin-User anlegen

```bash
# Provider gibt root mit Schlüssel (z. B. Hetzner)
ansible-playbook playbooks/bootstrap.yml -l web01 -e ansible_user=root

# Provider gibt einen User mit Passwort (z. B. "ubuntu")
ansible-playbook playbooks/bootstrap.yml -l web01 -e ansible_user=ubuntu \
  --ask-pass --ask-become-pass
```

Das Playbook legt `admin_user` mit deinen Schlüsseln und sudo an und testet
am Ende, ob du dich als dieser User anmelden kannst. Erst wenn das klappt,
geht es weiter.

**Falle:** `-u root` funktioniert hier nicht. Das Inventar setzt
`ansible_user`, und Inventar-Variablen schlagen den Schalter `-u`. Nimm
`-e ansible_user=root`.

## 5. Absichern

Öffne vorher **eine zweite SSH-Sitzung** als Admin-User und lass sie offen:

```bash
ssh ops@203.0.113.10
```

Bricht etwas, hast du darüber noch Zugang. Bestehende Sitzungen überleben
einen sshd-Neustart.

```bash
# Vorschau
ansible-playbook playbooks/site.yml -l web01 --check --diff

# Anwenden
ansible-playbook playbooks/site.yml -l web01
```

Hinweis: Im `--check`-Modus können einzelne Tasks scheitern, die auf etwas
aufbauen, das erst im echten Lauf installiert wird (z. B. Docker). Das ist
beim ersten Lauf normal.

## 6. Prüfen

```bash
ansible-playbook playbooks/audit.yml -l web01
```

Dann von außen, aus einem neuen Terminal:

```bash
# muss klappen
ssh ops@203.0.113.10 true && echo OK

# muss scheitern: "Permission denied (publickey)"
ssh root@203.0.113.10

# muss scheitern: keine Passwort-Abfrage, sofort "Permission denied"
ssh -o PreferredAuthentications=password ops@203.0.113.10
```

Erst wenn alle drei so reagieren, die zweite Sitzung schließen.

## 7. Aufräumen

Falls der Provider einen Standard-User angelegt hat (`ubuntu`, `debian`),
in `group_vars/all/main.yml` eintragen und `site.yml` erneut laufen lassen:

```yaml
admin_remove_users: ["ubuntu"]
```

## Wenn es schiefgeht

| Symptom | Ursache | Lösung |
|---|---|---|
| `bootstrap.yml`: "admin_ssh_keys ist leer oder enthält einen unvollständigen Schlüssel" | Schlüssel fehlt oder ist abgeschnitten | Komplette Zeile aus der `.pub`-Datei eintragen |
| `bootstrap.yml`: "Host key verification failed" | Host-Key nie bestätigt oder Server neu installiert | Schritt 3; bei Neuinstallation alten Eintrag mit `ssh-keygen -R <ip>` entfernen |
| Login-Test am Ende von `bootstrap.yml` scheitert | Falscher Schlüssel im Inventar, oder dein SSH-Agent bietet einen anderen an | `ssh -v ops@<ip>` zeigt, welche Schlüssel angeboten werden |
| `site.yml`: "ansible_user ist root" | Bootstrap-Schalter auch bei `site.yml` gesetzt | `-e ansible_user=root` weglassen |
| Nach dem Absichern "Connection refused" oder Timeout auf Port 22 | fail2ban hat deine IP gesperrt | siehe [Betrieb, Abschnitt Ausgesperrt](04-betrieb.md#ausgesperrt) |
