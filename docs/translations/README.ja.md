# Windows Diagnostics Toolkit (WDT) — Windows 診断ツール

[English](../../README.md) · [Русский](README.ru.md) · [Deutsch](README.de.md) · [Español](README.es.md) · [Français](README.fr.md) · [Português (Brasil)](README.pt-br.md) · [简体中文](README.zh-cn.md) · **日本語**

[![PowerShell Validation](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml/badge.svg)](https://github.com/0x0bug/windows-diagnostics-toolkit/actions/workflows/powershell-validation.yml)
[![Release](https://img.shields.io/badge/release-v0.2.0--beta.4-orange)](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](../../LICENSE)

> 翻訳の対象はドキュメントのみです。ツール本体のインターフェース、パラメーター、レポートのラベルは英語のままです。追加の翻訳ファイルはリリース ZIP に含まれません。

Windows Diagnostics Toolkit (WDT) は、Windows 10 と 11 に対応する無料・オープンソースの読み取り専用 PowerShell 診断ツールです。システムの状態、パフォーマンス、ネットワーク、セキュリティ、イベントログ、クラッシュに関する情報を、診断結果の概要とオプションのプライバシーモードを備えた単一のローカルサポートレポートにまとめます。

Windows の設定を変更する前に問題を調査したい IT サポート担当者、ヘルプデスク、システム管理者向けです。インストールやサードパーティ製のランタイム依存関係は不要で、テレメトリの収集やレポートのアップロードもありません。

[公式サイト](https://wdt.digital/ja/) · [トラブルシューティングガイド](https://wdt.digital/ja/cases/) · [Windows サポートレポートの例（英語）](https://wdt.digital/sample-report/) · [問題を報告](https://github.com/0x0bug/windows-diagnostics-toolkit/issues/new/choose)

## クイックスタート

Windows 10/11 と Windows PowerShell 5.1 または PowerShell 7+ が必要です。サードパーティ製モジュールは不要で、管理者権限は任意です。

```powershell
irm https://wdt.digital/run.ps1 | iex
```

起動スクリプトは固定リリース `v0.2.0-beta.4` をダウンロードし、ZIP の SHA-256 を検証したうえで、インストールせずに一時フォルダーからツールを実行します。

**信頼境界：** SHA-256 の検証によって保護されるのはダウンロードしたリリース ZIP であり、`run.ps1` そのものではありません。機密性の高いシステムでは起動スクリプトを事前に確認してください。[インストールとソースコードの確認](../usage.md#installation)（英語）を参照してください。

**手動ダウンロードと検証：** [ZIP をダウンロード](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip) · [SHA-256 チェックサム](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/download/v0.2.0-beta.4/windows-diagnostics-toolkit-v0.2.0-beta.4.zip.sha256) · [リリースノート](https://github.com/0x0bug/windows-diagnostics-toolkit/releases/tag/v0.2.0-beta.4)。アーカイブを展開する前に SHA-256 を公開済みのチェックサムと比較し、展開したフォルダーから `Invoke-WindowsDiagnostics.ps1` を実行してください。[手動ダウンロードと検証](../usage.md#manual-download-and-verification)（英語）を参照してください。

パラメーターを指定せずに実行すると、端末入力が利用できる場合に対話型のターミナル UI（TUI）が開きます。推奨診断、プライバシーモード、Markdown エクスポートは既定で有効です。

## 診断対象

| モジュール | 収集する情報 |
| --- | --- |
| System | Windows、ハードウェア、GPU ドライバー情報、デバイスの問題、メモリ、稼働時間 |
| Security | Defender、ファイアウォール、Secure Boot、TPM、BitLocker |
| Performance | CPU、メモリ、ページファイル、プロセスの動作 |
| Network | アダプター、DNS、ルート、プロキシ、接続性 |
| Time | 時計、タイムゾーン、Windows Time サービスの時刻ソースと状態 |
| Disk | ストレージの状態、信頼性カウンター、空き容量 |
| Crashes | アプリの異常終了やハング、BugCheck、ダンプのメタデータ |
| Events | システムおよびアプリケーションイベントをグループ化 |
| Services | サービス、スタートアップ項目、スケジュールされたタスク |
| Updates | インストール済み更新プログラム、失敗、再起動を示す情報 |

レポートは TXT 形式で出力され、必要に応じて Markdown にもエクスポートできます。高度な操作として [JSON スナップショットとオフライン比較](../usage.md#structured-snapshots-and-offline-comparison)、[インシデントのタイムライン](../usage.md#incident-investigation-by-symptom-and-time)（英語）が用意されています。

![WDT の対話型診断ダッシュボード](https://wdt.digital/assets/tui-wide-real.png)

## コマンドラインモード

展開したリリース、または[ローカルに取得したソースコード](../usage.md#installation)（英語）から実行します。

```powershell
.\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
.\Invoke-WindowsDiagnostics.ps1 -Module System,Network -NoExternalNetworkTests -OutputDirectory .\reports
```

Windows 標準の Windows PowerShell を使用する場合（スクリプトの実行が無効になっている場合を含む）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\Invoke-WindowsDiagnostics.ps1 -All -PrivacyMode -ExportMarkdown
```

実行ポリシーの回避はこのプロセスにのみ適用されます。TUI のレポートは既定で `.\WindowsDiagnosticsReports` に、CLI のレポートはカレントディレクトリに保存されます。`-OutputDirectory` で別のフォルダーを指定できます。

## プライバシーと安全性

WDT は Windows の構成を変更せず、ローカルにレポートを書き込みます。自動修復、テレメトリの収集、レポートのアップロードは行いません。ネットワーク診断では DNS、TCP、ICMP による確認を行う場合があります。外部への接続確認を無効にするには `-NoExternalNetworkTests` を使用してください。

プライバシーモードでは、統合レポート内の一般的な識別子をマスクします。個別のスクリプトの出力は未加工のままです。イベントログメッセージ内の任意の機密テキストが残る可能性があるため、共有する前にレポートを確認してください。

診断結果と収集ステータスは別物です。警告が出ても実行失敗とは限らず、データが取得できなくてもシステムが正常である証拠にはなりません。[診断結果と終了コード](../usage.md#findings-and-exit-codes)（英語）を参照してください。

## ドキュメント（英語）

| ガイド | 内容 |
| --- | --- |
| [使い方](../usage.md) | TUI の操作、オプション、モジュールリファレンス、トラブルシューティング |
| [レポートの例](../report-example.md) | ローカルの TXT/Markdown レポートの匿名化された抜粋 |
| [組み込みモジュールの開発](../module-authoring.md) | モジュールマニフェスト、データ契約、安全性チェック |
| [コントリビューション](../../CONTRIBUTING.md) | 開発、検証、Pull Request |
| [セキュリティポリシー](../../SECURITY.md) | 信頼境界、プライバシー、脆弱性報告 |
| [リリースの検証](../release-verification.md) | パッケージ化、配布、クライアント互換性のチェックリスト |
| [行動規範](../../CODE_OF_CONDUCT.md) | コミュニティガイドライン |
