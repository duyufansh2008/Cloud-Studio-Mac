#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
driver="${1:-$src/build/CloudSurround.driver}"
dst=/Library/Audio/Plug-Ins/HAL/CloudSurround.driver
if [[ -e "$dst" ]];then
  [[ ! -L "$dst" && "$(plutil -extract CFBundleIdentifier raw "$dst/Contents/Info.plist")" = local.cloudstudio.Surround71.driver ]]
  installed="$(plutil -extract CFBundleVersion raw "$dst/Contents/Info.plist")"
  if [[ "$installed" = 2 ]];then echo "新版 Cloud Studio 7.1 已安装。";exit 0;fi
  [[ "$installed" = 1 ]] || { echo "本机已有其他版本，已保留。"; exit 1; }
fi
test "$(plutil -extract CFBundleVersion raw "$driver/Contents/Info.plist")" = 2
test "$(plutil -extract CFBundleIdentifier raw "$driver/Contents/Info.plist")" = local.cloudstudio.Surround71.driver
codesign --verify --strict --deep "$driver"
staging="$(mktemp -d)"
trap '/bin/rm -rf "$staging"' EXIT
pkgbuild --root "$driver" --identifier local.cloudstudio.Surround71.pkg --version 1.1 --install-location "$dst" --ownership recommended "$staging/CloudSurround.pkg"
digest="$(shasum -a 256 "$staging/CloudSurround.pkg"|cut -d ' ' -f1)"
osascript - "$staging/CloudSurround.pkg" "$digest" <<'OSA'
on run argv
  set pkg to quoted form of item 1 of argv
  set checkHash to quoted form of item 2 of argv
  set command to "set -eu; tmp=$(/usr/bin/mktemp -d /private/tmp/cstudio.XXXXXXXX); trap '/bin/rm -rf \"$tmp\"' EXIT; /bin/cp " & pkg & " \"$tmp/local.pkg\"; test \"$(/usr/bin/shasum -a 256 \"$tmp/local.pkg\" | /usr/bin/cut -d ' ' -f1)\" = " & checkHash & "; d=/Library/Audio/Plug-Ins/HAL/CloudSurround.driver; test ! -L \"$d\"; if test -e \"$d\"; then test \"$(/usr/bin/plutil -extract CFBundleIdentifier raw $d/Contents/Info.plist)\" = local.cloudstudio.Surround71.driver; test \"$(/usr/bin/plutil -extract CFBundleVersion raw $d/Contents/Info.plist)\" = 1; fi; /usr/sbin/installer -pkg \"$tmp/local.pkg\" -target /; /usr/bin/codesign --verify --deep --strict /Library/Audio/Plug-Ins/HAL/CloudSurround.driver; /usr/bin/killall -TERM coreaudiod"
  do shell script command with administrator privileges with prompt "安装或更新 Cloud Studio 7.1 的音量同步功能，并短暂重启音频服务。"
end run
OSA
