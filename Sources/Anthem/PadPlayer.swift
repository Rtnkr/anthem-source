import AVFoundation
import CoreAudio

/// Plays the pad straight from Anthem, with no DAW and no MIDI setup: either a built-in warm pad (root, fifth and octave of
/// the key, from the Mac's own instrument bank) or the operator's own recordings, one file per key. A new key fades in while
/// the old one fades out. The sound goes to any output, e.g. a mixer's USB channels, so it reaches the desk like any instrument.
@MainActor
final class PadPlayer {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let spellings: [String: Int] = [
        "C": 0, "B#": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3, "E": 4, "FB": 4, "E#": 5, "F": 5,
        "F#": 6, "GB": 6, "G": 7, "G#": 8, "AB": 8, "A": 9, "A#": 10, "BB": 10, "B": 11, "CB": 11,
    ]

    /// "Pad C#.wav", "Worship Pad - Db.m4a", "F sharp.aif", "Em pad.wav" → 0…11; nil when the name names no key.
    /// The last key-like word wins, so "A Warm Pad - E.wav" is E.
    nonisolated static func key(forFileName name: String) -> Int? {
        let base = (name as NSString).deletingPathExtension.uppercased()
            .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "B")
        let words = base.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "#") }).map(String.init)
        var found: Int?
        for (i, w) in words.enumerated() {
            var t = w
            if i + 1 < words.count { if words[i + 1] == "SHARP" { t += "#" } else if words[i + 1] == "FLAT" { t += "B" } }
            for suffix in ["MAJOR", "MINOR", "MAJ", "MIN", "M"] where t.count > suffix.count && t.hasSuffix(suffix) {
                t = String(t.dropLast(suffix.count)); break
            }
            if let k = spellings[t] { found = k }
        }
        return found
    }

    static let audioTypes: Set<String> = ["wav", "aif", "aiff", "m4a", "mp3", "caf", "flac"]

    /// The pad file for each key found in the folder.
    nonisolated static func files(in folder: URL) -> [Int: URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [Int: URL] = [:]
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where audioTypes.contains(url.pathExtension.lowercased()) {
            if let k = key(forFileName: url.lastPathComponent), out[k] == nil { out[k] = url }
        }
        return out
    }

    private let engine = AVAudioEngine()
    private let players = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    private let sampler = AVAudioUnitSampler()
    private var samplerReady = false
    private var held: [UInt8] = []
    private var current = 0
    private var fade: Task<Void, Never>?
    private var appliedOutput = ""
    /// The key playing now, nil when silent.
    private(set) var playing: Int?
    var volume: Float = 0.8 {
        didSet {
            if fade == nil, playing != nil { players[current].volume = volume }
            sampler.overallGain = Self.decibels(volume)
        }
    }
    private static func decibels(_ v: Float) -> Float { v <= 0.001 ? -90 : 20 * log10(v) }

    init() {
        players.forEach { engine.attach($0) }
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)
    }

    enum Source: Equatable { case builtIn, files(URL?) }

    /// Starts the pad for `key` (fading from the one playing). `firstChannel` is the first of the two output channels
    /// (0 = 1-2, 2 = 3-4…), for a mixer whose USB return for the pad isn't on 1-2. Returns a message when it can't.
    func play(key: Int, source: Source, outputUID: String?, firstChannel: Int = 0, fadeSeconds: Double = 3) -> String? {
        if key == playing { return nil }
        if let problem = route(outputUID, firstChannel) { return problem }
        guard case .files(let folder) = source else { return playBuiltIn(key) }
        guard let folder else { return "Choose the folder with your pad recordings in Settings → Remote & Pads." }
        guard let url = Self.files(in: folder)[key] else { return "No pad file for \(Self.names[key]) in \(folder.lastPathComponent)." }
        releaseBuiltIn()
        let buffer: AVAudioPCMBuffer
        do {
            let file = try AVAudioFile(forReading: url)
            // shortcut: a pad is held in memory, capped at 10 minutes (a long drone loops from the start after that).
            let frames = AVAudioFrameCount(min(file.length, AVAudioFramePosition(file.processingFormat.sampleRate * 600)))
            guard let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return "Couldn't open \(url.lastPathComponent)." }
            try file.read(into: b, frameCount: frames)
            buffer = b
        } catch { return "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)" }

        let old = players[current], next = players[1 - current]
        next.stop()
        engine.connect(next, to: engine.mainMixerNode, format: buffer.format)
        next.volume = 0
        next.scheduleBuffer(buffer, at: nil, options: .loops)
        if !engine.isRunning {
            do { try engine.start() } catch { return "The pad couldn't start: \(error.localizedDescription)" }
        }
        next.play()
        current = 1 - current
        playing = key
        crossfade(from: old, to: next, seconds: fadeSeconds)
        return nil
    }

    /// The built-in pad: General MIDI "Warm Pad" from the Mac's own instrument bank, holding root, fifth and octave.
    /// The new notes start before the old ones are let go; the patch's own slow attack and release make the crossfade.
    private func playBuiltIn(_ key: Int) -> String? {
        if !samplerReady {
            let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
            do {
                try sampler.loadSoundBankInstrument(at: bank, program: 89, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
                samplerReady = true
            } catch { return "The built-in pad sound couldn't load: \(error.localizedDescription)" }
            sampler.overallGain = Self.decibels(volume)
        }
        if !engine.isRunning {
            do { try engine.start() } catch { return "The pad couldn't start: \(error.localizedDescription)" }
        }
        fade?.cancel(); fade = nil
        players.forEach { $0.stop() }                    // a recording that was playing gives way
        let notes = [48, 55, 60].map { UInt8($0 + key) }   // C3 G3 C4 for C
        notes.forEach { sampler.startNote($0, withVelocity: 72, onChannel: 0) }
        held.filter { !notes.contains($0) }.forEach { sampler.stopNote($0, onChannel: 0) }
        held = notes
        playing = key
        return nil
    }

    private func releaseBuiltIn() {
        held.forEach { sampler.stopNote($0, onChannel: 0) }
        held = []
    }

    /// Fades the pad out.
    func stop(fadeSeconds: Double = 3) {
        guard playing != nil else { return }
        playing = nil
        releaseBuiltIn()
        crossfade(from: players[current], to: nil, seconds: fadeSeconds)
    }

    private func stopNow() {
        fade?.cancel(); fade = nil
        players.forEach { $0.stop() }
        releaseBuiltIn()
        playing = nil
    }

    /// Points the pad at an output device and channel pair; the device can only change while the engine is stopped.
    private func route(_ uid: String?, _ firstChannel: Int) -> String? {
        let want = "\(uid ?? "default")#\(firstChannel)"
        guard want != appliedOutput else { return nil }
        stopNow()
        engine.stop()
        appliedOutput = want
        guard let unit = engine.outputNode.audioUnit else { return nil }
        let device = uid.flatMap { u in AudioDevices.outputs().first { $0.uid == u } }
        if uid != nil, device == nil { return "The pad's output device isn't connected. Pick another in Settings → Remote & Pads." }
        var id = device?.id ?? AudioDevices.defaultOutputID() ?? 0
        if id != 0 {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        // Channel map: device channel n plays the pad's channel map[n] (-1 = silent). Left/right land on the chosen pair.
        let count = max(device.map { AudioDevices.outputChannelCount($0.id) } ?? 2, 2)
        var map = [Int32](repeating: -1, count: count)
        let first = min(max(firstChannel, 0), count - 2)
        map[first] = 0; map[first + 1] = 1
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, &map, UInt32(MemoryLayout<Int32>.size * map.count))
        if status != noErr { Log.write("pad: channel map not applied (\(status))") }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        return nil
    }

    private func crossfade(from old: AVAudioPlayerNode?, to new: AVAudioPlayerNode?, seconds: Double) {
        fade?.cancel()
        let startOld = old?.volume ?? 0
        fade = Task { [weak self] in
            let steps = max(1, Int(seconds * 30))
            for i in 1...steps {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                let t = Float(i) / Float(steps)
                old?.volume = startOld * (1 - t)
                new?.volume = self.volume * t
            }
            old?.stop()
            self?.fade = nil
        }
    }

    /// The key a song is most likely in, from its chords: the most frequent chord root (the first one breaks ties).
    /// Used when the song has no key set. nil when the lyrics carry no chords.
    nonisolated static func key(fromChords lyrics: String) -> Int? {
        var counts = [Int](repeating: 0, count: 12), first: [Int: Int] = [:], n = 0
        func add(_ chord: String) {
            guard ChordPro.isChord(chord), let k = PadMIDI.program(forKey: String(chord.prefix(2))) else { return }
            counts[k] += 1; if first[k] == nil { first[k] = n }; n += 1
        }
        let bracket = try? NSRegularExpression(pattern: #"\[([^\]]+)\]"#)
        for line in lyrics.split(separator: "\n").map(String.init) {
            if ChordPro.isChordOnlyLine(line) {
                line.split(separator: " ").forEach { add(String($0)) }
            } else if let bracket {
                for m in bracket.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    if let r = Range(m.range(at: 1), in: line) { add(String(line[r])) }
                }
            }
        }
        guard n > 0, let best = counts.max(), best > 0 else { return nil }
        return (0..<12).filter { counts[$0] == best }.min { (first[$0] ?? .max) < (first[$1] ?? .max) }
    }
}
