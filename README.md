# Server-Starter

[![CI](https://github.com/Innolizer-GmbH/server-starter/actions/workflows/ci.yml/badge.svg)](https://github.com/Innolizer-GmbH/server-starter/actions/workflows/ci.yml)

> **English:** An Ansible starter kit that hardens Ubuntu servers (SSH,
> firewall, fail2ban, sysctl, automatic security updates, Docker firewall,
> encrypted backups, audit playbook), plus a Claude Code onboarding workflow
> that tailors it to your environment. Documentation is in German.

Ein Ansible-Startpaket, das einen frischen Ubuntu-Server in einen sauber
abgesicherten Grundzustand bringt, und ein Onboarding-Workflow für
Claude Code, der das Paket auf deine Umgebung zuschneidet: Er fragt ab, was
du brauchst (Domains und Zertifikate, CrowdSec, VPN, Backup, Monitoring,
Dienste), hält die Entscheidungen fest und baut die passenden Bausteine
Schritt für Schritt mit dir.

Entstanden aus dem Betrieb einer produktiven Server-Landschaft. Was hier
drinsteht, hat sich bewährt, und mehrere Schutzmechanismen sind Lehren aus
echten Ausfällen und Aussperr-Vorfällen.

## Status

**Version 0.x, Vorabversion.** Getestet mit Ubuntu 24.04 LTS, automatisch bei
jeder Änderung (siehe `tests/run.sh`: Bootstrap, Absicherung, zweiter Lauf
ohne Änderungen, Audit, Backup mit Restore-Test, Prüfung der Logins von
außen). Andere Versionen und Distributionen sind nicht getestet.

Es gibt keinen Support und keine zugesicherten Reaktionszeiten. Fragen und
Fehler gern als Issue, Sicherheitslücken bitte nach [SECURITY.md](SECURITY.md).
Nutze einen festen Release-Stand (Tag), nicht den aktuellen `main`.

## Was du bekommst

| Bereich | Was passiert |
|---|---|
| Admin-Zugang | Ein Admin-User, Login nur per SSH-Schlüssel, `authorized_keys` exakt aus dem Inventar, sudo mit Passwort (umschaltbar) |
| SSH | Kein Passwort, kein root-Login, nur erlaubte User, Weiterleitungen aus |
| Firewall | UFW: eingehend alles zu außer SSH und den Ports, die du freigibst |
| fail2ban | Sperrt IPs nach wiederholten Fehl-Logins |
| Kernel | sysctl-Härtung nach CIS und Kernel Self Protection Project |
| Updates | Sicherheitsupdates automatisch jede Nacht, Neustart um 03:30, wenn ein Update ihn verlangt (abschaltbar) |
| Docker (optional) | Offizielle Installation, Log-Begrenzung, Firewall für Container-Ports |
| Audit | Ein Playbook, das den echten Zustand auf dem Server prüft |
| Notfallzugang (optional, empfohlen) | User `emergency` mit eigenem, offline aufbewahrtem Schlüssel |
| Trivy (an mit Docker) | Wöchentlicher Schwachstellen-Scan der Container, meldet nur neue Funde |
| Backup (optional, Pflicht mit Daten) | borgmatic: verschlüsselt, Datenbank-Dumps, Meldung bei Fehler und Ausbleiben, Restore-Test-Playbook |
| Coolify (optional) | Schalter `coolify_enabled`: root nur aus Coolifys Docker-Netz, Proxy öffentlich, Dashboard nur für eigene Netze |
| Logs und Metriken (optional) | Grafana Alloy, node-exporter, cadvisor als Agenten; der zentrale Loki/Prometheus/Grafana-Server ist nicht enthalten |

Nicht fertig eingebaut, aber als **Bausteine** beschrieben, die das
Onboarding bei Bedarf mit dir baut: Traefik mit Let's-Encrypt-Zertifikaten,
CrowdSec, VPN und Zugang für mehrere Admins, Monitoring von außen, eigene
Dienste. Jeder Baustein hat ein Dokument in [docs/bausteine/](docs/bausteine/)
mit den bewährten Entscheidungen und den Fallen aus der Praxis. Diese Dinge
hängen zu stark von deiner Umgebung ab, um sie fertig vorzugeben.

## Start mit Claude Code (empfohlen)

```bash
git clone https://github.com/Innolizer-GmbH/server-starter.git meine-server && cd meine-server
git checkout v0.4.0   # fester Release-Stand, siehe Status
claude
```

In Claude Code:

```
/onboarding
```

Der Workflow fragt in kurzen Runden nach Servern, Zugang, Diensten, Domains,
Schutz und Betrieb, schreibt die Antworten nach
[docs/umgebung.md](docs/umgebung.md), schlägt einen Plan vor und baut dann
einen Baustein nach dem anderen, jeweils mit Vorschau, Ausrollen und Prüfung
von außen. Du kannst jederzeit aufhören; die nächste Sitzung macht dort
weiter.

**Server, die schon laufen**, übernimmst du mit `/server-review`: erst eine
Bestandsaufnahme, die nichts ändert, dann Rolle für Rolle, ohne Admins
auszusperren oder Dienste abzuschneiden. Ohne Claude Code:
[docs/06-bestehenden-server-uebernehmen.md](docs/06-bestehenden-server-uebernehmen.md).

**Mit Coolify** (z. B. für Digitalmacher OS): Der Schalter
`coolify_enabled` lässt Coolify per SSH auf den eigenen Server, ohne root
für den Rest der Welt zu öffnen. Ablauf und Backup in
[docs/bausteine/coolify.md](docs/bausteine/coolify.md).

Später funktioniert `/onboarding` auch für Änderungen ("ich brauche
jetzt doch Traefik") und zum Abgleich, ob die Server noch zur Beschreibung
passen.

## Schnellstart ohne Claude Code

Voraussetzungen auf deinem Rechner: Ansible (`brew install ansible` oder
`pipx install ansible`) und ein SSH-Schlüssel (`ssh-keygen -t ed25519`).
Auf dem Server: Ubuntu 24.04 LTS oder neuer, frisch installiert.

```bash
# 1. Collections installieren
ansible-galaxy collection install -r requirements.yml

# 2. Server und Schlüssel eintragen
#    inventory/hosts.ini              -> Server-Name und IP
#    inventory/group_vars/all/main.yml -> admin_ssh_keys, trusted_networks, Ports

# 2b. sudo-Passwort verschlüsselt anlegen, danach im Passwort-Manager sichern
scripts/init-vault.sh
ansible-vault view inventory/group_vars/all/vault.yml

# 3. Einmal per SSH verbinden und den Host-Key-Fingerprint prüfen
ssh root@<server-ip>

# 4. Admin-User anlegen (läuft noch als root bzw. Provider-User)
ansible-playbook playbooks/bootstrap.yml -l web01 -e ansible_user=root

# 5. Absichern (zuerst als Vorschau)
ansible-playbook playbooks/site.yml -l web01 --check --diff
ansible-playbook playbooks/site.yml -l web01

# 6. Prüfen
ansible-playbook playbooks/audit.yml -l web01
```

Die ausführliche Anleitung mit allen Fallen steht in
[docs/02-erster-server.md](docs/02-erster-server.md).

## Aufbau

```
ansible.cfg                  Ansible-Einstellungen für dieses Verzeichnis
requirements.yml             Benötigte Ansible-Collections
inventory/
  hosts.ini                  Deine Server
  group_vars/all/main.yml    Zentrale Einstellungen (vault.yml daneben, verschlüsselt)
playbooks/
  bootstrap.yml              Erstkontakt: Admin-User anlegen
  site.yml                   Grundabsicherung (beliebig oft ausführbar)
  audit.yml                  Ist-Zustand prüfen, ändert nichts
  update.yml                 Pakete aktualisieren, Server nacheinander neu starten
  restore-test.yml           Neuestes Backup zurückholen und prüfen
  discover.yml               Bestandsaufnahme eines bestehenden Servers (ändert nichts)
roles/
  admin_user/                Admin-User, sudo, SSH-Schlüssel
  base/                      Pakete, Zeitzone, Zeitsynchronisation
  ssh_hardening/             sshd-Konfiguration
  firewall/                  UFW
  fail2ban/                  Schutz gegen Login-Angriffe
  sysctl_hardening/          Kernel-Parameter
  unattended_upgrades/       Automatische Sicherheitsupdates
  docker/                    Docker Engine (optional)
  docker_firewall/           Firewall für Container-Ports (optional)
  breakglass/                Notfall-User (optional)
  notify/                    Meldungen an ntfy oder Webhook
  trivy/                     Schwachstellen-Scan (an mit Docker)
  backup/                    borgmatic (optional, Pflicht mit Daten)
  alloy/ node_exporter/ cadvisor/   Agenten für Logs und Metriken (optional)
docs/                        Dokumentation
  umgebung.md                Deine Umgebung und Entscheidungen (füllt /onboarding)
  bausteine/                 Wissen für Erweiterungen: Traefik, CrowdSec, ...
CLAUDE.md                    Regeln für Claude Code in diesem Repo
tests/run.sh                 Ende-zu-Ende-Test: frischer Server
tests/run-existing.sh        Ende-zu-Ende-Test: Übernahme eines gewachsenen Servers
scripts/init-vault.sh        sudo-Passwort verschlüsselt anlegen
.claude/skills/onboarding/   Der Onboarding-Workflow
.claude/skills/server-review/  Bestehende Server prüfen und übernehmen
```

## Dokumentation

1. [Ansible-Grundlagen](docs/01-ansible-grundlagen.md) - die fünf Begriffe, die du brauchst
2. [Der erste Server](docs/02-erster-server.md) - Schritt für Schritt, mit Fallen
3. [Was abgesichert wird und warum](docs/03-absicherung.md)
4. [Betrieb](docs/04-betrieb.md) - Updates, Schlüssel, Aussperren, Notfall
5. [Anpassen mit Claude Code](docs/05-anpassen-mit-claude-code.md)
6. [Einen bestehenden Server übernehmen](docs/06-bestehenden-server-uebernehmen.md)

Bausteine:

- [Traefik mit Zertifikaten](docs/bausteine/traefik.md)
- [CrowdSec](docs/bausteine/crowdsec.md)
- [Zugang, VPN, mehrere Admins](docs/bausteine/zugang.md)
- [Dienst hinzufügen](docs/bausteine/dienst.md)
- [Schwachstellen-Scan mit Trivy](docs/bausteine/trivy.md)
- [Logs und Metriken](docs/bausteine/logging-metriken.md)
- [Backup](docs/bausteine/backup.md)
- [Coolify](docs/bausteine/coolify.md) (z. B. für Digitalmacher OS)
- [Monitoring](docs/bausteine/monitoring.md)

## Getestet

Getestet mit Ansible 14 (ansible-core 2.21) gegen **Ubuntu 24.04 LTS** in
einem Container mit systemd:

- Bootstrap, Absicherung mit allen Bausteinen, zweiter Lauf ohne Änderungen,
  Audit, jeweils mit sudo mit Passwort und ohne.
- sudo verlangt im Standardmodus das Passwort und lehnt ein falsches ab.
- Von außen: root- und Passwort-Login abgewiesen, Notfall-User kommt rein
  und hat sudo, Container-Port ohne Freigabe blockiert.
- Übernahme eines gewachsenen Servers (weiterer User mit Schlüssel, Dienst
  auf dem Host, Docker aus `docker.io` mit eigener `daemon.json`): Die
  Bestandsaufnahme findet alles, `site.yml` bricht ab, statt den User
  auszusperren oder den Dienst abzuschneiden, und nach den Entscheidungen
  im Inventar laufen User, Dienst, Container und `daemon.json` weiter.
- Backup mit PostgreSQL-Dump, Restore-Test mit Prüfung des zurückgeholten
  Datensatzes, Fehlerfall (Datenbank weg: Backup bricht ab, Meldung geht raus).
- Trivy: Erstlauf, kein Alarm ohne neue Funde, Alarm bei neuen Funden.
- Alloy liefert Journal- und Container-Logs an ein Test-Loki.

Nicht getestet: Ubuntu 26.04 (die Rolle `base` berücksichtigt den dortigen
Zeitdienst chrony, ist aber nicht dagegen gelaufen), Backup über SSH zu
einem echten Ziel (getestet mit lokalem Repository), Zustellung an ntfy,
`backup_healthcheck_url`. Andere Distributionen werden von `site.yml`
abgewiesen, solange du nicht `-e allow_unsupported_os=true` setzt.

## Lizenz

MIT, siehe [LICENSE](LICENSE).

## Haftung

Das Paket ist ein Startpunkt, kein geprüftes Sicherheitsprodukt. Lies, was
die Rollen tun, bevor du sie gegen einen Server mit echten Daten laufen
lässt, und teste neue Einstellungen zuerst an einem Wegwerf-Server.
