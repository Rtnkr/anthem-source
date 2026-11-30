import CoreMIDI
import Foundation

/// Sends a MIDI Program Change when a song goes live, so MainStage (or any pad player) switches to that song's key.
/// Program 0–11 = C, C#, D … B. Build 12 pad patches in that order and the pad follows the service with no one touching it.
final class PadMIDI {
    private var client = MIDIClientRef(), source = MIDIEndpointRef(), out = MIDIPortRef()

    /// The Mac's IAC Driver buses (Audio MIDI Setup › MIDI Studio › IAC Driver › Device is online): Logic always lists them as inputs.
    private var iacBuses: [MIDIEndpointRef] {
        (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.filter {
            var n: Unmanaged<CFString>?; MIDIObjectGetStringProperty($0, kMIDIPropertyDisplayName, &n)
            return (n?.takeRetainedValue() as String?)?.contains("IAC") == true
        }
    }
    var hasIAC: Bool { !iacBuses.isEmpty }

    /// "Bb", "F#m", "A minor" → 0…11 (the root; a minor key uses its own root). nil when it isn't a key.
    static func program(forKey key: String?) -> Int? {
        let k = (key ?? "").trimmingCharacters(in: .whitespaces)
        guard let letter = k.first?.uppercased(), let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][letter] else { return nil }
        let acc = k.dropFirst().first
        return (base + (acc == "#" || acc == "♯" ? 1 : acc == "b" || acc == "♭" ? -1 : 0) + 12) % 12
    }

    /// Virtual source named "Anthem": MainStage lists it as a MIDI input with no setup.
    func send(program: Int, channel: Int = 0) { emit([UInt8(0xC0 | (channel & 15)), UInt8(program & 127)]) }

    /// Logic Pro: hold the new root, then release the old one, so the pad crossfades instead of gapping.
    func play(key: Int, octave: Int, replacing old: Int?, channel: Int = 0) {
        func note(_ k: Int) -> UInt8 { UInt8(min(max(12 * (octave + 1) + k, 0), 127)) }
        emit([UInt8(0x90 | (channel & 15)), note(key), 100])
        if let old, old != key { emit([UInt8(0x80 | (channel & 15)), note(old), 0]) }
    }

    /// Logic Pro audio drones: CC (base + key) = 127 turns that track's Solo on, 0 turns the old one off. Learn each CC onto a Solo button.
    func solo(key: Int, base: Int, replacing old: Int?, channel: Int = 0) {
        emit([UInt8(0xB0 | (channel & 15)), UInt8((base + key) & 127), 127])
        if let old, old != key { emit([UInt8(0xB0 | (channel & 15)), UInt8((base + old) & 127), 0]) }
    }

    func cc(_ number: Int, _ value: Int, channel: Int = 0) { emit([UInt8(0xB0 | (channel & 15)), UInt8(number & 127), UInt8(value & 127)]) }

    /// Lets go of a held root note (pads switched off, or Anthem quitting), so nothing keeps sounding.
    func release(key: Int, octave: Int, channel: Int = 0) {
        emit([UInt8(0x80 | (channel & 15)), UInt8(min(max(12 * (octave + 1) + key, 0), 127)), 0])
    }

    /// Why MIDI can't be sent (CoreMIDI refused to set up), or nil when it works.
    private(set) var setupError: String?

    /// Creates the "Anthem" MIDI input now, so Logic and MainStage list it as soon as they open, not only after the
    /// first song has gone live.
    @discardableResult func prepare() -> Bool {
        if source != 0 { return true }
        guard setupError == nil else { return false }       // tried once and failed: don't retry on every message
        var status = MIDIClientCreate("Anthem" as CFString, nil, nil, &client)
        if status == noErr { status = MIDISourceCreate(client, "Anthem" as CFString, &source) }
        if status == noErr { status = MIDIOutputPortCreate(client, "Anthem out" as CFString, &out) }
        guard status == noErr else { source = 0; setupError = "MIDI couldn't start (error \(status))."; return false }
        return true
    }

    private func emit(_ bytes: [UInt8]) {
        guard prepare() else { return }
        var list = MIDIPacketList()
        let p = MIDIPacketListInit(&list)
        _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, p, 0, bytes.count, bytes)
        MIDIReceived(source, &list)
        for bus in iacBuses { MIDISend(out, bus, &list) }
    }
}
