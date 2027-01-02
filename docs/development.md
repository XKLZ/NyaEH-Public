# NyaEH 开发指南

[返回首页](../README.md) · [使用指南](user-guide.md)

## 开发者说明

NyaEH 的核心代码是 SwiftPM 包：包名是 `NyaEH`，主模块是 `NyaEHCore`。源码和 Xcode 打包外壳同在公开版仓库。

主要产品：

- `NyaEHCore`：library product，包含 UI、Stores、Services、Models、Database 和 Support。
- `NyaEHDevRunner`：SwiftPM 开发运行 executable。
- `NyaEHScene`：共享 SwiftUI `Scene` 入口。
- `Packaging/NyaEH`：Xcode macOS app shell，负责 app 名称、图标、Bundle ID、sandbox、签名、hardened runtime、Info.plist 和 distributable `.app` 构建。

日常开发只验证本次改动及其直接影响。例如检查编译可以用 `swift build`，检查搜索交互状态可以运行对应的测试。

```bash
swift build
swift test --filter SearchControlInteractionTests
```

Codex Run button 当前指向：

```bash
./script/build_and_run.sh
```

`./script/build_and_run.sh` 构建并打开持久的 **NyaEH 开发版**（`dist/NyaEHDev.app`），继续使用 `.nyaeh-dev`。日常启动、语言设置的“立即重启”、日志、调试、滚动性能模式和导入测试版都跳过历史 QA 清理。开发启动使用独立的锁，手动 QA 清理期间也可以构建开发版。

脚本先在临时目录构建完整的新包，成功后才按路径、Bundle ID 和启动时间停止已登记的旧实例并替换。构建失败不影响旧实例。缺少配套启动参数时直接双击开发包会显示启动错误，绝不回退到正式数据库或 Keychain。

### 漫画详情、阅读与返回

- 书籍路由标识当前版本，`BookDetailVisit` 标识这个窗口的一次详情访问。系列或版本切换只替换栈顶书籍。专题与管理页保留来源详情的访问状态，返回时恢复滚动位置。应用命令与异步结果都要核对当前版本和访问身份。
- Hero 的玻璃底板和封面动效随详情访问保留。标题和操作按当前书籍 ID 更新。展开高度沿用多版本基准，封面上下对称预留系列与版本入口。右侧按标准封面框排列，顶部信息与操作、两行书名、阅读按钮各自保留空间。正文占位和玻璃底板使用同一宽度计算高度，不从文字测量结果回写。标题悬停、阅读进度、入口显隐和目录行数均不参与高度计算。
- 书名的指针感应区域保持固定，主副标题按各自的溢出宽度横移。收藏按钮从书籍记录读取状态，只有本次操作成功才播放反馈。切书、收展和同组版本的缓存同步都不触发星芒。
- 系列目录在封面位置独立滚动，停稳时按整行对齐。`BookDetailVisit` 按系列 ID 和隐藏范围保存首个可见行，重开时优先让当前本完整可见。选书期间用实时位置计算封面起点，原书离屏时从对应边缘短距离抽回。每次打开只消费一次选择或取消，动画完成回调须核对身份。
- 版本悬停只改变封面叠放顺序，使用现有缩略图缓存和隐私规则。正式切换、阅读、对比和管理都沿用当前访问的成员校验。
- 选择系列成员时先限定 `isUserHidden` 范围，再按版本组折叠。当前版本、最近读到一半的版本、主版本、组内首个可见版本依次优先。保留数据库中的系列顺序，浏览不会改动主版本或分组。
- 主窗口持有阅读器，详情页只发出阅读请求。打开新会话成功时记录一次阅读。换书前提交旧会话的进度，保留现有文件占用和书签保护。页面预览、定位、重新激活同书窗口都不写阅读次数。
- `BookDetailArtworkSnapshot` 沿用专题的关系解析，只投影当前版本的标签。详情沿用漫画封面主题，每组使用一整张玻璃卡片。玻璃容器仅包住背景层，前景显示 Logo、立绘和文字。这里不请求作品背景图、局部取色或馆藏封面墙。
- `DetailArtworkLayout` 按整组可用立绘决定展示模式。有图时按原顺序保留每个角色的等宽栏位，缺图只空出图片区域。整组无图时使用换行姓名胶囊，无角色时常显作品资料。图片加载失败仅对该素材修订生效。
- `BookDetailVisit` 按当前版本保留作品选择、展开状态和每组首个可见角色的 ID，未归属角色独立记忆。重新挂载时先匹配 ID，找不到再就近定位。`DetailArtworkSpotlight` 在单张卡片内管理双向悬停，移动到其他对象、滚动或离开时取消等待。展示简介时保留横向列表并停用被遮挡的控件。作品和角色收藏沿用标签关注写入和修订通知，与漫画收藏独立。

### 取色实验室

在开发宿主的调试页打开「取色实验室」。可以从模拟样本开始，也可以拖入或选择本地图片。单张图片可切换封面、Logo、立绘或背景图的分析方式，多图按封面墙处理，最多取九张。左侧显示候选色、面积占比、评分和分析耗时。右侧切换首页、详情或专题，同时对照新旧算法在浅色和深色下的效果。缓存命中时显示原始计算耗时。

色彩权重影响候选色排名，彩度、明度和渐变强度只影响显示。「复制参数」仅复制设置值和色板，不含图片或路径。「恢复默认」回到鲜明风格和初始参数。关闭实验室会丢弃本次试验，不影响应用设置或书库。

### 智能导入验收

手动试自己的漫画时，运行 `./script/build_and_run.sh --import-test`。它通过 SwiftPM 启动独立的「NyaEH 导入测试版」。首次打开是空库，在「导入 → 选择书库」选择包含 ZIP/CBZ 的目录，点「扫描书库」开始。退出后用同一条命令启动，可以继续上次的核对。

测试版的数据在项目的 `.nyaeh-dev/import-test/`。数据库、封面、凭据和备份在 `Data/`，普通目录书签、代理和语言在 `Preferences.plist`，构建与启动日志在 `Logs/`。重启后直接使用原书签继续核对。如果提示目录无法访问，在导入页重新选择原书库即可继续当前批次。你可以把样书放进 `Comics/`，也可以选择其他原始漫画目录。测试版轮换或移除的内部备份保留在 `Data/RetiredBackups/`。

macOS 还会在自己的偏好目录自动记录这个窗口的位置和分栏尺寸。应用管理的书库和设置使用上面的项目内目录。

### 手动 QA 命令

下面的专项仅在用户点名时运行。已有检查或用户亲自确认的结果仍适用时，可以直接交付。修复单个交互时，若专项还会重演无关流程，直接检查改动的交互即可。例如修复置顶后的书卡点击，只需确认点开的是正确的书。语义系列推荐的独立检查入口是 `./script/semantic_series_verify.sh`。

运行 `./script/verify.sh import-review`，在隔离原生窗口扫描十个合成 ZIP/CBZ，检查流程节点旋转与减少动态效果、处理中定位、任务中心卡片与历史时间线的键盘切换、标题填充、剪贴板操作、候选本地分页与站点续页、页数阈值、行内改选和封面预览，重启后确认整批并检查历史。运行 `./script/verify.sh import-sandbox`，用 LaunchServices 把本会话的合成目录交给沙盒宿主，重启后验证书签读取、候选获取和提交前源文件检查。两个入口串行使用隔离 QA 会话，分别在 `.nyaeh-verification/reports/` 留下界面和沙盒证据。物理点击系统目录选择器需单独验证。

运行 `./script/verify.sh search-covers` 可在隔离搜索窗口检查原生标题提示、横向封面翻面、收藏、背面切换主版、系列成员弹窗，以及作品与角色详情的纯封面。该用例也覆盖四种搜索布局和保存的封面布局。

运行 `./script/verify.sh search-filters` 可在隔离窗口验证首页 1、6、7、8 本的布局、同日多批共用日期搜索、行内日期与单层类型菜单、输入法组字、封面结果切回文字搜索、工具栏模式，以及浅色和深色窄窗口下的范围图标。置顶回归用例在四种结果布局中各切换五轮，每次点击可见书目进入详情，再返回搜索页。未置顶时，窗口验收用彩色合成封面记录浅色和深色下的页首、半程和吸顶帧，验证玻璃面板收拢、书目延伸到工具栏后方、顶部编辑、输入法组字、候选键盘操作及详情返回。

运行 `./script/verify.sh category-toolbar` 可在隔离书库验证三个类别页的中央切换、排序、原生搜索组词时缩放、窄窗口溢出，以及专题进入书籍后的两级返回，并保存布局截图。

运行 `./script/verify.sh management-toolbar` 可验证系列、版本、收藏和书籍详情的顶栏分组、候选栏偏好及原生溢出菜单。报告中的 `favorites-book/` 录制收藏进入书籍详情并返回的过程。

运行 `./script/verify.sh root-transitions` 可在隔离窗口录制主页、搜索、类别、收藏、管理与导入之间的代表性切换。验收包含收藏两组浅色与深色基准、主页与搜索、搜索与类别、类别之间、系列与版本，以及管理与导入之间的往返。脚本逐一检查十个侧边栏目的地的全部 100 种有向组合（含重复选择），并检查静止时各组的原生玻璃、任务中心按钮的原生身份、玻璃伸缩、快速折返、减弱动态效果、输入焦点、从详情选择侧边栏和原生溢出菜单。GIF 和带时间戳的原始帧保存在 `.nyaeh-verification/reports/root-transitions-<会话 ID>/`。

运行 `./script/verify.sh toolbar-resize` 可在隔离窗口连续改变主页和搜索页的宽度，录下两页切换与缩放，检查紧凑布局、溢出菜单、切页中断、键盘操作和停靠输入。报告的 `feedback/` 目录保存同一比例的普通、悬停、按住和布局选中截图，`navigation/` 保留带时间戳的实窗帧。用 `--reference-products <路径>` 可按相同轨迹录制事先保留的 SwiftPM Debug 构建。

首轮元数据查询的可复现计时在 `swift test --filter firstRoundTiming`。同一组合成书分别按旧策略和现行策略执行，分别统计 HTTP 请求数、主动等待和模拟网络耗时。

### 角色 Hero 原生窗口验收

运行 `./script/verify.sh unified-topic light` 和 `./script/verify.sh unified-topic dark-reduced` 检查正式分类路由和调试入口。驱动在隔离书库内操作布局、分页、书籍返回、补标签和搜索，并在同一窗口采集头像列、页脚及点击回顶的过渡画面。结果存于 `.nyaeh-verification/reports/unified-topic-<会话 ID>/`。只检查角色专题可使用 `./script/verify.sh character-hero light` 或 `./script/verify.sh character-hero dark-reduced`。

验证独立作者与社团专题可运行 `./script/verify.sh creator-topics`。它使用合成馆藏检查作者和社团各自的首页、作品和角色子页，覆盖作品卡切换与展开、角色头像切换、单个与多个对应名称的跳转、只标社团的书目，以及从书籍和关联专题返回的状态。

只验证作品内的作者和社团子页可运行 `./script/verify.sh topic-creators`，深色外观使用 `./script/verify.sh topic-creators dark-reduced`。该场景从作品与角色入口检查分组切换、键盘导航和书籍返回，并检查名单在页头展开过程中的宽度、横向滚动、导航避让，以及右键标签搜索的全库结果。

只检查专题滚动时可运行 `./script/verify.sh topic-scroll light`。它在同一角色书架记录 Hero 两端的停靠位置，并在预热后采集五段纵向滚动的窗口更新帧间隔和主线程 CPU 时间。对照旧实现时可用 `--reference-products <旧版 SwiftPM Debug 产品目录>`。截图与数据保存在 `.nyaeh-verification/reports/topic-scroll-<会话 ID>/`。

驱动位于 `script/testing/character_hero/`。它通过当前窗口的 AppKit 对象操作控件，帧采集限定当前进程自己的窗口。普通与专题 QA 在启动前检查验收源码和宿主导入符号。鼠标跨应用移动、实体设备手势由人工验证。

### Swift 单测资源

直接运行 `swift test`、筛选用例和性能脚本都使用同一套资源管理，需要 PATH 中可用的 Python 3。首次清理偏好时使用 Xcode 工具链编译辅助程序，后续复用。测试代码通过 `TestRunResources.directory` 创建各自的样本目录，通过 `newDefaultsDomain()` 取得独立的真实偏好域。同一用例需要模拟重启时，把取得的域名传给多个实例。

每个使用这些资源的测试进程在 `.nyaeh-verification/unit-runs/` 下持有独立文件锁。普通通过和断言失败都会回收数据库、WAL/SHM、样本和已登记的偏好；使用真实偏好的轮次在清除后第 1、5、15 秒复查整批 plist，以捕获 macOS 延迟落盘。被强制终止的进程由后续单测或验证入口回收。只保留用于复查偏好回写的精简登记，最长 30 天。完整验收若在 Swift 单测阶段失败，错误输出和退出码可在对应会话的 `unit-tests.log` 和报告中查看。

### 一次性验收与清理

无参数调用 `./script/verify.sh` 只打印用法，退出码为 `2`。查看帮助可用 `--help`，退出码为 `0`。这两种调用都在创建会话和清理历史记录之前退出。完整验证需要显式指定 `run`。单独使用宿主选项时，只构建并启动所选宿主，跳过 Swift 和 Python 全量测试。

```bash
./script/verify.sh run                     # 用户要求完整验证时，执行构建、全量测试及隔离启动检查
./script/verify.sh --startup-only          # 仅检查启动并清理，等同于 ./script/build_and_run.sh --verify
./script/verify.sh --sandbox               # 仅检查沙盒宿主启动并清理
./script/verify.sh --ui                    # 合成图库人工验收，等待显式结束
./script/verify.sh --ui --sandbox          # 独立 Bundle ID 的 Xcode 沙盒宿主
./script/verify.sh status
./script/verify.sh restart <会话ID>         # 重启同一未清理会话，仍需人工验收
./script/verify.sh finish <会话ID> --passed # 确认人工验收通过，停止并清理
./script/verify.sh finish <会话ID> --failed # 停止，失败现场保留 7 天
./script/verify.sh cleanup --expired
./script/verify.sh cleanup <会话ID>        # 主动清理已登记会话
```

每轮会话使用独立 ID，应用显示“**NyaEH 验收版 · 短 ID**”；沙盒版另标“沙盒”。同一工作区只能运行一个验收实例，切换宿主前先结束上一轮。界面操作请使用命令输出的确切应用路径或 Bundle ID。验收图库仅包含脚本生成的漫画，不读取正式凭据；启动日志、就绪记录和资源清单位于 Git 忽略的 `.nyaeh-verification/`。

成功后清理本轮应用、数据库/WAL/SHM、缓存、备份、偏好和合成文件。失败、中断或待人工验收现场保留 7 天，下次执行手动 QA 命令时清理到期且已停止的会话。精简报告保留 30 天，无后台定时任务。持久开发图库、共享 `.build` 和 Xcode DerivedData 不自动清理。

废纸篓只清理本轮登记、且路径及文件身份仍匹配的合成文件，绝不清空整个废纸篓。清理失败会保留重试记录并在报告中标为未完成。锁屏或无法完成界面操作时维持 `pending-ui`，不能以构建成功代替界面通过。不要修改会话清单或手工移动会话目录。

验收启动必须收到会话 ID、PID、宿主及实际数据路径匹配的应用就绪记录；仅有同名进程不算通过。沙盒包通过 Xcode 命令行覆盖测试标识，并仅对测试产物使用本地 ad-hoc 签名，报告记录这一差异。

### 一次性专项验证

用 `./script/verify.sh scratch -- <命令> [参数…]` 执行临时探针或截图脚本。命令在新建的专项工作目录启动，继承终端输出，并将退出码返回给调用方。通过 `NYAEH_PROJECT_ROOT` 读取项目，生成的临时源码、样本和截图放在当前目录。需要交付的文件由命令显式复制到自己指定的外部路径。

```bash
./script/verify.sh scratch -- sh -c 'printf "fixture\n" > sample.txt && test -s sample.txt'
```

通过本轮 PATH 调用带 `-scheme` 的 `xcodebuild` 时会自动使用本轮的 DerivedData，嵌套脚本同样生效。若脚本通过 `xcrun` 或绝对路径绕过 PATH，请显式传入 `-derivedDataPath "$NYAEH_SCRATCH_DERIVED_DATA"`。临时 SwiftPM 工程在本轮目录内构建，命令也可使用 `NYAEH_SCRATCH_DIR` 指定专用输出。成功后工作目录立即回收；失败或中断现场保留 7 天，由后续验证入口清理。普通开发构建继续用现有缓存。刚退出的 QA 宿主会预留最多 15 秒让 AppKit 写回窗口状态，再清除偏好并复查。已结案 QA 的独立偏好域会在后续验证入口和记录过期前再次检查。

如果需要验证Xcode shell：

```bash
xcodebuild -project Packaging/NyaEH/NyaEH.xcodeproj -scheme NyaEH -configuration Debug build
```

Release 构建可使用Xcode shell；默认版本写在 Xcode project 中，也可以在命令行覆盖：

```bash
xcodebuild -project Packaging/NyaEH/NyaEH.xcodeproj -scheme NyaEH -configuration Release build MARKETING_VERSION=1.6.7 CURRENT_PROJECT_VERSION=167
```

## 本地发行候选

将独立公开更新签名密钥对应的公钥通过 `NYAEH_SPARKLE_PUBLIC_KEY` 提供给构建脚本。私钥留在 Keychain 中，不导出或提交。

```bash
./script/build_public_candidate.sh /private/tmp/NyaEH-Public-1.6.7-167.app.zip
```

脚本只在本机构建、裁剪、ad-hoc 签名、校验和打包，不负责上传或公证。打包前会检查 Xcode 已编译分层图标 `AppIcon.icon`，且包内图标字段和资源齐全。当前默认版本为 1.6.7（build 167）；修改发布版本时同步更新 Xcode 工程、脚本和更新日志。GitHub 普通 Release 不代表通过 Apple 公证；当前包仍为 ad-hoc 签名。系统要求和签名／公证状态集中保留在 README 的安装说明及打包文档中，不在每次更新说明中重复。Developer ID 签名和 Apple 公证另行完成。

### 更新说明规范

本规范仅用于 1.6.2 之后的新版本，不追溯重排 1.6.2 及更早的 `CHANGELOG.md` 条目、GitHub Release 或 Sparkle 清单。

在 `CHANGELOG.md` 中使用以下模板；没有内容的栏目直接删除，不凑条目：

```markdown
## X.Y.Z (build N) · YYYY-MM-DD

一句话概括本次更新。

### 新增
- **功能名称**：说明用户现在可以做什么。

### 改进
- **使用体验**：说明有哪些改善。

### 修复
- **问题名称**：说明修复了什么用户可见的问题。

### 升级提示
- 仅记录备份、兼容性或必要的手动操作。
```

- 文案以用户为中心，使用短句和加粗的功能名称，避免堆砌内部类型名、数据库表名或实现细节。不添加表格、装饰图片或空栏目。
- 不再逐版重复系统要求、ad-hoc 签名和未公证提示；这些事实仍须在 README 的安装说明及打包文档中准确保留。要求或签名状态变化时，在对应版本单独说明。
- 重要的数据迁移、升级前备份、兼容性及无法降级等提醒必须保留在「升级提示」，不能因精简而省略。
- 对应版本的 `CHANGELOG.md` 正文是唯一文案来源。GitHub Release 标题使用 `NyaEH X.Y.Z`，正文复用该版本标题下的 Markdown，不重复版本标题，也不混入下一版本或历史条目。
- Sparkle 内嵌相同内容的 HTML：分类用 `<h3>`，条目用 `<ul>`／`<li>`，重点用 `<strong>`；不要直接显示 Markdown 标记。通过 XML 序列化器将 HTML 作为 `<description>` 的文本内容转义写入，再按既有流程签名验签。不使用额外样式、脚本或外部资源。参见 [Sparkle 发布文档](https://sparkle-project.org/documentation/publishing/)。
- 排版和文案精简不改变清单中的最低系统版本、架构限制或签名安全设置。以后发布时，检查 GitHub 与 Sparkle 中的标题、列表、中文和升级提示，确认空栏目已删除；不能以 Markdown 源文件检查代替最终展示验收。

### 发布公开更新

仅发布新版本时，复用开发对话已有的验收结果，不重复运行单元、功能或界面测试，也不顺带维护旧探针；只有用户明确要求或发布工作修改了应用行为时，才补相应验证。发布阶段只检查提交范围、打包构建、版本与图标、签名权限、包体隐私、上传后下载一致性和更新源签名。已有失败或未验证项如实记录，不改写成通过。

应用端直接启动同一个 Sparkle controller 并读取已签名的 raw appcast，不先探测 GitHub Contents API。保留 SDK 的启动错误、检查进度及自动更新偏好同步；正式场景和普通开发／QA 场景的启用条件不变。

Sparkle 下载器沿用系统网络。设置页的更新源诊断复用 `UpdateManager.feedURL`，不覆盖系统代理，不发送认证或 Cookie；它只检查 HTTP 连通性，不替代清单验签。标签翻译下载测试保持原下载地址和 App 自定义代理。两种测试的 HTTP 结果不能互相替代，也不要为公开更新加入私有令牌或未签名回退。

1. 使用公开版独立密钥签署最终 ZIP，保存签名、长度、SHA-256、版本和构建号。签署后不要重打包。公开密钥与 App 内的 `SUPublicEDKey` 必须一致。
2. 先上传新 ZIP 到公开版仓库的对应 Release，验证下载字节与本地一致。再按发布版本生成更新记录，使用 Release 资产的公开下载 URL，不使用带令牌的 API 地址。
3. 先创建草稿 Release 并上传、下载验证 ZIP，再发布为普通 Release 并设为 Latest（不勾选预览版）。随后在 `updates/appcast.xml` 顶部加入新版本，保留历史条目，重新签署并验签后提交推送，避免更新源先指向不可下载的资产。tag 指向发布准备提交，更新源使用后续独立提交；不要修改已发布 ZIP、重用 tag 或覆盖旧资产。
4. 用不带 `Authorization` 的请求验证 GitHub Contents API、raw 更新清单和 Release ZIP。比较下载到的清单与签名版本，并核对 ZIP 的 SHA-256、大小和构建号。完整自动升级要用已安装的较低公开版本做隔离测试。

签署清单时使用公开版的 Keychain 账户：

```bash
.build/artifacts/sparkle/Sparkle/bin/sign_update --account com.gazelee.NyaEH.public updates/appcast.xml
.build/artifacts/sparkle/Sparkle/bin/sign_update --account com.gazelee.NyaEH.public --verify updates/appcast.xml
```

私有版不会自动切换到公开版。首次切换需要手动安装；不要复用私有 appcast、密钥或更新令牌。

## 维护脚本

`script/fill_unknown_language_japanese.py` 可把本地数据库中缺失语言、且没有现有 `language:*` tag 的书批量补为日语，并同步 `library_books.tags`、`library_books.language_code`、`tags` 和 `book_tags`。

脚本默认 dry-run，默认数据库为：

```text
~/Library/Application Support/NyaEH/NyaEH.sqlite
```

建议先退出 NyaEH 并预览：

```bash
script/fill_unknown_language_japanese.py
```

确认后再写入；写入前默认创建 `.bak-时间戳` 备份：

```bash
script/fill_unknown_language_japanese.py --apply
```

默认只处理已有 tag 或 gallery metadata 痕迹的 unknown 语言记录。若要处理所有 unknown 且没有 `language:*` tag 的书，可加：

```bash
script/fill_unknown_language_japanese.py --apply --include-unscanned
```

## 性能验证

开发者可运行独立的大书库性能验证（5 千、1 万、3 万条合成记录）：

```bash
./script/performance_verify.sh
```
