# 小麦 · macOS 遥控器助手

小麦是 [SayAll v2.0.22](https://github.com/HD838A/remote-mic-app/tree/cc567f01ad4f50051e61ae55b81c18e847bbf806) 的非官方修改版，面向小米 RC003。按住语音键说话，松手结束。音量键保留原单击映射，长按 ＋ 默认开空调，长按 − 默认关空调，两者都可改为「不执行」。

bugplays 于 2026-12-31 修改了应用入口、图标、偏好与日志隔离、语音输出、按键映射、空调控制、构建和测试。上游为 `HD838A/remote-mic-app` 的 `cc567f01ad4f50051e61ae55b81c18e847bbf806`。此仓库仅提供源码，不含官方图标、照片、私有组件、更新器或驱动安装包。

## 构建和模拟测试

在 Apple Silicon Mac 上使用 macOS 14 或更高版本、Swift 6.2 或更高版本和配套的 macOS SDK。本次使用 Apple Swift 6.4.4。无需下载第三方 Swift 包。

```sh
git clone https://github.com/bugplays/xiaomai.git
cd xiaomai
swift test --disable-keychain -j 5
bash scripts/package-xiaomai.sh
codesign --verify --strict --deep --verbose=2 "Output/小麦.app"
```

脚本生成本机临时签名的 App，不安装、不启动、未经公证。已有同名 App 时会输出到新的时间目录，请按末行路径校验。构建号取自当前时间。

## 首次使用

先退出官方 SayAll。需要已配对的 RC003、蓝牙、输入监控和辅助功能权限。语音输入依赖已配置好的虚拟音频设备（如 MiRemoteV 2ch）和外部语音输入工具，快捷键须匹配。小麦不会替你设置系统默认输入设备。

在 `~/Library/Application Support/Xiaomai/` 下自行准备以下本机文件。请只使用自己的设备和可信配置，勿上传配置、扫描输出或凭证。

- **必需的 keys.plist** 用于首次导入。当前没有首次配对向导，缺少有效配置时会退出。根字典中的 `remoteDeviceProfiles` 是 Data，内容为 JSON 编码的单元素 [RemoteDeviceProfile](Sources/RemoteMic/RemoteDeviceProfile.swift) 数组，型号为 `rc003`，需有本机蓝牙 UUID 和键位。将 `selectedRemoteProfileID` 设为该档案的 UUID 字符串，`remoteDeviceProfilesSchemaVersion` 设为整数 1，`customMappingEnabled` 设为布尔真。参见[合成样例](Tests/XiaomaiTests/RoomTests.swift)中的 `importAndPressIsolation`。后续使用独立偏好，不同步外部变更。
- **可选的 room.json** 用于空调。自行准备兼容的 `~/.local/bin/midea-ble-go`，需支持 `scan --timeout 5s`、`status`、`on` 和 `off`，输出格式见 [RoomClimate.swift](Sources/RemoteMic/RoomClimate.swift)。从本机扫描结果中确认唯一目标，将其 UUID 填到 `peripheral`。将 14 字符的 SN 原文、竖线 `|` 和转为小写的 30 字符 adv 拼接，按 UTF-8 编码，不加换行，取 SHA-256 的 64 位小写十六进制结果填到 `fingerprint`。

以下为合成占位值，不能控制设备。

```json
{
  "peripheral": "00000000-0000-0000-0000-000000000000",
  "fingerprint": "0000000000000000000000000000000000000000000000000000000000000000"
}
```

未配置空调时无法执行开关操作。配置后先点「刷新」核实目标。开关操作会核对 UUID 和摘要，先读状态，必要时写一次再回读。结果不明时请先刷新，避免连续开关。

## 验证与许可

已做本机构建和模拟测试。尚未启动成品验证系统授权、真实按键、语音链路、空调控制或与官方 App 的切换。

软件遵循 [GPL-3.0-only](LICENSE.md)。参见[版权与修改说明](COPYRIGHT.md)、[第三方声明](THIRD_PARTY_NOTICES.md)和[上游标志许可](LOGO-LICENSE.md)。小麦图标由[独立绘图脚本](scripts/XiaomaiIcon.swift)生成。
