#!/bin/sh
# anthem-mcp self-test: a bad id must come back as isError, never a crash; version and annotations are right.
#   swift build --product anthem-mcp && sh checks/mcp-selftest.sh
set -e
BIN=${1:-.build/debug/anthem-mcp}
OUT=$(printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}' \
  '{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"anthem_look","arguments":{"id":"a b&c"}}}' \
  '{"jsonrpc":"2.0","id":4,"method":"tools/list"}' \
  | ANTHEM_URL=http://127.0.0.1:1 "$BIN")
fail() { echo "mcp-selftest: FAIL $1"; echo "$OUT"; exit 1; }
echo "$OUT" | grep '"id":1' | grep -q '"protocolVersion":"2024-11-05"' || fail "known protocol version not echoed"
echo "$OUT" | grep '"id":2' | grep -q '"protocolVersion":"2025-06-18"' || fail "unknown protocol version not answered with 2025-06-18"
echo "$OUT" | grep '"id":3' | grep -q '"isError":true' || fail "bad id did not answer isError"
echo "$OUT" | grep '"id":4' | grep -q '"readOnlyHint":true' || fail "no readOnlyHint"
echo "$OUT" | grep '"id":4' | grep -q '"destructiveHint":true' || fail "no destructiveHint"
echo "mcp-selftest: all pass"
