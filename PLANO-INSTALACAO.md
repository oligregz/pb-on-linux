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

- [ ] **Reiniciar o sistema** *(em andamento agora)*
  - Necessário antes dos testes gráficos para carregar `glibc`, `mesa`, `vulkan-radeon`, `amd-ucode` e `linux-firmware` atualizados.

- [ ] **Decisão pendente — Qual instalador do jogo usar**
  - **Opção A (recomendada, fluxo oficial do README):** baixar o **Full Client** (`PointBlank_SetupFull_*.exe` + os 16 volumes `*-XX.bin`) em `https://pointblank.zepetto.com/br/game/download`.
  - **Opção B (teste alternativo):** usar o `/home/jat1/Downloads/ZLauncherSetup.exe` diretamente no prefixo `~/.wine-pb` depois que o Wine 9.0 corrigido estiver pronto.

- [ ] **Etapa 3 — Baixar e validar integridade do payload**
  - [ ] Baixar WebView2 Runtime e DXVK 1.10.3 via `./scripts/preparar-payload.sh`.
  - [ ] Validar SHA-256 do DXVK 1.10.3 contra a release oficial (`doitsujin/dxvk` `v1.10.3`) e assinatura PKCS#7/Authenticode do WebView2 e do instalador do jogo com `openssl`.
  - [ ] Baixar `wine-9.0.tar.xz` + `wine-9.0.tar.xz.sign` + chave GPG oficial do WineHQ (`wine.asc`) em `$HOME/build-wine-9.0` e validar com `gpg --verify`.

- [ ] **Etapa 4 — Compilar o Wine 9.0 com os patches**
  - [ ] Rodar `WORK="$HOME/build-wine-9.0" ./scripts/construir-wine.sh` (fora de `/tmp`).
  - [ ] Verificar se o GCC 16.2.1 exige flags extras (ex.: `-Wno-incompatible-pointer-types`) e gerar `payload/wine-tls.tar.xz`.

- [ ] **Etapa 5 — Instalar o Point Blank e validar configuração**
  - [ ] Executar `./instalar.sh` (Opção A) ou fluxo adaptado com `ZLauncherSetup.exe` (Opção B), instalando o jogo em ex. `~/Games/PointBlank`.
  - [ ] Confirmar patch do `d3d11.dll` (`e8fb7a2200`), fontes + `fontconfig`, serviço em `/usr/local/libexec/pb/` e regras `iptables`.

- [ ] **Etapa 6 — Teste funcional e validação pós-instalação**
  - [ ] Validar ponte escutando apenas em loopback (`ss -ltnp | grep 8443`) e regras NAT restritas aos IPs do patch server (`sudo iptables -t nat -L OUTPUT -n -v`).
  - [ ] Executar `~/.local/share/pb/pb-run.sh` e testar:
    - [ ] Abertura do launcher (WebView2) e download do patch (~427 MB) via ponte TLS verificada.
    - [ ] Login / XignCode3.
    - [ ] Renderização de texto legível (patch `ScriptTextOut`).
    - [ ] Estabilidade 3D em DX11 sem crash em `d3d11.dll` / TLS.
    - [ ] Comportamento em Wayland/XWayland (tela cheia vs. borderless/janela).
