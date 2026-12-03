# Coursive 架构治理账本

## 范围与基线

本账本记录可复现的问题、负责修复的模块和验收证据。模块的完整职责见[架构图](architecture.md)。本地提交 `8d56872` 保存了本轮开始时的源码。桌面交互以安装构建 `2026120209` 为准。安装包附带的构建记录仍为 `2026120202`，只能分别验证交互和源码，不能据此认定二者逐字一致。

## 依赖与状态所有权

```mermaid
flowchart LR
  Flutter[Flutter 界面] --> API[Go HTTP 接口]
  Node[Node 助手与技能] --> API
  API --> Library[画布领域与真实文件]
  Library --> Index[可重建 SQLite 索引]
  Library --> Files[画布、课次、素材和侧车]
  Flutter --> View[当前页面、手写预览与手势]
```

| 状态 | 写入方与入口 | 本轮要验证的边界 |
|---|---|---|
| 画布与笔迹 | [Go 领域读写](../daemon/internal/library/study_canvas.go) | 统一和旧接口共享修订号、基础哈希和坐标语义。 |
| 笔记本与课次定位 | [画布适配层](../daemon/internal/library/canvas_unified.go) | 列表、读取和保存对无主文件笔记本认定一致。 |
| 卡片来源、记忆和搜索文本 | [上下文](../daemon/internal/library/study_context.go)、[索引](../daemon/internal/library/canvas_index.go) | 可编辑外链文档正文的读取、证据和索引归属一致。 |
| 未落盘编辑、退出和冲突 | [画布状态](../app/lib/features/study_canvas/study_canvas.dart)、[笔记本页面](../app/lib/features/library/notebooks.dart)、[课次页面](../app/lib/features/study_canvas/canvas_page.dart) | 进入、重试、放弃更改和退出都经拥有页面的生命周期。 |
| 助手身份、会话与提案 | [会话控制器](../app/lib/features/assistant/assistant_controller.dart)、[助手宿主](../agent/src/host.mjs)、[草稿](../daemon/internal/library/study_drafts.go) | 身份共享、短期上下文隔离，定时技能仅提交待审草稿。 |
| 路由、事件与序列化 | [Go 路由](../daemon/internal/server/server.go)、[Flutter 客户端](../app/lib/core/api.dart)、[Node 客户端](../agent/src/daemon.mjs) | 追踪客户端实际引用的请求、响应和事件分支。 |
| 门禁 | [共享入口](../scripts/run-gates.mjs)和三端标准测试入口 | 仓库治理文件由 repo-seed 管理，产品契约回归须通过常规测试入口运行。 |

从 `app/` 执行 `dart run tool/canvas_state_inventory.dart` 可列出 `StudyCanvasState` 每个显式字段的声明位置，以及本 Dart 库内引用它的文件。清单按分析器解析到的字段身份统计，包含赋值与自增。通过字段修改集合或控制器内容也算一次字段引用。[清单工具](../app/tool/canvas_state_inventory.dart)

本轮梳理时，199 个字段中有 163 个被其他 part 引用。三个 Markdown 段落批注缓存字段只由阅读器使用，现由每个画布各自持有一个阅读器缓存对象，按文档身份与本地编辑次数刷新。迁出后共有 197 个字段，161 个被 23 个 part 引用。正文 `document`、视口尺寸 `_viewport`、工具选择 `_tool` 的引用分别分布在 22、14、13 个库内文件。[批注读取](../app/lib/features/study_canvas/study_markdown_reader.dart)

## 缺陷与批次

| 项目 | 已观察的行为与偏差 | 验收证据 |
|---|---|---|
| P0-1、P0-3 分片与历史数据 | 列表可返回只有笔记本元数据的摘要。打开时另行检查主文件，直接返回文件不存在。画布加载和错误分支缺返回按钮。真实分片存在单父、双父历史，以及两种顺序和笔迹包装。 | 用合成临时库验证读取、顺序、坐标、压力、冲突、旧接口和再次保存。验证损坏条目的错误隔离及页面退出。 |
| P0-2 外链笔记 | Flutter 分别判定两种生成标记，Go 索引从卡片自身的文本与区块取正文。 | 修改外链正文后，渲染、索引、记忆引用和 Agent 上下文应一致。 |
| P0-4 视频 | 流接口按画布及对象定位；已有独立的封面和媒体渲染路径。 | 对同一匿名视频卡验证静态封面、播放请求、HTTP Range 内容和未授权响应。 |
| P0-5 匿名资料库 | 全流程涉及元数据、主文档、草稿、媒体、索引和删除。 | 经公开 API 在临时目录执行从列出到删除的完整流程，校验各中间状态。 |
| A、B 画布领域与 Flutter 状态 | Go 的摘要、打开和索引存在不同缺省读取逻辑，Flutter 成功状态的工具栏独占返回入口。 | 按读写和生命周期的所有权归并，覆盖原有调用方、手写回归和设备性能证据的适用范围。 |
| C 会话 | 界面统一为小 C，控制器仍依赖 `view == 'bot'`，并保留旧切换组件。 | 四种作用域分别验证记忆权限、会话切换、定时触发与草稿审批。 |
| D、F 契约与门禁 | 三端各自描述接口；治理门禁覆盖文档、清单和记录，尚需验证产品接口与依赖约束。 | 有意改变关键字段、事件或依赖方向应触发对应测试，修复后恢复通过。 |
| E 界面与遗留代码 | 画布加载错误使用内联中文。删除旧文案和组件需要核对运行时引用。 | 用正常页面入口验证返回、重试和本地化文案，清理经验证无调用方的实现。 |

## 批次记录

| 批次 | 决定及结果 |
|---|---|
| 基线 | 保存当前工作树。Go 格式、vet、race 通过。Poppler 首次超时，为测试设置独立字体配置后全量重跑通过。Node 166 项、Flutter 439 项和六项治理门禁通过。 |
| 首轮测绘 | 先处理无出口的画布状态和分片数据读取。匿名夹具由格式生成；从真实库仅核对目录、键、类型、哈希及父子关系。 |
| P0-1 页面出口 | 在 [Flutter 组件测试](../app/test/study_canvas_ui_test.dart) 中挂起文档读取，再让它失败。修复前找不到返回键；修复后加载和错误状态均可触发页面原有的退出处理，重试后恢复画布。Flutter 分析和画布界面测试 26 项通过。 |
| P0-1 分片文档 | [读取策略](decisions/0044-split-notebook-read-compatibility.md)以现有文档优先。匿名分片夹具在修复前列出 0 张卡；修复后旧接口与统一接口可读取分片正文与附着笔迹。显式保存后重开，坐标、压力与历史决定保真。损坏块、陈旧保存和未解决的分支冲突均有回归用例。 |
| P0-2 外链笔记 | 两种笔记卡共用[外链笔记接口](study-canvas.md)。[库回归](../daemon/internal/library/canvas_note_test.go)覆盖正文变更、索引、证据指纹、记忆摘录、独立 Fork、越权引用和并发编辑。[界面回归](../app/test/study_markdown_reading_test.dart)从卡片菜单编辑 Markdown，核对正文写入、空正文同步和迟到的旧响应。Go 格式、vet 和 race 通过（22 个有测试的包），Node 167 项通过，Flutter 分析通过（393 项 info）、测试 440 项通过、1 项跳过，6 项仓库门禁通过。 |
| P0-3 侧车兼容 | 基线 `5605914` 的 `study_legacy_draft_test.go`在修复前分别复现超大草稿导致列表失败、旧草稿离线导入失败和损坏元数据阻断目录。修复后同一组用例验证读取不改写旧稿、接受与拒绝分别持久化、重复接受、撤回、冲突时整批保留，以及离线导入后仍可审查。Go 格式、vet 和 race 通过（22 个有测试的包），Node 167 项、Flutter 441 项以及仓库 6 项门禁通过，Flutter 分析仅有 info。 |
| 同步与笔记的锁顺序 | 同步在等待镜像写入完成时会占用画布锁，而笔记保存和重建索引需要按相反顺序取得这两把锁。[并发回归](../daemon/internal/library/mirror_test.go)在修改前两秒超时，改为先取得镜像锁后三次 race 回归均通过，Go 全量格式、vet、race 及仓库门禁通过。 |
| P0-4 视频 | [视频组件测试](../app/test/study_video_hold_test.dart)复现首屏自动初始化播放器覆盖封面、导入视频绕过卡片路由。独立视频组件在打开时由画布刷新已保存引用。课次卡保存和播放跨包视频使用相同归属校验，解除挂载后流接口返回 404。 |
| P0-5 匿名资料库 | [公开接口回归](../daemon/internal/server/canvas_library_fixture_test.go)使用[合成资料](../daemon/internal/server/testdata/canvas-library/library.json)覆盖分片笔记本列出、打开、保存、旧路由重开、草稿、记忆、合并检索、封面、视频 Range、改名置顶和删除。校验删除后保留源笔记与视频；通过带认证的本地 HTTP 服务实际解码 5 帧 H.264。Go 格式、vet 和 race 通过（22 个有测试的包），Node 167 项、Flutter 443 项和 6 项仓库门禁通过，Flutter 分析仅有 info。 |
| P0-1 页面级退出 | [导航回归](../app/test/canvas_start_test.dart)经首页新建入口复现 4 个失败用例。加载中和读取失败均可直接返回；网络挂起时页面先退出，清理失败在列表提示；冲突时可继续编辑或明确放弃，笔记本和本机恢复草稿都保留。两种画布宿主共用保存失败确认。Go 格式、vet 和 race 通过，Node 167 项、Flutter 447 项通过，Flutter 分析仅有 393 项 info。 |
| A 中断事务恢复 | [中断夹具](../daemon/internal/library/study_drafts_test.go)模拟文档已换新、侧车尚未更新。修复前首页列表与置顶响应都把已接受草稿计为待审。六种首次访问入口独立恢复同一状态；历史中只留下一个提交，随后撤回仍保留人类笔迹。复用调用方已持有的画布锁；慢速素材准备完成后在发布前复核。Go 格式、vet、全量 race 通过，六入口定向 race 连跑三次通过。 |
| A 旧 HTTP 契约 | 先用[接口用例](../daemon/internal/server/study_sources_test.go)锁定附件、检索、取文、证据解析、失效指纹和资料导入，再合并路由分派并移除 10 个内部转发方法。[画布回归](../daemon/internal/server/study_canvas_test.go)核对旧课次与统一接口的会话及引文、笔记本 PDF 页结果。旧课次仍用裸 ID 签发选区，统一上传会拒绝该拼写；两条路由可读取同一已归档的截图。Go 格式、vet、全量 race，Node 167 项、Flutter 447 项和 6 项仓库门禁通过；Flutter 分析仅有 info。 |
| A 目录与记忆索引 | 列表和索引共用一次锁内遍历，重建索引时每份文档解析一次。画布句柄持有统一的分片读取入口和唯一的挂载资料包清单。[记忆回归](../daemon/internal/library/study_memory_test.go)复现记忆 JSON 类型错误导致整库搜索失败，验证局部损坏时仍可检索正文、保存编辑、恢复原记忆；坏文件字节保留。[挂载回归](../daemon/internal/library/canvas_note_test.go)复现解除挂载后卡片仍命中原笔记，验证移除及重新挂载后立即更新。Go 格式、vet、全量 race、Node 167 项、Flutter 447 项和 6 项仓库门禁通过，Flutter 分析仅有 info。 |
| B 画布保存与冲突恢复 | 两种画布入口共用宿主适配器和[持久化控制器](../app/lib/features/study_canvas/study_canvas_persistence.dart)。[笔记本回归](../app/test/canvas_start_test.dart)在修复前复现两种失败。保留本机编辑后重新读取已保存正文、共享视口和折叠尺寸，并核对本机视口。采用远端时模拟断网，验证恢复文件字节保留、可继续选择或返回；重试成功后才清理草稿。Go 格式、vet 和全量 race 通过，Node 167 项、Flutter 449 项通过，Flutter 分析仅有 392 项 info。 |
| B 草稿审查与撤回 | [审查控制器](../app/lib/features/study_canvas/study_draft_controller.dart)统一读取、单项接受、拒绝和按提交撤回。守住写操作互斥，退出后丢弃迟到响应。[回归用例](../app/test/study_ghost_overlay_test.dart)复现服务端已接受、画布读取失败时仍显示「接受此项」。修复后可看到提交历史，同步恢复后展示正式卡片。另覆盖写前退出、并发审查、迟到读、手写落笔至撤回的坐标及压力。Flutter 分析仅有 info，草稿、手写、画布交互共 21 项定向测试通过。 |
| B 外链笔记编辑 | [笔记读取与保存](../app/lib/features/study_canvas/study_card_notes.dart)统一课次笔记与已链接笔记的编辑读取、同步刷新、来源检查和有基线的保存。[编辑器回归](../app/test/study_markdown_reading_test.dart)先复现旧编辑读取覆盖另一端刚更新的正文。修复后迟到结果无法替换新正文；404 仅在后台刷新且卡片仍引用同一文档时清空缓存，主动编辑时提示读取失败。Flutter 分析仅有 info，Markdown 与课程笔记 17 项定向测试通过。 |
| B 加载出口与顶栏 | [加载状态与顶栏](../app/lib/features/study_canvas/study_canvas_top_bar.dart)统一展示错误、重试与返回，持有宽窄屏布局及几何尺寸。画布只传入操作和当前宽度。顶栏、纸张设置和菜单使用本地化文案。Go 格式、vet、全量 race 通过，Node 167 项、Flutter 454 项通过，Flutter 分析仅有 info。[密集画布基准](../app/benchmark/dense_canvas_test.dart)通过，组件驱动的写入、平移、缩放 p95 分别为 10.35、15.77、7.48 毫秒；设备实测帧率留待交付验收。 |
| B PDF 素材与批注 | [PDF 素材模块](../app/lib/features/study_canvas/study_canvas_papers.dart)管理读页、画布内共享的原生工作副本及退出清理。[笔记本回归](../app/test/notebook_canvas_test.dart)在临时库阻塞首次创建批注目录，修复前点击重试触发 Flutter 断言，且失败被永久缓存。移除阻塞文件后同一个卡片可重试、翻页并保存笔迹。服务端明确拒绝的页请求随即结束；原生降级生成的相对路径在各平台统一使用斜杠。Flutter 分析仅有 info，PDF 和笔记本 16 项定向测试通过。 |
| C 单小 C 会话切换 | [会话回归](../app/test/assistant_sessions_test.dart)复现并修复迟到的旧会话响应覆盖新消息、停止上一轮时取消下一轮回复。移除双视图切换，历史、新对话和资料包共用一次选择；同一资料包仅在首轮传入绑定。侧栏收起和展开保留当前会话。Go 格式、vet、全量 race 通过，Node 167 项、Flutter 459 项通过，Flutter 分析仅有 397 项 info。 |
| C 会话身份及权限 | [普通会话测试](../agent/src/bot.test.mjs)复现重启指针缺失，验证两次并发建聊各自保留历史且只有首个成为启动目标。[画布协议测试](../agent/src/canvas-agent.test.mjs)验证请求使用小 C 的名称、人设；笔记本不会读取全局记忆或传入身份中的其他字段。[定时工具回归](../agent/src/tasks.test.mjs)验证重新打开历史只读，运行时的授权随本次任务结束。Node 检查和 170 项测试通过。 |
| B 恢复草稿的本机视口 | [页面回归](../app/test/canvas_start_test.dart)复现重开草稿时侧车摄像机 (25, 72) 被文档摄像机 (40, 70) 覆盖。加载时先确定展示哪份文档，再对它应用本机位置、缩放和折叠。选择远端后保留屏幕当前视口；失败后恢复草稿和重试出口仍可用。39 项画布和导航定向测试通过。 |
| E 导航回执与个人资料 | [操作回执测试](../app/test/bot_test.dart)复现进入画布页却提示「已打开 首页」。兼容旧目标 home、courses、library，回执显示实际页签；个人资料与转写提示更新，移除 7 个已无调用的旧入口词条，重新生成本地化。Go 格式、vet、全量 race，Node 170 项、Flutter 460 项及 6 项仓库门禁通过。Flutter 分析仅有 397 项 info。 |
| D 画布 HTTP 契约 | [共享请求与响应](../daemon/internal/server/testdata/canvas-library/http.json)由 [Go 临时库](../daemon/internal/server/canvas_library_fixture_test.go)、[Flutter](../app/test/canvas_http_test.dart) 和 [Node](../agent/src/canvas-http.test.mjs) 分别验证。7 次顺序请求覆盖清空笔记、旧基线返回 409、重读空正文、恢复正文、带小数与折叠状态的视口读写。客户端核对认证头、方法、路径、请求体、解码后的响应与错误状态，Go 在分片笔记本上重放。同批三端定向测试与仓库 6 项门禁通过。 |
| D SSE 帧边界 | [网络回归](../app/test/api_events_test.dart)经临时 HTTP 服务逐字节发送含中文的 SSE。修复前代理使用 CRLF 时丢失文本、只收到结束帧。Flutter 现在按行拼合 data 字段，接受 LF、CRLF 与无空格字段，跳过心跳、坏帧和未结束帧。画布 HTTP、会话及 SSE 共 8 项定向测试通过。 |
| F Agent 依赖边界 | [模块门禁](../scripts/check-agent-imports.mjs)由 Node 自身解析静态 import 与 re-export。首次运行报告画布编排与资料包读取双向依赖。两边改用[来源文本处理](../agent/src/canvas-source-text.mjs)后，33 个运行时模块通过检查，Node 171 项测试通过。CI 对每次变更运行此检查；实验性 VM 模块仅用于静态解析。 |
| F Flutter 核心依赖 | [AST 门禁](../app/test/core_dependencies_test.dart)在修改前指出两条核心层到功能页的依赖。由应用外壳注册课次导航，插件界面负责执行启动项，核心层只接收链接、提供注册表与通用宿主。[链接回归](../app/test/lecture_links_test.dart)验证带时间戳及无时间戳的启动链接按顺序各交付一次。Go 格式、vet、全量 race（22 个包），Node 171 项，Flutter 464 项通过；Flutter 分析仅有 398 项 info。一次并行测试中 Flutter 报缺少内置 shader，独立重跑相关 14 项和全套均通过。 |
| F 中文界面文案 | [差异检查](../app/tool/check_ui_strings.dart)用 Dart AST 对照基线统计直接展示的字符串，覆盖 Text、SelectableText、提示、标签和无障碍文案。CI 对照 PR 基线；本地可在 app 目录运行 `dart tool/check_ui_strings.dart HEAD`。[回归](../app/test/ui_strings_gate_test.dart)验证新增标签、插值和条件表达式会报出文件与行号，注释和数据键不计入。已用本地开发分支公共祖先核对 89 个修改过的 Dart 文件。间接通过变量传递的文字仍需代码复审。 |
| D/F 路由与事件清单 | [契约检查](../scripts/check-api-contracts.mjs)从注册与调用代码读取 198 个 Go HTTP 方法及路径和 67 个 Agent 路由，核对两个客户端合计 79 种直接字面量请求、小 C 发出的 11 种聊天事件及 Flutter 对应处理。运行时加 `--inventory` 可输出完整清单。临时负例分别更改 HTTP 方法和事件名，检查均失败。CI 对任一端的改动执行静态检查，公共画布夹具改动触发全部三端测试；Go 测试任务确保 ffprobe 可用。动态构造的请求另由 HTTP 夹具验证。 |
| C 定时任务授权 | [调度器测试](../agent/src/tasks.test.mjs)与[模板测试](../app/test/tasks_test.dart)先复现新任务取得直接写权限，再验证小 C、复习模板和手工创建均只读，重启后既有授权只能缩减。匿名插件端到端验证定时技能能提交独立草稿，由用户接受。Go 格式、vet、race（22 个包）、Node 检查及 172 项测试、Flutter 分析（398 项 info）及 465 项测试、6 项仓库门禁全部通过。 |
| F 本地与 CI 门禁 | [项目门禁](../scripts/verify-product-contracts.mjs)已登记到仓库门禁清单。一次执行可核对 265 个路由、79 种直接请求、11 种聊天事件和 33 个 Agent 模块。隔离夹具分别让两项检查之一失败，两次都执行了另一项并使总门禁返回 1，两项成功时返回 0。仓库的 7 项门禁通过。 |
| P0 本机视口损坏 | [临时笔记本回归](../daemon/internal/library/canvas_unified_test.go)先复现 7 种偏好内容导致错误或无效缩放，再逐项验证读取时采用文档视图，损坏文件与共享文档逐字节保留。超限和符号链接仍报错。Go 格式、vet、全量 race（22 个包）、Node 检查和 172 项测试、Flutter 分析（398 项 info）和 465 项测试、7 项仓库门禁通过。 |
| D 二进制传输错误 | [Node 本机 HTTP 回归](../agent/src/daemon.test.mjs)验证 7 个客户端入口，包括普通请求、图像、附件与素材上传、视频及画布包导入。守住服务端 JSON 错误和状态；HTML、空值、错误字段类型异常与超长响应体可回退到 HTTP 状态摘要。错误体最多保留 64 KiB。Node 检查和 173 项测试通过，仓库 7 项门禁通过。 |
| B 设备视口与退出 | [组件回归](../app/test/study_viewport_save_test.dart)覆盖视口保存失败后继续编辑和退出、退出期间新增手写、串行保存较新视图时清除旧错误。退出时可分别识别视口与内容失败。首轮全套发现恢复图片选区重试超时，干净视口跳过异步等待后，选区和视口 15 项、安装 Poppler 的全套 468 项通过。分析返回 0，400 项 info（2 项来自按现有测试夹具 URI 导入相同模型）。Go 格式、vet、race 22 个包、Node 173 项、仓库 7 项通过。[密集画布基准](../app/benchmark/dense_canvas_test.dart)写入、平移、缩放 p95 分别为 7.97、9.53、4.82 毫秒，测量范围是组件驱动。 |
| D 三端事件中继 | [服务端测试](../daemon/internal/server/agent_event_test.go)复现空值被广播及嵌套整数 9007199254740993 被舍入。现在只转发通过验证的原始 JSON 对象，对无效载荷返回 HTTP 400。[门禁](../scripts/check-api-contracts.mjs)比对 Node 发布、Go 准入和 Flutter 订阅的 3 种中继事件；分别修改每端词条的临时负例均失败。Go 格式、vet、全量 race（22 个包），Node 检查及 173 项、Flutter 分析及 468 项、7 项门禁通过。 |
| E 旧界面词条与笔刷名称 | 核对仓库内源文件、测试、文档与配置后，删除 73 个无调用词条和 7 个占位符元数据项。比对解析后的 ARB，所有沿用的键和值一致。“荧光笔”仍在使用；5 种笔刷的初始名称和选择器共用本地化文案，旧预设照常解析。[笔刷选择测试](../app/test/study_canvas_ui_test.dart)、新增中文文案检查、Go 格式及 vet 和 race（22 个包）、Node 173 项、Flutter 分析（400 项 info）及 468 项、7 项仓库门禁通过。 |
| C 全局记忆整理 | [临时会话回归](../agent/src/bot.test.mjs)先复现 3 轮中只送入部分文本却把 3 轮全部标记的错误。分批文本、最早证据时间、运行计数及进度由同一次选择产生。重启后从首条未提交轮次恢复；单轮超过 24,000 字符时沿用显式截断。全局整理排除资料包、定时任务和忙碌分支，迟到的运行保留同步来的较新进度。Go 格式、vet、race（22 个包）、Node 检查及 176 项测试、Flutter 分析（400 项 info）及 468 项、7 项仓库门禁通过。 |
| D 字段、状态与三端往返 | [Go 源码清单](../daemon/cmd/coursive-contracts/main.go)按文件、行号和所属符号输出 2,098 个结构字段声明、675 个 map 键、121 个 HTTP 状态使用点、79 个事件发布位置、1 个反向代理和 2 个自定义 JSON 方法。包含内部类型及动态表达式。CI 核对 Flutter 核心分发的 8 种事件；分别改错发布端和订阅端，两次均报错。[共用 HTTP 夹具](../daemon/internal/server/testdata/canvas-library/http.json)扩为 12 次请求。运行真实 Go 处理器并用两个客户端重放；Dart 模型再次序列化后核对所有夹具卡片和手写字段，包括旋转、锚点、逐点压力与外链。Go 格式、vet、race（23 个包）、Node 检查及 176 项、Flutter 分析（400 项 info）及 468 项、7 项仓库门禁全部通过。 |
| B 跨端草稿 | [两端 WebDAV 回归](../daemon/internal/datasync/datasync_test.go)仅传入或删除笔记本草稿，验证接收端资料变更通知与正文保真；删除轮次的下载数为零。[画布组件回归](../app/test/study_ghost_overlay_test.dart)修复前找不到待审项。现在打开的画布收到资料变更通知后重读提案和提交历史，纯上传仍保持原状。草稿到达和移除时，文档实例与序列化内容均保留，接受操作仍由用户触发。Go 格式、vet、全量 race（23 个包）、Node 检查及 176 项测试、Flutter 分析（400 项 info）及 469 项测试、7 项仓库门禁通过。 |
| E 课次加载、错误与退出 | [课次路由回归](../app/test/canvas_start_test.dart)先复现请求挂起时缺返回键，以及退出时通知播放器监听者引发的界面异常。现在加载、失败和重试共用返回入口，迟到结果不会恢复已关闭页面。600×280 窗口中，长错误详情曾溢出 420 像素。共用空态与错误态现在支持滚动；[滚动列表回归](../app/test/states_test.dart)实际点击长列表底部的重试。Go 格式、vet、全量 race（23 个包）、Node 检查及 176 项、Flutter 测试 471 项、7 项仓库门禁通过。最终 Flutter 分析返回 0，399 项 info。 |
| B 段落批注与状态测绘 | [阅读器回归](../app/test/study_markdown_reading_test.dart)的 16 项基线通过；缓存归入阅读器后，全量 Flutter 471 项通过。静态清单的最小库含同名遮蔽、普通读取、纯写、复合赋值、自增和集合引用，4 个字段的声明位置与引用文件均与预期一致。含未解析引用的负例返回失败。Go 格式、vet、全量 race（23 个包）、Node 检查及 176 项、Flutter 分析（399 项 info）、7 项仓库门禁通过。 |
| 本地发布构建验证 | 源码 `035c648` 在临时目录完成 macOS Release 资源构建。用 `lipo` 核对 `App.framework` 与 `FlutterMacOS.framework` 均有 x86_64 和 arm64，Flutter 资源清单 5,304 字节。本次 App 二进制 SHA-256 为 `71ff35464f94183557ce8b41d9a8d97b5bf8723780b62f1102bd80bb1a0f87b1`。[插件端到端用例](../agent/scripts/review-lab-e2e.mjs)连接由该源码构建的临时 daemon，29 项断言通过，进程退出码 0。设备安装及实际手写帧率留待三端交付核验。 |
| D 画布路由 | [共享路由清单](../daemon/internal/server/testdata/canvas-library/routes.json)与 Go 注册项双向核对。Flutter 和 Node 各自经本机 HTTP 实跑 42 个客户端操作，覆盖 41 个方法与路径组合；同时核对特殊字符、认证、查询参数及关键请求体。临时改错 Go 的 Fork 路径或任一客户端的接受草稿路径，三次负例均被检出。12 次真实 Go 处理器往返另行保留。Go 格式、vet、race（23 个包）、Node 检查与 177 项测试、Flutter 分析（399 项 info）与 472 项测试、7 项仓库门禁通过。 |
| 同步与恢复副本 | [临时库测试](../daemon/internal/datasync/recovery_test.go)用固定时钟复现连续恢复后第一份本地修改被覆盖，并复现源文件消失仍返回复制成功。同步、回收与覆盖恢复现在按轮次区分副本，读取备份源失败会返回原始错误。三个临时客户端通过本机 WebDAV 交换同名画布和三份独有笔记，逐字节核对共享正文、两份冲突稿和各自视口，随后各端空闲同步的传输和冲突均为零。专项 race 连跑三次通过。Go 格式、vet、race（23 个包）、Node 检查及 177 项、Flutter 分析（399 项 info）及 472 项、7 项门禁通过。 |
| C 会话索引与同步 | [真实 Go/Node 回归](../daemon/internal/server/session_index_test.go)在助手读完旧快照后导入会话，核对单条分类、删除、无关旧字段及大整数。写入失败后原索引保留，修复后同一进程可重试。课程同步先持久化归属再安装会话日志，失败可重跑。三次专项 race 通过。用临时库启动发布构建的 Daemon 和小 C，经公开会话操作实际重试和删除，子进程 PID 一致，导入项保留。Go 格式、vet、race（23 个包）、Node 检查及 178 项、Flutter 分析（399 项 info）及 472 项、7 项门禁和 29 项插件端到端断言通过。[写入决策](decisions/0045-daemon-owns-session-index-writes.md) |
| 原生交付预检 | 源码 `91bfaf8` 的 macOS App、Flutter 引擎和 Daemon 均核对了 arm64 与 x86_64。App 二进制 SHA-256 为 `cf7a069a38114b087343fa05bca760ac1477b8210db45c422e8a4650fcdc163a`。Android 候选构建的包清单为 `0.1.0 (2026120210)`，APK SHA-256 为 `ab36b81f004a55eb35b1f3020b8fe0625a980e6ae69defd07cfe59a658aa3cdc`。APK v2 签名验证通过，签名证书与连接设备的现有包相符。包内 ARM64 Daemon 与同一 NDK 处理的构建产物逐字节相同，33 个助手运行模块与源码相符。实际安装、设备文件同步和 PR 尚待交付。 |
| B 原生 Mac 手写帧时 | 60 Hz、2× 显示器上的 1100 × 720 逻辑像素窗口，Release AOT 与 Impeller/Metal。临时笔记本含 120 张混合卡片和 10,000 条已有笔迹。每次运行按 vsync 注入 200 次笔移动，三次均新增 4 段笔迹、共 205 点。预热后每轮匹配 179/179 个目标帧，总耗时 p95 依次为 15.454、15.089、15.136 ms，帧间隔 p95 为 16.668、16.667、16.668 ms。测量覆盖 Mac 渲染和笔迹入文档；笔事件由程序注入，未测实体笔输入延迟。 |
| 整库同步与冲突恢复 | [隔离回归](../daemon/internal/datasync/sync_integrity_test.go)复现 8 种远端或本地输入异常曾导致覆盖。自动合并前核对实际大小、清单 SHA-256 和逐行读取结果；无法保留的远端大文件冲突会保留原件并报告。双端 WebDAV 验证受损会话日志可独立重试，正常文件先行同步；修复输入后两个日志尾部均保留。Go 格式、vet、全量 race（23 个有测试的包），Node 检查和 178 项、Flutter 分析（399 项 info）和 472 项，以及 7 项仓库门禁通过。 |

## 交付顺序

P0 和 A–F 的全量验收通过后，以最终验收的 Mac 版本为基准，原位更新 Mac、Windows 和 Android。分别记录安装版本、启动状态及课程、笔记本、手写与同步文件的核验结果。先比较各设备的文件清单，保留各端独有修改，处理分歧后再同步。设备凭据、视口与本机设置各端独立。三端验收之后，推送工作分支并向开发分支提交 PR。PR 附各批次验证证据及三端结果。

### 三端实机验收

三端均安装 Coursive 0.1.0，构建号为 2026120210。Mac 和 Android 使用源码 `7e23463`。Windows 使用 `86becea`，补上了 Windows 版本资源对长构建号的支持。[Windows 版本规则](decisions/0046-windows-build-number.md)

| 平台 | 安装与启动 | 本轮文件合并 |
|---|---|---|
| macOS | 原位更新，已安装应用通过严格签名校验。桌面程序启动后，Daemon 健康接口报告助手就绪。 | 补入 337 个文件，更新 6 个。原有 12 个媒体文件和 2 个本机视口的哈希保持一致。 |
| Windows x64 | 在目标设备上构建并原位更新，逐个核对 6798 个安装文件。桌面会话中的 Coursive 窗口响应正常，Daemon 健康接口报告助手就绪。可执行文件的两个版本字符串均保留完整构建号。 | 补入 659 个文件，更新 16 个。13 个本地媒体文件逐个匹配合并前哈希，包括该设备独有的录制。 |
| Android ARM64 | 同签名覆盖安装，经应用内安装器补齐 Node.js 24.23.0 和助手依赖。Daemon 健康接口报告助手就绪。 | 在先前补入 214 个文件的基础上，本轮通过应用的备份恢复功能补入 345 个，更新 9 个。导出沿用设备现有设置，排除 12 个本地媒体文件。 |

合并后，三端各有 45 门课程、849 个课次和 6 个笔记本。按同一份清单核验 4719 个共享文件，三端 SHA-256 全部匹配。Mac 和 Windows 读取实际目录，Android 读取应用合并后重新导出的备份。设备自己的索引快照单独保存。出现差异的原件已写入各端的回滚集。

对发生分歧的画布，逐点核对笔迹和压力，确认较高修订包含全部原卡片。对画布会话，核对轮次和草稿附件，再选取较高修订。活动记录按课程、课次、日期和类型合并，会话索引和用量日志保留各设备的独有记录。[同步契约](specs/0023-course-folder-sync.md)

[来源插件崩溃复盘](postmortems/0012-source-provider-crash-count.md)记录了 PR #70 中发现的计数竞态和回归测试。

## 产品收敛验收

四个 Wave 全部通过后，在 macOS、Windows 和 Android 原位同步同一版本，逐端核对构建、启动和共享文件。当前交付保留本地提交，暂缓推送和创建 PR。

本轮从 `3c0242c` 开始，使用合成课程和临时笔记本复现。密集画布基线含 120 张卡片和 10,000 条笔迹。组件测试中，手写、平移和缩放的 P95 分别为 10.483 ms、16.867 ms 和 7.580 ms。实机帧时单独验收。[密集画布基准](../app/benchmark/dense_canvas_test.dart)

| Wave 1 实测指标 | 起点 | 移除 Lesson Study 面板后 |
|---|---:|---:|
| 画布目录 Dart 文件数 | 53 | 52 |
| 画布目录总行数 | 27,088 | 26,721 |
| `study_canvas.dart` 行数 | 3153 | 3140 |
| `StudyCanvasState` 显式字段 | 197 | 193 |
| 其他 part 引用的字段 | 161 | 158 |
| Flutter 分析 info | 399 | 394 |

定时任务只读。历史授权、手动运行和重开会话都受同一限制。临时库中的定时技能成功提交了待审草稿。用定时任务凭据接受草稿时，Daemon 返回 403。运行前后画布文档及修订号一致。用交互凭据接受草稿后，文档才出现新卡片。[授权决策](decisions/0047-scope-unattended-daemon-access.md)和[端到端用例](../agent/scripts/review-lab-e2e.mjs)

课程和历史资料包的后台复习建议应投递到对应画布，由用户接受。这项投递及其回归测试仍待实现。

历史讲义卡通过 Markdown 阅读器打开。打开卡片不会启动旧教学流程，编辑会检查外链正文的版本。临时夹具覆盖外链笔记尚未到达时的内嵌正文，以及保存后的笔迹坐标、压力和锚点。[讲义兼容性测试](../app/test/study_lesson_test.dart)

本批次通过 Go 格式检查、vet 和全部 race 测试（23 个有测试的包）。Agent 通过检查和 179 项测试，插件端到端通过 30 项断言。Flutter 完成 473 项测试，包含实际运行的 PDF 文本层与目录验证。Wave 1 其余界面及整体验收仍在进行。

### Wave 1 画布对话与全局小 C

普通画布对话只写会话旁路文件。旧对象 ID 和会话 ID 可以不同，进入画布时保留旧对象，查看历史时才读取对应会话。划词旁问继续保留有位置的便签。[历史兼容测试](../app/test/study_modules_test.dart)

画布右上角的小 C 胶囊使用当前全局会话。打开时锁定画布、修订号、选中对象和文字区间。接受前，Agent 的写入只到待审草稿。画布轮次保存在同一份 Pi 会话中，后台全局记忆整理跳过这些轮次。组件测试验证展开与收起后视口位置及缩放完全一致，Agent 测试验证重开历史、草稿引用核验和取消。[画布交互测试](../app/test/canvas_start_test.dart)与[会话持久化测试](../agent/src/canvas-chat.test.mjs)

本批次 Flutter 全量通过 475 项，Agent 通过 182 项，插件端到端通过 30 项断言。Go 格式、vet 和 race 全部通过，包含 23 个有测试的包。Poppler 默认字体环境下的合成 PDF 栅格化曾超时，改用含 Helvetica 的临时字体缓存后，原用例及全套通过。画布目录现有 52 个 Dart 文件、26,609 行，主文件 3,139 行。状态字段 191 个，其中跨 part 字段 155 个。Flutter 静态分析还有 393 项 info。旧画布舞台、提纲审核、独立练习以及后台复习建议的迁移仍在进行。

### Wave 1 就地练习

小 C 对话和资料列表中的题卡现在可以直接展开作答。学习足迹沿用原有成绩入口，在当天的记录中展开同一套题卡。收起后再展开能继续作答，交卷仍写入原有成绩接口，重做错题不会新增一次成绩。组件测试从选错、查看解析到重做完毕，核对了路由和提交的答案。历史验收见提交 `5605914` 中的 `practice_test.dart`。

本批次 Flutter 全量 475 项通过，静态分析还有 393 项 info。Agent 通过 182 项，Go 格式、vet 和 race 全部通过。

### Wave 1 选区旁问

普通套索问题的回答出现在选区旁，可继续提问。便签保存 Daemon 读到的来源锚点，复用原有旁问格式。讲义划词在独立笔记本中也能发送到当前画布。若先同步到便签、后同步到对话，打开和关闭预览都不会创建空会话。合成用例核对了同词第二次出现的偏移、自由笔迹逐点压力、截图开关、跨页来源和侧车重开。[套索回归测试](../app/test/study_quick_question_test.dart)和[笔记本划词回归测试](../app/test/study_markdown_reading_test.dart)

Flutter 全量 477 项通过，静态分析余 392 项 info。

### Wave 1 讲义与提纲草稿

在选区提交「生成讲义」或「整理为复习提纲」时，回答留在旁问便签，生成的卡片进入幽灵草稿。Agent 以 Daemon 返回的待审回执确认投递。模型只回答“已生成”时，该次请求会报告缺少回执。旁问和全局小 C 都通过只读工具查询画布记忆。两端的回归分别核对了选区权限、引文来源、旧讲义作答和接受前的画布对象。[Agent 回归](../agent/src/canvas-agent.test.mjs)与[选区入口回归](../app/test/study_quick_question_test.dart)

Go 格式、vet 和 race 通过，含 23 个有测试的包。Agent 检查和 184 项测试通过。Flutter 全量 479 项通过，静态分析还有 392 项 info。Review Lab 在临时资料库完成 30 项端到端断言。

### 参考分支的画布交互验收

参考范围为 `4b55a57..3fa4b57`，共 140 个提交。以下记录对应本地产品收敛分支。文件上传、文档保存、视口、同步和草稿审批沿用 Phase 1 的入口。

| 参考提交 | 落入当前分支的行为 | 验证入口 |
| --- | --- | --- |
| `6fad6a0`、`ad3318f`、`d3e69c4`、`687d4ea` | 套索触及一张卡片时贴合卡框。多卡和笔迹保留套索轮廓。点卡与套索使用同一套操作。粘贴的图片经画布素材接口上传。 | [套索几何](../app/test/study_selection_geometry_test.dart)、[选区与笔迹](../app/test/study_selection_tools_test.dart)、[粘贴图片](../app/test/study_card_paste_test.dart) |
| `0a0a369`、`0d91296` | 四边连线、拖动重连、取消拖动、旋转吸附。连接保留宿主签发的提交标识、端点和样式。 | [画布交互](../app/test/study_canvas_ui_test.dart)、[文档往返](../daemon/internal/library/study_canvas_test.go) |
| `30c926b`、`c801fc4`、`9160b67` | 课程录像和导入录像共用播放控件。异步切换先等待上一播放器暂停，随后核对播放请求是否仍有效。标题可独立重命名，移除录像卡可撤销。 | [播放交接](../app/test/playback_focus_test.dart)、[海报与播放](../app/test/study_video_hold_test.dart) |

只选择部分笔迹时，旁问记住相对笔迹范围。重开文档后可以回到原来的局部。画布继续保存世界坐标和原始压力。[手写回归](../app/test/study_handwriting_test.dart)

`6b317b8` 的讲义、录像跳转与外链笔记编辑已接入当前画布。画布上的时间引用定位到录像并暂停，专注阅览中的时间引用从指定秒数播放。返回时恢复原讲义的搜索、滚动位置和画布视口。同一课程内的附件只有与主录像路径一致时才使用课堂时间轴。编辑外链笔记途中遇到同步刷新，按卡片 ID、类型、生成方式、外链 ID 和原正文重新校验，已有并发修改时保留远端正文。[录像与返回测试](../app/test/study_canvas_ui_test.dart)及[段落定位与并发编辑测试](../app/test/study_markdown_reading_test.dart)

对照还覆盖了 `53eb445` 的时间戳播放、`2dcfafe` 与 `4d3aaa6` 的旁问卡折叠布局，以及 `969e008` 的资料导入。Office 转换和通用文件落盘须经过当前 Daemon 的素材契约，安排在 Wave 2 的文件卡和 Wave 3 的素材抽屉中验收。参考分支的分片写入、冲突恢复和凭据实现未移植。

读写系统文件时，桌面画布支持多文件拖放和按顺序落卡。Android 通过系统文件选择器按 256 KiB 分块上传，文件长度未知时按流发送，取消和读取异常都会释放句柄。`2d972c9` 的系统导出已接入恢复 JSON、插件对象和画布包。[导入传输测试](../app/test/api_upload_test.dart)、[Android 流测试](../app/test/android_material_stream_test.dart)、[取消与保存测试](../app/test/notebook_canvas_test.dart)

阅读器批次 Flutter 全量通过 503 项，密集画布测试通过 2 项，书写、选卡平移和缩放 P95 分别为 3.118、8.093 和 2.825 ms。资料导入批次 Flutter 全量通过 508 项，Android ARM64 Kotlin 编译通过。Review Lab 在合成库完成 30 项端到端断言。以上帧时来自组件基准。

补入 `687d4ea` 的凹形套索回归。13 张选中的卡片及附着笔迹都能进入旁问和截图，缺口中的卡片不进入请求。每次最多 24 个来源，笔迹合计占一个。超过上限时保留已输入的问题；客户端不会创建会话或上传截图。Daemon 对来源正文合计保留 24,000 个 UTF-16 单元，按剩余来源分配，避免后选卡片拿不到摘文。[旁问组件测试](../app/test/study_quick_question_test.dart)与[正文预算测试](../daemon/internal/library/study_context_test.go)

Go 格式、vet 与 23 个包的竞态测试通过。Agent 检查及 185 项测试、Flutter 全量 510 项、7 项仓库门禁和 Review Lab 均通过。Flutter 分析余 405 项 info。该批次的组件基准中，书写、选卡平移和缩放 P95 分别为 3.184、7.142 和 2.760 ms。

吸收 `2dcfafe`、`4d3aaa6` 的按内容调整高度与紧凑折叠行为。展开和折叠沿用本机视口侧车。旋转后的注释保留共享几何与手写点，折叠中的旁问继续接收回答。覆盖旧文档中已折叠的卡片，以及本机折叠后编辑其他卡片并重开画布。针对 `5da5788` 的并发改名场景，当前 Daemon 在持锁后读取笔记标题，已用合成外链笔记验证另一端改名后保存正文仍保留新文件名。[文档与问答回归](../app/test/study_markdown_reading_test.dart)、[变换回归](../app/test/study_transform_test.dart)、[外链笔记回归](../daemon/internal/library/canvas_note_test.go)

本批次 Go 格式、vet 与 23 个包的竞态测试、Agent 检查及 185 项测试、Flutter 全量 514 项均通过。Flutter 分析余 405 项 info。

吸收 `e97c5d6` 的回答表格回听。点击表格中的编号或回听时间，都使用该次回答已经签发的来源。旧课程工作区把时间区间写在 `teaching_ref` 中，打开前会在当前课程或已有录像卡的范围内逐字核对该段字幕；区间被替换、或字幕已修改时不会跳转。参考分支会搜索关联课程资料的行为继续遵守当前用户选择的课程权限。[表格回归](../app/test/coursive_markdown_test.dart)与[原文失效回归](../app/test/study_grounded_answers_test.dart)

参考分支整合后 Flutter 全量 517 项通过，静态分析余 404 项 info。本轮 49 个变更 Dart 文件的界面文案检查通过。组件基准的书写、选中卡片平移和缩放 P95 分别为 3.526、6.393 和 2.878 ms。

### Wave 1 历史提纲

历史提纲从原对话按需打开，复用全屏 Markdown 阅览器。退出回到原画布视口。笔记使用稳定 ID 和仅创建写入；远端已有不同正文时可以另存副本。提交到画布先生成待审草稿，重试会查找仍待审的同一张卡。已失效的来源和未解释的笔迹在导出中保留标记。PDF 预览和系统保存接收同一份字节。历史验收见提交 `5605914` 中的 `study_outline_archive_test.dart` 和 `outline_export_test.dart`。

Flutter 全量 512 项通过，替换了原先针对独立审核面板的用例。PDF 滚动与笔迹测试首次全量复跑时未在 400 毫秒内等到临时文件系统恢复；改为按阅读器状态等待后，专项及全量均通过。Go 格式、vet、23 个包的竞态测试、Agent 检查及 185 项测试、Review Lab 30 项断言通过。静态分析余 408 项 info。

### Wave 1 课程会话的后台复习建议

自动沉淀和课程学习均开启时，宿主可以从学生已经完成的一轮对话中摘取学习问题，向对应画布投递待审草稿。定期恢复只遍历最近一周的课程文件，对照 Pi 文件头和当前分支核验会话。每次最多读取 20 个近期课程会话、每个会话最近 6 个符合条件的问题。旧笔记本的 `course_id` 沿用现有兼容适配。目标多义时跳过，选中的目标在投递前保存。关闭开关、恢复中断、接受后编辑、拒绝后重试以及六个请求并发均已用合成资料验证。[投递决策](decisions/0048-course-review-draft-delivery.md)、[宿主回归](../agent/src/course-review.test.mjs)与[原始 HTTP 回归](../daemon/internal/server/course_review_test.go)

Go 格式与 vet 通过，23 个有测试的包通过竞态检查。Agent 检查及 191 项测试、Flutter 全量 512 项测试、7 项仓库门禁和 Review Lab 的 30 项断言通过。Flutter 分析余 408 项 info。

点卡片顶栏的「就这张卡提问」会在旁边放置可移动的旁问便签。核对讲义自测会带上学生此刻的原回答、题目和已核实的摘文。两种入口均保留 Daemon 返回的来源定位，重开时按会话 ID 读取原问题。相关 Flutter 专项 43 项、全量 512 项通过。[注释顶栏](../app/test/study_markdown_reading_test.dart)与[讲义自测](../app/test/study_quick_question_test.dart)

选区截图可以拖到现有旁问，也可以另起一张旁问便签。投递前复核画布版本、选区范围和来源，取消拖动时丢弃临时截图。专项通过，Flutter 全量通过 513 项，分析余 406 项 info。[截图拖放测试](../app/test/study_quick_question_test.dart)

带学习意图打开画布时，原有小 C 全局会话负责生成待审草稿。进入画布时界面保持收起。进入前停在定时任务会话、助手暂未就绪、编辑问题后收起再展开，以及第二轮普通提问均有回归覆盖。Flutter 全量 515 项通过，Agent 检查及 192 项测试通过，静态分析余 407 项 info。[启动回归](../app/test/canvas_start_test.dart)与[宿主绑定测试](../agent/src/canvas-chat.test.mjs)

### Wave 1 画布会话收口

移除独立 AI 舞台。小 C 继续使用全局会话；选区、卡片、练习题与划词产生的旁问使用画布便签。历史会话可从素材架打开，单纯查看不会触发写盘。点击「在旁问中继续」可恢复同一会话的草稿、截图和来源。来源已经移走时，便签落在当前视口。[历史会话决策](decisions/0049-resident-canvas-chat-and-archived-conversations.md)、[恢复与选区测试](../app/test/study_canvas_ui_test.dart)

Wave 1 收尾时，Flutter 全量通过 514 项，静态分析余 415 项 info。Go 格式、vet 与 23 个包的竞态测试通过，Agent 检查及 192 项测试、Review Lab 的 30 项断言通过。组件基准中，书写、选卡平移和缩放 P95 分别为 2.902、5.571 和 2.407 ms。画布目录有 59 个 Dart 文件，共 27,337 行；最大文件 3,166 行。状态盘点记录 188 个显式字段，其中 157 个跨 part 使用。

### Wave 2 专注阅览与课次入口

纯文本、历史结构化讲义与练习、旁问和插件卡复用专注阅览容器。结构化编辑保留原卡类型、逐题作答与表格单元格内的换行。正文发生并发修改时留在编辑页。未安装插件时仅挂载一份回退内容。首批 Flutter 全量通过 517 项。[卡片阅览回归](../app/test/study_material_focus_test.dart)

课次入口由画布管理，既有时间戳链接打开录像阅览器。录像卡提供字幕与时间轴、当前画面与字幕摘录；提问使用画布绑定的全局小 C。截帧时关闭阅览器会取消任务，字幕间隙不会摘录上一句。录像卡已经删除时仍能打开原录像，返回后画布对象数保持不变。Flutter 全量通过 521 项，分析余 424 项 info。[课次路由](../app/lib/features/study_canvas/canvas_page.dart)与[启动测试](../app/test/canvas_start_test.dart)

Word 和 PowerPoint 导入会逐字节保留原件，并按正文或幻灯片顺序生成可检索内容。其他常规文件以通用文件卡保存，删除卡片后仍能读取同一份原件。Go 与两端客户端共用画布和卡片范围校验。[导入与原件回归](../daemon/internal/library/study_office_test.go)

缩放低于 30% 时展示卡片标题，回到 36% 后恢复内容，避免临界比例反复打开 PDF。视口外的 PDF 卡片和展开页释放最后一份共享工作副本前先保存手写。合成笔记本验证了工作目录回收与原笔迹保存。[PDF 生命周期测试](../app/test/notebook_canvas_test.dart)

录像卡的元数据和播放进度独立于解码器。切换录像时按顺序释放旧解码器、打开新录像；两处播放器视图交接时复用同一控制器。多机位画中画冻结原画面，浮窗播放所选机位，关闭浮窗后回到原机位。两张卡切换、离开视口及暂停定位的测试中同时分配的播放器峰值为 1。Flutter 全量通过 526 项。[解码器回归](../app/test/recording_decoder_test.dart)

图片阅览器的标注使用原画布笔迹模型。回归测试将带自由旋转和四分之一转角的图片放大，实测落点、压力、撤销和画布相机位置。[图片手写回归](../app/test/study_image_reader_test.dart)

PDF 阅览器可按书签或页码跳转，打开搜索后才读取全文，并只在用户选择本页文字时读取页内内容。摘录和旁问使用宿主重新核验的页码和 UTF-16 区间。PDF 原文变化时保留原画布。桌面原生 PDF 辅助程序的 4 项测试、Android ARM64 调试 Kotlin 编译及全量 Flutter 529 项通过。[PDF 摘录回归](../app/test/study_paper_reader_test.dart)

### Wave 2 分组与验收

分组框用旋转后的四角判断卡片是否在组内。平移、旋转和缩放同组卡片与手写时只记一次撤销。解散分组保留卡片、连线与原来的手写坐标。专注阅览可从分组进入成员或连线，再返回原来的视口。[分组决策](decisions/0050-spatial-canvas-groups.md)与[分组回归](../app/test/study_group_frame_test.dart)

Wave 2 全量 Flutter 531 项通过，静态分析余 450 项 info。Go 格式、vet 与 23 个包的竞态测试通过，Agent 检查与 192 项测试、Review Lab 的 30 项断言通过。密集画布组件基准中，书写、选卡平移、缩放 P95 为 2.839、8.278、2.489 ms。画布目录共 68 个 Dart 文件、29,345 行，最大文件 3,109 行。状态盘点记录 188 个显式字段，其中 160 个跨 part 使用。

### Wave 3 画布控制器与表面拆分

画笔设置与真实采样分开保存。单笔控制器负责压感插值、预览预测和缓存分块，选区控制器保存轮廓和卡片 ID。一次指针事件仍沿原来的顺序同步处理。相机动画与可见范围、旁问输入、截图和来源跳转各自管理生命周期。文档类型、笔迹绘制、画布表面和会话运行按职责拆成独立文件。[笔迹采样](../app/lib/features/study_canvas/study_stroke_input.dart)、[选区控制器](../app/lib/features/study_canvas/study_canvas_selection.dart)、[视口控制器](../app/lib/features/study_canvas/study_canvas_camera.dart)

用同一份 analyzer 盘点工具复查，State 显式字段 49 个，跨 part 字段 44 个。最大文件 991 行，主入口 840 行。全量 Flutter 531 项通过；本地化检查通过 105 个变更文件。

### Wave 3 素材文件夹与验收

资料页和画布抽屉指向同一目录。学校下载按类型归档，用户可以建子目录、移动和改名。下载被中断时，恢复会核对发布记录。教师替换同名文件时，用户已经整理过的版本保留。新增分页共享素材目录，各页按需读取自己的画布。显式成卡时保存独立快照，删卡后可以从原目录再次打开原件。[目录决策](decisions/0051-canvas-material-folders.md)、[学校下载回归](../daemon/internal/library/course_materials_test.go)、[文件夹端到端测试](../scripts/canvas-folder-e2e.mjs)

扫描 PDF 在用户选择解析后才准备正文。同一原件在不同分页共用私有缓存，删除缓存可重新生成。打开录像可直接播放，用户可以从当前位置转写最多 30 秒。已生成的帧与转写结果可分别复用。空目录通过零字节标记同步，目录中还留有本地文件时会保留。[解析与缓存回归](../daemon/internal/library/material_parse_test.go)、[录像回归](../app/test/study_material_focus_test.dart)、[目录同步回归](../daemon/internal/datasync/canvas_viewport_test.go)

Wave 3 在两个独立的合成资料库上验证目录移动。真实 Daemon 端到端用例通过，覆盖批量入夹、成卡、全文搜索、移动、删卡后原件的逐字节比较和分页隔离。Go 格式、vet 与 23 个包的竞态测试通过。Agent 检查及 192 项测试、Review Lab 的 30 项断言、Flutter 全量 534 项、110 个变更 Dart 文件的文案检查及 7 项仓库门禁通过。分析剩余 467 项 info。画布目录 97 个文件、30,033 行，最长 997 行。状态字段 49 个，其中 44 个跨 part。密集画布组件基准书写、选卡平移、缩放 P95 为 2.663、7.084、2.903 ms。

### Wave 4 严格分析与交付验证

Flutter SDK 的分析器和状态盘点工具使用的 analyzer 对私有命名构造参数支持不同。卡片构造函数保留公开的 `text` 参数，文档正文使用独立的私有字段。全量组件测试和状态盘点均验证通过。设置里的 Obsidian 与 Notion 已通过从知识库进入、返回的组件回归。设置入口回归（基线 `5605914` 的 `knowledge_settings_navigation_test.dart`）

| 指标 | 产品收敛起点 `3c0242c` | Wave 4 源码 `7b847e3` |
| --- | ---: | ---: |
| 画布 Dart 文件 | 53 | 97 |
| 画布 Dart 行数 | 27,088 | 30,211 |
| 主文件行数 | 3,153 | 852 |
| 状态字段总数 / 跨 part | 197 / 161 | 49 / 44 |
| 严格分析 info | 399 | 0 |
| 最大画布文件行数 | 3,153 | 989 |

Go 的 gofmt、vet 与 23 个包的 race 全绿。Agent 语法检查、192 项测试及 Review Lab 的 30 项断言通过。Flutter 严格分析零问题，535 项组件测试、130 个 Dart 文件的界面文案检查、素材文件夹端到端与原生 PDF 回归通过。仓库 7 项门禁、发布规则 5 项通过。

密集画布以 120 张卡和 10,000 条笔迹运行。停止同时进行的本机编译后，三次独立组件基准的 P95 如下。书写范围为 2.530–4.010 ms，选卡平移 6.181–7.917 ms，缩放 2.266–2.611 ms。并发编译时同一测试的书写 P95 为 22.359 ms。这些时间包含组件测试驱动开销。[基准与计量方法](../app/benchmark/dense_canvas_test.dart)

### 三端原位交付

macOS、Windows x64、Android arm64 已安装版本 `0.1.0`、构建 `2026120301`，产品源码为 `7b847e3`。三端的已安装应用均启动成功，Daemon 健康接口返回版本 `0.1.0`，Agent 状态为 `ready`。Mac 通用应用通过 ad-hoc 深度签名检查，启动验收使用隔离资料库。Android 保留应用签名。Windows 对已安装界面和安装包的内容分别核对了 AOT、引擎、资源清单和 ICU 文件。[Windows 交付复盘](postmortems/0013-windows-flutter-bundle.md)

三端各有 45 门课、849 个课次和 7 个笔记本。Mac 课程与笔记本目录中的 4,720 个文件在安装前后哈希相同，并与 Windows、Android 的对应文件逐项一致，含 12 个音视频文件。Windows 与 Android 各通过备份恢复入口应用 11 项增量。Windows 保留本机独有的一段录音。Android 的使用记录并入双方各自独有的三条，共 220 条。两个目标设备随新版生成了库根目录的说明文件。

## 统一画布与录像卡的源码验收

### 2026-12-03 阶段核验

以 `5605914` 为起点，核对第 75 个本地提交 `f6f6f6e`。从两个 Git 树读取下列目录的直属生产文件，以换行符计数，排除 `_test.dart`、`_test.go` 和 `.test.mjs`。三端最近一次安装验收对应上一节的 `7b847e3`。

| 生产代码范围 | 基线行数 | 本次行数 | 已净减 | 行数上限 | 还需减少 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Flutter 练习（practice） | 909 | 0 | 909 | 0 | 0 |
| Flutter 播放器（player） | 5,545 | 3,617 | 1,928 | 3,500 | 117 |
| Flutter 画布（study_canvas） | 30,211 | 25,749 | 4,462 | 24,000 | 1,749 |
| Flutter 课程、资料库和课件（courses、library、courseware） | 5,194 | 2,687 | 2,507 | 2,700 | 0 |
| Flutter 设置（settings） | 9,248 | 8,193 | 1,055 | 8,200 | 0 |
| Go 的 Notion 同步（internal/notion） | 782 | 0 | 782 | 0 | 0 |
| Go 资料库（internal/library） | 13,266 | 11,189 | 2,077 | 11,200 | 0 |
| Go 服务（internal/server） | 5,501 | 5,051 | 450 | 4,700 | 351 |
| Node 助手（agent/src） | 9,006 | 8,489 | 517 | 8,400 | 89 |
| **合计** | **79,662** | **64,975** | **14,687** | **62,700** | **2,275** |

距净减 16,500 行还差 1,813 行。播放器从 10 个文件减至 6 个。画布从 97 个文件减至 85 个，距 80 个文件的上限还差 5 个，最长文件为 929 行。按方法和路径去重，Daemon 显式注册的路由从 213 条减至 179 条，移除 36 条、新增 2 条。首页目录与基线一致。全仓差异涉及 339 个文件，增加 14,319 行，删除 33,903 行，包含测试、文档和生成文件。[接口门禁](../scripts/check-api-contracts.mjs)

Flutter 严格分析零问题，界面文案检查和 568 项测试通过。密集画布组件基准独立运行时，书写、选卡平移和缩放的 P95 分别为 4.271、6.723 和 2.396 ms。Go 格式、vet 和全量竞态测试通过，22 个包执行了测试。Agent 语法检查、179 项测试、素材文件夹与 Review Lab 两项端到端验收、7 项仓库门禁通过。[画布基准](../app/benchmark/dense_canvas_test.dart) · [素材文件夹验收](../scripts/canvas-folder-e2e.mjs) · [Review Lab 验收](../agent/scripts/review-lab-e2e.mjs)

拖出字幕保留原录像卡的 ID，卡片已移除时仍可由时间链接回到课次。旋转卡片在本机及离线 Fork 后保留逐点坐标和压感。录像卡导出再导入后，录像字节与原文件一致。[素材架回归](../app/test/study_material_focus_test.dart) · [Fork 与导入回归](../daemon/internal/library/canvas_bundle_test.go)

同步替换 PDF 时，延迟返回的旧页无法改写新课件的图片、文字和页码。临时资料库的原生测试实际渲染了新导入 PDF 的第 2 页。提纲导出预览接口返回 404，其他画布访问同一课件返回 400。索引损坏时仍能读取课件原文，引用只在索引有效时给出页码。[同步与翻页回归](../app/test/study_paper_reader_test.dart) · [原生 PDF 接口](../daemon/internal/server/study_canvas_test.go) · [课件来源校验](../daemon/internal/library/study_sources_test.go)

旋转后的 PDF 拆成单页再合回时，笔迹对齐原文，连线保留端点样式及提案 ID。同步替换课件时，画布等用户抬笔后再切换原件。已完成的批注保存在原课件的批注副本。[拆页与合页](../app/test/study_pdf_column_test.dart) · [同步时书写](../app/test/notebook_canvas_test.dart)

重新打开旁问会恢复用户输入的草稿。打开空对话时，资料库按需读取，首次保存才创建对话目录。课程引用卡在第一次保存时便写入来源。[旁问草稿](../app/test/study_markdown_reading_test.dart) · [对话侧车](../daemon/internal/library/study_conversation_test.go) · [课程引用](../app/test/study_source_navigation_test.dart)

## 2026-12-03 · 上游合入与 macOS 验收

本轮以 `95247d2` 为基线。#72（`6939cbc`）锁定 Android 工作区的 proot 安装包。#71（`726dbde`）接入插件下载镜像和签名社区索引。#75（`f88578b`）接入可编辑的 Bento 首页，保留四个主导航、三个辅助入口和全局小 C 会话。[镜像与索引测试](../daemon/internal/sources/agent_index_test.go) · [导航与首页布局测试](../app/test/home_layout_test.dart)

最近画布沿用统一画布接口，支持新建、置顶、改名和删除。继续学习进入录像所属画布并聚焦录像阅览器。本学期课程打开课程详情，“全部”进入资料文件夹。日程、学习足迹和下载模块使用现有数据源。宽窄窗口均覆盖模块布局和编辑操作。对照 #76 至 #81 后，保留了现有的卡片定位、视口和导入路径。[画布入口回归](../app/test/canvas_start_test.dart) · [课程文件夹回归](../app/test/course_collection_test.dart)

Flutter 严格分析为 0 项问题，585 项测试通过。界面文案检查覆盖相对基线改动的 20 个 Dart 文件。Go 格式、vet 和 22 个包的竞态测试通过。Node 语法检查和 181 项测试通过。Review Lab、素材文件夹端到端测试和 7 项仓库门禁通过。[Review Lab](../agent/scripts/review-lab-e2e.mjs) · [素材文件夹](../scripts/canvas-folder-e2e.mjs)

macOS 通用构建 `0.1.0+2026120303` 对应产品提交 `f88578b`。本次重新构建 Flutter Release 资源和 Go Daemon，复用原生启动器及依赖。安装包解包后与已安装应用均通过深度严格签名校验。已安装应用使用空的隔离资料库启动，Daemon 返回 `0.1.0`，Agent 返回 `ready`。更新前后，真实资料库均有 45 个课程目录、7 个笔记本目录，抽查的 21 个画布、视口及笔记本元数据文件哈希一致。
