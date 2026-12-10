# Windows 开源 LDAC A2DP 驱动

适用于 Windows 11 22H2 及更新的 x64 版本。Windows 将声音输出到 ACX 播放设备，用户态服务用 AOSP libldac 编码，KMDF 驱动通过 Windows 蓝牙栈把 A2DP 音频发送给已配对的经典蓝牙耳机。支持 LDAC、自适应码率、SBC 回退和 AVRCP 音量与媒体按键。96 kHz、24 位 PCM 输入和 990 kbps 取决于耳机能力、编码配置及链路。

## 设备与验证

- Sony WH-1000XM4 的 A2DP、AVRCP 和 AVRCP Target 硬件 ID 已在 Windows 核对。该型号尚待实机 LDAC 播放验证。
- realme Buds T200 已通过实机 LDAC 96 kHz 播放测试。安装器识别 T200 后按设备实例切换立体声，媒体控制沿用 Windows 的 AVRCP。
- JBL Live 780NC 保留上游的硬件 ID。实机验证记录见[上游发布页](https://github.com/yariktop133/ldac-a2dp-windows/releases/tag/v0.2.295.2029)。
- 安装器只切换所选耳机，并自动重连以释放旧驱动可能仍占用的 LDAC 端点。若重试后仍无法协商到 LDAC，安装器会尝试恢复原驱动。编码服务一次服务一副耳机，改选前请卸载当前安装。

## 安装和回退

1. 在 Windows 蓝牙设置中配对耳机。解压测试包后，可运行以下命令查看匹配结果和当前驱动服务。此命令只读取状态。

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Check
   ```

2. 测试包使用自签名证书。在已启用测试签名并重启的测试机上运行 `install.cmd`，输入要切换的设备编号。也可在管理员 PowerShell 运行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Device "realme Buds T200"`，按设备名或实例 ID 选择。测试签名的常规启用流程是关闭 Secure Boot，运行 `bcdedit /set testsigning on` 后重启。[微软测试签名说明](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/the-testsigning-boot-configuration-option)
3. 在 Windows 声音设置中选择耳机输出并播放音频。打开开始菜单中的 **LDAC A2DP**，查看“实际编码”和链路码率。“实际编码”显示 LDAC 时表示服务报告已协商到 LDAC。
4. 运行 `uninstall.cmd` 可恢复所选耳机原先的驱动并移除本包。在测试机结束验证后，可由管理员运行 `bcdedit /set testsigning off`，重启并恢复 Secure Boot。

设置保存在 `%ProgramData%\LdacA2dp\config\settings.json`，旧版设置仍可读取。服务日志位于 `%ProgramData%\LdacA2dp\ldacsvc.log`。

## 从源码构建

准备支持该 WDK 的 Visual Studio C++ 工具链、WDK 10.0.26100 或更高版本、ACX 1.1、CMake、Ninja 和 .NET 10 SDK。在 x64 Developer Command Prompt 中执行：

```bat
build.cmd
build_driver.cmd Release
powershell -NoProfile -ExecutionPolicy Bypass -File tools\package\make-package.ps1
```

`build.cmd` 运行 AVDTP 和编码服务测试。打包脚本在 `build\package` 生成 ZIP。项目沿用上游 Apache 2.0 许可与版权声明，源码基于 [ldac-a2dp-windows b616e01](https://github.com/yariktop133/ldac-a2dp-windows/tree/b616e01a514af840e99d454051175b4a50518f54)。Alternative A2DP 的 MSI 元数据与公开文档用于厘清目标行为。项目的授权和第三方声明见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。
