# Plano e Controle de Instalação — Point Blank (Zepetto BR) no CachyOS

Documento de acompanhamento para controle de progresso e retomada após reinicialização.

---

## Ambiente diagnosticado

- **SO:** CachyOS Linux (base Arch rolling), `x86_64`
- **Sessão gráfica:** Wayland (`xorg-xwayland` instalado; README original testado em X11)
- **GPU / Vulkan:** AMD Radeon (Lucienne), `vulkan-radeon` + `lib32-vulkan-radeon` (Vulkan 1.4)
- **Espaço em disco:** ~40 GB livres na partição principal (`nvme0n1p2`); **`/tmp` é `tmpfs` de 7,7 GB** → compilar o Wine em disco (`WORK="$HOME/build-wine-9.0"`), nunca em `/tmp`
- **Toolchain instalada:** GCC 16.2.1, `mingw-w64-gcc` 16.2.0, `vulkan-headers`, `glibc` / `lib32-glibc` 2.44
- **Snapshots Snapper criados na atualização:** `root: 350` (pre) / `351` (post)
- **Instalador atual em `Downloads`:** `/home/jat1/Downloads/ZLauncherSetup.exe` (63 MB, PE32 NSIS, sem volumes `.bin`)
  - SHA-256: `def85228e7e218d70c59c475b972062d39af480a5d348ff6c13adcb1b9c93a49`

---

## Progresso

### Concluído

- [x] **Etapa 1 — Auditoria do repositório, inspeção do instalador e endurecimento de segurança**
  - [x] Revisados os 3 patches (`0001-ntdll-tls-16-byte-align.patch`, `0002-gdi32-scripttextout-empty-cache.patch`, `patch-dxvk-null-cmdlist.py`) — código limpo, sem payload malicioso.
  - [x] Endurecido `runtime/pb-bridge.py`:
    - Reativada verificação completa de certificado/hostname TLS (confirmado via `openssl s_client` que `patch-br.zepetto.com` e `patch-br-1.zepetto.com` possuem certificado Sectigo `*.zepetto.com` válido, `Verify return code: 0 (ok)`).
    - Adicionada allowlist estrita (`patch-br.zepetto.com`, `patch-br-1.zepetto.com`), validação de IPs públicos no modo túnel TLS (bloqueando loopback/privados), limite de 64 KB nos headers e allowlist de métodos (`GET`, `HEAD`, `POST`).
  - [x] Endurecidos `runtime/systemd/pb-bridge.service.in` e `runtime/systemd/pb-iptables.service.in`:
    - Serviços `root` agora apontam para `/usr/local/libexec/pb/` (dono `root:root`, `0755`, fora do `$HOME`) com `ProtectHome=yes`, `ProtectSystem=strict/full`, `PrivateDevices=yes` e restrições de rede/namespaces.
  - [x] Atualizados `instalar.sh` e `desinstalar.sh`: uso de `mktemp -d` em vez de caminhos fixos em `/tmp`, instalação/remoção limpa em `/usr/local/libexec/pb/` e limpeza dinâmica de regras `iptables`.
  - [x] Validada sintaxe de todos os scripts `.sh` e `.py` (`bash -n` e `py_compile`).

- [x] **Etapa 2 — Instalação das dependências de build e auditoria de pacotes**
  - [x] Executado `sudo pacman -Syu mingw-w64-gcc vulkan-headers arch-audit`.
  - [x] Executado `arch-audit`: **0 vulnerabilidades** nos pacotes recém-instalados (`mingw-w64-*`, `vulkan-headers`).
  - [x] Nota: `lib32-pcre2` foi pulado temporariamente por dessincronia de mirror (`pcre2=10.50` vs `10.49-2`), resolve em atualização futura.

---

### Onde paramos / Próximos passos

- [x] **Reiniciar o sistema** — concluído.

- [x] **Decisão — Qual instalador do jogo usar**
  - Escolhida **Opção A (recomendada, fluxo oficial do README)**: Full Client (`PointBlank_SetupFull_*.exe` + os 16 volumes `*-XX.bin`) de `https://pointblank.zepetto.com/br/game/download`.

- [x] **Etapa 3 — Baixar e validar integridade do payload**
  - [x] Baixado WebView2 Runtime (`payload/MicrosoftEdgeWebView2RuntimeInstallerX64.exe`, SHA-256 `aa0d34bc63ae42c4f6164c2ee6ecfdf573004a2d073234ef23394a8d8ada2577`) e validada assinatura Authenticode PKCS#7 (`Microsoft Corporation` / `Microsoft Code Signing PCA 2024` → `Microsoft Root Certificate Authority 2011`).
  - [x] Baixado DXVK 1.10.3 (`dxvk-1.10.3.tar.gz`, SHA-256 `8d1a3c912761b450c879f98478ae64f6f6639e40ce6848170a0f6b8596fd53c6`), verificado call site exato em `d3d11.dll` (`0x2CAE1` = `e85ad3fdff`) e empacotado `payload/dxvk-1.10.3-x32.tar.xz`.
  - [x] Baixado `wine-9.0.tar.xz` (SHA-256 `7cfd090a5395f5b76d95bb5defac8a312c8de4c070c1163b8b58da38330ca6ee`) + `.sign` e validada assinatura GPG com chave oficial do WineHQ (`Good signature from "Alexandre Julliard <julliard@winehq.org>"`, fingerprint `DA23 579A 74D4 AD9A F9D3 F945 CEFA C8EA AF17 519D`).

- [x] **Etapa 4 — Compilar o Wine 9.0 com os patches**
  - [x] Código extraído em disco (fora de `/tmp`) e os 2 patches aplicados com sucesso (`dlls/ntdll/loader.c` e `dlls/gdi32/uniscribe/usp10.c`).
  - [x] Compilado com sucesso em 30 min (`CFLAGS`/`CROSSCFLAGS` com `-std=gnu17` para GCC 16.2.1 + MinGW 16.2.0), testado `wine-9.0` e empacotado em `payload/wine-tls.tar.xz` (61 MB).
  - [x] Arquivos temporários de build removidos para liberar espaço em disco.

- [x] **Etapa 5 — Instalar o Point Blank e validar configuração**
  - [x] Corrigida incompatibilidade do `mingw-w64-binutils 2.47` (seção `.idata` somente-leitura nos PE do Wine 9.0 + `strip --strip-debug` para remover seções `.debug_*` não mapeadas) e reempacotado `payload/wine-tls.tar.xz`.
  - [x] Wine 9.0 instalado em `~/.local/share/pb/wine-tls`, prefixo `~/.wine-pb` criado em modo Windows 10 com `winemenubuilder.exe` desabilitado (evita atalhos duplicados apontando para o Wine do sistema).
  - [x] WebView2 v126.0.2592.81 Standalone X64 baixado do CDN oficial da Microsoft (SHA-256 `3778ab69...`), extraído e registrado em `~/.wine-pb` (contornando crash `0x80000003` do WebView2 v159 no Wine 9.0).
  - [x] Wine Mono 9.0.0 instalado permanentemente em `~/.local/share/pb/wine-tls/share/wine/mono/wine-mono-9.0.0` (com link em `~/.wine-pb/drive_c/windows/mono/mono-2.0`); `ZLauncher.exe` concluiu o download completo (~15 GB) em `~/Games/PointBlank/Z-Launcher(BR)/PointBlank BR` usando `MONO_THREADS_SUSPEND=coop`.
  - [x] Link `C:\PointBlank` criado, fontes copiadas + `fontconfig` configurado (`fc-match "Arial Bold"` → `Arial Negrito.ttf`).
  - [x] DXVK 1.10.3 (32-bit: `d3d9`, `d3d10`, `d3d10_1`, `d3d10core`, `d3d11`, `dxgi`) + `DllOverrides` (`d3d11,dxgi,d3d10core,d3d9=n,b` — o `d3d9` do DXVK corrige o `ACCESS_VIOLATION` do `CB.cbm` na `d3d9.dll` builtin do Wine) + patch `patch-dxvk-null-cmdlist.py` aplicados e verificados (assinatura `e8fb7a2200`).
  - [x] `EnvSet/env_settings.ini` gravado (`DXVersion = 11`, `1920x1080`).
  - [x] `runtime/pb-run.sh` atualizado para suportar `ZLauncher.exe` (HTTPS nativo, sem `sudo`/`iptables`), `DXVK_LOG_LEVEL=none`, rotação de log e instalado em `~/.local/share/pb/pb-run.sh` + atalho único no menu/área de trabalho.

- [x] **Etapa 6 — Teste funcional do jogo**
  - [x] Jogo rodando funcionalmente no CachyOS (Wayland/XWayland + AMD Ryzen 7 5700U Vega 8 + DXVK 1.10.3 + Wine 9.0 corrigido).
  - [x] **Ponto de restauração criado** antes dos ajustes de performance:
    - Backup local (17 MB): `~/.local/share/pb/backups/20261216-working/` (com script `~/.local/share/pb/backups/20261216-working/restaurar.sh`).
    - Tag Git: `ponto-restauracao-working`.

- [x] **Etapa 7 — Ajustes de performance (GPU Vega 8 em 99% contínuo em 1080p)**
  - [x] Testadas **Opção B** (`1024×768` 4:3 esticada, salva na branch `perf/1024x768-stretched`) e **Opção A** (`1024×576` 16:9 via `gamescope -S fit -F linear --immediate-flips -f`, salva na branch `perf/1024x576-16x9`).
  - [x] **Opção A escolhida e integrada na `main`**:
    - `runtime/pb-run.sh` / `~/.local/share/pb/pb-run.sh`: `gamescope` ativo por padrão em `1024×576 → 1920×1080` (`-S fit -F linear --immediate-flips -f`).
    - `templates/dxvk.conf` / `PointBlank BR/dxvk.conf`: `dxgi.syncInterval = 0`, `dxgi.maxFrameLatency = 2`, `dxgi.maxFrameRate = 0`, `d3d11.relaxedBarriers = True`, `d3d11.constantBufferRangeCheck = False`.
    - `EnvSet/env_settings.ini`: `DXVersion = 11`, `1024×576`, textura/sombras/efeitos mínimos, sem fumaça/traço de bala, `FPSVal = 120`, `VSync = False`.
    - Atalho do menu/área de trabalho (`point-blank.desktop`) já aponta diretamente para `~/.local/share/pb/pb-run.sh`.

- [x] **Etapa 8 — Camada automatizada de pré-validação, auto-reparo e auditoria pós-update**
  - [x] Criado `runtime/pb-preflight.sh` (instalado em `~/.local/share/pb/pb-preflight.sh`) e integrado ao `runtime/pb-run.sh` / `instalar.sh`.
  - [x] Valida antes de abrir (com **auto-reparo em 1 clique** via Zenity): Wine 9.0 corrigido, Wine Mono 9.0.0, integridade do prefixo (`kernelbase.dll`), DXVK `d3d9.dll` + patch `d3d11.dll` (`e8fb7a2200`), `dxvk.conf`, `DXVersion = 11`, atalhos duplicados, ausência de ferramentas de debug (`gdb`, `strace`, `wireshark`, etc.) e `LD_PRELOAD`/`MANGOHUD`.
  - [x] Baseline SHA-256 inicial gerada em `~/.local/share/pb/anticheat-baseline.sha256` (33 arquivos: `CHEAT_BLOCKER/*`, `XIGNCODE/*`, `PointBlank.exe`).
  - [x] Monitor pós-`UPDATE` + **auditoria automática de sessão** (sem comandos manuais no terminal):
    - Detecta mudanças no anti-cheat (tanto via `UPDATE` do Z-Launcher quanto auto-update do próprio `CB.exe`), grava `pending-update.state` e alerta antes de clicar em `START`.
    - Quando há update pendente, aguarda o encerramento de `PointBlank.exe` e audita 4 critérios (`CB.pass` renovado, duração >= 120s, zero `CrashTrace`/`crashdata*.dmp`, zero exceção fatal no log).
    - Se aprovado, oferece aprovação da nova baseline em **1 clique** via Zenity; se reprovado, mantém a baseline antiga e alerta para não usar conta principal.
  - [x] Validado por 5 testes automatizados (check limpo, alteração simulada no `CB.cbm`, reprovação por sessão curta/CB.pass antigo, aprovação + atualização automática de baseline e reprovação por `CrashTrace.log`).

