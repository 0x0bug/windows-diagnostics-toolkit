# Windows Diagnostics Toolkit (WDT) — diagnóstico do Windows

[English](../../README.md) · [Русский](README.ru.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · **Português (Brasil)** · [简体中文](README.zh-cn.md) · [日本語](README.ja.md)

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> Somente a documentação foi traduzida. A interface, os parâmetros e os rótulos dos relatórios gerados pela ferramenta permanecem em inglês. As traduções adicionais não estão incluídas no ZIP da versão.

Windows Diagnostics Toolkit (WDT) é uma ferramenta gratuita, de código aberto e somente leitura para diagnosticar o Windows 10 e 11 com o PowerShell. Ela reúne informações sobre a integridade do sistema, desempenho, rede, segurança, logs de eventos e falhas em um relatório local de suporte do Windows, com resumo dos resultados e um modo de privacidade opcional.

Projetada para equipes de suporte de TI, help desks e administradores de sistemas que precisam investigar problemas do Windows antes de alterar suas configurações. Não requer instalação nem dependências de execução de terceiros, e não inclui telemetria nem envio de relatórios.

[Site oficial](https://wdt.digital/pt-br/) · [Guias de solução de problemas](https://wdt.digital/pt-br/cases/) · [Exemplo de relatório de suporte (EN)](https://wdt.digital/sample-report/) · [Relatar um problema](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## Início rápido

Requer Windows 10/11 e Windows PowerShell 5.1 ou PowerShell 7+. Não precisa de módulos de terceiros; os privilégios de administrador são opcionais.

```powershell
irm https://wdt.digital/run.ps1 | iex
```

O script de inicialização baixa a versão fixa `v0.2.0-beta.4`, verifica o SHA-256 do ZIP e executa a ferramenta a partir de uma pasta temporária, sem instalação.

**Limite de confiança:** a verificação SHA-256 protege o ZIP baixado da versão, não o `run.ps1`. Em sistemas sensíveis, examine primeiro o script de inicialização; veja [instalação e revisão do código-fonte](../usage.md#installation) (EN).

**Download e verificação manuais:** [Baixar ZIP](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [Checksum SHA-256](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [Notas da versão](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4). Compare o SHA-256 do arquivo com o checksum publicado antes de extrair o conteúdo. Em seguida, execute `Invoke-WindowsDiagnostics.ps1` a partir da pasta extraída. Veja [download e verificação manuais](../usage.md#manual-download-and-verification) (EN).

A execução sem parâmetros abre a interface interativa do terminal (TUI), quando há entrada disponível no terminal. Os diagnósticos recomendados, o modo de privacidade e a exportação para Markdown são ativados por padrão.

## O que a ferramenta verifica

| Módulo | Dados coletados |
| --- | --- |
| System | Windows, hardware, dados do driver de GPU, problemas de dispositivos, memória e tempo de atividade |
| Security | Defender, firewall, Secure Boot, TPM e BitLocker |
| Performance | CPU, memória, arquivo de paginação e atividade dos processos |
| Network | Adaptadores, DNS, rotas, proxy e conectividade |
| Time | Relógio, fuso horário, origem e estado do serviço de tempo do Windows |
| Disk | Estado do armazenamento, contadores de confiabilidade e espaço livre |
| Crashes | Falhas e travamentos de aplicativos, BugChecks e metadados de dumps |
| Events | Eventos agrupados dos logs Sistema e Aplicativo |
| Services | Serviços, itens de inicialização e tarefas agendadas |
| Updates | Atualizações instaladas, falhas e indicadores de reinicialização |

Os relatórios são gerados em TXT, com exportação opcional para Markdown. Os fluxos avançados incluem [snapshots JSON e comparação offline](../usage.md#structured-snapshots-and-offline-comparison) e [linhas do tempo de incidentes](../usage.md#incident-investigation-by-symptom-and-time) (EN).

![Painel interativo de diagnóstico do WDT](https://wdt.digital/assets/tui-wide-real.png)

## Modo de linha de comando

A partir da versão extraída ou de uma [cópia local do código-fonte](../usage.md#installation) (EN):

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Para o Windows PowerShell integrado, inclusive quando a execução de scripts está desabilitada:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

A exceção à política de execução vale apenas para esse processo. Por padrão, os relatórios TUI são salvos em `.\WindowsDiagnosticsReports` e os relatórios CLI no diretório atual. Use `-OutputDirectory` para escolher outra pasta.

## Privacidade e segurança

O WDT grava relatórios locais sem alterar as configurações do Windows. Não faz correções automáticas, não coleta telemetria nem envia relatórios. As verificações de rede podem realizar testes DNS, TCP e ICMP; use `-NoExternalNetworkTests` para desabilitar testes externos.

O modo de privacidade oculta identificadores comuns nos relatórios combinados. A saída de scripts executados individualmente permanece sem anonimização. Revise os relatórios antes de compartilhá-los: mensagens de logs de eventos podem conter textos sensíveis que não foram ocultados.

Os resultados do diagnóstico e o status da coleta são distintos: um aviso não indica uma falha de execução, e a ausência de dados não prova que o sistema esteja saudável. Veja [resultados e códigos de saída](../usage.md#findings-and-exit-codes) (EN).

## Documentação (em inglês)

| Guia | Conteúdo |
| --- | --- |
| [Guia de uso](../usage.md) | Controles da TUI, opções, referência de módulos e solução de problemas |
| [Exemplo de relatório](../report-example.md) | Trechos anonimizados de relatórios locais TXT e Markdown |
| [Desenvolvimento de módulos integrados](../module-authoring.md) | Manifestos de módulos, contratos de dados e verificações de segurança |
| [Contribuição](../../CONTRIBUTING.md) | Desenvolvimento, validação e pull requests |
| [Política de segurança](../../SECURITY.md) | Limites de confiança, privacidade e comunicação de vulnerabilidades |
| [Verificação da versão](../release-verification.md) | Lista de verificação de empacotamento, distribuição e compatibilidade de clientes |
| [Código de conduta](../../CODE_OF_CONDUCT.md) | Diretrizes da comunidade |
