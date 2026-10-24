# Was abgesichert wird und warum

Jede Maßnahme mit: was sie tut, warum, wie du sie prüfst und wo du sie
änderst. Die Reihenfolge entspricht `playbooks/site.yml`.

## Admin-User und SSH-Schlüssel

**Rolle:** `admin_user`

- Ein persönlicher oder gemeinsamer Admin-User statt root. Root bleibt als
  Konto bestehen, ist aber per SSH nicht erreichbar.
- Der User hat kein Passwort. Login geht nur per Schlüssel, sudo ohne
  Passwort.
- `authorized_keys` wird **exakt** aus `admin_ssh_keys` erzeugt. Ein Schlüssel,
  den jemand von Hand eingetragen hat, ist beim nächsten Lauf weg. Damit ist
  das Inventar die einzige Wahrheit darüber, wer Zugang hat.
- `authorized_keys` von root wird geleert (`admin_purge_root_keys`), damit
  kein vergessener Provider-Schlüssel liegen bleibt.

**Warum passwortloses sudo?** Ein Angreifer, der deinen SSH-Schlüssel hat,
hat in der Praxis auch dein Terminal und damit das sudo-Passwort. Das
Passwort schützt wenig. Vor allem gibt es keins: Ein User ohne Passwort, dem
sudo eines abverlangt, kommt nie an root, weder Ansible noch du im Notfall.
Deshalb ist das bewusst keine Einstellung. Wer sudo mit Passwort will, muss
die Rolle umbauen (Passwort verschlüsselt im Inventar, Ansible mit
`--ask-become-pass`) und das vorher an einem Testserver prüfen.

**Prüfen:** `audit.yml` listet alle `authorized_keys`-Dateien auf dem Server,
die außer der des Admin-Users Schlüssel enthalten.

## SSH

**Rolle:** `ssh_hardening`, Datei `/etc/ssh/sshd_config.d/00-hardening.conf`

| Einstellung | Wirkung |
|---|---|
| `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `AuthenticationMethods publickey` | Nur Schlüssel. Passwort-Raten ist damit wirkungslos. |
| `PermitRootLogin no` | Kein direkter root-Login. |
| `AllowUsers ops` | Nur gelistete User, auch wenn ein anderer User einen Schlüssel hat. |
| `X11Forwarding no`, `AllowTcpForwarding no`, `AllowAgentForwarding no`, `PermitTunnel no` | Der Server wird kein Sprungbrett ins interne Netz. |
| `LoginGraceTime 30`, `ClientAliveInterval 300`, `ClientAliveCountMax 2` | Halb offene Logins und tote Sitzungen werden beendet. |

**Warum `00-` im Dateinamen?** sshd nimmt pro Option den **ersten**
gefundenen Wert, und Drop-ins werden alphabetisch gelesen. Cloud-Images legen
`50-cloud-init.conf` an, manchmal mit `PasswordAuthentication yes`. Ein
Drop-in namens `99-hardening.conf` würde verlieren, obwohl es "zuletzt"
gelesen wird. Die Rolle entfernt die Cloud-Init-Dateien zusätzlich.

**Warum bleibt Port 22?** Ein anderer Port senkt nur das Rauschen im Log und
hält keinen gezielten Angreifer auf. Er bringt dafür Fallen mit (auf Ubuntu
24.04 startet sshd per Socket-Aktivierung, der Port steckt dann in einer
systemd-Unit). Schlüssel-Login plus fail2ban ist die eigentliche Absicherung.

**VS Code Remote-SSH oder Datenbank-Tunnel?** Braucht
`ssh_allow_tcp_forwarding: true`.

**Prüfen:** `sudo sshd -T | grep -E 'passwordauth|permitroot|allowusers'`
zeigt die effektive Konfiguration nach allen Drop-ins. `audit.yml` prüft das.

## Firewall (UFW)

**Rolle:** `firewall`

- Eingehend alles verboten, ausgehend alles erlaubt.
- Offen: SSH (22/tcp), dazu `firewall_open_ports`.
- `trusted_networks` dürfen auf alle Ports.
- Für Sonderfälle `firewall_extra_rules`, z. B. ein Port nur aus einem Netz.

SSH wird freigegeben, **bevor** UFW mit "deny" eingeschaltet wird. In
umgekehrter Reihenfolge würde der Lauf seine eigene Verbindung kappen.

**Prüfen:** `sudo ufw status verbose`. Von außen:
`nc -zv -w 3 <ip> <port>` für einen Port, der zu sein soll.

## Docker und die Firewall

**Rollen:** `docker`, `docker_firewall`, aktiv mit `docker_enabled: true`

Das wichtigste Wissen in diesem Paket: **Docker umgeht UFW.** Ein Container
mit `ports: ["8080:80"]` ist aus dem ganzen Internet erreichbar, egal was
`ufw status` anzeigt. Docker schreibt eigene iptables-Regeln, die vor UFW
greifen.

Zwei Schutzschichten:

1. **Ports an eine Adresse binden.** `"127.0.0.1:8080:80"` ist nur vom Server
   selbst erreichbar, z. B. für einen Reverse Proxy auf dem Host. Das ist die
   wichtigste Regel. `audit.yml` warnt bei jedem Container, der auf allen
   Adressen lauscht.
2. **DOCKER-USER-Chain.** Docker sieht diese Chain genau dafür vor. Die Rolle
   `docker_firewall` füllt sie: Antworten, Verkehr aus Containern (erkannt an
   den Docker-Schnittstellen `docker0` und `br-*`, nicht am Absender) und
   `trusted_networks` dürfen durch, außerdem die Ports in
   `docker_firewall_public_ports`. Alles andere wird protokolliert und im
   Enforce-Modus verworfen.

Wichtig bei `docker_firewall_public_ports`: gemeint ist der Port **im
Container**. `"8443:443"` braucht dort `443`. Docker hat die Zieladresse
schon umgeschrieben, wenn die Chain greift. Die Liste ist standardmäßig
leer: ohne Webserver ist kein Container-Port öffentlich. Mit Traefik dort
80 und 443 eintragen.

Die Rolle prüft die Einträge vorher. Das Skript läuft nach jedem Start von
Docker; ein kaputtes Netz in `trusted_networks` würde sonst Docker selbst
als fehlgeschlagen markieren und alle Container anhalten.

**Einführung in zwei Schritten.** Standard ist `docker_firewall_log_only: true`:
nichts wird geblockt, nur protokolliert. Ein paar Tage beobachten:

```bash
sudo journalctl -k | grep docker-fw-deny
```

Jede Zeile ist ein Paket, das im Enforce-Modus verworfen würde. Ist nichts
Legitimes mehr dabei, `docker_firewall_log_only: false` setzen und
`site.yml --tags docker_firewall` ausführen.

Ein Neustart von Docker leert die Chain. Ein systemd-Drop-in für
`docker.service` setzt sie danach sofort wieder.

**Weitere Docker-Einstellungen** (`/etc/docker/daemon.json`):

- `live-restore`: Container laufen weiter, wenn Docker selbst neu startet
  (z. B. bei einem Update von docker-ce). Damit das auch für Stacks unter
  `compose@` gilt, hängt die Unit per `Wants=` an Docker, nicht per
  `Requires=`; Requires würde den Stack bei jedem Docker-Neustart stoppen.
- Log-Begrenzung 3 x 10 MB pro Container. Ohne Begrenzung füllen Logs
  irgendwann die Platte.
- `default-address-pools` 172.20.0.0/14: Docker weicht sonst nach 15 Netzen
  auf 192.168.0.0/16 aus. Das kollidiert mit Heim- und Büronetzen, die
  Container erreichen gleich adressierte Geräte dann nicht mehr.

**Compose-Stacks beim Boot:** `systemctl enable --now compose@<ordner>`
startet `/opt/stacks/<ordner>` beim Boot mit `docker compose up --wait`.
Dockers eigene restart-Policy startet alle Container gleichzeitig und
ignoriert `depends_on`; Dienste, die beim Start ihre Datenbank brauchen,
scheitern dann.

**Getestet:** Ausgehender Verkehr aus Containern im Enforce-Modus, Chain
nach Docker-Neustart wieder gefüllt, öffentlicher Port erreichbar, nicht
freigegebener Port von fremder Quelle blockiert.

## fail2ban

**Rolle:** `fail2ban`

- Jail `sshd`: 5 Fehlversuche in 10 Minuten sperren die IP für 1 Stunde.
- Jail `recidive` (aus, `fail2ban_recidive_enabled`): wer an einem Tag
  fünfmal gesperrt wurde, ist eine Woche auf **allen Ports** gesperrt. Nur
  einschalten, wenn deine eigenen Netze in `trusted_networks` stehen.
- `trusted_networks` und `fail2ban_ignoreip` werden nie gesperrt.

Mit Schlüssel-Login kann niemand dein Passwort erraten. fail2ban hält trotzdem
das Log sauber und bremst Scanner. **Achtung Selbst-Sperre:** Jeder Schlüssel,
den dein SSH-Agent anbietet und der abgelehnt wird, zählt als Fehlversuch.
Mit vielen Schlüsseln im Agent sperrst du dich selbst aus. Lösung siehe
[Betrieb](04-betrieb.md#ausgesperrt).

**Prüfen:** `sudo fail2ban-client status sshd`

## Kernel-Parameter (sysctl)

**Rolle:** `sysctl_hardening`, Datei `/etc/sysctl.d/90-hardening.conf`

Die Werte und Quellen (CIS Benchmark, Kernel Self Protection Project) stehen
als Kommentar in der Datei, ebenso, was bewusst **nicht** gesetzt ist, weil es
Docker, VPNs oder Debugging bricht. Kurz:

- Netzwerk: keine ICMP-Redirects, kein Source-Routing, SYN-Cookies,
  verdächtige Pakete protokollieren.
- Kernel: Kernel-Adressen und Kernel-Log nur für root, kein eBPF für normale
  User, ptrace nur auf eigene Kindprozesse, Schutz vor Symlink-Tricks.

**Prüfen:** `sysctl kernel.kptr_restrict net.ipv4.conf.all.accept_redirects`

## Automatische Updates

**Rolle:** `unattended_upgrades`

- Jede Nacht um 02:00 (plus bis zu 30 Minuten Zufall) werden
  Sicherheitsupdates installiert.
- Nur Sicherheitsquellen. Docker, Datenbanken aus Fremdquellen und alles
  andere aktualisierst du kontrolliert mit `playbooks/update.yml`.
- Kernel-Updates wirken erst nach einem Neustart. Entweder
  `unattended_upgrades_automatic_reboot: true` (Neustart um 03:30, wenn nötig)
  oder regelmäßig `update.yml`. `audit.yml` meldet, wenn ein Neustart
  aussteht.

## Zeit

**Rolle:** `base`

Zeitsynchronisation wird eingeschaltet, die Zeitzone gesetzt. Eine falsche
Uhr bricht TLS-Zertifikate, Zwei-Faktor-Codes und die Auswertung von Logs.
`audit.yml` prüft, dass die Uhr synchron ist.

## Optionale Rollen

Eigene Bausteine mit Schalter, beschrieben in `docs/bausteine/`:

- Notfall-User `emergency` (`zugang.md`)
- Schwachstellen-Scan mit Trivy, an mit Docker (`trivy.md`)
- Backup mit borgmatic und Restore-Test (`backup.md`), Pflicht mit Daten
- Agenten für Logs und Metriken (`logging-metriken.md`)

## Was dieses Paket nicht abdeckt

Bewusst offen gelassen, weil es von deiner Umgebung abhängt. Das
Onboarding (`/onboarding`) baut es bei Bedarf mit dir, die Entscheidungen
stehen in `docs/bausteine/`:

- Reverse Proxy mit TLS (`traefik.md`)
- CrowdSec als Ersatz oder Ergänzung zu fail2ban (`crowdsec.md`)
- VPN-Zugang statt offenem SSH (`zugang.md`)
- Monitoring von außen und Alarmierung (`monitoring.md`)
- Der zentrale Loki/Prometheus/Grafana-Server (`logging-metriken.md`)
- auditd (Protokoll aller Befehle für die Forensik)
