import AppKit
import ScreenCaptureKit

/// Records the presentation timestamps of changed frames of this QA window. No images are
/// encoded or written during measurement. An idle/unchanged compositor frame is excluded.
final class ScrollFrameSample: NSObject, SCStreamOutput {
    private let queue = DispatchQueue(label: "dev.gazelee.NyaEH.qa.scroll-frames")
    private var timestamps: [Double] = []
    @MainActor private var stream: SCStream?

    @MainActor func start(_ window: NSWindow) async throws {
        let (filter, config) = try await WindowFrames.source(for: window)
        config.width = 400
        config.height = Int(400 * window.frame.height / window.frame.width)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        let source = SCStream(filter: filter, configuration: config, delegate: nil)
        try source.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await source.startCapture()
        stream = source
    }

    @MainActor func stop() async throws {
        try await stream?.stopCapture()
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let attachment = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              attachment[.status] as? Int == SCFrameStatus.complete.rawValue else { return }
        timestamps.append(sample.presentationTimeStamp.seconds)
    }

    static func hostTime() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func milliseconds(between start: Double, and end: Double) -> [Double] {
        queue.sync {
            let frames = timestamps.filter { (start...end).contains($0) }
            return zip(frames.dropFirst(), frames).map { ($0 - $1) * 1000 }
        }
    }

    @MainActor static func mainCPUSeconds() throws -> Double {
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        var info = thread_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { throw NSError(domain: NSMachErrorDomain, code: Int(status)) }
        let seconds = Double(info.user_time.seconds) + Double(info.system_time.seconds)
        return seconds + (Double(info.user_time.microseconds) + Double(info.system_time.microseconds)) / 1_000_000
    }
}
