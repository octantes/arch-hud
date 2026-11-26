#!/usr/bin/env bash
set -uo pipefail

# Push-to-talk dictation: run once to start recording, run again to stop and paste.
# All runtime state (including audio) lives only in /dev/shm and is gone on reboot.

NAME=${0##*/}
DIR=/dev/shm/${NAME%.sh}
PID=$DIR/recorder.pid
TRANS=$DIR/transcriber.pid
STATE=$DIR/state
WAV=$DIR/audio.wav
FOCUS=$DIR/focus
TEXT=$DIR/transcript
RECOVERY=$DIR/recovery.wav
LAST=$DIR/last.txt
MODEL_DIR=/home/kaste/.config/whisper
MODEL=$MODEL_DIR/ggml-large-v3-turbo.bin
VAD_MODEL=$MODEL_DIR/ggml-silero-v6.2.0.bin
WHISPER=/usr/bin/whisper-cli

mkdir -p "$DIR"

kill_pid_file() {
  local file=$1 sig=$2 p
  [[ -f "$file" ]] || return 0
  p=$(cat "$file" 2>/dev/null || true)
  [[ -n "$p" ]] && kill "-$sig" "$p" 2>/dev/null || true
  rm -f "$file"
}

cleanup() {
  rm -f "$WAV" "$TEXT" "$STATE" "$FOCUS" "$TRANS"
}

notify() {
  command -v notify-send >/dev/null 2>&1 && notify-send "$NAME" "$1" >/dev/null 2>&1 || true
}

transcribe() {
  "$WHISPER" -m "$MODEL" -f "$1" -l auto -nt -t 8 \
    --vad -vm "$VAD_MODEL" -vt 0.5 -vspd 250 -vsd 350 -vmsd 15 -vp 100 -vo 0.1 \
    > "$TEXT" 2>/dev/null
}

paste_text() {
  local text=$1 win=${2:-}
  [[ -n "$text" ]] || return 1
  printf '%s' "$text" | xclip -selection clipboard
  printf '%s' "$text" | xclip -selection primary
  if [[ -n "$win" ]]; then
    xdotool windowactivate "$win" 2>/dev/null || true
    sleep 0.1
  fi
  xdotool key --clearmodifiers shift+Insert
}

start_recording() {
  # Preserve the audio of a transcription that this invocation is about to interrupt.
  if [[ "$(cat "$STATE" 2>/dev/null || true)" == "transcribing" && -s "$WAV" ]]; then
    mv -f "$WAV" "$RECOVERY" 2>/dev/null || true
  fi

  kill_pid_file "$PID" TERM
  kill_pid_file "$TRANS" TERM
  cleanup

  [[ -s "$RECOVERY" ]] && echo "${0##*/}: pending recovery audio ($RECOVERY); run '${0##*/} retry'" >&2

  sleep 0.1
  printf '%s' "$(xdotool getwindowfocus 2>/dev/null || true)" > "$FOCUS"
  : > "$WAV"
  arecord -q -f S16_LE -r 16000 -c 1 "$WAV" &
  printf '%s\n' "$!" > "$PID"
  printf 'recording\n' > "$STATE"
  notify "recording started"
}

stop_and_output() {
  local p="" wp="" win="" text="" ok=0

  [[ -f "$PID" ]] && p=$(cat "$PID" 2>/dev/null || true)
  if [[ -n "$p" ]]; then
    kill -INT "$p" 2>/dev/null || true
    for _ in {1..50}; do kill -0 "$p" 2>/dev/null || break; sleep 0.05; done
    kill -KILL "$p" 2>/dev/null || true
  fi
  rm -f "$PID"

  printf 'transcribing\n' > "$STATE"

  transcribe "$WAV" &
  wp=$!
  if wait "$wp" 2>/dev/null; then ok=1; fi
  rm -f "$TRANS"

  # A second invocation may have taken over while we were transcribing.
  if [[ "$(cat "$STATE" 2>/dev/null || true)" != "transcribing" ]]; then
    # The new invocation owns STATE/FOCUS now; only remove our own files.
    rm -f "$TEXT" "$TRANS"
    exit 0
  fi

  [[ -s "$FOCUS" ]] && win=$(cat "$FOCUS")
  text=$(cat "$TEXT" 2>/dev/null || true)

  if (( ok )) && [[ -n "$text" ]]; then
    printf '%s' "$text" > "$LAST"
    rm -f "$WAV" "$TEXT" "$STATE" "$FOCUS" "$TRANS" "$RECOVERY"
    paste_text "$text" "$win"
    notify "dictation finished"
  else
    # Transcription failed: keep the audio in shm so it can be retried.
    if [[ -s "$WAV" ]]; then
      mv -f "$WAV" "$RECOVERY" 2>/dev/null || true
      echo "${0##*/}: transcription failed; audio kept in $RECOVERY (run '${0##*/} retry')" >&2
    fi
    rm -f "$TEXT" "$STATE" "$FOCUS" "$TRANS"
    notify "dictation failed; run ${NAME} retry"
  fi
}

retry() {
  local text="" wp="" ok=0
  [[ -s "$RECOVERY" ]] || { echo "${0##*/}: nothing to retry" >&2; exit 1; }

  sleep 0.1
  local win
  win=$(xdotool getwindowfocus 2>/dev/null || true)
  printf 'transcribing\n' > "$STATE"

  transcribe "$RECOVERY" &
  wp=$!
  printf '%s\n' "$wp" > "$TRANS"
  if wait "$wp" 2>/dev/null && [[ -s "$TEXT" ]]; then ok=1; fi
  rm -f "$TRANS"

  # A new recording or cancel took over while we were transcribing.
  if [[ "$(cat "$STATE" 2>/dev/null || true)" != "transcribing" ]]; then
    rm -f "$TEXT"
    exit 0
  fi

  if (( ok )); then
    text=$(cat "$TEXT")
    printf '%s' "$text" > "$LAST"
    rm -f "$RECOVERY" "$TEXT" "$STATE"
    paste_text "$text" "$win"
  else
    rm -f "$TEXT" "$STATE"
    echo "${0##*/}: retry failed; audio still in $RECOVERY" >&2
    exit 1
  fi
}

show_last() {
  [[ -s "$LAST" ]] || { echo "${0##*/}: no saved transcript" >&2; exit 1; }
  sleep 0.1
  local win
  win=$(xdotool getwindowfocus 2>/dev/null || true)
  paste_text "$(cat "$LAST")" "$win"
}

case "${1:-toggle}" in
  cancel)
    kill_pid_file "$PID" TERM
    kill_pid_file "$TRANS" TERM
    cleanup
    rm -f "$RECOVERY"
    ;;
  retry)   retry ;;
  last)    show_last ;;
  toggle)
    case "$(cat "$STATE" 2>/dev/null || true)" in
      recording) stop_and_output ;;
      *)         start_recording ;;
    esac
    ;;
  *)
    echo "usage: ${0##*/} [toggle|retry|last|cancel]" >&2
    exit 1
    ;;
esac
