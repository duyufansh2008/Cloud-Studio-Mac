#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
echo '正在为这台 Mac 构建 AI 版。首次构建需要联网获取 Beatrice 库。'
APP="$PWD/AI/Cloud Studio.app" CLOUD_AI=1 ./Source/build.sh
echo '构建完成。请退出旧版，在 AI 文件夹中打开 Cloud Studio。'
