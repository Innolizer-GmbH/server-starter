#!/usr/bin/env python3
"""Bestandsaufnahme eines Servers. Liest nur, ändert nichts.

Gibt ein JSON-Objekt auf stdout aus. Läuft als root (für sudoers, sshd -T,
Schlüssel aller User). Gesammelt werden nur Metadaten, nie Geheimnisse:
Schlüssel als Fingerprint, keine Inhalte von .env-Dateien, keine Passwörter.

Aufgerufen von playbooks/discover.yml.
"""
import glob
import json
import os
import pwd
import re
import shutil
import subprocess


def run(cmd, timeout=30):
    """Befehl ausführen, (rc, stdout) zurück. Fehlt das Programm: (127, '')."""
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return 127, ""


def active(unit):
    return run(["systemctl", "is-active", unit])[1].strip() == "active"


def enabled(unit):
    return run(["systemctl", "is-enabled", unit])[1].strip() == "enabled"


def os_info():
    info = {}
    try:
        with open("/etc/os-release") as f:
            for line in f:
                k, _, v = line.strip().partition("=")
                info[k] = v.strip('"')
    except OSError:
        pass
    _, upgradable = run(["apt-get", "-s", "-o", "Debug::NoLocking=1", "upgrade"])
    return {
        "name": info.get("PRETTY_NAME", ""),
        "id": info.get("ID", ""),
        "version": info.get("VERSION_ID", ""),
        "kernel": os.uname().release,
        "upgradable": len(re.findall(r"^Inst ", upgradable, re.M)),
        "reboot_required": os.path.exists("/var/run/reboot-required"),
        # "none" auf VMs und echter Hardware, sonst z. B. "lxc", "docker"
        "container": run(["systemd-detect-virt", "--container"])[1].strip() or "none",
    }


def fingerprints(path):
    """Fingerprints der Schlüssel in einer authorized_keys-Datei."""
    rc, out = run(["ssh-keygen", "-lf", path])
    if rc != 0:
        return []
    keys = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            keys.append({"bits": parts[0], "fingerprint": parts[1],
                         "comment": " ".join(parts[2:-1]), "type": parts[-1].strip("()")})
    return keys


def users():
    nologin = ("/usr/sbin/nologin", "/sbin/nologin", "/bin/false", "/usr/bin/false", "")
    result = []
    for u in pwd.getpwall():
        keyfiles = [f for f in glob.glob(os.path.join(u.pw_dir, ".ssh", "authorized_keys*"))
                    if os.path.isfile(f)]
        keys = [k for f in keyfiles for k in fingerprints(f)]
        if u.pw_shell in nologin and not keys:
            continue
        if u.pw_uid < 1000 and u.pw_name != "root" and not keys:
            continue
        rc, sudo = run(["sudo", "-l", "-U", u.pw_name])
        rc_pw, shadow = run(["passwd", "-S", u.pw_name])
        status = shadow.split()[1] if len(shadow.split()) > 1 else "?"
        result.append({
            "name": u.pw_name,
            "uid": u.pw_uid,
            "shell": u.pw_shell,
            "keys": keys,
            # P = Passwort gesetzt, L = gesperrt, NP = kein Passwort
            "password": status,
            "sudo": "nopasswd" if "NOPASSWD" in sudo else
                    ("password" if re.search(r"\(ALL(:ALL)?\)\s+ALL", sudo) else "none"),
        })
    return result


def sudoers_files():
    files = ["/etc/sudoers"] + sorted(glob.glob("/etc/sudoers.d/*"))
    return [f for f in files if os.path.isfile(f)]


def sshd():
    rc, out = run(["/usr/sbin/sshd", "-T"])
    want = ("port", "permitrootlogin", "passwordauthentication", "kbdinteractiveauthentication",
            "pubkeyauthentication", "allowusers", "allowgroups", "x11forwarding",
            "allowtcpforwarding", "allowagentforwarding", "authenticationmethods",
            "trustedusercakeys", "maxauthtries")
    conf = {}
    for line in out.splitlines():
        k, _, v = line.partition(" ")
        if k in want:
            conf.setdefault(k, []).append(v)
    dropins = sorted(os.path.basename(f) for f in glob.glob("/etc/ssh/sshd_config.d/*.conf"))
    return {"effective": {k: " ".join(v) for k, v in conf.items()}, "dropins": dropins}


def listening():
    rc, out = run(["ss", "-tulpnH"])
    ports = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 5:
            continue
        proto, local = parts[0], parts[4]
        addr, _, port = local.rpartition(":")
        procs = re.findall(r'\("([^"]+)"', line)
        ports.append({
            "proto": proto,
            "address": addr.strip("[]"),
            "port": int(port) if port.isdigit() else port,
            "process": procs[0] if procs else "",
        })
    # Doppelte Einträge (IPv4/IPv6, mehrere Worker) zusammenfassen
    seen, unique = set(), []
    for p in ports:
        key = (p["proto"], p["address"], p["port"], p["process"])
        if key not in seen:
            seen.add(key)
            unique.append(p)
    return sorted(unique, key=lambda p: (p["port"] if isinstance(p["port"], int) else 0, p["proto"]))


def firewall():
    rc, ufw = run(["ufw", "status", "verbose"])
    rc_nft, nft = run(["nft", "list", "tables"])
    return {
        "ufw_installed": shutil.which("ufw") is not None,
        "ufw_active": "Status: active" in ufw,
        "ufw_status": ufw.strip(),
        "firewalld_active": active("firewalld"),
        "nftables_service_enabled": enabled("nftables"),
        "nft_tables": [l.replace("table ", "") for l in nft.splitlines() if l.startswith("table ")],
    }


def docker():
    if not shutil.which("docker"):
        return {"installed": False}
    pkgs = []
    for pkg in ("docker-ce", "docker.io", "podman-docker", "containerd.io", "containerd"):
        rc, out = run(["dpkg-query", "-W", "-f=${Status}", pkg])
        if "install ok installed" in out:
            pkgs.append(pkg)
    daemon = None
    if os.path.isfile("/etc/docker/daemon.json"):
        try:
            with open("/etc/docker/daemon.json") as f:
                daemon = json.load(f)
        except (OSError, ValueError) as e:
            daemon = {"_error": str(e)}
    rc, ps = run(["docker", "ps", "-a", "--format", "{{json .}}"])
    containers = []
    for line in ps.splitlines():
        try:
            c = json.loads(line)
        except ValueError:
            continue
        containers.append({"name": c.get("Names"), "image": c.get("Image"),
                           "state": c.get("State"), "status": c.get("Status"),
                           "ports": c.get("Ports"),
                           "compose_project": (re.search(r"com\.docker\.compose\.project=([^,]+)",
                                                         c.get("Labels", "")) or [None, None])[1]})
    rc, info = run(["docker", "info", "--format",
                    "{{.Driver}}|{{.Swarm.LocalNodeState}}|{{.ServerVersion}}"])
    driver, swarm, version = (info.strip().split("|") + ["", "", ""])[:3]
    return {"installed": True, "packages": pkgs, "daemon_json": daemon, "storage_driver": driver,
            "swarm": swarm, "version": version, "containers": containers}


def services():
    def state(unit):
        return {"active": active(unit), "enabled": enabled(unit)}
    return {u: state(u) for u in ("fail2ban", "crowdsec", "crowdsec-firewall-bouncer",
                                   "unattended-upgrades", "apt-daily-upgrade.timer",
                                   "systemd-timesyncd", "chrony", "auditd", "nginx",
                                   "apache2", "caddy", "postgresql", "mysql", "mariadb")}


def backups():
    tools = [t for t in ("borgmatic", "borg", "restic", "duplicity", "rsnapshot", "kopia",
                         "rclone", "duplicati") if shutil.which(t)]
    rc, timers = run(["systemctl", "list-timers", "--all", "--no-legend", "--plain"])
    # dpkg-db-backup sichert nur die Paketdatenbank, das ist kein Backup der Daten.
    backup_timers = [l.split()[-2] if len(l.split()) >= 2 else l
                     for l in timers.splitlines()
                     if re.search(r"backup|borg|restic", l, re.I) and "dpkg-db-backup" not in l]
    cron = []
    for f in ["/etc/crontab"] + glob.glob("/etc/cron.d/*") + glob.glob("/var/spool/cron/crontabs/*"):
        try:
            with open(f) as fh:
                for line in fh:
                    # Nur Datei und Stichwort, nie die Zeile selbst: Cron-Zeilen
                    # enthalten oft Zugangsdaten (mysqldump -p..., *_PASSPHRASE=...,
                    # URLs mit Benutzer und Passwort).
                    m = re.search(r"backup|borg|restic|dump|rsync", line, re.I)
                    if m and not line.lstrip().startswith("#"):
                        cron.append(f"{f}: {m.group(0).lower()}")
        except OSError:
            continue
    return {"tools": tools, "timers": backup_timers, "cron": cron}


def disks():
    rc, out = run(["df", "-hPT", "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs", "-x", "overlay"])
    rows = []
    for line in out.splitlines()[1:]:
        p = line.split()
        if len(p) >= 7:
            rows.append({"mount": p[6], "type": p[1], "size": p[2], "used_pct": p[5]})
    return rows


def sysctl():
    keys = ("kernel.kptr_restrict", "kernel.dmesg_restrict", "kernel.unprivileged_bpf_disabled",
            "net.ipv4.conf.all.accept_redirects", "net.ipv4.conf.all.send_redirects",
            "net.ipv4.ip_forward", "fs.suid_dumpable")
    rc, out = run(["sysctl"] + list(keys))
    return dict(l.split(" = ", 1) for l in out.splitlines() if " = " in l)


def main():
    print(json.dumps({
        "os": os_info(),
        "users": users(),
        "sudoers_files": sudoers_files(),
        "sshd": sshd(),
        "listening": listening(),
        "firewall": firewall(),
        "docker": docker(),
        "services": services(),
        "backups": backups(),
        "disks": disks(),
        "sysctl": sysctl(),
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
