// Generate an original short, two-tone PCM WAV for the critical battery alert.
// Run by build-app.sh; no third-party audio assets or tools are needed.
import Foundation

guard CommandLine.arguments.count == 2 else {
    fatalError("Usage: generate-alert-sound.swift output.wav")
}

let rate = 16000
let tones: [(frequency: Double, duration: Double)] = [(740, 0.18), (0, 0.065), (550, 0.24)]
var pcm = Data()
for tone in tones {
    let count = Int(Double(rate) * tone.duration)
    for i in 0..<count {
        let t = Double(i) / Double(rate)
        let envelope = max(0, min(1, min(t / 0.012, (tone.duration - t) / 0.045)))
        let sample = Int16((sin(2 * Double.pi * tone.frequency * t) * envelope * 0.30 * 32767).rounded())
        var little = sample.littleEndian
        withUnsafeBytes(of: &little) { pcm.append(contentsOf: $0) }
    }
}

var wav = Data()
func ascii(_ value: String) { wav.append(contentsOf: value.utf8) }
func u16(_ value: UInt16) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) }
}
func u32(_ value: UInt32) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) }
}

ascii("RIFF")
u32(UInt32(36 + pcm.count))
ascii("WAVE")
ascii("fmt ")
u32(16)
u16(1) // PCM
u16(1) // mono
u32(UInt32(rate))
u32(UInt32(rate * 2))
u16(2)
u16(16)
ascii("data")
u32(UInt32(pcm.count))
wav.append(pcm)
try wav.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
