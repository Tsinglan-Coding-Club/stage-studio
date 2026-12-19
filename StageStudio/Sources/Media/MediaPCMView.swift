import AVFoundation

/// Retains decoded sample storage while exposing a frame range without copying
/// megabytes during seek, manual loop release, or music switching.
enum MediaPCMView {
    private final class Storage {
        let source: AVAudioPCMBuffer
        let memory: UnsafeMutableRawPointer
        let list: UnsafeMutablePointer<AudioBufferList>
        init(source: AVAudioPCMBuffer, from: Int64, count: Int64) {
            self.source = source
            let original = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
            let size = AudioBufferList.sizeInBytes(maximumBuffers: original.count)
            memory = .allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            memset(memory, 0, size)
            list = memory.bindMemory(to: AudioBufferList.self, capacity: 1)
            list.pointee.mNumberBuffers = UInt32(original.count)
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let stride = Int(source.format.streamDescription.pointee.mBytesPerFrame)
            for index in 0..<original.count {
                buffers[index] = AudioBuffer(mNumberChannels: original[index].mNumberChannels,
                    mDataByteSize: UInt32(Int(count) * stride),
                    mData: original[index].mData!.advanced(by: Int(from) * stride))
            }
        }
        deinit { memory.deallocate() }
    }
    static func slice(_ source: AVAudioPCMBuffer, from: Int64, to: Int64) -> AVAudioPCMBuffer? {
        guard from >= 0, to > from, to <= source.frameLength else { return nil }
        if from == 0 && to == source.frameLength { return source }
        let storage = Storage(source: source, from: from, count: to - from)
        let view = AVAudioPCMBuffer(pcmFormat: source.format, bufferListNoCopy: storage.list,
            deallocator: { [storage] _ in withExtendedLifetime(storage) {} })
        view?.frameLength = AVAudioFrameCount(to - from)
        return view
    }
}
