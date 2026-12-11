# Mitmachen

Danke, dass du etwas beitragen willst. Ein paar Regeln, damit `main` immer
ein Stand bleibt, den andere gefahrlos gegen ihre Server laufen lassen
können.

## Ablauf

1. Eigener Branch, nie direkt auf `main` pushen.
2. Pull Request mit kurzer Beschreibung: was, warum, wie getestet.
3. Die CI muss grün sein (Lint, init-vault, Ende-zu-Ende-Tests für frische
   und bestehende Server). Ohne grüne CI lässt GitHub den Merge nicht zu.
4. Gemergt wird nur von der Innolizer GmbH, als Squash-Merge. Wer mergt,
   schaut sich den Pull Request vorher an.

## Lokal testen

```bash
ansible-lint
for p in playbooks/*.yml; do ansible-playbook --syntax-check "$p"; done
tests/run.sh                  # frischer Server, braucht Docker
tests/run-existing.sh         # Übernahme eines bestehenden Servers
```

## Worauf es ankommt

Die Regeln in `CLAUDE.md` gelten für Menschen genauso. Die wichtigsten:

- **Nie aussperren.** Neue Gefahren für den Zugang per `assert` im Code
  abfangen, nicht nur dokumentieren.
- **Nicht raten.** Versionen und Optionen nachschlagen, Grenzwerte mit Quelle.
- **Idempotent.** Ein zweiter Lauf meldet `changed=0`; die Tests prüfen das.
- **Text:** Deutsch mit echten Umlauten, keine typografischen Zeichen
  (Gedankenstriche, geschwungene Anführungszeichen). Commit-Messages auf
  Englisch im Stil von Conventional Commits.
