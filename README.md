# EncoBar

为 OPPO Enco X3 设计的 macOS 耳机控制应用。通过蓝牙直接读取耳机状态，在独立设置窗口或菜单栏面板中调节听音模式。

适用于配备 Apple 芯片、运行 macOS 26 或更高版本的 Mac。

## 安装与使用

1. 从 [Releases](https://github.com/Caui5/EncoBar/releases) 下载 `EncoBar-Mac.zip`，解压后将 `EncoBar.app` 放入 `~/Applications`。安装包使用本机签名，未经 Apple 公证。其他 Mac 建议从源码构建。
2. 在系统蓝牙设置中连接名为 `OPPO Enco X3` 的耳机。首次运行 EncoBar 时允许蓝牙访问。
3. 在「耳机」页查看左右耳和充电盒电量，切换关闭、降噪或通透模式。降噪可选智能、轻度、中度和深度。空间音频、头部跟踪和游戏模式取决于耳机固件报告的能力。
4. 在「通用」页设置登录启动、菜单栏图标、悬停提示和连接时自动展开。可以选择米白或雅黑外观。系统蓝牙页面中的设备类型不受影响。

关闭设置窗口后，应用继续在后台运行。点击菜单栏耳机图标可展开或收起快捷面板。隐藏图标后可以通过聚焦搜索重新打开 EncoBar。

| 快捷键 | 操作 |
| --- | --- |
| Control + Option + 逗号 | 打开耳机设置 |
| Control + Option + E | 展开或收起快捷面板 |
| Control + Option + N | 切换降噪和通透 |
| Esc | 收起快捷面板 |

充电盒电量显示横线表示暂未收到读数。若无法连接控制通道，退出其他耳机控制工具后再重连。可在「系统设置 → 隐私与安全性 → 蓝牙」检查授权。

## 从源码构建

需要安装包含 Swift 编译器和 macOS 26 或更新 SDK 的 Xcode 命令行工具。首次在新 Mac 上构建时运行以下命令。

```bash
./setup-signing.sh
./build.sh
```

已有签名身份时只需运行 `./build.sh`。脚本会生成 `build/EncoBar.app`，验证签名并执行离线协议测试。

签名脚本在本机登录钥匙串中创建专用证书和不可导出的私钥。它不会更改系统信任设置。请保留原有的 EncoBar Local Code Signing 身份，并保持安装路径和应用标识 `local.encobar.x3` 不变。更换证书、重置隐私设置或迁移到另一台 Mac 后可能需要重新授权。

## 来源

- 蓝牙通信代码改编自 [BudsDeck](https://github.com/notacp/BudsDeck/tree/1f12e8c)，见 [MIT 授权声明](BudsDeck-LICENSE.txt)。
- 功能位和命令格式参考 [QuickBuds 协议文档](https://github.com/spizganed/QuickBuds/blob/main/docs/OPPO-PROTOCOL.md)。
- 米白和雅黑产品图来自 OPPO，版权归原权利人所有。见[图片来源](Assets/Sources.txt)。
