# Baustein: Monitoring und Benachrichtigung

Ziel: Du erfährst von einem Problem, bevor es jemand anderes merkt.

## Entscheidungen

### Von außen prüfen
Das Wichtigste ist eine Prüfung **von außerhalb** des Servers: Ist der
Dienst erreichbar und liefert er das Richtige? Ein Monitoring auf demselben
Server fällt mit ihm aus.

| Lösung | Passt für |
|---|---|
| Gatus | Konfiguration als YAML-Datei, passt gut zu Ansible, prüft Statuscode, Inhalt und Zertifikatslaufzeit |
| Uptime Kuma | Bedienung im Browser, schnell eingerichtet, Push-Monitore für Backups |
| Gehosteter Dienst | Kein eigener Server nötig |

Läuft das Monitoring selbst gehostet, dann auf einem anderen Server oder
bei einem anderen Anbieter als die überwachten Dienste.

### Was prüfen
- Jeder öffentliche Dienst: HTTP-Status **und** ein erwarteter Inhalt (eine
  Fehlerseite liefert oft auch 200).
- Zertifikate: Warnung, wenn weniger als 14 Tage gültig. Traefik erneuert
  Let's-Encrypt-Zertifikate (90 Tage) 30 Tage vor Ablauf (Traefik-Doku,
  ACME, `certificatesDuration`); ist es bei 14 noch nicht passiert, ist die
  Erneuerung kaputt. Die 14 Tage sind ein Betriebsziel, kein Grenzwert aus
  einer Norm.
- Plattenplatz, z. B. ab 80 % warnen. Ebenfalls ein Betriebsziel: früh
  genug, um vor dem Volllaufen zu reagieren; bei schnell wachsenden Daten
  niedriger ansetzen.
- Backups: Signal nach jedem Lauf, Alarm wenn es ausbleibt (siehe `backup.md`).
- CrowdSec-Bouncer, falls im Einsatz (siehe `crowdsec.md`).
- Container in Neustart-Schleife (`RestartCount` steigt).

### Benachrichtigung
- Ein Kanal, den du wirklich liest: E-Mail, ntfy (Push aufs Handy), Matrix,
  Slack, Teams. Apprise kann viele davon über eine einheitliche Schnittstelle
  ansprechen.
- **Nur Zustandswechsel melden** (kaputt, wieder gut), nicht jede fehlgeschlagene
  Prüfung. Und erst beim zweiten Fehler in Folge, damit ein kurzer Neustart
  keinen Alarm auslöst. Zu viele Meldungen führen dazu, dass keine mehr
  gelesen wird.
- Zwei Stufen: Warnung (kann bis morgen warten) und kritisch (sofort). Nur
  das Kritische weckt jemanden, z. B. per SMS.
- Testen, dass die Meldung ankommt. Ein Benachrichtigungsweg ohne gültiges
  Token schlägt sonst still fehl.

## Optional: Metriken und zentrale Logs
Für Verläufe (CPU, RAM, Platte über Wochen) und durchsuchbare Logs aller
Server: siehe `logging-metriken.md` (Agenten als Rollen in diesem Repo,
der zentrale Server separat).

## Prüfen
- Einen Dienst testweise stoppen: kommt die Meldung, kommt die Entwarnung?
- Ein Backup-Signal ausbleiben lassen: kommt der Alarm?
