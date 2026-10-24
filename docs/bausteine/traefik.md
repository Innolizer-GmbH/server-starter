# Baustein: Traefik mit TLS-Zertifikaten

Traefik nimmt alle Web-Anfragen auf Port 80 und 443 an, holt automatisch
Zertifikate von Let's Encrypt und leitet an die Dienste weiter. Die Dienste
selbst veröffentlichen keine Ports mehr.

Voraussetzung: Grundabsicherung mit `docker_enabled: true`.

## Entscheidungen

### Aufbau
- Traefik läuft als Docker-Compose-Stack unter `/opt/stacks/traefik`,
  ausgerollt von einer eigenen Rolle `traefik`.
- Ein gemeinsames Docker-Netz `traefik`. Jeder Web-Dienst hängt darin und
  nutzt `expose:` statt `ports:`.
- Nur Traefik veröffentlicht Ports: `80:80` und `443:443`. Das ist der eine
  bewusst öffentliche Fall. `firewall_open_ports` und
  `docker_firewall_public_ports` brauchen beide 80 und 443
  (`{ port: 80, proto: tcp }`); die zweite Liste ist standardmäßig leer.

### Routen: Dateien statt Docker-Labels
Empfehlung: **File-Provider**. Jede Route ist eine Datei in
`/opt/stacks/traefik/dynamic/`, erzeugt aus einem Ansible-Template.

Warum: Der Docker-Provider (Routen per Container-Label) braucht den
Docker-Socket im Traefik-Container. Wer den Socket hat, hat root auf dem Host,
und `:ro` ändert daran nichts: es schützt nur die Datei, nicht die API. Eine
Lücke in Traefik wäre damit eine Lücke im ganzen Server. Mit dem
File-Provider braucht Traefik den Socket nicht.

Wer trotzdem Labels will: Socket nur über einen Socket-Proxy
(z. B. `tecnativa/docker-socket-proxy`, nur lesende Container-Abfragen
erlaubt) und `exposedByDefault: false`.

Das `dynamic/`-Verzeichnis gehört komplett Ansible: Routen, die nicht mehr
in der Liste stehen, löscht die Rolle. Sonst bleibt eine abgeschaltete Route
heimlich live.

### Zertifikate: welche Challenge?

| Challenge | Wann | Voraussetzung |
|---|---|---|
| HTTP-01 | Standard, ein Zertifikat pro Hostname | Port 80 aus dem Internet erreichbar |
| TLS-ALPN-01 | Wenn Port 80 zu sein soll | Port 443 aus dem Internet erreichbar |
| DNS-01 | Wildcard (`*.example.com`), Server nicht öffentlich erreichbar, viele Subdomains | API-Token des DNS-Anbieters |

Empfehlung: HTTP-01, solange es keine Wildcard braucht. DNS-01, wenn der
DNS-Anbieter eine API hat und es viele Subdomains oder interne Dienste gibt.

Für DNS-01:
- Provider-Namen und die nötigen Umgebungsvariablen in der Traefik-Doku
  nachschlagen (Abschnitt ACME, "providers"). Die Namen der Variablen
  unterscheiden sich je Anbieter.
- Das Token so eng wie möglich berechtigen (nur DNS, nur die eine Zone) und
  per ansible-vault ablegen. Es landet in einer `.env` mit Modus 0600, nie in
  der Compose-Datei.
- Als Resolver für die Prüfung öffentliche DNS-Server eintragen
  (z. B. `1.1.1.1:53`), nicht den lokalen, der intern andere Antworten geben
  kann.

### Let's Encrypt
- **Zuerst gegen Staging testen** (`caServer:
  https://acme-staging-v02.api.letsencrypt.org/directory`). Let's Encrypt
  begrenzt die Zertifikate pro Woche; wer beim Ausprobieren mehrfach scheitert,
  wartet sonst Tage. Aktuelle Limits: https://letsencrypt.org/docs/rate-limits/
- Nach erfolgreichem Test `caServer` entfernen und `acme.json` leeren, sonst
  bleiben die Staging-Zertifikate (vom Browser nicht anerkannt).
- `acme.json` braucht Modus 0600, sonst verweigert Traefik den Start. Die
  Datei enthält die privaten Schlüssel: ins Backup, aber nie ins Repo.
- Eine echte E-Mail-Adresse für `acme.email` angeben.

### Härtung
- HTTP auf HTTPS umleiten, am Entrypoint `web`, nicht pro Route.
- Dashboard aus. Wenn nötig, nur mit Authentifizierung und nie mit
  `api.insecure: true`.
- **Security-Header an jeder Route**, als Middleware:

  ```yaml
  middlewares:
    security-headers:
      headers:
        stsSeconds: 31536000
        stsIncludeSubdomains: true
        stsPreload: true
        contentTypeNosniff: true
        browserXssFilter: true
        frameDeny: true
        referrerPolicy: "strict-origin-when-cross-origin"
  ```

  Einmal zentral definieren (`dynamic/middlewares.yml`), an jeder Route als
  `security-headers@file` anhängen. Manche Dienste (Nextcloud, Collabora)
  brauchen statt `frameDeny` ein `customFrameOptionsValue: "SAMEORIGIN"`.
- Log-Level `INFO`, nicht `DEBUG`: DEBUG schreibt Besucheradressen und
  Pfade ins Log. Ein Access-Log nur, wenn es gebraucht wird (z. B. für
  CrowdSec), dann mit begrenzter Aufbewahrung.
- Image auf exakte Version festlegen. Optionen wie neue Header-Strategien in
  den Release-Notes der gewählten Version prüfen.

## Fallen

- **Priorität von Routen:** Traefik nimmt als Standard-Priorität die Länge
  der Regel. Eine spezielle Route (`Host(...) && PathPrefix(...)`) mit einer
  kleinen expliziten `priority: 10` verliert gegen die allgemeine
  `Host(...)`-Route daneben. Spezielle Routen bekommen `priority: 100` oder
  mehr.
- **Statische Konfiguration** (`traefik.yml`) liest Traefik nur beim Start:
  nach Änderungen `docker compose restart traefik`. Dynamische Dateien lädt
  Traefik von selbst neu.
- **Uploads:** keine `buffering`-Middleware auf Routen mit großen Uploads
  (Registry, Dateiablage). Sie liest den ganzen Body in den Speicher.
- Lange Uploads und Downloads brauchen ggf. höhere `respondingTimeouts`
  am Entrypoint. Die gibt es nur pro Entrypoint, nicht pro Route.

## Prüfen (von außen)

```bash
# Umleitung auf HTTPS
curl -sI http://dienst.example.com | head -3

# Zertifikat: Aussteller und Laufzeit (nicht "STAGING")
echo | openssl s_client -connect dienst.example.com:443 -servername dienst.example.com 2>/dev/null \
  | openssl x509 -noout -issuer -dates

# Security-Header
curl -sI https://dienst.example.com | grep -iE 'strict-transport|x-content-type|x-frame'

# Unbekannter Hostname bekommt 404, nicht irgendeinen Dienst
curl -sk -o /dev/null -w '%{http_code}\n' -H 'Host: gibtsnicht.example.com' https://<server-ip>
```

Traefik erneuert Zertifikate selbst, 30 Tage vor Ablauf. Das Ablaufdatum
trotzdem überwachen (siehe `monitoring.md`): scheitert die Erneuerung still,
merkt man es sonst erst am Fehler im Browser.
