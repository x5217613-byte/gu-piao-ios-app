import Foundation

// MARK: - 今日要点展开版：首页先结论，点展开看详细（纯组装，可测）
// 只翻译已有数据，不预测；拿不到的项如实写「暂取不到」，不编造。

struct DigestSection: Identifiable {
    var title: String
    var lines: [String]
    var id: String { title }
}

/// 首页今日要点一条结论：一句结论 + 时间 + 限制（同显不折叠）；
/// 计算细节/原文在「查看依据」展开的 sections 里。
struct DigestHeadline: Identifiable {
    var text: String
    var timeText: String
    var limitation: String? = nil   // 数据旧/暂停/样本不足等限制，跟结论同显
    var isAbnormal: Bool = false    // 异常/待处理，排最前
    var detail: String? = nil       // 长细节，折进「查看依据」，首页只显示一句短结论
    var id: String { text }
}

struct DigestSignalLine {
    var name: String
    var displayCode: String
    var marketBadge: String
    var action: String
    var reason: String
    var priceText: String   // 含币种，如 460.60港元；没行情写暂无
    var trendText: String = ""  // 历史相似走势（实验）一句话（样本不足/过期冲突时为不给占比原因）
}

struct DigestAccountLine {
    var name: String
    var valueText: String
    var pnlText: String
    var positionsText: String
}

struct TodayDigestInput {
    var marketNote: String = ""                 // 大盘强弱一句话（含原因）
    var index510300Text: String = ""            // 510300 现价等
    var turnoverYi: Double? = nil               // 两市成交额（亿）
    var upCount: Int? = nil
    var downCount: Int? = nil
    var flatCount: Int? = nil
    var limitUp: Int? = nil
    var limitDown: Int? = nil
    var poolDate: String = ""
    var marginYi: Double? = nil
    var marginDate: String = ""
    var topBoards: [BoardItem] = []
    var indices: [Quote] = []                   // 外围
    var signals: [DigestSignalLine] = []
    var signalProblem: String? = nil
    var accounts: [DigestAccountLine] = []
    var totalPnlText: String = ""
    var unreadReminders: [String] = []
    var abnormalNotes: [String] = []            // 异常/待处理（如刷新失败），排最前
    var nextEvents: [CalendarItem] = []         // 最近大事
    var sourceText: String = ""
    var quoteTimeText: String = "未知"
    var fetchedText: String = "未知"
    var staleNote: String? = nil
    var moodProblem: String? = nil
    var boardsNote: String? = nil
    var indicesNote: String? = nil
    var calendarNote: String? = nil
}

enum TodayDigest {
    /// 首页默认最多3条结论
    static let maxHeadlines = 3
    /// 首页提醒最多3条，且只有异常/待处理才出现（普通未读只进提醒中心）
    static let maxHomeReminders = 3
    private static let abnormalKeywords = ["数据冲突", "数据过期", "失效", "价格提醒",
                                           "重要公告", "暂停", "过期", "冲突",
                                           "失败", "待处理", "异常"]

    /// 异常长文案缩成一句短结论（细节进 sections 异常详情折叠区，首页不刷屏重复）
    static func shortAbnormal(_ note: String) -> String {
        if note.contains("双源都不可用") || note.contains("无可用数据") || note.contains("双源都没拉到") {
            return "部分自选行情双源暂取不到，已暂停信号和模拟成交，细节看查看依据"
        }
        if note.contains("双源冲突") {
            return "部分自选行情双源冲突，已暂停信号和模拟成交，细节看查看依据"
        }
        if note.contains("刷新失败") {
            return "行情刷新失败，显示上次缓存，已暂停新信号和模拟成交"
        }
        if note.contains("不够新") || note.contains("暂停新信号") {
            return "有行情不够新或双源冲突，已暂停新信号和模拟成交"
        }
        if note.contains("信号暂算不出") {
            return "部分自选信号暂算不出，细节看查看依据"
        }
        if note.count <= 42 { return note }
        return String(note.prefix(42)) + "…细节看查看依据"
    }

    static func isAbnormalReminder(_ text: String) -> Bool {
        abnormalKeywords.contains { text.contains($0) }
    }

    /// 首页可出现的提醒：只留异常/待处理，最多3条
    static func homeReminders(_ input: TodayDigestInput) -> [String] {
        Array(input.unreadReminders.filter(isAbnormalReminder).prefix(maxHomeReminders))
    }

    /// 今日要点默认结论：异常/待处理排最前，最多3条；每条带时间，
    /// 数据旧/暂停/样本不足等限制跟结论同显，只折叠计算细节与原文。
    static func headlines(_ input: TodayDigestInput) -> [DigestHeadline] {
        let time = "行情截至 \(input.quoteTimeText) · 抓取于 \(input.fetchedText)"
        var out: [DigestHeadline] = []
        for note in input.abnormalNotes where !note.isEmpty {
            out.append(DigestHeadline(text: shortAbnormal(note), timeText: time, isAbnormal: true, detail: note))
        }
        // 刷新失败文案已含暂停说明时不重复占一条
        if let stale = input.staleNote, !stale.isEmpty,
           !input.abnormalNotes.contains(where: { $0.contains("暂停") }) {
            out.append(DigestHeadline(text: shortAbnormal(stale), timeText: time, isAbnormal: true, detail: stale))
        }
        if let problem = input.signalProblem, !problem.isEmpty {
            out.append(DigestHeadline(text: shortAbnormal(problem), timeText: time, isAbnormal: true, detail: problem))
        }
        let abnormalCount = input.unreadReminders.filter(isAbnormalReminder).count
        if abnormalCount > 0 {
            out.append(DigestHeadline(
                text: "有\(abnormalCount)条异常/待处理提醒，先处理再看结论",
                timeText: time, isAbnormal: true))
        }
        // 大盘结论（缺失如实说暂缺，不拿旧结论冒充）
        out.append(DigestHeadline(
            text: input.marketNote.isEmpty
                ? "大盘状态还没算出来（510300日K还没拉到）"
                : input.marketNote,
            timeText: time,
            limitation: input.marketNote.isEmpty ? "数据暂缺，点刷新行情重试" : nil,
            isAbnormal: input.marketNote.isEmpty))
        // 自选信号结论；历史相似走势样本不足/受限的限制同显
        let actionable = input.signals.filter { $0.action != "不动" }
        let trendLimited = input.signals.contains { $0.trendText.contains("不给占比") }
        out.append(DigestHeadline(
            text: input.signals.isEmpty
                ? "自选信号还没算"
                : (actionable.isEmpty
                    ? "今天不用动（\(input.signals.count)只自选都没有新信号）"
                    : "有\(actionable.count)只要动：" +
                        actionable.map { "\($0.name)\($0.action)" }.joined(separator: "、")),
            timeText: time,
            limitation: trendLimited
                ? "历史相似走势（实验）有自选样本<20或数据受限，不给占比" : nil,
            isAbnormal: input.signals.isEmpty))
        if !input.totalPnlText.isEmpty {
            out.append(DigestHeadline(text: "模拟合计\(input.totalPnlText)", timeText: time))
        }
        // 异常/待处理优先（保持组内原序），默认最多3条，其余进「查看依据」
        let sorted = out.filter(\.isAbnormal) + out.filter { !$0.isAbnormal }
        return Array(sorted.prefix(maxHeadlines))
    }

    /// 一句话结论（与 headlines 同口径，供摘要文案复用）
    static func conclusion(_ input: TodayDigestInput) -> String {
        headlines(input).map(\.text).joined(separator: "；")
            + "。点「查看依据」看计算细节和数据。"
    }

    /// 查看依据展开：大盘原因/成交/涨跌家数/涨跌停/领涨板块/外围/自选信号原因/
    /// 模拟每户/重要提醒/最近大事/来源与时间，缺项如实标注。
    static func sections(_ input: TodayDigestInput) -> [DigestSection] {
        var out: [DigestSection] = []
        // 异常长细节只在这里折叠展示，首页第一条只留一句短结论
        var abnormalDetail: [String] = []
        abnormalDetail += input.abnormalNotes.filter { !$0.isEmpty }
        if let stale = input.staleNote, !stale.isEmpty,
           !input.abnormalNotes.contains(where: { $0.contains("暂停") }) {
            abnormalDetail.append(stale)
        }
        if let problem = input.signalProblem, !problem.isEmpty {
            abnormalDetail.append(problem)
        }
        if !abnormalDetail.isEmpty {
            out.append(DigestSection(title: "异常详情", lines: abnormalDetail))
        }

        var market: [String] = []
        market.append(input.marketNote.isEmpty
            ? "大盘强弱拉取失败（510300日K还没拉到），下拉刷新重试。"
            : "大盘强弱：\(input.marketNote)。依据是510300与60日均线的位置，只说明趋势现状，不预测明天。")
        if !input.index510300Text.isEmpty { market.append(input.index510300Text) }
        market.append(input.turnoverYi.map {
            String(format: "两市成交额约%.0f亿（新浪专题，延迟）。成交额只说明今天交易热不热，不等于会涨。", $0)
        } ?? "两市成交额拉取失败（新浪专题），下拉刷新重试。")
        if let up = input.upCount, let down = input.downCount {
            let flat = input.flatCount.map { "，平盘\($0)家" } ?? ""
            market.append("涨跌家数：上涨\(up)家、下跌\(down)家\(flat)（沪深合计，东财专题，延迟）。" +
                (up > down ? "涨的比跌的多。" : "跌的不比涨的少。"))
        } else {
            market.append("涨跌家数拉取失败（东财专题），下拉刷新重试。")
        }
        if let lu = input.limitUp {
            let ld = input.limitDown.map { "、跌停\($0)家" } ?? "、跌停拉取失败"
            let date = input.poolDate.isEmpty ? "" : "（\(input.poolDate)）"
            market.append("涨停\(lu)家\(ld)\(date)（东财专题，延迟）。涨停多说明短线情绪偏暖，不代表明天还暖。")
        } else {
            market.append("涨跌停家数拉取失败（东财专题），下拉刷新重试。")
        }
        if let m = input.marginYi {
            market.append(String(format: "融资余额约%.0f亿（%@，东财专题）。", m, input.marginDate))
        }
        if let p = input.moodProblem { market.append(p) }
        out.append(DigestSection(title: "大盘与情绪", lines: market))

        var boards: [String] = []
        if input.topBoards.isEmpty {
            boards.append(input.boardsNote ?? "领涨板块拉取失败（新浪专题），下拉刷新重试。")
        } else {
            for b in input.topBoards.prefix(5) {
                var line = "\(b.name) \(String(format: "%+.2f%%", b.changePct))"
                if !b.leader.isEmpty { line += "，领涨 \(b.leader)" }
                if let a = b.amountYi { line += String(format: "，成交约%.0f亿", a) }
                boards.append(line)
            }
            boards.append("板块只说明钱今天去了哪（新浪专题，延迟），不代表明天还去。")
        }
        out.append(DigestSection(title: "领涨板块", lines: boards))

        var outer: [String] = []
        if input.indices.isEmpty {
            outer.append(input.indicesNote ?? "外围市场拉取失败（新浪专题），下拉刷新重试。")
        } else {
            for q in input.indices {
                let pct = q.code == "DINIW" ? "涨跌幅暂无"
                    : String(format: "%+.2f%%", q.changePct)
                outer.append("\(q.name) \(String(format: "%.2f", q.price))（\(pct)）")
            }
            outer.append("外围只翻译现状（新浪专题，延迟），不预测A股/港股明天怎么走。")
        }
        out.append(DigestSection(title: "外围市场", lines: outer))

        var sig: [String] = []
        if let p = input.signalProblem { sig.append(p) }
        if input.signals.isEmpty {
            sig.append("自选信号还没算（暂无），点刷新行情算一次。")
        } else {
            for s in input.signals {
                sig.append("\(s.name)（\(s.displayCode) · \(s.marketBadge)）\(s.action)：\(s.reason) 现价\(s.priceText)。")
                if !s.trendText.isEmpty {
                    sig.append("\(s.name)历史相似走势（实验）：\(s.trendText)")
                }
            }
            sig.append("信号是双均线规则的结果，会滞后、震荡市容易反复；只作研究，不是买卖建议。港股无涨跌停、波动可能更大。")
        }
        out.append(DigestSection(title: "自选每只信号原因", lines: sig))

        var acc: [String] = []
        if input.accounts.isEmpty {
            acc.append("还没有模拟账户（暂无）。")
        } else {
            if !input.totalPnlText.isEmpty { acc.append("合计：\(input.totalPnlText)。") }
            for a in input.accounts {
                acc.append("\(a.name)：总值\(a.valueText)，\(a.pnlText)；\(a.positionsText)。")
            }
            acc.append("纸上交易模拟，不是真实账户；含港股持仓时按港币名义值计入，未做汇率换算。")
        }
        out.append(DigestSection(title: "模拟每户盈亏", lines: acc))

        var rem: [String] = []
        if input.unreadReminders.isEmpty {
            rem.append("没有未读重要提醒（暂无）。")
        } else {
            rem += input.unreadReminders.prefix(maxHomeReminders).map { "• \($0)" }
            if input.unreadReminders.count > maxHomeReminders {
                rem.append("还有\(input.unreadReminders.count - maxHomeReminders)条，去提醒中心看。")
            }
        }
        out.append(DigestSection(title: "重要提醒", lines: rem))

        var events: [String] = []
        if input.nextEvents.isEmpty {
            events.append(input.calendarNote ?? "最近大事拉取失败，下拉刷新重试。")
        } else {
            for e in input.nextEvents.prefix(5) {
                events.append("\(e.date) \(e.title)（\(e.kind)）")
            }
            if let n = input.calendarNote { events.append(n) }
            events.append("带「预计」的是惯例窗口，以官方公告为准。")
        }
        out.append(DigestSection(title: "最近大事", lines: events))

        var src: [String] = []
        src.append("来源：\(input.sourceText.isEmpty ? "报价腾讯/新浪双源；专题新浪/东财（延迟）" : input.sourceText)。")
        src.append("行情截至 \(input.quoteTimeText)，抓取于 \(input.fetchedText)。")
        if let stale = input.staleNote { src.append(stale) }
        src.append("本人研究试用、延迟数据，许可未确认/未获书面授权；限频缓存，被限流即停不绕过。不连真实账户、不自动下单，不构成投资建议。")
        out.append(DigestSection(title: "来源与时间", lines: src))

        return out
    }
}

// MARK: - 公告解读：规则化大白话，只翻译事实不预测、不作买卖信号
// 金额/日期只从标题（和拿到的正文）里原文提取，提取不到就说没写，绝不编造。

struct AnnouncementReading {
    var oneLine: String       // 一句话结论
    var what: String          // 发生了什么
    var amountsDates: String  // 金额与日期（原文提取）
    var impact: String        // 可能影响（谨慎表述）
    var risk: String          // 风险提醒
    var basis: String         // 依据说明（标题/正文，规则化）
    var important: Bool       // 是否进提醒
}

enum AnnouncementInterpreter {
    private struct Rule {
        var keywords: [String]
        var label: String
        var impact: String
        var risk: String
        var important: Bool
    }

    private static let rules: [Rule] = [
        Rule(keywords: ["退市", "终止上市"], label: "退市相关",
             impact: "可能影响股票能不能继续交易，要看公告里的具体安排和时间。",
             risk: "退市风险是大事，务必看原文确认阶段和日期。", important: true),
        Rule(keywords: ["立案", "处罚", "监管函", "警示函", "纪律处分"], label: "监管/处罚",
             impact: "说明公司或相关人员被监管点名，可能影响市场对公司的信任。",
             risk: "看原文确认处罚对象和金额；后续还可能有进一步处理。", important: true),
        Rule(keywords: ["停牌"], label: "停牌",
             impact: "停牌期间不能买卖，复牌时间看公告后续说明。",
             risk: "停牌原因和时长不确定，复牌后价格可能跳空。", important: true),
        Rule(keywords: ["复牌"], label: "复牌",
             impact: "恢复交易，之前停牌积累的消息会在价格里集中反映。",
             risk: "复牌初期波动可能较大。", important: true),
        Rule(keywords: ["风险提示", "异常波动"], label: "风险提示/异常波动",
             impact: "公司提示股价或经营有异常情况，提醒投资者注意风险。",
             risk: "认真看原文提示的是哪类风险，不要只看标题。", important: true),
        Rule(keywords: ["诉讼", "仲裁"], label: "诉讼/仲裁",
             impact: "公司卷入官司，可能涉及赔偿或收款不确定。",
             risk: "结果和金额以判决/和解为准，公告金额不等于最终赔付。", important: true),
        Rule(keywords: ["业绩预告", "业绩快报", "净利润", "年度报告", "季度报告", "半年度报告", "财报"],
             label: "业绩/财报",
             impact: "反映公司这段时间赚了还是亏了，是判断经营情况的主要依据之一。",
             risk: "预告是估计数，和最终审计数可能有差别；单看净利润也要看收入和现金流。",
             important: true),
        Rule(keywords: ["分红", "派息", "利润分配", "送股", "转增"], label: "分红派息",
             impact: "公司把利润分一部分给股东，股权登记日之前持有才有份。",
             risk: "分红后股价会除权除息，不是白捡钱；确认登记日和每股金额看原文。",
             important: false),
        Rule(keywords: ["回购"], label: "股份回购",
             impact: "公司用自有资金买回自己的股票。公告本身不说明股价之后会怎么走，不作方向判断。",
             risk: "回购有金额和期限上限，实际买多少要看后续进展公告。", important: false),
        Rule(keywords: ["增持"], label: "股东增持",
             impact: "大股东或高管在买入自家股票。公告本身不说明股价之后会怎么走，不作方向判断。",
             risk: "看增持金额和比例，金额很小的象征性增持参考价值有限。", important: false),
        Rule(keywords: ["减持"], label: "股东减持",
             impact: "大股东或高管计划卖出一部分股票。公告本身不说明股价之后会怎么走，不必然下跌，也不作方向判断。",
             risk: "减持是计划上限，不等于已经卖完；看减持比例和原因。", important: true),
        Rule(keywords: ["中标", "合同", "订单"], label: "合同/中标",
             impact: "公司拿到新业务，可能增加未来收入，但要看合同金额和执行周期。",
             risk: "合同金额不等于利润，执行中可能变更或延期。", important: false),
        Rule(keywords: ["担保"], label: "对外担保",
             impact: "公司为别人借款作担保，对方还不上时公司要承担责任。",
             risk: "看担保金额占净资产比例，比例高风险大。", important: false),
        Rule(keywords: ["质押"], label: "股份质押",
             impact: "股东把股票押出去借钱，股价大跌时可能被要求补仓或平仓。",
             risk: "质押比例高时，股价下跌可能引发连锁卖出。", important: false),
        Rule(keywords: ["解禁", "限售股上市流通"], label: "限售解禁",
             impact: "之前不能卖的股票到期可以卖了，短期卖压可能增加，但不必然下跌。",
             risk: "看解禁数量占流通盘比例，比例小影响有限。", important: false),
        Rule(keywords: ["重组", "收购", "并购", "资产购买", "资产出售"], label: "重组/收购",
             impact: "公司资产或业务要发生大变化，结果好坏取决于买的是什么、价格合不合理。",
             risk: "重组流程长、可能失败或改方案，不要只看标题猜结果。", important: true),
        Rule(keywords: ["定增", "非公开发行", "配股", "增发"], label: "增发融资",
             impact: "公司发行新股筹钱，股本变大，原股东持股比例会被摊薄。",
             risk: "看发行价格和募资用途，低价增发对原股东不友好。", important: false),
        Rule(keywords: ["股东大会", "董事会决议", "监事会"], label: "会议决议",
             impact: "公司治理层面的例行或专项决议，具体事项看原文议案。",
             risk: "标题看不出实质内容，重要议案要看原文。", important: false),
    ]

    /// 从原文提取金额/比例片段（只提取，不推算）：如 1.2亿元、3000万元、每股0.5元、5%
    static func extractAmounts(from text: String) -> [String] {
        let pattern = #"[0-9][0-9,]*(\.[0-9]+)?\s*(亿元|万元|亿港元|万港元|元/股|元|港元|%|股|万股|亿股)"#
        return matches(pattern, in: text, limit: 6)
    }

    /// 从原文提取日期片段：2026年12月31日 / 2026-12-31 / 12月31日
    static func extractDates(from text: String) -> [String] {
        let pattern = #"([0-9]{4}年[0-9]{1,2}月[0-9]{1,2}日|[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}|[0-9]{1,2}月[0-9]{1,2}日)"#
        return matches(pattern, in: text, limit: 6)
    }

    private static func matches(_ pattern: String, in text: String, limit: Int) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var seen = Set<String>()
        var out: [String] = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let v = ns.substring(with: m.range).replacingOccurrences(of: " ", with: "")
            if seen.insert(v).inserted { out.append(v) }
            if out.count >= limit { break }
        }
        return out
    }

    static func read(title: String, body: String?, stockName: String = "",
                     date: String = "") -> AnnouncementReading {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceText = [cleanTitle, body ?? ""].joined(separator: " ")
        let rule = rules.first { r in r.keywords.contains { cleanTitle.contains($0) } }
        let amounts = extractAmounts(from: sourceText)
        let dates = extractDates(from: sourceText)
        let who = stockName.isEmpty ? "这家公司" : stockName

        let oneLine: String
        let what: String
        let impact: String
        let risk: String
        if let rule {
            oneLine = "\(who)发了\(rule.label)公告：\(cleanTitle)"
            what = "发生了什么：这是\(rule.label)类公告，标题原文是「\(cleanTitle)」。"
                + (date.isEmpty ? "" : "公告日期 \(date)。")
            impact = "可能影响：\(rule.impact)"
            risk = "风险提醒：\(rule.risk)"
        } else {
            oneLine = "\(who)发了新公告：\(cleanTitle)"
            what = "发生了什么：标题原文是「\(cleanTitle)」。"
                + (date.isEmpty ? "" : "公告日期 \(date)。")
                + "这类公告规则库里没有对应分类，只能按标题理解。"
            impact = "可能影响：光看标题判断不了影响大小，要看原文内容。"
            risk = "风险提醒：不要只看标题做决定，先看原文。"
        }

        var amountParts: [String] = []
        amountParts.append(amounts.isEmpty
            ? "金额：标题\(body == nil ? "" : "和正文")里没写具体金额，不能猜，看原文。"
            : "金额（原文提取）：\(amounts.joined(separator: "、"))。")
        amountParts.append(dates.isEmpty
            ? "日期：标题\(body == nil ? "" : "和正文")里没写具体日期\(date.isEmpty ? "" : "（公告日期 \(date)）")，关键日期看原文。"
            : "日期（原文提取）：\(dates.joined(separator: "、"))。")

        let basis = body == nil
            ? "依据有限：专题源只给了标题、没拿到正文，上面只按标题规则化解读，金额日期只提取标题里写了的；以原文为准。只翻译事实，不预测、不作买卖信号。"
            : "依据：按标题和已拿到的正文规则化解读，金额日期只提取原文里写了的；以原文为准。只翻译事实，不预测、不作买卖信号。"

        return AnnouncementReading(
            oneLine: oneLine, what: what,
            amountsDates: amountParts.joined(separator: " "),
            impact: impact, risk: risk, basis: basis,
            important: rule?.important ?? false)
    }
}
