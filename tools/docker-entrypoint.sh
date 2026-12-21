#!/bin/sh
set -eu

DATA_DIR="${PROTOBOWL_DATA_DIR:-/app/data}"
mkdir -p "$DATA_DIR"

if [ ! -f "$DATA_DIR/questions.sqlite" ] && [ -f /opt/protobowl/questions.sqlite ]; then
  cp /opt/protobowl/questions.sqlite "$DATA_DIR/questions.sqlite"
fi

exec npm start "$@"
