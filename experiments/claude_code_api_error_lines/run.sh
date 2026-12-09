#!/bin/zsh
# run.sh <fault> <tag>: replays raw/ask.json once against a fresh stand-in
# API on port API_PORT (default 18758) that fails requests to /v1/messages as
# <fault> says: every:<failure> fails every one, once:<failure> only the first
# (see EveryRequestFailure in the stand-in). The request
# bodies go to <out>/<tag>.api.jsonl and claude's stdout to
# <out>/<tag>.out.jsonl, where <out> is OUT or a folder in the system temp
# directory; raw/ is never written. RETRIES, when set, is passed to claude as
# CLAUDE_CODE_MAX_RETRIES. The run ends at claude's result, or after
# DEADLINE_SECONDS (default 600). CLAUDE names the claude binary (default:
# the one on PATH).
set -u
here=${0:A:h}
probes=$here/../probes
out=${OUT:-${TMPDIR:-/tmp}/claude_code_api_error_lines}
fault=$1; tag=$2; port=${API_PORT:-18758}
mkdir -p $out/work
rm -f $out/$tag.api.jsonl
(cd $probes && dart run bin/stand_in_anthropic_api.dart $port $out/$tag.api.jsonl read_note plain $fault) > $out/$tag.api.stdout 2>&1 &
api=$!
sleep 4
pass=
if [[ -n ${RETRIES:-} ]]; then export CLAUDE_CODE_MAX_RETRIES=$RETRIES; pass=CLAUDE_CODE_MAX_RETRIES; fi
start=$SECONDS
(cd $probes && PORT=$port STOP_AFTER=9 PASS_ENV=$pass DEADLINE_SECONDS=${DEADLINE_SECONDS:-600} WORK=$out/work \
  dart run bin/replay_scenario.dart $here/raw/ask.json $out/$tag.out.jsonl ${CLAUDE:-$(whence -p claude)})
echo "replay exit $? after $((SECONDS - start))s -> $out/$tag.out.jsonl"
kill $api
wait $api
