#!/bin/zsh
# run.sh <sdk|runner>: asks one question through the Agent SDK or through the
# runner, each starting the recording claude in place of the real one, against
# a fresh stand-in API on API_PORT (default 18759) whose first reply calls
# mcp__tools__read_note twice and whose later ones say "done". Writes to OUT
# (default a folder in the system temp directory):
#   <side>.record.jsonl  what passed between the client and claude
#   <side>.api.jsonl     the requests the stand-in received
#   <side>.stdout        what the client printed
# CLAUDE names the real claude (default: the one on PATH). raw/ is never
# written.
set -u
here=${0:A:h}
probes=$here/../probes
out=${OUT:-${TMPDIR:-/tmp}/sdk_reference_recording}
side=$1; port=${API_PORT:-18759}
real=${CLAUDE:-$(whence -p claude)}
mkdir -p $out
scratch=$(mktemp -d)
mkdir -p $scratch/home $scratch/config $scratch/work

(cd $probes && dart compile exe -o $scratch/recording_claude bin/recording_claude.dart) > /dev/null || exit 1
cat > $scratch/claude <<EOF
#!/bin/sh
export RECORDER_LOG='$out/$side.record.jsonl' RECORDER_CLAUDE='$real' RECORDER_STAND_IN_PORT='$port' RECORDER_PARENT=\$\$
'$scratch/recording_claude' "\$@" <&0 &
wait \$!
EOF
chmod +x $scratch/claude

rm -f $out/$side.api.jsonl $out/$side.record.jsonl
(cd $probes && dart run bin/stand_in_anthropic_api.dart $port $out/$side.api.jsonl mcp__tools__read_note) > $out/$side.api.stdout 2>&1 &
api=$!
sleep 4
case $side in
  sdk)
    (cd $here/sdk && [[ -d node_modules ]] || npm install --silent) || exit 1
    (cd $here/sdk && node ask.mjs $scratch/claude $scratch/work $scratch) > $out/$side.stdout 2>&1 ;;
  runner)
    (cd $probes && dart run bin/ask_through_runner.dart $scratch/claude $scratch/work) > $out/$side.stdout 2>&1 ;;
  *) echo "run.sh <sdk|runner>"; kill $api; exit 2 ;;
esac
echo "$side exit $? -> $out/$side.record.jsonl"
kill $api
wait $api 2>/dev/null
rm -rf $scratch
