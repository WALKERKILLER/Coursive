# 课程文件编目与文字稿旁注归档

Artifact-Version: 1
Status: Implemented

## Intent

从课程文件夹打开原始资料、笔记和画布，在重新转写后仍能核对历史审校旁注的来源。

## Contract

- 课程编目保留原文件路径。用途类别和文件格式分别记录。编目跳过临时文件、内部元数据和符号链接，读取范围限于资料库。
- 文件进入原文件阅读器，笔记通过 `note_id` 打开，画布通过规范 `canvas_id` 打开。向画布放置资料时，笔记可作为 Markdown 文件引用，内部画布 JSON 不作为课件。
- 经身份验证的 `GET /api/lectures/{id}/transcript-review` 返回课次已保存的旁注、用户忽略状态和源文字稿指纹。文字稿变化时 `stale` 为真。未完成的检查点在响应中标记为中断。
- 查询旁注不会写入课次目录。原始 SRT、Markdown、片段索引、历史旁注 JSON 和用量记录单独保留。模型审校任务及旁注写入端点已退役。

## Plan

Go Daemon 负责课程编目与旁注归档读取。Flutter 根据条目身份打开阅读器。Dart 与 Node 共享同一个归档查询接口。

## Verification

在隔离资料库中打开画布和笔记，验证拖放路径。重开已有审校检查点，核对原始字节、忽略状态及过期指纹，验证受认证接口只允许读取。

## Evidence

- [编目及路径边界](../../daemon/internal/library/catalog_test.go)
- [旁注重开、源文件保全与过期识别](../../daemon/internal/library/transcript_review_test.go)
- [查询权限、退役路由与离线录像](../../daemon/internal/server/library_features_test.go)
- [课程原文件拖放、画布及笔记导航](../../app/test/library_review_test.dart)
- [旁注归档决策](../decisions/0055-transcript-annotation-archive.md)
