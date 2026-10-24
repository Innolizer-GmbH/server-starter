# Baustein: Logs und Metriken

Zentral gesammelte Logs und Metriken beantworten die Fragen, die nach einem
Vorfall kommen: Was ist passiert, seit wann, auf welchem Server? Ohne sie
siehst du nur, was auf dem Server noch liegt, und ein Angreifer mit root
kann das löschen.

**Wichtig: Dieser Baustein braucht einen zentralen Server mit Loki,
Prometheus und Grafana. Der ist nicht Teil dieses Repos und muss separat
aufgesetzt werden**, am besten auf einem eigenen, kleinen Server (nicht auf
einem der überwachten). Die Rollen hier installieren nur die Agenten auf den
Servern.

## Agenten (Rollen in diesem Repo)

| Rolle | Schalter | Was | Lauscht auf |
|---|---|---|---|
| `alloy` | `alloy_enabled` | Grafana Alloy schickt Journal (systemd, SSH, sudo, Kernel) und Docker-Container-Logs an Loki | `127.0.0.1:12345` (nur Status-Seite) |
| `node_exporter` | `node_exporter_enabled` | Metriken des Servers: CPU, RAM, Platte, Netz | `metrics_listen_address:9100` |
| `cadvisor` | `cadvisor_enabled` | Metriken pro Container | `metrics_listen_address:9101` |

Alle drei laufen als Compose-Stack unter `/opt/stacks/<name>` und brauchen
`docker_enabled: true`.

### Warum Alloy und nicht Promtail
Promtail ist seit 02.03.2026 End of Life; Grafana entwickelt nur noch
Alloy weiter (https://grafana.com/docs/loki/latest/send-data/promtail/).
Wer eine bestehende Promtail-Konfiguration hat: Alloy bringt einen
Konverter mit (`alloy convert --source-format=promtail`).

### Erreichbarkeit
- `metrics_listen_address` ist standardmäßig `127.0.0.1`. Für einen
  zentralen Prometheus die **VPN-Adresse** des Servers eintragen und die
  Adresse des Prometheus-Servers in `metrics_allowed_sources` (UFW-Freigabe).
  Nie `0.0.0.0`: Metriken verraten Versionen, Pfade und Auslastung.
- Die Exporter laufen im Host-Netz, damit UFW sie schützt. Mit `ports:`
  würden sie an UFW vorbeilaufen.
- Alloy schickt nur nach außen (Push zu Loki), es lauscht auf nichts
  Öffentlichem.

### Abwägung Docker-Socket
Alloy liest die Container-Logs über den Docker-Socket. Wer den Socket hat,
hat root auf dem Server, auch mit `:ro`. Alloy ist von außen nicht
erreichbar, das Risiko ist deshalb klein, aber nicht null. Wer das nicht
will: den Block "Docker-Container" in `roles/alloy/templates/config.alloy.j2`
entfernen und den Socket-Mount aus der Compose-Datei nehmen; dann kommen nur
Journal-Logs an.

## Der zentrale Server (nicht in diesem Repo)

Empfehlung für den Start: ein kleiner Server (2 CPU, 4 GB RAM reichen für
eine Handvoll Server) im selben VPN, mit Docker Compose:

- **Loki** für Logs. Aufbewahrung festlegen (`limits_config.retention_period`),
  bei personenbezogenen Daten in Logs (IP-Adressen) mit dem Datenschutz
  abstimmen.
- **Prometheus** für Metriken, fragt die Exporter über das VPN ab.
- **Grafana** zum Ansehen. Fertige Dashboards: "Node Exporter Full" für
  node-exporter, ein cadvisor-Dashboard für Container.
- Ports von Loki (3100) und Prometheus (9090) nur im VPN, Grafana hinter
  Traefik mit Login.
- Der zentrale Server bekommt selbst diese Grundabsicherung und ein Backup.

Mit Claude Code lässt sich der zentrale Server als eigener Baustein
aufsetzen ("Richte auf monitor01 Loki, Prometheus und Grafana ein"). Die
Regeln aus `dienst.md` gelten.

## Prüfen
- `curl -s http://127.0.0.1:9100/metrics | head` und
  `curl -s http://127.0.0.1:9101/metrics | head` auf dem Server.
- `ss -tlnH | grep -E ':(9100|9101|12345) '`: keine Zeile mit `0.0.0.0`.
- In Grafana (Explore, Loki): `{host="web01", job="journal"}` liefert
  aktuelle Zeilen; `logger test-loki` auf dem Server taucht nach wenigen
  Sekunden auf.
- `docker logs alloy` zeigt keine wiederholten Fehler beim Senden.

Getestet (Container-Test): Alloy liefert Journal und Container-Logs mit den
Labels `host`, `job`, `unit`, `container`, `compose_project` an Loki;
node-exporter und cadvisor liefern Metriken nur auf 127.0.0.1.
