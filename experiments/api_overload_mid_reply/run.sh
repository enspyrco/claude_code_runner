#!/bin/zsh
# run.sh <overload> <tag>: replays raw/ask.json once against a fresh stand-in
# API on port 18757 whose first reply fails with overloaded_error at
# <overload> (http529, before-start, after-start, after-text, after-block,
# in-tool); the replies after it follow PLAN (default plain; calls=1 makes
# the first of them propose two tool calls), calling TOOL (default read_note;
# mcp__standin__read_note is the name claude offers it under). The request
# bodies go to
# <out>/<tag>.api.jsonl and claude's stdout to <out>/<tag>.out.jsonl, where
# <out> is OUT or a folder in the system temp directory; raw/ is never
# written. The run ends at claude's result, or after DEADLINE_SECONDS
# (default 180). CLAUDE names the claude binary (default: the one on PATH).
set -u
here=${0:A:h}
probes=$here/../probes
out=${OUT:-${TMPDIR:-/tmp}/api_overload_mid_reply}
overload=$1; tag=$2
mkdir -p $out/work
rm -f $out/$tag.api.jsonl
(cd $probes && dart run bin/stand_in_anthropic_api.dart 18757 $out/$tag.api.jsonl ${TOOL:-read_note} ${PLAN:-plain} $overload) > $out/$tag.api.stdout 2>&1 &
api=$!
sleep 4
(cd $probes && PORT=18757 STOP_AFTER=9 DEADLINE_SECONDS=${DEADLINE_SECONDS:-180} WORK=$out/work \
  dart run bin/replay_scenario.dart $here/raw/ask.json $out/$tag.out.jsonl ${CLAUDE:-$(whence -p claude)})
echo "replay exit $? -> $out/$tag.out.jsonl"
kill $api
wait $api
