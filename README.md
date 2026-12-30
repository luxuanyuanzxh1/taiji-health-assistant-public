# 太极健康助手

用 Flutter 做的太极跟练和日常记录应用，包含 iOS 客户端、Web 客户端和配套的本地服务。可以按日、周、月和六个月查看睡眠、活动与练习记录，也可以浏览课程目录和训练反馈。

想先看看界面，可以用下面的 Web 演示版。查看示例报告无需 Apple 设备、个人健康数据或云服务账号。

<p align="center">
  <img src="docs/report-demo.png" width="310" alt="健康报告演示截图，示例周日均睡眠 7 小时 30 分、累计活动 170 分钟">
</p>

## 在本机打开演示版

以下命令在 macOS、Flutter 3.47.9、Dart 3.13.7 和 Node.js 22 环境下验证过。需要安装 Flutter、Node.js 和 npm。第一次安装依赖需要联网。

从仓库根目录构建应用。先生成浏览器端的运行文件和模型资源，再打包 Flutter 页面。

```sh
cd apps/taiji_app
npm ci --ignore-scripts --no-audit --no-fund
npm run build
flutter pub get
flutter build web --no-pub --no-web-resources-cdn --no-tree-shake-icons \
  --no-wasm-dry-run --dart-define=TAIJI_PRESENTATION=true
```

在同一终端继续启动自带的服务。它同时提供静态页面和数据接口，下面的配置只监听本机，每次都使用新的测试目录。

```sh
cd ../../services/web_api
dart pub get
mkdir -p ../../work
demo_dir=$(mktemp -d ../../work/preview.XXXXXX)
mkdir -p "$demo_dir/media"
cat > "$demo_dir/config.json" <<JSON
{
  "web_root": "../../apps/taiji_app/build/web",
  "media_root": "$demo_dir/media",
  "state_root": "$demo_dir/state",
  "owner": "local-demo",
  "port": 49623,
  "local_only": true,
  "lan_access": false
}
JSON
dart run bin/server.dart "$demo_dir/config.json"
```

打开 [本机演示页](http://127.0.0.1:49623/)，点击 **开始使用 → 健康报告**。默认周报显示 7 天示例，日均睡眠 7 小时 30 分。切到「日」显示 7 小时，回到「周」再切到上一期间时没有样例，显示空值。按 `Ctrl+C` 停止服务。如果端口被占用，请在配置和浏览器地址中一起换成空闲端口。

## 演示数据和个人记录

- `TAIJI_PRESENTATION=true` 是编译开关。去掉该参数重新构建即可运行普通版。切换版本时请使用新的测试目录并刷新浏览器。
- 演示版只在记录为空、读取正常且没有同步或待确认数据时展示最近七天的示例。已有记录优先，缺失的日期不会用示例填补。示例不写进健康记录，也不用于生成 AI 健康建议。首次使用状态等普通设置仍由本地服务保存。
- **普通版只使用实际记录。** 检测到本地课程只会更新可选课程，不会生成训练、补写健康数据或自动开启个性化。缺失的测量值显示为空，真实的零值会保留。可比记录不足时显示“暂不定态”。
- **从旧版升级时**，应用会在读取时排除可识别的旧模拟训练、健康摘要和补填字段。同一天的真实测量仍会保留。有混入示例风险的旧汇总报告需要重新生成。此过滤也适用于训练查询、AI 摘要和记录导出，不会批量删除本机原始数据。
- 应用用于练习记录和日常回顾，节律状态与训练反馈不能用于医学诊断。

## 课程、设备和可选服务

<p>
  <img src="apps/taiji_app/assets/course_covers/001.jpg" width="45%" alt="序言课程卡片">
  <img src="apps/taiji_app/assets/course_covers/094.jpg" width="45%" alt="连贯练习课程卡片">
</p>

公开版包含 90 张根据课程目录绘制的卡片和播放索引，未附教学原片或视频截帧。课程播放和动作跟练需要自行准备有使用权的媒体与匹配的参考数据。在 macOS 上，从 `apps/taiji_app` 目录执行 `swift tools/render_course_cards.swift ../../work/cards` 可以重新生成卡片，输出目录须为空或尚未创建。

| 代码 | 用途 |
| --- | --- |
| [apps/taiji_app](apps/taiji_app) | Flutter 界面、健康统计、课程与跟练逻辑、iOS 原生桥接和浏览器运行文件 |
| [services/web_api](services/web_api) | Dart 本地服务，提供页面、状态存储、媒体和同步接口 |
| [services/mobile_voice](services/mobile_voice) | 可选的移动端语音服务 |
| [services/minimax_tts](services/minimax_tts) | 可选的语音合成转发服务 |

iOS 真机运行需自行配置 Xcode 签名、应用标识和所需权限。健康同步、摄像头、云端对话与语音功能需要对应设备或服务。仓库不提供个人配置、运行数据库、签名材料或服务凭据。请勿将测试服务直接暴露到公网。

## 运行测试

在 `apps/taiji_app` 目录完成依赖安装后执行以下命令。

```sh
dart analyze lib test integration_test
flutter test --no-pub
flutter test --no-pub --dart-define=TAIJI_PRESENTATION=true
npm test
node --test test/divination/cast.test.mjs
```

### 历史记录回归检查

旧版在首次发现可用课程时自动生成历史，即使用户从未训练过。现在课程加载与记录写入分开，演示数据只供报告页展示。准备好 Flutter 依赖后，在仓库根目录运行 `python3 tools/check_record_history.py` 可离线检查两种构建，覆盖本地课程、首次启动、重新打开、旧版混合记录、实际训练保存和演示隔离。检查使用测试数据，无需云服务。

在仓库根目录执行以下命令可分别测试三个服务。

```sh
(cd services/web_api && dart pub get && dart test)
(cd services/mobile_voice && node --test *.test.js)
(cd services/minimax_tts && python3 -B -m unittest discover -p 'test*.py')
```

## 第三方材料

随项目保留的许可与来源说明包括 [字体](apps/taiji_app/assets/fonts/OFL.txt)、[MediaPipe](apps/taiji_app/ios/Packages/MediaPipeTasks/LICENSE)、[Silero VAD](apps/taiji_app/ios/Packages/SileroVAD/ORIGIN.md) 和 [Web 组件](apps/taiji_app/web/divination/)。使用或分发这些资源时请遵循各自许可。
