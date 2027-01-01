import Foundation
import Observation

/// 练歌模式：用正在用的播放器（VOX、音乐、QuickTime）来放，Pinkana 负责跳转、暂停
/// - 听一句，唱一句：放一句原唱，然后暂停同样长的时间让你自己唱（歌词照样逐字变色，给你当提示），
///   时间到了自动放下一句，不用动手
/// - 分段练习：自动把歌分成几段，唱完一段就停下，你自己选再来一遍还是继续下一段
/// - 卡拉 OK：整首歌放 AI 伴奏，从头唱到尾，中间不停
@MainActor
@Observable
final class PracticeSession {
    enum Mode: String, CaseIterable, Identifiable {
        case listenSing, section, karaoke

        /// 练歌里能选的两种；卡拉 OK 有自己单独的按钮，不在练歌里面
        static let practiceModes: [Mode] = [.listenSing, .section]
        var id: String { rawValue }

        @MainActor
        var title: String {
            switch self {
            case .listenSing: tr("听一句，唱一句", "Listen, then sing")
            case .section: tr("分段练习", "Sections")
            case .karaoke: tr("卡拉 OK", "Karaoke")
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
            if mode != .karaoke { UserDefaults.standard.set(mode.rawValue, forKey: "practiceMode") }
            guard isOn, mode != oldValue else { return }
            if oldValue == .karaoke {
                // 从卡拉 OK 换到别的练法：从刚才唱到的那句继续
                let now = monitor?.playerTime(at: .now) ?? 0
                leaveKaraoke(resume: true)
                line = nextSingable(from: LRCParser.currentIndex(in: lines, at: now) ?? 0)
            }
            if mode == .karaoke {
                let waiting = isYourTurn || isSectionDone
                phase = .listening
                accompaniment.stop()
                karaokeProblem = false
                beforeFirstLineEnds = true
                // 伴奏还没准备好之前，先接着放原曲
                if waiting { monitor?.setPlaying(true) }
                return
            }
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
    /// AI 伴奏里留多少原唱：0 = 纯伴奏。默认留一点，唱的时候有人带着
    var vocalLevel: Double {
        didSet {
            UserDefaults.standard.set(vocalLevel, forKey: "practiceVocalLevel")
            accompaniment.vocalLevel = vocalLevel
        }
    }
    /// 卡拉 OK：true = 原唱，false = 伴奏（和 KTV 的「原唱 / 伴唱」键一样）
    var karaokeOriginal = false {
        didSet { karaoke.vocalLevel = karaokeVocalTarget }
    }
    /// 卡拉 OK 首句导唱：第一句由原唱带着唱，唱完自动切成伴奏
    var karaokeGuide: Bool {
        didSet {
            UserDefaults.standard.set(karaokeGuide, forKey: "karaokeGuide")
            karaoke.vocalLevel = karaokeVocalTarget
        }
    }
    /// 第一句还没唱完（「首句导唱」的选项只在这段时间显示）
    private(set) var beforeFirstLineEnds = true
    /// 这一句的伴奏是从哪里来的（AI / 伴奏文件 / 左右声道相减 / 做不出来）
    private(set) var accompanimentSource: AccompanimentPlayer.Source?
    @ObservationIgnored private let accompaniment = AccompanimentPlayer()

    /// 卡拉 OK 正在由 Pinkana 放伴奏（播放器暂停着）
    private(set) var karaokeOn = false
    /// 伴奏文件打不开
    private(set) var karaokeProblem = false
    @ObservationIgnored private let karaoke = KaraokePlayer()
    @ObservationIgnored private var karaokeStarted = Date.distantPast

    weak var monitor: PlayerMonitor?
    private var timer: Timer?
    private var lastJump = Date.distantPast
    /// 播放位置从什么时候开始不在正在练的句子里（持续一会儿才算你自己拖了进度条）
    private var offRangeSince: Date?

    init() {
        let d = UserDefaults.standard
        mode = Self.savedPracticeMode
        vocalLevel = d.object(forKey: "practiceVocalLevel") as? Double ?? 0.2
        karaokeGuide = d.bool(forKey: "karaokeGuide")
        accompaniment.vocalLevel = vocalLevel
    }

    // MARK: - 工具栏上的两个按钮

    /// 上次用的是哪种练法
    private static var savedPracticeMode: Mode {
        let saved = Mode(rawValue: UserDefaults.standard.string(forKey: "practiceMode") ?? "") ?? .listenSing
        return saved == .karaoke ? .listenSing : saved
    }

    var isPractising: Bool { isOn && mode != .karaoke }
    var isKaraoke: Bool { isOn && mode == .karaoke }

    func setPractising(_ on: Bool) { on ? open(Self.savedPracticeMode) : stop() }
    func setKaraoke(_ on: Bool) { on ? open(.karaoke) : stop() }

    /// 没开就打开；已经开着另一种（练歌 ↔ 卡拉 OK），就直接换过去
    private func open(_ newMode: Mode) {
        finished = false
        mode = newMode
        if !isOn { start() }
    }

    // MARK: - 卡拉 OK

    /// 卡拉 OK 放到第几秒；没在放就是 nil
    var karaokeTime: Double? { karaokeOn ? karaoke.time : nil }
    var karaokePlaying: Bool { karaoke.isPlaying }
    /// 接手多久了：刚接手时播放器还没来得及暂停，不算你自己又按了播放
    var karaokeAge: Double { Date().timeIntervalSince(karaokeStarted) }

    func karaokeToggle() {
        if karaoke.isPlaying { karaoke.pause() } else { karaoke.play(from: karaoke.time) }
    }

    func karaokeSeek(to seconds: Double) { karaoke.move(to: seconds) }

    /// 现在该不该有人声：选了原唱，或者首句导唱还没唱完
    private var karaokeVocalTarget: Double {
        karaokeOriginal || (karaokeGuide && beforeFirstLineEnds) ? 1 : 0
    }

    /// 第一句真正的歌词什么时候唱完
    private var firstLineEnd: Double {
        guard let first = lines.firstIndex(where: { !Self.isCredit($0) }) else { return 0 }
        return endTime(first...first)
    }

    /// 歌词最前面常有「作词：某某」「歌名 - 歌手」这样的行，不算第一句
    private static func isCredit(_ line: LyricLine) -> Bool {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return true }
        if text.prefix(14).contains(where: { $0 == ":" || $0 == "：" }) { return true }
        return line.time < 5 && text.contains(" - ")
    }

    private func updateFirstLine() {
        let before = karaoke.time < firstLineEnd
        if before != beforeFirstLineEnds { beforeFirstLineEnds = before }
    }

    /// 伴奏准备好了：让播放器暂停，从头开始放伴奏
    private func enterKaraoke(_ stems: SongStems) {
        guard let monitor else { return }
        guard karaoke.load(stems) else {
            karaokeProblem = true
            return
        }
        monitor.setPlaying(false)
        karaokeOn = true
        karaokeStarted = Date()
        karaoke.play(from: 0)
        updateFirstLine()
        karaoke.vocalLevel = karaokeVocalTarget
        monitor.showKaraokeState()
    }

    /// 结束卡拉 OK。resume：让播放器从刚才唱到的地方接着放
    private func leaveKaraoke(resume: Bool) {
        guard karaokeOn else { return }
        let time = karaoke.time, wasPlaying = karaoke.isPlaying
        karaoke.pause()
        karaokeOn = false
        if resume { monitor?.takeBack(at: time, playing: wasPlaying) }
    }

    private func karaokeTick(_ song: NowPlaying) {
        StemLibrary.shared.prepare(song.fileURL)
        guard karaokeOn else {
            if !karaokeProblem, StemLibrary.shared.status == .ready,
               let stems = StemLibrary.shared.stems(for: song.fileURL) {
                enterKaraoke(stems)
            }
            return
        }
        karaoke.recoverIfNeeded()
        // 第一句唱完：原唱用 0.2 秒淡出，换成伴奏
        updateFirstLine()
        let target = karaokeVocalTarget, level = karaoke.vocalLevel
        if level != target {
            karaoke.vocalLevel = level < target ? min(level + 0.5, target) : max(level - 0.5, target)
        }
        if karaoke.isPlaying, karaoke.isAtEnd {
            // 整首唱完：播放器停在开头，不自动跳下一首
            leaveKaraoke(resume: false)
            monitor?.takeBack(at: 0, playing: false)
            finished = true
            stop()
        }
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
        if mode == .karaoke { return nil }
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
        accompanimentSource = nil
        StemLibrary.shared.retryIfFailed()
        line = nextSingable(from: index)
        section = sectionIndex(containing: line)
        karaokeProblem = false
        beforeFirstLineEnds = true
        if mode != .karaoke { restartRound() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// songChanged：播放器已经在放别的歌了，不要再去动它的进度
    func stop(songChanged: Bool = false) {
        let wasYourTurn = isYourTurn || isSectionDone
        leaveKaraoke(resume: !songChanged)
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
        if mode == .karaoke {
            monitor?.seek(to: max(lines[index].time - 0.3, 0))
            return
        }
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
        guard isOn, let monitor, let song = monitor.currentSong else { return }
        if mode == .karaoke {
            karaokeTick(song)
            return
        }
        guard let range else { return }

        // 在后台准备 AI 伴奏（练歌时才下载好模型的，也会从这里开始）
        if mode == .listenSing { StemLibrary.shared.prepare(song.fileURL) }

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
        case .karaoke:
            break      // 卡拉 OK 在上面的 karaokeTick 里处理，不会走到这里
        case .section:
            phase = .sectionDone(at: Date())
        case .listenSing:
            let length = end - start
            phase = .yourTurn(started: Date(), from: start, guideEnd: end - 0.05,
                              until: Date().addingTimeInterval(length + 0.8))
            // 轮到你唱：放这句的伴奏，你跟着伴奏唱
            accompanimentSource = accompaniment.play(
                song: song.fileURL, title: song.title,
                stems: StemLibrary.shared.stems(for: song.fileURL), from: start, to: end)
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
