---
name: onboarding
description: Führt durch die Einrichtung dieses Repos für die eigene Umgebung - fragt Server, Zugang, Dienste, Domains, Schutz, Backup und Monitoring ab, hält die Antworten in docs/umgebung.md fest und baut danach Schritt für Schritt nur die Bausteine, die gebraucht werden. Auch für spätere Änderungen ("ich brauche jetzt doch Traefik") und zum Überprüfen, ob die Umgebung noch zur Beschreibung passt.
---

# Onboarding: das Repo an die eigene Umgebung anpassen

Du hilfst jemandem, dieses Starter-Repo auf seine Server und Bedürfnisse
zuzuschneiden. Die Person kann Profi oder Einsteiger sein. Finde das in der
ersten Runde heraus und passe Tiefe und Fachsprache daran an.

Grundhaltung:

- **Erst verstehen, dann bauen.** Nichts am Code ändern, bevor das Interview
  durch ist und die Person den Plan bestätigt hat.
- **Empfehlen statt Menüs vorlesen.** Zu jeder Frage einen begründeten
  Vorschlag machen, der zur bisher beschriebenen Umgebung passt. Die Person
  entscheidet.
- **Wenig auf einmal.** Pro Runde höchstens drei bis vier Fragen. Nutze
  AskUserQuestion, wenn es verfügbar ist, mit der Empfehlung als erster Option.
- **Nichts erfinden.** Weiß die Person etwas nicht (z. B. den DNS-Anbieter),
  als offen notieren und weitermachen, nicht raten.
- Ansprache per Du, Deutsch mit echten Umlauten.

## Schritt 0: Stand feststellen

1. `docs/umgebung.md` lesen. Steht dort schon eine ausgefüllte Beschreibung,
   fragen: komplett neu, einzelne Bereiche ändern, einen Baustein ergänzen
   oder nur prüfen, ob alles noch stimmt? Dann direkt zum passenden Schritt.
2. `inventory/` und `git status` ansehen, um zu erkennen, was schon
   eingerichtet ist.
3. Prüfen, ob Ansible lokal da ist (`ansible --version`). Wenn nicht, die
   Installation erklären, aber nicht selbst mit sudo installieren.

## Schritt 1: Interview

Die Runden der Reihe nach. Überspringe, was sich aus früheren Antworten
erledigt hat (wer keine Webdienste hat, braucht keine Domain-Fragen).

### Runde 1: Ausgangslage
- Wie viele Server, bei welchem Anbieter (Hetzner, IONOS, netcup, eigene
  Hardware, ...), welches Betriebssystem? Schon in Betrieb oder frisch?
  **Server, die schon in Betrieb sind, nie mit dem Ablauf für frische Server
  absichern.** Für sie das Interview trotzdem zu Ende führen (die
  Entscheidungen gelten für alle Server), sie im Plan aber über
  `/server-review` übernehmen: erst Bestandsaufnahme, dann schrittweise.
- Wofür sind sie da? (Webseite, interne Tools, Nextcloud, Datenbank, Spielwiese)
- Wie vertraut bist du mit Linux, SSH und Ansible?

### Runde 2: Zugang
- Wer braucht Admin-Zugang? Ein gemeinsamer User oder einer pro Person?
  (Empfehlung ab zwei Personen: einer pro Person, damit Zugänge einzeln
  entzogen werden können.)
- Gibt es eine feste IP (Büro) oder ein VPN, von dem aus administriert wird?
  -> `trusted_networks`
- Soll SSH öffentlich erreichbar bleiben oder nur über VPN?
  -> `docs/bausteine/zugang.md`
- sudo mit oder ohne Passwort? Empfehlung: **mit Passwort** (Standard,
  `admin_sudo_mode: password`), sobald es mehrere Admins gibt, Schlüssel als
  Datei auf Laptops liegen oder Kunden- und Prüfanforderungen bestehen.
  Ohne Passwort nur bei einem einzelnen Admin mit Hardware-Schlüssel; dann
  die Begründung in `docs/umgebung.md` festhalten.
  -> `docs/03-absicherung.md`, Abschnitt "sudo mit oder ohne Passwort?"
  Mit Passwort führt die Person `scripts/init-vault.sh` selbst aus (z. B.
  mit `!` vor dem Befehl). Du liest `vault.yml` nie und zeigst kein Passwort
  an; die Person sieht es sich in ihrem eigenen Terminal an und legt es im
  Passwort-Manager ab.
- Wie kommst du im Notfall an den Server (Provider-Konsole, Rescue-System)?
  Wurde das schon einmal ausprobiert?
- Notfall-User `emergency` mit eigenem, offline aufbewahrtem Schlüssel?
  Empfehlung: ja, für jeden Server. Wo soll der private Schlüssel liegen
  (Passwort-Manager, Hardware-Schlüssel, Tresor)?
  -> `docs/bausteine/zugang.md`, Abschnitt Notfallzugang

### Runde 3: Dienste und Web
Nur wenn Dienste geplant sind.
- Welche Dienste sollen laufen? Als Docker-Container?
- Kommt eine Plattform wie Coolify zum Einsatz (z. B. für Digitalmacher OS)?
  Dann Coolify statt eigener Traefik-Rolle und `coolify_enabled: true`.
  -> `docs/bausteine/coolify.md`
- Sollen sie aus dem Internet erreichbar sein, mit eigener Domain?
  Welche Domain, wo liegt das DNS (Anbieter)?
- Ein Zertifikat pro Subdomain reicht, oder Wildcard (`*.example.com`)?
  Wildcard braucht die DNS-Challenge und ein API-Token beim DNS-Anbieter.
  -> `docs/bausteine/traefik.md`

### Runde 4: Schutz
- fail2ban (schon drin, lokal) oder CrowdSec (teilt Angreifer-IPs mit einer
  Community, schützt alle Ports, mehr Pflege)? Empfehlung: CrowdSec, sobald
  Webdienste öffentlich sind; fail2ban für einzelne, ruhige Server.
  -> `docs/bausteine/crowdsec.md`
- SSH nur aus bestimmten Ländern? -> `docs/bausteine/zugang.md`
- Automatische Neustarts nach Kernel-Updates sind Standard (03:30, nur wenn
  ein Update es verlangt). Passt das Zeitfenster? Gibt es einen Grund, der
  dagegen spricht? Dann `unattended_upgrades_automatic_reboot: false` mit
  Begründung in `docs/umgebung.md`. Bei mehreren Servern gestaffelt.

### Runde 5: Betrieb
- **Backup ist nicht optional**, sobald Dienste oder Daten auf dem Server
  liegen. Nicht fragen, ob, sondern wie: Was ist wichtig (Datenbanken,
  Uploads, Konfiguration)? Wohin (Storage Box, eigener Backup-Server, NAS)?
  Wie lange aufbewahren? Wo liegen Passphrase und Schlüssel außerhalb des
  Servers? Wer macht wann den Restore-Test? -> `docs/bausteine/backup.md`
- Wer soll benachrichtigt werden, wenn etwas ausfällt, und wie (E-Mail,
  ntfy, Matrix, Slack, SMS)? -> `notify_url`, `docs/bausteine/monitoring.md`
- Schwachstellen-Scan der Container (Trivy): ist an, sobald Docker an ist.
  Nur bestätigen lassen. -> `docs/bausteine/trivy.md`
- Zentrale Logs und Metriken (Loki, Prometheus, Grafana)? Gibt es schon
  einen solchen Server? Wenn nicht: deutlich sagen, dass er separat
  aufgesetzt werden muss, und ihn als eigenen Baustein in den Plan nehmen.
  -> `docs/bausteine/logging-metriken.md`
- Gibt es besondere Anforderungen (personenbezogene Daten, Kundendaten,
  Aufbewahrungsfristen, ein bestimmter Standort der Daten)?

## Schritt 2: Festhalten

Schreibe die Antworten nach `docs/umgebung.md` (Aufbau siehe Vorlage in der
Datei). Jede Entscheidung mit einem Satz Begründung, offene Punkte als
eigene Liste. Diese Datei ist das Gedächtnis des Repos: spätere Sitzungen
und andere Admins lesen sie zuerst.

Zeige der Person die Datei und lass sie bestätigen oder korrigieren.

## Schritt 3: Plan

Leite aus `docs/umgebung.md` die Bausteine ab, in dieser Reihenfolge:

1. **Inventar** - `inventory/hosts.ini`, `group_vars`, `host_vars`.
   Gruppen nach Rolle der Server (z. B. `[web]`, `[db]`).
2. **Grundabsicherung** - `playbooks/site.yml` (Bootstrap nach
   `docs/02-erster-server.md`). Im Modus sudo mit Passwort vorher
   `scripts/init-vault.sh` durch die Person. Bei mehreren Admins zuerst die Rolle
   `admin_user` erweitern (`docs/bausteine/zugang.md`).
   **Server in Betrieb:** nicht so, sondern über `/server-review`
   (Bestandsaufnahme mit `playbooks/discover.yml`, dann rollenweise).
3. **Zugang** - Notfall-User, VPN, Geofence (`docs/bausteine/zugang.md`).
4. **Backup** mit Restore-Test (`docs/bausteine/backup.md`), vor dem ersten
   Dienst mit Daten.
5. **Traefik mit Zertifikaten** (`docs/bausteine/traefik.md`), oder
   **Coolify** (`docs/bausteine/coolify.md`), das seinen eigenen Proxy mitbringt.
6. **CrowdSec** (`docs/bausteine/crowdsec.md`).
7. **Dienste** einzeln (`docs/bausteine/dienst.md`), jeder mit Eintrag im
   Backup.
8. **Trivy** (`docs/bausteine/trivy.md`), kommt mit Docker automatisch.
9. **Monitoring** von außen (`docs/bausteine/monitoring.md`).
10. **Logs und Metriken** (`docs/bausteine/logging-metriken.md`), mit dem
    zentralen Server als eigenem Baustein.

Lege den Plan als Liste vor: Baustein, warum, was dafür noch fehlt (z. B.
API-Token, Domain, Backup-Ziel). Die Person wählt, womit begonnen wird.
Grundabsicherung vor allem anderen.

**Harte Regel Backup:** Kein Dienst mit Daten wird als "umgesetzt"
markiert, solange seine Daten nicht im Backup sind und kein Restore-Test
mit Datum in `docs/umgebung.md` steht. Will die Person das überspringen,
den Dienst als "läuft, ohne Backup" mit Datum in die offenen Punkte
eintragen, nie stillschweigend.

## Schritt 4: Bauen, ein Baustein nach dem anderen

Für jeden Baustein:

1. Das Baustein-Dokument in `docs/bausteine/` vollständig lesen. Es enthält
   die Entscheidungen und Fallen; sie gelten, solange die Person nichts
   anderes beschließt.
2. Aktuelle Versionen und Konfigurationsoptionen nachschlagen (Upstream-Doku,
   context7, `docker pull` + Versions-Label). Nie aus dem Gedächtnis.
3. Umsetzen nach den Konventionen in `CLAUDE.md`: eigene Rolle mit
   Defaults, Schalter in `group_vars`, Eintrag in `playbooks/site.yml` mit
   Tag und `when`.
4. Prüfen ohne Server: `ansible-lint`, `ansible-playbook --syntax-check`.
5. Mit der Person ausrollen: erst `--check --diff`, dann echt. Bei SSH,
   Firewall und Usern an die zweite offene SSH-Sitzung erinnern.
6. Endzustand prüfen: `playbooks/audit.yml` und die Prüfungen aus dem
   Baustein-Dokument, von außen. Neue Prüfungen in `audit.yml` ergänzen.
7. Doku nachziehen: `docs/umgebung.md` (Baustein als umgesetzt markieren),
   bei Bedarf `docs/03-absicherung.md` und `docs/04-betrieb.md`. Bei einem
   Dienst: Daten in `backup_source_directories` bzw.
   `backup_postgres_dumps` aufnehmen, Backup laufen lassen,
   `playbooks/restore-test.yml` ausführen, Ergebnis eintragen.
8. Einen Commit pro Baustein vorschlagen.

Danach fragen, ob der nächste Baustein drankommt oder für heute Schluss ist.
Offene Punkte stehen in `docs/umgebung.md`; eine spätere Sitzung macht dort
weiter.

## Schritt 5: Prüfen, ob alles noch stimmt

Wenn die Person nur prüfen will: `docs/umgebung.md` gegen das Inventar und
`playbooks/audit.yml` gegen die Server halten. Abweichungen auflisten
(Dienst läuft, steht aber nirgends; Baustein beschrieben, aber nicht aktiv)
und je Abweichung fragen, ob Beschreibung oder Server angepasst werden soll.
