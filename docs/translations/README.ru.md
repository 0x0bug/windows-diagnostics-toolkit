# Windows Diagnostics Toolkit (WDT) — диагностика Windows

[English](../../README.md) · **Русский** · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português (Brasil)](README.pt-br.md) · [简体中文](README.zh-cn.md) · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> Переведена только документация. Интерфейс утилиты, параметры и текстовые метки отчётов остаются на английском. Дополнительные переводы не входят в ZIP релиза.

Windows Diagnostics Toolkit (WDT) — бесплатная утилита с открытым исходным кодом для диагностики Windows 10 и 11 на PowerShell в режиме «только чтение». Она собирает сведения о состоянии системы, производительности, сети, безопасности, событиях Windows и сбоях в один локальный отчёт для техподдержки со сводкой результатов и необязательным режимом приватности.

Предназначена для специалистов IT-поддержки, службы поддержки пользователей и системных администраторов, которым нужно диагностировать Windows до изменения настроек. Установка и сторонние зависимости для выполнения не нужны; телеметрии и отправки отчётов нет.

[Официальный сайт](https://wdt.digital/ru/) · [Руководства по устранению неполадок](https://wdt.digital/ru/cases/) · [Пример отчёта для техподдержки (EN)](https://wdt.digital/sample-report/) · [Сообщить о проблеме](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## Быстрый запуск

Требуются Windows 10/11 и Windows PowerShell 5.1 или PowerShell 7+. Сторонние модули не нужны; права администратора необязательны.

```powershell
irm https://wdt.digital/run.ps1 | iex
```

Скрипт запуска загружает фиксированный релиз `v0.2.0-beta.4`, проверяет SHA-256 ZIP-архива и запускает утилиту из временной папки без установки.

**Границы доверия:** проверка SHA-256 защищает загруженный ZIP релиза, а не `run.ps1`. На системах, для которых безопасность особенно важна, сначала изучите исходный код скрипта запуска; см. [установку и проверку исходного кода](../usage.md#installation) (EN).

**Ручная загрузка и проверка:** [Скачать ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [Контрольная сумма SHA-256](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [Примечания к релизу](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). Сравните SHA-256 архива с опубликованной контрольной суммой перед распаковкой, затем запустите `Invoke-WindowsDiagnostics.ps1` из распакованной папки. См. [ручную загрузку и проверку](../usage.md#manual-download-and-verification) (EN).

Запуск без параметров открывает интерактивный терминальный интерфейс (TUI), если доступен ввод с терминала. По умолчанию включены рекомендуемые диагностические модули, режим приватности и экспорт в Markdown.

## Что проверяет WDT

| Модуль | Собираемые сведения |
| --- | --- |
| System | Windows, оборудование, данные видеодрайверов, проблемы устройств, память и время работы после загрузки |
| Security | Defender, брандмауэр, Secure Boot, TPM и BitLocker |
| Performance | CPU, память, файл подкачки и активность процессов |
| Network | Адаптеры, DNS, маршруты, прокси и доступность сети |
| Time | Часы, часовой пояс, источник и состояние службы времени Windows |
| Disk | Состояние накопителей, счётчики надёжности и свободное место |
| Crashes | Сбои и зависания приложений, BugCheck и метаданные дампов |
| Events | Сгруппированные события журналов «Система» и «Приложение» |
| Services | Службы, автозагрузка и задачи планировщика |
| Updates | Установленные обновления, ошибки и признаки необходимой перезагрузки |

Отчёты сохраняются в TXT с необязательным экспортом в Markdown. Расширенные возможности включают [JSON-снимки и автономное сравнение](../usage.md#structured-snapshots-and-offline-comparison), а также [хронологию инцидентов](../usage.md#incident-investigation-by-symptom-and-time) (EN).

![Интерактивная панель диагностики WDT](https://wdt.digital/assets/tui-wide-real.png)

## Режим командной строки

В распакованном релизе или [локальной копии репозитория](../usage.md#installation) (EN):

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Для встроенного Windows PowerShell, в том числе когда выполнение скриптов запрещено политикой:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

Обход политики действует только в этом процессе. По умолчанию отчёты TUI сохраняются в `.\WindowsDiagnosticsReports`, а отчёты CLI — в текущую папку. Чтобы выбрать другую папку, задайте `-OutputDirectory`.

## Приватность и безопасность

WDT сохраняет отчёты локально, не изменяя конфигурацию Windows. Нет автоматических исправлений, телеметрии или загрузки отчётов на сервер. Проверки сети могут выполнять DNS-, TCP- и ICMP-запросы; для отключения внешних проб используйте `-NoExternalNetworkTests`.

Режим приватности скрывает распространённые идентификаторы в объединённых отчётах. Результаты отдельных скриптов не обезличиваются. Проверяйте отчёты перед передачей: произвольный конфиденциальный текст в сообщениях журналов событий может сохраниться.

Результаты диагностики и статус сбора данных — разные вещи: предупреждение не означает ошибку выполнения, а отсутствие данных не гарантирует исправность системы. См. [результаты диагностики и коды завершения](../usage.md#findings-and-exit-codes) (EN).

## Документация (на английском языке)

| Руководство | Содержание |
| --- | --- |
| [Руководство пользователя](../usage.md) | Управление TUI, параметры, справочник модулей и устранение неполадок |
| [Пример отчёта](../report-example.md) | Обезличенные фрагменты локальных TXT- и Markdown-отчётов |
| [Разработка встроенных модулей](../module-authoring.md) | Манифесты модулей, форматы данных и проверки безопасности |
| [Участие в проекте](../../CONTRIBUTING.md) | Разработка, валидация и pull requests |
| [Политика безопасности](../../SECURITY.md) | Границы доверия, приватность и сообщения об уязвимостях |
| [Проверка релиза](../release-verification.md) | Чек-лист упаковки, доставки и совместимости |
| [Кодекс поведения](../../CODE_OF_CONDUCT.md) | Правила сообщества |
