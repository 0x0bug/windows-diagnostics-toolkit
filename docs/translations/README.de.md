# Windows Diagnostics Toolkit (WDT) – Windows-Diagnose

[English](../../README.md) · [Русский](README.ru.md) · **Deutsch** · [Español](README.es.md) · [Français](README.fr.md) · [Português (Brasil)](README.pt-br.md) · [简体中文](README.zh-cn.md) · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> Nur die Dokumentation ist übersetzt. Die Benutzeroberfläche, Parameter und Beschriftungen der Berichte bleiben englischsprachig. Die zusätzlichen Übersetzungen sind nicht im Release-ZIP enthalten.

Windows Diagnostics Toolkit (WDT) ist ein kostenloses, quelloffenes PowerShell-Diagnosewerkzeug für Windows 10 und 11, das nur lesend arbeitet. Es fasst Systemzustand, Leistung, Netzwerk, Sicherheit, Ereignisprotokolle und Absturzhinweise in einem lokalen Supportbericht mit einer Befundübersicht und optionalem Datenschutzmodus zusammen.

Für IT-Support, Helpdesks und Systemadministratoren, die Windows-Probleme untersuchen möchten, bevor sie Systemeinstellungen ändern. Keine Installation, keine Laufzeitabhängigkeiten von Drittanbietern, keine Telemetrie und kein Hochladen von Berichten.

[Offizielle Website](https://wdt.digital/de/) · [Anleitungen zur Fehlerbehebung](https://wdt.digital/de/cases/) · [Beispiel eines Supportberichts (EN)](https://wdt.digital/sample-report/) · [Problem melden](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## Schnellstart

Erfordert Windows 10/11 und Windows PowerShell 5.1 oder PowerShell 7+. Keine Fremdmodule; Administratorrechte sind optional.

```powershell
irm https://wdt.digital/run.ps1 | iex
```

Das Startskript lädt die festgelegte Version `v0.2.0-beta.4` herunter, prüft die SHA-256-Prüfsumme der ZIP-Datei und startet das Werkzeug ohne Installation aus einem temporären Ordner.

**Vertrauensgrenze:** Die SHA-256-Prüfung schützt das heruntergeladene Release-ZIP, nicht `run.ps1`. Auf besonders schutzbedürftigen Systemen zuerst das Startskript überprüfen; siehe [Installation und Quellcodeprüfung](../usage.md#installation) (EN).

**Manueller Download und Überprüfung:** [ZIP herunterladen](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [SHA-256-Prüfsumme](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [Versionshinweise](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). Vor dem Entpacken den SHA-256-Wert des Archivs mit der veröffentlichten Prüfsumme vergleichen. Anschließend `Invoke-WindowsDiagnostics.ps1` aus dem entpackten Verzeichnis starten. Siehe [manueller Download und Überprüfung](../usage.md#manual-download-and-verification) (EN).

Ein Start ohne Parameter öffnet die interaktive Terminaloberfläche (TUI), sofern eine Terminaleingabe verfügbar ist. Die empfohlenen Diagnosen, der Datenschutzmodus und der Markdown-Export sind standardmäßig aktiviert.

## Was WDT prüft

| Modul | Erfasste Informationen |
| --- | --- |
| System | Windows, Hardware, GPU-Treiberdaten, Geräteprobleme, Arbeitsspeicher und Betriebszeit |
| Security | Defender, Firewall, Secure Boot, TPM und BitLocker |
| Performance | CPU, Arbeitsspeicher, Auslagerungsdatei und Prozessaktivität |
| Network | Adapter, DNS, Routen, Proxy und Erreichbarkeit |
| Time | Uhr, Zeitzone sowie Quelle und Status des Windows-Zeitdienstes |
| Disk | Datenträgerstatus, Zuverlässigkeitszähler und freier Speicherplatz |
| Crashes | Anwendungsfehler, Hänger, BugChecks und Dump-Metadaten |
| Events | Gruppierte System- und Anwendungsereignisse |
| Services | Dienste, Autostarteinträge und geplante Aufgaben |
| Updates | Installierte Updates, Fehler und Hinweise auf erforderliche Neustarts |

Berichte werden als TXT mit optionalem Markdown-Export erstellt. Erweiterte Abläufe umfassen [JSON-Snapshots und Offline-Vergleiche](../usage.md#structured-snapshots-and-offline-comparison) sowie [Zeitachsen für Vorfälle](../usage.md#incident-investigation-by-symptom-and-time) (EN).

![Interaktive Diagnoseübersicht von WDT](https://wdt.digital/assets/tui-wide-real.png)

## Befehlszeilenmodus

Aus einem entpackten Release oder einer [lokalen Kopie des Quellcodes](../usage.md#installation) (EN):

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Für die in Windows integrierte PowerShell, auch wenn die Skriptausführung durch Richtlinien unterbunden ist:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

Die Umgehung der Ausführungsrichtlinie gilt nur für diesen Prozess. TUI-Berichte werden standardmäßig in `.\WindowsDiagnosticsReports` abgelegt, CLI-Berichte im aktuellen Verzeichnis. Mit `-OutputDirectory` lässt sich ein anderer Ordner wählen.

## Datenschutz und Sicherheit

WDT schreibt lokale Berichte, ohne die Windows-Konfiguration zu ändern. Es gibt keine automatischen Reparaturen, Telemetrie oder Berichtsuploads. Netzwerkprüfungen können DNS-, TCP- und ICMP-Proben ausführen; externe Proben mit `-NoExternalNetworkTests` deaktivieren.

Der Datenschutzmodus blendet typische Identifikatoren in zusammengefassten Berichten aus. Die Ausgaben einzeln gestarteter Skripte bleiben unverändert. Berichte vor der Weitergabe kontrollieren: beliebige vertrauliche Texte in Ereignisprotokollmeldungen können enthalten bleiben.

Befunde und Erfassungsstatus sind getrennt zu betrachten: Eine Warnung ist kein Ausführungsfehler, und fehlende Daten beweisen keinen einwandfreien Systemzustand. Siehe [Befunde und Exitcodes](../usage.md#findings-and-exit-codes) (EN).

## Dokumentation (Englisch)

| Leitfaden | Inhalt |
| --- | --- |
| [Benutzerhandbuch](../usage.md) | TUI-Bedienung, Optionen, Modulreferenz und Fehlerbehebung |
| [Berichtsbeispiel](../report-example.md) | Anonymisierte Auszüge aus lokalen TXT- und Markdown-Berichten |
| [Entwicklung integrierter Module](../module-authoring.md) | Modulmanifeste, Datenverträge und Sicherheitsprüfungen |
| [Mitwirken](../../CONTRIBUTING.md) | Entwicklung, Validierung und Pull Requests |
| [Sicherheitsrichtlinie](../../SECURITY.md) | Vertrauensgrenzen, Datenschutz und Meldung von Schwachstellen |
| [Release-Verifikation](../release-verification.md) | Checkliste für Paketierung, Bereitstellung und Client-Kompatibilität |
| [Verhaltenskodex](../../CODE_OF_CONDUCT.md) | Richtlinien für die Community |
