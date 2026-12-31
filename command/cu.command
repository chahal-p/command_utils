#!/usr/bin/env bash

source cu.errors_lib.bash || { echo "Failed to source cu.errors_lib.bash" >&2; exit 1; }

internal_args=()
while [[ $# -gt 0 ]]; do
  [[ "$1" == "--" ]] && { shift; break; }
  internal_args+=("$1")
  shift
done

cmd_and_args=()
while [[ $# -gt 0 ]]; do
  cmd_and_args+=("$1")
  shift
done

parsed_args=$(pflags parse --name "$(basename "$0")" --usage "$(basename "$0") [options...] -- <command> [args...]" ---- \
  -s c -l confirm -t bool -h "Show command and ask for confirmation before running" -- \
  -l cwd -t string --default '' -h "Change working dir before executing command" -- \
  -s e -l env -t string --default '' -h "Set environment variables e.g.: KEY=VALUE, can be specified multiple times for multiple envs." -- \
  -s v -l verbose -t bool -h "Show command and run" -- \
  -s l -l line -t bool -h "Execute the command for each line of input from stdin.\nUse {} to refer the line of input in the command.\n Example: echo \"{}\".\n Default: false" -- \
  -s t -l timeout -t number --default '' -h "Timeout for the command.\n Once the timeout is reached, the specified signal will be sent to the command" -- \
  -s s -l signal -t string --default 'SIGKILL' -h "Signal to send to the command when the timeout is reached. Default is SIGKILL" -- \
  -s k -l kill_after -t number --default '' -h "Time to wait after sending the signal before killing the command.\n If not specified, wait indefinitely for the signal to be processed" -- \
  -l lock_file -t string --default '' -h "Lock file to use for locking. If not specified, no locking will be acquired\n By default, the lock is exclusive" -- \
  -l nonblock -t bool -h "Do not wait for the lock to be acquired. If the lock is not acquired, fail" -- \
  -l confirmation_hook -t string --default '' -h 'Provide a script path or command name which accepts cmd and args e.g.:( hook_cmd_or_script -- cmd + [args...] ) and return code 0 if command confirmed or non-zero if command rejected.\n\
It only takes one value any addtional args to the command must be wrapped in a script.' -- \
  ---- "${internal_args[@]}") || exit

eval set -- "${parsed_args}"

FLAGS_envs=()

while [[ $# -gt 0 ]]; do
  [[ "$1" == "--" ]] && { shift; break; }
  case $1 in
    --help)
      printf '%s' "$2"
      exit 0
      ;;
    --env)
      [ -n "$2" ] && FLAGS_envs+=( "$2" )
      shift 2
      ;;
    *)
      arg_name="${1#-}"
      arg_name="${arg_name#-}"
      eval "FLAGS_${arg_name}='${2//\'/\'\\\'\'}'"
      shift 2
      ;;
  esac
done

[ -n "$FLAGS_cwd" ] && pushd "$FLAGS_cwd" > /dev/null

function format_arg() {
  local arg="$1"
  if [[ "$arg" == *\ * ]] ||
      [[ "$arg" == *\$* ]] ||
      [[ "$arg" == *\`* ]] ||
      [[ "$arg" == *\\* ]] ||
      [[ "$arg" == *\&* ]] ||
      [[ "$arg" == *\'* ]] ||
      [[ "$arg" == *\"* ]] ||
      [[ "$arg" == *\!* ]] ||
      [[ "$arg" == *\#* ]] ||
      [[ "$arg" == *\(* ]] ||
      [[ "$arg" == *\)* ]] ||
      [[ "$arg" == *\{* ]] ||
      [[ "$arg" == *\}* ]] ||
      [[ "$arg" == *\[* ]] ||
      [[ "$arg" == *\]* ]] ||
      [[ "$arg" == *\** ]] ||
      [[ "$arg" == *\%* ]] ||
      [[ "$arg" == *\?* ]]
  then
    cu.strings.quoted "$arg"
    exit 0
  fi
  printf '%s' "$arg"
}

function format_command() {
  local cmd=()
  for arg in "$@"; do
    cmd+=("$(format_arg "$arg")")
  done
  cu.strings.join ' ' "${cmd[@]}"
}

function command_verbose() {
  cat <<<"$(format_command "${cmd_and_args[@]}")" 1>&2
}

[[ "${#@}" -gt 0 ]] && cu.errors.die_usage "Unknown arguments: ${@}"
[[ "${#cmd_and_args[@]}" -eq 0 ]] && cu.errors.die_usage "No command provided"

[[ "${cmd_and_args[0]}" == -* ]] && cu.errors.die_usage "${cmd_and_args[0]} is not a valid command."

[[ "$FLAGS_verbose" == "true" ]] && command_verbose

if [ "$FLAGS_confirm" == "true" ]; then
  if [ "$FLAGS_confirmation_hook" != "" ]; then
    "$FLAGS_confirmation_hook" -- "${cmd_and_args[@]}" || exit
  else
    [[ "$FLAGS_verbose" == "false" ]] && command_verbose
    cu.confirm "Confirm command" || exit
  fi
fi

lock_timeout=""
[ "$FLAGS_nonblock" == "true" ] && lock_timeout="0"

[[ "$FLAGS_line" == "true" ]] && cmd_and_args=( _cu.command.lines "${cmd_and_args[@]}" )
[[ -n "$FLAGS_lock_file" ]] && cmd_and_args=( _cu.command.lock "$FLAGS_lock_file" "$lock_timeout" "${cmd_and_args[@]}" )
[[ -n "$FLAGS_timeout" ]] && cmd_and_args=( _cu.command.timeout "$FLAGS_timeout" "$FLAGS_signal" "$FLAGS_kill_after" "${cmd_and_args[@]}" )

for kv in "${FLAGS_envs[@]}"; do
  if [[ "$kv" == *\=* ]]; then
    key="${kv%%=*}"
    [ "$key" == "cmd_and_args" ] && cu.errors.die "Env key can not be $key"
    val="${kv#*=}"
    export "${key}"="${val}" || cu.errors.die "Invalid env variable format: $kv"
  else
    cu.errors.die "${kv} is not in KEY=VALUE format"
  fi
done

exec "${cmd_and_args[@]}"
