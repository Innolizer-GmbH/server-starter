# Baustein: Coolify

[Coolify](https://coolify.io) ist eine selbst gehostete Plattform, die Apps,
Datenbanken und Dienste als Docker-Container ausrollt (z. B. für
Digitalmacher OS). Dieses Repo installiert Coolify nicht, sondern sichert den
Server so ab, dass Coolify darauf arbeiten kann, ohne die Grundabsicherung
aufzuweichen.

Voraussetzung: Grundabsicherung mit `docker_enabled: true`.

## Was `coolify_enabled: true` ändert

| Bereich | Ohne Coolify | Mit `coolify_enabled: true` |
|---|---|---|
| root per SSH | nie | nur aus Coolifys Docker-Netz `coolify`, nur per Schlüssel |
| `/root/.ssh/authorized_keys` | wird geleert (`admin_purge_root_keys`) | bleibt stehen (Coolifys Schlüssel), Audit warnt ab zwei Schlüsseln |
| Öffentliche Container-Ports | `docker_firewall_public_ports` | zusätzlich Host-Port 80/tcp, 443/tcp, 443/udp (Coolify-Proxy) |
| Coolify-Dashboard (8000), Terminal (6001, 6002) | - | zu, nur aus `trusted_networks` erreichbar |
| fail2ban | `trusted_networks`, `fail2ban_ignoreip` | zusätzlich die Netze des Docker-Netzes `coolify` in `ignoreip` |
| Audit | root von außen verboten | zusätzlich: root aus dem Coolify-Container nur per Schlüssel, Netz `coolify` in `ignoreip` |

Coolify verwaltet auch den eigenen Server ("localhost") per SSH als root aus
seinem Container heraus. Die Rolle `ssh_hardening` erlaubt das genau für die
Netze des Docker-Netzes `coolify`, und zwar doppelt: `root@<netz>` in
`AllowUsers` und `PermitRootLogin prohibit-password` in einem
`Match Address`-Block. Von jeder anderen Adresse bleibt root verboten.

Die Netze liest die Rolle auf dem Server aus (`docker network inspect
coolify`). Gibt es das Netz noch nicht, bleibt root verboten. Bewusst kein
Ersatz wie der ganze Docker-Adressbereich: Darin lägen auch die Netze aller
Apps. Nur wenn die Erkennung nicht passt: `ssh_coolify_root_sources` im
Inventar setzen, so eng wie möglich. Das Audit meldet, wenn die Freigabe
weiter reicht als das Netz `coolify`.

Dieselben Netze trägt die Rolle `fail2ban` in `ignoreip` ein. Sonst bannt
fail2ban den Coolify-Container nach den Fehlversuchen direkt nach der
Installation, und Coolify meldet nur "Connection refused". Ausgenommen ist
damit nur das Netz, aus dem root ohnehin per Schlüssel darf; raten lässt
sich ein Schlüssel auch ohne Bann nicht. Die Rolle läuft deshalb auch bei
`--tags ssh`.

Schutz vor Aussperren: Ist Coolify installiert (`/data/coolify/source`
existiert) und `coolify_enabled` nicht gesetzt, bricht `site.yml` vor der
ersten Rolle ab. Sonst würde `admin_user` Coolifys Schlüssel löschen und
`ssh_hardening` root abweisen. `site.yml` bricht ab, wenn
`coolify_enabled` ohne `docker_enabled` oder ohne `docker_firewall_enabled`
gesetzt ist: Ohne Docker-Firewall wären Dashboard und Terminal an UFW vorbei
öffentlich.

## Entscheidungen

### Reihenfolge auf einem neuen Server
1. Im Inventar für den Server:
   ```yaml
   docker_enabled: true
   coolify_enabled: true
   docker_firewall_log_only: false
   trusted_networks: ["198.51.100.7/32"]   # Admin-IP oder VPN, für das Dashboard
   ```
2. `bootstrap.yml`, dann `site.yml` wie in `docs/02-erster-server.md`.
   Docker kommt damit aus dem offiziellen Repository, mit Log-Begrenzung
   und dem Adressbereich aus `docker_address_pools`. root bleibt noch
   verboten, weil es das Netz `coolify` noch nicht gibt.
3. Coolify nach der offiziellen Anleitung installieren
   (https://coolify.io/docs/start-with-self-hosted). Das Skript
   installiert Docker nur, wenn es fehlt, und lässt einen schon gesetzten
   Adressbereich in `/etc/docker/daemon.json` stehen.
4. `ansible-playbook playbooks/site.yml -l <server> --tags ssh` erneut. Jetzt
   gibt es das Netz `coolify`, root darf sich genau von dort anmelden, und
   fail2ban bannt dieses Netz nicht mehr. Der Lauf braucht das sudo-Passwort
   genau wie der erste: Wer `admin_password` nicht im Vault hat, sondern per
   `-e @datei` übergibt, muss das hier wieder tun. Sonst bricht `admin_user`
   mit "es gibt kein admin_password" ab (ohne etwas zu ändern); ohne
   Passwort käme Ansible ohnehin nicht an sudo.
5. In Coolify den Server "localhost" validieren. Schlägt das fehl, zuerst
   fail2ban prüfen: Coolify versucht sich gleich nach der Installation als
   root anzumelden, als das noch verboten war, und bannt sich dabei oft
   selbst ("Server is not reachable", "Connection refused").
   ```bash
   sudo fail2ban-client status sshd                # IP des Containers coolify gebannt?
   sudo fail2ban-client set sshd unbanip <IP>      # falls ja
   sudo fail2ban-client get sshd ignoreip          # muss das Netz coolify enthalten
   ```
   Schritt 4 hebt einen solchen Bann beim Neustart von fail2ban schon auf;
   steht das Netz nicht in `ignoreip`, lief Schritt 4 vor der Installation
   von Coolify. Danach
   `sshd -T -C user=root,host=coolify,addr=<IP des Containers coolify>`: muss
   `permitrootlogin without-password` (oder `prohibit-password`) zeigen.

### Bestehender Server mit Coolify
Wie jeder laufende Server: erst `/server-review`, dann Rolle für Rolle.
Besonderheiten:
- Ein vorhandenes `/etc/ssh/sshd_config.d/00-coolify.conf` (z. B. aus einem
  Einrichtungsskript) entfernt die Rolle; die Freigabe steht danach in
  `00-hardening.conf`. Das Skript, das es angelegt hat, darf es nicht
  wieder anlegen.
- `root` gehört nicht in `ssh_allow_users_extra`; die Freigabe kommt aus
  `coolify_enabled` und ist auf das Coolify-Netz beschränkt.
- Hat Coolify Docker selbst installiert, nutzt Docker meist `10.0.0.0/8`.
  Die Rolle `docker` setzt `docker_address_pools`; das gilt nur für neue
  Netze, startet Docker aber neu: Wartungsfenster einplanen.

### Dashboard erreichen
Das Dashboard (Port 8000 auf dem Host, 8080 im Container) und das Terminal
(6001, 6002) sind nur aus `trusted_networks` erreichbar. Alternativen:
- Dashboard über eine eigene Domain hinter dem Coolify-Proxy (Einstellung in
  Coolify). Die Coolify-Doku empfiehlt, 8000, 6001 und 6002 dann zu
  schließen; hier sind sie ohnehin zu.
- Zusätzlich an `127.0.0.1` binden, mit `/data/coolify/source/docker-compose.custom.yml`
  nach https://coolify.io/docs/knowledge-base/server/firewall. Für einen
  SSH-Tunnel braucht es dann `ssh_allow_tcp_forwarding: true`.

### Apps nicht ins Netz `coolify`
Im Netz `coolify` hängen Coolify selbst, seine Datenbank (`coolify-db`) und
Redis (`coolify-redis`). Eine App im selben Netz erreicht diese direkt und
kann sich per SSH an den Host wenden, aus genau dem Netz, aus dem root
erlaubt ist. Deshalb Apps in eigene Netze ausrollen (in Coolify: eigene
"Destination" pro Projekt oder Umgebung). Prüfen:
```bash
docker network inspect coolify --format '{{range .Containers}}{{.Name}} {{end}}'
```
Darin sollten nur Coolify-eigene Container und der Proxy stehen.

### Ports von Apps
Apps veröffentlichen keine Ports (`ports:`), sondern laufen über den
Coolify-Proxy. Die Freigabe für den Proxy prüft den Port auf dem Host
(`origin: true` in `docker_firewall_coolify_ports`), nicht den im Container:
Eine App mit `ports: "8081:80"` bleibt zu. Anders bei
`docker_firewall_public_ports`: Dort zählt der Port im Container.

### Updates von Coolify
Coolify aktualisiert sich standardmäßig selbst und holt dabei neue Images.
Das widerspricht der Regel "Images auf exakte Version festlegen" in diesem
Repo, ist aber Coolifys Betriebsmodell. Entscheidung in `docs/umgebung.md`
festhalten (automatisch oder von Hand in Coolify). Trivy scannt die
Coolify-Images mit.

## Backup

Harte Regel wie für jeden Dienst: fertig erst mit Backup und Restore-Test.

- **Coolify selbst:** `/data/coolify` in `backup_source_directories`. Darin
  liegt `/data/coolify/source/.env` mit dem `APP_KEY`, mit dem Coolify Werte
  in seiner Datenbank verschlüsselt. Laut Coolify-Doku braucht man diese
  Datei, um Coolify aus einem Backup wiederherzustellen. Außerdem die
  SSH-Schlüssel unter `/data/coolify/ssh`.
- **Coolify-Datenbank:**
  ```yaml
  backup_postgres_dumps:
    - { container: coolify-db, user: <DB_USERNAME>, database: coolify }
  ```
  `DB_USERNAME` mit `sudo grep '^DB_USERNAME=' /data/coolify/source/.env`
  ablesen (kein Secret). Die `.env` nie per `source` laden.
- **Apps:** Datenbanken pro Container in `backup_postgres_dumps` oder
  Coolifys eigene geplante Datenbank-Backups; Datei-Volumes über ihren Pfad
  unter `/var/lib/docker/volumes/` in `backup_source_directories`.

## Fallen

- `docker_firewall_log_only: true` (Standard) blockt nichts. Bis
  `false` gesetzt ist, sind Dashboard und Terminal öffentlich.
- IPv6: Hat der Server eine öffentliche IPv6-Adresse, gilt alles oben auch
  dort. Von außen über IPv6 prüfen, nicht nur über IPv4.
- Ein Einrichtungsskript, das `00-coolify.conf` neu schreibt, und
  `site.yml`, das es entfernt, arbeiten gegeneinander. Eines von beiden
  muss es lassen.

## Prüfen (von außen)

```bash
ansible-playbook playbooks/audit.yml -l <server>    # root nur für Coolify
nc -zv <server> 8000        # muss scheitern (außer aus trusted_networks)
ssh root@<server> true      # muss scheitern
curl -sI https://<app-domain>/   # App über den Proxy erreichbar
```
