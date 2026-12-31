#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
LUA="${LUA:-lua5.4}"

nebra build > /dev/null || { echo "build failed"; exit 1; }
"$LUA" tests/container.lua Server
"$LUA" tests/container.lua Client
