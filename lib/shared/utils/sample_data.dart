import '../../core/models/models.dart';

/// Offline / Demo preview fixtures used ONLY when the user explicitly enters
/// demo preview mode without signing in. Live sessions always talk to
/// `bbs.fuckuestc.com` and `bbs.uestc.edu.cn`.
abstract final class DemoFixtures {
  static const AppBootstrap bootstrap = AppBootstrap(
    user: AppUser(
      id: 0,
      username: '演示访客',
      roles: <String>['preview'],
    ),
    bbsBinding: BbsBindingInfo(
      bbsUid: 10086,
      bbsUsername: '成电水手',
    ),
    likedCount: 12,
    followingCount: 5,
    bookmarkCount: 8,
  );

  static final List<ForumItem> forums = <ForumItem>[
    const ForumItem(
      forumId: 25,
      forumName: '水手之家',
      forumPath: '生活娱乐 / 水手之家',
      threadCount: 412390,
      replyCount: 8920140,
      isFavorite: true,
    ),
    const ForumItem(
      forumId: 174,
      forumName: '就业创业',
      forumPath: '学术求职 / 就业创业',
      threadCount: 128410,
      replyCount: 2450120,
      isFavorite: true,
    ),
    const ForumItem(
      forumId: 371,
      forumName: '秘密花园',
      forumPath: '情感倾诉 / 秘密花园',
      threadCount: 263010,
      replyCount: 5412000,
    ),
    const ForumItem(
      forumId: 61,
      forumName: '二手专区',
      forumPath: '校园交易 / 二手专区',
      threadCount: 184520,
      replyCount: 1620400,
    ),
    const ForumItem(
      forumId: 70,
      forumName: '科技数码',
      forumPath: '技术交流 / 科技数码',
      threadCount: 95120,
      replyCount: 1384200,
    ),
  ];

  static final List<HotThreadItem> hotlist = <HotThreadItem>[
    const HotThreadItem(
      threadId: 2513226,
      forumId: 174,
      forumName: '就业创业',
      subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
      author: 'cheems',
      authorId: 123456,
      replyCount: 318,
      createdAt: 1766980000,
      latestPostAt: 1766998000,
    ),
    const HotThreadItem(
      threadId: 2513198,
      forumId: 25,
      forumName: '水手之家',
      subject: '清水河银桦二楼新开的冒菜窗口实测评价（附实拍）',
      author: '沙河干饭王',
      authorId: 223344,
      replyCount: 142,
      createdAt: 1766970000,
      latestPostAt: 1766996000,
    ),
    const HotThreadItem(
      threadId: 2513104,
      forumId: 70,
      forumName: '科技数码',
      subject: '宿舍千兆校园网 IPv6 + 软路由直连清水河畔配置备忘',
      author: 'net_ninja',
      authorId: 334455,
      replyCount: 96,
      createdAt: 1766960000,
      latestPostAt: 1766994000,
    ),
    const HotThreadItem(
      threadId: 2513022,
      forumId: 371,
      forumName: '秘密花园',
      subject: '研二临近开题，感觉自己方向选偏了，大家都是怎么熬过来的？',
      author: '匿名',
      replyCount: 204,
      createdAt: 1766950000,
      latestPostAt: 1766991000,
    ),
    const HotThreadItem(
      threadId: 2512990,
      forumId: 61,
      forumName: '二手专区',
      subject: '毕业出 27 寸 4K 显示器、机械键盘和自行车（清水河自提）',
      author: 'grad2026',
      authorId: 556677,
      replyCount: 41,
      createdAt: 1766940000,
      latestPostAt: 1766985000,
    ),
  ];

  static final List<FeedCardItem> feedCards = <FeedCardItem>[
    const FeedCardItem(
      threadId: 2513226,
      opPostId: '41912102',
      forumId: 174,
      forumName: '就业创业',
      subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
      excerpt: '整理了身边三十多位同学的秋招面经和真实定级，数字前端与基础设施后端今年看重工程落地，欢迎大家补充避坑……',
      author: 'cheems',
      authorId: 123456,
      createdAt: 1766980000,
      latestPostAt: 1766998000,
      replyCount: 318,
      supportCount: 164,
      opposeCount: 3,
      topic: 'career_job',
      topicLabel: '求职就业',
      whyShown: '热门讨论 · 就业创业',
      readProgress: ReadProgressInfo(lastFloor: 18, unreadReplies: 300),
    ),
    const FeedCardItem(
      threadId: 2513198,
      opPostId: '41911800',
      forumId: 25,
      forumName: '水手之家',
      subject: '清水河银桦二楼新开的冒菜窗口实测评价',
      excerpt: '中午十一点半去排了十分钟队，牛油锅底偏香不齁，素菜称重还算良心，推荐加一份土豆粉和千层肚。',
      author: '沙河干饭王',
      authorId: 223344,
      createdAt: 1766970000,
      latestPostAt: 1766996000,
      replyCount: 142,
      supportCount: 89,
      opposeCount: 5,
      bookmarked: true,
      whyShown: '关注版面',
    ),
    const FeedCardItem(
      threadId: 2513022,
      opPostId: '41910511',
      forumId: 371,
      forumName: '秘密花园',
      subject: '研二临近开题，感觉自己方向选偏了，大家都是怎么熬过来的？',
      excerpt: '实验跑了两周指标还是上不去，同门已经开始写小论文了，最近每天晚上在品学楼走回来都很焦虑。',
      author: '匿名',
      createdAt: 1766950000,
      latestPostAt: 1766991000,
      replyCount: 204,
      supportCount: 245,
      opposeCount: 1,
    ),
  ];

  static ThreadDetailResponse threadDetail(int threadId) {
    final matching = feedCards.where((e) => e.threadId == threadId).firstOrNull;
    final subject = matching?.subject ?? '演示归档帖 #$threadId';
    final forumId = matching?.forumId ?? 25;
    final forumName = matching?.forumName ?? '水手之家';
    final author = matching?.author ?? 'cheems';
    final opPid = matching?.opPostId ?? '41912102';
    return ThreadDetailResponse(
      thread: ThreadMeta(
        threadId: threadId,
        opPostId: opPid,
        forumId: forumId,
        forumName: forumName,
        subject: subject,
        author: author,
        authorId: matching?.authorId ?? 123456,
        createdAt: matching?.createdAt ?? 1766980000,
        latestPostAt: matching?.latestPostAt ?? 1766998000,
        replyCount: matching?.replyCount ?? 3,
        supportCount: matching?.supportCount ?? 42,
        opposeCount: matching?.opposeCount ?? 2,
        allowAnonymous: forumId == 371,
        bookmarked: matching?.bookmarked ?? false,
      ),
      totalPosts: 3,
      posts: <PostItem>[
        PostItem(
          sourcePostId: opPid,
          sequenceNo: 1,
          author: author,
          authorId: matching?.authorId ?? 123456,
          postedAt: matching?.createdAt ?? 1766980000,
          content:
              '这是一条演示模式的归档主帖示例，支持原生 **Markdown** 与 [b]BBCode[/b] 渲染：\n\n'
              '[quote=引用示例]所有点赞、点踩与回复均由你的本机 IP 直发 bbs.uestc.edu.cn，零服务端代发。[/quote]\n\n'
              '```bash\nfu search "成电秋招" --limit 20\n```\n\n'
              '提及 [@沙河干饭王](at:223344) 欢迎来补充！',
          isOp: true,
          supportCount: matching?.supportCount ?? 42,
          opposeCount: matching?.opposeCount ?? 2,
        ),
        const PostItem(
          sourcePostId: '41912155',
          sequenceNo: 2,
          author: '沙河干饭王',
          authorId: 223344,
          postedAt: 1766985000,
          content: '感谢整理！建议顺便标注一下各家 Base 城市和公积金比例，对今年春招补录也很有参考价值。',
          supportCount: 18,
          replyTo: ReplyToInfo(
            pid: '41912102',
            floor: 1,
            author: 'cheems',
            snippet: '整理了身边三十多位同学的秋招面经和真实定级…',
          ),
        ),
        const PostItem(
          sourcePostId: '41912201',
          sequenceNo: 3,
          author: 'cheems',
          authorId: 123456,
          postedAt: 1766989000,
          content: '收到，今晚晚饭后我把成都 / 深圳 / 上海三地的总包和加班情况都补进主楼表格里。',
          isOp: true,
          supportCount: 9,
          replyTo: ReplyToInfo(
            pid: '41912155',
            floor: 2,
            author: '沙河干饭王',
            snippet: '感谢整理！建议顺便标注一下各家 Base 城市…',
          ),
        ),
      ],
    );
  }
}
