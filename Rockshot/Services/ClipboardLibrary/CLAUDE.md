# ClipboardLibrary/（服务层）
> L2 | 父级: /CLAUDE.md

剪贴板历史的采集、分类、存储、检索与回写。无界面。
数据流: NSPasteboard → ClipboardMonitor → ClipboardSnapshotReader → ClipClassifier → ClipLibraryStore(GRDB) + ClipPayloadStore(磁盘)。
数据库只存索引字段；原始字节按条存在 Application Support/Rockshot/ClipboardLibrary/<uuid>/。
截图历史开启且设置包含截图时，截图不重复入 clipRecord 表，而是由 ClipFeedItem 在读取侧并入；面板回写始终跳过采集，其他 Rockshot 主动复制（如标注 ⌘C、OCR 文本或未记录历史的截图）正常入库。

成员清单
ClipRecord.swift: ClipKind 七类与 GRDB 记录 clipRecord（内存快照 plainText 上限 inMemoryPlainTextMaxScalars = 4096 标量）；标签以 ",a,b," 存储，ClipTagNormalizer 统一小写连字符
ClipboardSnapshot.swift: 一次剪贴板内容的全部表示与 SHA256 contentHash（纯文本/富文本按语义纯文本求值消除跨 App 动态 HTML/RTF 重复，图片/文件按有效表示求值）；Reader 跳过 dyn.、promise 与 icns 类型，同项已有压缩图或指向本机可读图片文件时跳过未压缩 TIFF，图片尺寸走 ImageIO 头信息零像素解码，单表示 32MB、单次 64MB 上限
ClipboardCapturePolicy.swift: 采集准入与瘦身裁决纯函数（全量/轻量/按需三档模式、纯空白/纯换行噪音拦截、内容三开关、富文本/表格伴生位图剥离、32px 碎图过滤、单条 MB 上限、应用黑白名单与仅屏蔽图片）
ClipClassifier.swift: 分类顺序 文件/图片 → 链接 → 代码打分 → 颜色 → 富文本 → 纯文本；IDE/终端来源代码分 +3；含 ClipColorParser 与 ClipTitleBuilder
ClipPayloadStore.swift: 磁盘层，manifest.json + .bin + 480px thumb.png/thumb.jpg；缩略图来源逐个试：图片文件 → 剪贴板图像表示（非 TIFF 优先、跨全部 item），文件解不出时回退字节（微信给临时文件 URL + TIFF，文件常读不出）；ensureThumbnail 为旧条目在后台补缩略图；imageRepresentationURLs 按非 TIFF 优先返回图片文件清单；materializeShareableImageURL / materializeShareableImageURLs（及委托它的 materializeEditorImageURL）将纯位图、他人沙盒容器临时图片或 WebP/HEIC/TIFF 物化为唯一命名 `Rockshot_Clip_<时间>_<短ID>.<png|jpg|gif>`；write(id:to:) 回写表示并在含 PNG 时略过冗余 TIFF 避免黑角
ClipLibraryStore.swift: MainActor 单例，内存 records 将 plainText 截断为前 4096 标量（通过 fullPlainText(for:) 与 matchingLongClipIDs(containingAllWords:) 按需从 SQLite 读取超长全文与超窗词条，fetchRecords() 仍返回完整正文）；首载在 SQL 侧先 GROUP BY 判定再合并同文重复记录（compactSemanticTextDuplicates，无重复时零分配），日常按 syncedWriterChangesCount 维护 O(1) 内存态；提供 ingestAsync、enforceRetentionDays、enforceStorageQuota 与 sweep（按 id 投影）及截图收藏/OCR 文本维护
ClipboardMonitor.swift: 0.5s 轮询 changeCount；仅在 readAccess == .allowed 或本进程刚写入时读内容；经 ClipboardCapturePolicy 做来源快速放行与快照过滤；支持手动暂停、30 分钟定时自动恢复暂停与忽略下一次
ClipboardAccess.swift: macOS 15.4+ 剪贴板隐私的唯一出口；读 accessBehavior 不触发询问；首次点按读一次触发系统询问，其余打开「粘贴」隐私设置。引导、面板横幅、偏好设置共用
ClipboardLibraryPreferences.swift: 默认值注册（含列表分栏预览开关 showListInspector 默认开启）、保留时长四档枚举（ClipboardRetentionTier：1 天 / 1 周 / 1 个月 / 无限，兼容 config.toml 自定义正整数天数）、准入规则聚合（captureRules）与类型化读写；内置密码管理器黑名单与常见大图应用推荐列表
ClipFeedItem.swift: .clip 与 .capture（含收藏态）两种条目的统一视图；ClipFeedCategory 侧栏分类与四个分组，memberships(of:) 将截图同时归入图片/视频媒体分类；视频、音频文件归媒体，不计入「全部文件」
ClipFileFamily.swift: 文件细分（视频、音频、PDF、文档、表格、演示、网页、压缩包、其他）。先查扩展名表，再查 UTType；多文件全同族才取该族。读取侧计算，不入库，改规则无需迁移
ClipSearchQuery.swift: 解析 #tag type: from: is:fav 与普通词；按词长高选择性优先排序，ASCII/CJK 走 ARM64 NEON memchr 单遍扫描；matches 接受预折叠全文。界面不提示语法，筛选靠侧栏与来源菜单
ClipTextTransform.swift: 12 种文本变换（大小写、蛇形、驼峰、JSON、Base64、URL 编解码）
ClipPasteService.swift: 复制与粘贴；GIF 与视频统一走 copyMediaFile 保真动图；粘贴 = 写剪贴板 + CGEvent ⌘V，提供 canPostKeystrokes/postCommandV/requestAccessibility 供粘贴栈复用
ClipOCRIndexer.swift: 串行队列，只用本机 Vision，为图片 Clip 与截图建文字索引；监听 captureHistoryFileDidChange 在截图打码/重存后清空旧索引并重新识别

ClipSmartQueryParser.swift: 智能搜索令牌层（ClipSmartQuery / ClipSmartFilter / ClipSmartQueryParser），解析 /shot /img /code /link /color /file /fav /today /yesterday /wide /tall、app:、>1000 尺寸过滤及斜杠补全，叠在 ClipSearchQuery 之上并与全文+OCR 同时匹配
ClipAIExport.swift: AI 导出与 ClipPasteService 扩展；ClipAIImageDownscaler 后台线程用 ImageIO 等比缩到长边 ≤ 1568px（不放大）并自写标记写入剪贴板；ClipMarkdownExporter 按条目类型生成 Markdown
AISendService.swift: 自动探测本机已装桌面 AI 应用（Claude、ChatGPT、Antigravity、Cursor、Cherry Studio、Windsurf、豆包），将截图压缩至 ≤1568px 写入剪贴板并激活目标应用自动粘贴（无辅助功能时弹轻提示），同时支持复制终端 Agent `@路径`
PasteQueueManager.swift: 连续粘贴栈状态机（FIFO/LIFO、入队去重、上膛与 ⌘V 消费、无辅助功能退回复制、跳过/清空/收尾、连续收集订阅新剪贴与截图）
PasteQueueKeyMonitor.swift: PasteQueueKeyObserving 的系统实现；仅在 AXIsProcessTrusted() 时安装全局 ⌘V 监听（不拦截、不主动弹窗）
ClipSmartIntent.swift: 零网络本地意图引擎（ClipSmartIntentEngine），识别追踪链接净化、高置信 API Key/凭证脱敏（hasHighRiskSecret 采用收窄策略仅扫凭证与卡号，跳过冗余 NSDataDetector/NLTagger 扫描）、Unix 秒/毫秒时间戳、离线 JWT Payload、JSON 美化/压缩、OCR 命中片段提取与无异常安全算式求值

[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
