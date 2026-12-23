# WalkFi

**用 Mac 排查 Wi-Fi 接入点配置。** 确认连上了哪台 AP，定位漫游时的中断，再用同一测点的对照记录判断换信道是否有效。

[下载 macOS 版](https://github.com/lyeeonardo/WalkFi/releases/latest) · [English](README.md) · [诊断规则](docs/diagnostics.zh-CN.md) · [Apache-2.0](LICENSE)

![WalkFi 展示双目标尖峰、上传异常和切换信道前后的数据差异](docs/images/zh-diagnose.png)

*截图均使用模拟数据。所有分析在本机完成，程序不会修改 AP 设置。*

## 从一个具体问题开始

| 现象 | 排查方法 |
| --- | --- |
| 信号很强，响应偶尔很慢 | 在「AP 排障」点「定点 40 轮」。再添加有线节点，看两条路径是否同步变慢。 |
| 走到房间交界处时通话卡顿 | 进入「实时」开始走测，标记位置。在「回看」里对照信号、切换、断开和探测超时。 |
| 设了不同信道，仍担心互相干扰 | 在「配置核对」查看完整的 20 MHz 子信道组合，再让相邻 AP 同时传输来验证。 |
| 想判断换信道有没有改善 | 在同一位置分别运行「信道测速」，打开「AP 排障」选择对照记录，比较空闲 P95、上下行和 RSSI。 |
| 上下行都卡在约 94 Mbps | 先查 AP 上联和交换机端口的协商速率，再用有线连接复测。 |

## 安装

适用于 macOS 13 及以上，支持 Apple 芯片和 Intel。界面跟随系统语言切换简体中文或英文。

1. 在 [Releases](https://github.com/lyeeonardo/WalkFi/releases/latest) 下载通用版 ZIP 和同名 `.sha256` 文件。在下载目录运行 `shasum -a 256 -c WalkFi-2.0.0-macOS-universal.zip.sha256`。
2. 解压后将 **WalkFi.app** 放进「应用程序」。当前版本使用本地临时签名，未通过 Apple 公证，首次启动可能被系统拦截。请先阅读 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)，也可按下方说明自行编译。校验和只用于核对文件完整性。
3. 探测时允许访问本地网络。macOS 需要定位权限才能向应用提供 Wi-Fi 名称与 BSSID。WalkFi 不请求地理坐标。未授权仍可测试路由器延迟。识别 AP 切换和验证测速对象需要 BSSID。

**第一次测试无需服务器。** 默认自动读取 Wi-Fi 接口的 IPv4 网关。若未能识别，按 ⌘, 打开设置，手动填写路由器地址。可选有线节点、第二台局域网主机、外网目标或 TCP 服务。

## 如何验证配置

1. 在「配置核对」给 BSSID 命名，可填写计划主信道和频宽。这里展示当前连接及最近 50 条记录里每个 BSSID 的末次观测。程序不会主动扫描附近网络。
2. 暂停大流量传输，在固定位置测 40 轮空闲延迟。走测时用 ⌘1–5 标记测点，⌘6 标记移动。菜单栏可查看实时信号和主信道。
3. 在 AP 控制器里只改一项设置，核对实际连接的 BSSID 和频宽后原位复测，再恢复原配置作为对照。换一台终端同步测试，可帮助区分终端行为和共享链路问题。

![走测曲线同步显示信号、延迟、接入点切换和信道变化](docs/images/zh-live.png)

<details>
<summary>查看配置核对和信道测速界面</summary>

![配置核对页显示频谱重叠和实测与计划的差异](docs/images/zh-plan.png)

![信道测速页显示各主信道的空闲、下载和上传结果](docs/images/zh-speed.png)

</details>

## 可选的局域网双向测速

请选用自己管理的有线节点，与 Mac 的 Wi-Fi 位于同一个私有 IPv4 子网。测试会占用带宽。先做 40 轮空闲探测，随后分别下载、上传，支持单连接或四连接，每个方向可选 5、8 或 12 秒。若 AP、频段、主信道、频宽或本地地址改变，程序会中止本轮，排障建议不采用中止轮次的吞吐数据。

### iPerf3

在 Mac 上运行 `brew install iperf3` 安装 [iPerf3](https://formulae.brew.sh/formula/iperf3)。在可信局域网的有线节点上启动 `iperf3 -s -p 5201`，完成测试后停止服务。在「设置 → 信道测速」填写有线节点 IPv4 和对应端口。程序从 [iPerf3](https://software.es.net/iperf/invoking.html) 的 JSON 结果读取接收端统计，识别 `/opt/homebrew/bin`、`/usr/local/bin` 和 `/opt/local/bin` 目录下的可执行文件。

### SSH + Python

填写受信任的 SSH 主机别名或 `user@host`，同时填写有线节点 IPv4。SSH 固定连接该地址，要求预先验证过主机密钥并可免交互登录。Mac 需安装 Python 3，Linux 节点需有 `/usr/bin/python3` 和 `/usr/bin/timeout`。无需安装常驻服务。

临时进程只在节点的局域网地址上监听 TCP，校验对端地址和本轮令牌后关闭监听。直连预检失败时可切换至 SSH 传输。加密开销会影响吞吐量，应在相同通道下比较。SSH 别名只保存在本机设置中，不写进走测记录。

## 隐私和限制

- 记录保存在 `~/Library/Application Support/WalkFi/Records/`。没有注册、行为统计或自动上传。探测与测速只访问你选择的目标，勾选外网探测时会联系所填地址。
- 「AP 排障 → 导出匿名报告」保留汇总数据和验证建议，不含 SSID、BSSID、IP、标题、AP 别名、时间戳和备注。原始记录与 CSV 可能包含这些信息，分享前请检查。
- ICMP 无响应也可能源于过滤，TCP 失败包括连接被拒绝。信道重叠、周期性尖峰、低吞吐都是待验证的线索。详见[测量规则和限制](docs/diagnostics.zh-CN.md)。
- 可直接读取 v1 本机历史记录。首次使用新版时请核对探测和测速节点。部分旧记录缺少端点信息。

## 构建与测试

在安装了 Swift 6 和对应 macOS SDK 的 Mac 上运行以下命令。可使用 Xcode 或命令行工具。程序使用 SwiftUI、CoreWLAN、CoreLocation 和 SystemConfiguration，无第三方 Swift 包依赖。

```sh
bash build.sh
bash Scripts/test.sh
```

构建脚本编译双架构程序，在临时目录签名，重新解压验证后把 ZIP 和校验文件放入 `build/`。默认测试使用模拟 Wi-Fi、独立偏好设置和本机套接字对。若安装了 iPerf3，可运行 `bash Scripts/test.sh --loopback`，额外验证 `127.0.0.1` 上的真实双向传输。

采用 [Apache License 2.0](LICENSE)。
