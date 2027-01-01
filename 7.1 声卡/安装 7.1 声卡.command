#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ ! -d CloudSurround.driver ]; then
  echo '请下载 Releases 中的安装包，或按 Source/Driver71/README.md 从源码构建声卡。'
  exit 1
fi
exec ../Source/Driver71/install.sh "$PWD/CloudSurround.driver"
