import SwiftUI

/// 显示一句歌词。style 为 nil 时不注音；否则按"上方小字"或"括号"注音（日文标假名，中文标拼音）
/// sung 不为 nil 时是卡拉 OK 模式：已经唱过的部分像 KTV 一样，从左到右慢慢换成 sungColor
struct FuriganaText: View {
    let text: String
    var fontSize: Double = 17
    var weight: Font.Weight = .regular
    var color: Color = .primary
    var style: RubyStyle? = .inline
    var design: Font.Design = .default
    /// 卡拉 OK：已经唱到第几个字（可以是小数，例如 3.4 = 第 4 个字唱了 40%）；nil = 不高亮
    var sung: Double? = nil
    var sungColor: Color = .pink
    /// AI 听音校对出来的读音（位置按这一行的字数算）
    var fixes: [ReadingFix] = []

    private var font: Font {
        Self.lyricFont(size: fontSize, weight: weight, design: design, japanese: Furigana.isJapanese(text))
    }

    /// 歌词字体：系统字体的「圆体」「衬线」对汉字和假名不起作用，所以换成苹果自带的中日文字体
    /// 日文：明朝体 = ヒラギノ明朝，圆体 = ヒラギノ丸ゴ；中文：衬线 = 宋体（Songti SC），圆体 = 圆体（Yuanti SC，没装就用系统圆体）
    static func lyricFont(size: Double, weight: Font.Weight, design: Font.Design, japanese: Bool) -> Font {
        switch design {
        case .serif:
            return .custom(japanese ? "Hiragino Mincho ProN" : "Songti SC", size: size).weight(weight)
        case .rounded:
            if japanese {
                return .custom("Hiragino Maru Gothic ProN", size: size).weight(weight)
            }
            if NSFont(name: "Yuanti SC", size: 12) != nil {
                return .custom("Yuanti SC", size: size).weight(weight)
            }
            return .system(size: size, weight: weight, design: .rounded)
        default:
            return .system(size: size, weight: weight)
        }
    }

    var body: some View {
        let segments = Self.applying(fixes, to: Furigana.annotate(text))
        let useAbove = style == .above || (style == .inline && Furigana.isChinese(text))

        Group {
            if style == nil || !segments.contains(where: { $0.reading != nil }) {
                // 没有要注音的字（例如英文）：当普通文字显示，太长时会自动换行
                plainStyle
            } else if useAbove {
                aboveStyle(segments)
            } else {
                inlineStyle(segments)
            }
        }
        // 卡拉 OK：文字先画成白色，再由 KaraokeRenderer 染成"原色 / 唱过的颜色"
        .modifier(KaraokeModifier(sung: sung, base: color, highlight: sungColor))
    }

    /// 把 AI 听出来的读音换进去：位置刚好对上一段汉字就直接换；
    /// 对上一段里的一部分（例如一个字），就把那一段拆开再换
    static func applying(_ fixes: [ReadingFix], to segments: [RubySegment]) -> [RubySegment] {
        guard !fixes.isEmpty else { return segments }
        var result: [RubySegment] = []
        var position = 0
        for segment in segments {
            let length = segment.base.count
            let range = position..<(position + length)
            defer { position += length }
            guard let fix = fixes.first(where: { $0.from >= range.lowerBound && $0.upTo <= range.upperBound }) else {
                result.append(segment)
                continue
            }
            if fix.from == range.lowerBound && fix.upTo == range.upperBound {
                result.append(RubySegment(base: segment.base, reading: fix.reading))
            } else {
                // 拆成：前面没改的 + 改的那几个字 + 后面没改的（拆开的部分不标读音，免得标错）
                let chars = Array(segment.base)
                let a = fix.from - position, b = fix.upTo - position
                if a > 0 { result.append(RubySegment(base: String(chars[..<a]), reading: nil)) }
                result.append(RubySegment(base: String(chars[a..<b]), reading: fix.reading))
                if b < chars.count { result.append(RubySegment(base: String(chars[b...]), reading: nil)) }
            }
        }
        return result
    }

    /// 卡拉 OK 模式下文字用白色（再由渲染器染色）；平时直接用原色
    private var inkColor: Color { sung == nil ? color : .white }

    // MARK: - 给每个字标上"第几个字"，渲染器靠它决定染多少

    /// 一段文字：每个字单独标位置（start 起，每字 1）
    private func indexed(_ string: String, start: Int, opacity: Double = 1) -> Text {
        guard sung != nil else {
            return Text(string).foregroundColor(inkColor.opacity(opacity))
        }
        var result = Text("")
        for (k, ch) in string.enumerated() {
            result = result + Text(String(ch))
                .foregroundColor(inkColor.opacity(opacity))
                .customAttribute(KaraokeIndex(start: Double(start + k), length: 1))
        }
        return result
    }

    /// 读音（假名 / 拼音）：跟着它上面的汉字一起染色，按比例分到每个读音字母上
    private func indexedReading(_ reading: String, baseStart: Int, baseLength: Int, opacity: Double = 1) -> Text {
        guard sung != nil else {
            return Text(reading).foregroundColor(inkColor.opacity(opacity))
        }
        let chars = Array(reading)
        let step = Double(baseLength) / Double(max(chars.count, 1))
        var result = Text("")
        for (k, ch) in chars.enumerated() {
            result = result + Text(String(ch))
                .foregroundColor(inkColor.opacity(opacity))
                .customAttribute(KaraokeIndex(start: Double(baseStart) + step * Double(k), length: step))
        }
        return result
    }

    /// 每一段在原文里从第几个字开始
    private func offsets(_ segments: [RubySegment]) -> [Int] {
        var result: [Int] = []
        var position = 0
        for segment in segments {
            result.append(position)
            position += segment.base.count
        }
        return result
    }

    // MARK: - 不注音

    private var plainStyle: some View {
        indexed(text, start: 0)
            .font(font)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 括号样式的纯文字版本，例如「隠(かく)して」，用来估算宽度
    static func inlineString(_ text: String) -> String {
        Furigana.annotate(text).map { segment in
            segment.reading.map { "\(segment.base)(\($0))" } ?? segment.base
        }.joined()
    }

    // MARK: - 上方小字：漢字上面标假名

    @ViewBuilder
    private func aboveStyle(_ segments: [RubySegment]) -> some View {
        // 拼音比汉字宽，要占自己的位置；假名比较窄，可以浮在汉字上方
        let usesPinyin = segments.contains { $0.reading.map(Self.isLatin) ?? false }
        let hasReading = segments.contains { $0.reading != nil }
        let rubySize = fontSize * (usesPinyin ? 0.42 : 0.5)
        let rubyFont = Self.lyricFont(size: rubySize, weight: weight, design: design, japanese: !usesPinyin)
        let starts = offsets(segments)

        if usesPinyin {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    if let reading = segment.reading {
                        VStack(spacing: 0) {
                            indexedReading(reading, baseStart: starts[index], baseLength: segment.base.count)
                                .font(rubyFont)
                                .lineLimit(1)
                                .fixedSize()
                            indexed(segment.base, start: starts[index])
                                .font(font)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.horizontal, fontSize * 0.04)
                    } else {
                        indexed(segment.base, start: starts[index])
                            .font(font)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    indexed(segment.base, start: starts[index])
                        .font(font)
                        .lineLimit(1)
                        .fixedSize()
                        // 假名浮在汉字上方，比汉字宽时可以稍微超出，不会把后面的字挤开
                        .overlay(alignment: .top) {
                            if let reading = segment.reading {
                                indexedReading(reading, baseStart: starts[index], baseLength: segment.base.count)
                                    .font(rubyFont)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .offset(y: -rubySize * 1.15)
                            }
                        }
                }
            }
            .padding(.top, hasReading ? rubySize * 1.15 : 0)   // 给上方的假名留位置
        }
    }

    /// 读音是不是拼音（拉丁字母）
    nonisolated private static func isLatin(_ reading: String) -> Bool {
        reading.unicodeScalars.first.map { $0.value < 0x3000 } ?? false
    }

    // MARK: - 括号：漢字(かな)

    private func inlineStyle(_ segments: [RubySegment]) -> some View {
        var result = Text("")
        for (segment, start) in zip(segments, offsets(segments)) {
            result = result + indexed(segment.base, start: start)
            if let reading = segment.reading {
                // 括号里的假名颜色稍淡，方便区分；括号跟着假名一起染色
                result = result + indexedReading("(\(reading))", baseStart: start,
                                                 baseLength: segment.base.count, opacity: 0.7)
            }
        }
        return result
            .font(font)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - 卡拉 OK 渲染

/// 记在每个字上：它在整句里的位置（第几个字，占多长）
struct KaraokeIndex: TextAttribute {
    let start: Double
    let length: Double
}

/// sung 不为 nil 时才套上卡拉 OK 渲染器
private struct KaraokeModifier: ViewModifier {
    let sung: Double?
    let base: Color
    let highlight: Color

    func body(content: Content) -> some View {
        if let sung {
            content.textRenderer(KaraokeRenderer(sung: sung, base: base, highlight: highlight))
        } else {
            content
        }
    }
}

/// 像 KTV 一样：每个字先画成原色，再把"已经唱过的部分"从左到右盖上高亮色
struct KaraokeRenderer: TextRenderer {
    var sung: Double
    let base: Color
    let highlight: Color

    var animatableData: Double {
        get { sung }
        set { sung = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                // 文字本来是白色，用"颜色相乘"染成想要的颜色（透明度也会保留）
                var normal = context
                normal.addFilter(.colorMultiply(base))
                normal.draw(run)

                guard let index = run[KaraokeIndex.self] else { continue }
                let fraction = min(max((sung - index.start) / max(index.length, 0.001), 0), 1)
                guard fraction > 0 else { continue }

                let bounds = run.typographicBounds.rect
                var sungPart = context
                // 只露出左边唱过的那一截（上下多留一点，避免切到字的边）
                sungPart.clip(to: Path(CGRect(x: bounds.minX - 1,
                                              y: bounds.minY - bounds.height,
                                              width: bounds.width * fraction + (fraction >= 1 ? 2 : 0),
                                              height: bounds.height * 3)))
                sungPart.addFilter(.colorMultiply(highlight))
                sungPart.draw(run)
            }
        }
    }
}
