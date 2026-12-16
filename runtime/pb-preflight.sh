#!/usr/bin/env bash
# pb-preflight.sh - Validacao previa de ambiente e monitoramento de updates do anti-cheat.
#
# Uso:
#   pb-preflight.sh check             # valida ambiente + hashes do anti-cheat (antes de abrir)
#   pb-preflight.sh --update-baseline # grava/atualiza a baseline SHA-256 atual como validada
#   pb-preflight.sh watch <pid>       # monitora updates do anti-cheat enquanto o launcher esta aberto
set -uo pipefail

LOCAL="$HOME/.local/share/pb"
PREFIX="${PB_PREFIX:-$HOME/.wine-pb}"
WINE="$LOCAL/wine-tls/bin/wine"
BASELINE="$LOCAL/anticheat-baseline.sha256"

GAME="${PB_GAME_DIR:-}"
if [ -z "$GAME" ]; then
  GAME=$(readlink -f "$PREFIX/drive_c/PointBlank" 2>/dev/null || true)
fi
if [ -z "$GAME" ] || [ ! -d "$GAME" ]; then
  GAME="$HOME/Games/PointBlank/Z-Launcher(BR)/PointBlank BR"
fi

ui_erro() {
  echo "PREFLIGHT ERRO: $1" >&2
  command -v zenity >/dev/null && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && \
    zenity --error --title="Point Blank — Pré-validação" --width=560 --text="$1" 2>/dev/null || true
}

ui_aviso_sim() {
  echo "PREFLIGHT AVISO: $1" >&2
  if command -v zenity >/dev/null && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    zenity --question --title="Point Blank — Alerta de Segurança" --width=580 \
      --ok-label="Continuar (conta de teste)" --cancel-label="Cancelar" \
      --text="$1" 2>/dev/null
    return $?
  fi
  return 0
}

ui_notificar_update() {
  local resumo="$1"
  echo "PREFLIGHT UPDATE DETECTADO: $resumo" >&2
  command -v notify-send >/dev/null && \
    notify-send -u critical "Point Blank — Anti-cheat atualizado!" \
      "Arquivos alterados/novos detectados antes do START. Recomendado testar primeiro em conta secundária." 2>/dev/null || true
  if command -v zenity >/dev/null && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    zenity --warning --title="Point Blank — Anti-Cheat Atualizado!" --width=580 \
      --text="<b>⚠️ Atualização detectada no Anti-Cheat / Executável!</b>\n\n<tt>$resumo</tt>\n\n<b>Recomendação:</b> antes de clicar em <b>START</b> na sua conta principal, teste primeiro com uma <b>conta secundária</b>.\n\nDepois que confirmar que rodou estável, atualize a baseline com:\n<tt>~/.local/share/pb/pb-preflight.sh --update-baseline</tt>" 2>/dev/null || true
  fi
}

# Lista arquivos estaticos criticos do anti-cheat e executavel do jogo
# (ignora arquivos volateis de execucao: CB.cbd, CB.fhc, CB.pass, Temp/, LauncherLogs/)
listar_monitorados() {
  [ -f "$GAME/PointBlank.exe" ] && printf '%s\n' "$GAME/PointBlank.exe"
  if [ -d "$GAME/CHEAT_BLOCKER" ]; then
    find "$GAME/CHEAT_BLOCKER" -maxdepth 1 -type f \
      ! -name 'CB.cbd' ! -name 'CB.fhc' ! -name 'CB.pass' \
      ! -name '*.log' ! -name '*.tmp' \
      \( -iname '*.exe' -o -iname '*.dll' -o -iname '*.sys' -o -iname '*.cbm' \
         -o -iname '*.cbmk' -o -iname '*.cbk' -o -iname '*.dxg*' -o -iname '*.exg*' \
         -o -iname '*.fcg*' -o -iname '*.gr' -o -iname '*.grk' -o -iname '*.itg*' \
         -o -iname '*.mfg*' -o -iname '*.pmg*' -o -iname '*.cptr' \)
  fi
  if [ -d "$GAME/XIGNCODE" ]; then
    find "$GAME/XIGNCODE" -maxdepth 2 -type f ! -name '*.log'
  fi
}

gerar_hashes_atuais() {
  local lista
  lista=$(listar_monitorados | LC_ALL=C sort -u)
  [ -n "$lista" ] || return 1
  while IFS= read -r f; do
    [ -f "$f" ] && sha256sum "$f"
  done <<< "$lista"
}

atualizar_baseline() {
  mkdir -p "$LOCAL"
  local tmp; tmp=$(mktemp)
  if ! gerar_hashes_atuais > "$tmp"; then
    rm -f "$tmp"
    echo "ERRO: nenhum arquivo encontrado em $GAME" >&2
    return 1
  fi
  mv "$tmp" "$BASELINE"
  chmod 0644 "$BASELINE"
  echo "Baseline atualizada em $BASELINE ($(wc -l < "$BASELINE") arquivos monitorados)."
}

# Compara estado atual contra $BASELINE. Imprime diff resumido se houver mudanca; retorna 0 se igual, 1 se mudou.
comparar_anticheat() {
  if [ ! -f "$BASELINE" ]; then
    atualizar_baseline >/dev/null
    return 0
  fi
  local atual; atual=$(mktemp)
  gerar_hashes_atuais > "$atual" || { rm -f "$atual"; return 0; }

  local diff_out
  diff_out=$(python3 - "$BASELINE" "$atual" "$GAME" <<'PY'
import os, sys
base_f, cur_f, game = sys.argv[1], sys.argv[2], sys.argv[3]
def load(p):
    m = {}
    for line in open(p, encoding='utf-8', errors='replace'):
        parts = line.strip().split(None, 1)
        if len(parts) == 2:
            h, path = parts[0], parts[1].lstrip('*')
            rel = os.path.relpath(path, game) if path.startswith(game) else path
            m[rel] = h
    return m
b, c = load(base_f), load(cur_f)
msgs = []
for k in sorted(set(b) | set(c)):
    if k not in b:
        tag = " [DRIVER/SYS!]" if k.lower().endswith('.sys') else ""
        msgs.append(f"+ NOVO{tag}: {k}")
    elif k not in c:
        msgs.append(f"- REMOVIDO: {k}")
    elif b[k] != c[k]:
        msgs.append(f"* ALTERADO: {k}")
if msgs:
    print("\n".join(msgs[:20]))
    if len(msgs) > 20:
        print(f"... (+{len(msgs)-20} arquivos)")
PY
)
  rm -f "$atual"
  if [ -n "$diff_out" ]; then
    printf '%s\n' "$diff_out"
    return 1
  fi
  return 0
}

checar_ambiente() {
  local erros=()
  local avisos=()

  # 1. Wine 9.0 corrigido
  if [ ! -x "$WINE" ]; then
    erros+=("• Wine corrigido ausente em $WINE")
  fi
  if [ ! -d "$LOCAL/wine-tls/share/wine/mono/wine-mono-9.0.0" ]; then
    erros+=("• Wine Mono 9.0.0 ausente em $LOCAL/wine-tls/share/wine/mono/")
  fi

  # 2. Integridade do prefixo (detecta contaminacao pelo Wine do sistema)
  local kb_ref="$LOCAL/wine-tls/lib/wine/x86_64-windows/kernelbase.dll"
  local kb_pref="$PREFIX/drive_c/windows/system32/kernelbase.dll"
  if [ -f "$kb_ref" ] && [ -f "$kb_pref" ]; then
    if [ "$(stat -c%s "$kb_ref")" != "$(stat -c%s "$kb_pref")" ]; then
      erros+=("• Prefixo ~/.wine-pb foi alterado por outro Wine (kernelbase.dll diverge do Wine 9.0 corrigido).")
    fi
  fi

  # 3. DXVK 1.10.3 + patch d3d11.dll + d3d9.dll
  local syswow="$PREFIX/drive_c/windows/syswow64"
  if [ -f "$syswow/d3d11.dll" ]; then
    local sig
    sig=$(dd if="$syswow/d3d11.dll" bs=1 skip=$((0x2cae1)) count=5 2>/dev/null | od -An -tx1 | tr -d ' \n')
    if [ "$sig" != "e8fb7a2200" ]; then
      erros+=("• Patch do DXVK em d3d11.dll ausente ou alterado (assinatura: ${sig:-vazia}).")
    fi
  else
    erros+=("• d3d11.dll do DXVK ausente em $syswow.")
  fi

  if [ -f "$syswow/d3d9.dll" ]; then
    local d9sz; d9sz=$(stat -c%s "$syswow/d3d9.dll" 2>/dev/null || echo 0)
    if [ "$d9sz" -lt 2000000 ]; then
      erros+=("• d3d9.dll em syswow64 não é do DXVK (${d9sz} bytes — o CheatBlocker vai fechar o jogo).")
    fi
  else
    erros+=("• d3d9.dll ausente em $syswow.")
  fi

  # 4. Atalhos duplicados do Wine do sistema
  if [ -d "$HOME/.local/share/applications/wine/Programs/Point Blank BR" ]; then
    avisos+=("• Atalho duplicado do Wine do sistema reapareceu no menu (remova ~/.local/share/applications/wine/Programs/Point Blank BR).")
  fi

  # 5. Processos de debug/analise ou injetores ativos no Linux
  local dbg_procs
  dbg_procs=$(ps -eo comm= 2>/dev/null | grep -E '^(gdb|lldb|strace|ltrace|radare2|r2|ghidra|wireshark|tshark|tcpdump|cheatengine|scanmem|gameconqueror)$' | sort -u | tr '\n' ' ' || true)
  if [ -n "$dbg_procs" ]; then
    avisos+=("• Ferramentas de debug/análise abertas no sistema: $dbg_procs")
  fi
  if [ -n "${LD_PRELOAD:-}" ]; then
    avisos+=("• Variável LD_PRELOAD está definida (${LD_PRELOAD}).")
  fi
  if [ "${MANGOHUD:-0}" = "1" ]; then
    avisos+=("• MANGOHUD=1 está ativo (overlay injetado).")
  fi

  if [ ${#erros[@]} -gt 0 ]; then
    local msg="<b>Problemas críticos detectados no ambiente antes de iniciar:</b>\n\n"
    msg+=$(printf '%s\n' "${erros[@]}")
    msg+="\n\nRestaure o ponto de restauração com:\n<tt>~/.local/share/pb/backups/20261216-working/restaurar.sh</tt>"
    ui_erro "$msg"
    return 1
  fi

  # 6. Verifica mudancas no Anti-Cheat / PointBlank.exe desde a ultima baseline
  local ac_diff=""
  if ! ac_diff=$(comparar_anticheat); then
    avisos+=("• Mudanças detectadas no Anti-Cheat / Executável desde a última validação:\n<tt>$ac_diff</tt>\n  (Para aceitar esta versão após testar, rode: <tt>~/.local/share/pb/pb-preflight.sh --update-baseline</tt>)")
  fi

  if [ ${#avisos[@]} -gt 0 ]; then
    local msg="<b>Avisos de pré-validação antes de abrir o Point Blank:</b>\n\n"
    msg+="$(printf '%s\n\n' "${avisos[@]}")"
    msg+="\n\nRecomendado testar primeiro com uma <b>conta secundária</b> se houve mudança no anti-cheat."
    ui_aviso_sim "$msg" || return 2
  fi

  return 0
}

# Monitora mudancas em CHEAT_BLOCKER/XIGNCODE/PointBlank.exe enquanto o ZLauncher esta aberto
# (captura updates logo apos clicar em UPDATE, antes de clicar em START)
snapshot_rapido() {
  local lista f
  lista=$(listar_monitorados | LC_ALL=C sort -u)
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] && stat -c '%n|%s|%Y' "$f" 2>/dev/null
  done <<< "$lista"
}

watch_updates() {
  local parent_pid="${1:-}"
  [ -n "$parent_pid" ] || return 0
  [ -f "$BASELINE" ] || atualizar_baseline >/dev/null 2>&1 || return 0

  local snap_prev snap_cur
  snap_prev=$(snapshot_rapido)

  while kill -0 "$parent_pid" 2>/dev/null; do
    # Assim que o jogo em si subir, encerra o watcher (zero overhead durante a partida)
    if pgrep -f 'PointBlank\.exe' >/dev/null 2>&1; then
      return 0
    fi
    sleep 3
    snap_cur=$(snapshot_rapido)
    if [ "$snap_cur" != "$snap_prev" ]; then
      snap_prev="$snap_cur"
      # Espera 2s para o ZLauncher concluir a escrita do arquivo
      sleep 2
      local diff_out
      if ! diff_out=$(comparar_anticheat); then
        ui_notificar_update "$diff_out"
        return 0
      fi
    fi
  done
}

case "${1:-check}" in
  init|--update-baseline)
    atualizar_baseline
    ;;
  check)
    checar_ambiente
    ;;
  watch)
    watch_updates "${2:-}"
    ;;
  *)
    echo "Uso: $0 {check|--update-baseline|watch <pid>}" >&2
    exit 2
    ;;
esac
