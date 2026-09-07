import AVFoundation
import Foundation

/// Reads an audio file and converts it to the 16 kHz mono Float32 buffer the
/// transcribers expect — the same shape AudioCapture produces from the mic.
enum AudioFileLoader {
    enum LoadError: Error {
        case unreadable(String)
        case converterCreationFailed
    }

    static func load16kMono(path: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let inFormat = file.processingFormat
        guard file.length > 0 else { return [] }
        guard
            let inBuffer = AVAudioPCMBuffer(
                pcmFormat: inFormat,
                frameCapacity: AVAudioFrameCount(file.length)
            )
        else {
            throw LoadError.unreadable(path)
        }
        try file.read(into: inBuffer)

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioCapture.targetSampleRate,
            channels: 1,
            interleaved: false
        )!

        if inFormat.sampleRate == targetFormat.sampleRate,
            inFormat.channelCount == 1,
            inFormat.commonFormat == .pcmFormatFloat32,
            let data = inBuffer.floatChannelData
        {
            return Array(UnsafeBufferPointer(start: data[0], count: Int(inBuffer.frameLength)))
        }

        guard let converter = AVAudioConverter(from: inFormat, to: targetFormat) else {
            throw LoadError.converterCreationFailed
        }

        let ratio = targetFormat.sampleRate / inFormat.sampleRate
        let chunkCapacity = AVAudioFrameCount(Double(inBuffer.frameLength) * ratio) + 1024

        nonisolated(unsafe) var supplied = false
        nonisolated(unsafe) let source = inBuffer
        let inputBlock: AVAudioConverterInputBlock = { _, status in
            if supplied {
                status.pointee = .endOfStream
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return source
        }

        var samples: [Float] = []
        while true {
            guard
                let outBuffer = AVAudioPCMBuffer(
                    pcmFormat: targetFormat,
                    frameCapacity: chunkCapacity
                )
            else {
                throw LoadError.converterCreationFailed
            }
            var error: NSError?
            let status = converter.convert(to: outBuffer, error: &error, withInputFrom: inputBlock)
            if status == .error {
                throw error ?? LoadError.converterCreationFailed
            }
            if let data = outBuffer.floatChannelData, outBuffer.frameLength > 0 {
                samples.append(
                    contentsOf: UnsafeBufferPointer(start: data[0], count: Int(outBuffer.frameLength))
                )
            }
            if status == .endOfStream || outBuffer.frameLength == 0 {
                break
            }
        }
        return samples
    }
}