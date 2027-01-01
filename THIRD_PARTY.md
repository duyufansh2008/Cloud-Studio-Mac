# 第三方组件与许可

下列说明对应本仓库中的第三方代码或可选依赖。各组件保留其版权和许可范围。仓库未为其余原创代码另设统一的开放源代码许可证。

| 组件 | 用途与许可文件 |
| --- | --- |
| [SystemAudioTap](https://github.com/heykadirhan/SystemAudioTap/tree/02ac26d322d0f6aca5b0a2358f4b5b04a757482c) | 系统音频与设备转发，已调整单声道输入和多声道路由。[MIT](Source/Resources/SystemAudioTap-LICENSE.txt) |
| [RNNoise](https://github.com/xiph/rnnoise/tree/6cbfd53eb348a8d394e0757b4025c6ded34eb2b6) | 本地麦克风降噪。[BSD](Source/Resources/RNNoise-LICENSE.txt)，各文件另有版权声明 |
| [Signalsmith Stretch](https://github.com/Signalsmith-Audio/signalsmith-stretch) 和 [Linear](https://github.com/Signalsmith-Audio/linear) | 基础变声和信号处理。[Stretch 许可](Source/Resources/Signalsmith-Stretch-LICENSE.txt) 与 [Linear 许可](Source/Resources/Signalsmith-Linear-LICENSE.txt) |
| [BlackHole 0.7.1](https://github.com/ExistentialAudio/BlackHole/tree/v0.7.1) | CloudSurround.driver 是独立的八声道改版，调整了设备标识、声道布局、图标和音量行为。[完整对应源码和构建说明](Source/Driver71/README.md) 随下载包提供，适用 [GPL v3](Source/Driver71/LICENSE)。通话用的 BlackHole 2ch 另行安装 |
| [Project Beatrice](https://github.com/prj-beatrice/beatrice-vst) | 可选 AI 声线接口。[VST 项目 MIT 声明](Source/Resources/Beatrice-VST-MIT.txt) 适用于相应代码，推理库、模型与语料的使用须分别遵守上游条件 |
| [FFmpeg](https://ffmpeg.org/) | 本地文件的音轨分析与解码。用户按需另行安装，应用通过外部命令调用，发布包不包含其二进制 |

## 可选模型

基础版不会下载推理库或声线包。构建 AI 版时，脚本从 [Beatrice 上游资源](https://huggingface.co/fierce-cats/beatrice-2.0.0-alpha/tree/rc.2/rc.0) 获取推理库。使用者在应用中选择下载后，才会获取 [JVS 模型](https://huggingface.co/fierce-cats/beatrice-2.0.0-alpha/tree/rc.2/rc.0/beatrice_paraphernalia_jvs_156_03000000)。两处均检查 SHA-256。公开仓库与预编译包不附带这些文件。

AI 声线按个人非商业用途提供。使用前请核对 [Beatrice](https://prj-beatrice.com/)、[JVS corpus](https://sites.google.com/site/shinnosuketakamichi/research-topics/jvs_corpus) 和 [JVS-MuSiC](https://sites.google.com/site/shinnosuketakamichi/research-topics/jvs_music) 的条件。商业使用需事先取得相应授权。

## 耳机兼容性参考

开发时对照了 [HeadsetControl 的 Cloud III S Wireless 支持](https://github.com/Sapd/HeadsetControl/blob/8607b295be4866fd8b7c1dc2993a82a1eef2d780/lib/devices/hyperx_cloud_3s_wireless.hpp) 和 [HyperHeadset 的电量字段](https://github.com/LennardKittner/HyperHeadset/blob/45757661fdd7bfcd53601f4ca347c5cf7b505a9d/src/bluetooth.rs)。本应用通过 macOS 的 USB 接口与目标耳机通信。安装包不含 Windows 安装器、厂商应用、固件或厂商产品图片。
