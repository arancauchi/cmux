#!/bin/bash
# Starts the AppKit target inside winshare2's own login session.
set -u
uid=$(id -u winshare2); sudo -n pkill -u winshare2 -x "Setup Assistant"; sudo -n rm -f /tmp/second.log; sudo -n mkdir -p /Users/Shared/ws; sudo -n cp "$1/TargetKit" /Users/Shared/ws/; sudo -n chmod 755 /Users/Shared/ws /Users/Shared/ws/TargetKit
sudo -n launchctl asuser "$uid" sudo -n -u winshare2 /Users/Shared/ws/TargetKit --log /tmp/second.log --title second --front 1 >/tmp/second.err 2>&1 &
sleep 4; sudo -n chmod 644 /tmp/second.log; tail -2 /tmp/second.err; tail -1 /tmp/second.log
