<p align="center">
  <img alt="轻数 Qingshu" src="assets/icon/ont_logo_square_color_back_1024x1024.png" width="112" />
</p>

<h1 align="center">轻数 · Qingshu</h1>

<p align="center">
  <b>轻量、纯粹、本地优先的个人饮食、运动与日用消耗品记录 App</b><br />
  无广告 · 无订阅 · 数据完全留在你自己的手机里
</p>

<p align="center">
  <a href="https://github.com/Xinzhikab/qingshu/releases/latest">
    <img alt="Latest Release" src="https://img.shields.io/github/v/release/Xinzhikab/qingshu?style=flat-square&color=2FA97A&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC" />
  </a>
  <a href="https://github.com/Xinzhikab/qingshu/actions/workflows/release.yml">
    <img alt="Release Build" src="https://img.shields.io/github/actions/workflow/status/Xinzhikab/qingshu/release.yml?style=flat-square&label=APK%20%E6%9E%84%E5%BB%BA" />
  </a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%208.0%2B-3DDC84?style=flat-square" />
  <a href="LICENSE">
    <img alt="License" src="https://img.shields.io/badge/license-GPLv3-blue?style=flat-square" />
  </a>
</p>

---

## 下载安装

前往 [**Releases 页面**](https://github.com/Xinzhikab/qingshu/releases/latest) 下载最新的 `qingshu-v*-arm64.apk`（约 41 MB，适用于绝大多数现代 Android 手机）直接安装即可。

- 安装后可在 App 内 **「设置 → 检查更新」** 一键检测新版本，支持 **国内加速下载** 与 **GitHub 原链下载**。

---

## 核心特性

### 1. 一目了然的今日首页
- **热量与水杯合卡**：直观展示今日剩余热量、蛋白质/碳水/脂肪三大营养素进度，以及 3D 玻璃水杯喝水进度。
- **30 天水杯式日期条**：顶部横向滑动快速回看任意一天，水位直观体现当天热量余量。
- **一体化折叠餐食与运动卡**：早 / 午 / 晚 / 加餐与运动卡片统一纯纵向展开动效，小条目支持 **左滑删除 / 右滑编辑**，长按与三点菜单全面现代化升级。
- **科学热量核算**：全链路采用适合亚洲人群的 **Mifflin-St Jeor × PAL** 模型与基础代谢安全底线，支持 **0%–100% 运动消耗补偿比例** 动态联动预算。

### 2. 极速多模态记餐
- **内置《中国食物成分表》+ 补给品库**：离线覆盖 1,676+ 常见中餐、水果与补剂，支持拍照识别营养成分表自动填表、条码扫描、组合食谱。
- **记住上次份量**：每种食物自动记住上次选用的数量与单位，下次打开默认预填。
- **先拍后记（稍后补记）**：设置中开启后首页右侧提供相机悬浮球，外出先拍照暂存，有空在首页待补记队列一键补录。
- **AI 识图 & 一句话记**：自带个人 API Key 即可体验拍照识餐、一句话批量记餐与每日饮食 AI 点评。

### 3. 运动与开源中文动作库
- **快捷运动记录**：慢跑/快走/骑行支持按公里与按分钟切换，结合个人体征自动测算热量。
- **1,324 个开源中文动作库**：按胸、背、腿、肩、手臂、核心、有氧等 10 大部位及肌群、器械离线检索，提供完整中文分步动作要领并一键记入今日运动。

### 4. 日用消耗品与喝水联动
- **库存与每日打卡**：管理蛋白粉、维 D3、钙片、苏打水等高频消耗品，支持多次打卡进度徽章（如 `今日 1/2次`）、用尽日期预测与待补货聚合提醒。
- **喝水自动扣减**：可为不同喝水档位（如 550ml）绑定对应饮品，记喝水时自动扣减库存并支持同步撤销。

### 5. 体重趋势 & WebDAV 结伴备份
- **体重管理**：支持 **公斤 / 斤 / 磅** 三种单位无缝切换，提供 30/60/180 天与全年趋势折线、目标差距与记录历史。
- **WebDAV 云备份与结伴**：支持坚果云 / 自建 NAS 按账户隔离备份恢复，并支持在每日分析中切换查看对象的今日饮食。

---

## 隐私说明

- **100% 本地优先**：无账号体系、无官方云端服务器、无广告与埋点，所有饮食、体重、日用数据默认仅存储在你的设备本地。
- **可选网络能力**：仅在你主动使用在线食物搜索、WebDAV 同步、自填 AI Key 或检查 GitHub Releases 更新时发起对应网络请求。

---

## 本地开发与构建

前置条件：Flutter `3.47+`、JDK `17+` / `21`、Android SDK（`compileSdk 36` / `minSdk 26`）。

```bash
# 1. 准备环境变量占位文件
cp .env.example .env

# 2. 拉取依赖并生成多语言与代码文件
flutter pub get
flutter gen-l10n
dart run build_runner build --delete-conflicting-outputs

# 3. 编译 arm64-v8a Release APK
flutter build apk --flavor develop --release --split-per-abi
```

产物位于 `build/app/outputs/flutter-apk/app-arm64-v8a-develop-release.apk`。

### 自动发版（GitHub Actions）

仓库已配置 [`.github/workflows/release.yml`](.github/workflows/release.yml)，推送 `v*` 标签即可自动在云端编译并发布 Release：

```bash
git tag v3.5.6
git push origin v3.5.6
```

---

## 致谢与协议

- 本项目基于开源项目 [OpenNutriTracker](https://github.com/simonoppowa/OpenNutriTracker) 二次开发与深度重构，遵循 **GPLv3** 协议开源。
- 内置中文动作库文字数据来自开源项目 [hasaneyldrm/exercises-dataset](https://github.com/hasaneyldrm/exercises-dataset) 与全中文汉化版 [marcomarcogd/exercises-dataset-zh-cn](https://github.com/marcomarcogd/exercises-dataset-zh-cn)（MIT 协议，仅收录纯中文名称与文字要领，不含第三方图片/动图）。
