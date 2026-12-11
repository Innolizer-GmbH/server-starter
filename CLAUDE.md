# Claude-Anweisungen - Server-Baseline

Ansible-Repo zur Grundabsicherung von Ubuntu-Servern. Wird von Menschen und
Agenten gleichermaßen gepflegt. Regeln hier müssen auf jedem Rechner gelten:
keine persönlichen Pfade, keine Annahmen über einen bestimmten Laptop.

Einstieg für Menschen: `README.md`, Hintergründe in `docs/`.

## Zuerst lesen

- `docs/umgebung.md` beschreibt, wofür dieses Repo eingesetzt wird und welche
  Entscheidungen getroffen wurden. Vor jeder Änderung lesen. Ist sie noch
  leer, der Person den Onboarding-Workflow `/onboarding` vorschlagen, statt
  die Umgebung zu erraten.
- Soll ein Baustein dazukommen (Traefik, CrowdSec, VPN, Backup, Monitoring,
  ein Dienst), zuerst `docs/bausteine/<baustein>.md` lesen. Die Entscheidungen
  dort gelten, solange die Person nichts anderes beschließt; Abweichungen mit
  Begründung in `docs/umgebung.md` festhalten.
- Nach jeder umgesetzten Änderung `docs/umgebung.md` nachziehen.
- **Server, die schon laufen, nie wie frische Server behandeln.** Erst
  `/server-review` (Bestandsaufnahme mit `playbooks/discover.yml`, ändert
  nichts), dann Rolle für Rolle. Der Bericht liegt in `docs/server/<name>.md`.

## Oberste Regel: nie aussperren

Jede Änderung an SSH, Firewall, fail2ban oder Usern kann den Zugang zum
Server kosten. Deshalb:

- Vor Änderungen an diesen Rollen den Lauf mit `--check --diff` zeigen und den
  User bestätigen lassen.
- Den User darauf hinweisen, eine zweite SSH-Sitzung offen zu halten, bis ein
  neuer Login getestet ist.
- Neue Lockout-Gefahren nicht nur dokumentieren, sondern per `assert` im Code
  abfangen. Beispiele, die es schon gibt: `admin_ssh_keys` wird auf
  vollständige Schlüssel geprüft, `ssh_allow_users` muss `ansible_user`
  enthalten, SSH wird in UFW freigegeben, bevor UFW mit "deny" startet,
  `ssh_hardening` bricht ab, wenn ein User mit Schlüssel nicht in
  `ssh_allow_users` steht oder Coolify installiert ist, aber
  `coolify_enabled` fehlt, und `firewall` bricht ab, wenn beim ersten
  Einschalten ein öffentlich lauschender Dienst abgeschnitten würde.
- Bricht eine dieser Prüfungen ab, ist das eine offene Entscheidung für die
  Person, kein Fehler, den du umgehst. Nie `ssh_lockout_ok_users` oder
  `firewall_close_ok_ports` setzen, ohne dass die Person es ausdrücklich will.
- Einzige Ausnahme vom root-Verbot: `coolify_enabled` erlaubt root per
  Schlüssel aus Coolifys Docker-Netz. Nie `root` in `ssh_allow_users_extra`
  eintragen und nie `PermitRootLogin` anders lockern
  (`docs/bausteine/coolify.md`).
- Nie einen Schlüssel direkt auf dem Server in `authorized_keys` eintragen.
  Schlüssel gehören in `admin_ssh_keys` im Inventar; die Rolle überschreibt
  die Datei bei jedem Lauf.
- "Permission denied (publickey)" auf einem gesunden Server heißt: kein
  angebotener Schlüssel passt, oder der Agent bietet so viele an, dass sshd
  nach `MaxAuthTries` abbricht. Ein fail2ban-Bann sieht anders aus:
  "Connection refused" oder Timeout. Nie mit Passwort-Login oder root-Login
  "reparieren".

## Kein Dienst ohne Backup

Harte Regel: Ein Dienst mit Daten gilt erst als fertig, wenn seine Daten
im Backup sind (`backup_source_directories`, `backup_postgres_dumps`), ein
Backup gelaufen ist und ein Restore-Test (`playbooks/restore-test.yml`, für
den vollständigen Test die Checkliste in `docs/bausteine/backup.md`) mit
Datum in `docs/umgebung.md` steht. Will die Person das verschieben, als
offenen Punkt mit Datum eintragen, nie stillschweigend weglassen.

## Nicht raten, nachsehen

- Paketnamen, Image-Tags, Konfigurationsoptionen und API-Felder nicht aus dem
  Gedächtnis schreiben. In der Doku des Projekts nachsehen (context7, Upstream-
  Repo, `man`), bei Container-Images `:latest` ziehen, das Label
  `org.opencontainers.image.version` lesen und genau diese Version festschreiben.
- Grenzwerte (Bannzeiten, sysctl-Werte, Limits) brauchen eine Quelle im
  Kommentar. Ein erfundener Wert sieht genauso überzeugend aus wie ein
  belegter.
- Wenn etwas scheitert: zuerst die Stelle lesen, die den Grund nennt
  (Ansible-Fehlermeldung, `journalctl -u <dienst>`, `sshd -T`), dann
  Hypothesen bilden.

## Grün ist nicht fertig

Ein erfolgreicher Ansible-Lauf beweist nur, dass Ansible fertig ist.

- Nach Änderungen `ansible-playbook playbooks/audit.yml` ausführen.
- Sicherheitsziele von außen prüfen: root-Login muss scheitern, ein nicht
  freigegebener Port muss zu sein (z. B. `nc -zv <ip> <port>` von einem
  anderen Netz).
- Ein zweiter `site.yml`-Lauf muss `changed=0` melden. Sonst ist eine Rolle
  nicht idempotent.

## Konventionen

- Jede Einstellung ist eine Variable mit Default und Erklärung in
  `roles/<rolle>/defaults/main.yml`. Werte pro Umgebung kommen ins Inventar
  (`inventory/group_vars/`, `inventory/host_vars/`), nie in die Rolle.
- Rollen sind idempotent. `command`/`shell` nur mit `changed_when` und
  `creates`/`removes`, wo möglich.
- Dateien auf dem Server per `template` mit `{{ ansible_managed }}` im Kopf.
  `ansible_managed` gibt es nur in Templates, nicht in `copy: content:`.
- Konfiguration als Drop-in (`*.d/`), nicht durch Editieren der Hauptdatei.
  Bei sshd gewinnt der ERSTE Wert pro Option, daher heißt unser Drop-in `00-`.
- Neue Rolle: in `playbooks/site.yml` mit Tag und `when`-Schalter eintragen,
  Prüfung in `playbooks/audit.yml` ergänzen, Abschnitt in `docs/03-absicherung.md`.
- Vor dem Commit: `ansible-lint`, `ansible-playbook --syntax-check playbooks/*.yml`
  und bei Änderungen an Rollen `tests/run.sh` und `tests/run-existing.sh`
  (brauchen Docker). Die CI führt alles bei jedem Push aus.
- In YAML-Blöcken (`>-`, `|`) mit `{{ }}` kommen Backslashes unverändert bei
  Jinja an: in regulären Ausdrücken dort `\d`, nicht `\\d`. In
  `"..."`-Strings wertet YAML Escapes aus, dort also `\\d`. Regex-Ausdrücke
  mit echten Beispieldaten testen.

## Secrets

- Secrets nie im Klartext ins Repo. Mit `ansible-vault` verschlüsseln
  (`inventory/group_vars/<gruppe>/vault.yml`, Variablen mit Präfix `vault_`).
- Nie eine `vault.yml` lesen, entschlüsseln oder bearbeiten. Dem User sagen,
  welche Variable er per `ansible-vault edit` ergänzen soll.
- `scripts/init-vault.sh` (Vault-Passwort und sudo-Passwort anlegen) führt der
  User selbst aus. Es gibt kein Passwort aus; ansehen soll er es in seinem
  eigenen Terminal, nicht in dieser Sitzung.
- Nie ein Passwort als Kommandozeilen-Argument übergeben (`-e`, `echo ... |
  sudo -S`). Es landet in der Shell-Historie und in der Prozessliste.
- Nie eine `.env` oder ein `EnvironmentFile` per `source` in eine Shell laden.
  Sonderzeichen werden interpretiert und Teile des Passworts landen in
  Fehlermeldungen und Logs.
- Öffentliche SSH-Schlüssel sind kein Secret und stehen im Klartext im Inventar.

## Docker

Gilt, sobald `docker_enabled: true` ist und Dienste dazukommen:

- Docker veröffentlicht Ports an UFW vorbei. Ports immer an eine Adresse
  binden: `"127.0.0.1:8080:80"`, nie `"8080:80"`. Bewusst öffentliche Ports
  zusätzlich in `docker_firewall_public_ports` (Port im Container).
- Images auf eine exakte Version festlegen, nie `:latest`, `:stable` oder
  ähnliche wandernde Tags.
- Das kleinste verfügbare Image wählen: distroless/scratch, dann Alpine, dann
  `-slim`, dann erst die Standardvariante. Vor dem Livegang
  `trivy image --severity HIGH,CRITICAL <image>` und das Ergebnis bewerten.
- Secrets in eine `.env` mit Modus 0600, nicht in `environment:` in der
  Compose-Datei.
- PostgreSQL mit Alpine-Image immer mit ICU-Collation initialisieren
  (`--locale-provider=icu --icu-locale=en-US`). musl kennt keine Locales und
  sortiert sonst stillschweigend wie `C`. Ein laufendes Debian-Postgres nie
  per Tag-Wechsel auf Alpine umstellen: Indizes passen dann nicht mehr zur
  Sortierung.

## Ansible ausführen

- Immer aus dem Repo-Wurzelverzeichnis, damit `ansible.cfg` greift.
- Ausgabe nie in `tail` oder `head` pipen: die Pipe verschluckt den Exit-Code.
- `-e key="Wert mit Leerzeichen"` schneidet am ersten Leerzeichen ab. Solche
  Werte als JSON übergeben: `-e '{"key": "Wert mit Leerzeichen"}'`.
- `-u root` wirkt nicht, weil das Inventar `ansible_user` setzt. Stattdessen
  `-e ansible_user=root`.
- Eine geänderte Konfigurationsdatei startet einen Container nicht neu. Danach
  `docker compose up -d --force-recreate` für den Dienst.

## Text

- Doku, Kommentare und Task-Namen auf Deutsch mit echten Umlauten.
- Keine typografischen Zeichen (Gedankenstriche, geschwungene
  Anführungszeichen). Nur `-`, `"` und `'`.
