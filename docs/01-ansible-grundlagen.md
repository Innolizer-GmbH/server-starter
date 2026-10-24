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

Die Grundabsicherung braucht keine Secrets. Sobald du Dienste ergänzt
(Datenbank-Passwörter, API-Tokens), verschlüsselst du sie:

```bash
# Passwort-Datei anlegen (nicht ins Repo, steht in .gitignore)
openssl rand -base64 32 > ~/.vault_pass_server_baseline
chmod 600 ~/.vault_pass_server_baseline
# in ansible.cfg die Zeile vault_password_file einkommentieren

# Verschlüsselte Variablen-Datei anlegen und bearbeiten
ansible-vault create inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

Dafür `group_vars/all.yml` in einen Ordner umziehen:
`group_vars/all/main.yml` und `group_vars/all/vault.yml`. Ansible liest
beide.

Konvention: in `vault.yml` stehen nur Variablen mit Präfix `vault_`, in
`main.yml` wird darauf verwiesen (`db_password: "{{ vault_db_password }}"`).
So findest du per Suche, wo ein Secret verwendet wird, ohne die
verschlüsselte Datei zu öffnen.
