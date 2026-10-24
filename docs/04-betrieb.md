# Betrieb

## Regelmäßig

| Wann | Was | Befehl |
|---|---|---|
| Monatlich | Pakete aktualisieren, Server nacheinander neu starten | `ansible-playbook playbooks/update.yml` |
| Monatlich | Soll-Zustand wiederherstellen und prüfen | `ansible-playbook playbooks/site.yml` und `audit.yml` |
| Nach jeder Änderung | Prüfen | `ansible-playbook playbooks/audit.yml` |
| Monatlich | Restore-Test (automatischer Teil) | `ansible-playbook playbooks/restore-test.yml` |
| Vierteljährlich | Vollständiger Restore-Test, `borgmatic check --only data` | Checkliste in `docs/bausteine/backup.md` |
| Nach jeder Trivy-Meldung | Neuere Image-Version prüfen und ausrollen | `docs/bausteine/trivy.md` |

`update.yml` arbeitet einen Server nach dem anderen ab und bricht ab, wenn
einer nach dem Neustart nicht zurückkommt. So legt ein schlechtes Update nie
alle Server gleichzeitig lahm.

## SSH-Schlüssel hinzufügen oder entfernen

Nur über das Inventar, nie direkt auf dem Server:

1. `admin_ssh_keys` in `inventory/group_vars/all/main.yml` ändern.
2. `ansible-playbook playbooks/site.yml --tags admin_user`

Ein Schlüssel, der nicht mehr in der Liste steht, ist nach dem Lauf auf
allen Servern ungültig. Bei einem verlorenen Laptop ist das der erste Schritt.

## sudo-Passwort ändern

Ansible meldet sich mit dem Passwort aus dem Inventar bei sudo an. Ändert
sich nur das Inventar, passt es nicht mehr zum Server, und der Lauf kommt
nicht an root. Deshalb in dieser Reihenfolge:

1. Auf jedem Server als Admin-User: `passwd` (altes, dann neues Passwort).
2. Dasselbe neue Passwort ins Inventar:
   `ansible-vault edit inventory/group_vars/all/vault.yml`
3. `ansible-playbook playbooks/site.yml --tags admin_user`. Der Login-Test
   am Ende prüft sudo mit dem neuen Passwort.

**Weitere User:** Für mehrere Admins mit eigenem Login die Rolle
`admin_user` erweitern (z. B. eine Liste `admins` mit Name und Schlüsseln) und
die Namen in `ssh_allow_users` aufnehmen. Claude Code kann das für dich
umbauen.

## Neuen Port freigeben

```yaml
# inventory/group_vars/all/main.yml oder host_vars/<server>.yml
firewall_open_ports:
  - { port: 443, proto: tcp, comment: "HTTPS" }
```

```bash
ansible-playbook playbooks/site.yml -l web01 --tags firewall
```

Läuft der Dienst in Docker, zusätzlich `docker_firewall_public_ports`
(Port im Container) setzen, siehe [Absicherung](03-absicherung.md#docker-und-die-firewall).

Eine Freigabe in UFW wieder entfernen: Ansible löscht keine Regeln, die
nicht mehr in der Liste stehen. Das gilt für `firewall_open_ports`,
`firewall_extra_rules` **und** `trusted_networks`: ein Netz, das du aus
`trusted_networks` streichst, behält seine Freigabe auf alle Ports, bis du
die Regel von Hand löschst. Auf dem Server `sudo ufw status numbered` und
`sudo ufw delete <nummer>`.

## Ausgesperrt

Erst die Ursache feststellen, dann handeln.

```bash
ssh -v ops@<ip>
```

| Was du siehst | Ursache | Lösung |
|---|---|---|
| `Connection refused` oder Timeout auf Port 22, andere Ports antworten | fail2ban (Jail `sshd`) hat deine IP gesperrt | 1 Stunde warten, oder über die zweite Sitzung bzw. Provider-Konsole `sudo fail2ban-client set sshd unbanip <deine-ip>` |
| Timeout auf **allen** Ports, auch Web | fail2ban-Jail `recidive` (nur wenn eingeschaltet): eine Woche Sperre | Provider-Konsole: `sudo fail2ban-client set recidive unbanip <deine-ip>` und `... set sshd unbanip <deine-ip>` |
| `Permission denied (publickey)` oder `Too many authentication failures` nach mehreren `Offering public key` | Agent bietet zu viele Schlüssel an; sshd bricht nach `MaxAuthTries` (Standard 6) ab, und fail2ban zählt jeden abgelehnten Schlüssel als Fehlversuch | In `~/.ssh/config` für den Server `IdentityFile` und `IdentitiesOnly yes` setzen |
| `Permission denied (publickey)` mit dem richtigen Schlüssel | Schlüssel fehlt in `admin_ssh_keys` oder User nicht in `ssh_allow_users` | Provider-Konsole, siehe unten |
| `Host key verification failed` | Server neu installiert, oder jemand sitzt dazwischen | Fingerprint über die Provider-Konsole prüfen, dann `ssh-keygen -R <ip>` |

Beispiel `~/.ssh/config`:

```
Host web01
  HostName 203.0.113.10
  User ops
  IdentityFile ~/.ssh/id_ed25519
  IdentitiesOnly yes
```

Achtung: `IdentitiesOnly yes` nur zusammen mit einer passenden
`IdentityFile`-Zeile. Ohne sie bietet ssh nur noch die Standarddateien wie
`~/.ssh/id_ed25519` an. Schlüssel, die nur im Agent liegen (z. B. aus
1Password oder einem Hardware-Schlüssel), werden dann gar nicht mehr
angeboten, und der Login scheitert auf einem völlig gesunden Server. Für
solche Schlüssel als `IdentityFile` den öffentlichen Schlüssel (`.pub`)
angeben.

Deine feste Büro-IP gehört in `trusted_networks`. Dann sperrt fail2ban sie
nie.

### Notzugang über die Provider-Konsole

Die Web-Konsole des Providers ist ein lokaler Login, kein SSH. Dort gelten
die SSH-Regeln nicht.

- Im Modus `admin_sudo_mode: password` meldest du dich dort als Admin-User
  mit dem sudo-Passwort an.
- Im Modus `nopasswd` hat kein User ein Passwort. Dann brauchst du ein
  **Rescue-System** (Neustart in ein Rettungs-Linux, Platte einhängen,
  `authorized_keys` oder `sshd_config.d` korrigieren) oder ein
  Konsolenpasswort für den Notfall-User (`breakglass_password_hash`).

Probier den Notzugang einmal aus, bevor du ihn brauchst.

## Neuen Server hinzufügen

1. In `inventory/hosts.ini` eintragen.
2. [Der erste Server](02-erster-server.md) ab Schritt 3.

## Server entfernen

1. Aus `inventory/hosts.ini` löschen.
2. Host-Key entfernen: `ssh-keygen -R <ip>`.
3. DNS-Einträge, Firewall-Freigaben auf anderen Systemen und Backups
   aufräumen.
