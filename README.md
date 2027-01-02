<p align="center">
  <img src="docs/images/app-icon.png" width="112" height="112" alt="NyaEH 应用图标">
</p>

<h1 align="center">NyaEH</h1>

<p align="center">NyaEH 是一款 macOS 本地漫画书库管理器。选一个文件夹，就能搜索、整理和阅读你的漫画。扫描和阅读保留原文件位置。</p>

<p align="center">
  <strong><a href="https://github.com/XKLZ/NyaEH-Public/releases/latest">下载最新版本</a></strong> ·
  <a href="docs/user-guide.md">使用指南</a> ·
  <a href="CHANGELOG.md">更新日志</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26%2B-4D315B?style=flat-square&amp;logo=apple" alt="macOS 26 或更新版本">
  <img src="https://img.shields.io/badge/%E6%9E%B6%E6%9E%84-Apple%20%E8%8A%AF%E7%89%87-4D315B?style=flat-square" alt="Apple 芯片">
  <a href="https://github.com/XKLZ/NyaEH-Public/releases/latest"><img src="https://img.shields.io/github/v/release/XKLZ/NyaEH-Public?style=flat-square&amp;label=release&amp;color=4D315B" alt="GitHub 最新版本"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-4D315B?style=flat-square" alt="MIT 许可证"></a>
</p>

## 主要功能

- **导入本地书库**：扫描 `.zip` 和 `.cbz` 漫画并生成封面。在导入页比较画廊候选、整批确认元数据，之后可回看每本书的匹配和审核记录。
- **快速找书**：可按标题、标签搜索，叠加画廊上传日期或导入日期，也可用封面找书。
- **随便看看**　点首页的骰子，从书库里随机挑一本漫画。可以直接阅读，也可以按空格再抽一本。
- **浏览作者与社团专题**：作者首页展示署名书目，社团首页展示全部带该社团标签的书。两个专题都能按作品或角色找书。点介绍卡里的对应名称可打开对方专题。有多个对应对象时，名称会排在首页介绍卡下方。
- **浏览作品专题**：在同一作品内按角色、作者或社团找书。作者和社团按名称排列，缺少对应标签的书籍可在「未标注」中查看。
- 在「设置 → 通用」切换[自动取色风格](docs/user-guide.md#自动取色)，可选自然、鲜明和沉浸。首页、漫画详情和专题统一应用。作品依次尝试背景图、Logo 和馆藏封面，角色优先使用立绘。
- 在「管理 → 资源」中**整理专题资源**，按缺少的素材筛选作品和角色，补充 Logo、背景图、立绘和介绍。调整构图时可以对照专题与分类卡，保存后继续下一项。
- 在「管理 → 关系」中**核对作者与社团、作品与角色**。从任一方查看关联依据，批量确认或排除，也可以只为某个漫画版本指定角色归属。关系编辑不改动漫画标签和原文件。
- **整理系列和版本**　批量调整阅读顺序，并排对比各版本的封面、语言、页数与标签，先预览再确认推荐。
- **库** 浏览磁盘目录、在 Finder 定位，直接新建文件夹、复制、移动或改名。批量移动、跨目录移动文件夹与移到废纸篓需确认。移动和改名支持在本次运行中撤销。目录按需读取，Finder 中的改动按 ⌘R 更新。重新接入原设备后可核对中断的操作。
- **浏览漫画详情**　点封面上方的系列名展开目录，按阅读顺序选书。点封面下方的版本选择器，悬停预览封面，点按切换或对比版本。读完后可直接接续下一本。
- **查看作品与角色**　合志可逐部切换或全部展开。每张玻璃卡片左侧展示作品，右侧展示角色。悬停一侧可在另一侧查看简介，移开即恢复。点击进入专题，点爱心收藏作品或角色。
- **接着上次读**　每个版本单独保存进度。浏览其他详情时，阅读窗口会保留当前漫画。

## 开始使用

1. 从 [最新版本页](https://github.com/XKLZ/NyaEH-Public/releases/latest) 下载 `.app.zip`，解压后将 `NyaEH.app` 拖到「应用程序」。
2. 按 `⌘,` 打开「设置 → 位置与扫描」，选择存放漫画的文件夹，再点击「扫描书库」。
3. 在「搜索」里找一本书，打开详情后开始阅读。

只浏览和阅读本地漫画，不需要注册账号。需要时，可另外配置 E-Hentai / ExHentai 获取标题和标签。

> 当前安装包未经过 Apple 公证。首次打开时，macOS 可能阻止运行。从旧私有版切换到公开版，第一次需要手动安装。

## 更多信息

- [使用指南](docs/user-guide.md)：搜索语法、快捷键、数据与隐私、旧版升级。
- [开发指南](docs/development.md)：从源码构建、测试和发行打包。
- [反馈问题](https://github.com/XKLZ/NyaEH-Public/issues) · [更新日志](CHANGELOG.md)

[MIT 许可证](LICENSE) · [第三方声明](Licenses/README.md)
