# Baustein: Zugang

Wer kommt wie auf die Server? Die Grundabsicherung liefert einen Admin-User
mit Schlüssel-Login. Dieser Baustein erweitert das je nach Bedarf.

## Mehrere Admins

Ab zwei Personen: **ein User pro Person**. Nur dann lässt sich ein Zugang
einzeln entziehen, und im Log steht, wer etwas getan hat.

Umbau der Rolle `admin_user` auf eine Liste:

```yaml
admins:
  - name: anna
    keys:
      - "ssh-ed25519 AAAA... anna@laptop"
  - name: ben
    keys:
      - "sk-ssh-ed25519@openssh.com AAAA... ben@yubikey"
admins_removed: [carl]     # werden gelöscht
```

Worauf es ankommt:
- `ssh_allow_users` aus der Liste ableiten.
- Ausgeschiedene Personen aktiv entfernen (`state: absent`), nicht nur aus
  der Liste streichen. Sonst bleibt der User mit seinen Schlüsseln stehen.
- `ansible_user` muss weiterhin ein gültiger Admin sein; der bestehende
  `assert` in `ssh_hardening` schützt davor, sich selbst auszusperren.
- Jede Person mindestens zwei Schlüssel (z. B. Laptop plus Hardware-Schlüssel).

## Notfallzugang (Break-Glass)

Empfohlen für jeden Server. Ein zweiter User `emergency` mit eigenem
Schlüssel, der im Alltag nie benutzt wird. Rolle `breakglass`, Schalter
`breakglass_enabled`.

Wofür: Der Alltags-Schlüssel ist weg (Laptop verloren), `admin_user` ist
kaputt konfiguriert, ein Fehler in `admin_ssh_keys` hat alle ausgesperrt.

Umsetzung:
- Eigenes Schlüsselpaar, z. B. `ssh-keygen -t ed25519 -f emergency -C emergency`.
  Den privaten Schlüssel offline aufbewahren: im Passwort-Manager (als
  Dokument), auf einem Hardware-Schlüssel in der Schublade oder ausgedruckt im
  Tresor. Nicht im Alltags-Agent.
- Öffentlichen Teil in `breakglass_ssh_keys`. Die Rolle bricht ab, wenn
  derselbe Schlüssel auch in `admin_ssh_keys` steht: ein Notzugang mit dem
  Alltags-Schlüssel fällt mit ihm aus.
- `emergency` kommt automatisch in `AllowUsers` und hat **sudo ohne
  Passwort**. Ein Notzugang, bei dem sudo nach einem Passwort fragt, das
  niemand kennt, ist wirkungslos.
- Optional ein Passwort nur für die Provider-Konsole
  (`breakglass_password_hash`, Hash mit `openssl passwd -6`, verschlüsselt im
  Inventar). Passwort-Login über SSH bleibt trotzdem aus.
- **Einmal ausprobieren**, bevor du ihn brauchst:
  `ssh -i emergency -o IdentitiesOnly=yes emergency@<server> sudo -n true`.
  `playbooks/audit.yml` prüft, dass User, Schlüssel und AllowUsers stimmen.
- Jeder Login als `emergency` ist ein Ereignis: im Journal
  (`journalctl _COMM=sshd | grep emergency`) und, mit dem Baustein
  Logging, zentral sichtbar.

## SSH nur über VPN

Ist der Server über ein VPN erreichbar, muss Port 22 nicht öffentlich sein.
Das ist die wirksamste einzelne Maßnahme gegen Angriffe auf SSH.

| Lösung | Passt für |
|---|---|
| WireGuard direkt | Ein, zwei Server, kein zusätzlicher Dienst, Schlüssel von Hand verteilt |
| NetBird | Mehrere Server und Personen, Anmeldung über eigenen Identity-Provider, selbst hostbar |
| Tailscale / Headscale | Wie NetBird; Tailscale als Dienst, Headscale als selbst gehosteter Koordinationsserver |

Bei Dienstleistern für Kunden: klären, ob ein US-Dienst als
Koordinationsserver in Frage kommt oder selbst gehostet werden muss.

Umsetzung:
1. VPN einrichten und den Login über die VPN-Adresse testen.
2. VPN-Netz in `trusted_networks` (damit auch nie von fail2ban/CrowdSec gesperrt).
3. In der Rolle `firewall` die globale SSH-Freigabe durch eine Freigabe nur
   aus dem VPN-Netz ersetzen, als Schalter (`ssh_public: false`).
4. **Notzugang testen**, bevor Port 22 öffentlich zugeht: Provider-Konsole
   oder Rescue-System. Fällt das VPN aus, ist das der einzige Weg.

Falle: Leitet ein VPN-Router mit NAT weiter, sieht der Server dessen Adresse,
nicht die des Admins. Dann muss diese Adresse in die Allowlists. Ohne NAT
(Routing) bleibt die VPN-Adresse des Admins sichtbar.

## SSH-Geofence

SSH nur aus bestimmten Ländern zulassen. Hält einen Großteil der
automatisierten Angriffe fern, ersetzt aber kein VPN.

Bewährte Umsetzung:
- ipset mit den Netzen der erlaubten Länder (Quelle z. B. ipdeny.com),
  täglich per systemd-Timer aktualisiert.
- Neues Set erst bauen, auf Plausibilität prüfen (Mindestzahl Einträge),
  dann atomar tauschen (`ipset swap`). Ein fehlgeschlagener Download darf nie
  zu einem leeren Set führen, sonst ist SSH für alle zu.
- Set beim Boot von Platte laden, bevor UFW startet.
- Regel in `/etc/ufw/before.rules`: erst Ausnahmen (eigene Netze), dann DROP
  für alles außerhalb des Sets. Zuerst einige Tage nur protokollieren.
- **IPv6 nicht vergessen.** Ein Set nur für IPv4 lässt SSH über IPv6 offen.
  Entweder ein zweites Set mit `family inet6` und derselbe Block in
  `before6.rules`, oder IPv6 für SSH ganz sperren.

## Später: SSH-Zertifikate

Ab mehreren Personen und vielen Servern lohnt sich eine SSH-CA
(z. B. step-ca mit Anmeldung über einen Identity-Provider). Statt Schlüssel
auf jeden Server zu verteilen, vertrauen die Server der CA, und Zertifikate
laufen nach Stunden ab. Ein ausgeschiedener Mitarbeiter verliert den Zugang
automatisch.

Das ist ein eigenes Projekt: die CA wird zum kritischen Dienst, braucht einen
Notzugang ohne CA (Break-Glass-User mit eigenem Schlüssel) und eine Uhr, die
stimmt. Erst angehen, wenn der Rest läuft.
