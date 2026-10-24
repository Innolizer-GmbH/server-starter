# Baustein: Einen Dienst hinzufügen

Wie ein neuer Dienst (Nextcloud, Vaultwarden, eine eigene App) als
Docker-Compose-Stack dazukommt.

## Aufbau

```
/opt/stacks/<dienst>/
  compose.yml        aus Template, Modus 0644
  .env               Secrets aus ansible-vault, Modus 0600
  config/            weitere Konfiguration, falls nötig
```

Ausgerollt über eine Rolle pro Dienst (oder eine generische Rolle mit einer
Liste von Diensten). Danach `systemctl enable --now compose@<dienst>`, damit
der Stack beim Boot in der richtigen Reihenfolge startet.

## Checkliste

**Image**
- [ ] Kleinste verfügbare Variante: distroless/scratch, dann Alpine, dann
      `-slim`, sonst Standard (im Kommentar festhalten, dass es nichts
      Kleineres gibt).
- [ ] Exakte Version: `docker pull <image>:latest`, dann
      `docker inspect <image>:latest --format '{{ index .Config.Labels "org.opencontainers.image.version" }}'`,
      diese Version festschreiben. Nie `:latest`, `:stable`, `:release`.
- [ ] Alle Teile eines Projekts (App, Worker, Datenbank-Migration) aus
      derselben Version.
- [ ] `trivy image --severity HIGH,CRITICAL <image>:<version>` und Ergebnis
      bewerten: gibt es eine neuere Version ohne den Fund, diese nehmen;
      sonst Begründung neben die Version schreiben.

**Netz**
- [ ] Web-Dienst: im Netz `traefik`, `expose:` statt `ports:`, Route in
      Traefik mit Security-Headern (siehe `traefik.md`).
- [ ] Muss doch ein Port auf den Host: `"127.0.0.1:<port>:<port>"`. Bewusst
      öffentlich nur mit Eintrag in `docker_firewall_public_ports` und
      `firewall_open_ports`.
- [ ] Datenbank in einem eigenen Netz mit `internal: true`, nicht im Netz
      `traefik`.

**Secrets**
- [ ] Nur in `.env` (Modus 0600), Werte aus `vault_*`-Variablen.
- [ ] Nie im `environment:`-Block der Compose-Datei. Die Datei ist für alle
      User lesbar.

**Container-Härtung** (bei öffentlich erreichbaren Diensten)
- [ ] `security_opt: [no-new-privileges:true]`
- [ ] `cap_drop: [ALL]`, nur nötige `cap_add` mit Begründung
- [ ] `read_only: true`, wo der Dienst es verträgt
- [ ] Kein `docker.sock` mounten
- [ ] Healthcheck definieren, wo es geht: `compose@` startet mit
      `docker compose up --wait` und wartet, bis jeder Container mit
      Healthcheck "healthy" meldet. Achtung bei distroless- und
      scratch-Images: Sie haben keine Shell und kein curl, ein Healthcheck wie
      `curl -f http://localhost/` scheitert dort immer, der Container bleibt
      "unhealthy" und `compose@` meldet bei jedem Boot einen Fehler. Dort nur
      einen Healthcheck setzen, wenn das Image ein eigenes Prüfprogramm
      mitbringt (steht in der Doku des Images), sonst keinen und den Dienst im
      Monitoring von außen prüfen.

**Datenbank PostgreSQL**
- [ ] Alpine-Image mit ICU-Collation initialisieren:
      `POSTGRES_INITDB_ARGS: "--locale-provider=icu --icu-locale=en-US --encoding=UTF8"`.
      musl (Alpine) kennt keine Locales: ohne ICU sortiert die Datenbank wie
      `C`, obwohl der Katalog etwas anderes behauptet.
- [ ] Ein laufendes Debian-Postgres nie per Tag-Wechsel auf Alpine
      umstellen. Indizes sind nach der alten Sortierung gebaut; Zeilen
      werden dann still nicht mehr gefunden. Nur per Dump und Restore.
- [ ] Major-Upgrade (z. B. 17 auf 18) nur per Dump/Restore oder
      `pg_upgrade`, nie durch Tag-Wechsel.

**Betrieb**
- [ ] Daten ins Backup (Datenbank als Dump, nicht die Volume-Dateien im
      laufenden Betrieb). Siehe `backup.md`.
- [ ] Prüfung im Monitoring. Siehe `monitoring.md`.
- [ ] Eintrag in `docs/umgebung.md` (Tabelle Dienste).

## Prüfen

- Von außen aufrufen, nicht nur `docker ps`. Ein Container kann "Up" sein
  und trotzdem in einer Neustart-Schleife hängen oder Fehler liefern.
- `docker inspect <container> --format '{{.RestartCount}}'` sollte 0 sein.
- Nach einer Änderung an `.env` oder Konfiguration:
  `docker compose up -d --force-recreate`. Ein bloßes `up -d` übernimmt
  geänderte Dateien nicht immer.
- `ansible-playbook playbooks/audit.yml`: keine Container-Ports auf allen
  Adressen.
