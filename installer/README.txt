Windows 开源 LDAC A2DP 驱动

适用系统：Windows 11 22H2 或更新版本，x64。
设备：realme Buds T200、Sony WH-1000XM4、JBL Live 780NC。

配对并连接耳机后，运行 install.cmd，输入要切换的设备编号。
安装器只切换选中的耳机，自动重连并核验是否协商到 LDAC。
如果重试后仍无法协商到 LDAC，安装器会尝试恢复原驱动。

只检查设备和当前驱动：
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Check
在管理员 PowerShell 中明确指定设备：
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Device "realme Buds T200"

这是自签名测试包。测试机须已开启 Windows 测试签名并重启。
常规启用方式是在 UEFI 关闭 Secure Boot，管理员运行：
  bcdedit /set testsigning on

在 Windows 声音设置中选择耳机输出并播放音频。
开始菜单 > LDAC A2DP，可查看实际编码和链路码率。
运行 uninstall.cmd 可恢复所选耳机的原驱动。
编码服务一次服务一副耳机。如需改选，先卸载当前安装。
结束测试后，可由管理员关闭测试签名并重启，恢复 Secure Boot：
  bcdedit /set testsigning off

编码服务日志：%ProgramData%\LdacA2dp\ldacsvc.log
设置：%ProgramData%\LdacA2dp\config\settings.json
授权：Apache License 2.0，见 LICENSE 和 NOTICE。
