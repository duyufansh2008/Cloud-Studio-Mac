# Cloud Studio 7.1 虚拟声卡

这是一个独立的 macOS HAL 音频服务器插件，用于将八声道游戏输出传给 Cloud Studio。该设备的 UID 为 local.cloudstudio.Surround71_UID。驱动本身不接触耳机 HID，不采集物理麦克风，也没有登录常驻进程。启用渲染后，应用读取这张虚拟声卡的回送端。其他具有相应音频权限的应用也可能读取路由到这张卡的音频。

## 1.1 音量同步

搭配 Cloud Studio 1.6 或更新版本。保持相同的设备 UID、八声道布局和 48 kHz 时钟。模型标识改为 local.cloudstudio.Surround71_LinkedVolume_v1。主音量交由应用同步给耳机，回送不再二次衰减。静音和零音量仍在声卡本地切断声音。请勿用旧版应用控制此版声卡。安装脚本允许更新同标识的 1.0 版本，已安装 1.1 时直接退出。

## 来源与改动

驱动源自 [Existential Audio 的 BlackHole](https://github.com/ExistentialAudio/BlackHole)，上游版本 v0.7.1，提交 e2b22aaaba4e507a097131704bf96dabc004d9cf。驱动及相应改动按 [GPL v3](LICENSE) 提供。保留上游版权，替换了产品名、设备 UID、工厂 UUID 和图标。构建时固定为八声道 48 kHz 浮点 PCM，设置了侧环绕和后环绕标签，允许用作默认播放设备，禁用默认输入和系统提示音设备资格。主程序通过 Core Audio 公开设备接口与之通信。

采用 [Apple 的 Audio Server Plug-in 模型](https://developer.apple.com/documentation/coreaudio/creating-an-audio-server-driver-plug-in)。声道顺序对应 [MPEG 7.1 C](https://developer.apple.com/documentation/coreaudiotypes/kaudiochannellayouttag_mpeg_7_1_c)。提供的二进制为 Apple Silicon 本机临时签名版本，未公证。驱动和主程序独立安装。若已安装 1.1，无需重复执行。

## 构建与安装

进入此目录后运行以下命令。build.sh 只在指定输出目录写入文件，验证动态加载、格式与声道标签。install.sh 会请求管理员授权，安装到 /Library/Audio/Plug-Ins/HAL/CloudSurround.driver 并短暂重启音频服务。本版允许升级 1.0，遇到其他同名驱动会直接退出。请先停止播放和通话。

~~~sh
./build.sh "$PWD/build"
./install.sh "$PWD/build/CloudSurround.driver"
~~~

## 只读检查与卸载

运行以下命令仅检查已安装声卡的布局和输入输出格式。

~~~sh
clang -fobjc-arc Verify.m -framework CoreAudio -framework Foundation -o /tmp/cloudstudio71-verify-$$
/tmp/cloudstudio71-verify-$$
~~~

卸载前停止 7.1，确认默认输出已经切回耳机，退出 Cloud Studio，然后在此目录执行 ./uninstall.sh。该命令需要管理员授权，移除这个独立插件和安装收据并短暂重启音频服务。它保留 BlackHole 2ch、Cloud Studio 应用和本地预设。
