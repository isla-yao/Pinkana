import Foundation

/// 歌词里的一小段：base 是原文，reading 是要标的读音（nil = 不用标）
struct RubySegment: Hashable {
    let base: String
    let reading: String?
}

/// 给歌词注音：日文汉字标平假名，中文汉字标带声调的拼音
/// 都使用 macOS 自带的分词和读音，不需要联网
@MainActor
enum Furigana {
    /// 同一句歌词只算一次，之后直接用结果
    private static var cache: [String: [RubySegment]] = [:]

    /// 有平假名或片假名的句子当作日文
    static func isJapanese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }

    /// 有汉字、没有假名的句子当作中文
    static func isChinese(_ text: String) -> Bool {
        !isJapanese(text) && text.contains { isKanji($0) }
    }

    static func annotate(_ text: String) -> [RubySegment] {
        if let cached = cache[text] { return cached }

        let result: [RubySegment]
        if isJapanese(text) {
            result = annotateJapanese(text)
        } else if isChinese(text) {
            result = annotateChinese(text)
        } else {
            result = [RubySegment(base: text, reading: nil)]
        }

        cache[text] = result
        return result
    }

    // MARK: - 日文：汉字标平假名

    private static func annotateJapanese(_ text: String) -> [RubySegment] {
        let ns = text as NSString
        // 用日文字形去查读音（冰→氷），切出来的位置和原文一样，显示时用原文的字
        let lookup = JapaneseVariants.normalize(text)
        let tokenizer = CFStringTokenizerCreate(
            nil, lookup as CFString, CFRange(location: 0, length: ns.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale
        )

        var result: [RubySegment] = []
        var lastEnd = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while !tokenType.isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)

            // 两个词之间的空格、符号原样保留
            if range.location > lastEnd {
                let gap = ns.substring(with: NSRange(location: lastEnd, length: range.location - lastEnd))
                result.append(RubySegment(base: gap, reading: nil))
            }

            let surface = ns.substring(with: NSRange(location: range.location, length: range.length))
            if containsKanji(surface),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                    tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
               let hiragana = latinToHiragana(latin) {
                result.append(contentsOf: split(surface: surface, reading: hiragana))
            } else {
                result.append(RubySegment(base: surface, reading: nil))
            }

            lastEnd = range.location + range.length
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if lastEnd < ns.length {
            result.append(RubySegment(base: ns.substring(from: lastEnd), reading: nil))
        }
        return result
    }

    /// 只把读音标在汉字上，送假名不重复标
    /// 例如「隠して」读音「かくして」→「隠」标「かく」，「して」不标
    /// 假名夹在两个汉字中间也能分开：「辿り着く」→「辿」たど・り・「着」つ・く
    private static func split(surface: String, reading: String) -> [RubySegment] {
        // 1. 按"连续的汉字 / 连续的假名"分块
        var runs: [(text: String, isKanji: Bool)] = []
        for char in surface {
            let kanji = isKanji(char)
            if let last = runs.last, last.isKanji == kanji {
                runs[runs.count - 1].text.append(char)
            } else {
                runs.append((String(char), kanji))
            }
        }

        // 2. 假名块原样去读音里对位，汉字块就是夹在中间的那部分读音
        var pattern = "^"
        for run in runs {
            if run.isKanji {
                pattern += "(.+?)"
            } else {
                pattern += NSRegularExpression.escapedPattern(for: String(run.text.map(toHiragana)))
            }
        }
        pattern += "$"

        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: reading, range: NSRange(reading.startIndex..., in: reading)) {
            var segments: [RubySegment] = []
            var group = 1
            for run in runs {
                if run.isKanji, let range = Range(match.range(at: group), in: reading) {
                    segments.append(RubySegment(base: run.text, reading: String(reading[range])))
                    group += 1
                } else {
                    segments.append(RubySegment(base: run.text, reading: nil))
                }
            }
            return segments
        }

        // 3. 对不上（例如读音特殊）就整块标
        return simpleSplit(surface: surface, reading: reading)
    }

    /// 只去掉开头和结尾的送假名，中间整块标读音
    private static func simpleSplit(surface: String, reading: String) -> [RubySegment] {
        let s = Array(surface)
        let r = Array(reading)

        var head = 0
        while head < s.count, head < r.count, !isKanji(s[head]), toHiragana(s[head]) == r[head] {
            head += 1
        }
        var tail = 0
        while tail < s.count - head, tail < r.count - head,
              !isKanji(s[s.count - 1 - tail]),
              toHiragana(s[s.count - 1 - tail]) == r[r.count - 1 - tail] {
            tail += 1
        }

        var segments: [RubySegment] = []
        if head > 0 {
            segments.append(RubySegment(base: String(s[..<head]), reading: nil))
        }
        let middleBase = String(s[head..<(s.count - tail)])
        let middleReading = String(r[head..<(r.count - tail)])
        if !middleBase.isEmpty {
            segments.append(RubySegment(base: middleBase, reading: middleReading.isEmpty ? nil : middleReading))
        }
        if tail > 0 {
            segments.append(RubySegment(base: String(s[(s.count - tail)...]), reading: nil))
        }
        return segments
    }

    private static func latinToHiragana(_ latin: String) -> String? {
        var text = latin.lowercased()
        let macrons = ["ā": "aa", "ī": "ii", "ū": "uu", "ē": "ei", "ō": "ou",
                       "â": "aa", "î": "ii", "û": "uu", "ê": "ei", "ô": "ou"]
        for (from, to) in macrons {
            text = text.replacingOccurrences(of: from, with: to)
        }
        guard let hiragana = text.applyingTransform(.latinToHiragana, reverse: false) else { return nil }
        if hiragana.range(of: "[a-z]", options: .regularExpression) != nil { return nil }
        return hiragana
    }

    // MARK: - 中文：每个汉字标拼音

    /// 先按"词"取拼音（多音字更准，例如"银行"的"行"读 háng），对不上时再按单字取
    private static func annotateChinese(_ text: String) -> [RubySegment] {
        let ns = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, text as CFString, CFRange(location: 0, length: ns.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "zh-Hans") as CFLocale
        )

        var result: [RubySegment] = []
        // 多音字词表查到的读音：第几个字 → 拼音
        let fixed = Polyphones.readings(for: Array(text))
        var charIndex = 0

        func appendPlain(_ piece: String) {
            charIndex += piece.count
            // 连续不用注音的字合成一段
            if let last = result.last, last.reading == nil {
                result[result.count - 1] = RubySegment(base: last.base + piece, reading: nil)
            } else {
                result.append(RubySegment(base: piece, reading: nil))
            }
        }

        var lastEnd = 0
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while !tokenType.isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location > lastEnd {
                appendPlain(ns.substring(with: NSRange(location: lastEnd, length: range.location - lastEnd)))
            }

            let surface = ns.substring(with: NSRange(location: range.location, length: range.length))
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String
            let syllables = latin?.split(separator: " ").map(String.init) ?? []
            let hanCount = surface.filter { isKanji($0) }.count

            var index = 0
            for char in surface {
                guard isKanji(char) else {
                    appendPlain(String(char))
                    continue
                }
                var reading: String? = syllables.count == hanCount ? syllables[index] : nil
                index += 1
                // 多音字词表优先
                if let fix = fixed[charIndex] {
                    result.append(RubySegment(base: String(char), reading: fix))
                    charIndex += 1
                    continue
                }
                // 词里取不到带声调的拼音时，改用单字读音
                if reading == nil || !hasToneMark(reading!) {
                    reading = String(char).applyingTransform(.mandarinToLatin, reverse: false) ?? reading
                }
                result.append(RubySegment(base: String(char), reading: reading))
                charIndex += 1
            }

            lastEnd = range.location + range.length
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        if lastEnd < ns.length {
            appendPlain(ns.substring(from: lastEnd))
        }
        return result
    }

    private static func hasToneMark(_ syllable: String) -> Bool {
        syllable.folding(options: .diacriticInsensitive, locale: nil) != syllable
    }

    // MARK: - 小工具

    private static func isKanji(_ c: Character) -> Bool {
        c.unicodeScalars.contains {
            (0x4E00...0x9FFF).contains($0.value)      // 常用汉字
            || (0x3400...0x4DBF).contains($0.value)   // 扩展汉字
            || $0.value == 0x3005                     // 々
        }
    }

    private static func containsKanji(_ text: String) -> Bool {
        text.contains { isKanji($0) }
    }

    /// 片假名转成平假名，用来和读音比较
    private static func toHiragana(_ c: Character) -> Character {
        guard let scalar = c.unicodeScalars.first,
              (0x30A1...0x30F6).contains(scalar.value),
              let converted = Unicode.Scalar(scalar.value - 0x60)
        else { return c }
        return Character(converted)
    }
}

/// 常见多音字词表：系统自动转拼音容易读错的词，按词组固定读音
/// 想加新的词，照格式往下加一行就行："词": ["拼", "音"]
enum Polyphones {
    static let table: [String: [String]] = [
        // 长：zhǎng / cháng
        "长得": ["zhǎng", "de"], "长大": ["zhǎng", "dà"], "成长": ["chéng", "zhǎng"],
        "生长": ["shēng", "zhǎng"], "长出": ["zhǎng", "chū"], "长成": ["zhǎng", "chéng"],
        "长相": ["zhǎng", "xiàng"], "长辈": ["zhǎng", "bèi"], "校长": ["xiào", "zhǎng"],
        "长久": ["cháng", "jiǔ"], "漫长": ["màn", "cháng"],
        "增长": ["zēng", "zhǎng"], "家长": ["jiā", "zhǎng"], "队长": ["duì", "zhǎng"],
        "班长": ["bān", "zhǎng"], "船长": ["chuán", "zhǎng"], "首长": ["shǒu", "zhǎng"],
        "长高": ["zhǎng", "gāo"], "长满": ["zhǎng", "mǎn"], "长了": ["zhǎng", "le"],
        "长空": ["cháng", "kōng"], "长夜": ["cháng", "yè"], "长街": ["cháng", "jiē"],
        "长河": ["cháng", "hé"], "长发": ["cháng", "fà"], "长风": ["cháng", "fēng"],
        "长路": ["cháng", "lù"], "长眠": ["cháng", "mián"], "长叹": ["cháng", "tàn"],
        "悠长": ["yōu", "cháng"], "绵长": ["mián", "cháng"], "延长": ["yán", "cháng"],
        "长相思": ["cháng", "xiāng", "sī"], "天长地久": ["tiān", "cháng", "dì", "jiǔ"],
        // 觉：jué / jiào
        "觉得": ["jué", "de"], "感觉": ["gǎn", "jué"], "觉醒": ["jué", "xǐng"],
        "睡觉": ["shuì", "jiào"], "午觉": ["wǔ", "jiào"],
        // 重：chóng / zhòng
        "重新": ["chóng", "xīn"], "重来": ["chóng", "lái"], "重逢": ["chóng", "féng"],
        "重复": ["chóng", "fù"], "重生": ["chóng", "shēng"], "重叠": ["chóng", "dié"],
        "重温": ["chóng", "wēn"], "重要": ["zhòng", "yào"], "沉重": ["chén", "zhòng"],
        // 还：hái / huán
        "还是": ["hái", "shì"], "还有": ["hái", "yǒu"], "还在": ["hái", "zài"],
        "还要": ["hái", "yào"], "还会": ["hái", "huì"], "还能": ["hái", "néng"],
        "归还": ["guī", "huán"], "还给": ["huán", "gěi"], "偿还": ["cháng", "huán"],
        // 得：dé / de / děi
        "得到": ["dé", "dào"], "记得": ["jì", "de"], "懂得": ["dǒng", "de"],
        "值得": ["zhí", "de"], "舍得": ["shě", "de"], "晓得": ["xiǎo", "de"],
        // 了：le / liǎo
        "了解": ["liǎo", "jiě"], "了不起": ["liǎo", "bù", "qǐ"], "受不了": ["shòu", "bù", "liǎo"],
        "忘不了": ["wàng", "bù", "liǎo"], "少不了": ["shǎo", "bù", "liǎo"], "为了": ["wèi", "le"],
        // 为：wèi / wéi
        "因为": ["yīn", "wèi"], "为什么": ["wèi", "shén", "me"], "为你": ["wèi", "nǐ"],
        "为我": ["wèi", "wǒ"], "成为": ["chéng", "wéi"], "以为": ["yǐ", "wéi"],
        "认为": ["rèn", "wéi"], "作为": ["zuò", "wéi"], "化为": ["huà", "wéi"],
        // 着：zhe / zháo / zhuó
        "着急": ["zháo", "jí"], "睡着": ["shuì", "zháo"], "着迷": ["zháo", "mí"],
        "着火": ["zháo", "huǒ"], "执着": ["zhí", "zhuó"],
        // 的：de / dí / dì
        "的确": ["dí", "què"], "目的": ["mù", "dì"],
        // 其他
        "曾经": ["céng", "jīng"], "不曾": ["bù", "céng"], "未曾": ["wèi", "céng"],
        "朝阳": ["zhāo", "yáng"], "朝着": ["cháo", "zhe"],
        "无数": ["wú", "shù"], "数不清": ["shǔ", "bù", "qīng"],
        "空白": ["kòng", "bái"], "差不多": ["chà", "bu", "duō"], "差点": ["chà", "diǎn"],
        "倒影": ["dào", "yǐng"], "倒下": ["dǎo", "xià"],
        "爱好": ["ài", "hào"], "好奇": ["hào", "qí"],
        "种下": ["zhòng", "xià"], "播种": ["bō", "zhǒng"],
        "快乐": ["kuài", "lè"], "音乐": ["yīn", "yuè"],
        "头发": ["tóu", "fa"], "白发": ["bái", "fà"],
        "单薄": ["dān", "bó"], "降落": ["jiàng", "luò"],
    ]

    /// 不在词表里时，这些字的默认读音（系统对它们的判断很不稳定）
    static let defaults: [Character: String] = [
        "长": "cháng",
    ]

    private static let longest = table.keys.map(\.count).max() ?? 1

    /// 在一句歌词里找词表里的词（优先最长的词），返回：第几个字 → 拼音
    static func readings(for chars: [Character]) -> [Int: String] {
        var result: [Int: String] = [:]
        var i = 0
        while i < chars.count {
            var matched = 0
            for length in stride(from: min(longest, chars.count - i), through: 2, by: -1) {
                let word = String(chars[i..<(i + length)])
                if let pinyin = table[word], pinyin.count == length {
                    for (offset, syllable) in pinyin.enumerated() { result[i + offset] = syllable }
                    matched = length
                    break
                }
            }
            if matched == 0, let fallback = defaults[chars[i]] {
                result[i] = fallback
            }
            i += max(matched, 1)
        }
        return result
    }
}

// MARK: - 异体字：中文网站的日文歌词常被转成中文字形

/// 中文歌词网站上的日文歌词，常常被转成了繁体或简体的字形（冰、溫、顏、殘、说、梦…），
/// 日文词典认不出来，就标不出读音。查读音时先换成日文字形（氷、温、顔、残、説、夢…），
/// 显示时还是用原来的字。每个字一对一替换，字数和位置都不变
/// 表是用 OpenCC 的字表生成的（繁体→日文新字体、日文里没有的简体字→日文字形，约 1900 个字），再加上手工补充的
nonisolated enum JapaneseVariants {
    private static let from = "乘亂亙亞佛來假傳僞價儉兒內兩剎剩劍劑勞勳勵勸勻區卷卻參吳咒啞單噓嚙嚴囑圈國圍圓圖團增墮壓壘壞壤壯壹壽奧奬妝孃學寢實寫寬寶將專對屆屬峯峽嶽巖巢帶廁廢廣廳彈彌彎彥徑從徵德恆悅惠惡惱慘應懷戀戰戲戶戾拂拔拜挾插揭搔搖搜摑擇擊擔據擴攝攪收效敕敘數斷晉晚晝暨曆曉曾會枡查條棧棱榆榮樂樓樞樣橫檢櫻權歐歡步歲歷歸殘殼毆每氣污沒涉淚淨淺渴潑溪溫溼滯滿潛澀澤濟濤濱瀧瀨灣焰燈燒營爐爭爲牀犧狀狹獨獵獸獻瓣產畫當疊疎痹瘦癡發皋盜盡碎祕祿禦禪禮禱稅稱稻穎穗穩穰竈竊粹糉絕絲經綠緖緣縣縱總繫繡繩繪繼續纔纖缺罐羣聯聰聲聽肅脣脫腦腳膽臟臺與舉舊舍荔莊莖菸萊萬蔣蔥薰藏藝藥蘆處虛號螢蟲蠟蠶蠻裝覺覽觀觸說謠證譯譽讀變讓豐豫貓貳賣賴贊贗踐輕輛轉辨辭辯遞遥遲邊鄉酢醉醱醫醬釀釋鋪錄錢鍊鐵鑄鑛閱關陷隨險隱雙雜雞霸靈靜顏顯餘騷驅驗驛髓體髮鬥鱉鷗鹼鹽麥麪麴黃黑默點黨齊齋齒齡龍龜㓰㧑㧰㭎㭤㭴㲿㳽䇲䉤䌷䌹䌽䍀䜩䞐䦆䩄䲠䲡䴔专业丛东丝两严丧丰临为丽举么义乌乐乔习乡书买亏亚产亩亲亵亿仅仑仓仪们众优伙伛伞伟传伡伣伤伦伪伫佣佥侣侥侦侧侨侪侬俦俨俩俪俭债倾偻偿傥储傩兑兰关兴兹养兽冈军农冯冻净减凑凤凫凯击凿刍划刘则刚创删别刭剀剂剑剧劝务动劲劳势勋匮华协单卖卢卤卧卫厅历厉压厌厕厢县叆叇发变叠叹吓吕吨启吴呐呒呓呕呗员呙呜咛响哑哗唤啧啬啭啮啸喷嗫嘤嚣团园围图圆圣圹场块坚坛坞坟坠垄垒垦垩埘埚堑墙壳壶壸处备复头夹夺奁奂奋奖妆妇妈妪娄娇娴婴婵媪嫔孙宁实宠审宪宫宽宾对寻导尔尘尝尧层屃屿岁岂岖岗岚岛岭峣峥峦崄崭嵘巩币帅师帏帐帘帜带帧帼幂庆庐庑库应庙废廪开异张弹强归录彻徕忆忏忧忾怀态怂怃怅怆总怿恳恶恸恺恻恼恽悫悬悭悯惊惩惫惭惮惯愤慑慭懑懒懔戋戏战户扑执扩扪扫扬扰抚抟抢护报拟拣拥拨择挚挛挞挠挤挥捞损换捣掷揽搁搅摄摆摇摈摊敌敛斋斩时旷旸昙显晓晔晕晖暂暧术杀杂权杨极构枞枣枥枪枫枭柜柠栀栅标栈栉栋栌栎栏树样栾桠桡桢桤桥桦检椠椭榄榅榈槛槟樯樱橹橼欢欤歼殁殇殒殚殡毁毂毕毙毡汇汉汤汹沟沥沦沧沪泞泷泸泻泼泽泾洁洼浃浆浇浊测济浏浑浒浓浔涂涟涡涣涤润涧涨涩渍渐渔渖渗溃溅滚满滢滥滨滩潇潋澜濑濒灭灵灶灾灿炀炖炼炽烁烂烛烦烧烨烬热焕焘爱爷牍牵牺犊犷狈狞狮狯狱猎猬獭玛环现玺珐珑珲琏琐琼璎瓯电畅疗疟疠疡疬疮疯疴痈痉痨痫瘘癞癣癫皑皱皲盏盐监盘睑瞆瞒瞩矫矶矾矿码砖砚砾础硕硖硗硙确碛碱祯祸离秃秆种积秽稳穑穷窍窑窜窝窥窦窭竖竞笃笔笕笺笼筚筛筹签筿简箦箧箫篑篓篮篱籁籴类粜粝粪紧纠纡红纣纤约级纩纪纬纭纮纯纰纱纲纳纵纶纷纸纹纺纻纽线绀绁练组绅细织终绊绍绎经绐绒结绕绗绘给绚绛络绝绞统绢绣绥绦继绩绪绫续绮绯绰绳维绵绶绷绸绹绻综绽绾绿缀缁缄缅缆缈缉缎缐缒缓缔缕编缗缘缙缚缛缝缟缠缢缤缥缦缧缨缩缪缬缭缮缯缲罂罗罚罢罴羁翘耸聂聋职聍联聪肃肠肤肾肿胀胁胜胧胪胫胶脍脐脑脓脔脸腊腘腭腻腼腽腾膻舆舣舰舱舻艰艺节芜苇苌苍苎苏茏茑茔茕茧荆荚荛荞荟荠荡荣荤荦荨荫药莲莳莴获莸莹莺莼萝萤营萧萨蓝蓟蓣蓦蔷蔺蔼蕰蕴藓藴虏虑虽虾蚀蚁蚬蛊蛏蛰蛲蜕蜗蜡蝇蝼蝾衅衔补衬衮袄袅袜袭裆裈褛褴襕见观规觅视觇览觉觊觋觌觎觏觐觞訚誊计订讣认讥讦讧讨让讫讬训议讯记讱讲讳讴讶讷许讹论讼讽设访诀证诂诃评诅识诈诉诊诋词诏译诒诔试诗诘诙诚诛话诞诟诠诡询诣诤该详诧诨诫诬语诮误诰诱诲诳说诵请诸诹诺读诽课谀谁调谄谅谆谈谊谋谌谍谏谐谑谒谓谔谕谗谘谙谚谛谜谝谟谡谢谣谤谥谦谧谨谩谪谬谭谮谱谲谴谵谶贝贞负贡财责贤败货质贩贪贫贬购贮贯贰贱贲贳贴贵贷贸费贺贻贼贽贾贿赀赁赂赃资赆赈赉赋赌赍赎赏赐赑赔赖赘赙赚赛赝赞赟赠赡赢赵趋跃跄跸跻踌踬踯蹑蹒躏车轧轨轩转轭轮软轰轲轳轴轶轸轹轻轼载轾轿辂较辄辅辆辇辈辉辍辎辏辐辑输辔辕辖辗辘辙辩辫边辽达迁过迈运还这进远违连迟迳适选逊递逻遗邓邮邹邻郑郸酦酱酿释鉴銮錾针钉钊钏钐钓钗钜钝钞钟钢钣钤钥钦钧钩钮钰钱钲钳钴钵钺钻钾钿铁铂铃铄铅铆铇铉铊铍铎铓铔铗铙铛铜铠铢铣铦铨铫铭铮铰铳银铸铺铻链铿销锁锄锅锋锖错锚锜锡锢锣锤锥锦锭键锯锱锳锵锷锹锺锻锽锾镀镂镇镊镌镐镒镕镘镛镜镝镞镠镡镢镣镦镫镮镴长门闩闪闭问闯闰闲间闵闷闸闹闺闻闼闾阀阁阄阅阇阈阉阋阎阏阐阑阒阔阖阙队阳阴阵阶际陆陇陈陕陨险隐隽难雏雠雳雾霁霉霭靥鞑韦韩韬页顶顷项顺须顽顾顿颁颂颃预颅领颇颈颉颍颐频颔颕颖颗题颚颜额颞颠颢颤颦颧风飒飓飘飙飞飨饥饨饫饬饭饮饯饰饱饲饴饵饶饷饺饼饿馀馁馅馆馈馏馑馒馔马驭驯驰驱驳驴驶驷驹驻驼驽驾驿骀骁骂骄骆骇骈骉骊骋验骎骏骐骑骓骖骗骚骞骠骡骤骥骧髅鬓魇魉鱼鲁鲂鲆鲇鲈鲊鲋鲍鲑鲔鲙鲛鲜鲣鲤鲧鲨鲬鲭鲱鲲鲵鲶鲷鲸鲹鲻鲽鳁鳃鳅鳆鳇鳌鳍鳏鳔鳕鳖鳗鳞鳟鳢鸟鸠鸡鸢鸣鸥鸦鸨鸩鸪鸫鸭鸯鸰鸱鸳鸴鸵鸷鸽鸾鸿鹀鹃鹄鹅鹈鹉鹊鹎鹏鹑鹗鹘鹜鹞鹟鹡鹢鹤鹦鹧鹩鹪鹫鹬鹭鹰鹳麽黉黡黩黾齐齑齿龀龃龄龆龈龉龊龋龌龙龛龟冰姬擧濕獎梦泪气无吗听决况凉几啰坏够帮广挂涌犹盖睁粮绑网脏范谎赶踪锐后"
    private static let to = "乗乱亘亜仏来仮伝偽価倹児内両刹剰剣剤労勲励勧匀区巻却参呉呪唖単嘘噛厳嘱圏国囲円図団増堕圧塁壊壌壮壱寿奥奨粧嬢学寝実写寛宝将専対届属峰峡岳巌巣帯厠廃広庁弾弥弯彦径従徴徳恒悦恵悪悩惨応懐恋戦戯戸戻払抜拝挟挿掲掻揺捜掴択撃担拠拡摂撹収効勅叙数断晋晩昼曁暦暁曽会桝査条桟稜楡栄楽楼枢様横検桜権欧歓歩歳歴帰残殻殴毎気汚没渉涙浄浅渇溌渓温湿滞満潜渋沢済涛浜滝瀬湾焔灯焼営炉争為床犠状狭独猟獣献弁産画当畳疏痺痩痴発皐盗尽砕秘禄御禅礼祷税称稲頴穂穏穣竃窃粋粽絶糸経緑緒縁県縦総繋繍縄絵継続才繊欠缶群連聡声聴粛唇脱脳脚胆臓台与挙旧舎茘荘茎煙莱万蒋葱薫蔵芸薬芦処虚号蛍虫蝋蚕蛮装覚覧観触説謡証訳誉読変譲豊予猫弐売頼賛贋践軽輌転弁辞弁逓遙遅辺郷醋酔醗医醤醸釈舗録銭錬鉄鋳鉱閲関陥随険隠双雑鶏覇霊静顔顕余騒駆験駅髄体髪闘鼈鴎鹸塩麦麺麹黄黒黙点党斉斎歯齢竜亀劃撝擽棡樢樫瀇瀰筴籔紬絅綵繿讌賰钁靦鰆鰌鵁専業叢東糸両厳喪豊臨為麗挙麼義烏楽喬習郷書買虧亜産畝親褻億僅侖倉儀們衆優夥傴傘偉伝俥俔傷倫偽佇傭僉侶僥偵側僑儕儂儔儼倆儷倹債傾僂償儻儲儺兌蘭関興茲養獣岡軍農馮凍浄減湊鳳鳧凱撃鑿芻劃劉則剛創刪別剄剴剤剣劇勧務動勁労勢勲匱華協単売盧滷臥衛庁歴厲圧厭厠廂県靉靆発変畳嘆嚇呂噸啓呉吶嘸囈嘔唄員咼嗚嚀響唖譁喚嘖嗇囀齧嘯噴囁嚶囂団園囲図円聖壙場塊堅壇塢墳墜壟塁墾堊塒堝塹牆殻壺壼処備復頭夾奪奩奐奮獎粧婦媽嫗婁嬌嫺嬰嬋媼嬪孫寧実寵審憲宮寛賓対尋導爾塵嘗堯層屓嶼歳豈嶇崗嵐島嶺嶢崢巒嶮嶄嶸鞏幣帥師幃帳簾幟帯幀幗冪慶廬廡庫応廟廃廩開異張弾強帰録徹徠憶懺憂愾懐態慫憮悵愴総懌懇悪慟愷惻悩惲愨懸慳憫驚懲憊慚憚慣憤懾憖懣懶懍戔戯戦戸撲執拡捫掃揚擾撫摶搶護報擬揀擁撥択摯攣撻撓擠揮撈損換搗擲攬擱撹摂擺揺擯攤敵斂斎斬時曠暘曇顕暁曄暈暉暫曖術殺雑権楊極構樅棗櫪槍楓梟櫃檸梔柵標桟櫛棟櫨櫟欄樹様欒椏橈楨榿橋樺検槧橢欖榲櫚檻檳檣桜櫓櫞歓歟殲歿殤殞殫殯毀轂畢斃氈匯漢湯洶溝瀝淪滄滬濘滝瀘瀉溌沢涇潔窪浹漿澆濁測済瀏渾滸濃潯塗漣渦渙滌潤澗漲渋漬漸漁瀋滲潰濺滾満瀅濫浜灘瀟瀲瀾瀬瀕滅霊竃災燦煬燉錬熾爍爛燭煩焼燁燼熱煥燾愛爺牘牽犠犢獷狽獰獅獪獄猟蝟獺瑪環現璽琺瓏琿璉瑣瓊瓔甌電暢療瘧癘瘍癧瘡瘋痾癰痙癆癇瘻癩癬癲皚皺皸盞塩監盤瞼瞶瞞矚矯磯礬鉱碼磚硯礫礎碩硤磽磑確磧鹸禎禍離禿稈種積穢穏穡窮竅窯竄窩窺竇窶豎競篤筆筧箋籠篳篩籌籤篠簡簀篋簫簣簍籃籬籟糴類糶糲糞緊糾紆紅紂繊約級纊紀緯紜紘純紕紗綱納縦綸紛紙紋紡紵紐線紺紲練組紳細織終絆紹繹経紿絨結繞絎絵給絢絳絡絶絞統絹繍綏絛継績緒綾続綺緋綽縄維綿綬繃綢綯綣綜綻綰緑綴緇緘緬纜緲緝緞線縋緩締縷編緡縁縉縛縟縫縞纏縊繽縹縵縲纓縮繆纈繚繕繒繰罌羅罰罷羆羈翹聳聶聾職聹聯聡粛腸膚腎腫脹脅勝朧臚脛膠膾臍脳膿臠顔臘膕齶膩靦膃騰羶輿艤艦艙艫艱芸節蕪葦萇蒼苧蘇蘢蔦塋煢繭荊莢蕘蕎薈薺蕩栄葷犖蕁蔭薬蓮蒔萵獲蕕瑩鶯蓴蘿蛍営蕭薩藍薊蕷驀薔藺藹薀蘊蘚蘊虜慮雖蝦蝕蟻蜆蠱蟶蟄蟯蛻蝸蝋蠅螻蠑釁銜補襯袞襖嫋襪襲襠褌褸襤襴見観規覓視覘覧覚覬覡覿覦覯覲觴誾謄計訂訃認譏訐訌討譲訖託訓議訊記訒講諱謳訝訥許訛論訟諷設訪訣証詁訶評詛識詐訴診詆詞詔訳詒誄試詩詰詼誠誅話誕詬詮詭詢詣諍該詳詫諢誡誣語誚誤誥誘誨誑説誦請諸諏諾読誹課諛誰調諂諒諄談誼謀諶諜諫諧謔謁謂諤諭讒諮諳諺諦謎諞謨謖謝謡謗諡謙謐謹謾謫謬譚譖譜譎譴譫讖貝貞負貢財責賢敗貨質販貪貧貶購貯貫弐賤賁貰貼貴貸貿費賀貽賊贄賈賄貲賃賂贓資贐賑賚賦賭齎贖賞賜贔賠頼贅賻賺賽贋賛贇贈贍贏趙趨躍蹌蹕躋躊躓躑躡蹣躪車軋軌軒転軛輪軟轟軻轤軸軼軫轢軽軾載輊轎輅較輒輔輌輦輩輝輟輜輳輻輯輸轡轅轄輾轆轍弁辮辺遼達遷過邁運還這進遠違連遅逕適選遜逓邏遺鄧郵鄒隣鄭鄲醗醤醸釈鑑鑾鏨針釘釗釧釤釣釵鉅鈍鈔鐘鋼鈑鈐鑰欽鈞鉤鈕鈺銭鉦鉗鈷鉢鉞鑽鉀鈿鉄鉑鈴鑠鉛鉚鉋鉉鉈鈹鐸鋩錏鋏鐃鐺銅鎧銖銑銛銓銚銘錚鉸銃銀鋳舗鋙鎖鏗銷鎖鋤鍋鋒錆錯錨錡錫錮鑼錘錐錦錠鍵鋸錙鍈鏘鍔鍬鍾鍛鍠鍰鍍鏤鎮鑷鐫鎬鎰鎔鏝鏞鏡鏑鏃鏐鐔钁鐐鐓鐙鐶鑞長門閂閃閉問闖閏閑間閔悶閘鬧閨聞闥閭閥閣鬮閲闍閾閹鬩閻閼闡闌闃闊闔闕隊陽陰陣階際陸隴陳陝隕険隠雋難雛讎靂霧霽黴靄靨韃韋韓韜頁頂頃項順須頑顧頓頒頌頏預顱領頗頸頡潁頤頻頷頴頴顆題顎顔額顳顛顥顫顰顴風颯颶飄飆飛饗飢飩飫飭飯飲餞飾飽飼飴餌饒餉餃餅餓余餒餡館饋餾饉饅饌馬馭馴馳駆駁驢駛駟駒駐駝駑駕駅駘驍罵驕駱駭駢驫驪騁験駸駿騏騎騅驂騙騒騫驃騾驟驥驤髏鬢魘魎魚魯魴鮃鮎鱸鮓鮒鮑鮭鮪鱠鮫鮮鰹鯉鯀鯊鯒鯖鯡鯤鯢鯰鯛鯨鰺鯔鰈鰮鰓鰍鰒鰉鰲鰭鰥鰾鱈鼈鰻鱗鱒鱧鳥鳩鶏鳶鳴鴎鴉鴇鴆鴣鶇鴨鴦鴒鴟鴛鷽鴕鷙鴿鸞鴻鵐鵑鵠鵝鵜鵡鵲鵯鵬鶉鶚鶻鶩鷂鶲鶺鷁鶴鸚鷓鷯鷦鷲鷸鷺鷹鸛麼黌黶黷黽斉齏歯齔齟齢齠齦齬齪齲齷竜龕亀氷姫挙湿奨夢涙気無嗎聴決況涼幾囉壊夠幇広掛湧猶蓋睜糧縛網臓範謊趕蹤鋭後"
    private static let table: [Character: Character] = Dictionary(uniqueKeysWithValues: zip(from, to))

    static func normalize(_ text: String) -> String {
        String(text.map { table[$0] ?? $0 })
    }
}
