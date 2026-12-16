#!/usr/bin/env bash
# pb-run.sh - inicia o Point Blank (Zepetto BR) sob Wine.
#
# Instalado por instalar.sh em ~/.local/share/pb/pb-run.sh.
# Pode ser chamado pelo atalho da area de trabalho ou direto.
#
# Variaveis:
#   PB_GAME_DIR     pasta do jogo (default: ~/.wine-pb/drive_c/PointBlank)
#   PB_BACKEND      dxvk (default) | wined3d
set -u

LOCAL="$HOME/.local/share/pb"
PREFIX="$HOME/.wine-pb"
WINE="$LOCAL/wine-tls/bin/wine"
LOG="$LOCAL/ultima-execucao.log"
BRIDGE_PORT=8443

fatal() {
  command -v zenity >/dev/null && zenity --error --title="Point Blank" --text="$1" --width=460 2>/dev/null
  echo "ERRO: $1" >&2
  exit 1
}

[ -x "$WINE" ] || fatal "Wine corrigido nao encontrado em $WINE.
Rode o instalador novamente."
[ -d "$PREFIX" ] || fatal "Prefixo Wine nao encontrado em $PREFIX.
Rode o instalador novamente."

GAME="${PB_GAME_DIR:-}"
if [ -z "$GAME" ]; then
  GAME=$(readlink -f "$PREFIX/drive_c/PointBlank" 2>/dev/null)
fi

LAUNCHER=""
LAUNCHER_DIR=""
USE_BRIDGE=0
if [ -n "$GAME" ] && [ -f "$GAME/PBLauncher.exe" ]; then
  LAUNCHER='C:\PointBlank\PBLauncher.exe'
  LAUNCHER_DIR="$GAME"
  USE_BRIDGE=1
elif [ -n "$GAME" ] && [ -f "$(dirname "$GAME")/ZLauncher.exe" ]; then
  LAUNCHER_DIR="$(dirname "$GAME")"
  LAUNCHER="$LAUNCHER_DIR/ZLauncher.exe"
elif [ -f "$HOME/Games/PointBlank/Z-Launcher(BR)/ZLauncher.exe" ]; then
  LAUNCHER_DIR="$HOME/Games/PointBlank/Z-Launcher(BR)"
  LAUNCHER="$LAUNCHER_DIR/ZLauncher.exe"
else
  fatal "Jogo nao encontrado. Ajuste PB_GAME_DIR ou rode o instalador."
fi

export WINEPREFIX="$PREFIX"
export WINEDEBUG="${PB_WINEDEBUG:--all}"
export DXVK_LOG_LEVEL="${PB_DXVK_LOG:-none}"
[ -n "$GAME" ] && [ -f "$GAME/dxvk.conf" ] && export DXVK_CONFIG_FILE="$GAME/dxvk.conf"
export PULSE_LATENCY_MSEC=60
export MONO_THREADS_SUSPEND=coop

# ---- pre-validacao de ambiente + monitoramento de updates do anti-cheat ---
if [ "${PB_SKIP_PREFLIGHT:-0}" != "1" ] && [ -x "$LOCAL/pb-preflight.sh" ]; then
  PB_GAME_DIR="$GAME" "$LOCAL/pb-preflight.sh" check || exit $?
  # Monitora updates feitos pelo Z-Launcher (antes de clicar em START) e encerra ao abrir o jogo
  PB_GAME_DIR="$GAME" "$LOCAL/pb-preflight.sh" watch "$$" </dev/null >/dev/null 2>&1 &
fi

if [ "${PB_BACKEND:-dxvk}" = "wined3d" ]; then
  unset WINEDLLOVERRIDES
else
  export WINEDLLOVERRIDES="d3d11,dxgi,d3d10core,d3d9=n,b"
fi

# ---- ponte HTTP->HTTPS (necessaria apenas no PBLauncher legado) -----------
bridge_up() { ss -ltn 2>/dev/null | grep -q ":$BRIDGE_PORT "; }

if [ "$USE_BRIDGE" -eq 1 ] && ! bridge_up; then
  if systemctl is-enabled --quiet pb-bridge 2>/dev/null; then
    # tenta subir sem senha; se precisar, pede pelo PolicyKit (janela grafica)
    systemctl start pb-iptables pb-bridge 2>/dev/null || \
      pkexec bash -c 'systemctl start pb-iptables pb-bridge' 2>/dev/null || true
  else
    # instalacao sem systemd: sobe ponte + regras na hora, com sudo
    if sudo -n true 2>/dev/null; then
      sudo "$LOCAL/iptables-pb.sh" >>"$LOG" 2>&1 || true
      sudo -b python3 "$LOCAL/pb-bridge.py" >>"$LOG" 2>&1 || true
    else
      zenity --question --title="Point Blank" --width=420 \
        --text="A ponte do patch server precisa de permissao de administrador.<br>Autorizar agora?" \
        2>/dev/null || fatal "Sem a ponte o launcher nao consegue baixar o patch."
      pkexec bash -c "\"$LOCAL/iptables-pb.sh\" && (setsid python3 \"$LOCAL/pb-bridge.py\" >/dev/null 2>&1 &)" 2>/dev/null || true
    fi
  fi
  sleep 2
  bridge_up || fatal "A ponte HTTP->HTTPS nao subiu (porta $BRIDGE_PORT).
Veja: journalctl -u pb-bridge -n 50"
fi

cd "$LAUNCHER_DIR" || fatal "Nao consegui entrar em $LAUNCHER_DIR"
[ -s "$LOG" ] && cp -f "$LOG" "$LOG.prev" 2>/dev/null || true
: > "$LOG"
{
  echo "== $(date '+%F %T') backend=${PB_BACKEND:-dxvk} gamescope=${PB_GAMESCOPE:-1} res=${PB_GS_W:-1024}x${PB_GS_H:-576} scaler=${PB_GS_SCALER:-fit} launcher=$LAUNCHER wine=$("$WINE" --version 2>/dev/null)"
} >>"$LOG"

if [ "${PB_GAMESCOPE:-1}" = "1" ] && command -v gamescope >/dev/null; then
  exec gamescope -w "${PB_GS_W:-1024}" -h "${PB_GS_H:-576}" \
    -W "${PB_GS_OW:-1920}" -H "${PB_GS_OH:-1080}" \
    -S "${PB_GS_SCALER:-fit}" -F "${PB_GS_FILTER:-linear}" \
    --immediate-flips -f -- \
    "$WINE" "$LAUNCHER" >>"$LOG" 2>&1
fi

exec "$WINE" "$LAUNCHER" >>"$LOG" 2>&1
