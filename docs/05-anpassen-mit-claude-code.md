# Anpassen mit Claude Code

Dieses Repo ist darauf ausgelegt, mit Claude Code an deine Umgebung
angepasst zu werden. Diese Teile arbeiten zusammen:

| Teil | Aufgabe |
|---|---|
| `/onboarding` (`.claude/skills/onboarding/`) | Fragt deine Umgebung ab, plant, baut Baustein für Baustein |
| `/server-review` (`.claude/skills/server-review/`) | Prüft bestehende Server und übernimmt sie schrittweise |
| `docs/umgebung.md` | Gedächtnis des Repos: Server, Entscheidungen, offene Punkte |
| `docs/bausteine/` | Bewährte Entscheidungen und Fallen je Erweiterung |
| `CLAUDE.md` | Regeln, die Claude in jeder Sitzung befolgt: nicht aussperren, nicht raten, prüfen |

## Ablauf

```bash
cd meine-server
git init && git add -A && git commit -m "chore: initial server baseline"   # falls noch kein Repo
claude
```

```
/onboarding
```

1. **Interview** in kurzen Runden: Ausgangslage, Zugang, Dienste und
   Domains, Schutz, Betrieb. Zu jeder Frage gibt es einen Vorschlag mit
   Begründung. Was du nicht weißt, bleibt als offener Punkt stehen.
2. **Festhalten** in `docs/umgebung.md`. Du prüfst und korrigierst.
3. **Plan:** welche Bausteine in welcher Reihenfolge, und was dafür noch
   fehlt (Domain, API-Token, Zugang zur Provider-Konsole).
4. **Bauen**, ein Baustein nach dem anderen: Versionen nachschlagen,
   umsetzen, Lint, Vorschau mit `--check --diff`, ausrollen, von außen
   prüfen, Doku nachziehen, Commit.

Du kannst nach jedem Baustein aufhören. Die nächste Sitzung liest
`docs/umgebung.md` und macht dort weiter.

## Später

`/onboarding` ist kein Einmal-Werkzeug:

- **Etwas Neues:** "Ich brauche jetzt doch Traefik mit Wildcard-Zertifikat"
  oder einfach `/onboarding` und "Baustein ergänzen" wählen.
- **Etwas ändern:** "Wir sind jetzt zu dritt" führt zum Umbau auf einen
  User pro Admin.
- **Abgleich:** "Passt noch alles?" vergleicht `docs/umgebung.md` mit
  Inventar und Servern und listet Abweichungen.

## Bestehende Server: `/server-review`

Ein Server, auf dem schon etwas läuft, wird nicht mit dem Ablauf für frische
Server abgesichert. `/server-review` erfasst erst den Bestand (ohne etwas zu
ändern), erklärt, was die Baseline dort treffen würde, hält die
Entscheidungen im Inventar fest und rollt dann Rolle für Rolle aus. Derselbe
Skill dient als regelmäßiger Drift-Check für Server, die schon verwaltet
werden. Hintergrund und der Weg ohne Claude:
[Einen bestehenden Server übernehmen](06-bestehenden-server-uebernehmen.md).

Für kleine Aufgaben brauchst du den Workflow nicht. Claude liest
`CLAUDE.md` und `docs/umgebung.md` in jeder Sitzung und kennt damit den
Rahmen, z. B.:

> Installiere Vaultwarden auf web01 hinter Traefik, Secrets per ansible-vault.

## Worauf du im Review achten solltest

Auch wenn Claude die Regeln kennt, lies die Diffs. Besonders:

- **SSH, Firewall, User:** Vorschau ansehen, zweite SSH-Sitzung offen halten.
- **Versionen:** exakte Versionsnummern, kein `:latest`. Stammt die Nummer
  aus einer echten Abfrage?
- **Ports:** Jede Compose-Datei mit `ports:` prüfen. Steht `127.0.0.1:`
  davor, oder ist der Port bewusst öffentlich?
- **Secrets:** nur in `vault.yml`, nie im Klartext.
- **Geprüft, nicht nur gelaufen:** Ein grüner Ansible-Lauf ist kein Beweis.
  Lass dir die Prüfung von außen zeigen.

## Eigene Bausteine ergänzen

Hast du etwas gebaut, das auch für andere nützlich ist (z. B. Mail-Server,
Nextcloud), schreib ein Dokument nach dem Muster in `docs/bausteine/`:
Entscheidungen mit Begründung, Fallen, Prüfungen. Dann den Baustein in
`.claude/skills/onboarding/SKILL.md` im Plan (Schritt 3) und bei Bedarf als
Frage im Interview eintragen.

Lehren aus Problemen gehören dorthin, wo der Nächste sie trifft, in dieser
Reihenfolge:

1. **Als Prüfung im Code** (`assert` in der Rolle, Check in `audit.yml`).
   Eine Prüfung wirkt, ohne dass sich jemand erinnern muss.
2. **Als Regel** in `CLAUDE.md` oder im Baustein-Dokument.
3. **Als Notiz** in `docs/umgebung.md`, wenn sie nur deine Umgebung betrifft.
