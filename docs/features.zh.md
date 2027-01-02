# Lineup 能做的一切

Lineup 能为你做的一切，每项一行，按类别排列。**内置** 的功能一开始就能用；**可选** 的功能在你打开之前一直关闭，并写明它需要什么。
无论你打开什么，都有同一套[规则](../README.md#security-model)保护你：
助手绝不会在没问你的情况下，照邮件或网页里写的去做，而且一切发生之前你都能先看到。

## 它会慢慢了解你

<!-- category: learns -->

随着时间推移，它会了解你怎样生活和工作，在你开口之前多做一些，也越来越少打扰你：每天早上一个想法，用你真正做过的事来检验的习惯，一些点子，在你多次同意后主动提出由它自己来做的小事，还有一幅由你阅读、决定采用或放弃的「你的画像」。这一切都只留在你自己的电脑上。

- **夜里想一想**: 夜里它回顾你最近几周，值得时才在早上留下一个想法：你反复斟酌的决定、不知不觉中的变化，以及一个可以继续思考的问题；从不是待办琐事，有些夜晚什么都不说。有时还有一件值得记住的事，只有你同意才会保存。 _可选: 在设置中打开._ [了解更多](dreams.md) <!-- hub: dreams -->
- **它会学会你的习惯**: 每天夜里它猜测你第二天会问什么，再对照你真正做了什么；猜中的那类猜测会保留，其余的放弃。 _可选: 上面的夜间想法._ [了解更多](foresight.md#guesses-checked) <!-- hub: foresight -->
- **你还没开口就准备好**: 当它的猜测足够常常应验后，早间简报会准备好你通常需要的东西（比如你下午出门时的天气），用一行话提供给你；猜测永远不会让它擅自行动。 _可选: 上面的习惯功能._ [了解更多](foresight.md#silent-until-they-prove-right)
- **某些早上的一个点子**: 一个它可以替你运行的任务、一个它可以接手的习惯、你两个项目之间的联系，都以提问的方式提出；你不同意，什么都不会开始。 _可选: 上面的习惯功能._ [了解更多](foresight.md#ideas) <!-- tools: foresight -->
- **你的画像**: 每周一次，它写下它眼中的你（你怎样工作、怎样做决定、眼下什么对你重要、你的作息）；你完整读过后决定采用或放弃，只有采用后它才会使用。 _可选: 上面的习惯功能._ [了解更多](foresight.md#the-portrait) <!-- tools: foresight -->
- **“你有多了解我？”**: 它告诉你最近的猜测有多少应验了。 _可选: 上面的习惯功能._ [了解更多](foresight.md#guesses-checked) <!-- tools: foresight -->
- **越来越少问你**: 当你几次同意同一件小事后（同一封邮件归到同一个文件夹、加个标记、在同一个列表里勾掉提醒），它会问一次：以后要不要由它自己来做；你也可以主动这样要求。只限可以撤销、不会向外发送任何东西的小事。 _可选: 打开此功能，邮件或 Apple 提醒事项，一个聊天渠道._ [了解更多](standing-approvals.md) <!-- tools: standing_approvals; hub: autonomy -->
- **随时收回**: 问一句“你不问我就做了哪些事？”，它会列出这些事以及各自执行过多少次；一句话，或在 App 里点一下，就能收回其中一项。 _可选: 上面的功能._ [了解更多](standing-approvals.md#how-a-rule-is-made) <!-- hub: autonomy -->
- **读到的内容仍需你点头**: 这样的许可只覆盖那个确切的文件夹或列表，别的都不算；邮件或网页想推动它做的事，仍然要等你决定。 _内置._ [了解更多](standing-approvals.md#where-a-rule-applies)
- **它对你的了解，一屏看完**: 在 App 里，逐行查看画像、它记住的事实和各自保存的日期、夜里准备保存的事实，以及它猜得有多准；点一下就能采用、改写或忘掉任意一行。 _可选: 记忆或上面的画像._ [了解更多](hub-api.md#21-portrait) <!-- hub: portrait -->
- **它的夜晚，在 App 里**: 昨晚和之前几晚的想法；告诉它某个想法或点子是否有用（这只会影响之后的夜晚），或把它变成你保存的提醒；它想保存的事实只有你点一下才会进入记忆，而且什么都不需要你回答。 _可选: 上面的夜间想法._ [了解更多](hub-api.md#22-dreams) <!-- hub: dreams -->
- **它学到的东西归你**: 保存在你自己电脑上的文件里，绝不用于训练 AI；画像由你阅读、采用或放弃，记忆是一个你可以编辑的文本文件。 _内置._ [了解更多](foresight.md)
- **它从不提起的话题**: 说出它必须避开的话题；夜间想法、点子、饮食建议和每一条回复都会避开它们，直到你自己提起。 _可选: 在夜间想法的设置中设定._ [了解更多](dreams.md#rules) <!-- hub: dreams -->

## 它会记住，而且你都看得到

<!-- category: memory -->

它记住你告诉它的事，留存你们过去的对话，并在说“不知道”之前先搜索你自己的笔记。它知道的一切都放在你能阅读和整理的文件里，在 App 中还会画成一张地图。

- **记住你告诉它的事**: “记住我姐姐的生日在五月”，就是一个纯文本文件里带日期的一行，你可以阅读、修改或清空；说“忘掉……”就会删掉。 _内置._ [了解更多](memory.md#facts-memorymd) <!-- tools: memory -->
- **只在一段时间内有效的事**: 这周来做客的人、一次旅行、一个临时地址：过了最后一天，它就不再使用这条信息。 _内置._ [了解更多](memory.md#facts-memorymd) <!-- tools: memory -->
- **没人能背着你塞东西给它**: 邮件或网页永远无法让它记住或忘掉什么；读过之后，它会给你看确切的文字并等你同意。密码和密钥一律拒绝。 _内置._ [了解更多](memory.md#facts-memorymd) <!-- tools: memory -->
- **它做成过的事是怎么做的**: 一项顺利完成的工作的步骤，下次直接找回，不用重新摸索。 _内置._ [了解更多](memory.md#procedures-proceduresmd) <!-- tools: procedures -->
- **过去的对话**: 一本记录你问了什么、它答了什么的日志，可以按天搜索和回看。 _内置._ [了解更多](memory.md#past-conversations) <!-- tools: past_conversations -->
- **你拒绝过的提醒**: 你不再想要的提醒会一直保持安静，直到你把它找回来。 _内置._ [了解更多](memory.md#alerts-you-turned-down) <!-- tools: turned_down -->
- **你自己的笔记**: 在说“不知道”之前，它按字词、按含义、按笔记之间的链接搜索你的笔记；含义在你自己的机器上计算，不向外发送任何东西。笔记连同历史保存在你的服务器上；Git 仓库可有可无。 _可选: 知识库，默认打开._ [了解更多](knowledge.md) <!-- tools: knowledge; hub: kb -->
- **它知道的一切，画成地图**: 你的笔记和它记住的关于你的事，在 App 里画成一张地图，每条笔记都有它的链接、相似笔记、图片和视频，还有列表和搜索。 _可选: 知识库._ [了解更多](hub.md#the-knowledge-base) <!-- hub: kb -->
- **它记住的事，按主题归档**: 每个事实、每个做法都成为地图上的一条笔记，放在一到三个主题下，与你自己的笔记并列。 _可选: 知识库，打开它时默认打开._ [了解更多](memory-notes.md) <!-- tools: memory_notes; hub: memory_notes -->
- **保留有用的图片**: 你在聊天中发送、以后还用得上的图片，每晚会配上说明存入你的笔记，其余的不保留；你开口时也可以立即保存。 _可选: 知识库，打开它时默认打开._ [了解更多](knowledge.md#pictures-you-send-the-assistant) <!-- hub: kb_pictures -->
- **从编程会话整理笔记**: 每天早上，服务器会读取你的电脑传来的会话（不限编程助手），把其中的决定、事实和经验存为笔记；已经自己写笔记的电脑会继续自己写。 _可选: 知识库和编程会话，打开它们时默认打开._ [了解更多](knowledge.md#notes-from-your-coding-sessions) <!-- hub: kb_session_notes -->
- **换个地方继续**: 说一声你会在另一个应用或电脑上继续，助手就会把进展、已做的决定和下一步存成一条笔记。 _可选: 知识库，打开它时默认打开._ [了解更多](knowledge.md#notes-you-ask-the-assistant-to-save) <!-- tools: save_note; hub: kb_save_notes -->
- **从对话整理笔记**: 每天早上，你前一天向助手决定或说明的事会成为一条笔记；闲聊不会留下任何内容。 _可选: 知识库，打开它时默认打开._ [了解更多](knowledge.md#notes-from-your-conversations-with-the-assistant) <!-- hub: kb_chat_notes -->
- **一个主题一条笔记**: 每晚把助手们就同一主题保存的笔记合并起来，绝不动你自己的，每次合并 30 天内都可撤销。 _可选: 知识库，打开它时默认打开._ [了解更多](knowledge.md#notes-on-the-same-subject-brought-together) <!-- hub: kb_merge_notes -->
- **工作和家庭分开**: 笔记按主题放进工作或个人空间，所以只要某一个空间的电脑，永远拿不到另一个空间的笔记。 _可选: 知识库和 App._ [了解更多](hub.md#pro-and-perso)
- **经验写进你的笔记**: 夜间复盘学到的东西变成知识库里的笔记。 _可选: 夜间复盘和整理附加组件._ [了解更多](review.md#lessons-for-your-knowledge-base-optional)
- **还有你的文档**: 你的网盘和你发给它的文件，都能按内容阅读和搜索（见「文件与网盘」）。 _可选: 一个网盘._ [了解更多](drives.md#search-inside-the-files)
- **保存在你选择的地方**: 记忆存放在你电脑上的文件里，或你自己的一个私有 GitHub 仓库中，一次一处改动，GitHub 宕机时有本地副本。 _可选: 该仓库的 GitHub 令牌._ [了解更多](memory.md#where-the-two-files-live-memory_store) <!-- tools: memory -->
- **加密的仓库**: 在用 git-crypt 加密的仓库中读写记忆、笔记和任务。 _可选: 该仓库的密钥._ [了解更多](memory.md#optional-a-repository-encrypted-with-git-crypt)

## 和它说话

<!-- category: talk -->

App 里的聊天、Siri、WhatsApp、Telegram、Home Assistant Assist、Google Home 和 Alexa，能听懂并用语音回复的语音消息，推送通知，早间简报，你自己的客户端。

- **用平常的话提问**: 问什么都行，还可以接着追问；回复写得适合朗读、作为通知显示或在聊天里阅读。 _内置._ [了解更多](setup.md#5-talking-to-it)
- **英语、法语、西班牙语和中文**: 助手用你的语言回答，App 以及它的代码自己写出的文字（通知、简报、按钮、安装页面）四种语言都支持。 _内置._ [了解更多](settings.md)
- **你能做什么？**: 它根据你打开的工具，列出它此刻真正能做的事，以及哪些会自动运行。 _内置._ [了解更多](setup.md#6-check-update-back-up) <!-- tools: capabilities -->
- **早间简报和晚间回顾**: 第一个约会和出发时间、等你回复的邮件、要审查的拉取请求、提醒、天气和适合户外的时段、夜里的想法；包含哪些部分由你挑选。 _内置._ [了解更多](tasks.md#the-briefing-and-the-recap-by-themselves)
- **Siri 和快捷指令**: 从 iPhone、HomePod、Mac 或 CarPlay 提问；每次回复后 Siri 会继续聆听，直到你说“不用了”，而且 Mac 会替你生成快捷指令。 _可选: 能从你的手机访问到助手._ [了解更多](siri-shortcut.md)
- **现成的快捷指令**: 关掉闹钟时播报简报，每个常问的问题一个快捷指令，“出门”检查。 _可选: Siri 快捷指令和一台用来生成它们的 Mac._ [了解更多](siri-shortcut.md#ready-made-shortcuts-macos)
- **Home Assistant Assist**: 通过语音卫星、Android 上的配套 App 和手表跟它说话。 _可选: Home Assistant._ [了解更多](integrations.md#home-assistant-assist)
- **在音箱上播报简报**: 一个 Home Assistant 自动化在任意音箱上播报简报：定时、闹钟响起时或有人回家时。 _可选: Home Assistant._ [了解更多](integrations.md#briefing-on-a-speaker-from-home-assistant)
- **Google Home 和 Alexa**: 通过 Home Assistant 的例程播报简报；自由提问需要你自己的技能。 _可选: Home Assistant 和一个例程._ [了解更多](integrations.md#google-home--google-assistant)
- **在 WhatsApp 里聊天**: 给它写消息、发文件和语音消息，点一下就能同意它的提议；它的简报和提醒也会发到这里，发在你的“给自己发消息”聊天里，或它自己的号码上。 _可选: 一个由你运行的 WAHA 网关（非官方 WhatsApp 客户端）._ [了解更多](chat.md#whatsapp) <!-- hub: whatsapp -->
- **在 Telegram 里聊天**: 和你自己的机器人进行同样的对话，可以一个人用，也可以多人用，每人各有自己的对话。 _可选: 一个 Telegram 机器人._ [了解更多](chat.md#telegram) <!-- hub: telegram -->
- **一点即同意**: 等你同意的事会以投票的形式出现，你勾选即可；回复“好”、“好，除了第 2 项”或在它的消息上点个赞也行。 _内置._ [了解更多](chat.md#what-works-the-same-in-both) <!-- tools: proposals -->
- **用选项来提问**: 需要你选择时，它会给出几个可以点选的答案，并留几秒让你改主意。 _可选: 一个聊天渠道._ [了解更多](chat.md#what-works-the-same-in-both) <!-- tools: proposals -->
- **干活时的进展**: 它会显示正在输入，在较长的请求中不时说一句简短的话，并在请求仍在进行时告诉你。 _可选: 一个聊天渠道._ [了解更多](chat.md#what-works-the-same-in-both)
- **听懂语音消息**: 用说的代替打字；你的声音在家里转成文字，绝不离开家。 _可选: 语音附加组件（本地 Whisper 模型）._ [了解更多](chat.md) <!-- hub: voice_messages -->
- **语音回复**: 发来一条语音消息，就收到一条语音回复。 _可选: 听懂语音消息和一个 ElevenLabs 密钥._ [了解更多](chat.md#voice-replies) <!-- hub: voice_replies -->
- **你的其他 WhatsApp 聊天**: 按需阅读你列出的聊天（家庭群、俱乐部），并在你要求时标为已读。 _可选: 上面的 WhatsApp 聊天._ [了解更多](chat.md) <!-- tools: whatsapp_chats -->
- **重启后聊天还在**: 一个聊天的对话、等你同意的事和你们交换的文件在重启后依然保留，之后才会被忘掉。 _内置._ [了解更多](memory.md#a-chat-across-restarts)
- **回复发到你的聊天里**: 用语音问的问题或一次简报，也可以发到你的聊天里，方便稍后用文字回复。 _可选: 一个聊天渠道._ [了解更多](chat.md#what-works-the-same-in-both)
- **主要聊天**: 它主动给你写消息、提出自己问题的地方：App、WhatsApp 或 Telegram，愿意的话可以同时用几个，在 App 的设置里选择；同一个问题在各处都会提出，但只需回答一次，以你最先回答的地方为准。 _可选: 两个或更多聊天渠道._ [了解更多](chat.md#main-chats)
- **推送通知**: 简报、任务报告和提醒，发到任意手机或电脑上。 _可选: 一个 ntfy 主题._ [了解更多](integrations.md#phone-and-desktop-notifications-ntfy) <!-- hub: ntfy -->
- **你自己的程序**: 一个网址，脚本、Home Assistant 或定时器都可以调用它来提问、获取简报、发送文件或取回最新报告。 _内置 (一个 HTTP API)._ [了解更多](integrations.md)
- **在 App 里聊天**: 直接在 Lineup App 里给助手写消息或跟它说话，在 iPhone、Mac 或网页上都行，不需要聊天软件；它的提议以卡片形式出现，由你勾选，只有你点一下才算同意；点顶部它的名字会打开它的卡片：它知道什么、会自己做什么，有事等你时还会出现一个小圆点。 _可选: 已连接的 Lineup App（连接后默认打开）._ [了解更多](chat.md#the-lineup-app) <!-- hub: chat -->

## Lineup App

<!-- category: app -->

iPhone、iPad 和 Mac 版已上架 App Store，网页版也可以用：「今天」和它唯一的「需要你处理」收件箱、提醒、交接、助手的任务、工作和个人空间、小组件、实时活动、快捷指令、搜索、通知、无需服务器的演示，支持英语、法语、西班牙语和简体中文。

- **上架 App Store**: 适用于 iPhone、iPad 和 Mac 的 Lineup，免费，支持英语、法语、西班牙语和简体中文；它只和你自己的服务器通信，从不连到我们这里。 _可选: 一台属于你的 Lineup 服务器用来配对，或者使用演示模式._ [了解更多](../README.md#the-native-lineup-app)
- **连接 App**: 点助手发给你的链接、输入一个代码或扫描二维码；每部手机或电脑都有自己的密钥，你随时可以收回。 _可选: 打开 hub，助手可以通过 HTTPS 访问._ [了解更多](hub.md#pairing-the-first-device) <!-- tools: hub_pairing -->
- **你的设备**: 哪台设备配对了哪台，从已配对的设备再配对另一台设备，撤销一台设备时连同它配对过的设备一起撤销。 _可选: hub._ [了解更多](hub.md#pairing-the-first-device)
- **今天**: 一屏看清此刻重要的事，各部分可以重新排序，还有一句话总结这一天。 _可选: hub._ [了解更多](hub.md#today-the-overview)
- **唯一的「需要你处理」收件箱**: 所有等你处理的事都在「今天」的同一个列表里：编程会话提出的问题、等你批准的部署、要审查的拉取请求、失败的运行、到期的提醒。在手机上打开过，在 Mac 上也算已读；可以把某个仓库或某台电脑设为静音，并选择哪些提醒带声音。 _可选: hub._ [了解更多](hub.md#today-the-overview)
- **说实话的角标**: App 图标上的数字只计算「需要你处理」里你还没打开的内容，只要你在任何地方打开一项，所有设备上的数字都会随之减少。 _可选: 原生 App 和通知._ [了解更多](hub.md#today-the-overview)
- **每种状态，同一个样子**: 会话、拉取请求、运行和「今天」使用同样的五种状态（进行中、需要你处理、已完成、失败、空闲），每种都有自己的符号和文字，绝不只靠颜色区分；推送标题以它所打开那一行的同一个词开头。 _可选: Lineup App._
- **一点就有反应**: 开关、回复或批准在你点下的那一刻就显示为完成，如果服务器拒绝，就会恢复原样并说明原因；无法撤销的操作会先问你。 _可选: 原生 App._
- **工作和个人空间**: 按你设定的规则把工作和家庭分开；专注模式过滤器只显示其中一个。 _可选: hub._ [了解更多](hub.md#pro-and-perso)
- **机密工作不上锁屏**: 写下你工作中的主机、仓库和电脑；凡是提到其中之一的拉取请求、运行、笔记或回复都属于“工作”，其内容绝不会出现在通知里。 _可选: hub._ [了解更多](hub.md#pro-and-perso)
- **App 里的提醒**: 添加、编辑、推迟、完成、恢复和删除，绝不会覆盖在电脑上做的修改。 _可选: 一个笔记仓库._ [了解更多](hub.md#the-notes) <!-- hub: reminders -->
- **App 里的交接笔记**: 撰写、编辑、回复、关闭和恢复；一次运行带着问题回来时，可以直接在手机上回答；打开的笔记可以用你选择的编程智能体（Claude Code、Codex、Gemini CLI……）启动为会话。 _可选: 一个笔记仓库._ [了解更多](hub.md#the-notes) <!-- hub: handoffs -->
- **助手的任务**: 它将要运行的任务，可以跳过、取消，或在“工作”和“个人”之间移动；你其他助手的任务也列在旁边。 _可选: 一个笔记仓库._ [了解更多](hub.md#the-notes) <!-- hub: tasks -->
- **向助手提出请求**: 在 App 里把事情交给助手；它会在你的聊天里回答。 _可选: hub 和一个聊天渠道._ [了解更多](hub.md#handing-things-to-the-assistant) <!-- hub: requests -->
- **交给一个编程任务**: 一条交接笔记、一个拉取请求、一次失败的运行或一个会话，变成一个任务的说明（修复、审查、诊断、继续），任务的回答回到笔记下面。 _可选: hub 和编程任务._ [了解更多](hub.md#handing-things-to-the-assistant) <!-- hub: jobs -->
- **助手的开关**: 等待中的跟进、哨兵的规则和它认识的设备、你的长期许可，都可以在 App 里查看和设置。 _可选: hub 和这些功能._ [了解更多](hub.md#the-agents-own-switches)
- **通知**: 有事需要你时推送，并附带操作（完成、稍后提醒、合并、回复）；类别、角标和隐藏标题由每台设备自己选择。 _可选: hub；推送通过已发布 App 的免费中继，或你自己的 Apple 密钥发送._ [了解更多](hub.md#push-notifications) <!-- hub: push -->
- **使用情况汇总**: 在「设置」中查看你最常用和最少用的界面与操作、哪些加载很慢，以及通知是否把你带到了对应界面。只记录名称、次数和时长，绝不记录消息、邮件或代码的文字；只保存在你自己的服务器上，90 天后（或你选定的时间）删除，关闭后不再发送任何数据。 _内置 (默认开启，可在 App 中关闭)._ [了解更多](usage-analytics.md) <!-- hub: usage_analytics -->
- **小组件、控制项和实时活动**: 需要你处理的事、提醒、饮食和训练显示在主屏幕和锁定屏幕上；训练和计时器显示在灵动岛里。 _可选: 原生 App._ [了解更多](hub.md)
- **用 Siri “问 Lineup”**: 说“嘿 Siri，问 Lineup”，然后说出你的请求：Siri 读出回复，对话也会出现在 App 的聊天里，不需要自己做快捷指令；它的提议绝不会通过语音被批准。 _可选: 原生 App 和 App 里的聊天._ [了解更多](siri-shortcut.md)
- **快捷指令、聚焦搜索和快捷操作**: 从 Siri、聚焦搜索或主屏幕完成或推迟提醒、记录一餐、开始训练或计时。 _可选: 原生 App._ [了解更多](hub.md)
- **搜索和 Mac 命令面板**: 一次搜索覆盖 hub 提供的一切；在 Mac 上还有命令面板、菜单栏图标和全局快捷键。在会话中，可用按键切换会话、跳到消息框、立即发送、拒绝当前请求、打开允许它的确认框（按键绝不会自行允许）并打开更改，帮助面板（⌘/ 或 Ctrl /）列出全部按键，适用于 Mac、网页和带键盘的 iPad。 _可选: 原生 App._ [了解更多](hub.md)
- **App 内的帮助**: 用一句话说明每个位置的用途、如何连接电脑、快捷键和本指南，在「设置」中以及网页版的快捷键旁。 _内置._ [了解更多](hub.md)
- **工作空间锁**: 工作空间由面容 ID 或触控 ID 保护。 _可选: 原生 App._ [了解更多](hub.md#pro-and-perso)
- **在卡片上证明是你**: 开门、解锁汽车或申请转账会在聊天中各自的卡片上等待，卡片写明将要执行的操作；你在卡片上用验证码批准，或在已开启的设备上用面容 ID 或触控 ID 批准，助手永远看不到验证码。 _可选: Lineup App 和设置好的开锁码；面容 ID 和触控 ID 需要原生 App._ [了解更多](home-devices.md#unlock-codes) <!-- tools: unlock_codes; hub: chat -->
- **离线也能用**: 没有网络时写下的内容会在发件箱里等待，hub 一有回应就发出；数据页面显示每个来源有多新。 _可选: 原生 App._ [了解更多](hub.md)
- **浅色、深色和你喜欢的密度**: 跟随系统外观或自己选择，在 Mac 上列表更紧凑。 _可选: 原生 App._ [了解更多](hub.md)
- **不用 hub 也能试**: 基于示例数据的演示，展示所有功能，不需要服务器。 _可选: 原生 App._ [了解更多](../README.md#the-native-lineup-app)
- **网页版 Lineup**: 同样的界面在浏览器里打开，可以安装成网页 App，由你的助手提供。 _可选: hub，HTTPS._ [了解更多](lineup-web.md)
- **在 App 里打开的链接**: 助手发来的链接会打开正确的界面：App Store 版通过 lineup-agent.tech，你自己签名的版本则通过你自己的域名。 _可选: hub._ [了解更多](hub.md#universal-links)
- **在 App 里开关功能**: 「设置 › 功能」按类别列出服务器能做的一切，并可搜索；它可以为所有设备打开或关闭任意功能，数据会保留，还能直接配置：在「配置」面板中填写密钥、令牌或地址，保存前先测试，机密只保存在服务器上。 _可选: hub._ [了解更多](hub.md#turning-features-off-and-on-from-the-app)

## 邮件与日历

<!-- category: mail -->

任意 IMAP 邮箱的阅读、搜索、起草和归档，草稿只在你点一下后才发送，CalDAV 日历，生日，跟进，包裹，何时出发。

- **阅读和搜索邮件**: 最近的邮件、搜索、整封邮件、多个账号；文件夹以只读方式打开，不会把任何邮件标为已读。 _可选: 一个 IMAP 邮箱和一个 App 专用密码._ [了解更多](mail-calendar.md#mail) <!-- tools: mail -->
- **草稿、标记和归档**: 撰写和编辑邮件草稿、加标记、新建文件夹、移动邮件，甚至移到另一个账号；它从不删除邮件，也从不自己发送邮件。 _可选: 为该邮箱打开写入权限._ [了解更多](mail-calendar.md#mail) <!-- tools: mail -->
- **照你平时给这个人写信的方式来写**: 写草稿之前，它会看你最近发给对方的邮件（称呼、问候、落款、长短、语言），并用同样的方式来写；对新联系人保持中性礼貌，你的要求始终优先，也不保存任何人的画像。 _可选: 为该邮箱打开写入权限._ [了解更多](mail-calendar.md#how-it-writes-to-each-person) <!-- tools: writing_style -->
- **你点了才发，绝不自作主张**: 让它发一封邮件，它会把草稿完整地给你看（发件人、收件人、抄送、密送、主题、正文、附件）；只有你在那封邮件上点「发送」它才会发出，一封邮件点一次，并留几秒让你取消；你点过之后草稿若被改动就不会发送，每小时有数量上限，每次发送都会列在 App 里。绝不依据长期许可，也绝不凭一句口头的“好”。 _可选: 为该邮箱打开发送功能，以及它的 SMTP 服务器._ [了解更多](mail-calendar.md#sending-an-email) <!-- tools: mail_send; hub: mail_send -->
- **各家邮箱的小怪癖**: Gmail 的标签和「所有邮件」、六种语言的文件夹名称、自动找到的特殊文件夹。 _可选: 一个 IMAP 邮箱._ [了解更多](mail-calendar.md#what-differs-between-providers-and-how-it-is-handled) <!-- tools: mail -->
- **跟进**: 你发出的邮件没人回复时，它会在聊天里问你，并在你点一下后起草提醒邮件。 _可选: 一个有写入权限的邮箱和一个聊天渠道._ [了解更多](mail-calendar.md#follow-ups) <!-- hub: followups -->
- **新邮件一到就知道**: 邮件一到，你的邮件服务器就会通知它，只有重要的事会在一分钟内告诉你；它建议的任何事都等你同意，没有重要的事就什么都不说。 _可选: 一个邮箱，以及一个聊天渠道或 ntfy（默认打开）._ [了解更多](mail-calendar.md#new-mail-as-it-arrives) <!-- hub: mail_realtime -->
- **文件夹建议**: 你阅读一封邮件时，它会建议你平时存放这位发件人邮件的文件夹，或在类似文件夹旁新建一个；只有你点一下才会移动，你忽略过的发件人一个月内不再打扰。 _可选: 一个有写入权限的邮箱（默认打开）._ [了解更多](mail-calendar.md#folder-suggestions) <!-- hub: mail_folders -->
- **它自己对你的邮件做了什么**: 「邮件」页面列出你的归档和标记规则（“Sam 的邮件归到 Tenants/Sam”），可以暂停或删除规则，并显示它们最近 30 天做了什么，附带「撤销」；同一个发件人你两次接受同一个文件夹，它就会提议为这位发件人设一条规则。 _可选: 长期许可和一个有写入权限的邮箱._ [了解更多](standing-approvals.md#the-mails-screen) <!-- hub: mail_automations -->
- **日历**: 跨多个日历查看你的一天和一周，你允许时还能新建日程。 _可选: 一个 CalDAV 日历（iCloud、Fastmail、Nextcloud……）._ [了解更多](mail-calendar.md#calendar) <!-- tools: calendar -->
- **所有账号，一个列表**: 「账号」页面可以添加 iCloud、Google、Outlook / Microsoft 365、Fastmail 或任何 IMAP 服务，勾选要用的内容（邮件、日历、生日），暂停或移除某个账号，无需重启；Google 和 Microsoft 通过 OAuth 登录，Gmail 和 Outlook 邮件通过 XOAUTH2。目前只用录制的应答测试过，Google 对 Google 日历访问权限的验证仍在进行中。 _可选: hub，使用 Google 或 Microsoft 时还需要服务器所有者的 OAuth 客户端._ [了解更多](accounts.md) <!-- tools: calendar_google, calendar_microsoft ; hub: accounts -->
- **联系人的生日**: 生日出现在日程和简报里。 _可选: CardDAV 联系人，使用同一个登录._ [了解更多](mail-calendar.md#contacts-birthdays) <!-- tools: contacts -->
- **何时出发**: 根据 OpenStreetMap 算出到约会地点的车程，以及留出余量后该几点出发。 _内置._ [了解更多](mail-calendar.md) <!-- tools: travel -->
- **包裹**: 从发货邮件中记下快递，一直列到送达为止。 _可选: 一个邮箱._ [了解更多](mail-calendar.md) <!-- tools: deliveries -->
- **已经做过了？**: 在提议写入任何东西之前，它先看看你已经做了什么：任何日历里已有的约会、已发送或已起草的邮件、已有的提醒、已归档的文档。 _内置._ [了解更多](mail-calendar.md#what-you-already-did) <!-- tools: likeness -->

## 文件与网盘

<!-- category: files -->

通过 rclone 连接 Google Drive、iCloud Drive、OneDrive、Dropbox、你的 NAS、S3 等众多服务，可按名称和内容搜索；生成 PDF、填写表格、绘图和生成图片。

- **Google Drive 和 Google 相册**: 浏览、搜索、阅读和整理你的 Drive；Google 相册用于你添加的内容。 _可选: 在浏览器里登录一次._ [了解更多](drives.md#which-services) <!-- tools: drives; hub: drives -->
- **iCloud Drive**: 在 Apple 的网盘上做同样的事，Apple 要求时可在聊天中续期登录，或用一条命令完成。 _可选: 你的 Apple 账号密码和一次验证码._ [了解更多](drives.md#password-and-code-icloud-drive) <!-- tools: drives -->
- **OneDrive 和 SharePoint**: 个人版、企业版和 SharePoint 文档库。 _可选: 在浏览器里登录一次._ [了解更多](drives.md#which-services) <!-- tools: drives -->
- **Dropbox、Box、MEGA、pCloud、Proton Drive 等**: Yandex Disk、Jottacloud、HiDrive、Koofr、Zoho WorkDrive、put.io 以及 rclone 支持的其他服务。 _可选: 登录该服务._ [了解更多](drives.md#which-services) <!-- tools: drives -->
- **你的 NAS 或你自己的服务器**: 家中 NAS 的共享文件夹、Nextcloud、ownCloud、Seafile。 _可选: 它的地址，以及密码或密钥（WebDAV、SMB、SFTP 或 FTP）._ [了解更多](drives.md#password-or-key) <!-- tools: drives -->
- **对象存储**: Amazon S3 及兼容服务（Cloudflare R2、MinIO、Wasabi、Scaleway、DigitalOcean Spaces）、Backblaze B2、Google Cloud Storage、Azure Blob Storage。 _可选: 一个访问密钥._ [了解更多](drives.md#which-services) <!-- tools: drives -->
- **按名称和内容搜索**: 按名称或文件里的文字找到文件，索引保持最新；最近改了什么；文件夹有多大。 _可选: 一个网盘._ [了解更多](drives.md#search-inside-the-files) <!-- tools: drives -->
- **读懂扫描件**: 网盘里扫描的信件或账单由 AI 读取，每小时几份，这样你可以按内容找到它。 _可选: 一个网盘和 Anthropic 的 API._ [了解更多](drives.md#search-inside-the-files)
- **读取和整理，绝不覆盖**: 读取、复制、移动文件，重命名后放进它新建的文件夹；任何东西都不会被替换。 _可选: 一个网盘._ [了解更多](drives.md#what-the-agent-does) <!-- tools: drives -->
- **删除前留一份安全副本**: 删除必须由你亲自发消息要求，并会保留副本 30 天，你可以查看、恢复或清空。 _可选: 一个网盘._ [了解更多](drives.md#what-the-agent-does) <!-- tools: drive_trash -->
- **只开放你共享的文件夹**: 网盘可以只限部分文件夹、与另一个网盘合并、加密或设为只读。 _可选: 一个网盘._ [了解更多](drives.md#sharing-only-some-folders-and-other-wrappers)
- **邮件和网盘联动**: 把网盘里的文件附到邮件草稿上，把邮件里的文档存进网盘。 _可选: 一个网盘和一个有写入权限的邮箱._ [了解更多](drives.md#what-the-agent-does) <!-- tools: drives -->
- **你发来的文件**: 在对话中读取 PDF、照片、文本、Word、Excel、PowerPoint、OpenDocument 和 iWork 文件。 _内置._ [了解更多](documents.md)
- **生成 PDF**: 把一封信、一份摘要或一张表格做成 PDF 交给你，并保存下来方便再次发送。 _内置 (使用 Docker 时)._ [了解更多](documents.md) <!-- tools: documents -->
- **填写表格、抽取页面、合并 PDF**: 填写 PDF 表格、抽出页面、把几份 PDF 合成一份。 _内置 (使用 Docker 时)._ [了解更多](documents.md#pages) <!-- tools: pdf_forms, pdf_pages -->
- **多份文档打包成 zip**: 把对话里的文件和网盘里的整个文件夹打包成一个 zip，用来发送、附到邮件上或归档。 _内置._ [了解更多](documents.md#zip-files) <!-- tools: archives -->
- **图表、绘图和动画**: 画出平面图或示意图，把动画做成视频或 GIF。 _内置 (使用 Docker 时)._ [了解更多](documents.md) <!-- tools: illustrations -->
- **为你生成图片和短片**: 由 AI 根据你的描述绘制。 _可选: 一个 Google 或 OpenAI 密钥，或用 ChatGPT 订阅生成图片._ [了解更多](documents.md) <!-- tools: generation; hub: pictures -->
- **算数和做表**: 计算在 AI 提供商的封闭沙箱里进行，绝不在你的电脑上运行。 _可选: Anthropic 的 API._ [了解更多](documents.md) <!-- tools: code_runner -->

## 家居与设备

<!-- category: home -->

两种方式，可单独使用也可一起用：Hue、Nuki、Netatmo、PetKit、Devialet、Google TV、Apple TV、Aqara 和 RTSP 摄像头、你的路由器，每样都可直接控制，无需安装网关；或者你的 Home Assistant 所控制的一切；出门时检查一遍，还有一个只提醒、从不动手的哨兵。

- **Philips Hue**: 灯光和场景，无需 Home Assistant。 _可选: 一个 Hue 桥接器._ [了解更多](home-devices.md#philips-hue) <!-- tools: hue; hub: home_devices -->
- **Devialet 音箱**: 音量、播放、暂停、下一首、选择输入源、正在播放什么。 _可选: 一台 Devialet Phantom._ [了解更多](home-devices.md#devialet-phantom) <!-- tools: devialet; hub: home_devices -->
- **Google TV 和 Android TV**: 开机、关机、应用、直播频道，还能在屏幕上找到并“播放那部剧的最新一集”。 _可选: 一台 Google TV 或 Android TV 设备，配对一次._ [了解更多](home-devices.md#google-tv--android-tv) <!-- tools: android_tv, tv_navigator, adb; hub: home_devices -->
- **Apple TV 和 HomePod**: 正在播放什么、播放、暂停、音量。 _可选: 一台 Apple TV 或 HomePod，配对一次._ [了解更多](home-devices.md#apple-tv-and-homepods) <!-- tools: apple_media; hub: home_devices -->
- **智能门锁**: Nuki 门锁的状态和记录，按要求上锁。 _可选: 一把 Nuki 门锁._ [了解更多](home-devices.md#nuki-smart-lock) <!-- tools: nuki; hub: home_devices -->
- **开门要凭证明**: 你的身份验证器 App 上的六位数字，或秘密短语中的几个字母，绝不凭模型一句话。 _可选: 一把门锁和设置好的开锁码._ [了解更多](home-devices.md#unlock-codes) <!-- tools: unlock_codes -->
- **Netatmo**: 摄像头的状态以及它们在家认出的人、气象站和温控器的读数；只有你同意才会关闭监控。 _可选: 一个 Netatmo 账号._ [了解更多](home-devices.md#netatmo-cameras-weather-station-thermostat) <!-- tools: netatmo; hub: home_devices -->
- **摄像头现拍一张**: 问“花园里怎么样？”，就会得到一张新照片和一句描述。 _可选: 一台 Netatmo 摄像头，或几乎任何安防摄像头（RTSP）._ [了解更多](home-devices.md#cameras) <!-- tools: cameras; hub: cameras -->
- **唤醒并转动 Aqara 摄像头**: 为拍照唤醒它，转向你要看的方向，再让它休眠。 _可选: 一台 Aqara 摄像头（非官方 API）._ [了解更多](home-devices.md#an-aqara-camera-woken-and-turned-unofficial) <!-- tools: aqara -->
- **保存摄像头事件**: 摄像头为某个事件拍下的照片或短视频，保存下来并发给你。 _可选: Netatmo 摄像头._ [了解更多](home-devices.md#cameras) <!-- tools: cameras -->
- **宠物喂食器和猫砂盆**: 它们的状态，立即喂一顿，立即清理，以及猫粮或猫砂快用完时的推送。 _可选: PetKit 设备._ [了解更多](home-devices.md#petkit-feeder-and-litter-box) <!-- tools: petkit; hub: home_devices -->
- **谁在家**: 你网络上的设备以及谁的手机在家，只读。 _可选: 一台受支持的路由器（目前为 Orange Livebox）._ [了解更多](home-devices.md#router) <!-- tools: router, livebox; hub: router -->
- **Home Assistant，另一种方式**: 你的 Home Assistant 控制的一切，通过它的服务查找、读取和控制，代替直接控制的设备或与之并用（每台设备只归其中一种方式）；门锁、警报和卷帘需要你在之后的一条消息里同意。目前只用模拟的 Home Assistant 测试过。 _可选: Home Assistant._ [了解更多](home-devices.md#2-home-assistant) <!-- tools: home_assistant; hub: home_assistant -->
- **在哪儿都能连到家里**: 即使 Lineup 运行在很远的服务器上，也能通过家里的 Tailscale 子网路由器（一台 Apple TV、一台树莓派）连到你家的设备。 _可选: Tailscale 或 VPN._ [了解更多](home-devices.md#reaching-the-home-network) <!-- tools: tunnel -->
- **出门**: 出门时还没锁的、还开着的或还在播放的东西，你同意后就处理好；你最近让它打开的灯（为了猫，或者让家里看起来有人）则保持不动。 _可选: 上面的某个设备或 Home Assistant，以及一个手机自动化._ [了解更多](home-devices.md#leaving-home) <!-- hub: departure_check -->
- **出门，自动检查**: 当 App 离开你家的区域，或你的手机断开家里的 Wi-Fi 时，做同样的检查。 _可选: 位置功能或路由器._ [了解更多](home-devices.md#leaving-home) <!-- hub: leaving_home, leaving_home_wifi -->
- **哨兵**: 网络上出现新设备、你不在家时有动静（附照片和一句描述）、电池电量低、设备离线；它只提醒，从不动手。 _可选: 打开此功能，一台路由器、Netatmo 或 Nuki，以及聊天或推送；不在家时的动静提醒还需要 Lineup 的位置、Wi-Fi 离家监测或 Home Assistant 的在家状态._ [了解更多](home-devices.md#the-sentinel) <!-- hub: sentinel -->
- **在聊天里管哨兵**: 问“哨兵在看着什么？”，关闭或打开一条规则，把某台设备标为已知。 _可选: 哨兵._ [了解更多](home-devices.md#the-sentinel)

## 汽车

<!-- category: car -->

它的状态和位置，你同意后上锁或预热，只凭证明才能解锁，还会告诉你哪里没关（目前支持奥迪）。

- **汽车状态**: 是否上锁、车门车窗、油量或电量、续航、里程、保养时间；过时的报告会如实说明，也可以唤醒汽车获取新报告。 _可选: 一辆受支持的汽车（目前为奥迪，通过非官方 API）._ [了解更多](home-devices.md#car) <!-- tools: car, audi; hub: car -->
- **停在哪里**: 汽车最后的位置。 _可选: 一辆受支持的汽车._ [了解更多](home-devices.md#car) <!-- tools: car -->
- **上锁和预热**: 给车上锁，出发前先把车热好。 _可选: 一辆受支持的汽车及其 PIN 码._ [了解更多](home-devices.md#car) <!-- tools: car -->
- **凭证明解锁**: 只有身份验证器 App 上的代码或秘密短语中的几个字母才能打开车门。 _可选: 一辆受支持的汽车和开锁码._ [了解更多](home-devices.md#car) <!-- tools: car, unlock_codes -->
- **下车离开**: 当你的手机与汽车断开时，告诉你还有什么没锁或没关，而且不会把切换到 CarPlay 误当成离开。 _可选: 一辆受支持的汽车和手机自动化._ [了解更多](siri-shortcut.md#leaving-the-car)

## 地点与出行

<!-- category: places -->

你在哪儿、去过哪儿，到达或离开时的任务，路上要多久，会搬家的「家」，查找。

- **我在哪儿？**: 你的位置，“我的手机在哪儿？”，需要街道名称时用文字告诉你。 _可选: 位置功能和你手机上的 Lineup._ [了解更多](location.md) <!-- tools: location, place_names; hub: location, place_names -->
- **我去过哪儿？**: 你选择的日子会记录为停留和移动，开启定期追踪后短途行程也会记录；问“我昨天下午 3 点左右在哪儿？”，App 里由面容 ID 保护，网页上由通行密钥保护。 _可选: 位置功能._ [了解更多](location.md) <!-- tools: location -->
- **手机丢了**: 开启定期追踪后，手机连续几个小时没有动静时，助手会告诉你它最后的位置和电量。 _可选: 位置功能和你手机上的 Lineup._ [了解更多](location.md#a-lost-phone)
- **地点和到达时的任务**: 你的地点（家、当季的去处、你命名的地方），以及到达或离开时运行的任务。 _可选: 位置功能，以及保存在 GitHub 中的任务，以便在 App 里编辑._ [了解更多](location.md#tasks-on-arrival-or-departure)
- **路上要多久**: 根据 OpenStreetMap 算出从家开车要多久，无需账号。 _内置._ [了解更多](mail-calendar.md) <!-- tools: travel -->
- **会搬家的「家」**: 你接下来的住处和日期；天气、活动和提醒都会跟着你走。 _可选: 在设置中填写接下来的住处._ [了解更多](outdoor.md#ridexp-optional)
- **查找**: 你的设备，以及在你要求时你家人的设备，附地图链接；让丢失的设备播放声音；保持登录状态。 _可选: 一个 iCloud 登录._ [了解更多](apple.md) <!-- tools: find_my; hub: icloud -->

## 天气与户外

<!-- category: outdoors -->

任何地方的天气、每个地点的风况、每片海滩的浪况、适合骑行或徒步的干爽时段、实时测得的风、潮汐，好时段快来时还会发消息告诉你。

- **天气**: 家里或任何地方，今天和接下来几天，来自 Open-Meteo，无需密钥；出门在外时，还会加上你所在的地方。 _内置._ [了解更多](outdoor.md) <!-- tools: weather, whereabouts -->
- **按地点看风上运动**: 水翼板、风筝冲浪、帆板和帆船，每个地点、每个小时的风况。 _可选: 你的地点._ [了解更多](outdoor.md#activities) <!-- tools: weather, outdoor; hub: outdoor -->
- **按海滩看冲浪**: 每片海滩的浪高、周期和风，以及潮汐。 _可选: 你的海滩._ [了解更多](outdoor.md#spots) <!-- tools: surf; hub: outdoor -->
- **陆地和山地**: 适合骑行、跑步、徒步、攀岩或高尔夫的干爽时段；滑雪看雪况和紫外线。 _可选: 你的活动._ [了解更多](outdoor.md#activities) <!-- tools: outdoor; hub: outdoor -->
- **当季的地点**: 某个地点只在它的季节月份里关注。 _可选: 你的地点._ [了解更多](outdoor.md#spots)
- **实时测得的风**: Pioupiou 测风站、全球机场报告、法国的官方气象站。 _可选: 一个地点，以及 Météo-France 的免费 ID._ [了解更多](outdoor.md#wind-measured-now) <!-- tools: live_wind -->
- **好时段提醒**: 你喜欢的条件快要到来时发一条消息，每天最多一次，并遵守免打扰时段。 _可选: 一个聊天渠道或推送._ [了解更多](outdoor.md#alerts)
- **“真刮起风来再告诉我”**: 每十分钟检查一次测得的风，直到真的起风。 _可选: 一个实测风速来源，以及一个聊天渠道或推送._ [了解更多](outdoor.md#alerts)
- **RideXP 预报和潮汐**: 用 RideXP 代替 Open-Meteo，获取各地点的风、浪和港口潮汐表。 _可选: 在设置中打开._ [了解更多](outdoor.md#ridexp-optional) <!-- tools: ridexp -->

## 饮食与健康

<!-- category: health -->

拍张照片就能记的饮食日志、训练计划和训练播放器、带计时器的食谱、Withings 的体重、睡眠、心脏和运动数据，全部保存在你的服务器上。

- **饮食日志**: 用一张照片或几个字记下一餐，或在聊天里说一下，由模型估算，显示当天合计与你的目标对比，并对营养均衡说一句话。 _可选: 在「功能」中打开（默认关闭），以及一个能看懂图片的模型._ [了解更多](meals.md) <!-- tools: meals; hub: meals -->
- **你的健康资料**: 体重、身高、日常活动量和目标，以及你每天想达到的热量和蛋白质，可以自己填写，也可以据此获得建议；饮食日志会与你自己的数值对比。 _内置 (App 的「健康」部分)._ [了解更多](health-profile.md)
- **可以修改的估算**: 以你自己的数字为准；可以重新要一次估算或建议，建议可能会推荐你的某个食谱。 _可选: 饮食功能._ [了解更多](meals.md#estimates-and-advice) <!-- tools: meals -->
- **把食谱记成一餐**: 点一下就记下你吃了某个食谱的几份，根据食材估算。 _可选: 饮食和指南功能._ [了解更多](meals.md)
- **当天估算完成时推送**: 热量、蛋白质和建议的标题，发到想接收的设备上。 _可选: 饮食功能和通知._ [了解更多](meals.md#estimates-and-advice)
- **训练计划**: 助手编写的训练计划，在 App 里跟着做；它会回看你的训练，让下一次循序渐进。 _可选: 指南功能._ [了解更多](guides.md) <!-- tools: guides; hub: guides -->
- **训练播放器和回顾**: 训练按动作逐个播放，然后逐轮记录完成了什么、感觉如何；按天和按周查看历史。 _可选: 指南功能._ [了解更多](guides.md#workout-history)
- **在聊天里报训练**: 说一句“我 7 点做了 A 训练，全部轮次”就会记下，绝不重复记录。 _可选: 指南功能._ [了解更多](guides.md#what-the-assistant-does-with-it) <!-- tools: guides -->
- **食谱和分步指南**: 先勾选食材，再一步一步配合计时器操作；可以在 App 里编辑，删除的指南 30 天内可以恢复。 _可选: 指南功能._ [了解更多](guides.md#kinds-of-guides) <!-- tools: guides -->
- **计时器**: 可以同时开几个，常用时长一点即用，显示在 App、灵动岛和实时活动栏里。 _可选: 指南功能._ [了解更多](guides.md#kinds-of-guides)
- **动作图片**: 每个动作的照片，来自公共领域图库。 _可选: 打开动作照片._ [了解更多](documents.md) <!-- tools: illustrations -->
- **本周运动**: Withings 的活动和 App 里记录的训练合并在一起，按天、按运动类型显示合计。 _可选: Withings 或指南功能._ [了解更多](health.md#workouts) <!-- tools: workouts; hub: workouts -->
- **目标和活动视图**: 几个长期目标（训练次数、步数、活动分钟数、你选定的体重），每个都有一个进度环，本周各天一目了然；只有落后或达成时，简报才会提一句。 _可选: 在「功能」中打开（只有已有运动数据时才默认打开）；训练、Withings 或饮食日志用来衡量._ [了解更多](goals.md) <!-- tools: goals; hub: goals -->
- **Apple 健康**: 来自你 iPhone 或 iPad 的步数、体能训练、睡眠、心率、静息心率、心率变异性、体重和活动能量，在后台只发送到你的服务器，按你允许的类型逐项发送，并与 Withings 合并，不会把一次散步算两遍。 _可选: 在「功能」中打开；iPhone 或 iPad 上的 Lineup App._ [了解更多](apple-health.md) <!-- hub: apple_health -->
- **体重、睡眠和活动**: 称重、步数、睡眠及其变化，只在你问起时才说。 _可选: Withings 设备或 Apple 健康._ [了解更多](health.md) <!-- tools: withings, withings_health -->
- **项目**: 把任何长期的事（假期、一条路线、酒店、搬家）规划成带日期的步骤，由助手起草、你来确认，每一步都是一个提醒，到了那一步它还会搭把手；它从不预订或付款。你的目标也会显示在这里。 _可选: 在「功能」中打开；一个用于提醒的笔记仓库._ [了解更多](projects.md) <!-- tools: projects; hub: projects -->
- **心脏和其他指标**: 心率、血压、血氧、体温、最大摄氧量、心电图和房颤结果、血管年龄。 _可选: 能测量这些指标的 Withings 设备._ [了解更多](health.md) <!-- tools: withings_health -->
- **在手机上重新连接 Withings**: 一个一次性链接直达 Withings 登录页，不需要电脑。 _可选: Withings，助手可以通过 HTTPS 访问._ [了解更多](health.md#reconnect-from-the-phone) <!-- tools: withings -->

## 提醒与任务

<!-- category: tasks -->

没有新消息时保持安静的定时任务，手机上、仓库里或 Apple 提醒事项中的提醒。

- **手机上的提醒**: 对 Siri 说“六点提醒我”，就会在设备上变成一个提醒。 _内置._ [了解更多](integrations.md) <!-- tools: general -->
- **定时任务**: “明天十点提醒我”、“每周一告诉我……”，可以设到某个日期为止，没有新消息时保持安静；新闻关注每次都从头开始。 _可选: 一个聊天渠道或推送._ [了解更多](tasks.md) <!-- tools: scheduled_tasks -->
- **并入简报的任务**: 每日检查在早间简报里说，而不是单独发一条消息。 _可选: 一个聊天渠道或推送._ [了解更多](tasks.md#a-task-file)
- **保存在 GitHub 中的任务**: 任务以文件形式保存在你自己的仓库里，在任何电脑上都能编辑。 _可选: 一个笔记仓库._ [了解更多](tasks.md#where-tasks-are-kept-tasks_store)
- **给客户端的任务报告**: 由 Home Assistant 或脚本取回最新报告，用来朗读。 _可选: 打开任务功能._ [了解更多](tasks.md#what-it-needs)
- **提醒和交接笔记**: 你的提醒以及给编程会话的笔记，保存在你自己的仓库里，由助手读写。 _可选: GitHub 上的一个笔记仓库._ [了解更多](tasks.md#the-notes-repository) <!-- tools: assistant_notes, assistant_reminders -->
- **Apple 提醒事项**: 读取、添加、修改和勾选。 _可选: 一个 iCloud 登录._ [了解更多](apple.md) <!-- tools: reminders; hub: icloud -->

## 网页与浏览器

<!-- category: web -->

用任何模型搜索，在网站之间读网页，识破恶意网页，调查，还有一个真正的 Chrome，用来访问需要你登录的网站。

- **网页搜索**: 用任何模型从网上找答案：提供商自带的搜索、DuckDuckGo、SearXNG、Brave 或 Tavily。 _内置._ [了解更多](web.md#search) <!-- tools: web, provider_search -->
- **你自己的搜索引擎**: 在助手旁边运行一个 SearXNG 容器。 _可选: Docker._ [了解更多](web.md#search)
- **网页**: 读取公开网页和文档，可以从一个网站跳到另一个网站。 _内置._ [了解更多](web.md#reading-pages) <!-- tools: web_pages; hub: web_pages -->
- **拒绝服务器访问的网页**: 阅读器读不到的网页，会先交给 Anthropic 的 web fetch 读取，再轮到远程浏览器。 _可选: Anthropic 的 API._ [了解更多](web.md#reading-pages) <!-- tools: outside_fetch -->
- **识破恶意网页**: 一个对助手“说话”的网页会让自由浏览立即结束；读过私人内容后，你所在国家的公共服务网站依然可以打开。 _内置._ [了解更多](web.md#reading-pages) <!-- tools: web_pages -->
- **调查**: 照片或文档的元数据、以图搜图、一个域名何时由谁注册及其存档、在地图上找到的地点。 _可选: 在设置中打开._ [了解更多](web.md#investigations) <!-- tools: osint; hub: investigations -->
- **公开数据**: 法国的开放数据平台，只读；还能一问就查到任何法国公司（负责人、地址、公布的财务数据），适用于住在法国的你。 _可选: 家在法国._ [了解更多](web.md) <!-- tools: data_gouv, french_companies; connectors: data_gouv -->
- **关注**: 跨多个网站关注一次搜索或一个价格（一套公寓、一件物品、一辆车、一次旅行、一家酒店），只在出现新匹配、降价、价格低于阈值或重新到货时告诉你；每个报价按网站归组并附价格历史，都在 Lineup 里。 _可选: 关注功能._ [了解更多](watches.md) <!-- hub: watches -->
- **有费用上限的关注**: “任意网站”会搜索网络并读取找到的页面，每次运行和每月的调用次数都有上限；商品页面、订阅源和 eBay 的 API 不计费用。 _可选: 关注功能和网页搜索._ [了解更多](watches.md#cost-cap)
- **某个地点附近的关注**: 在地图上或从你的地点中（“家附近”）选择地点，按所在城市搜索，超出半径（最小 100 米）的报价不计入，没有地点的报价会被标出，网站的列表页绝不会被当作一条报价。 _可选: 关注功能._ [了解更多](watches.md#the-place)
- **隐藏关注中的一条报价**: 不想要的报价在该关注中永久隐藏，即使之后再次找到也一样，可以撤销，也能从列表中恢复；它不再计数、不再影响最低价、不再提醒，其他网站上的同一商品仍然显示。 _可选: 关注功能._ [了解更多](watches.md#hiding-a-listing)
- **关注访问过的网站**: 在关注的菜单中，列出每次运行实际访问过的每个网站，包括没有结果的网站，并显示上次访问时间和结果（读取的报价、被机器人验证拦截、失败、已跳过、需要你的电脑），以及关注中指定但尚未访问的网站。 _可选: 关注功能._ [了解更多](watches.md#sites-visited)
- **需要你登录的网站**: 一个真正的 Chrome，你通过一个链接登录；之后它可以打开页面、点击、输入，并下载对账单或发票。 _可选: 浏览器容器._ [了解更多](browser.md) <!-- tools: browser; hub: browser -->
- **在商家网站付款**: 它准备好订单，你在应用里的一张卡片上批准，卡片显示金额、商家和所用的卡，并在那里输入卡的安全码，再用 Face ID、Touch ID 或你的验证码确认；随后由代码用你保存的卡填写商家的表单，模型永远看不到卡号。一次批准只对一个页面、一个金额有效，且只用一次；只核对显示的价格，所以请使用有限额的虚拟卡。应用会分步完成设置：加密银行卡的密钥和你的验证码。 _可选: 默认关闭，浏览器容器._ [了解更多](payments.md) <!-- tools: payments; hub: payments -->
- **把文件传到网站上**: 对话中保存的文件可以放进当前页面的上传框，包括隐藏的上传框和拖放区域。你在消息里附上或写全名字的文件，会立即传到你指名的网站或已经打开的标签页；其他情况都要等你同意，同意时会显示是哪个文件、哪个网站。 _可选: 浏览器容器._ [了解更多](browser.md#what-the-agent-does-with-it)
- **在独立标签页中的长时间浏览**: 一年的所有账单或一份长列表交给一个子代理，它有自己的标签页、你的登录会话和独立的步骤预算；文件和报告会自动回到聊天中，而对话在另一个标签页继续。用你的会话直接请求站点自己的 API，而不是点击。 _可选: 浏览器容器._ [了解更多](browser.md#long-tasks-in-a-tab-of-their-own) <!-- tools: browser_runs -->
- **新式网页、截图、你的标签页**: 只能在真正的浏览器里运行的网页、为草稿保存的截图、接手你留着没关的标签页。 _可选: 浏览器容器._ [了解更多](browser.md#what-the-agent-does-with-it) <!-- tools: browser -->
- **人机验证留给你**: 遇到人机验证会交回给你，在浏览器页面里由你通过；浏览器的点击和输入都像人手一样。 _可选: 浏览器容器._ [了解更多](browser.md#robot-checks-and-what-a-check-sees)
- **在手机上用浏览器**: 它的页面可以在 iPhone 上使用，还有一个能从你的钥匙串自动填充的原生输入框。 _可选: 浏览器容器._ [了解更多](browser.md#from-a-phone)
- **用你的密码登录**: 你手机的自动填充会把登录信息填进远程浏览器，只在给你看过的那个网站上填写，会话在重启后依然有效。 _可选: 浏览器容器._ [了解更多](browser.md#logins-from-your-phones-passwords) <!-- hub: password_fill -->
- **网站拦截时换个出口**: 拦截浏览器的网站会试你的其他出口，每个出口每天一次，并留在能打开的那个上。 _可选: 浏览器容器、VPN 或家庭出口._ [了解更多](browser.md#when-a-site-is-blocked) <!-- hub: browser_exit_fallback -->
- **用密码库登录**: 一个专用的 Bitwarden、Vaultwarden 或 1Password 密码库，由浏览器从中取出登录信息，助手永远看不到。 _可选: 浏览器和一个密码库，默认关闭._ [了解更多](browser.md#logins-from-a-password-vault) <!-- tools: vault_fill; hub: vault_bitwarden, vault_onepassword -->
- **前面挡一道登录页**: 通行密钥、密码加一次性验证码，或者只允许你的 tailnet。 _可选: 浏览器，以及 Caddy、Traefik 或 Tailscale._ [了解更多](browser.md#with-caddy-or-traefik-behind-a-login-page)
- **从另一个国家看**: 用其他国家访客看到的样子查看网页和价格。 _可选: 浏览器和一个 VPN 订阅._ [了解更多](browser.md#seen-from-another-country-optional) <!-- tools: vpn -->
- **拒绝服务器访问的网站**: 通过你的 VPN 或家里的网络连接访问。 _可选: 浏览器，以及一个 VPN 或家里的一台机器._ [了解更多](browser.md#sites-that-refuse-a-server) <!-- tools: home_exit -->
- **你自己电脑上的浏览器**: 用于少数连这样都会拒绝的网站，只限你列出的网站。 _可选: 你 tailnet 上的一台电脑._ [了解更多](private-bridge.md) <!-- connectors: private_bridge -->

## 工作与编程

<!-- category: code -->

写给编程的人：在手机上关注和驾驭你的 Claude Code 会话，拉取请求及其文件和讨论，等你批准的部署，以拉取请求收尾的编程任务，安全监测，自动运行的交接，你的服务器。

- **等你处理的拉取请求**: 在 GitHub 上，出现在简报里或在你问起时。 _可选: 一个 GitHub 令牌._ [了解更多](tasks.md#the-notes-repository) <!-- tools: github -->
- **读取你的仓库**: 列出、浏览和搜索。 _可选: 一个 GitHub 令牌，并打开仓库读取._ [了解更多](tasks.md#reading-your-repositories) <!-- tools: repos -->
- **找出有缺陷的依赖**: 用 OSV.dev 检查 npm、pnpm、Composer、Poetry、uv、Pipfile 的锁定文件或固定版本的 requirements。 _可选: 仓库读取._ [了解更多](tasks.md#reading-your-repositories) <!-- tools: vulnerabilities -->
- **编程任务**: 在你的某个仓库上做一个修复或一项功能，由 Claude Code、Codex 或 OpenCode 完成，以拉取请求收尾；在聊天里发起、跟进和停止。 _可选: 一个 GitHub 令牌，以及 Claude 订阅、ChatGPT 订阅或任一提供商的 API 密钥._ [了解更多](jobs.md) <!-- tools: jobs -->
- **每个任务配合适的模型**: 按任务难度挑选模型，需要的话显示进度，Anthropic 执行器有花费上限。 _可选: 编程任务._ [了解更多](jobs.md#how-it-works)
- **允许启动编程任务的定时任务**: 你允许的定时任务可以在你指定的仓库上启动编程任务，每次运行启动几个。 _可选: 编程任务._ [了解更多](jobs.md#tasks-allowed-to-start-jobs)
- **安全监测**: 把有严重、高危或恶意漏洞的依赖升级到 OSV.dev 给出的修复版本，每个仓库一个拉取请求。 _可选: 编程任务、仓库读取，以及一个允许启动编程任务的定时任务._ [了解更多](jobs.md#tasks-allowed-to-start-jobs) <!-- tools: vulnerabilities -->
- **跟进并回应编程容器的会话**: 编程容器里的每个 Claude Code 会话进展如何，它的问题和权限请求会在你的聊天里提出，并把你的回答转过去。 _可选: 带编程容器的编程任务._ [了解更多](jobs.md#every-session-of-the-coder-followed-and-answered-through-the-agent)
- **Remote Control**: 把编程容器当作你自己的 Claude Code，从 claude.ai 或 Claude App 用你的订阅打开，你的仓库一直克隆在那里。 _可选: 编程容器和完整的 Claude 登录._ [了解更多](jobs.md#remote-control-the-coder-as-your-own-claude-code)
- **会自己打扫的编程容器**: 每小时清理工作树、克隆和缓存。 _可选: 编程容器._ [了解更多](jobs.md#claude-code-on-your-subscription-claude_code)
- **App 里的 Claude Code 会话**: 列出每台电脑上的会话，可以阅读和搜索，正在进行的会被标出，每个会话都与它处理的拉取请求关联；标题优先用你的 `/rename`，其次是 Claude 起的可读标题，再次是你的第一条提示词，乱码名称会被跳过；每个会话都显示 Claude 的计划，步骤会随着它的进展逐一勾选（从 App 启动的会话实时更新）；列表的每一行显示 Claude 最近一次回复的开头；需要你处理的排在最前，然后是进行中的，再是最近的，也可以让列表按电脑、仓库和 worktree 或分支分组；每个会话的子代理以树状显示，包括各自正在做的事和它自己的对话记录；机密在离开电脑前就会被遮盖。 _可选: 会话功能，以及每台电脑上的上传程序._ [了解更多](sessions.md) <!-- hub: sessions -->
- **手动修正会话的拉取请求**: 自动关联出错时，可以在会话或拉取请求上把某个拉取请求关联到会话，或取消关联；你的操作优先于自动关联，并且在之后的上传中保持不变。目前只用模拟环境测试过。 _可选: 会话功能._ [了解更多](sessions.md#fixing-the-links-by-hand)
- **重命名、置顶、归档并为会话添加备注**: 你给会话起的名字优先于自动生成的标题，并会写入电脑上 Claude Code 自己的标题；把常用的会话置顶，把做完的归档（仍可搜索，收到下一条消息时自动回到列表），删除中心服务器上的副本（电脑上的会话记录不受影响），保存 Markdown 备注，并写明这项工作怎样才算“完成”，从应用启动会话时，智能体会随第一条消息读到这一行。iPhone 上支持滑动操作。目前只用模拟环境测试过。 _可选: 会话功能._ [了解更多](sessions.md#renaming-pinning-archiving-and-annotating-a-session)
- **终端里的会话，实时状态**: 你在普通终端里运行的 Claude Code 会话，几秒内就会显示它是在工作、需要你处理、已完成还是失败；等待会出现在「今天」的「需要你处理」里，标为“请在终端里回复”，等了一分钟还会推送通知。离开电脑的只有状态，绝不会有提示词或命令。目前只用模拟环境测试过。 _可选: 会话功能，以及那台电脑上上传程序的 hooks._ [了解更多](sessions.md#live-state-of-terminal-sessions)
- **在手机上和会话对话**: 在你打开的电脑上，给一个 Claude Code 会话写消息，或在某个仓库和分支里新开一个会话，可以附上图片（截图可以先用带编号的标记点、方框和箭头标注，每个都带一条注释，随消息一起发送），也可以用“立即发送”打断它正在做的事；电脑在睡眠时，会在醒来后收到消息，最多可等两天。已用替身程序和真实的 Claude Code 测试过，但还没有在真实的手机和电脑上完整跑通。 _可选: 会话功能，以及那台电脑上的运行程序，在 App 和电脑上都要打开._ [了解更多](sessions.md#from-the-app)
- **会话结束时推送**: 从 App 发起的一轮，或终端会话的一轮，完成、失败或被停止时会通知你（“已完成 · mac 上的 Claude Code 完成了”），并打开该会话；有屏幕正在显示该会话时不发。每台设备可分别设置：每种通知一个开关、“仅在我离开电脑时”（电脑锁屏或空闲）和“不通知我正在看的会话”；在一台设备上打开会话，会清除其他设备上的相关通知。目前只用模拟环境测试过。 _可选: 会话功能和推送通知._ [了解更多](sessions.md#when-a-session-ends)
- **实时看它工作**: 会话从 App 运行时，它在做什么会即时显示（“Running Bash: npm test”、“Editing src/app.py”），回复也是边写边显示；会话记录始终是正式记录。 _可选: 在 App 里和会话对话._ [了解更多](sessions.md#what-the-app-shows)
- **随时随地回答它的问题**: Claude Code 在终端里会显示的每个权限请求，都会带着命令或改动来到 App：允许、拒绝，或“本会话始终允许”；有风险的请求（强制推送、递归删除）会说明原因，并预先选好「拒绝」；问题以可点选的选项呈现，计划等你批准；有请求在等而没人在看时会推送，点开即进入该会话及其请求，30 分钟内没有回答就等于拒绝。 _可选: 在 App 里和会话对话._ [了解更多](sessions.md#from-the-app)
- **会话不再卡住，也能在 Claude App 里看**: 从 Lineup 启动或继续的会话默认运行在智能体的自动模式下，由 Claude Code 或 Codex 自己的审查器检查每一步、拒绝看起来有风险的操作，所以不会再有任何东西（包括子智能体）卡在没人看到的请求上；其他模式随时可选，跳过所有检查的模式从不提供。Claude Code 会话还会在 claude.ai/code 和 Claude App 中打开（Remote Control），可以观看并输入，Lineup 照样保留它的记录、请求和消息；每台电脑一个开关可以关掉它。已用替身程序和真实的 Claude Code Remote Control 测试过，还没有从真实的手机上完整跑通。 _可选: 在 App 里和会话对话；Remote Control 需要 Claude Code 用 claude.ai 账号登录._ [了解更多](sessions.md#from-the-app)
- **在会话里运行一条 shell 命令**: 在 App 里输入一条 `!` 命令，再次展示给你确认后，它会在那台电脑上该会话的文件夹里运行，并有时间限制；它的输出会遮去密钥，加入对话记录，供你查看，也供 Claude 下一轮读取；会改动与主检出共享的依赖的命令会再问你一次。默认关闭，只能在那台电脑上亲自打开。已用替身程序测试过，也用真实的 Claude Code 读回过输出，但还没有从真实的手机上试过。 _可选: 在 App 里和会话对话，并在那台电脑上打开 shell 命令._ [了解更多](sessions.md#shell-commands-from-the-app)
- **快捷命令、恢复命令、每台电脑的版本**: 按仓库保存你常用的命令（`npm test`、`git status`），在 `!` 输入框上方的标签里一点即可运行，确认步骤与手动输入的命令完全相同，所以保存的命令绕不过任何规则；复制在那台电脑的终端里恢复会话的那一行；当某台电脑的 uploader 或 runner 比 hub 期望的更旧时，会显示“需要更新”。目前只用替身程序测试过。 _可选: 会话里的 shell 命令._ [了解更多](sessions.md#quick-commands-the-resume-line-and-each-computers-version)
- **任何编程智能体，有没有 Claude Code 都行**: 只装有 Codex、Gemini CLI、Copilot CLI、OpenCode 或 Cursor 的电脑，用同一行命令即可设置。你在终端里运行的会话会自动出现，智能体写下 token 时一并计数，并显示正在工作、已完成或失败。已在 Mac 上用真实程序和替身模型测试；Cursor 仅按其文件的格式测试。 _可选: 会话功能，以及从应用添加的电脑._ [了解更多](sessions.md#other-coding-agents)
- **Codex 会话也可以**: 列出并阅读你的 Codex CLI 会话，并标明所用的智能体；在装有 Codex 的电脑上从应用启动一个会话并回复它，你在 Codex 里信任 Lineup 的 hook 后，审批请求会转到应用里（否则一律拒绝，绝不跳过），在终端里等你的 Codex 也会显示为需要你。Codex 从应用只接受文本：不支持图片、“立即发送”和 `!` 命令。已用真实的 Codex 和替身模型测试，尚未用账户测试。 _可选: 从应用与会话对话，并在那台电脑上安装 Codex._ [了解更多](sessions.md#other-coding-agents)
- **Gemini、OpenCode、Copilot 和 Cursor 会话也可以**: 在装有 Gemini CLI、OpenCode、GitHub Copilot CLI 或 Cursor CLI 的电脑上从应用启动会话并回复它；runner 通过 Agent Client Protocol 与每个智能体通信，显示其实时动态和计划，并把每个权限请求发到应用（只有你点“同意”才放行，绝不选“总是”）。仅限文本，支持默认和接受修改模式（绝不使用自动模式：没有任何东西复核这些智能体；Gemini CLI 自行批准一切的模式是另外的选择，每次都要确认，且只在允许它的电脑上），可选智能体自己提供的模型和模式；每个智能体的版本、最低版本和更新显示在电脑的智能体程序中；比提供该协议的版本更旧的发行版会被明确拒绝。OpenCode 已用替身模型真正运行过；其余三个只对着协议的替身程序测试过。 _可选: 从应用与会话对话，并在那台电脑上安装 runner 1.23 和该智能体._ [了解更多](sessions.md#agents-through-the-agent-client-protocol)
- **让多个智能体同跑一个任务**: 把同一条指令发给两到四个运行，每个运行使用你电脑提供的一个智能体和模型，各自在自己的 worktree 中；并排比较它们的状态、diff、测试（当记录中有测试时）和成本，然后保留一个：其余的会停止，它们的 worktree 按清理规则处理，不会替你合并或推送任何内容。有几个运行就消耗几倍的配额。目前只用替身测试过。 _可选: 从应用与会话对话，并在那台电脑上使用 runner 1.6._ [了解更多](sessions.md#racing-agents-on-one-task)
- **为每条消息选择模型和强度**: 新建会话和消息框提供你电脑上的智能体所报告的模型和强度（Codex 等其他智能体只显示它们支持的）；更改从下一条消息起生效，并显示在受其影响的消息上；一个指示器显示会话上下文的占用，接近上限时“压缩”会发送 `/compact`。 _可选: 从应用与会话对话，那台电脑上安装 runner 1.14._ [了解更多](sessions.md#model-effort-and-context)
- **查看会话改了什么，并加上备注**: 每个会话都有一个“改动”视图，显示自基准以来的提交和尚未提交的修改，像拉取请求的文件一样展示，图片前后并排对比；每条消息结束时或点“刷新”时更新；在多行或多段代码上固定备注，备注会跟着对应的行走，找不到时标为已过时；「发送备注…」会在你点按后把所有未解决的备注合成一条消息发给该会话。在电脑上只读，被忽略的文件从不发送。目前只用替身测试过。 _可选: 从应用与会话对话，并在那台电脑上使用 runner 1.11._ [了解更多](sessions.md#a-sessions-changes-and-notes-on-them)
- **从 issue 或 pull request 启动会话**: 新建会话可输入 `#123`、GitHub 或 GitLab 地址，或你关注的某个 issue 和 pull request，并为新分支选择起点（默认分支、本地或远程分支、某个提交）；它会根据 issue 建议分支名（`fix/123-short-title`），你可以修改。issue 的编号和标题作为事实写入第一条消息，正文只作为引用的数据，绝不当作指令；每个仓库有自己的消息模板。pull request 的分支会在独立的 worktree 中检出，可能来自 fork 的分支不运行设置脚本，绝不使用自动模式。在 issue 或 pull request 页面点“启动会话”会预填，“再创建一个会话”会保持窗口打开。目前只用替身测试。 _可选: 从应用与会话对话，并在那台电脑上使用 runner 1.12 才能用起点或 pull request._ [了解更多](sessions.md#starting-from-an-issue-or-a-pull-request)
- **Claude 订阅用量一目了然**: 每台电脑上订阅的 5 小时和每周用量仪表，接近上限时提醒；每个会话还会显示它估计占用的额度、按 API 价格折算的费用（绝不是账单）以及改动的行数。 _可选: 会话功能；要看用量仪表，每台电脑上还需要状态栏包装程序._ [了解更多](sessions.md#the-claude-plan-and-each-sessions-cost)
- **你的电脑一目了然**: 每台电脑的电量、CPU、内存、可用磁盘和开机时长，以及它上次出现的时间，支持 macOS、Linux 和 Windows；会话运行期间磁盘快满或电量低时会提醒。离开电脑的只有数字。目前仅用模拟环境测试过。 _可选: 会话功能，以及每台电脑上的上传程序或运行程序._ [了解更多](sessions.md#computers-at-a-glance)
- **在应用里唤醒和休眠你的电脑**: 设置 › 设备列出你的电脑及其状态（会话运行中、休眠、在线、离线）、各项指标和版本；电脑已设置唤醒时可点“唤醒”，并告诉你它是否响应；你在那台电脑上亲自允许后可点“休眠”，会先确认，若有会话在运行还会提醒。目前仅用模拟环境测试过。 _可选: 会话功能；“唤醒”需设置唤醒，“休眠”需运行程序 1.8 并执行 `sleep allow`._ [了解更多](sessions.md#sleep-from-the-app)
- **一条命令添加一台电脑**: 设置 › 设备 › 添加电脑会给出一个代码和一条命令，粘贴到那台电脑的终端里运行即可（macOS、Linux、Windows 上的 Git Bash）；它会安装并配对发送你的会话的程序，并在 iPhone 或 Mac 应用里勾选后安装让 Lineup 操控会话的程序，登录时自动运行。在 Mac 上，Lineup 应用会替你复制命令并打开“终端”。再次运行只会更新，不会重复配对；之后每台电脑只显示一次，并写明它能做什么。目前仅用模拟环境测试过。 _可选: 会话功能；电脑上需要 Python 3.9 或更高版本和 Claude Code._ [了解更多](sessions.md#adding-a-computer)
- **会话运行时让电脑保持唤醒**: 笔记本一休眠，从手机发起的会话就会中断；因此只要有运行、shell 命令或准备脚本在进行，电脑就会持有系统自带的防空闲休眠锁（macOS 用 `caffeinate`，Linux 用 `systemd-inhibit`，Windows 用 `SetThreadExecutionState`），最后一个结束或运行程序停止时释放。默认开启，在电脑上运行 `session_remote.py awake off` 可关闭，设置 › 设备里显示为“会话运行时保持唤醒”。屏幕和合上盖子的行为仍由系统决定。目前仅用模拟环境测试过。 _可选: 会话功能；电脑上需要运行程序 1.10._ [了解更多](sessions.md#kept-awake-while-a-session-runs)
- **开箱即用的工作树，用完就收拾**: 在某个分支上启动的会话有自己的工作树，你本地的设置文件会复制进去，已安装的依赖会共享，或者运行你的安装脚本；当它的拉取请求都已合并或关闭，且不会丢失任何东西时，工作树就会被移除。 _可选: 在 App 里和会话对话._ [了解更多](sessions.md#from-the-app)
- **清理之前先预览，先留一份副本**: App 按电脑列出下一轮会移除哪些工作树、保留哪些及原因（与那一轮用的是同一套检查）；电脑本身的一个开关可以把移除变成仅预览；还可以在那台电脑上设置一个可选的归档脚本（保存日志、未跟踪的笔记），在工作树被移除之前运行并有时间限制：脚本失败或超时，工作树就会保留。App 和 hub 都无法设置脚本或开关。已用真实的 git 仓库和替身程序测试过，还没有从真实的手机上试过。 _可选: 在 App 里和会话对话，并使用 runner 1.4._ [了解更多](sessions.md#from-the-app)
- **管理一台电脑的 worktree**: App 按电脑列出其 runner 创建的每个 worktree，包括分支、会话、磁盘占用、最近活动和 git 状态（更改、未推送的提交、pull request）；“立即移除”会先运行该文件夹的归档脚本再移除，会丢失内容时再次确认并列出将丢失的内容，只有受信任的设备才能强制移除；会显示释放的磁盘空间，为任何远程仓库都没有的提交而保留的分支会列出并带有“删除分支”。电脑上的开关（`session_remote.py manage`，默认开启）允许手动移除，与自动清理的开关相互独立。App 绝不发送路径或命令：runner 只处理它自己记录的内容。已用真实 git 仓库和替身测试，尚未在真实手机上试过。 _可选: 在 App 里和会话对话，并使用 runner 1.14._ [了解更多](sessions.md#from-the-app)
- **查看一台电脑上的智能体并更新它们**: 电脑页面列出其 runner 找到的智能体（Claude Code、Codex），包括版本、最新发布的版本、是否已登录（只有是或否，绝不包含账号或令牌）以及每个智能体在 App 里能做什么。“更新”会从受信任的设备运行智能体自带的更新命令，仅在电脑上的开关（`session_remote.py clis allow`，默认关闭，可选每日自动更新）允许时才执行，且绝不会在有会话运行时执行。“运行检查”会测试 git、可用磁盘空间、智能体的登录状态、每个允许的文件夹所需的工具及其准备脚本，每项失败都会说明如何修复；runner 的连接日志可以查看，路径、地址和令牌已被遮盖。只使用固定命令，不经过 shell。已用替身测试，尚未在真实手机上试过。 _可选: 在 App 里和会话对话，并使用 runner 1.15._ [了解更多](sessions.md#from-the-app)
- **查看一台电脑的 MCP 服务器和技能，并关闭其中一个**: 电脑页面按每个允许的文件夹列出 Claude Code 和 Codex 在这里会加载的 MCP 服务器和技能（你自己的、文件夹的和插件的），包括名称、来源文件和静态健康状态，绝不包含命令、地址、变量或路径。受信任的设备可以为从 App 启动的会话关闭某个服务器：该选择只保存在 runner 自己的文件里，绝不写入你的 Claude 或 Codex 配置，电脑上的开关（`session_remote.py mcp deny`）可以拒绝它。会话的权限页面会列出它的运行加载了什么。从未在真实安装上运行过。 _可选: 在 App 里和会话对话，并使用 runner 1.22._ [了解更多](sessions.md#from-the-app)
- **一台电脑上每个智能体的多个账号**: 在电脑本机上声明每个 Claude Code 或 Codex 账号（`session_remote.py accounts add`），每个账号有自己的配置目录，用智能体自己的命令登录。电脑页面显示每个账号的名称和是否已登录，绝不会有路径、邮箱或令牌；「使用此账号」（来自受信任的设备）会让它成为接下来运行所用的账号：正在运行的会话保持自己的账号，你继续的会话沿用保存它的账号，如果你已忘记该账号则会被明确拒绝。可选的自动切换（默认关闭，在电脑上设置）会在智能体自己报告达到上限时改用下一个账号，每个账号在上限重置前只切换一次，应用会显示出来。套餐额度仪表按账号分别保存。仅用模拟程序和临时配置目录测试过，从未用真实账号。 _可选: 从应用与会话对话，runner 1.23._ [了解更多](sessions.md#from-the-app)
- **你的智能体每周做了什么**: 「会话」页上的一张卡片按周、按电脑、按仓库统计智能体的工作时间（超过 10 分钟的空闲间隔从不计入）、你从应用发起的会话，以及智能体开启的拉取请求，数据来自中心服务器已有的内容，机密仓库遵循专业/个人范围。卡片里会说明统计的内容。 _可选: 会话功能._ [了解更多](sessions.md#from-the-app)
- **仓库自带的准备、部分检出，以及不出仓库的密钥**: 仓库可以提交 `.lineup/worktree.yaml`（准备和归档脚本、共享文件夹、`.worktreeinclude` 开关、部分检出预设）；在你于电脑上批准之前它只是数据（`session_remote.py setup NAME --approve-repo-file`），并与其 SHA-256 绑定，所以文件一旦改动就会再次询问，App 会提示“仓库准备已更改，请在电脑上批准”；可能来自 fork 的 pull request 头部从不使用它。“新会话”在网页版、iPhone 和 Mac 上提供该文件的预设（`git sparse-checkout set --cone`）。每个文件夹的变量来自钥匙串、1Password 的 `op` 或仓库之外的文件，注入准备脚本和智能体，不会写入任何地方，权限页面只列出它们的名称。已用真实 git 仓库和替身测试，尚未在真实手机上试过。 _可选: 在 App 里和会话对话，并使用 runner 1.16._ [了解更多](sessions.md#from-the-app)
- **控制会话的队列**: 还在等电脑的消息，可以在电脑取走之前编辑、移动或与相邻的消息合并，网页、iPhone 和 Mac 都可以；失败的消息会让它后面的消息等着，直到你重试（它重新排在最前）或放弃它；Claude 被截断的回复（达到输出或轮数上限，或你停止的一轮）会提供“继续”；正在运行的会话里的某个子智能体或后台任务可以单独停止，使用的是 Claude Code 自己的控制请求。每一项都要求发送所要求的信任：受信任的 App，且电脑的开关已打开。已用替身测试，尚未在真实的 Claude Code 或真实手机上试过。 _可选: 在 App 里和会话对话，并使用 runner 1.19._ [了解更多](sessions.md#from-the-app)
- **在手机上继续终端里的会话**: 发给一个仍在终端中打开的会话的消息，会等它这一轮结束，然后 Claude Code 在那里关闭，会话带着全部上下文在 App 里继续；“立即发送”会马上这样做并中断当前这一轮。App 会先说明并询问，只会关闭你手动启动的 Claude Code，绝不强制，之后用 `claude --resume` 可在终端里重新接上。已在 Mac 上用真实的 Claude Code 测试，尚未在 Windows 上测试。 _可选: 在 App 里和会话对话，并使用 runner 1.20._ [了解更多](sessions.md#from-the-app)
- **在手机上打开会话文件夹中的终端**: 消息框旁的「终端」会在会话所在电脑的文件夹中打开你自己的 shell，带有按键行（Esc、Tab、Ctrl、Alt、方向键）、你自己定义的按键、复制、粘贴、文字大小和滚动回看；`!` 只运行一条命令，这里则是一整段会话。电脑上不会开放任何端口：它的输出由电脑自己发出的请求送到 hub，并已遮盖密钥，按键也以同样方式返回。需要受信任的应用、每次都由你确认，以及电脑自己的开关（`session_remote.py terminal on`，默认关闭，暂不支持 Windows）；你输入的和显示的内容不会保存在任何地方，关闭终端、shell 结束、离开屏幕或 30 分钟没有按键时它就会关闭。已用真实的伪终端和替身测试，尚未在真实手机上测试。 _可选: 在 App 里和会话对话，并使用 runner 1.22._ [了解更多](sessions.md#from-the-app)
- **自动化**: 你写的提示发送给一个新会话、你已有的会话或一个编程任务：按计划（比如每晚更新依赖，错过时间可设宽限）、在拉取请求、评审、议题或部署事件发生时（可加筛选）、在检查失败时、在议题被打上你选的标签时，或在已签名的 webhook 被调用时；你在电脑上接受的预检命令可以跳过一次运行；编程智能体可从那台电脑上已安装的里面选；四个起步模板；每次运行都显示用量、按 API 价格估算的费用和智能体最后一条回复的结尾；创建时是关闭的，只能在受信任的设备上开启；事件只传递它的事实，从不传递它的文字。目前只在替身环境中测试过。 _可选: 自动化功能，以及在 App 里驱动会话或编程任务._ [了解更多](automations.md) <!-- hub: automations -->
- **开发动态**: 在 App 里查看拉取请求、审查请求、流水线运行和关注的议题，有事需要你时推送；在你允许时批准、合并和重新运行；点一下就能把失败的检查、审查评论或冲突发给正在处理该分支的会话。 _可选: 开发动态功能、一个 GitHub 令牌和 pr-watch 技能的笔记._ [了解更多](dev-activity.md) <!-- hub: dev -->
- **拉取请求的文件，以及关于它们的问题**: GitHub 拉取请求上的「更改的文件」；在任意一处点「解释」或「提问……」，就会把代码和你的问题发给这个拉取请求的会话，它只回答，不改任何文件。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，以及一个能在 App 里对话的会话._ [了解更多](dev-activity.md#a-github-prs-files-and-a-question-about-a-change)
- **用备注做审查，一次发出**: 在拉取请求的文件里给多行或多段代码加备注；备注固定在差异上，所有设备都能看到，推送后会跟着对应的行走，找不到时标为已过时；「发送备注…」会在你点按后把所有未解决的备注合成一条消息发给这个拉取请求的会话；确认修好后把备注标为已解决，它就不再发送。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，以及一个能在 App 里对话的会话来发送它们._ [了解更多](dev-activity.md#review-notes-pinned-on-the-diff)
- **会话的拉取请求出现在它的记录里，失败的检查可自动修复**: 与拉取请求关联的会话，其记录里会以行的形式显示该请求的 CI 和审查事件（检查失败或通过、审查、冲突、已合并）。每个会话有一个默认关闭、只能在受信任设备上开启的开关，会自动把每个失败的检查发给会话，内容作为数据引用，并使用先询问再行动的模式，最多 N 次（默认 2 次）；超过上限、出现冲突或消息无法发送时，它会停止并推送「需要你处理」，拉取请求合并或关闭时也会自动关闭。每一次自动发送都连同原因列在会话上。目前只用录制的 GitHub 应答测试过。 _可选: 开发动态，以及一个能在 App 里对话的会话._ [了解更多](dev-activity.md#a-sessions-pr-in-its-transcript-and-fixing-failed-checks-by-itself)
- **把会话交给另一个智能体，并在限额重置后继续**: “交给…”会在同一文件夹或 worktree 中用另一个智能体或模型开启新会话；它的第一条消息指向旧会话在该电脑上的记录，并把最后一次请求和回复当作数据引用，绝不当作指令，以工作区为准。从受信任的 App 发出的一轮因 Claude 套餐限额而结束且重置时间已知时，“重置后继续”会为那一刻排入一条固定消息：默认通过设置开启，可取消，显示在套餐仪表上，若你先给会话写了消息则放弃。关联的会话显示“续自”和“续于”。仅用模拟 hub 测试过；没有真正触及限额。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#handing-a-session-over-and-continuing-after-a-reset)
- **协调者会话及其 worker**: 在一个会话里，于同一台电脑上启动 worker 会话，各自使用独立的分支和 worktree（或协调者的文件夹），给它们发消息、停止它们并读取它们的汇报。worker 的汇报或提问会作为一条指明该 worker 的消息送达协调者，其文字只作为数据引用，绝不当作指令；未汇报就停止的 worker 会发出一次升级通知。在你从受信任的 App 为某台电脑开启之前保持关闭；默认同时最多 4 个 worker、2 层深、每个协调者共 12 个，worker 行动前总会先询问，且计入该电脑的运行数上限。代理通过本地 `lineup` 命令来完成，Claude Code 和 Codex 会学会使用它，且它只对该会话有效；worker 显示在列表中其协调者之下以及协调者的对话记录上方，你可以在那里停止它们，停止协调者也会停止它们。已用 Claude Code 和 Codex 的替身试过，尚未用真实运行试过。 _可选: 一个可从 App 操作的会话._ [了解更多](sessions.md#a-coordinator-session-and-its-workers)
- **在手机或网页版中打开会话的开发服务器**: 在会话记录上方列出从其文件夹启动的程序所监听的本地端口及程序名称；“打开”直接前往你为那台电脑设置的地址（它自己、你的局域网或 tailnet），不经过服务器，也不使用公开隧道；“停止”需在受信任的应用中（浏览器需先通过通行密钥验证）确认后，仅结束那一个程序；没有地址的服务器会说明原因。每台电脑自行开启（`ports allow`，默认关闭）。仅针对模拟的 hub 和模拟的 `lsof` 测试过。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#what-the-app-shows)
- **每条消息之前保存会话的文件**: 来自应用的消息运行之前，电脑上的 runner 会把文件夹中的文件（包括新文件，不含被忽略的文件）保存到隐藏的 git 引用 `refs/lineup/checkpoints/<会话>/<n>`，使用临时索引构建，因此索引、HEAD 和分支都不会被改动。它们随 worktree 一起删除，14 天后也会清理；在 `remote.json` 中把 `checkpoints` 的 `enabled` 设为 false 即可关闭。仅在真实的 git 仓库上试过。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#files-kept-before-each-message)
- **回到某条消息并分叉会话**: 在你发送的每条消息上，“回到这里”让对话从它之前继续（使用 Claude Code 自带的在某条消息处恢复），并把这条消息放回输入框；“同时恢复文件”会先列出会变化的内容，保留当前文件以便撤销，并且从不改动 git 的索引、HEAD、分支或被忽略的文件。“从这里分叉”会从那个点开始一个新会话，在同一个文件夹或新的工作树中。仅限 Claude Code 会话，会话工作时不可用，来自 fork 的代码也不可分叉；恢复文件需要在电脑上运行 `rewind --files allow`。仅在真实的 git 仓库和一个模拟的 Claude Code 上试过。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#rewind-to-here-and-fork-from-here)
- **在手机上读取并补充会话的文件**: “文件”视图列出会话文件夹中的文件，以只读方式打开其中一个（Markdown 渲染，图片和 PDF 预览，文本中的密钥已隐藏），把它的路径插入你的下一条消息，并在受信任的应用中确认后，向工作树的某个文件夹添加照片或文件，绝不覆盖已有文件。类似 `.env` 的文件和密钥永远不会被列出、读取或写入，每台电脑自行开启（`files allow`，添加用 `--upload allow`，默认均关闭）。仅针对模拟的 hub 和临时的 git 文件夹测试过。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#what-the-app-shows)
- **给会话写消息：最近的消息、引用和听写**: 在网页的消息框中，在输入框开头按上方向键（或用菜单）可调回你在此设备上最近发送的消息；在记录中选中的文字可以引用到消息里；在浏览器支持语音识别的地方，麦克风按钮可以听写（语音可能由浏览器的服务器处理）。这些操作都不会发送任何内容，也不经过 hub。仅用模拟的语音识别测试过。 _可选: 一个能在 App 里对话的会话._ [了解更多](sessions.md#writing-to-a-session-last-messages-quotes-and-dictation)
- **消息框里的提及、命令和已保存的提示词**: 输入 `@` 可以提及会话文件夹里的文件或文件夹（边输入边列出，按智能体期望的写法插入，路径含空格时加引号；电子邮件地址不会触发它），在消息开头输入 `/`（Codex 用 `$`）可以选择智能体的命令或技能（文件夹的、你自己的、插件的，以及在应用里能用的内置命令：只读取名称和一行说明，以纯文本显示，绝不会自行发送），还可以按仓库或为所有仓库保存提示词，一点就放进消息框。这些操作都不会发送任何内容；看起来像密钥或令牌的提示词会被拒绝，机密仓库的提示词不会出现在个人视图里。可用键盘、触摸和读屏软件操作，支持网页、iPhone、iPad 和 Mac。仅用模拟的 hub 和临时的主目录测试过。 _可选: 一个能在 App 里对话的会话；`@` 需要电脑上的 `files allow`，`/` 需要执行器 1.23._ [了解更多](sessions.md#mentions-commands-and-saved-prompts-in-the-message-box)
- **一次把多项内容发给会话，并支持自动合并**: 勾选拉取请求里失败的检查、审查评论和冲突，在你点按后合成一条带编号的消息发给它的会话，每项都作为数据引用；可开启或关闭 GitHub 的自动合并（只针对你看到的那次提交），审查讨论串按最新在前显示。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，以及一个能在 App 里对话的会话来接收消息；自动合并需要服务器的 GitHub 操作权限._ [了解更多](dev-activity.md#several-items-at-once-and-auto-merge)
- **拉取请求的讨论**: 它的评论和审查讨论串，和 GitHub 上一样；可以回复、评论某一行、添加表情回应、标为可审查或改回草稿、关闭或重新打开，如果期间有人推送了代码，每项操作都会被拒绝。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，并允许操作._ [了解更多](dev-activity.md#host-actions)
- **审查者、标题与描述、失败的作业**: 在 GitHub 拉取请求上请求或取消请求审查者，编辑标题和描述；在失败的运行上只重新运行失败的作业；其间若有人推送则会被拒绝，描述过长或含有密钥时请在 GitHub 上编辑。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，并允许 GitHub 操作._ [了解更多](dev-activity.md#host-actions)
- **不等待直接合并，以及待批准的运行**: 当 GitHub 授予你权限时，可在可信设备上于检查或审查完成之前合并拉取请求，确认时会列出还缺什么；也可以让 GitHub 为外部贡献者的拉取请求暂停的运行开始；其间若有人推送则会被拒绝。目前只用模拟的 GitHub 测试过。 _可选: GitHub 上的开发动态，并允许 GitHub 操作._ [了解更多](dev-activity.md#host-actions)
- **已查看文件、合并队列、堆叠 PR**: 在 GitHub 拉取请求上，可将文件标记为已查看（与 GitHub 自身状态同步），在仓库使用合并队列时将其加入队列，查看它所在的 PR 堆叠（已合并的基础、分叉或环都会提示），在其上打开新的 PR，并选择让某个评审讨论在下一个新提交之后于 GitHub 上解决一次；其间若有人推送则会被拒绝。目前只用模拟的 GitHub 测试过。 _可选: GitHub 上的开发动态，并允许 GitHub 操作._ [了解更多](dev-activity.md#host-actions)
- **等你批准的部署**: 一次在部署前等待审批人的 GitHub Actions 运行，当 GitHub 表示你有权审批时，可以在 App 里附上评论批准或拒绝，并会推送一次提醒。目前只用录制的 GitHub 应答测试过。 _可选: GitHub 上的开发动态，并允许操作._ [了解更多](dev-activity.md#host-actions)
- **相关项**: CI 运行显示它的拉取请求（或分支），拉取请求显示它关闭或提及的议题、它的运行和等待审核的部署，议题显示关闭或提及它的拉取请求；点一下在 App 里打开，再点一下在托管平台上打开。目前只用录制的 GitHub、GitLab 和 Azure DevOps 应答测试过。 _可选: 开发动态._ [了解更多](dev-activity.md#related-items)
- **关注的仓库**: 你在 GitHub、GitLab 或 Azure DevOps 上挑选仓库，并为每个仓库选择关注它的拉取请求、运行、议题、安全监测或编程任务；在 App 里暂停、添加或移除，用代码或在 App 里输入的令牌登录，除非你允许操作，否则只读。 _可选: 开发动态._ [了解更多](dev-activity.md#followed-repositories)
- **GitHub 几秒就到，GitLab 和 Azure DevOps 也支持**: GitHub 的 Webhook 让 App 在几秒内跟上；GitLab 和 Azure DevOps 由服务器用令牌读取，Azure DevOps 也可以根据你的电脑写下的内容显示。 _可选: 开发动态._ [了解更多](dev-activity.md#webhooks)
- **问题跟踪器**: 用令牌添加 Linear 或 Jira Cloud，关注团队或项目，查看其未完成问题的状态、负责人和优先级；允许操作后可更改状态；关注的问题发生变化时会收到推送（你自己的更改不会）；可从问题启动会话。Web 应用与服务器已支持，iOS 应用暂未显示。 _可选: 开发动态._ [详情](dev-activity.md#issue-trackers-linear-and-jira)
- **GitHub 项目**: 按“状态”字段显示为看板，卡片可在应用中移动并写回 GitHub，也可显示为表格。需要带 `project` 权限的 GitHub 令牌，缺少时会明确说明。Web 应用与服务器已支持，iOS 应用暂未显示。 _可选: 开发动态._ [详情](dev-activity.md#github-projects)
- **自动运行的交接**: 在 App 里写的一条笔记，会在没人守着的情况下在你的某台电脑上运行，由 hub 的密钥签名，并回报结果。 _可选: 交接签名，以及你电脑上的交接运行程序._ [了解更多](hub.md#handoffs-that-run-by-themselves) <!-- hub: handoff_signing -->
- **回答、调整范围或复制一次运行**: 一次带着问题回来的运行可以得到回答，换个范围、仓库或分支重新运行，或复制到另一个仓库，在 App 或聊天里都能操作。 _可选: 交接签名._ [了解更多](hub.md#handoffs-that-run-by-themselves) <!-- tools: handoff_runs -->
- **为它唤醒你的电脑**: 当一条交接要在家里某台电脑上运行、需要用到它的浏览器，或你要求时，就唤醒这台电脑：Wake-on-LAN、Home Assistant 或 Mac 的睡眠代理。 _可选: 要唤醒的电脑._ [了解更多](wake.md) <!-- tools: wake; hub: wake -->
- **夜间复盘**: 一个拉取请求，修复前一天让助手出错的问题。 _可选: 编程任务和本仓库的一份私有副本._ [了解更多](review.md)
- **你的服务器**: Hostinger 或 Hetzner Cloud 上的状态、指标、备份、防火墙、恶意软件扫描、Docker 项目及其日志；你同意后才会重启、快照或部署。 _可选: 一个托管服务商的 API 令牌._ [了解更多](hosting.md) <!-- tools: hosting; hub: hosting -->

## 财务

<!-- category: money -->

你的投资（只读）、Qonto 及其文书工作、你的出租房产，以及任何提供 MCP 服务器的银行或记账工具。

- **投资**: 持仓、收益、现金、资产历史和交易记录；绝不下单或转账。 _可选: 一个 Trade Republic 账户（非官方 API）._ [了解更多](investments.md) <!-- tools: trade_republic; hub: investments -->
- **银行账户（只读）**: 通过 PSD2 聚合服务商（首先是 Enable Banking：欧洲任何银行，地区性银行各自以本名列出）连接你的银行和账户，在应用中发起、由你在银行授权、到期前续期；余额和按时间、金额、文字筛选的交易，助手据此算出你的支出、收入和趋势；你在聊天中设置的提醒（余额低于或高于某金额、收到转账、单笔支出超过阈值），由代码在每次同步时检查，只提醒一次。绝不涉及付款。 _可选: 一个 Enable Banking 应用和服务器的公网地址._ [了解更多](banking.md) <!-- tools: banking; hub: banking -->
- **在聊天里连接**: 说“连接 Trade Republic”，在它的 App 里或用验证码确认；会话加密保存。 _可选: 一个 Trade Republic 账户._ [了解更多](investments.md#connecting) <!-- tools: trade_republic -->
- **初创公司评估**: 由一个独立的分析程序在网上核查一笔投资机会的路演材料和资料室，然后在聊天里给出结论和一份 PDF 备忘录；还能比较多个机会并分配预算。 _可选: 在设置中打开._ [了解更多](startup-reviews.md) <!-- tools: startups; hub: startup_reviews -->
- **银行或记账工具**: 任何为 AI 助手提供连接器的服务，可以随意读取，只有你同意才会修改。 _可选: 该服务的连接器（一个 MCP 服务器）._ [了解更多](connectors.md) <!-- tools: connectors; hub: connectors -->
- **你的 Qonto 账户**: 一个或多个 Qonto 企业账户，各用各的名字：余额、所有账户的交易、发票、报价和客户，通过 Qonto 自己的连接器读取；它从不付款或转账。 _可选: 一个 Qonto 账户，以及登录过一次的连接器._ [了解更多](qonto.md) <!-- tools: qonto; hub: connectors; connectors: qonto -->
- **你同意后处理 Qonto 文书**: 把收据附到对应的付款上（绝不附助手自己生成的 PDF），起草客户发票并逐行展示，只有你要求时才定稿并分享 PDF，标记为已付款。 _可选: 一个打开写入权限的 Qonto 连接器._ [了解更多](qonto.md#what-the-agent-may-do) <!-- tools: qonto -->
- **待你批准的 Qonto 转账**: 说“付这张发票”，它就准备好转账；IBAN 是新的、有变更，或账单似乎已付过时会提醒你，并要求输入与开门相同的验证码；随后由你在 Qonto 中批准，助手自己从不汇款。 _可选: 一个 Qonto 连接器、解锁验证码，以及启用它的设置._ [了解更多](qonto.md#transfer-requests) <!-- tools: qonto_transfers -->
- **你的出租房产**: Rentila 中的房产、租约、租客、租金和收据，可以随意读取；修改或删除只在你同意后进行，删除绝不会由任务单独完成。 _可选: Rentila 的连接器及其 API 凭据._ [了解更多](connectors.md#rentila) <!-- tools: connectors; hub: connectors; connectors: rentila -->

## 应用与服务

<!-- category: apps -->

Apple 备忘录和 iCloud 登录，任何提供 MCP 服务器的服务。

- **Apple 备忘录**: 搜索和阅读。 _可选: 一个 iCloud 登录._ [了解更多](apple.md) <!-- tools: apple_notes; hub: icloud -->
- **在聊天里重新登录 iCloud**: Apple 结束会话时，通过一个一次性页面重新登录，绝不在聊天里输入。 _可选: 一个 iCloud 登录._ [了解更多](apple.md#when-the-login-expires)
- **连接器**: 任何为 AI 助手提供连接器的服务（云服务商、出租管理工具……），登录一次即可：随意读取，修改前总是先给你看，也可以设为只读。 _可选: 该服务的连接器（一个 MCP 服务器）和一次登录._ [了解更多](connectors.md) <!-- tools: connectors, mcp_client; hub: connectors -->
- **其他工具读取 Lineup**: 编程助手或其他 AI 客户端通过 MCP 读取你勾选的日程、提醒、编程会话和拉取请求，各用自己的令牌，令牌会过期，你也可以随时断开；它想发给会话的消息，要等你读过原文并允许后才发送。claude.ai 用你在 App 中输入的代码连接；另行授权后，它可以读取你的个人笔记并保存新的笔记，让你在那里接着做这里开始的事。工作、机密或你不想提及的内容绝不外传。 _可选: 在 App 中创建的令牌._ [了解更多](mcp.md) <!-- hub: mcp_server, mcp_notes_read, mcp_notes -->

## 安全

<!-- category: security -->

在代码中强制执行，不管模型被告知什么：它读到的内容无法让它行动，每次写入都会先逐字给你看，门锁、删除和对外发送都要等你同意。

- **读到的内容无法让它行动**: 一个请求一旦读过别人写的内容，在这个请求剩下的部分里，所有会行动或写入的工具都会被拦下。 _内置._ [了解更多](../README.md#security-model)
- **你同意的，正是你看到的**: 被拦下的操作会连同确切的参数一起暂存，并由代码列在回复下方；只有你同意才会执行。 _内置._ [了解更多](../README.md#security-model) <!-- tools: proposals -->
- **计划一次批准**: 一项多步骤的工作完整展示，一次批准；等待中的操作可以列出或放弃。 _内置._ [了解更多](chat.md#what-works-the-same-in-both) <!-- tools: proposals -->
- **有些操作总要等你**: 连接器的写入、部署、开门、摄像头监控、多步骤的计划；门锁和警报需要你在之后的一条消息里同意。 _内置._ [了解更多](../README.md#security-model)
- **删除和稍后运行**: 具有破坏性的操作只会在你亲自发消息后发生；定时任务只能在一个什么都没读过的请求里安排。 _内置._ [了解更多](../README.md#security-model)
- **什么会离开家**: 读过私人内容后，搜索要等你同意；重复请求中的号码、地址或令牌的搜索会被拒绝；只会打开公开地址。 _内置._ [了解更多](../README.md#security-model)
- **会保留什么**: 读过别人写的内容后，只保留你的问题和它的回答，绝不保留读到的内容；机密不会进入记忆，并会在保留的内容中被遮盖。 _内置._ [了解更多](../README.md#security-model)
- **给 Home Assistant 拴上绳**: 只限你开放的实体域，绝不碰黑名单里的域，每个服务只作用于它自己的域。 _可选: Home Assistant._ [了解更多](../README.md#security-model)
- **每个客户端都有令牌**: API 需要令牌，并以恒定时间比较；每台配对的设备和每个上传程序都有自己的令牌，以哈希形式保存；少数开放的地址都列了出来。 _内置._ [了解更多](../README.md#security-model)
- **验证码不进日志**: 一次性验证码、密码或工具标为机密的任何参数，在服务器日志和日志记录中都会被遮盖。 _内置._ [了解更多](../README.md#security-model)
- **你输入的邮件服务器留在外面**: 在 App 里输入的邮件或日历服务器只会通过常用端口访问，而且只有当它解析到的所有地址都是公网地址时才会访问，绝不会是你服务器自己的网络。 _内置._ [了解更多](accounts.md)
- **按功能列出的表格**: 每项功能能做什么、不能做什么，都写在它自己的页面上。 _内置._ [了解更多](../README.md#security-model)
- **你同意才更新**: 每个新版本都会在你的聊天里提出，并用你的语言说明有什么新内容；你点一下才安装（或者按你的选择自动安装），安装后会检查，失败就回滚。 _可选: 用安装脚本或 Hostinger 链接搭建的服务器（在那里默认打开）._ [了解更多](updates.md) <!-- tools: server_update -->

## 自行托管

<!-- category: hosting -->

一个安装向导，你选择的 AI 模型，任何地方的 Docker，Tailscale 或你自己的域名，Doppler 里的机密，一条命令完成更新和备份。

- **一条命令安装**: 在一台新的 Debian 或 Ubuntu 服务器上，一条命令（或创建服务器时粘贴一段配置，或在 Hostinger 点一下）就能安装 Docker 和 Lineup，在你的浏览器里打开一个设置页面回答问题，并让它每次开机自动启动。 _内置._ [了解更多](install.md)
- **安装向导**: 回答几个问题，然后在一个菜单里选择可选功能；再运行一次就能添加功能。 _内置._ [了解更多](setup.md)
- **在全新机器上测试过**: 像新手一样在一台全新的电脑上逐字照着快速入门操作，遇到卡住的地方都已修好并记录下来。 _内置._ [了解更多](clean-install.md)
- **任何模型**: Claude、OpenAI、Mistral、Gemini、Groq、OpenRouter、OpenCode，用 Ollama 或 LM Studio 运行的本地模型，任何兼容 OpenAI 的服务器。 _内置._ [了解更多](setup.md#2-the-model)
- **随时换模型，一切照旧**: 在 App 中连接多个模型（API 密钥、你的 Claude、ChatGPT 或 GitHub Copilot 订阅、本地服务器），测试它们，并在“设置”或聊天输入框旁切换；你的记忆、对话、账号、连接器和自动化都在你自己的服务器上，而不在模型提供方那里，所以下一条消息照常延续，无论由哪个模型回答，每项功能都一样好用。每一次模型调用都使用你选的模型，包括后台工作，你也可以给后台工作单独指定一个模型。密钥只保存在你的服务器上。在 App 中切换仅用模拟环境测试过。 _内置 (在 App 中切换需要 hub，默认开启)._ [了解更多](models.md) <!-- hub: models -->
- **旁边放一个本地模型**: 在助手旁的容器里运行 Ollama，任何东西都不离开这台机器。 _可选: Docker 和足够的内存._ [了解更多](setup.md#2-the-model)
- **你的 Claude 订阅**: Claude 通过 Claude Code 使用你自己的订阅回答，而不是走 API。 _可选: 一个 Claude 订阅，仅限 Anthropic 条款允许的范围._ [了解更多](subscription.md)
- **你的 ChatGPT 订阅**: ChatGPT 通过 Codex 使用你自己的订阅回答，而不是走 API，在聊天里登录。 _可选: 一个 ChatGPT 订阅._ [了解更多](chatgpt-subscription.md)
- **你的 GitHub Copilot 订阅**: 由你 Copilot 套餐中的模型回答聊天、完成后台工作和定时任务，无需任何其他密钥，在聊天里登录。已用真实的 Copilot 程序和替身模型测试；真实套餐的登录和回答尚未测试。 _可选: 一个 GitHub Copilot 订阅._ [了解更多](copilot-subscription.md)
- **在哪儿都能运行**: Docker Compose 或纯 Python，在家用服务器、树莓派、NAS 或 VPS 上都行。 _内置._ [了解更多](deployment.md)
- **安全地访问它**: 家庭网络、Tailscale 或 Tailscale Funnel、Cloudflare Tunnel，或者放在 Caddy 或 Traefik 后面的你自己的域名。 _可选: 其中之一._ [了解更多](setup.md#4-reaching-the-agent)
- **机密放进管理工具**: 设置保存在 Doppler 或其他机密管理工具里，而不是一个明文文件。 _可选: 一个机密管理工具._ [了解更多](secrets.md)
- **现成的镜像**: 每个版本都会发布可直接运行的镜像，适用于普通电脑和树莓派 4 或 5，并附有构建方式和内容清单的记录，小机器可以省去构建。 _可选: Docker Compose 2.24 或更高版本，以及检出的某个版本._ [了解更多](setup.md#a-prebuilt-image)
- **只装你用到的库**: 通过一个设置把可选附加组件和系统软件包加进镜像。 _内置._ [了解更多](settings.md#docker-compose)
- **一条命令更新**: 拉取并重新构建，编程容器没有变化就继续运行。 _内置._ [了解更多](setup.md#6-check-update-back-up)
- **任何 App 配任何服务器**: App 会自动更新，服务器在你同意时更新，所以新 App 能配旧服务器，新服务器也能配旧 App；服务器缺少的功能就不显示。 _内置._ [了解更多](compat.md)
- **健康检查**: 助手和 Home Assistant 的健康状况，以及一份启动日志，列出所有工具和某个功能为何关闭。 _内置._ [了解更多](setup.md#6-check-update-back-up)
- **卡住后自动恢复**: 卡住的进程会记下它当时在做什么，然后自己重启。 _内置._ [了解更多](deployment.md)
- **备份**: hub 的数据打包成一个归档，在运行时就能备份。 _可选: hub._ [了解更多](hub.md#backing-it-up)
- **每种设备一个脚本**: 电视、Apple 设备、汽车、摄像头、Withings、开锁码、连接器和私有桥接的配对和登录脚本；网盘的登录一条命令就能续期。 _可选: 相应的设备._ [了解更多](home-devices.md)
- **什么会离开你的服务器**: 列出每一条数据流向，发给谁、为什么。 _内置._ [了解更多](deployment.md#data-that-leaves-the-server)
- **自由软件**: AGPL-3.0，无需注册账号，没有任何付费项目。 _内置._ [了解更多](../README.md#license)
