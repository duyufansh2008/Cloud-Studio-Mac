#!/bin/bash
set -eu
path=/Library/Audio/Plug-Ins/HAL/CloudSurround.driver
if [[ ! -e "$path" ]]; then exit 0; fi
test "$(plutil -extract CFBundleIdentifier raw "$path/Contents/Info.plist")" = local.cloudstudio.Surround71.driver
osascript <<'OSA'
do shell script "set -eu; d=/Library/Audio/Plug-Ins/HAL/CloudSurround.driver; test ! -L \"$d\"; test \"$(/usr/bin/plutil -extract CFBundleIdentifier raw \"$d/Contents/Info.plist\")\" = local.cloudstudio.Surround71.driver; /bin/rm -rf \"$d\"; /usr/sbin/pkgutil --forget local.cloudstudio.Surround71.pkg || true; /usr/bin/killall -TERM coreaudiod" with administrator privileges with prompt "移除 Cloud Studio 7.1 声卡并重启音频服务。保留 BlackHole 2ch。"
OSA
