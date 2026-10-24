# Ansible-Grundlagen

Ansible beschreibt, wie ein Server aussehen soll, und stellt diesen Zustand
per SSH her. Auf dem Server muss nichts installiert sein außer SSH und Python
(bei Ubuntu immer da). Du brauchst fünf Begriffe.

## Die fünf Begriffe

**Inventar** (`inventory/hosts.ini`): Liste deiner Server, gruppiert.

```ini
[servers]
web01 ansible_host=203.0.113.10
```

**Variablen** (`inventory/group_vars/`, `inventory/host_vars/`): Einstellungen.
Je spezifischer, desto stärker:

```
roles/*/defaults/main.yml       Default der Rolle (schwächste Stufe)
inventory/group_vars/all.yml    für alle Server
inventory/group_vars/web.yml    für die Gruppe [web]
inventory/host_vars/web01.yml   für genau einen Server
-e key=value                    auf der Kommandozeile (stärkste Stufe)
```

**Task**: ein einzelner Schritt, z. B. "Paket fail2ban ist installiert".
Tasks beschreiben einen Zustand, keinen Befehl. Ist der Zustand schon
erreicht, tut Ansible nichts und meldet `ok` statt `changed`.

**Rolle** (`roles/<name>/`): ein Bündel Tasks zu einem Thema, mit eigenen
Defaults, Vorlagen und Handlern.

```
roles/fail2ban/
  defaults/main.yml     Variablen mit Default und Erklärung
  tasks/main.yml        Was die Rolle tut
  templates/            Dateivorlagen (Jinja2)
  handlers/main.yml     Aktionen nach Änderungen, z. B. Dienst neu starten
```

**Playbook** (`playbooks/*.yml`): verbindet Server mit Rollen.

## Die wichtigsten Befehle

```bash
# Was würde sich ändern? (ändert nichts)
ansible-playbook playbooks/site.yml --check --diff

# Nur ein Server
ansible-playbook playbooks/site.yml -l web01

# Nur ein Teil, über Tags (siehe playbooks/site.yml)
ansible-playbook playbooks/site.yml -l web01 --tags firewall

# Ein einzelner Befehl auf allen Servern
ansible all -m ansible.builtin.command -a "uptime"

# Welche Variablen sieht ein Server?
ansible-inventory --host web01
```

## Idempotenz: warum du site.yml beliebig oft ausführen kannst

Jeder Task prüft zuerst, ob der Zielzustand schon besteht. Ein zweiter Lauf
auf einem unveränderten Server meldet deshalb `changed=0`. Das ist die
Grundlage für alles Weitere:

- Hat jemand von Hand etwas verändert, stellt der nächste Lauf den
  Soll-Zustand wieder her.
- Meldet ein zweiter Lauf trotzdem Änderungen, ist eine Rolle fehlerhaft.

## Handler

Ein Handler läuft nur, wenn ein Task ihn mit `notify` auslöst und sich
dabei etwas geändert hat, und zwar einmal am Ende des Laufs. Beispiel: die
sshd-Konfiguration ändert sich, der Handler startet sshd neu.

`ansible.cfg` setzt `force_handlers = True`. Ohne diese Einstellung verfallen
ausgelöste Handler, wenn später im Lauf ein Task scheitert. Die Datei ist
dann geändert, der Dienst läuft aber noch mit der alten Konfiguration, und
der nächste Lauf sieht keinen Grund mehr für einen Neustart.

## Secrets mit ansible-vault

Schon die Grundabsicherung braucht ein Secret: das sudo-Passwort des
Admin-Users. `scripts/init-vault.sh` richtet alles ein:

- legt das Vault-Passwort in `~/.vault_pass_server_starter` an (nur für
  dich lesbar, nicht im Repo) und trägt die Datei in `ansible.cfg` ein,
- erzeugt ein zufälliges Admin-Passwort und legt es verschlüsselt in
  `inventory/group_vars/all/vault.yml` ab.

Das Skript zeigt das Passwort nicht an. Du siehst es dir in deinem eigenen
Terminal an und speicherst es im Passwort-Manager, zusammen mit dem
Vault-Passwort:

```bash
ansible-vault view inventory/group_vars/all/vault.yml
cat ~/.vault_pass_server_starter
```

Geht das Vault-Passwort verloren, lässt sich `vault.yml` nicht mehr öffnen.

Spätere Secrets (Datenbank-Passwörter, API-Tokens) kommen in dieselbe Datei:

```bash
ansible-vault edit inventory/group_vars/all/vault.yml
```

Ansible liest beide Dateien in `group_vars/all/`: `main.yml` im Klartext
und `vault.yml` verschlüsselt.

Konvention: in `vault.yml` stehen nur Variablen mit Präfix `vault_`, in
`main.yml` wird darauf verwiesen (`db_password: "{{ vault_db_password }}"`).
So findest du per Suche, wo ein Secret verwendet wird, ohne die
verschlüsselte Datei zu öffnen.
