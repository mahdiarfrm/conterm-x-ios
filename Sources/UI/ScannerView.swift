import AVFoundation
import SwiftUI

/// Looks for the code that a computer shows to be added.
struct ScannerView: View {
    let found: (MachineLink) -> Void
    let pair: (PairLink) -> Void
    @State private var allowed: Bool?
    @State private var other = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ZStack {
                switch allowed {
                case true?:
                    Camera { text in
                        if let l = MachineLink(text) { found(l) } else if let l = PairLink(text) { pair(l) } else { other = true; return }
                        dismiss()
                    }
                    .ignoresSafeArea()
                case false?:
                    ContentUnavailableView {
                        Label("No Camera", systemImage: "camera")
                    } description: { Text("Allow the camera in Settings, or add the machine by its name.") } actions: {
                        Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                    }
                case nil: Color.clear
                }
            }
            .safeAreaInset(edge: .bottom) {
                if allowed == true {
                    Text(other ? "That isn’t a code from Conterm X." : "On the computer: Settings › Machines › Add to iPhone, “cx tailscale qr” or, without Tailscale, “cx pair”.")
                        .font(.subheadline).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 12)
                        .glassEffect(.regular, in: .rect(cornerRadius: Grid.corner)).padding(Grid.margin)
                }
            }
            .navigationTitle("Scan the Code").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } } }
        }
        .task { allowed = AVCaptureDevice.default(for: .video) == nil ? false : await AVCaptureDevice.requestAccess(for: .video) }
    }
}

struct Camera: UIViewRepresentable {
    let found: (String) -> Void
    func makeCoordinator() -> Coordinator { .init(found) }
    func makeUIView(context: Context) -> Finder {
        let v = Finder()
        v.start(context.coordinator)
        return v
    }
    func updateUIView(_ v: Finder, context: Context) { context.coordinator.found = found }
    static func dismantleUIView(_ v: Finder, coordinator: Coordinator) { v.stop() }

    @MainActor final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var found: (String) -> Void
        /// It sees the same code many times a second.
        private var last: String?
        init(_ found: @escaping (String) -> Void) { self.found = found }
        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let s = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            // Delivered on the main queue, as asked for below.
            MainActor.assumeIsolated {
                guard s != last else { return }
                last = s
                found(s)
            }
        }
    }

    final class Finder: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        /// Starting and stopping block, so only `queue` does either.
        private nonisolated(unsafe) let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "scanner")
        private var turning: AVCaptureDevice.RotationCoordinator?

        func start(_ delegate: Coordinator) {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(delegate, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            turning = .init(device: camera, previewLayer: preview)
            queue.async { [session] in session.startRunning() }
        }
        func stop() { queue.async { [session] in session.stopRunning() } }
        override func layoutSubviews() {
            super.layoutSubviews()
            if let a = turning?.videoRotationAngleForHorizonLevelPreview, let c = preview.connection, c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
        }
    }
}

extension MachineLink: Identifiable {
    public var id: String { text }
    var way: Machine.Way { .tailscale(name: host, port: port) }
}
