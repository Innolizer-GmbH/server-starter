# Unsere Umgebung

> Noch nicht ausgefüllt. In Claude Code `/onboarding` ausführen; der Workflow
> fragt die Punkte ab und füllt diese Datei.

Diese Datei beschreibt, wofür das Repo hier eingesetzt wird und welche
Entscheidungen getroffen wurden. Menschen und Claude lesen sie zuerst, bevor
sie etwas ändern.

## Steckbrief

| | |
|---|---|
| Server | |
| Anbieter / Betriebssystem | |
| Zweck | |
| Admins | |
| sudo (mit / ohne Passwort, Begründung) | |
| Admin-Netze (feste IP, VPN) | |
| Notzugang | |
| Domains / DNS-Anbieter | |
| Benachrichtigung an | |

## Server

| Name | Gruppe | Aufgabe | Öffentlich erreichbar |
|---|---|---|---|

## Bausteine

| Baustein | Status | Entscheidung und Begründung |
|---|---|---|
| Grundabsicherung | offen | |
| Notfallzugang (emergency) | offen | |
| Zugang (VPN, Geofence, mehrere Admins) | offen | |
| Backup | offen | Pflicht, sobald Daten auf dem Server liegen |
| Traefik mit Zertifikaten | offen | |
| CrowdSec | offen | |
| Coolify | offen | |
| Trivy-Scan | offen | an, sobald Docker an ist |
| Monitoring von außen | offen | |
| Logs und Metriken (Agenten) | offen | |
| Zentraler Loki/Prometheus/Grafana-Server | offen | nicht Teil dieses Repos |

Status: offen, geplant, umgesetzt, bewusst nicht.

## Dienste

| Dienst | Server | Adresse | Daten im Backup | Letzter Restore-Test |
|---|---|---|---|---|

Ein Dienst mit Daten gilt erst als umgesetzt, wenn "Daten im Backup" und
"Letzter Restore-Test" ausgefüllt sind.

## Backup

| | |
|---|---|
| Ziel | |
| Passphrase und Schlüssel liegen (außerhalb des Servers) | |
| Aufbewahrung | |
| Letzter vollständiger Restore-Test (Datum, Dauer, Ergebnis) | |

## Besondere Anforderungen

## Offene Punkte
