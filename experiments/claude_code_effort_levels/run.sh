#!/bin/zsh
# run.sh <version> <model> <effort> <port>: replays raw/say_ok.json once,
# with its model set to <model>, against a fresh stand-in API on <port>.
# <effort> is passed as --effort, or not at all when it is "none"; with
# ENV_EFFORT set, it is passed as CLAUDE_CODE_EFFORT_LEVEL instead.
# <version> is "new" (the claude on PATH, or CLAUDE) or "old" (node with
# 2.1.112's cli.js in CLIJS). Output goes to <out>/<version>/<model>.<effort>
# .{api,out}.jsonl, where <out> is OUT or a folder in the system temp
# directory; raw/ is never written.
set -u
here=${0:A:h}
probes=$here/../probes
version=$1; model=$2; effort=$3; port=$4
out=${OUT:-${TMPDIR:-/tmp}/claude_code_effort_levels}/$version
tag=$model.$effort${ENV_EFFORT:+.env}
mkdir -p $out/work
rm -f $out/$tag.api.jsonl
scenario=$out/$tag.scenario.json
sed "s/\"claude-haiku-5-5\"/\"$model\"/" $here/raw/say_ok.json > $scenario
(cd $probes && dart run bin/stand_in_anthropic_api.dart $port $out/$tag.api.jsonl none plain) > $out/$tag.api.stdout 2>&1 &
api=$!
sleep 4
vars=(PORT=$port DEADLINE_SECONDS=40 WORK=$out/work)
if [[ $effort != none ]]; then
  if [[ -n ${ENV_EFFORT:-} ]]; then vars+=(CLAUDE_CODE_EFFORT_LEVEL=$effort PASS_ENV=CLAUDE_CODE_EFFORT_LEVEL)
  else vars+=(EFFORT=$effort); fi
fi
if [[ $version == old ]]; then
  vars+=(OLD=1 CLIJS=$CLIJS); claude=$(whence -p node)
else
  claude=${CLAUDE:-$(whence -p claude)}
fi
(cd $probes && env $vars dart run bin/replay_scenario.dart $scenario $out/$tag.out.jsonl $claude) > /dev/null 2>&1
kill $api
wait $api 2>/dev/null
rm -f $scenario
