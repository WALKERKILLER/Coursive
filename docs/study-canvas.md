# 本机学习画布

本文定义原生学习画布的使用和存储接口。接入约束见[规格 0019](specs/0019-lecture-study-canvas.md)，渲染选择见[决策 0019](decisions/0016-native-lecture-study-canvas.md)。

## 外部助手

Coursive 已启动时，外部助手可以发现课程和课次。创建或打开画布、导入资料、排队下载和添加日程都先显示在应用的确认条中。助手可用 `get_action_status` 查询结果。资料夹里的原件可以用来制作 Markdown 讲义、原生资料卡和课次卡。点击已核验的来源会重新读取原文选区或打开录播时间点。

本地转写使用设置中已安装的 sherpa-onnx 模型。选择 MinerU 时，应用先列出文件、大小、指纹及服务地址。学习者同意申请上传地址后，应用再显示实际接收文件的地址。确认该地址才会上传。工具参数、范围和撤销规则见[外部画布接口规格](specs/0041-external-mcp-canvas-and-material-bridge.md)。

## 学习界面

课程页打开课次时，按设置「外观与播放 → 打开课次时」进入学习画布（默认）或视频页。视频页顶栏的「切换到学习画布」进入画布，画布操作栏菜单的「切换到视频页」回到视频页，两者共用同一播放会话。视频卡片的正文为播放器。画布的导航、工具栏与笔盒布局见[画笔与橡皮](drawing-controls.md)。全屏沿用原生视频全屏，退出后回到当前画布。

画布跟随应用的深浅色。深色下纸张取主题的低层容器色并保留底色倾向，卡片高一级色调，以色阶而非阴影分层；深色墨迹提亮为同色相的浅色，荧光笔不变；PDF、图片等印刷页面保持原有浅底，其上的笔迹保留原色。工具栏、缩放与对话输入框是浮在画布上的玻璃层：半透明磨砂、提亮饱和度、顶部高光和外侧阴影，与页面边缘留出间距。设置的「液态玻璃」关闭后，或在高对比度下，这些层改为同形状的实色。玻璃层的分层思路参考 FlClash 的表面设计说明，仅借鉴设计原则，实现独立编写。画布工具避开系统状态栏、导航栏，全屏视频沿用沉浸模式。

视频、PDF 和图片统一作为卡片。手指从卡片正文或标题拖动可平移画布，双指可跨卡片缩放，原地长按后拖动才移动单张卡片；笔可从卡片正文原地长按选中并移动，框选整张卡片也能移动；整卡选中后松手可再次拖动，选择笔恢复书写。鼠标保留标题拖动和右下角调整大小。完整手势、保护期和工具规则见[画笔与橡皮](drawing-controls.md)。钢笔与荧光笔可覆盖材料，笔迹记录压力；写在卡片上的笔迹随卡片移动和缩放。滚轮平移画布，⌘/Ctrl 加滚轮缩放。工具快捷键为 V 选择、H 移动、D 钢笔、E 橡皮；⌘/Ctrl 加 Z 撤销，增加 Shift 重做。

整卡选中后，操作条出现在卡片上方。卡片贴近窗口上沿时，操作条停靠在主工具栏下方。画布上的关联通过线条表示，关系说明可在「管理知识关联」里查看。

「导入」读取用户选择的 PDF、图片、UTF-8 TXT/Markdown 或本机视频。「课程资料」始终可见，按课次列出整门课程的本地文件，提供加载、空列表、错误与重试状态。新 PDF 保留源文件并建立按需翻页阅读模块；既有页面卡片保持原有布局。PDF 不提供页面文字拖选或原文选字弹窗，页面的真实文字与定位层继续保留，供显式加入的 AI 材料上下文使用；图像中的文字和手写笔迹不会自动识别。文字材料显示为可编辑的原文卡片。视频格式可选择不等于系统支持其中所有编码，解码错误由播放器显示。

PDF 模块标题栏的「在画布展开为一列」将各页按页码竖向铺在同一画布上。每页都是可写、可移动的页面卡片，标题标明页码；手形工具和触摸平移浏览，钢笔或触控笔直接批注。主文档保留为列顶部的标题栏，「收起整列」返回单页翻页模式，并将笔迹按页保存回主文档；再次展开可恢复各页标注。页面顺序渲染并逐页保存，已生成的页面固定在素材缓存中；中断后可点击「继续展开整列」补齐。对象的 `pdf_column` 记录所属主文档 ID，进入同一画布保存与课程同步范围。

操作栏菜单的「从其他画布添加卡片…」按标题和正文搜索其他画布上的卡片，选中后把副本放到视野中央：素材文件复制进本画布的 `study-assets/<batch>/`，写在卡片上的笔迹一同复制，对话变为问答文字，课程视频和课次视频卡片变为指向原课次的链接；在笔记本中，资料库笔记和知识卡片变为正文文字。副本记录来源 `origin`（画布 ID、卡片 ID、复制时的画布 revision 与时间），卡片「更多」菜单的「打开来源卡片」跳回原卡片；原卡片之后的修改不会同步到副本。

卡片「更多」菜单的「卡片记忆」记录这张卡片学到哪里：一句概括、掌握程度（未标记、学习中、待复习、已掌握）和仍未弄懂的问题。小 C 可读取所选卡片的记忆，也可为本轮读过原文的卡片补写概括和问题；记忆不作为引用来源。记忆保存在画布目录的 `study-memory.json`，卡片删除后对应记录在下次读写时清除；由连线相连的卡片在读取时归为卡簇。

从导航栏的「课次素材」打开素材架。字幕按章节列出，点击一句跳到该时刻，单句或整章放入画布成为带视频来源的笔记卡片；资料按本课次和资料类别叠成一摞摞小文件，悬停时展开成扇面，单个文件拖出即导入画布，点开一摞查看全部；练习放入画布成为可作答的练习卡片，笔记按 Markdown 结构转成笔记卡片，对话入口打开侧栏中的独立会话。宽窗口中素材架在左侧，横向拖出列表；手机上素材架在底部，长按拖动。每项也可点 ＋ 放到视野中央，拖动时画布显示落点轮廓。素材架右上角仍可打开完整的播放器侧栏。

「问 AI」打开[多模态上下文与画布 Agent](multimodal-canvas.md)。本次资料可检查、移除，仅显式绑定的材料进入请求，课程视频不会自动加入；视觉区域需要主动勾选。AI 侧栏默认收起，选区可就地提问，回答可由用户主动留在画布；独立历史、草稿与引用行为见[多模态模块画布](multimodal-canvas.md)。模型只使用资料读取工具。画笔控制见[画笔与橡皮](drawing-controls.md)。

修改停止约一秒后自动保存，页眉显示结果。退出学习页和切换传统播放器会等待保存；保存失败时保留窗口内容并提供恢复文件导出。恢复 JSON 不包含素材二进制，素材保留在本机课程目录。应用退出前应等待「已保存到本机」。

每台设备记住各画布的平移和缩放，重新打开时回到上次离开的位置（从链接或搜索打开到某张卡片时除外）；视角不随画布同步。「整理画布」的助手读取某张卡片时，这张卡片亮起并标明「小 C正在读」或「外部助手正在读」。

同步文件夹中的整张画布按[课程同步契约](specs/0023-course-folder-sync.md)采用最后保存的版本，收到后自动刷新；被替换的版本保留在本机 `.sync-trash/`。不同设备的笔迹和卡片不做对象级合并。

在画布 Markdown、课件阅读器、文字稿和小 C 对话中，文字选区菜单提供当前平台可用的复制、分享和全选。画布 Markdown 另有加注释、旁问和编辑入口。查词、翻译和网页搜索等系统扩展在这些菜单中隐藏。

## 存储与 API

每节课的 `study-parts/` 与 `study-assets/` 位于该课次目录，独立于 Markdown 笔记和原课件。`study-assets/<batch>/` 保存复制的源文件和 PDF 页面 PNG。导入转换在临时目录完成后原子发布整批文件；卡片移除和撤销不删除素材文件。程序不改动数据库 schema。

画布接口使用带类型的 ID。课次用 `lec:<课次 ID>`，独立画布用 `nb:<笔记本 ID>`。客户端将整个 ID 编码为一个 URL 路径段。旧版课次和笔记本地址委托到同一处理函数。课次资料来源查询仍要求课次画布。

| 操作 | 接口 | 输入与结果 |
| --- | --- | --- |
| 读取 | `GET /api/canvases/{id}/document` | 返回文档；无文档时返回 revision 0 的初始视频画布 |
| 保存 | `PUT /api/canvases/{id}/document` | 完整文档及读取的 revision；返回递增后的 revision |
| 文件导入 | `POST /api/canvases/{id}/assets?name=...` | 原始文件字节；返回 `objects` 卡片数组 |
| 课件导入 | `POST /api/canvases/{id}/assets?path=...` | 当前课次内的原课件相对路径；返回同一对象结构 |
| 复制卡片 | `POST /api/canvases/{id}/fork-card` | `source_canvas_id` 与 `source_card_id`（规范画布 ID，不能是目标画布本身）；复制素材后返回 `objects` 与锚定的 `strokes`，坐标沿用原卡片，由应用放置并随文档保存 |
| 清单 | GET `/api/canvases/{id}/manifest` | 返回卡片、连线和文件名。缺省采用文档顺序，传入完整的 x、y、w、h 时优先返回视口附近卡片。max_bytes 限制响应字节数。 |
| 会话 | GET `/api/canvases/{id}/sessions` | 列出绑定到当前画布的会话 ID。 |
| 绑定会话 | PUT `/api/canvases/{id}/sessions/{session}` | 仅助手宿主可调用，同一画布重复绑定保留已有课程同步归属。 |
| 卡片记忆 | `GET /api/canvases/{id}/memory` | 返回 `revision`、按卡片 ID 的 `cards`（`summary`、`mastery`、`open_questions`、`updated_at`）和由连线推出的 `clusters` |
| 修改卡片记忆 | `PATCH /api/canvases/{id}/memory/cards/{card}` | 只改给出的字段；`mastery` 为空、`learning`、`review` 或 `mastered`，字段全空时删除该卡记录；卡片须在画布上 |
| 导出预览 | `POST /api/export/pdf-preview?page=n` | 应用即将保存的 PDF 字节（不超过 40 MiB）；返回该页 PNG、页数与尺寸，不保存文件。仅供应用使用，Node 客户端不调用 |

客户端读取 version 1–8，默认保存 version 3，包含 layers、objects、strokes 和 connections。画布缩放和位置仅保存在当前视图内；有旋转图片时保存 version 4，有插件对象时保存 version 5；自由旋转使用 version 6，整体内容缩放通过 version 7 的 `content_scale` 保存，旧卡片默认比例 1。位置锁定使用 version 8 的 `position_locked`。读取含锁定字段的画布时，下次保存升级为 8。解除锁定后文档保留格式 8。缩放与输入契约见[统一变换规范](specs/0034-canvas-gesture-and-uniform-scale.md)。新字段定义见[多模态对象](multimodal-canvas.md)。分件变更记录保留各版本与离线分支。缺少分件时可读取最近一个完整版本，保存等待同步完成。卡片记录 id/type/layer、x/y/w/h、title/text 及库内 path/source；笔迹记录 id/layer/anchor、tool/color/width 和 `[x,y,pressure]` 点列。导入素材引用只允许本课次 study-assets 内的常规文件；课程视频引用通过课程归属校验解析其他课次的本地视频；目录与文件符号链接均拒绝。所有接口使用现有 coursive-daemon 认证，Node 客户端同步声明接口；模型只返回回答与来源，完整画布文档由 Flutter 验证并保存。

插件对象保存在 `plugin_objects`，每项都是 `coursive/canvas-object@1`（字段与锚点见 [spec 0032](specs/0032-ui-extension-protocol.md)），后端保存时逐项校验，对象 ID 与卡片共用命名空间，关联线可以连到插件对象。插件不直接写文件：画布工具（`canvas.toolbar.tools` 插槽）返回一个 `canvas` 批次，Flutter 按插件对象版本整批检查，只允许插件改动自己的对象，覆盖或删除前列出改动请用户确认，提交时作为一条撤销记录；检查失败、用户放弃或期间画布已改变都不提交任何改动。插件对象画在卡片与笔迹之间，不参与命中测试，不会接住笔迹或选区。插件停用或卸载后对象仍保留，以标题、来源和摘要显示，并可从画布的「插件」面板导出完整对象。

文档上限为 32 MiB、32 图层、2000 个卡片与插件对象、30000 笔迹段、500000 点；坐标为有限值且绝对值不大于 1e9，缩放为 0.05–8。单文件导入上限为 300 MiB，文字为 800000 UTF-8 字节，分页 PDF 最多 5000 页，每页按需渲染；兼容旧整批导入的内部接口限 100 页且每页约 200 万像素，整批发布素材上限为 400 MiB。macOS PDF 转换由与 coursive-daemon 同目录的 `coursive-study-pdf` 执行；Linux/安卓使用[本地 Poppler 组件](study-workspace-build.md)，分页处理限时 45 秒，兼容旧整批导入限时两分钟。非法输入返回 400，超限返回 413，版本冲突返回 409，缺少课次返回 404；服务、文件系统或转换组件启动错误保留为失败，不覆盖旧文档。

源码直接沿用仓库的 Flutter、Go 和 Android 构建入口。PDF 与手写笔依赖、平台验收边界见[构建说明](study-workspace-build.md)。

## 模块画布版本

画布格式升级保留对象 ID、位置和笔迹，原版本仍可从分件历史导出。新对话内容位于课次的 `study-conversations/`，与布局撤销分开保存，并进入既有资料备份范围；删除对话卡片保留其侧文件，以支持撤销恢复。原始课程文件不修改。三栏布局、分页文档、来源范围及对话协议见[多模态模块画布](multimodal-canvas.md)。

## Independent documents and PDF annotation

The library and course views create Markdown notes or independent canvases without a recording. Both entry points open the same stored document ID. PDF cards provide paged, expanded and vertical reading, with embedded ink and right margins in vertical mode. Native working-copy requirements, preservation rules, version compatibility and notebook sync limitations are defined in [the canvas/PDF contract](specs/0033-canvas-documents-and-pdf-ink.md).
