import AVFoundation
import PhotosUI
import SwiftUI

/// Takes photos of a meal and sends them with an optional note. Photos picked from the library are sent at once.
struct CanopyPhotoScreen: View {
    /// Whether what is sent can include a note.
    var takesNote = true
    /// Switches to scanning a barcode.
    var onBarcode: (() -> Void)?
    let onCancel: () -> Void
    let onSubmit: (_ photos: [Data], _ note: String) -> Void

    private struct Photo: Identifiable {
        let id = UUID()
        /// Already shrunk for upload.
        let data: Data
        let image: UIImage
        /// Read on this iPhone, which never uses a Pro estimate.
        let isLabel: Bool
    }

    private static let limit = AIFoodPhotoService.maxImagesPerRequest

    @State private var id = UUID()
    private let camera = CanopyCamera.shared
    @State private var loading: Task<Void, Never>?
    @State private var photos: [Photo] = []
    /// The photo on screen. Nil while the camera is.
    @State private var shownID: UUID?
    @State private var note = ""
    @State private var isTorchOn = false
    @State private var isCapturing = false
    @State private var isLoading = false
    @State private var isChoosing = false
    @State private var chosen: [PhotosPickerItem] = []
    @State private var problem: String?
    @FocusState private var isWriting: Bool
    @Environment(\.scenePhase) private var scenePhase

    private var isFull: Bool { photos.count >= Self.limit }
    private var shown: Photo? { photos.first { $0.id == shownID } }

    /// A note or a second photo needs an estimate, even with a label.
    private var status: String? {
        guard let left = CanopyAIAccess.shared.leftText else { return nil }
        return photos.count == 1 && photos[0].isLabel && note.isEmpty ? "Clear labels are free" : left
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                picture.ignoresSafeArea()
                VStack(spacing: 16) {
                    if let problem {
                        Text(problem)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .glassEffect(.regular, in: .capsule)
                            .transition(.opacity)
                    }
                    if let status, !isWriting {
                        Text(status)
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                    }
                    if shown == nil { cameraControls } else { photoControls }
                }
            }
            .background(.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(closeLabel, systemImage: "xmark", role: shown == nil ? nil : .destructive, action: close)
                        .tint(shown == nil ? .white : .red)
                }
                if shown == nil, camera.hasTorch {
                    ToolbarItem(placement: .topBarTrailing) { CanopyLightButton(isOn: $isTorchOn) }
                }
            }
            .canopyCameraChrome()
        }
        .tint(.white)
        .statusBarHidden()
        // Swiping down closes the camera, but never with photos that haven't been sent.
        .canopySwipeToClose(isAllowed: photos.isEmpty && !isCapturing && !isLoading)
        .animation(.snappy, value: photos.map(\.id))
        .animation(.snappy, value: shownID)
        .animation(.snappy, value: problem)
        .photosPicker(
            isPresented: $isChoosing,
            selection: $chosen,
            maxSelectionCount: max(Self.limit - photos.count, 1),
            selectionBehavior: .ordered,
            matching: .images
        )
        .task { await camera.start(for: id) }
        .onChange(of: chosen) { _, items in
            guard !items.isEmpty else { return }
            chosen = []
            loading = Task { await load(items) }
        }
        .onChange(of: scenePhase) { _, phase in
            // The camera may have been allowed in Settings, and iOS turns the light off in the background.
            if phase == .active { Task { await camera.start(for: id) } } else { isTorchOn = false }
        }
        .onChange(of: isTorchOn) { _, isOn in camera.setTorch(isOn) }
        .task(id: problem) {
            guard let problem else { return }
            AccessibilityNotification.Announcement(problem).post()
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self.problem = nil }
        }
        .onDisappear {
            loading?.cancel()
            camera.stop(for: id)
        }
    }

    // MARK: - Photos

    private func takePhoto() async {
        guard camera.state == .ready, !isCapturing, !isFull else { return }
        isCapturing = true
        defer { isCapturing = false }
        Haptics.impact(.medium)
        problem = nil
        if let data = try? await camera.capture(), await add(data) {
            isTorchOn = false
        } else {
            problem = "That photo didn't save. Try again."
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        isLoading = true
        defer { isLoading = false }
        problem = nil
        // With nothing taken yet, choosing photos is all there is to do, so they go straight to AI.
        let sendsAtOnce = photos.isEmpty
        // Closing while the library is still sliding away can be ignored by iOS.
        async let libraryClosed: Void? = try? await Task.sleep(for: .milliseconds(450))
        var failed = 0
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), await add(data, shows: !sendsAtOnce) else {
                failed += 1
                continue
            }
        }
        await libraryClosed
        guard !Task.isCancelled else { return }
        if sendsAtOnce {
            if failed == 0 { return submit() }
            shownID = photos.last?.id
        }
        if failed > 0 { problem = failed == 1 ? "One photo couldn't be opened." : "\(failed) photos couldn't be opened." }
    }

    private func add(_ data: Data, shows: Bool = true) async -> Bool {
        let prepared = await Task.detached(priority: .userInitiated) { AIJobImagePreparer.prepared(data)?.data }.value
        guard let prepared, let image = UIImage(data: prepared) else { return false }
        guard !isFull else { return true }
        let access = CanopyAIAccess.shared
        let isLabel = access.leftText != nil && access.phone == .ready ? await OnDeviceNutritionReader.isLabel(prepared) : false
        guard !isFull else { return true }
        let photo = Photo(data: prepared, image: image, isLabel: isLabel)
        photos.append(photo)
        if shows { shownID = photo.id }
        return true
    }

    private var closeLabel: String { shown != nil ? "Delete photo" : photos.isEmpty ? "Close" : "Back to photos" }

    /// Steps back once: from a photo to the one before it or the camera, and from an empty camera out.
    private func close() {
        isWriting = false
        if let shown {
            Haptics.removal()
            photos.removeAll { $0.id == shown.id }
            shownID = photos.last?.id
        } else if let last = photos.last {
            Haptics.impact(.light)
            isTorchOn = false
            shownID = last.id
        } else {
            Haptics.impact(.light)
            loading?.cancel()
            onCancel()
        }
    }

    private func submit() {
        guard !photos.isEmpty else { return }
        onSubmit(photos.map(\.data), note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Picture

    private var picture: some View {
        ZStack {
            Color.black
            // In place before the camera starts: connecting it afterwards makes the camera start over.
            CanopyCameraPreview(preview: camera.preview)
                .opacity(camera.state != .ready ? 0 : isCapturing ? 0.4 : 1)
                .animation(.easeOut(duration: 0.2), value: camera.state)
                .accessibilityHidden(true)
            if shown == nil {
                if camera.state == .denied || camera.state == .missing {
                    CanopyCameraUnavailable(isDenied: camera.state == .denied)
                } else {
                    framing
                }
            }
            if let shown {
                Color.black
                    .overlay {
                        Image(uiImage: shown.image)
                            .resizable()
                            .aspectRatio(contentMode: fillsScreen(shown.image) ? .fill : .fit)
                    }
                    .clipped()
                    .onTapGesture { isWriting = false }
                    .transition(.opacity)
                    .accessibilityElement()
                    .accessibilityLabel("Photo \((photos.firstIndex { $0.id == shown.id } ?? 0) + 1)")
            }
            if isLoading { CanopyCameraSpinner() }
        }
    }

    /// Corner marks to line the food up in, and shade so the controls read over a bright table.
    private var framing: some View {
        ZStack {
            VStack {
                LinearGradient(colors: [.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom).frame(height: 160)
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 300)
            }
            CanopyCorners(length: 22)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .shadow(color: .black.opacity(0.25), radius: 6)
                .aspectRatio(0.84, contentMode: .fit)
                .padding(.horizontal, 36)
                .offset(y: -50)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Upright photos fill the screen as the camera does. Wide ones and screenshots would lose too much.
    private func fillsScreen(_ image: UIImage) -> Bool {
        (1.2...1.8).contains(image.size.height / max(image.size.width, 1))
    }

    // MARK: - Controls

    private var cameraControls: some View {
        VStack(spacing: 22) {
            if camera.state == .ready, camera.zooms.count > 1 { zoomPicker }
            HStack(alignment: .top) {
                sideButton("Library", "photo.on.rectangle") { isChoosing = true }
                    .disabled(isFull || isLoading)
                Spacer()
                if camera.state != .denied, camera.state != .missing {
                    Button { Task { await takePhoto() } } label: {
                        Circle()
                            .fill(.white)
                            .padding(7)
                            .overlay { Circle().strokeBorder(.white, lineWidth: 4) }
                            .frame(width: 80, height: 80)
                            .shadow(color: .black.opacity(0.25), radius: 6)
                            .contentShape(.circle)
                    }
                    .buttonStyle(CanopyShutterStyle())
                    .disabled(isCapturing || isLoading || isFull)
                    .accessibilityLabel("Take photo")
                }
                Spacer()
                if let onBarcode, photos.isEmpty {
                    sideButton("Barcode", "barcode.viewfinder") {
                        // Only one of the two cameras can run at a time.
                        camera.stop(for: id)
                        onBarcode()
                    }
                    .disabled(isLoading)
                } else {
                    // Keeps the shutter centered.
                    Color.clear.frame(width: 72, height: 72)
                }
            }
            .padding(.horizontal, 28)
        }
        .padding(.bottom, 16)
    }

    private var zoomPicker: some View {
        HStack(spacing: 2) {
            ForEach(camera.zooms) { zoom in
                let isOn = camera.zoom == zoom
                Button {
                    Haptics.selection()
                    camera.setZoom(zoom)
                } label: {
                    Text(isOn ? zoom.label + "×" : zoom.label)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(isOn ? .black : .white)
                        .frame(width: 38, height: 38)
                        .background(isOn ? .white : .clear, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom \(zoom.label) times")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.black.opacity(0.35), in: .capsule)
        .animation(.snappy(duration: 0.2), value: camera.zoom)
    }

    private var photoControls: some View {
        VStack(spacing: 14) {
            if photos.count > 1 { thumbnails }
            HStack(alignment: .bottom, spacing: 10) {
                if !isFull, !isWriting {
                    Button {
                        shownID = nil
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: CanopyNoteBar.height, height: CanopyNoteBar.height)
                            .glassEffect(.regular.interactive(), in: .circle)
                            .contentShape(.circle)
                    }
                    .canopyTap(.plain)
                    .accessibilityLabel("Add another photo")
                    .transition(.opacity)
                }
                if takesNote {
                    CanopyNoteBar(
                        placeholder: "Add a note",
                        text: $note,
                        isFocused: $isWriting,
                        sendLabel: "Estimate calories",
                        canSend: !isLoading,
                        onReturn: { isWriting = false },
                        onSend: submit
                    )
                } else {
                    Button(action: submit) {
                        Text("Use photo").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .canopyTap(.glassProminent)
                    .tint(Canopy.button)
                    .disabled(isLoading)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 12)
        .animation(.snappy, value: isWriting)
    }

    private func sideButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 54, height: 54)
                    .glassEffect(.regular.interactive(), in: .circle)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .foregroundStyle(.white)
            .frame(width: 72)
            .contentShape(.rect)
        }
        .canopyTap(.plain)
    }

    private var thumbnails: some View {
        HStack(spacing: 8) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                Button { shownID = photo.id } label: {
                    Image(uiImage: photo.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.white, lineWidth: shownID == photo.id ? 2.5 : 0)
                        }
                        .contentShape(.rect)
                }
                .canopyTap(.plain)
                .accessibilityLabel("Photo \(index + 1) of \(photos.count)")
                .accessibilityAddTraits(shownID == photo.id ? .isSelected : [])
            }
        }
    }
}

private struct CanopyShutterStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

// MARK: - Camera

/// The back camera, for still photos. Shared and set up ahead of time, so it opens without a wait.
@Observable
final class CanopyCamera {
    enum State { case waiting, ready, denied, missing }

    nonisolated struct Zoom: Identifiable, Equatable {
        let label: String
        let factor: CGFloat
        var id: String { label }
    }

    static let shared = CanopyCamera()

    private(set) var state = State.waiting
    private(set) var hasTorch = false
    private(set) var zooms: [Zoom] = []
    private(set) var zoom: Zoom?
    @ObservationIgnored let preview = CanopyCameraPreview.PreviewView()
    @ObservationIgnored private let capturer = CanopyPhotoCapturer()
    /// The screen using the camera, so one that is closing can't stop it for the next.
    @ObservationIgnored private var owner: UUID?

    private init() {
        preview.previewLayer.videoGravity = .resizeAspectFill
        preview.previewLayer.session = capturer.session
    }

    private var isAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }

    /// Sets the camera up without turning it on.
    func prepare() {
        if isAllowed { capturer.prepare() }
    }

    /// Turns the camera on as its button is tapped, ahead of the screen that shows it.
    func warmUp() {
        guard isAllowed else { return }
        owner = nil
        Task { _ = await capturer.start() }
    }

    /// Safe to call again, such as after access was allowed in Settings.
    func start(for id: UUID) async {
        owner = id
        guard AVCaptureDevice.default(for: .video) != nil else {
            state = .missing
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            state = .denied
            return
        }
        let started = await capturer.start()
        guard owner == id else { return }
        hasTorch = started?.hasTorch ?? false
        zooms = started?.zooms ?? []
        if state != .ready { zoom = zooms.first { $0.label == "1" } }
        state = started == nil ? .missing : .ready
        preview.follow()
    }

    func stop(for id: UUID) {
        guard owner == id else { return }
        owner = nil
        state = .waiting
        capturer.stop()
    }

    func setZoom(_ zoom: Zoom) {
        self.zoom = zoom
        capturer.setZoom(zoom.factor)
    }

    func setTorch(_ isOn: Bool) { capturer.setTorch(isOn) }
    func capture() async throws -> Data { try await capturer.capture() }
}

/// Runs the capture session on its own queue, because starting it blocks.
nonisolated private final class CanopyPhotoCapturer: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    struct CaptureError: Error {}

    /// Prefers a camera that can switch to its ultra wide lens, which focuses close enough for labels.
    static var device: AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
            mediaType: .video,
            position: .back
        ).devices.first ?? AVCaptureDevice.default(for: .video)
    }

    let session = AVCaptureSession()
    // Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "canopy.photo-camera")
    private let output = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var standardZoom: CGFloat = 1
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var pending: CheckedContinuation<Data, Error>?

    struct Started: Sendable {
        let hasTorch: Bool
        let zooms: [CanopyCamera.Zoom]
    }

    func prepare() {
        queue.async { _ = self.configureIfNeeded() }
    }

    /// Nil when there is no camera to use.
    func start() async -> Started? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.configureIfNeeded(), let device = self.device else {
                    continuation.resume(returning: nil)
                    return
                }
                if !self.session.isRunning {
                    self.zoom(to: self.standardZoom, animated: false)
                    self.session.startRunning()
                }
                continuation.resume(returning: Started(hasTorch: device.hasTorch, zooms: self.zooms(of: device)))
            }
        }
    }

    func setZoom(_ factor: CGFloat) {
        queue.async { self.zoom(to: factor, animated: true) }
    }

    private func zoom(to factor: CGFloat, animated: Bool) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        let factor = min(max(factor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
        if animated {
            device.ramp(toVideoZoomFactor: factor, withRate: 8)
        } else {
            device.cancelVideoZoomRamp()
            device.videoZoomFactor = factor
        }
        device.unlockForConfiguration()
    }

    private func zooms(of device: AVCaptureDevice) -> [CanopyCamera.Zoom] {
        var zooms = [CanopyCamera.Zoom(label: "1", factor: standardZoom), .init(label: "2", factor: standardZoom * 2)]
        if standardZoom > 1 { zooms.insert(.init(label: ".5", factor: 1), at: 0) }
        return zooms
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func setTorch(_ isOn: Bool) {
        queue.async {
            guard let device = self.device, device.hasTorch, (device.torchMode == .on) != isOn,
                  (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = isOn ? .on : .off
            device.unlockForConfiguration()
        }
    }

    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                // Capturing without a live connection raises an exception instead of an error.
                guard self.pending == nil, self.session.isRunning,
                      let connection = self.output.connection(with: .video), connection.isActive else {
                    continuation.resume(throwing: CaptureError())
                    return
                }
                if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                self.pending = continuation
                self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
    }

    private func configureIfNeeded() -> Bool {
        if device != nil { return true }
        guard let found = Self.device else { return false }
        return configure(found)
    }

    private func configure(_ device: AVCaptureDevice) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            return false
        }
        session.addOutput(output)
        // The picture comes up sooner when it doesn't wait for photo capture to be ready.
        if output.isDeferredStartSupported { output.isDeferredStartEnabled = true }
        // Cameras with an ultra wide lens start zoomed out to it; their normal 1x view is where they leave it.
        if let standard = device.virtualDeviceSwitchOverVideoZoomFactors.first,
           device.constituentDevices.first?.deviceType == .builtInUltraWideCamera {
            standardZoom = CGFloat(truncating: standard)
        }
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        self.device = device
        return true
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { self.finish(data) }
    }

    /// Always the last call for a capture, including one that never produced a photo.
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        queue.async { self.finish(nil) }
    }

    private func finish(_ data: Data?) {
        guard let pending else { return }
        self.pending = nil
        if let data { pending.resume(returning: data) } else { pending.resume(throwing: CaptureError()) }
    }
}

/// Holds the camera's one preview, which moves here from any screen that showed it before.
struct CanopyCameraPreview: UIViewRepresentable {
    let preview: PreviewView

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private let turner = CameraPictureTurner()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            follow()
        }

        /// Again once the camera is ready, because before that there is no picture to turn.
        func follow() { turner.follow(window?.windowScene, layer: previewLayer) }
    }

    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        preview.frame = holder.bounds
        preview.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(preview)
        return holder
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
