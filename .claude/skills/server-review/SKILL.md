---
name: server-review
description: Prüft einen bestehenden Server, der noch nicht (oder nicht mehr ganz) mit diesem Repo verwaltet wird - erfasst den Bestand nur lesend, vergleicht ihn mit der Baseline, erklärt die Risiken und übernimmt ihn danach Schritt für Schritt in Ansible, ohne Admins auszusperren oder laufende Dienste abzuschneiden. Auch als regelmäßiger Drift-Check für bereits verwaltete Server.
---

# Server-Review: einen bestehenden Server übernehmen

Ein Server, auf dem schon Dienste laufen, ist kein frischer Server. Die
Baseline einfach auszurollen, kann dort Admins aussperren, Dienste
abschneiden oder Docker neu starten. Dieser Workflow sorgt dafür, dass vor
jeder Änderung klar ist, was sie trifft.

Grundhaltung wie im Onboarding: erst verstehen, dann bauen; empfehlen statt
Menüs vorlesen; wenig auf einmal fragen (AskUserQuestion, wenn verfügbar);
Du-Ansprache, Deutsch mit echten Umlauten.

Zusätzlich hier:
- **Bis Schritt 4 wird auf dem Server nichts geändert.** Nur lesen.
- **Jede Änderung wird vorher angesagt**, mit dem, was sie auf diesem Server
  trifft (welcher User, welcher Port, welcher Container).
- Was Dienste unterbricht (Docker-Neustart, Firewall einschalten), bekommt
  ein Wartungsfenster, das die Person festlegt.

## Schritt 0: Zugang und Stand

1. `docs/umgebung.md` und, falls vorhanden, `docs/server/<name>.md` lesen.
   Gibt es den Bericht schon, fragen: neu erfassen oder mit dem vorhandenen
   weiterarbeiten?
2. Wie kommt Ansible auf den Server? Mit welchem User, per Schlüssel, und
   braucht sudo dort ein Passwort? Ist der Server schon im Inventar? Wenn
   nicht, in `inventory/hosts.ini` eintragen, eigene Gruppe vorschlagen
   (z. B. `[bestand]`), damit Einstellungen pro Server möglich sind.
3. Ist es ein Server, der schon mit diesem Repo verwaltet wird? Dann ist das
   ein **Drift-Check**: weiter mit Schritt 1, im Bericht auf Abweichungen
   vom Inventar achten, und am Ende `playbooks/audit.yml`.

## Schritt 1: Bestand erfassen (nur lesen)

```bash
ansible-playbook playbooks/discover.yml -l <name> -e ansible_user=<user>
# bei sudo mit Passwort zusätzlich: --ask-become-pass
```

Ergebnis: `docs/server/<name>.md` (Bericht) und
`docs/server/<name>.discover.json` (Rohdaten). Das Playbook sammelt nur
Metadaten: Schlüssel als Fingerprint, keine Passwörter, keine `.env`-Inhalte.

## Schritt 2: Bericht besprechen

Lies den Bericht und die Rohdaten. Erkläre der Person die Befunde, nach
Kategorie:

- **[Übernahme]** - würde beim Ausrollen der Baseline jemanden aussperren
  oder einen Dienst unterbrechen. Jeder dieser Punkte braucht vor dem
  Ausrollen eine Entscheidung. Die Rollen brechen ab, wenn sie fehlt, aber
  besser wird vorher entschieden als im Lauf.
- **[Sicherheit]** - Lücken, die die Baseline schließt.
- **[Betrieb]** - Updates, Backup, Zeit, Platte.

Ordne zusätzlich ein, was der Bericht nicht automatisch erkennt:
- Laufen Dienste ohne Docker direkt auf dem Host (nginx, Datenbank)? Wer
  betreibt sie, gibt es dafür Konfiguration, die gesichert werden muss?
- Läuft Coolify (`/data/coolify`, Container `coolify`, ein
  `00-coolify.conf` unter `/etc/ssh/sshd_config.d/`)? Dann braucht der Server
  `coolify_enabled: true`, sonst bricht `ssh_hardening` ab. Apps im Netz
  `coolify` und das Backup von `/data/coolify` gehören in den Plan
  (`docs/bausteine/coolify.md`).
- Gibt es Compose-Projekte ohne Ansible? Sie werden nicht automatisch
  übernommen; ob sie nach `/opt/stacks` und unter `compose@` kommen, ist ein
  eigener Baustein (`docs/bausteine/dienst.md`).
- **Backup:** Gibt es Spuren, klären: was, wohin, wann zuletzt
  wiederhergestellt? Gibt es keins, ist das der dringendste Punkt, noch vor
  der Härtung.

## Schritt 3: Übernahme planen

Leite aus den Entscheidungen die Einstellungen für diesen Server ab, in
`inventory/host_vars/<name>.yml`:

| Befund | Einstellung |
|---|---|
| User mit Schlüsseln, die bleiben sollen | `ssh_allow_users_extra` |
| User mit Schlüsseln, die rausfliegen sollen | `ssh_lockout_ok_users` oder `admin_remove_users` |
| Öffentliche Dienste, die erreichbar bleiben | `firewall_open_ports` |
| Öffentliche Dienste, die zu sollen | an `127.0.0.1` binden oder `firewall_close_ok_ports` |
| Container mit Ports auf allen Adressen | `docker_firewall_public_ports`, erst mit `docker_firewall_log_only: true` |
| Bestehender Admin-User, der `admin_user` werden soll | `admin_user` auf diesen Namen, seine Schlüssel in `admin_ssh_keys` |
| sudo ohne Passwort bisher | Entscheidung `admin_sudo_mode` (siehe Onboarding Runde 2) |

Wichtig bei `admin_ssh_keys`: Die Rolle setzt `authorized_keys` des
Admin-Users **exakt**. Gleiche die Fingerprints im Bericht mit den
Schlüsseln ab, die eingetragen werden. Ein Schlüssel, der dort fehlt, ist
nach dem Lauf weg.

Lege einen Plan vor: welche Rollen in welcher Reihenfolge, was jede auf
diesem Server ändert, was davon Dienste unterbricht, und welches
Wartungsfenster es braucht. Empfohlene Reihenfolge, jeweils mit `--tags`:

1. `updates`, `sysctl` - ändern nichts am Zugang. Achtung: `updates`
   schaltet den automatischen Neustart um 03:30 ein (nur wenn ein Update
   ihn verlangt). Vorher klären, ob die Dienste danach von selbst starten
   und ob der Server nachts neu starten darf; sonst
   `unattended_upgrades_automatic_reboot: false` ins Inventar.
2. `admin_user`, `breakglass` - neuer Zugang, Login-Test
3. `ssh` - erst wenn der neue Zugang nachweislich geht
4. `fail2ban`
5. `firewall` - im Wartungsfenster, wenn Ports betroffen sind
6. `docker`, `docker_firewall` - im Wartungsfenster (Docker-Neustart),
   Docker-Firewall erst nur protokollierend
7. `backup`, Monitoring-Bausteine

## Schritt 4: Schritt für Schritt ausrollen

Für jede Rolle:

1. Die Person öffnet eine **zweite SSH-Sitzung** und lässt sie offen.
2. `ansible-playbook playbooks/site.yml -l <name> --tags <tag> --check --diff`
   und das Ergebnis gemeinsam ansehen.
3. Echt ausrollen.
4. Prüfen, von außen: Kommen alle, die sollen, per SSH rein? Antworten die
   Dienste, die erreichbar bleiben sollen? Laufen die Container noch?
5. Bricht eine Rolle mit einer Prüfung ab ("würde aussperren", "würde
   abschneiden"), ist das kein Fehler, sondern eine offene Entscheidung:
   zurück zu Schritt 3.

Zum Schluss `ansible-playbook playbooks/audit.yml -l <name>` und
`discover.yml` erneut: Der neue Bericht sollte keine [Übernahme]- und
[Sicherheit]-Befunde mehr enthalten, außer bewusst entschiedenen.

## Schritt 5: Festhalten

- `docs/umgebung.md`: Server in die Tabelle, Entscheidungen mit Begründung
  (warum ein User bleibt, warum ein Port offen ist).
- `docs/server/<name>.md` bleibt als Bestandsaufnahme im Repo; beim nächsten
  Drift-Check wird sie überschrieben, die Git-Historie zeigt den Unterschied.
- Ein Commit pro Rolle oder am Ende einer pro Server, nach Absprache.
