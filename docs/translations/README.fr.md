# Windows Diagnostics Toolkit (WDT) — diagnostic de Windows

[English](../../README.md) · [Русский](README.ru.md) · [Deutsch](README.de.md) · [Español](README.es.md) · **Français** · [Português (Brasil)](README.pt-br.md) · [简体中文](README.zh-cn.md) · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> Seule la documentation est traduite. L'interface, les paramètres et les libellés des rapports générés par l'outil restent en anglais. Les traductions supplémentaires ne sont pas incluses dans le ZIP de la version.

Windows Diagnostics Toolkit (WDT) est un outil de diagnostic PowerShell gratuit, open source et en lecture seule pour Windows 10 et 11. Il rassemble des informations sur l'état du système, les performances, le réseau, la sécurité, les journaux d'événements et les incidents dans un rapport local d'assistance Windows, avec un résumé des constatations et un mode de confidentialité facultatif.

Conçu pour les équipes d'assistance informatique, les centres de support et les administrateurs système qui souhaitent diagnostiquer Windows avant de modifier sa configuration. Aucune installation ni dépendance d'exécution tierce ; pas de télémétrie ni de téléversement des rapports.

[Site officiel](https://wdt.digital/fr/) · [Guides de dépannage](https://wdt.digital/fr/cases/) · [Exemple de rapport d'assistance (EN)](https://wdt.digital/sample-report/) · [Signaler un problème](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## Démarrage rapide

Nécessite Windows 10/11 et Windows PowerShell 5.1 ou PowerShell 7+. Aucun module tiers ; les droits d'administrateur sont facultatifs.

```powershell
irm https://wdt.digital/run.ps1 | iex
```

Le script de lancement télécharge la version précise `v0.2.0-beta.4`, vérifie l'empreinte SHA-256 du ZIP et exécute l'outil depuis un répertoire temporaire, sans installation.

**Limite de confiance :** la vérification SHA-256 protège le ZIP téléchargé de la version, et non `run.ps1`. Sur les systèmes sensibles, examiner d'abord le script de lancement ; voir [installation et examen du code source](../usage.md#installation) (EN).

**Téléchargement et vérification manuels :** [Télécharger le ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [Somme de contrôle SHA-256](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [Notes de version](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). Comparer le SHA-256 de l'archive à la somme de contrôle publiée avant de l'extraire, puis lancer `Invoke-WindowsDiagnostics.ps1` depuis le répertoire extrait. Voir [téléchargement et vérification manuels](../usage.md#manual-download-and-verification) (EN).

Un lancement sans paramètre ouvre l'interface interactive du terminal (TUI) lorsque la saisie au terminal est disponible. Les diagnostics recommandés, le mode de confidentialité et l'export Markdown sont activés par défaut.

## Éléments vérifiés

| Module | Informations collectées |
| --- | --- |
| System | Windows, matériel, informations sur le pilote GPU, problèmes de périphériques, mémoire et durée de fonctionnement |
| Security | Defender, pare-feu, Secure Boot, TPM et BitLocker |
| Performance | CPU, mémoire, fichier d'échange et activité des processus |
| Network | Cartes réseau, DNS, routes, proxy et accessibilité du réseau |
| Time | Horloge, fuseau horaire, source et état du service de temps Windows |
| Disk | État du stockage, compteurs de fiabilité et espace libre |
| Crashes | Défaillances et blocages d'applications, BugChecks et métadonnées des vidages mémoire |
| Events | Événements regroupés des journaux Système et Application |
| Services | Services, entrées de démarrage et tâches planifiées |
| Updates | Mises à jour installées, échecs et indicateurs de redémarrage |

Les rapports sont générés en TXT, avec export Markdown facultatif. Les fonctions avancées comprennent les [instantanés JSON et la comparaison hors ligne](../usage.md#structured-snapshots-and-offline-comparison), ainsi que les [chronologies d'incidents](../usage.md#incident-investigation-by-symptom-and-time) (EN).

![Tableau de bord de diagnostic interactif de WDT](https://wdt.digital/assets/tui-wide-real.png)

## Mode ligne de commande

Depuis une version extraite ou une [copie locale du code source](../usage.md#installation) (EN) :

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Pour Windows PowerShell intégré, y compris quand l'exécution des scripts est désactivée :

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

Le contournement de la stratégie d`exécution ne concerne que ce processus. Par défaut, les rapports TUI sont enregistrés dans `.\WindowsDiagnosticsReports` et les rapports CLI dans le répertoire courant. Utiliser `-OutputDirectory' pour choisir un autre dossier.

## Confidentialité et sécurité

WDT écrit des rapports locaux sans modifier la configuration de Windows. Pas de réparations automatiques, de télémétrie ni de téléversement des rapports. Les vérifications réseau peuvent effectuer des tests DNS, TCP et ICMP ; utiliser `-NoExternalNetworkTests` pour désactiver les tests externes.

Le mode de confidentialité masque les identifiants courants dans les rapports combinés. Les sorties des scripts exécutés individuellement ne sont pas anonymisées. Relire les rapports avant de les partager : du texte confidentiel peut subsister dans les messages des journaux d'événements.

Les constatations et l'état de la collecte sont distincts : un avertissement n'est pas un échec d'exécution, et l'absence de données ne prouve pas que le système fonctionne correctement. Voir [constatations et codes de sortie](../usage.md#findings-and-exit-codes) (EN).

## Documentation (en anglais)

| Guide | Contenu |
| --- | --- |
| [Guide d'utilisation](../usage.md) | Commandes de la TUI, options, référence des modules et dépannage |
| [Exemple de rapport](../report-example.md) | Extraits anonymisés de rapports TXT et Markdown locaux |
| [Développement des modules intégrés](../module-authoring.md) | Manifestes de modules, contrats de données et vérifications de sécurité |
| [Contribuer](../../CONTRIBUTING.md) | Développement, validation et pull requests |
| [Politique de sécurité](../../SECURITY.md) | Limites de confiance, confidentialité et signalement des vulnérabilités |
| [Vérification des versions](../release-verification.md) | Liste de contrôle : empaquetage, distribution et compatibilité des clients |
| [Code de conduite](../../CODE_OF_CONDUCT.md) | Règles de la communauté |
