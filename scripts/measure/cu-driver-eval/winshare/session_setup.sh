#!/bin/bash
# Disposable guest only: a second account, and Screen Sharing on. SIP is off in this image.
set -u
pw="$1"
sudo -n sysadminctl -addUser winshare2 -fullName winshare2 -password "$pw" -home /Users/winshare2 2>&1 | tail -2
sudo -n createhomedir -c -u winshare2 2>&1 | tail -1
for kv in DidSeeCloudSetup DidSeeSiriSetup DidSeePrivacy DidSeeAppearanceSetup DidSeeScreenTime DidSeeActivationLock DidSeeTouchIDSetup DidSeeApplePaySetup DidSeeTrueTone DidSeeAccessibility DidSeeIntelligence; do sudo -n -u winshare2 defaults write com.apple.SetupAssistant "$kv" -bool true; done
sudo -n -u winshare2 defaults write com.apple.SetupAssistant LastSeenCloudProductVersion "$(sw_vers -productVersion)"
sudo -n -u winshare2 defaults write com.apple.SetupAssistant LastSeenBuddyBuildVersion "$(sw_vers -buildVersion)"
db="/Library/Application Support/com.apple.TCC/TCC.db"
for id in com.apple.RemoteDesktopAgent com.apple.screensharing.daemon com.apple.screensharing.agent; do for s in kTCCServiceScreenCapture kTCCServicePostEvent kTCCServiceAccessibility; do
  sudo -n sqlite3 -cmd ".timeout 15000" "$db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('$s','$id',0,2,4,1,0);"; done; done
sudo -n launchctl kickstart -k system/com.apple.tccd.system
sudo -n launchctl enable system/com.apple.screensharing
sudo -n launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.screensharing.plist 2>&1
sudo -n /System/Library/CoreServices/RemoteManagement/ARDAgent.app/Contents/Resources/kickstart -activate -configure -access -on -users lume,winshare2 -privs -all -clientopts -setreqperm -reqperm no -restart -agent 2>&1 | tail -3
for _ in $(seq 20); do nc -z 127.0.0.1 5900 && { echo "port open"; break; }; sleep 1; done
