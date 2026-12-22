import SwiftUI

/// 显示一句歌词。style 为 nil 时不注音；否则按"上方小字"或"括号"注音（日文标假名，中文标拼音）
struct FuriganaText: View {
    let text: String
    var fontSize: Double = 17
    var weight: Font.Weight = .regular
    var color: Color = .primary
    var style: RubyStyle? = .inline
    var design: Font.Design = .default

    var body: some View {
        switch style {
        case .none:
            Text(text)
                .font(.system(size: fontSize, weight: weight, design: design))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        case .above:
            aboveStyle(Furigana.annotate(text))
        case .inline:
            // 中文拼音固定标在头顶；括号样式只给日文用
            if Furigana.isChinese(text) {
                aboveStyle(Furigana.annotate(text))
            } else {
                inlineStyle(Furigana.annotate(text))
            }
        }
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

        if usesPinyin {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    if let reading = segment.reading {
                        VStack(spacing: 0) {
                            Text(reading)
                                .font(.system(size: rubySize, weight: weight, design: design))
                                .lineLimit(1)
                                .fixedSize()
                            Text(segment.base)
                                .font(.system(size: fontSize, weight: weight, design: design))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .padding(.horizontal, fontSize * 0.04)
                    } else {
                        Text(segment.base)
                            .font(.system(size: fontSize, weight: weight, design: design))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
            .foregroundStyle(color)
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Text(segment.base)
                        .font(.system(size: fontSize, weight: weight, design: design))
                        .lineLimit(1)
                        .fixedSize()
                        // 假名浮在汉字上方，比汉字宽时可以稍微超出，不会把后面的字挤开
                        .overlay(alignment: .top) {
                            if let reading = segment.reading {
                                Text(reading)
                                    .font(.system(size: rubySize, weight: weight, design: design))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .offset(y: -rubySize * 1.15)
                            }
                        }
                }
            }
            .padding(.top, hasReading ? rubySize * 1.15 : 0)   // 给上方的假名留位置
            .foregroundStyle(color)
        }
    }

    /// 读音是不是拼音（拉丁字母）
    nonisolated private static func isLatin(_ reading: String) -> Bool {
        reading.unicodeScalars.first.map { $0.value < 0x3000 } ?? false
    }

    // MARK: - 括号：漢字(かな)

    private func inlineStyle(_ segments: [RubySegment]) -> some View {
        var result = AttributedString()
        for segment in segments {
            result += AttributedString(segment.base)
            if let reading = segment.reading {
                var part = AttributedString("(\(reading))")
                part.foregroundColor = color.opacity(0.7)   // 括号里的假名颜色稍淡，方便区分
                result += part
            }
        }
        return Text(result)
            .font(.system(size: fontSize, weight: weight, design: design))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
