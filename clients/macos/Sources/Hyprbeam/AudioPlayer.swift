import AVFoundation
import HyprbeamCore
import os

/// Plays the host's sound on the Mac's current output.
final class AudioPlayer {
  let queue = AudioBufferQueue()
  private let decoder = OpusDecoder()  // connection queue only
  private let engine = AVAudioEngine()
  private let source: AVAudioSourceNode
  private let format = AVAudioFormat(standardFormatWithSampleRate: OpusDecoder.sampleRate, channels: 2)!
  private var observer: NSObjectProtocol?
  private let isOn = OSAllocatedUnfairLock(initialState: false)

  /// From 0 to 1. Use it from the main thread.
  var volume = 1.0 { didSet { if observer != nil { applyVolume() } } }

  init() {
    source = AVAudioSourceNode(format: format) { [queue] _, _, frames, list in
      let channels = UnsafeMutableAudioBufferListPointer(list)
      guard channels.count == 2, let left = channels[0].mData, let right = channels[1].mData else { return noErr }
      queue.pull(left: left.assumingMemoryBound(to: Float.self), right: right.assumingMemoryBound(to: Float.self), frames: Int(frames))
      return noErr
    }
    engine.attach(source)
  }

  /// Start playing, and follow the output when headphones come and go. Use it from the main thread.
  func start() {
    guard observer == nil else { return }
    queue.clear()
    isOn.withLock { $0 = true }
    observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
      self?.run()
    }
    run()
  }

  /// Stop playing. `start()` goes on with what comes then.
  func stop() {
    isOn.withLock { $0 = false }
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
    engine.stop()
  }

  /// Decode one packet, unless the sound is off. Use it from the connection queue.
  func play(_ packet: Data) {
    guard isOn.withLock({ $0 }) else { return }
    if let samples = decoder?.decode(packet), !samples.isEmpty { queue.push(samples) }
  }

  /// Squared, as ears hear steps in loudness by their ratio.
  private func applyVolume() { engine.mainMixerNode.outputVolume = Float(volume * volume) }

  private func run() {
    engine.stop()
    engine.connect(source, to: engine.mainMixerNode, format: format)
    applyVolume()
    do { try engine.start() } catch { StreamController.log.error("no sound: \(error.localizedDescription, privacy: .public)") }
  }
}
