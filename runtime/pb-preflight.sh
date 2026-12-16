#!/usr/bin/env bash
# pb-preflight.sh - Validacao previa, auto-reparo e auditoria automatizada de updates do anti-cheat.
#
# Uso:
#   pb-preflight.sh check                       # valida ambiente (com auto-reparo 1-clique) + anti-cheat
#   pb-preflight.sh --update-baseline           # grava/atualiza a baseline SHA-256 atual como validada
#   pb-preflight.sh watch <pid>                 # monitora updates no launcher + audita sessao de teste
#   pb-preflight.sh audit <start_ts> [end_ts]   # audita uma sessao de teste contra os 4 criterios
set -uo pipefail

LOCAL="$HOME/.local/share/pb"
PREFIX="${PB_PREFIX:-$HOME/.wine-pb}"
WINE="$LOCAL/wine-tls/bin/wine"
BASELINE="$LOCAL/anticheat-baseline.sha256"
PENDING_STATE="$LOCAL/pending-update.state"
LOG_EXEC="$LOCAL/ultima-execucao.log"
RESTORE_SCRIPT="${PB_RESTORE_SCRIPT:-$LOCAL/backups/20261216-working/restaurar.sh}"
MIN_TEST_SECS="${PB_MIN_TEST_SECS:-120}"

GAME="${PB_GAME_DIR:-}"
if [ -z "$GAME" ]; then
  GAME=$(readlink -f "$PREFIX/drive_c/PointBlank" 2>/dev/null || true)
fi
if [ -z "$GAME" ] || [ ! -d "$GAME" ]; then
  GAME="$HOME/Games/PointBlank/Z-Launcher(BR)/PointBlank BR"
fi

has_gui() {
  [ "${PB_PREFLIGHT_NO_GUI:-0}" != "1" ] && command -v zenity >/dev/null && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]
}

ui_erro() {
  echo "PREFLIGHT ERRO: $1" >&2
  has_gui && zenity --error --title="Point Blank — Pré-validação" --width=580 --text="$1" 2>/dev/null || true
}

ui_pergunta() {
  local titulo="$1" ok_lbl="$2" cancel_lbl="$3" texto="$4"
  echo "PREFLIGHT PERGUNTA [$titulo]: $texto" >&2
  if has_gui; then
    zenity --question --title="$titulo" --width=580 \
      --ok-label="$ok_lbl" --cancel-label="$cancel_lbl" \
      --text="$texto" 2>/dev/null
    return $?
  fi
  return 0
}

ui_notificar_update() {
  local resumo="$1"
  echo "PREFLIGHT UPDATE DETECTADO: $resumo" >&2
  command -v notify-send >/dev/null && [ "${PB_PREFLIGHT_NO_GUI:-0}" != "1" ] && \
    notify-send -u critical "Point Blank — Anti-cheat atualizado!" \
      "Alteração detectada antes do START. Recomendado testar primeiro em conta secundária." 2>/dev/null || true
  if has_gui; then
    zenity --warning --title="Point Blank — Anti-Cheat Atualizado!" --width=580 \
      --text="<b>⚠️ Atualização detectada no Anti-Cheat / Executável!</b>\n\n<tt>$resumo</tt>\n\n<b>Recomendação:</b> antes de clicar em <b>START</b> na sua conta principal, teste primeiro com uma <b>conta secundária</b> por pelo menos $((MIN_TEST_SECS / 60)) minutos.\n\nAo fechar o jogo, a validação será feita automaticamente e você poderá aprovar a nova versão em 1 clique." 2>/dev/null || true
  fi
}

# Lista arquivos estaticos criticos do anti-cheat e executavel do jogo
# (ignora arquivos volateis: CB.cbd, CB.fhc, CB.pass, Temp/, LauncherLogs/)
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
  rm -f "$PENDING_STATE"
  echo "Baseline atualizada em $BASELINE ($(wc -l < "$BASELINE") arquivos monitorados)."
}

marcar_pendente() {
  local diff_out="$1"
  mkdir -p "$LOCAL"
  {
    echo "detected_at=$(date '+%F %T')"
    printf '%s\n' "$diff_out"
  } > "$PENDING_STATE"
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

reparar_leves() {
  local reparou=0
  local apps="$HOME/.local/share/applications"
  if [ -d "$apps/wine/Programs/Point Blank BR" ] || [ -d "$apps/wine/Programs/Z-Launcher(BR)" ]; then
    rm -rf "$apps/wine/Programs/Point Blank BR" "$apps/wine/Programs/Z-Launcher(BR)"
    update-desktop-database "$apps" >/dev/null 2>&1 || true
    reparou=1
  fi
  local ini="$GAME/EnvSet/env_settings.ini"
  if [ -f "$ini" ] && grep -qE '^DXVersion\s*=\s*9' "$ini" 2>/dev/null; then
    sed -i -E 's/^DXVersion\s*=\s*9/DXVersion = 11/' "$ini"
    reparou=1
  fi
  if [ -d "$GAME" ] && [ ! -f "$GAME/dxvk.conf" ] && [ -f "$LOCAL/dxvk.conf" ]; then
    cp -f "$LOCAL/dxvk.conf" "$GAME/dxvk.conf"
    reparou=1
  fi
  return $reparou
}

checar_ambiente() {
  local erros_criticos=()
  local erros_leves=()
  local avisos=()

  # 1. Wine 9.0 corrigido
  [ -x "$WINE" ] || erros_criticos+=("• Wine corrigido ausente em $WINE")
  [ -d "$LOCAL/wine-tls/share/wine/mono/wine-mono-9.0.0" ] || erros_criticos+=("• Wine Mono 9.0.0 ausente em $LOCAL/wine-tls/share/wine/mono/")

  # 2. Integridade do prefixo (detecta contaminacao pelo Wine do sistema)
  local kb_ref="$LOCAL/wine-tls/lib/wine/x86_64-windows/kernelbase.dll"
  local kb_pref="$PREFIX/drive_c/windows/system32/kernelbase.dll"
  if [ -f "$kb_ref" ] && [ -f "$kb_pref" ]; then
    if [ "$(stat -c%s "$kb_ref")" != "$(stat -c%s "$kb_pref")" ]; then
      erros_criticos+=("• Prefixo ~/.wine-pb foi alterado por outro Wine (kernelbase.dll diverge do Wine 9.0).")
    fi
  fi

  # 3. DXVK 1.10.3 + patch d3d11.dll + d3d9.dll
  local syswow="$PREFIX/drive_c/windows/syswow64"
  if [ -f "$syswow/d3d11.dll" ]; then
    local sig
    sig=$(dd if="$syswow/d3d11.dll" bs=1 skip=$((0x2cae1)) count=5 2>/dev/null | od -An -tx1 | tr -d ' \n')
    [ "$sig" = "e8fb7a2200" ] || erros_criticos+=("• Patch do DXVK em d3d11.dll ausente ou alterado (assinatura: ${sig:-vazia}).")
  else
    erros_criticos+=("• d3d11.dll do DXVK ausente em $syswow.")
  fi

  if [ -f "$syswow/d3d9.dll" ]; then
    local d9sz; d9sz=$(stat -c%s "$syswow/d3d9.dll" 2>/dev/null || echo 0)
    [ "$d9sz" -ge 2000000 ] || erros_criticos+=("• d3d9.dll em syswow64 não é do DXVK (${d9sz} bytes — o CheatBlocker fecha o jogo).")
  else
    erros_criticos+=("• d3d9.dll ausente em $syswow.")
  fi

  # 4. Problemas leves auto-reparaveis
  local apps="$HOME/.local/share/applications"
  if [ -d "$apps/wine/Programs/Point Blank BR" ] || [ -d "$apps/wine/Programs/Z-Launcher(BR)" ]; then
    erros_leves+=("• Atalho duplicado do Wine do sistema reapareceu no menu.")
  fi
  local ini="$GAME/EnvSet/env_settings.ini"
  if [ -f "$ini" ] && grep -qE '^DXVersion\s*=\s*9' "$ini" 2>/dev/null; then
    erros_leves+=("• EnvSet/env_settings.ini voltou para DXVersion = 9 (quebra no Wine).")
  fi
  if [ -d "$GAME" ] && [ ! -f "$GAME/dxvk.conf" ] && [ -f "$LOCAL/dxvk.conf" ]; then
    erros_leves+=("• dxvk.conf otimizado está ausente na pasta do jogo.")
  fi

  # Auto-reparo 1 clique para erros criticos (via ponto de restauracao)
  if [ ${#erros_criticos[@]} -gt 0 ]; then
    local msg="<b>Problemas críticos detectados no ambiente antes de iniciar:</b>\n\n"
    msg+="$(printf '%s\n' "${erros_criticos[@]}")"
    if [ -x "$RESTORE_SCRIPT" ]; then
      msg+="\n\nDeseja executar o <b>reparo automático</b> (restaurar ponto de restauração) agora?"
      if ui_pergunta "Point Blank — Reparo Automático" "Corrigir automaticamente" "Cancelar" "$msg"; then
        if "$RESTORE_SCRIPT"; then
          command -v notify-send >/dev/null && [ "${PB_PREFLIGHT_NO_GUI:-0}" != "1" ] && \
            notify-send "Point Blank" "Ambiente restaurado com sucesso!" 2>/dev/null || true
          erros_criticos=()
        else
          ui_erro "Falha ao executar o script de restauração ($RESTORE_SCRIPT)."
          return 1
        fi
      else
        return 1
      fi
    else
      ui_erro "$msg"
      return 1
    fi
  fi

  # Auto-reparo 1 clique para erros leves
  if [ ${#erros_leves[@]} -gt 0 ]; then
    local msg="<b>Pequenos ajustes necessários detectados no ambiente:</b>\n\n"
    msg+="$(printf '%s\n' "${erros_leves[@]}")"
    msg+="\n\nDeseja corrigir automaticamente agora?"
    if ui_pergunta "Point Blank — Ajuste Automático" "Corrigir automaticamente" "Ignorar" "$msg"; then
      reparar_leves || true
    fi
  fi

  # 5. Processos de debug/analise ou injetores ativos no Linux
  local dbg_procs
  dbg_procs=$(ps -eo comm= 2>/dev/null | grep -E '^(gdb|lldb|strace|ltrace|radare2|r2|ghidra|wireshark|tshark|tcpdump|cheatengine|scanmem|gameconqueror)$' | sort -u | tr '\n' ' ' || true)
  [ -n "$dbg_procs" ] && avisos+=("• Ferramentas de debug/análise abertas no sistema: $dbg_procs")
  [ -n "${LD_PRELOAD:-}" ] && avisos+=("• Variável LD_PRELOAD está definida (${LD_PRELOAD}).")
  [ "${MANGOHUD:-0}" = "1" ] && avisos+=("• MANGOHUD=1 está ativo (overlay injetado).")

  # 6. Verifica mudancas no Anti-Cheat / PointBlank.exe desde a ultima baseline
  local ac_diff=""
  if ! ac_diff=$(comparar_anticheat); then
    marcar_pendente "$ac_diff"
    avisos+=("• Mudanças detectadas no Anti-Cheat / Executável desde a última validação:\n<tt>$ac_diff</tt>\n  Ao fechar o jogo após o teste, a validação será feita automaticamente (aprovação em 1 clique).")
  elif [ -f "$PENDING_STATE" ]; then
    # Ja igual a baseline: limpa pendencia antiga
    rm -f "$PENDING_STATE"
  fi

  if [ ${#avisos[@]} -gt 0 ]; then
    local msg="<b>Avisos de pré-validação antes de abrir o Point Blank:</b>\n\n"
    msg+="$(printf '%s\n\n' "${avisos[@]}")"
    msg+="\n\nRecomendado testar primeiro com uma <b>conta secundária</b> se houve mudança no anti-cheat."
    ui_pergunta "Point Blank — Alerta de Segurança" "Continuar (conta de teste)" "Cancelar" "$msg" || return 2
  fi

  return 0
}

# Audita uma sessao de teste (start_ts .. end_ts) contra os 4 criterios objetivos.
# Retorna 0 se APROVADO, 1 se REPROVADO.
auditar_sessao() {
  local start_ts="${1:-0}"
  local end_ts="${2:-$(date +%s)}"
  local dur=$(( end_ts - start_ts ))
  local falhas=()

  # Criterio 1: CB.pass atualizado durante a sessao (aceita ate 30s antes de PointBlank.exe subir)
  local cb_pass="$GAME/CHEAT_BLOCKER/CB.pass"
  if [ -f "$cb_pass" ]; then
    local cb_ts; cb_ts=$(stat -c%Y "$cb_pass" 2>/dev/null || echo 0)
    if [ "$cb_ts" -lt $(( start_ts - 30 )) ]; then
      falhas+=("• Anti-cheat (CB.pass) não foi renovado nesta sessão.")
    fi
  else
    falhas+=("• Arquivo CHEAT_BLOCKER/CB.pass não encontrado.")
  fi

  # Criterio 2: Estabilidade minima (padrao 120s)
  if [ "$dur" -lt "$MIN_TEST_SECS" ]; then
    falhas+=("• Sessão curta demais (${dur}s — mínimo exigido: ${MIN_TEST_SECS}s para confirmar estabilidade).")
  fi

  # Criterio 3: Zero crash novo (CrashTrace.log > 64 bytes ou crashdata*.dmp novo)
  local ct="$GAME/CrashTrace.log"
  if [ -f "$ct" ]; then
    local ct_ts ct_sz
    ct_ts=$(stat -c%Y "$ct" 2>/dev/null || echo 0)
    ct_sz=$(stat -c%s "$ct" 2>/dev/null || echo 0)
    if [ "$ct_ts" -ge $(( start_ts - 5 )) ] && [ "$ct_sz" -gt 64 ]; then
      falhas+=("• CrashTrace.log registrou falha durante a sessão (${ct_sz} bytes).")
    fi
  fi

  local dmp_novo=""
  if [ -d "$PREFIX/drive_c/users" ]; then
    while IFS= read -r dmp; do
      [ -f "$dmp" ] || continue
      local dts; dts=$(stat -c%Y "$dmp" 2>/dev/null || echo 0)
      if [ "$dts" -ge $(( start_ts - 5 )) ]; then
        dmp_novo="$dmp"
        break
      fi
    done < <(find "$PREFIX/drive_c/users" -maxdepth 4 -iname 'crashdata*.dmp' -type f 2>/dev/null || true)
  fi
  if [ -n "$dmp_novo" ]; then
    falhas+=("• Crash dump gerado durante a sessão ($(basename "$dmp_novo")).")
  fi

  # Criterio 4: Zero excecao fatal no log da execucao
  if [ -f "$LOG_EXEC" ]; then
    local fatal_line
    fatal_line=$(grep -m1 -E 'NtRaiseException|Unhandled exception|EXCEPTION_ACCESS_VIOLATION' "$LOG_EXEC" 2>/dev/null || true)
    if [ -n "$fatal_line" ]; then
      falhas+=("• Exceção fatal registrada no log: ${fatal_line:0:120}")
    fi
  fi

  if [ ${#falhas[@]} -eq 0 ]; then
    local mins=$(( dur / 60 ))
    local secs=$(( dur % 60 ))
    echo "AUDIT_PASS duration=${dur}s"
    if has_gui; then
      local msg="<b>✅ Teste da nova versão do Anti-Cheat APROVADO!</b>\n\n• Duração estável: <b>${mins}m ${secs}s</b>\n• CheatBlocker (CB.pass): <b>OK</b>\n• Crashes / exceções: <b>Nenhum</b>\n\nDeseja aprovar esta versão como nova baseline validada?"
      if ui_pergunta "Point Blank — Validação Concluída" "Aprovar nova versão" "Manter em teste" "$msg"; then
        atualizar_baseline
        command -v notify-send >/dev/null && \
          notify-send "Point Blank" "Nova baseline do anti-cheat aprovada com sucesso!" 2>/dev/null || true
      fi
    elif [ "${PB_PREFLIGHT_AUTO_APPROVE:-0}" = "1" ]; then
      atualizar_baseline
    fi
    return 0
  else
    echo "AUDIT_FAIL duration=${dur}s" >&2
    printf '%s\n' "${falhas[@]}" >&2
    local msg="<b>❌ Teste da nova versão do Anti-Cheat REPROVADO</b>\n\nCritérios que falharam:\n"
    msg+="$(printf '%s\n' "${falhas[@]}")"
    msg+="\n\nA baseline antiga foi mantida.\n<b>Recomendação:</b> NÃO entre com sua conta principal até investigar (log em <tt>$LOG_EXEC</tt>)."
    ui_erro "$msg"
    return 1
  fi
}

snapshot_rapido() {
  local lista f
  lista=$(listar_monitorados | LC_ALL=C sort -u)
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] && stat -c '%n|%s|%Y' "$f" 2>/dev/null
  done <<< "$lista"
}

# Monitora mudancas em CHEAT_BLOCKER/XIGNCODE/PointBlank.exe enquanto o ZLauncher esta aberto.
# Se houver atualizacao pendente, aguarda o fim da partida e executa auditar_sessao() automaticamente.
watch_updates() {
  local parent_pid="${1:-}"
  [ -n "$parent_pid" ] || return 0
  [ -f "$BASELINE" ] || atualizar_baseline >/dev/null 2>&1 || return 0

  local snap_prev snap_cur alertou=0
  snap_prev=$(snapshot_rapido)

  while kill -0 "$parent_pid" 2>/dev/null; do
    if pgrep -f 'PointBlank\.exe' >/dev/null 2>&1; then
      # Checagem rapida final (pega tambem auto-update do proprio CB.exe antes de PointBlank.exe subir)
      if [ ! -f "$PENDING_STATE" ]; then
        local quick_diff
        if ! quick_diff=$(comparar_anticheat); then
          marcar_pendente "$quick_diff"
        else
          return 0
        fi
      fi
      # Ha update pendente: acompanha duracao e audita automaticamente ao fechar o jogo
      local start_ts; start_ts=$(date +%s)
      while pgrep -f 'PointBlank\.exe' >/dev/null 2>&1; do
        sleep 5
      done
      sleep 2
      auditar_sessao "$start_ts" "$(date +%s)" || true
      return 0
    fi

    sleep 3
    if [ "$alertou" -eq 0 ]; then
      snap_cur=$(snapshot_rapido)
      if [ "$snap_cur" != "$snap_prev" ]; then
        snap_prev="$snap_cur"
        sleep 2
        local diff_out
        if ! diff_out=$(comparar_anticheat); then
          marcar_pendente "$diff_out"
          alertou=1
          ui_notificar_update "$diff_out"
        fi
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
  audit)
    auditar_sessao "${2:-0}" "${3:-$(date +%s)}"
    ;;
  *)
    echo "Uso: $0 {check|--update-baseline|watch <pid>|audit <start_ts> [end_ts]}" >&2
    exit 2
    ;;
esac
