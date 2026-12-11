#!/bin/sh
# Run one Lua expression in Hammerspoon, for Karabiner's shell_command rules.
# The hs CLI sometimes blocks on its message port; the alarm makes sure a stuck call
# ends after 3 s instead of piling up processes. Usage: hs-call.sh 'screenshotCrop()'
HS=/opt/homebrew/bin/hs
[ -x "$HS" ] || HS=/usr/local/bin/hs
exec /usr/bin/perl -e 'alarm 3; exec @ARGV' "$HS" -c "$1"
