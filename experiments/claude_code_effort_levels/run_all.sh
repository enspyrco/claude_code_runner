#!/bin/zsh
# run_all.sh: every model with every effort setting, on 2.1.332 ("new") and
# 2.1.112 ("old", cli.js in CLIJS), one model per port at a time; then the
# CLAUDE_CODE_EFFORT_LEVEL variable on two models. See run.sh for OUT.
here=${0:A:h}
models=(claude-haiku-4-5 claude-sonnet-4-5 claude-opus-4-6 claude-opus-4-7 claude-haiku-5-5 claude-sonnet-5-5 claude-opus-5-5 claude-fable-5-2)
efforts=(none low medium high xhigh max ultra)
for version in new old; do
  port=18810
  for model in $models; do
    port=$((port + 1))
    (for effort in $efforts; do $here/run.sh $version $model $effort $port; done) &
  done
  wait
done
port=18830
for version in new old; do
  for model in claude-opus-4-7 claude-opus-5-5; do
    port=$((port + 1))
    (for effort in low max ultra; do ENV_EFFORT=1 $here/run.sh $version $model $effort $port; done) &
  done
done
wait
