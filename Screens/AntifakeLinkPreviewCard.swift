import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import Vision

/// Free link and QR card on the Antifake hub. The family QR scanner is not used.
struct AntifakeLinkPreviewCard: View {
    @EnvironmentObject private var localizationManager: LocalizationManager
    @Binding var showPremiumPaywall: Bool
    @Binding var selectedTab: AntifakeHubTab
    @Binding var sharePrefill: AntifakeSharePayload?
    var hasPremiumAccess: Bool

    @State private var urlText = ""
    @State private var phase: Phase = .idle
    @State private var snapshot: LinkPreviewSnapshot?
    @State private var showCamera = false
    @State private var showPhotos = false
    private let service = LinkPreviewService.make(
        baseURL: AppConfig.apiBaseURL,
        path: AppConfig.Endpoint.publicLinkPreview
    )

    private enum Phase {
        case idle
        case loading
        case result
        case noAddress
        case empty
        case refused
        case rate
        case network
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(localizationManager.localized("link_open_title"))
                .font(.headline)
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)

            Text(localizationManager.localized("link_open_lead"))
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            TextField(
                localizationManager.localized("link_open_placeholder"),
                text: $urlText
            )
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            .disableAutocorrection(true)
            .textContentType(.URL)
            .font(.subheadline)
            .foregroundColor(.white)
            .padding(Spacing.m)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.medium)
                    .fill(Color.white.opacity(0.08))
            )
            .accessibilityIdentifier("antifake_link_preview_field")

            HStack(spacing: Spacing.s) {
                outlineButton("link_open_photo", systemImage: "photo") {
                    showPhotos = true
                }
                .accessibilityIdentifier("antifake_link_preview_photo")

                outlineButton("link_open_camera", systemImage: "camera") {
                    showCamera = true
                }
                .accessibilityIdentifier("antifake_link_preview_camera")
            }

            Button {
                HapticFeedback.selection()
                Task { await lookUp(urlText) }
            } label: {
                Text(localizationManager.localized("link_open_go"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Color.backgroundDark)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Capsule().fill(Color.secondaryGold))
            }
            .buttonStyle(.plain)
            .disabled(phase == .loading)
            .accessibilityIdentifier("antifake_link_preview_go")

            statusBlock
        }
        .padding(Spacing.m)
        .stormGlassCard(cornerRadius: CornerRadius.medium, accentStripColor: .secondaryGold)
        .accessibilityIdentifier("antifake_link_preview_card")
        .sheet(isPresented: $showCamera) {
            LinkQRCameraSheet { payload in
                showCamera = false
                acceptQR(payload)
            }
            .environmentObject(localizationManager)
        }
        .sheet(isPresented: $showPhotos) {
            LinkQRPhotoPicker(
                onImage: { image in
                    acceptPhoto(image)
                },
                onFinish: {
                    showPhotos = false
                }
            )
        }
    }

    @ViewBuilder
    private var statusBlock: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .loading:
            Text(localizationManager.localized("link_open_checking"))
                .font(.subheadline)
                .foregroundColor(.secondaryGold)
        case .noAddress:
            Text(localizationManager.localized("link_open_none"))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
        case .empty:
            Text(localizationManager.localized("link_open_empty"))
                .font(.subheadline)
                .foregroundColor(.white.opacity(0.85))
        case .refused:
            Text(localizationManager.localized("link_open_refused"))
                .font(.subheadline)
                .foregroundColor(.white)
        case .rate:
            Text(localizationManager.localized("link_open_rate"))
                .font(.subheadline)
                .foregroundColor(.white)
        case .network:
            Text(localizationManager.localized("link_open_err"))
                .font(.subheadline)
                .foregroundColor(.white)
        case .result:
            if let snapshot {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    resultLine("link_open_was", snapshot.original)
                    resultLine("link_open_now", snapshot.finalURL)
                    resultLine("link_open_host", snapshot.host)
                    if snapshot.homograph {
                        Text(localizationManager.localized("link_open_homo"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.warningOrange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(localizationManager.localized("link_open_noopen"))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        HapticFeedback.selection()
                        openFullCheck(snapshot.finalURL)
                    } label: {
                        Text(localizationManager.localized("link_open_deep"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.secondaryGold)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: CornerRadius.medium)
                                    .strokeBorder(Color.secondaryGold.opacity(0.55), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("antifake_link_preview_deep")
                }
                .accessibilityIdentifier("antifake_link_preview_result")
            }
        }
    }

    private func resultLine(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(localizationManager.localized(key))
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondaryGold)
            Text(value)
                .font(.subheadline)
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func outlineButton(_ key: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            HapticFeedback.selection()
            action()
        }) {
            Label(localizationManager.localized(key), systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondaryGold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(
                    RoundedRectangle(cornerRadius: CornerRadius.medium)
                        .strokeBorder(Color.secondaryGold.opacity(0.55), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(phase == .loading)
    }

    private func acceptQR(_ payload: String) {
        guard let url = LinkQRPayload.httpURL(from: payload) else {
            snapshot = nil
            phase = .noAddress
            return
        }
        urlText = url
        Task { await lookUp(url) }
    }

    private func acceptPhoto(_ image: UIImage) {
        let payloads = LinkQRImageReader.payloads(in: image)
        if let url = payloads.compactMap(LinkQRPayload.httpURL).first {
            urlText = url
            Task { await lookUp(url) }
            return
        }
        snapshot = nil
        phase = .noAddress
    }

    private func lookUp(_ raw: String) async {
        phase = .loading
        snapshot = nil
        let outcome = await service.preview(raw)
        switch outcome {
        case .success(let value):
            snapshot = value
            phase = .result
        case .failure(let failure):
            snapshot = nil
            switch failure {
            case .empty: phase = .empty
            case .refused: phase = .refused
            case .rate: phase = .rate
            case .network: phase = .network
            }
        }
    }

    private func openFullCheck(_ url: String) {
        guard hasPremiumAccess else {
            showPremiumPaywall = true
            return
        }
        sharePrefill = AntifakeSharePayload(mode: .url, value: url, createdAt: Date())
        selectedTab = .text
    }
}

enum LinkQRImageReader {
    static func payloads(in image: UIImage) -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: cgOrientation(image.imageOrientation),
            options: [:]
        )
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        return (request.results ?? []).compactMap { $0.payloadStringValue }
    }

    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

private struct LinkQRPhotoPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    var onFinish: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, onFinish: onFinish)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onImage: (UIImage) -> Void
        let onFinish: () -> Void

        init(onImage: @escaping (UIImage) -> Void, onFinish: @escaping () -> Void) {
            self.onImage = onImage
            self.onFinish = onFinish
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onFinish()
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else {
                return
            }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                guard let image = object as? UIImage else { return }
                DispatchQueue.main.async {
                    self.onImage(image)
                }
            }
        }
    }
}

/// Camera for a suspicious QR. It does not join a family or bind a device.
private struct LinkQRCameraSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var localizationManager: LocalizationManager
    var onPayload: (String) -> Void
    @StateObject private var camera = LinkQRCamera()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LinkQRCameraPreview(session: camera.session)
                .ignoresSafeArea()
            VStack {
                Spacer()
                Text(localizationManager.localized(camera.denied ? "link_open_camera_denied" : "link_open_camera_hint"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(Spacing.m)
                    .background(Color.black.opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.medium))
                    .padding(.horizontal, Spacing.m)
                Button {
                    camera.stop()
                    dismiss()
                } label: {
                    Text(localizationManager.localized("link_open_close"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Color.backgroundDark)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(Color.secondaryGold))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Spacing.m)
                .padding(.bottom, Spacing.l)
            }
        }
        .onAppear {
            camera.start { payload in
                camera.stop()
                onPayload(payload)
            }
        }
        .onDisappear {
            camera.stop()
        }
    }
}

private struct LinkQRCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.previewLayer.session = session
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

private final class LinkQRCamera: NSObject, ObservableObject, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    @Published var denied = false
    private let sessionQueue = DispatchQueue(label: "ai.aladdin.link-qr-camera")
    private let metadataOutput = AVCaptureMetadataOutput()
    private var onCode: ((String) -> Void)?
    private var didEmit = false
    private var wantsRunning = false

    func start(onCode: @escaping (String) -> Void) {
        self.onCode = onCode
        wantsRunning = true
        Task {
            let allowed = await SensitivePermissionCoordinator.requestCameraIfNeeded()
            sessionQueue.async { [weak self] in
                guard let self, self.wantsRunning else { return }
                if !allowed {
                    DispatchQueue.main.async { self.denied = true }
                    return
                }
                self.configureIfNeeded()
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }
    }

    func stop() {
        wantsRunning = false
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func configureIfNeeded() {
        guard session.inputs.isEmpty,
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.addInput(input)
        guard session.canAddOutput(metadataOutput) else { return }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        metadataOutput.metadataObjectTypes = [.qr]
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !didEmit,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue else { return }
        didEmit = true
        onCode?(value)
    }
}
