# Baustein: CrowdSec

CrowdSec liest Logs, erkennt Angriffe (Login-Raten, Scanner, bekannte
Exploits) und sperrt die Angreifer. Anders als fail2ban teilt es erkannte
IPs mit einer Community und bekommt im Gegenzug eine Liste bekannter
Angreifer, die gesperrt werden, bevor sie es bei dir versuchen.

Zwei Teile:
- **Engine** (`crowdsec`): liest Logs, entscheidet.
- **Bouncer**: setzt die Entscheidungen durch.

## Entscheidungen

### Nativ auf dem Host, Firewall-Bouncer
- Engine und Bouncer als Pakete direkt auf dem Server, nicht als Container.
  Installation aus dem offiziellen Repository nach der aktuellen Anleitung
  auf docs.crowdsec.net, umgesetzt als Rolle `crowdsec`.
- Bouncer: **`crowdsec-firewall-bouncer-nftables`**. Er hält die Sperrliste
  im Speicher und verwirft Pakete im Kernel, auf allen Ports (SSH, Web, Mail),
  bevor sie einen Dienst erreichen. Das deckt auch Docker-Ports ab.
- **Kein Bouncer im Reverse Proxy** (Traefik-Plugin oder forwardAuth). Er
  fragt bei jeder Anfrage die CrowdSec-Datenbank ab. Mit großen Sperrlisten
  kostet das spürbar Zeit (gemessen: rund 80 ms pro Anfrage), und er schützt
  nur HTTP.
- Wenn CrowdSec das SSH-Log auswertet, fail2ban abschalten
  (`fail2ban_enabled: false`). Zwei Systeme, die unabhängig sperren, machen
  die Fehlersuche unnötig schwer.

### Neue Ubuntu-Versionen
Das Paket-Repository unterstützt neue Ubuntu-Versionen manchmal erst Monate
nach Erscheinen. Vorher prüfen, ob es für den Codename
(`lsb_release -cs`) Pakete gibt. Wenn nicht: das Repository mit dem
Codename der vorherigen LTS einbinden und das als Variable mit Kommentar
festhalten, damit es später zurückgestellt wird.

### Was CrowdSec auswertet
- Immer: Collections `crowdsecurity/linux` und `crowdsecurity/sshd`.
- Mit Traefik: Collection `crowdsecurity/traefik` und das Traefik-Access-Log
  als Quelle (`acquis.d`). Das Access-Log muss dafür eingeschaltet und auf den
  Host geschrieben werden, z. B. in ein gemountetes Verzeichnis.
- Access-Logs enthalten IP-Adressen, also personenbezogene Daten: per
  logrotate nach wenigen Tagen löschen und in der Datenschutzerklärung
  erwähnen.

## Fallen

### Allowlist vor dem Bouncer
Die eigenen Netze (Büro, VPN, die eigenen Server) müssen auf eine Allowlist,
**bevor** der Bouncer zum ersten Mal läuft:

```bash
cscli allowlists create eigene-netze -d "Eigene Netze, nie sperren"
cscli allowlists add eigene-netze 198.51.100.7/32 10.8.0.0/24
```

Warum: Ein paar fehlgeschlagene Logins (abgelaufener Schlüssel, falscher
Agent, Ansible-Wiederholungen) reichen für einen Bann. Der Firewall-Bouncer
sperrt dann **alle Ports**, auch den Weg zum Login-Dienst, mit dem man das
Problem beheben würde. Typische Folge: das eigene Büro erreicht keinen
einzigen Dienst mehr, bis die Sperre abläuft.

Die Rolle sollte abbrechen, wenn die Liste leer ist (`assert`), statt still
ohne Schutz weiterzumachen. `trusted_networks` aus der Grundabsicherung ist
der natürliche Startwert.

### Der Bouncer ist fail-open
Fällt der Bouncer aus, wird nichts mehr gesperrt, und niemand merkt es. Ein
systemd-Timer (alle 5 Minuten) sollte prüfen und bei einem Fehler zweimal in
Folge benachrichtigen:
- Dienst `crowdsec-firewall-bouncer` aktiv
- nftables-Tabelle vorhanden (`nft list tables`)
- der Bouncer holt aktuell Entscheidungen ab (`cscli bouncers list -o json`,
  Feld `last_pull` jünger als ein paar Minuten)

Nicht `nft list table ...` vollständig ausgeben: mit der Community-Liste
stehen dort über hunderttausend Adressen, das kostet Sekunden CPU.

### Nie mit der eigenen IP testen
`cscli decisions add` verweigert Adressen auf der Allowlist. Mit
`--bypass-allowlist` geht es, sperrt dich dann aber selbst aus.

## Prüfen

```bash
cscli metrics                 # liest CrowdSec die Logs? (Zeilen pro Quelle)
cscli bouncers list           # Bouncer registriert, last_pull aktuell?
cscli decisions list          # aktuelle Sperren
cscli alerts list             # was wurde erkannt?
cscli allowlists inspect eigene-netze
```

Funktionstest mit einer **fremden** IP, die du kontrollierst (Handy im
Mobilfunknetz, ein Test-Server):

```bash
sudo cscli decisions add --ip <fremde-ip> --duration 5m --reason test
# vom fremden Gerät: Verbindung muss in den Timeout laufen (kein "refused")
sudo cscli decisions delete --ip <fremde-ip>
# vom fremden Gerät: wieder erreichbar
```

## Optional
- **CrowdSec Console** (app.crowdsec.net): Übersicht über alle Server,
  zusätzliche Blocklisten abonnieren. Enrollment-Key per ansible-vault.
- **Länder sperren für HTTP**: geht per eigenem Szenario mit
  `crowdsecurity/geoip-enrich`. Vorsicht bei Diensten, die Kunden im
  Ausland nutzen.
