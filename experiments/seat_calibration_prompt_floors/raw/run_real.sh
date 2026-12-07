#!/bin/zsh
# Real-API calibration runs for dumb-zone-41, through replay_scenario on seat 1.
set -o pipefail
P=<home>/git/orgs/intersyntactic/claude_code_driver/experiments/probes
C=<home>/.claude/projects/<driver-project>/dumb-zone-calibration
W=<tmp>/dumb-zone-calibration-work
run() { local name=$1 sc=$2; shift 2
  env "$@" STOP_AFTER=2 DEADLINE_SECONDS=240 WORK=$W PASS_ENV=CLAUDE_CODE_TOTAL_TOKENS_REMINDER CLAUDE_CODE_TOTAL_TOKENS_REMINDER=off \
    dart run $P/bin/replay_scenario.dart $C/scenarios/$sc.json $C/runs/$name.out.jsonl /opt/homebrew/bin/claude
  echo "$name done: $(grep -E '^(DEADLINE|EXIT)' $C/runs/$name.out.jsonl | tr '\n' ' ')"; }
run haiku_floor_1 floor
run haiku_floor_2 floor
run haiku_floor_3 floor
run haiku_pad25k pad25k
run haiku_pad50k pad50k
run haiku_lockstep lockstep STEP=1
run opus_floor floor_claude-opus-5-5
run sonnet_floor floor_claude-sonnet-5-5
run fable_floor floor_claude-fable-5-2
