import AVFoundation
import AVKit
import UIKit

/// Shows overlay pictures in a Picture-in-Picture window that floats over other apps.
final class PiPController: NSObject, ObservableObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    let displayLayer = AVSampleBufferDisplayLayer()
    private var pip: AVPictureInPictureController?
    private let receiver = FrameReceiver()
    let logs = LogStore()
    let brain = Brain()
    private var lastImage: UIImage?
    private var keepAlive: Timer?

    @Published var isActive = false
    @Published var isPossible = false
    @Published var lastUpdate: Date?
    @Published var readerConnected = false
    @Published var listening = false
    private var possibleObservation: NSKeyValueObservation?

    override init() {
        super.init()
        displayLayer.videoGravity = .resizeAspect
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)

        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: displayLayer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.requiresLinearPlayback = true
        pip = controller
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            DispatchQueue.main.async { self?.isPossible = c.isPictureInPicturePossible }
        }

        receiver.onImage = { [weak self] img in
            DispatchQueue.main.async {
                self?.lastImage = img
                self?.lastUpdate = Date()
                self?.enqueue(img)
            }
        }
        receiver.onLog = { [weak self] line in self?.logs.append(line); self?.brain.learn(from: line) }
        brain.sendParams = { [weak self] data in self?.receiver.send(type: 3, data) }
        receiver.onConnect = { [weak self] in self?.brain.pushParams() }
        receiver.onStatus = { [weak self] n in DispatchQueue.main.async { self?.readerConnected = n > 0 } }
        receiver.onListening = { [weak self] ok in DispatchQueue.main.async { self?.listening = ok } }
        receiver.start()
        enqueue(Self.placeholder())
        keepAlive = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.displayLayer.status == .failed { self.displayLayer.flush() }
            self.enqueue(self.lastImage ?? Self.placeholder())
        }
    }

    func start() {
        try? AVAudioSession.sharedInstance().setActive(true)
        pip?.startPictureInPicture()
    }

    func stop() { pip?.stopPictureInPicture() }

    private func enqueue(_ image: UIImage) {
        guard let sb = Self.sampleBuffer(from: image) else { return }
        if displayLayer.status == .failed { displayLayer.flush() }
        displayLayer.enqueue(sb)
    }

    static func placeholder() -> UIImage {
        let size = CGSize(width: 960, height: 470)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in
            UIColor(white: 0.09, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 46, weight: .bold), .foregroundColor: UIColor.white]
            ("AimLine" as NSString).draw(at: CGPoint(x: 36, y: 110), withAttributes: a)
            let b: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor(white: 0.8, alpha: 1)]
            ("Waiting for the screen reader. Start the broadcast." as NSString).draw(at: CGPoint(x: 36, y: 185), withAttributes: b)
        }
    }

    static func sampleBuffer(from image: UIImage) -> CMSampleBuffer? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
                                    kCVPixelBufferCGImageCompatibilityKey as String: true,
                                    kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let fmt = format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                        presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: fmt,
                                                       sampleTiming: &timing, sampleBufferOut: &sb) == noErr, let s = sb else { return nil }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true) as? [NSMutableDictionary], let d = arr.first {
            d[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        return s
    }

    // MARK: AVPictureInPictureControllerDelegate
    func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) { isActive = true }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) { isActive = false }

    // MARK: AVPictureInPictureSampleBufferPlaybackDelegate
    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion: @escaping () -> Void) { completion() }
}
