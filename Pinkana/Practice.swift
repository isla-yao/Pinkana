import Foundation
import Observation

/// 练歌模式：用正在用的播放器（VOX、音乐、QuickTime）来放，Pinkana 负责跳转、暂停
/// - 听一句，唱一句：放一句原唱，然后暂停同样长的时间让你自己唱（歌词照样逐字变色，给你当提示），
///   时间到了自动放下一句，不用动手
/// - 分段练习：自动把歌分成几段，唱完一段就停下，你自己选再来一遍还是继续下一段
@MainActor
@Observable
final class PracticeSession {
    enum Mode: String, CaseIterable, Identifiable {
        case listenSing, section
        var id: String { rawValue }

        @MainActor
        var title: String {
            switch self {
            case .listenSing: tr("听一句，唱一句", "Listen, then sing")
            case .section: tr("分段练习", "Sections")
            }
        }
    }

    enum Phase: Equatable {
        /// 正在放原唱
        case listening
        /// 轮到你唱：播放器暂停，歌词按原来的速度变色给你当提示（最多走到 guideEnd，不会跑到下一句）
        case yourTurn(started: Date, from: Double, guideEnd: Double, until: Date)
        /// 分段练习：这段唱完了，停下来等你选「再来一遍」还是「继续下一段」
        case sectionDone(at: Date)
    }

    /// 播放器收到暂停命令要一点时间，提前这么多秒发出去，才不会唱到下一句
    private static let pauseLead = 0.15

    /// 自动分出来的一段
    struct Section: Identifiable, Equatable {
        let id: Int
        let range: ClosedRange<Int>
        /// 这段的歌词在别的段里也出现过 → 多半是副歌
        let isChorus: Bool
    }

    private(set) var isOn = false
    var mode: Mode = .listenSing {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "practiceMode")
            guard isOn, mode != oldValue else { return }
            if mode == .section { section = sectionIndex(containing: line) }
            restartRound()
        }
    }
    /// 正在练第几句
    private(set) var line = 0
    private(set) var phase: Phase = .listening
    /// 正在练第几段（分段练习）
    private(set) var section = 0
    /// 整首练完了
    private(set) var finished = false
    /// 听一句唱一句：轮到你唱时放伴奏（关掉就是安静地等你唱）
    var withAccompaniment: Bool {
        didSet {
            UserDefaults.standard.set(withAccompaniment, forKey: "practiceAccompaniment")
            if !withAccompaniment { accompaniment.stop() }
        }
    }
    /// 这一句的伴奏是从哪里来的（伴奏文件 / 自动去人声 / 做不出来）
    private(set) var accompanimentSource: AccompanimentPlayer.Source?
    @ObservationIgnored private let accompaniment = AccompanimentPlayer()

    weak var monitor: PlayerMonitor?
    private var timer: Timer?
    private var lastJump = Date.distantPast
    /// 播放位置从什么时候开始不在正在练的句子里（持续一会儿才算你自己拖了进度条）
    private var offRangeSince: Date?

    init() {
        let d = UserDefaults.standard
        mode = Mode(rawValue: d.string(forKey: "practiceMode") ?? "") ?? .listenSing
        withAccompaniment = d.object(forKey: "practiceAccompaniment") as? Bool ?? true
    }

    // MARK: - 给界面用的

    private var lines: [LyricLine] { monitor?.lyricLines ?? [] }

    /// 自动分段：间奏（空行，或者两句之间隔了很久）的地方切开
    /// 歌词没变就不重新算（AI 校准完时间会变，那时重新分）
    var sections: [Section] {
        let current = lines
        let key = current.reduce(Double(current.count)) { $0 + $1.time + ($1.sungUntil ?? 0) }
        if key != cachedKey {
            cachedKey = key
            cachedSections = Self.makeSections(current)
        }
        return cachedSections
    }
    @ObservationIgnored private var cachedKey: Double = -1
    @ObservationIgnored private var cachedSections: [Section] = []

    /// 正在练的句子范围
    var range: ClosedRange<Int>? {
        guard isOn, !lines.isEmpty else { return nil }
        if mode == .section {
            let all = sections
            return all.indices.contains(section) ? all[section].range : nil
        }
        return lines.indices.contains(line) ? line...line : nil
    }

    var isYourTurn: Bool {
        if case .yourTurn = phase { return true }
        return false
    }

    /// 轮到你唱时，还剩几秒
    func secondsLeft(at date: Date) -> Double {
        if case .yourTurn(_, _, _, let until) = phase { return max(until.timeIntervalSince(date), 0) }
        return 0
    }

    var isSectionDone: Bool {
        if case .sectionDone = phase { return true }
        return false
    }

    /// 轮到你唱时，歌词按原唱的速度往前走（逐字变色当提示）
    func guideTime(at date: Date) -> Double? {
        if case .yourTurn(let started, let from, let guideEnd, _) = phase {
            return min(from + date.timeIntervalSince(started), guideEnd)
        }
        return nil
    }

    // MARK: - 开始、结束、换句

    /// 开始练歌：从正在唱的那句（或者那句所在的段）开始
    func start() {
        guard let monitor, !lines.isEmpty else { return }
        let now = monitor.playerTime(at: .now) ?? 0
        let index = LRCParser.currentIndex(in: lines, at: now) ?? 0
        isOn = true
        finished = false
        line = nextSingable(from: index)
        section = sectionIndex(containing: line)
        restartRound()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        let wasYourTurn = isYourTurn || isSectionDone
        isOn = false
        phase = .listening
        accompaniment.stop()
        timer?.invalidate()
        timer = nil
        if wasYourTurn { monitor?.setPlaying(true) }
    }

    /// 点了某一句：从这句开始练（分段练习就练这句所在的段）
    func select(line index: Int) {
        guard lines.indices.contains(index) else { return }
        finished = false
        line = index
        section = sectionIndex(containing: index)
        restartRound()
    }

    func select(section index: Int) {
        let all = sections
        guard all.indices.contains(index) else { return }
        section = index
        line = all[index].range.lowerBound
        restartRound()
    }

    /// 这段唱完后：再来一遍
    func repeatSection() {
        restartRound()
    }

    /// 这段唱完后：继续下一段
    func continueToNextSection() {
        let all = sections
        guard section + 1 < all.count else {
            finished = true
            stop()
            return
        }
        select(section: section + 1)
    }

    func previous() {
        if mode == .section {
            select(section: max(section - 1, 0))
        } else {
            var i = line - 1
            while i > 0, lines[i].text.trimmingCharacters(in: .whitespaces).isEmpty { i -= 1 }
            select(line: max(i, 0))
        }
    }

    func next() {
        if mode == .section {
            select(section: min(section + 1, sections.count - 1))
        } else if line + 1 < lines.count {
            select(line: nextSingable(from: line + 1))
        }
    }

    // MARK: - 每 0.1 秒检查一次

    private func tick() {
        guard isOn, let monitor, let song = monitor.currentSong, let range else { return }

        // 轮到你唱：等时间到了，或者你按了空格（播放器又开始放了），就放下一句
        // 这段唱完、停着等你选：你按了空格（播放器又开始放了）就当作继续下一段
        if case .sectionDone(let at) = phase {
            if song.isPlaying && Date().timeIntervalSince(at) > 1 {
                phase = .listening
                continueToNextSection()
            }
            return
        }

        if case .yourTurn(let started, _, _, let until) = phase {
            let pressedPlay = song.isPlaying && Date().timeIntervalSince(started) > 1
            if pressedPlay || Date() >= until {
                phase = .listening
                accompaniment.stop()
                nextLine()
            }
            return
        }

        // 刚跳过去时，播放器要过一会儿才报告新位置，这段时间先不检查
        guard song.isPlaying, Date().timeIntervalSince(lastJump) > 1.5,
              let time = monitor.playerTime(at: .now)
        else { return }

        let start = startTime(range), end = endTime(range)

        // 自己拖了进度条、跳到别的地方（持续 1 秒以上都不在这句里）：跟着你走，从那里继续练
        if time < start - 1.5 || time > end + 1.5 {
            let since = offRangeSince ?? Date()
            offRangeSince = since
            if Date().timeIntervalSince(since) > 1, let index = LRCParser.currentIndex(in: lines, at: time) {
                line = nextSingable(from: index)
                section = sectionIndex(containing: line)
                offRangeSince = nil
            }
            return
        }
        offRangeSince = nil

        guard time >= end - Self.pauseLead else { return }
        monitor.setPlaying(false)
        switch mode {
        case .section:
            phase = .sectionDone(at: Date())
        case .listenSing:
            let length = end - start
            phase = .yourTurn(started: Date(), from: start, guideEnd: end - 0.05,
                              until: Date().addingTimeInterval(length + 0.8))
            // 轮到你唱：放这句的伴奏，你跟着伴奏唱
            if withAccompaniment {
                accompanimentSource = accompaniment.play(song: song.fileURL, title: song.title, from: start, to: end)
            }
        }
    }

    /// 你唱完了：接着放下一句
    private func nextLine() {
        let following = nextSingable(from: line + 1)
        guard following < lines.count, following > line else {
            // 最后一句也唱完了
            finished = true
            stop()
            return
        }
        line = following
        section = sectionIndex(containing: line)
        jumpToStart()
        monitor?.setPlaying(true)
    }

    private func restartRound() {
        let wasYourTurn = isYourTurn || isSectionDone
        phase = .listening
        accompaniment.stop()
        jumpToStart()
        if wasYourTurn || monitor?.currentSong?.isPlaying == false { monitor?.setPlaying(true) }
    }

    private func jumpToStart() {
        guard let range else { return }
        lastJump = Date()
        offRangeSince = nil
        monitor?.seek(to: startTime(range))
    }

    // MARK: - 时间

    /// 从第一句开头稍微提前一点开始，第一个字不会被切掉；但不能早到把上一句的尾巴也放进来
    private func startTime(_ range: ClosedRange<Int>) -> Double {
        let i = range.lowerBound
        var start = lines[i].time - 0.3
        if i > 0, let previousEnd = lines[i - 1].words?.last?.end {
            start = max(start, previousEnd + 0.05)
        }
        return max(min(start, lines[i].time), 0)
    }

    /// 最后一句唱完的时间：有 AI 时间就用最后一个字唱完的时间，最晚在下一句开始前一点点
    private func endTime(_ range: ClosedRange<Int>) -> Double {
        let i = range.upperBound
        let next = lines.indices.contains(i + 1)
            ? lines[i + 1].time
            : (monitor?.currentSong?.duration ?? .infinity)
        if let lastWord = lines[i].words?.last?.end {
            return min(lastWord + 0.15, next - 0.1)
        }
        return next - 0.3
    }

    /// 跳过空行（间奏）
    private func nextSingable(from index: Int) -> Int {
        var i = index
        while i < lines.count, lines[i].text.trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
        return min(i, max(lines.count - 1, 0))
    }

    private func sectionIndex(containing index: Int) -> Int {
        sections.firstIndex { $0.range.contains(index) } ?? 0
    }

    // MARK: - 自动分段

    static func makeSections(_ lines: [LyricLine]) -> [Section] {
        guard !lines.isEmpty else { return [] }
        var ranges: [ClosedRange<Int>] = []
        var first: Int?
        for i in lines.indices {
            let empty = lines[i].text.trimmingCharacters(in: .whitespaces).isEmpty
            if empty {
                if let f = first { ranges.append(f...(i - 1)); first = nil }
                continue
            }
            if first == nil { first = i }
            // 和下一句之间是不是间奏：有 AI 时间就看唱完到下一句隔了多久，没有就看两句开头隔了多久
            if i + 1 < lines.count {
                let gap = lines[i].sungUntil.map { lines[i + 1].time - $0 } ?? (lines[i + 1].time - lines[i].time - 6)
                if gap > 3, let f = first { ranges.append(f...i); first = nil }
            }
        }
        if let f = first { ranges.append(f...(lines.count - 1)) }

        // 一段太长（比如整首都没有间奏），每 4 句切一段
        var split: [ClosedRange<Int>] = []
        for r in ranges {
            if r.count <= 8 { split.append(r); continue }
            var s = r.lowerBound
            while s <= r.upperBound {
                split.append(s...min(s + 3, r.upperBound))
                s += 4
            }
        }

        // 副歌：这段大部分歌词在别的段里也出现过
        func key(_ t: String) -> String { t.filter { !$0.isWhitespace && !$0.isPunctuation } }
        let texts = split.map { r in r.map { key(lines[$0].text) } }
        return split.enumerated().map { n, r in
            let others = Set(texts.enumerated().filter { $0.offset != n }.flatMap(\.element))
            let repeated = texts[n].filter { !$0.isEmpty && others.contains($0) }.count
            return Section(id: n, range: r, isChorus: repeated * 2 >= max(texts[n].count, 1) && texts[n].count >= 2)
        }
    }
}
