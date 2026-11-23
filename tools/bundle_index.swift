// Converts a meaning index the app built (~/Library/Application Support/Anthem/semantic-<ID>-<N>.f32)
// into the half-precision copy shipped in Resources/Index, named with the embedding model revision.
// Usage: swift tools/bundle_index.swift <path to .f32>
import Foundation
import NaturalLanguage

let src = URL(fileURLWithPath: CommandLine.arguments[1])
let data = try Data(contentsOf: src)
let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
let half = floats.map(Float16.init)
let rev = NLEmbedding.currentSentenceEmbeddingRevision(for: .english)
let name = src.deletingPathExtension().lastPathComponent + "-r\(rev).f16"
let dir = URL(fileURLWithPath: "Resources/Index", isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
try half.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name)) }
var worst: Float = 0
for i in floats.indices { worst = max(worst, abs(floats[i] - Float(half[i]))) }
print("wrote Resources/Index/\(name): \(half.count / 512) verses, max rounding error \(worst)")
