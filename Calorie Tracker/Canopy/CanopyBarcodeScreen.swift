import AVFoundation
import SwiftUI

/// The camera, looking for a barcode.
struct CanopyBarcodeScreen: View {
    let isLookingUp: Bool
    /// Pauses the camera from the moment a code is read until its food closes or the user scans again.
    let didScan: Bool
    /// Why the last code gave no food.
    var failure: String?
    var onRetry: () -> Void = {}
    var onEnterManually: (() -> Void)?
    let onScan: (String) -> Void

    private enum CameraState { case waiting, ready, denied, missing }

    @State private var camera = CameraState.waiting
    @State private var isTorchOn = false
    @State private var isTypingNumber = false
    @State private var typedNumber = ""
    @Environment(\.scenePhase) private var scenePhase

    private var isBusy: Bool { failure == nil && (isLookingUp || didScan) }

    var body: some View {
        ZStack(alignment: .bottom) {
            picture.ignoresSafeArea()
            Group {
                if let failure {
                    failureCard(failure)
                } else if !isBusy {
                    Button {
                        typedNumber = ""
                        isTypingNumber = true
                    } label: {
                        Text("Enter number").fontWeight(.medium).padding(.horizontal, 6)
                    }
                    .canopyTap(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .accessibilityHint("Types the number under the bars instead of scanning it")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .transition(.opacity)
        }
        .background(.black)
        .navigationTitle("Scan barcode")
        .toolbar {
            if hasLight, !didScan {
                ToolbarItem(placement: .topBarTrailing) { CanopyLightButton(isOn: $isTorchOn) }
            }
        }
        .canopyCameraChrome()
        .statusBarHidden()
        .tint(.white)
        .animation(.snappy, value: isBusy)
        .animation(.snappy, value: failure)
        .task { await prepareCamera() }
        .onChange(of: scenePhase) { _, phase in
            // The camera may have been allowed in Settings, and iOS turns the light off in the background.
            if phase == .active { Task { await prepareCamera() } } else { isTorchOn = false }
        }
        .onChange(of: failure) { _, failure in
            if let failure { AccessibilityNotification.Announcement(failure).post() }
        }
        .alert("Barcode number", isPresented: $isTypingNumber) {
            TextField("Number under the bars", text: $typedNumber).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Look up") { submit(typedNumber.filter(\.isNumber)) }
                .disabled(!(8...14).contains(typedNumber.filter(\.isNumber).count))
        }
    }

    private var hasLight: Bool { camera == .ready && AVCaptureDevice.default(for: .video)?.hasTorch == true }

    private func prepareCamera() async {
        guard AVCaptureDevice.default(for: .video) != nil else {
            camera = .missing
            return
        }
        camera = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
    }

    private func submit(_ code: String) {
        isTorchOn = false
        onScan(code)
    }

    private var picture: some View {
        ZStack {
            Color.black
            if camera == .ready {
                BarcodeScannerView(
                    onScan: submit, didScan: didScan, isTorchOn: isTorchOn, readsOnlyProductCodes: true, showsHint: false
                )
            } else if camera != .waiting, failure == nil, !isBusy {
                CanopyCameraUnavailable(isDenied: camera == .denied)
            }
            if failure == nil, camera == .ready || isBusy {
                CanopyScanFrame(isFound: isBusy)
                if isBusy { CanopyCameraSpinner().accessibilityLabel("Looking up nutrition") }
            }
        }
    }

    private func failureCard(_ failure: String) -> some View {
        VStack(spacing: 18) {
            Text(failure)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            CanopyStackingRow(spacing: 10, stackedAlignment: .center, stackedSpacing: 10) {
                if let onEnterManually {
                    Button(action: onEnterManually) { label("Enter food") }.canopyTap(.glass)
                }
                Button(action: onRetry) { label("Scan again") }
                    .canopyTap(.glassProminent)
                    .tint(Canopy.button)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
    }

    private func label(_ text: String) -> some View {
        Text(text).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
    }
}

/// Four corners around the scanning area, closing into a full outline once a code is read.
private struct CanopyScanFrame: View {
    let isFound: Bool

    var body: some View {
        ZStack {
            CanopyCorners(length: 20)
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .opacity(isFound ? 0 : 1)
            RoundedRectangle(cornerRadius: CanopyCorners.radius, style: .continuous)
                .stroke(.white, lineWidth: 4)
                .opacity(isFound ? 1 : 0)
        }
        .aspectRatio(1.6, contentMode: .fit)
        .frame(maxWidth: 290)
        .padding(.horizontal, 48)
        .shadow(color: .black.opacity(0.25), radius: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
