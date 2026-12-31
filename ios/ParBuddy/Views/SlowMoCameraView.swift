import AVFoundation
import SwiftUI
import UIKit

/// High-frame-rate (240 / 120 / 60 fps @ 1080p) iPhone camera recorder for Shot Tracer.
/// Locks exposure & focus when recording starts (and on tap) so the background never flickers,
/// and shows a down-the-line lower-third ball framing guide.
struct SlowMoCameraView: View {
    let onFinished: (URL?) -> Void
    @StateObject private var controller = SlowMoCaptureController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SlowMoCameraPreview(session: controller.session) { devicePoint in
                controller.lockFocusAndExposure(at: devicePoint)
            }
            .ignoresSafeArea()

            // Lower-third ball alignment reticle
            GeometryReader { geo in
                VStack {
                    Spacer()
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                            .foregroundStyle(PBTheme.emerald.opacity(0.65))
                            .frame(width: geo.size.width * 0.44, height: geo.size.height * 0.14)
                        Circle()
                            .stroke(PBTheme.emerald, lineWidth: 2)
                            .frame(width: 24, height: 24)
                    }
                    .padding(.bottom, geo.size.height * 0.16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .allowsHitTesting(false)

            VStack(spacing: 12) {
                // Top HUD: Close + FPS badge + AE/AF lock status
                HStack {
                    Button {
                        controller.stopSession()
                        onFinished(nil)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Text("\(controller.activeFPS) FPS · 1080p")
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundStyle(PBTheme.emerald)
                        if controller.aeAfLocked {
                            Text("AE/AF LOCK")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(PBTheme.amber)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.65), in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                // On-screen framing tip
                Text("Prop the phone down the line, hands-height, ball in the lower third.")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.58), in: Capsule())
                    .padding(.horizontal, 20)

                Spacer()

                if let error = controller.errorMessage {
                    Text(error)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.coral)
                        .padding(.horizontal, 16)
                }

                // Record button + elapsed timer
                VStack(spacing: 10) {
                    if controller.isRecording {
                        Text(String(format: "REC %.1fs", controller.elapsed))
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Color.red.opacity(0.85), in: Capsule())
                    }
                    Button {
                        if controller.isRecording {
                            controller.stopRecording()
                        } else {
                            controller.startRecording()
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(.white, lineWidth: 4)
                                .frame(width: 74, height: 74)
                            if controller.isRecording {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.red)
                                    .frame(width: 30, height: 30)
                            } else {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 60, height: 60)
                            }
                        }
                    }
                    .accessibilityLabel(controller.isRecording ? "Stop recording" : "Start slow-mo recording")
                }
                .padding(.bottom, 34)
            }
        }
        .onAppear {
            controller.onRecorded = { url in
                controller.stopSession()
                onFinished(url)
            }
            controller.configureAndStart()
        }
        .onDisappear {
            controller.stopSession()
        }
    }
}

final class SlowMoCaptureController: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    @Published var activeFPS: Int = 60
    @Published var isRecording = false
    @Published var aeAfLocked = false
    @Published var elapsed: Double = 0
    @Published var errorMessage: String?

    var onRecorded: ((URL?) -> Void)?

    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoDevice: AVCaptureDevice?
    private let queue = DispatchQueue(label: "parbuddy.slowmo.capture")
    private var timer: Timer?
    private var recordStart = Date()

    func configureAndStart() {
        queue.async { [weak self] in
            self?.setupSession()
        }
    }

    func stopSession() {
        timer?.invalidate()
        timer = nil
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func setupSession() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let videoInput = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(videoInput) else {
            DispatchQueue.main.async { self.errorMessage = "Back camera is unavailable." }
            return
        }
        session.addInput(videoInput)
        videoDevice = device

        if let audio = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audio),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }

        // Select the highest supported frame rate (240 -> 120 -> 60 fps) at 1080p.
        let chosenFPS = selectBestHighFPSFormat(for: device)
        DispatchQueue.main.async { self.activeFPS = chosenFPS }

        if let conn = movieOutput.connection(with: .video), conn.isVideoOrientationSupported {
            conn.videoOrientation = .portrait
        }
        session.startRunning()
    }

    private func selectBestHighFPSFormat(for device: AVCaptureDevice) -> Int {
        var bestFormat: AVCaptureDevice.Format?
        var bestFPS: Double = 30.0
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            // Prefer 1080p (1920x1080) formats
            guard dims.width == 1920 && dims.height == 1080 else { continue }
            for range in format.videoSupportedFrameRateRanges {
                let capped = min(240.0, range.maxFrameRate)
                if capped > bestFPS {
                    bestFPS = capped
                    bestFormat = format
                }
            }
        }
        guard let format = bestFormat else { return 60 }
        let targetFPS = bestFPS >= 239 ? 240 : (bestFPS >= 119 ? 120 : (bestFPS >= 59 ? 60 : Int(bestFPS)))
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(targetFPS))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
            return targetFPS
        } catch {
            return 60
        }
    }

    func lockFocusAndExposure(at devicePoint: CGPoint? = nil) {
        queue.async { [weak self] in
            guard let device = self?.videoDevice else { return }
            do {
                try device.lockForConfiguration()
                if let pt = devicePoint {
                    if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = pt }
                    if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = pt }
                }
                if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
                if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
                device.unlockForConfiguration()
                DispatchQueue.main.async { self?.aeAfLocked = true }
            } catch {}
        }
    }

    func startRecording() {
        lockFocusAndExposure()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("parbuddy-slowmo-\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: url)
        queue.async { [weak self] in
            guard let self else { return }
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async {
                self.isRecording = true
                self.recordStart = Date()
                self.elapsed = 0
                self.timer?.invalidate()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.elapsed = Date().timeIntervalSince(self.recordStart)
                }
            }
        }
    }

    func stopRecording() {
        timer?.invalidate()
        timer = nil
        queue.async { [weak self] in
            self?.movieOutput.stopRecording()
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        DispatchQueue.main.async {
            self.isRecording = false
            if let error {
                self.errorMessage = error.localizedDescription
                self.onRecorded?(nil)
            } else {
                self.onRecorded?(outputFileURL)
            }
        }
    }
}

private struct SlowMoCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onTap = onTap
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        var onTap: ((CGPoint) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let loc = gesture.location(in: self)
            let devicePt = previewLayer.captureDevicePointConverted(fromLayerPoint: loc)
            onTap?(devicePt)
        }
    }
}
