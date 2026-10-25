# Einen bestehenden Server übernehmen

Auf einem Server, der schon läuft, kann die Grundabsicherung Schaden
anrichten, wenn man sie einfach ausrollt: weitere Admins aussperren,
Dienste hinter der Firewall abschneiden, Docker neu starten. Dieses Kapitel
beschreibt den sicheren Weg. Mit Claude Code führt `/server-review` durch
genau diese Schritte.

## 1. Bestand erfassen

```bash
ansible-playbook playbooks/discover.yml -l altserver -e ansible_user=<dein-user>
# bei sudo mit Passwort zusätzlich: --ask-become-pass
```

Das Playbook ändert nichts. Es legt auf deinem Rechner ab:

- `docs/server/altserver.md` - Bericht: Ist gegen Soll, mit Befunden
- `docs/server/altserver.discover.json` - Rohdaten

Gesammelt werden nur Metadaten: SSH-Schlüssel als Fingerprint, keine
Passwörter, keine Inhalte von `.env`-Dateien. Der Bericht nennt trotzdem
User, Ports und Dienste; behandle ihn wie interne Doku.

## 2. Befunde verstehen

| Kategorie | Bedeutung |
|---|---|
| **[Übernahme]** | Würde beim Ausrollen jemanden aussperren oder einen Dienst unterbrechen. Braucht vorher eine Entscheidung. |
| **[Sicherheit]** | Lücke, die die Baseline schließt. |
| **[Betrieb]** | Updates, Backup, Zeit, Platte. |

## 3. Entscheidungen ins Inventar

In `inventory/host_vars/altserver.yml`:

| Befund | Einstellung |
|---|---|
| Weiterer User mit Schlüssel, soll bleiben | `ssh_allow_users_extra: [deploy]` |
| Weiterer User mit Schlüssel, soll raus | `ssh_lockout_ok_users: [alt]` oder `admin_remove_users: [alt]` |
| Dienst lauscht öffentlich, soll erreichbar bleiben | `firewall_open_ports` |
| Dienst lauscht öffentlich, soll zu | an `127.0.0.1` binden, oder `firewall_close_ok_ports: [9000]` |
| Container veröffentlicht Ports | `docker_firewall_public_ports`, zuerst mit `docker_firewall_log_only: true` |
| Bestehender Admin soll `admin_user` werden | `admin_user: <name>`, seine Schlüssel vollständig in `admin_ssh_keys` |

`admin_ssh_keys` setzt `authorized_keys` des Admin-Users **exakt**. Vergleiche
die Fingerprints im Bericht mit den Schlüsseln, die du einträgst
(`ssh-keygen -lf datei.pub`). Was fehlt, ist nach dem Lauf weg.

## 4. Rolle für Rolle ausrollen

Immer mit offener zweiter SSH-Sitzung, immer zuerst als Vorschau:

```bash
ansible-playbook playbooks/site.yml -l altserver --tags <tag> --check --diff
ansible-playbook playbooks/site.yml -l altserver --tags <tag>
```

Reihenfolge:

1. `updates`, `sysctl` - ändern nichts am Zugang
2. `admin_user`, `breakglass` - neuer Zugang mit Login-Test
3. `ssh` - erst wenn der neue Zugang nachweislich geht
4. `fail2ban`
5. `firewall` - im Wartungsfenster, wenn Dienste betroffen sind
6. `docker`, `docker_firewall` - im Wartungsfenster (Docker startet neu)
7. `backup`, Monitoring

Nach jedem Schritt prüfen: Kommen alle rein, die sollen? Antworten die
Dienste? Laufen die Container?

## Was die Rollen von sich aus verhindern

Diese Prüfungen brechen ab, **bevor** etwas geändert wird. Ein Abbruch ist
kein Fehler, sondern eine offene Entscheidung:

| Rolle | Bricht ab, wenn |
|---|---|
| `ssh_hardening` | ein User mit SSH-Schlüssel nicht in `ssh_allow_users` steht (wäre durch `AllowUsers` ausgesperrt) |
| `firewall` | firewalld aktiv ist, oder beim ersten Einschalten von UFW ein Dienst öffentlich lauscht, der nicht in `firewall_open_ports` steht |
| `admin_user` | im Modus `password` kein sudo-Passwort gesetzt ist |
| `docker_firewall` | ein Netz oder Port in den Listen ungültig ist |

Und was sie bewusst nicht anfassen:

- **Docker aus dem Ubuntu-Paket `docker.io`** bleibt; die Rolle installiert
  kein `docker-ce` darüber und verwaltet nur die Konfiguration.
- **Eine eigene `/etc/docker/daemon.json`** bleibt erhalten. Die Rolle setzt
  nur `log-driver`, `log-opts`, `default-address-pools` und, ohne Swarm,
  `live-restore`.
- **Andere User, Cronjobs, Dienste und Compose-Projekte** bleiben, wie sie
  sind. Sie in die Verwaltung zu holen, ist ein eigener Schritt
  (`docs/bausteine/dienst.md`).

## 5. Danach

```bash
ansible-playbook playbooks/audit.yml -l altserver
ansible-playbook playbooks/discover.yml -l altserver
```

Der neue Bericht sollte keine [Übernahme]- und [Sicherheit]-Befunde mehr
enthalten, außer denen, die du bewusst so entschieden hast. Die
Entscheidungen mit Begründung gehören in `docs/umgebung.md`.

Denselben Weg kannst du regelmäßig als **Drift-Check** gehen, etwa alle drei
Monate: `discover.yml` laufen lassen und den Bericht per Git mit dem
letzten vergleichen.
