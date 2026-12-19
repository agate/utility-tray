#!/bin/sh
# Turn Bluetooth off and back on, for when the keyboard will not reconnect.
# The steps are joined with ; (the power-on always runs). If this script is stopped halfway (a timeout,
# Quit), the trap starts the power-on in a process group of its own, so the runner's SIGKILL to this
# script's group a few seconds later cannot stop it: Bluetooth never stays off.
on() { blueutil -p 1; }
on_detached() { /usr/bin/perl -e 'setpgrp(0, 0); exec @ARGV' blueutil -p 1 </dev/null >/dev/null 2>&1 & }
trap 'on_detached; exit 143' TERM
trap 'on_detached; exit 130' INT

blueutil -p 0; sleep 1; on

if [ "$(blueutil -p)" = "1" ]; then
    echo "UTILITY_TRAY_STATUS: Bluetooth is on"
else
    echo "UTILITY_TRAY_STATUS: Bluetooth is off"
    exit 1
fi
