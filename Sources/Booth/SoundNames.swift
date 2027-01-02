import BoothSound

/// Booth's own audio buffer. Newer macOS SDKs also have a CoreAudio `AudioBuffer`, and a name declared in this module wins
/// over both imports, so `AudioBuffer` in the app always means this one.
typealias AudioBuffer = BoothSound.AudioBuffer
