# Baustein: Schwachstellen-Scan mit Trivy

Jedes Container-Image bringt Bibliotheken und oft ein ganzes
Betriebssystem mit. Wenn darin eine Lücke bekannt wird, merkst du es ohne
Scan nicht. Trivy prüft die Images aller laufenden Container gegen die
bekannten Schwachstellen.

Rolle `trivy`, Schalter `trivy_enabled`, **standardmäßig an, sobald Docker
an ist.**

## Was passiert
- Jeden Sonntag um 06:00 (plus bis zu 30 Minuten Zufall) scannt
  `trivy-scan` die Images aller laufenden Container.
- Gemeldet werden Funde mit Schweregrad HIGH und CRITICAL, für die es eine
  korrigierte Version gibt (`trivy_ignore_unfixed: true`). Funde ohne
  Korrektur kannst du nicht beheben; sie kämen jede Woche wieder und würden
  die wichtigen Meldungen übertönen.
- **Nur neue Funde lösen eine Meldung aus** (an `notify_url`). Der erste
  Lauf meldet nur eine Zusammenfassung.
- Der vollständige Bericht liegt unter `/var/lib/trivy-scan/report.txt`.
- Scheitert der Scan eines Images, gibt es eine eigene Meldung. Ein still
  übersprungenes Image wäre schlimmer als ein lauter Fehler.

## Was du mit einer Meldung tust
1. Gibt es eine neuere Version des Images, die den Fund behebt? Dann diese
   Version festschreiben und ausrollen. Das ist der Normalfall.
2. Ist es dein eigenes Image: Basis-Image oder Abhängigkeit anheben, neu
   bauen.
3. Gibt es keine Korrektur oder betrifft der Fund den Dienst nachweislich
   nicht: die Entscheidung mit Begründung und Datum neben der Version im
   Inventar notieren. **Nie einen Fund ohne schriftliche Begründung
   unterdrücken.**

## Vor jedem neuen Dienst
Nicht erst der wöchentliche Scan: vor dem Livegang einmal von Hand.

```bash
trivy image --severity HIGH,CRITICAL <image>:<version>
```

Kleine Images haben deutlich weniger Funde. In einer gemessenen
Server-Landschaft hatten Debian-basierte Images rund zwölfmal so viele
bekannte Schwachstellen in Betriebssystem-Paketen wie Alpine-basierte.
Deshalb: distroless, dann Alpine, dann `-slim` (siehe `dienst.md`).

## Prüfen
- `systemctl list-timers trivy-scan.timer`
- `sudo systemctl start trivy-scan.service`, dann
  `sudo cat /var/lib/trivy-scan/report.txt` und `journalctl -t server-notify`.
- `playbooks/audit.yml` prüft, dass der Timer aktiv ist.

## Erweiterungen
- Funde dauerhaft in Loki/Grafana auswerten (Bericht als JSON-Zeilen
  schreiben und mit Alloy einsammeln).
- Einzelne bewertete Funde maschinenlesbar ausnehmen: Trivy versteht
  OpenVEX-Dokumente (`--vex`). Jede Aussage mit Begründung und Ablaufdatum.
