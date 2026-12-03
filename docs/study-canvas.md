# 本机学习画布

本文定义原生学习画布的使用和存储接口。接入约束见[规格 0019](specs/0019-lecture-study-canvas.md)，渲染选择见[决策 0019](decisions/0016-native-lecture-study-canvas.md)。

Word（DOC、DOCX）和 PowerPoint（PPT、PPTX）导入时保留原文件。画布读取 Word 正文或按演示顺序读取幻灯片文字。SRT 与 VTT 保留原字幕文本。提取实现及合成夹具来自本仓库提交 `969e008`。[提取器](../daemon/internal/office/text.go)与[四种格式的集成测试](../daemon/internal/library/study_office_test.go)

代码、表格、压缩包、音频及其他文件可以拖进画布。通用文件卡保留标题与原件，移除卡片后仍可在资料目录中找到文件。专注阅览页可用系统应用打开原件，桌面可执行附件在文件管理器中显示。

## 学习界面

课程的「开始学习」及课次播放入口直接打开学习画布。带时间戳的课次链接打开对应录像的专注阅览器。点击录像卡顶栏的展开按钮可以播放录像、查看字幕与时间轴、把当前画面或字幕放回画布。返回后恢复原视口。录像卡已从画布移除时，仍可从课次链接观看原录像。画布的导航、工具栏与笔盒布局见[画笔与橡皮](drawing-controls.md)。

画布跟随应用的深浅色。深色下纸张取主题的低层容器色并保留底色倾向，卡片高一级色调，以色阶而非阴影分层；深色墨迹提亮为同色相的浅色，荧光笔不变；PDF、图片等印刷页面保持原有浅底，其上的笔迹保留原色。工具栏、缩放与对话输入框是浮在画布上的玻璃层：半透明磨砂、提亮饱和度、顶部高光和外侧阴影，与页面边缘留出间距。设置的「液态玻璃」关闭后，或在高对比度下，这些层改为同形状的实色。玻璃层的分层思路参考 FlClash 的表面设计说明，仅借鉴设计原则，实现独立编写。画布工具避开系统状态栏、导航栏，全屏视频沿用沉浸模式。

视频、PDF 和图片统一作为卡片。手指从卡片正文或标题拖动可平移画布，双指可跨卡片缩放，原地长按后拖动才移动单张卡片；笔可从卡片正文原地长按选中并移动，框选整张卡片也能移动；整卡选中后松手可再次拖动，选择笔恢复书写。鼠标保留标题拖动和右下角调整大小。完整手势、保护期和工具规则见[画笔与橡皮](drawing-controls.md)。钢笔与荧光笔可覆盖材料，笔迹记录压力；写在卡片上的笔迹随卡片移动和缩放。滚轮平移画布，⌘/Ctrl 加滚轮缩放。工具快捷键为 V 选择、H 移动、D 钢笔、E 橡皮；⌘/Ctrl 加 Z 撤销，增加 Shift 重做。

视频卡读取 `source` 指向的封面。带封面的卡在点击播放或定位到视频书签时才打开播放器，视口内第一张无封面卡可以提前加载首帧。播放器等画布保存后，通过 `/api/canvases/{id}/media-file/{object}` 按卡片读取视频；跳播支持 HTTP Range。解绑资料包后，引用该包的视频需要重新挂载才能播放。

「导入」读取用户选择的 PDF、图片、UTF-8 TXT/Markdown 或本机视频。「课程资料」始终可见，按课次列出整门课程的本地文件，提供加载、空列表、错误与重试状态。新 PDF 保留源文件并建立按需翻页阅读模块；既有页面卡片保持原有布局。PDF 不提供页面文字拖选或原文选字弹窗，页面的真实文字与定位层继续保留，供显式加入的 AI 材料上下文使用；图像中的文字和手写笔迹不会自动识别。文字材料显示为可编辑的原文卡片。视频格式可选择不等于系统支持其中所有编码，解码错误由播放器显示。

PDF 模块标题栏的「在画布展开为一列」将各页按页码竖向铺在同一画布上。每页都是可写、可移动的页面卡片，标题标明页码；手形工具和触摸平移浏览，钢笔或触控笔直接批注。主文档保留为列顶部的标题栏，「收起整列」返回单页翻页模式，并将笔迹按页保存回主文档；再次展开可恢复各页标注。页面顺序渲染并逐页保存，已生成的页面固定在素材缓存中；中断后可点击「继续展开整列」补齐。对象的 `pdf_column` 记录所属主文档 ID，进入同一画布保存与课程同步范围。

导航栏的「课次素材」和课次视频卡片下的「字幕 · 资料 · 练习」打开素材架，把播放器侧栏的内容拆成可放进画布的素材：字幕按章节列出，点击一句跳到该时刻，单句或整章放入画布成为带视频来源的笔记卡片；资料按本课次和资料类别叠成一摞摞小文件，悬停时展开成扇面，单个文件拖出即导入画布，点开一摞查看全部；练习放入画布成为可作答的练习卡片，笔记按 Markdown 结构转成笔记卡片，对话入口打开侧栏中的独立会话。宽窗口中素材架在左侧，横向拖出列表；手机上素材架在底部，长按拖动。每项也可点 ＋ 放到视野中央，拖动时画布显示落点轮廓。素材架右上角仍可打开完整的播放器侧栏。

「问 AI」打开[多模态上下文与画布 Agent](multimodal-canvas.md)。本次资料可检查、移除，仅显式绑定的材料进入请求，课程视频不会自动加入；视觉区域需要主动勾选。右上角小 C 胶囊默认收起，选区可就地提问，回答可由用户主动留在画布；独立历史、草稿与引用行为见[多模态模块画布](multimodal-canvas.md)。模型只使用资料读取工具。画笔控制见[画笔与橡皮](drawing-controls.md)。

修改停止约一秒后自动保存，页眉显示结果。退出学习页会等待保存；保存失败时保留窗口内容并提供恢复文件导出。恢复 JSON 不包含素材二进制，素材保留在本机课程目录。应用退出前应等待「已保存到本机」。

同步文件夹中的整张画布按[课程同步契约](specs/0023-course-folder-sync.md)采用最后保存的版本，收到后自动刷新；被替换的版本保留在本机 `.sync-trash/`。不同设备的笔迹和卡片不做对象级合并。

在画布 Markdown、课件阅读器、文字稿和小 C 对话中，文字选区菜单提供当前平台可用的复制、分享和全选。画布 Markdown 另有加注释、旁问和编辑入口。查词、翻译和网页搜索等系统扩展在这些菜单中隐藏。

## 存储与 API

每节课的 `study-canvas.json` 与 `study-assets/` 位于该课次目录，独立于 Markdown 笔记和原课件。`study-assets/<batch>/` 保存复制的源文件和 PDF 页面 PNG。导入转换在临时目录完成后原子发布整批文件；卡片移除和撤销不删除素材文件。程序不改动数据库 schema。

| 操作 | 接口 | 输入与结果 |
| --- | --- | --- |
| 读取画布 | `GET /api/canvases/{id}/document` | 返回画布文档及修订号 |
| 保存画布 | `PUT /api/canvases/{id}/document` | 校验读取时的修订号与内容哈希，返回新的修订号 |
| 保存冲突副本 | `POST /api/canvases/{id}/recovery-copy` | 在对应画布的恢复目录保留收到的原始字节 |
| 导入文件 | `POST /api/canvases/{id}/assets?name=...` | 接收文件字节，返回可放置的卡片 |
| 导入课件 | `POST /api/canvases/{id}/material` | 接收已关联课程资料的相对路径 `path`，返回可放置的卡片 |
| 读取外链笔记卡 | `GET /api/canvases/{id}/cards/{card}/note` | 返回笔记的 `id`、Markdown `body`，空正文返回空字符串 |
| 编辑外链笔记卡 | `PUT /api/canvases/{id}/cards/{card}/note` | 传入 `document_id`、读到的完整 `base_body` 和新 `body`。正文或引用已变更返回 409，找不到卡片或无权引用笔记返回 404 |
| 导出预览 | `POST /api/export/pdf-preview?page=n` | 应用即将保存的 PDF 字节（不超过 40 MiB）；返回该页 PNG、页数与尺寸，不保存文件。仅供应用使用，Node 客户端不调用 |

画布列表和草稿收件箱分别跳过损坏的单条记录，按 ID 访问时返回错误。Daemon 把旧版外部草稿中扁平的 `add` 文本操作读成待审卡片；首次接受或拒绝时保存决定，并保留旧稿的 `base` 为 `base_hash`。新建草稿也可随 `base_revision` 提交 `base_hash`，两者均在创建时与所读文档核对。导出遇到损坏草稿时返回错误，以便保留完整的原始资料。

标记为 `lesson-note` 或 `linked-note` 的文本卡通过 `document_id` 引用笔记。显示、编辑、检索和原文引用均使用笔记正文。画布记忆响应中的 `source_excerpts` 为可见外链卡提供最多 240 个 Unicode 码点的正文摘录，用户编辑的摘要独立保存。卡片 Fork 与离线导出复制当时的 Markdown 正文。已打开的画布收到 `notes_changed` 后按笔记 ID 刷新对应卡片。

客户端读取 version 1–8，默认保存 version 3，包含 camera 的 x/y/z、layers、objects、strokes 和 connections；有旋转图片时保存 version 4，有插件对象时保存 version 5；自由旋转使用 version 6，整体内容缩放通过 version 7 的 `content_scale` 保存，旧卡片默认比例 1。位置锁定使用 version 8 的 `position_locked`。读取含锁定字段的候选版旧文档时，下次保存升级为 8，并保留 `study-canvas.pre-v8.json`。解除锁定后文档保留格式 8。缩放与输入契约见[统一变换规范](specs/0034-canvas-gesture-and-uniform-scale.md)。新字段定义见[多模态对象](multimodal-canvas.md)。不支持新版格式的旧应用拒绝更高版本，回退前须保留新版画布或恢复备份，不能用旧版覆盖新版文档。卡片记录 id/type/layer、x/y/w/h、title/text 及库内 path/source；笔迹记录 id/layer/anchor、tool/color/width 和 `[x,y,pressure]` 点列。导入素材引用只允许本课次 study-assets 内的常规文件；课程视频引用通过课程归属校验解析其他课次的本地视频；目录与文件符号链接均拒绝。所有接口使用现有 coursive-daemon 认证，Node 客户端同步声明接口；模型只返回回答与来源，完整画布文档由 Flutter 验证并保存。

插件对象保存在 `plugin_objects`，每项都是 `coursive/canvas-object@1`（字段与锚点见 [spec 0032](specs/0032-ui-extension-protocol.md)），后端保存时逐项校验，对象 ID 与卡片共用命名空间，关联线可以连到插件对象。插件不直接写文件：画布工具（`canvas.toolbar.tools` 插槽）返回一个 `canvas` 批次，Flutter 按插件对象版本整批检查，只允许插件改动自己的对象，覆盖或删除前列出改动请用户确认，提交时作为一条撤销记录；检查失败、用户放弃或期间画布已改变都不提交任何改动。插件对象画在卡片与笔迹之间，不参与命中测试，不会接住笔迹或选区。插件停用或卸载后对象仍保留，以标题、来源和摘要显示，并可从画布的「插件」面板导出完整对象。

文档上限为 32 MiB、32 图层、2000 个卡片与插件对象、30000 笔迹段、500000 点；坐标为有限值且绝对值不大于 1e9，缩放为 0.05–8。单文件导入上限为 300 MiB，文字为 800000 UTF-8 字节，分页 PDF 最多 5000 页，每页按需渲染；兼容旧整批导入的内部接口限 100 页且每页约 200 万像素，整批发布素材上限为 400 MiB。macOS PDF 转换由与 coursive-daemon 同目录的 `coursive-study-pdf` 执行；Linux/安卓使用[本地 Poppler 组件](study-workspace-build.md)，分页处理限时 45 秒，兼容旧整批导入限时两分钟。非法输入返回 400，超限返回 413，版本冲突返回 409，缺少课次返回 404；服务、文件系统或转换组件启动错误保留为失败，不覆盖旧文档。

源码直接沿用仓库的 Flutter、Go 和 Android 构建入口。PDF 与手写笔依赖、平台验收边界见[构建说明](study-workspace-build.md)。

## 模块画布版本

版本 3 读取版本 1/2 的画布，保留既有对象 ID、位置和笔迹。首次把已有画布保存为版本 3 前，后端保留原字节到 `study-canvas.pre-v3.json`；较旧应用不能直接读取新格式，回退需使用这份副本。新对话内容位于课次的 `study-conversations/`，与布局撤销分开保存，并进入既有资料备份范围；删除对话卡片保留其侧文件，以支持撤销恢复。原始课程文件不修改。三栏布局、分页文档、来源范围及对话协议见[多模态模块画布](multimodal-canvas.md)。

## Independent documents and PDF annotation

The library and course views create Markdown notes or independent canvases without a recording. Both entry points open the same stored document ID. PDF cards provide paged, expanded and vertical reading, with embedded ink and right margins in vertical mode. Native working-copy requirements, preservation rules, version compatibility and notebook sync limitations are defined in [the canvas/PDF contract](specs/0033-canvas-documents-and-pdf-ink.md).

在工具栏选择「分组框」可放入空框；先圈选再选择「用分组框围住选区」可围住已有材料。拖动框的标题会带动同层框内卡片和笔迹，单独拖出卡片即可移出分组。框的「展开阅览」列出成员及它们之间的连线。复制分组会复制其中可复制的卡片、笔迹及内部连线。移除框会保留内容。[分组与旧格式兼容](decisions/0050-spatial-canvas-groups.md)
