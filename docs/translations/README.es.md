# Windows Diagnostics Toolkit (WDT) — diagnóstico de Windows

[English](../../README.md) · [Русский](README.ru.md) · [Deutsch](README.de.md) · **Español** · [Français](README.fr.md) · [Português (Brasil)](README.pt-br.md) · [简体中文](README.zh-cn.md) · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> Solo se ha traducido la documentación. La interfaz, los parámetros y las etiquetas de los informes de la herramienta siguen estando en inglés. Las traducciones adicionales no se incluyen en el ZIP de la versión.

Windows Diagnostics Toolkit (WDT) es una herramienta gratuita, de código abierto y de solo lectura para diagnosticar Windows 10 y 11 con PowerShell. Reúne datos sobre el estado del sistema, el rendimiento, la red, la seguridad, los registros de eventos y los fallos en un informe local de soporte de Windows, con un resumen de hallazgos y un modo de privacidad opcional.

Pensada para equipos de soporte de TI, servicios de asistencia y administradores de sistemas que necesitan investigar problemas de Windows antes de cambiar su configuración. No requiere instalación ni dependencias de ejecución de terceros; no incluye telemetría ni sube informes.

[Sitio web oficial](https://wdt.digital/es/) · [Guías de solución de problemas](https://wdt.digital/es/cases/) · [Ejemplo de informe de soporte (EN)](https://wdt.digital/sample-report/) · [Notificar un problema](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## Inicio rápido

Requiere Windows 10/11 y Windows PowerShell 5.1 o PowerShell 7+. No necesita módulos de terceros; los permisos de administrador son opcionales.

```powershell
irm https://wdt.digital/run.ps1 | iex
```

El script de inicio descarga la versión fija `v0.2.0-beta.4`, verifica el SHA-256 del archivo ZIP y ejecuta la herramienta desde una carpeta temporal sin instalarla.

**Límite de confianza:** la verificación SHA-256 protege el ZIP descargado de la versión, no `run.ps1`. En sistemas sensibles, revisar primero el código del script de inicio; véase [instalación y revisión del código](../usage.md#installation) (EN).

**Descarga y verificación manuales:** [Descargar ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [Suma SHA-256](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [Notas de la versión](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). Comparar el SHA-256 del archivo con la suma publicada antes de extraerlo y, a continuación, ejecutar `Invoke-WindowsDiagnostics.ps1` desde la carpeta extraída. Véase [descarga y verificación manuales](../usage.md#manual-download-and-verification) (EN).

Al ejecutar la herramienta sin parámetros, se abre la interfaz interactiva de terminal (TUI) si hay entrada de terminal disponible. Los diagnósticos recomendados, el modo de privacidad y la exportación a Markdown están habilitados de forma predeterminada.

## Qué comprueba

| Módulo | Datos recopilados |
| --- | --- |
| System | Windows, hardware, datos del controlador de GPU, problemas de dispositivos, memoria y tiempo de actividad |
| Security | Defender, firewall, Secure Boot, TPM y BitLocker |
| Performance | CPU, memoria, archivo de paginación y actividad de procesos |
| Network | Adaptadores, DNS, rutas, proxy y conectividad |
| Time | Reloj, zona horaria, origen y estado del servicio de hora de Windows |
| Disk | Estado del almacenamiento, contadores de fiabilidad y espacio libre |
| Crashes | Fallos y bloqueos de aplicaciones, BugChecks y metadatos de volcados |
| Events | Eventos agrupados de los registros Sistema y Aplicación |
| Services | Servicios, entradas de inicio y tareas programadas |
| Updates | Actualizaciones instaladas, fallos e indicadores de reinicio |

Los informes se guardan en TXT con exportación opcional a Markdown. Los flujos avanzados incluyen [instantáneas JSON y comparación sin conexión](../usage.md#structured-snapshots-and-offline-comparison) y [cronologías de incidentes](../usage.md#incident-investigation-by-symptom-and-time) (EN).

![Panel interactivo de diagnóstico de WDT](https://wdt.digital/assets/tui-wide-real.png)

## Modo de línea de comandos

Desde una versión extraída o una [copia local del código fuente](../usage.md#installation) (EN):

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Para Windows PowerShell integrado, incluso si la ejecución de scripts está deshabilitada:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

La omisión de la política de ejecución solo se aplica a este proceso. Los informes TUI se guardan por defecto en `.\WindowsDiagnosticsReports`; los informes CLI, en el directorio actual. Usar `-OutputDirectory` para elegir otra carpeta.

## Privacidad y seguridad

WDT escribe informes locales sin modificar la configuración de Windows. No realiza reparaciones automáticas, no recopila telemetría ni sube informes. Las comprobaciones de red pueden realizar pruebas DNS, TCP e ICMP; usar `-NoExternalNetworkTests` para desactivar las pruebas externas.

El modo de privacidad oculta identificadores habituales en informes combinados. La salida de scripts individuales no se anonimiza. Revisar los informes antes de compartirlos: los mensajes del registro de eventos pueden conservar texto confidencial arbitrario.

Los hallazgos y el estado de recopilación son independientes: una advertencia no equivale a un fallo de ejecución, y la falta de datos no demuestra que el sistema esté en buen estado. Véase [hallazgos y códigos de salida](../usage.md#findings-and-exit-codes) (EN).

## Documentación (en inglés)

| Guía | Contenido |
| --- | --- |
| [Guía de uso](../usage.md) | Controles de la TUI, opciones, referencia de módulos y solución de problemas |
| [Ejemplo de informe](../report-example.md) | Extractos anonimizados de informes locales TXT y Markdown |
| [Desarrollo de módulos integrados](../module-authoring.md) | Manifiestos de módulos, contratos de datos y comprobaciones de seguridad |
| [Contribuir](../../CONTRIBUTING.md) | Desarrollo, validación y pull requests |
| [Política de seguridad](../../SECURITY.md) | Límites de confianza, privacidad y notificación de vulnerabilidades |
| [Verificación de versiones](../release-verification.md) | Lista de comprobación de empaquetado, distribución y compatibilidad |
| [Código de conducta](../../CODE_OF_CONDUCT.md) | Normas de la comunidad |
