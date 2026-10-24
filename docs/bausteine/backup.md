# Baustein: Backup

**Regel: Kein Dienst und keine Daten ohne Backup und ohne einen
dokumentierten Restore-Test.** Ein Dienst gilt erst als umgesetzt, wenn
beides in `docs/umgebung.md` steht. Ohne Backup ist jede andere Absicherung
nur halb so viel wert: Ransomware, ein Bedienfehler oder ein toter Server
löschen sonst alles.

Umgesetzt als Rolle `backup` mit borgmatic (Borg), Schalter `backup_enabled`.

## Entscheidungen

### Werkzeug
| Werkzeug | Stärken |
|---|---|
| borgmatic (Borg) | Deduplizierung, Verschlüsselung, Hooks für Dumps und Meldungen, append-only-Modus, in Ubuntu als Paket |
| restic (+ resticprofile) | Viele Ziele direkt (S3, B2, SFTP, REST), einzelne Binary |

Die Rolle nutzt borgmatic aus den Ubuntu-Paketen (24.04: borgmatic 1.8.3,
Borg 1.2.8, getestet). Ist dein Ziel nur S3-kompatibel, ist restic die
bessere Wahl; dann die Rolle nach demselben Muster umbauen.

### Ziel
- Ein anderer Anbieter oder Standort als der Server. Bewährt: Hetzner
  Storage Box (Borg über SSH auf Port 23), ein eigener Backup-Server, ein
  NAS im Büro.
- Ein lokaler Pfad auf demselben Server ist kein Backup.

### Grundsätze
- **Verschlüsselt auf dem Server** (`repokey-blake2`), bevor die Daten ihn
  verlassen.
- **Passphrase und Schlüssel außerhalb des Servers aufbewahren.** Die
  Passphrase steht verschlüsselt im Inventar (`vault_backup_passphrase`) und
  zusätzlich im Passwort-Manager. Den Repository-Schlüssel einmal exportieren
  und ebenfalls dort ablegen:
  `sudo borgmatic key export` (bzw. `borg key export <repo>`). Ohne beides
  ist das Backup wertlos, wenn der Server weg ist.
- **Datenbanken als Dump**, nie als Kopie der Datenbank-Dateien im
  laufenden Betrieb. Die Rolle macht das für PostgreSQL in Docker
  (`backup_postgres_dumps`), mit `pipefail`, damit ein gescheiterter Dump das
  Backup abbricht statt einen leeren Dump zu sichern.
- **Schutz vor Löschung:** Ein Angreifer mit root auf dem Server darf die
  Backups nicht löschen können.
  - Eigener Backup-Server: im `authorized_keys` des Ziels den Schlüssel des
    Servers einschränken:
    `command="borg serve --append-only --restrict-to-path /srv/borg/<server>",restrict ssh-ed25519 AAAA...`
    Dann kann der Server nur hinzufügen. Aufräumen (`prune`) läuft dann
    vom Backup-Server selbst oder mit einem zweiten, nicht auf dem Server
    liegenden Schlüssel.
  - Hetzner Storage Box: kennt keine erzwungenen Befehle; stattdessen
    automatische Snapshots der Storage Box einschalten, die der Server nicht
    verwalten kann.
- **Aufbewahrung:** Standard 7 täglich, 4 wöchentlich, 6 monatlich. Bei
  personenbezogenen Daten mit den Löschpflichten abgleichen.
- **Zeitpunkt:** 00:30, vor den automatischen Updates und einem möglichen
  Neustart.

### Was gesichert wird
- Standard: `/etc`, `/opt/stacks` (Compose-Dateien, `.env`, Traefiks
  `acme.json`) und die Datenbank-Dumps.
- Docker-Volumes mit Nutzdaten zusätzlich in `backup_source_directories`
  (`/var/lib/docker/volumes/<name>/_data`), bei Datenbanken aber nur den Dump.
- Nicht: Caches, Container-Images, `/var/lib/docker` als Ganzes.

## Einrichten

1. Ziel anlegen (Storage Box, Backup-Server).
2. Im Inventar setzen:
   ```yaml
   backup_enabled: true
   backup_repository: "ssh://u123456@u123456.your-storagebox.de:23/./backups/{{ inventory_hostname }}"
   backup_passphrase: "{{ vault_backup_passphrase }}"
   backup_postgres_dumps:
     - { container: nextcloud-postgres, user: nextcloud, database: nextcloud }
   backup_healthcheck_url: "https://hc-ping.com/<uuid>"
   ```
   `vault_backup_passphrase` (mindestens 20 Zeichen, z. B.
   `openssl rand -base64 32`) in die verschlüsselte `vault.yml` eintragen.
3. `ansible-playbook playbooks/site.yml -l <server> --tags backup`. Beim
   ersten Lauf zeigt die Rolle den öffentlichen Backup-Schlüssel. Beim Ziel
   eintragen (Storage Box: `install-ssh-key`, eigener Server: mit
   append-only, siehe oben), dann erneut ausrollen. Erst dann wird das
   Repository angelegt.
4. Schlüssel exportieren und mit der Passphrase im Passwort-Manager ablegen.
5. Erstes Backup: `sudo systemctl start backup.service`, dann
   `journalctl -u backup`.
6. Restore-Test (unten) und Eintrag in `docs/umgebung.md`.

## Benachrichtigung
- **Bei Fehlschlag:** `server-notify` an `notify_url` (z. B. ntfy), immer
  auch ins Journal (`journalctl -t server-notify`).
- **Bei Ausbleiben:** Ein Backup, das gar nicht mehr startet (Timer kaputt,
  Server aus), meldet keinen Fehler. `backup_healthcheck_url` (Format von
  healthchecks.io) wird von borgmatic bei Start, Erfolg und Fehler angepingt;
  der Dienst schlägt Alarm, wenn das Signal ausbleibt.
- `playbooks/audit.yml` prüft, ob das letzte erfolgreiche Backup jünger als
  `backup_max_age_hours` (Betriebsziel 26 h) ist.

## Restore-Test

Ein Backup ist erst ein Backup, wenn eine Wiederherstellung geklappt hat.

**Automatischer Teil** (`playbooks/restore-test.yml`): holt das neueste
Archiv zurück, prüft, dass die Datenbank-Dumps vollständige, nicht leere
gzip-Dateien sind, und schreibt das Ergebnis nach
`/var/log/restore-tests.log`. `audit.yml` zeigt den letzten Eintrag.

**Vollständiger Test**, nach der Einrichtung und dann mindestens
vierteljährlich, am besten auf einem Test-Server:

- [ ] Archiv zurückholen (`restore-test.yml -e restore_cleanup=false`
      oder `borgmatic extract --archive latest --destination <dir>`)
- [ ] Dump in eine frische Datenbank einspielen:
      `docker run -d --name restore-db -e POSTGRES_PASSWORD=x postgres:<gleiche Version>`,
      dann `gzip -dc <dump> | docker exec -i restore-db psql -U postgres`
- [ ] Stichprobe: ein Datensatz, den du kennst, ist da (z. B. letzter
      Eintrag vor dem Backup)
- [ ] Dienst mit den zurückgeholten Dateien starten und im Browser prüfen
- [ ] Dauer messen und mit Datum in `docs/umgebung.md` eintragen. Eine
      Wiederherstellungszeit gilt erst als belegt, wenn sie gemessen wurde.
- [ ] Test-Datenbank und zurückgeholte Dateien löschen

Zusätzlich vierteljährlich `sudo borgmatic check --only data` (liest das
ganze Repository, dauert lange).

## Fallen
- **Passphrase im Inventar ändern** sperrt die Backups aus, solange das
  Repository noch die alte hat. Reihenfolge: erst `borg key change-passphrase`
  am Repository, dann das Inventar.
- **Befehle in borgmatic-Hooks:** Werte wie `{error}` als einfache Argumente
  an ein Skript geben, nie in selbst gebautes JSON (`curl -d '{...}'`).
  borgmatic setzt Anführungszeichen ein, das JSON bricht, und die
  Fehlermeldung verschwindet still. In der Praxis blieben so fünf Tage
  gescheiterter Backups unbemerkt.
- **YAML in der borgmatic-Konfiguration:** Ein Befehl mit `": "` darin muss
  in Anführungszeichen stehen. `borgmatic config validate` findet das; die
  Rolle ruft es bei jedem Lauf auf.
