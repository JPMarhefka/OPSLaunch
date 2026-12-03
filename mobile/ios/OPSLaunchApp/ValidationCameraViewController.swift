// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import UIKit
import AVFoundation

/// Shared validation camera used by both the portrait editor and Range's
/// landscape pending-attempt prompt.
///
/// This controller owns only its AVCapture session. It never changes the
/// application's orientation policy; the presentation context supplies the
/// supported interface mask and the current output orientation.
final class ValidationCameraViewController: UIViewController, AVCapturePhotoCaptureDelegate {
    private enum State {
        case starting
        case ready
        case capturing
        case review
        case unavailable(String)
    }

    private let operationID: UUID
    private let completion: (UUID, ValidationCameraResult) -> Void
    private let presentation: ValidationCameraPresentation
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.omnipresense.validation-camera")
    private let photoOutput = AVCapturePhotoOutput()
    private var previewLayer: AVCaptureVideoPreviewLayer!
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var configured = false
    private var configurationInFlight = false
    private var captureInFlight = false
    private var capturedData: Data?
    // Keep camera orientation tied to the hosting interface instead of
    // gravity, which otherwise makes a landscape preview rotate back toward
    // portrait when the phone is held naturally.
    private var lastKnownInterfaceOrientation: UIInterfaceOrientation
    private var hasFinished = false
    private var isVisible = false
    private var isInBackground = false

    private let previewContainer = UIView()
    private let capturedImageView = UIImageView()
    private let statusLabel = UILabel()
    private let controls = UIStackView()
    private let cancelButton = UIButton(type: .system)
    private let takeButton = UIButton(type: .system)
    private let retakeButton = UIButton(type: .system)
    private let useButton = UIButton(type: .system)
    private let importButton = UIButton(type: .system)

    init(presentation: ValidationCameraPresentation,
         operationID: UUID,
         completion: @escaping (UUID, ValidationCameraResult) -> Void) {
        self.presentation = presentation
        self.operationID = operationID
        self.completion = completion
        self.lastKnownInterfaceOrientation = presentation == .portrait ? .portrait : .landscapeRight
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        presentation == .portrait ? .portrait : .landscape
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        buildInterface()
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspect
        previewContainer.layer.addSublayer(previewLayer)
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interruptionEnded), name: .AVCaptureSessionInterruptionEnded, object: session)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)), name: .AVCaptureSessionWasInterrupted, object: session)
        NotificationCenter.default.addObserver(self, selector: #selector(runtimeError(_:)), name: .AVCaptureSessionRuntimeError, object: session)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        isInBackground = false
        startCamera()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = previewContainer.bounds
        applyCaptureOrientation()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        stopSession()
    }

    private func buildInterface() {
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.backgroundColor = .black
        view.addSubview(previewContainer)

        capturedImageView.translatesAutoresizingMaskIntoConstraints = false
        capturedImageView.backgroundColor = .black
        capturedImageView.contentMode = .scaleAspectFit
        capturedImageView.isHidden = true
        previewContainer.addSubview(capturedImageView)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textAlignment = .center
        statusLabel.textColor = .white
        statusLabel.font = .preferredFont(forTextStyle: .callout)
        statusLabel.numberOfLines = 0
        view.addSubview(statusLabel)

        configure(cancelButton, title: "Cancel", image: "xmark")
        configure(takeButton, title: "Take photo", image: "camera.fill")
        configure(retakeButton, title: "Retake", image: "arrow.counterclockwise")
        configure(useButton, title: "Use photo", image: "checkmark")
        configure(importButton, title: "Import photo instead", image: "photo.on.rectangle")
        cancelButton.addTarget(self, action: #selector(cancel), for: .primaryActionTriggered)
        takeButton.addTarget(self, action: #selector(takePhoto), for: .primaryActionTriggered)
        retakeButton.addTarget(self, action: #selector(retakePhoto), for: .primaryActionTriggered)
        useButton.addTarget(self, action: #selector(usePhoto), for: .primaryActionTriggered)
        importButton.addTarget(self, action: #selector(importPhoto), for: .primaryActionTriggered)

        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.axis = .horizontal
        controls.alignment = .center
        controls.spacing = presentation == .portrait ? 8 : 12
        controls.distribution = presentation == .portrait ? .fillEqually : .fillProportionally
        [cancelButton, takeButton, retakeButton, useButton, importButton].forEach(controls.addArrangedSubview)
        view.addSubview(controls)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            previewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            previewContainer.topAnchor.constraint(equalTo: view.topAnchor),
            previewContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            capturedImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            capturedImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            capturedImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            capturedImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -20),
            statusLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -10),
            controls.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 18),
            controls.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -18),
            controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        updateInterface(for: .starting)
    }

    private func configure(_ button: UIButton, title: String, image: String) {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.image = UIImage(systemName: image)
        configuration.imagePadding = 6
        configuration.cornerStyle = .medium
        let isPortraitUsePhoto = presentation == .portrait && button === useButton
        if isPortraitUsePhoto {
            configuration.titleLineBreakMode = .byClipping
            configuration.contentInsets.leading = 8
            configuration.contentInsets.trailing = 8
        }
        button.configuration = configuration
        if isPortraitUsePhoto {
            button.titleLabel?.numberOfLines = 1
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.8
        }
        button.accessibilityLabel = title
    }

    private func updateInterface(for state: State) {
        if presentation == .portrait {
            // Give the longer confirmation title its intrinsic share of the review row.
            if case .review = state {
                controls.distribution = .fillProportionally
            } else {
                controls.distribution = .fillEqually
            }
        }
        let visible: (UIButton, Bool, Bool) -> Void = { button, isVisible, enabled in
            button.isHidden = !isVisible
            button.isEnabled = enabled
        }
        switch state {
        case .starting:
            statusLabel.text = "Starting camera…"
            statusLabel.textColor = .white
            visible(cancelButton, true, true); visible(takeButton, false, false); visible(retakeButton, false, false); visible(useButton, false, false); visible(importButton, false, false)
        case .ready:
            statusLabel.text = presentation == .landscape
                ? "Hold the iPhone sideways, then take a photo."
                : nil
            statusLabel.textColor = .white
            visible(cancelButton, true, true); visible(takeButton, true, true); visible(retakeButton, false, false); visible(useButton, false, false); visible(importButton, false, false)
        case .capturing:
            statusLabel.text = "Capturing photo…"
            statusLabel.textColor = .white
            visible(cancelButton, true, false); visible(takeButton, true, false); visible(retakeButton, false, false); visible(useButton, false, false); visible(importButton, false, false)
        case .review:
            statusLabel.text = "Review the photo before attaching it."
            statusLabel.textColor = .white
            visible(cancelButton, true, true); visible(takeButton, false, false); visible(retakeButton, true, true); visible(useButton, true, true); visible(importButton, false, false)
        case .unavailable(let message):
            statusLabel.text = message
            statusLabel.textColor = .systemYellow
            visible(cancelButton, true, true); visible(takeButton, false, false); visible(retakeButton, false, false); visible(useButton, false, false); visible(importButton, true, true)
        }
    }

    private func startCamera() {
        guard !hasFinished, isVisible, !isInBackground else { return }
        updateInterface(for: .starting)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndStart()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, !self.hasFinished, self.isVisible, !self.isInBackground else { return }
                    granted ? self.configureAndStart() : self.showUnavailable("Camera access was denied. Enable it in Settings, or import a photo instead.")
                }
            }
        case .denied:
            showUnavailable("Camera access is denied. Enable it in Settings, or import a photo instead.")
        case .restricted:
            showUnavailable("Camera access is restricted. Import a photo instead.")
        @unknown default:
            showUnavailable("Camera access is unavailable. Import a photo instead.")
        }
    }

    private func configureAndStart() {
        guard !hasFinished, isVisible, !isInBackground else { return }
        if configured {
            startConfiguredSession()
            return
        }
        guard !configurationInFlight else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            showUnavailable("This device has no available rear camera. Import a photo instead.")
            return
        }
        do { _ = try AVCaptureDeviceInput(device: device) }
        catch { showUnavailable("The camera could not be started. Import a photo instead."); return }

        configurationInFlight = true
        let session = self.session
        let output = self.photoOutput
        let queue = self.sessionQueue
        queue.async { [weak self] in
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                session.sessionPreset = .photo
                guard session.canAddInput(input), session.canAddOutput(output) else {
                    session.commitConfiguration()
                    DispatchQueue.main.async {
                        self?.configurationInFlight = false
                        self?.showUnavailable("The camera could not be configured. Import a photo instead.")
                    }
                    return
                }
                session.addInput(input); session.addOutput(output); session.commitConfiguration()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.configurationInFlight = false
                    self.configured = true
                    self.rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device,
                                                                                   previewLayer: self.previewLayer)
                    guard !self.hasFinished, self.isVisible, !self.isInBackground else { queue.async { session.stopRunning() }; return }
                    self.applyCaptureOrientation()
                    self.startConfiguredSession()
                }
            } catch {
                DispatchQueue.main.async {
                    self?.configurationInFlight = false
                    self?.showUnavailable("The camera could not be started. Import a photo instead.")
                }
            }
        }
    }

    private func startConfiguredSession() {
        guard !hasFinished, isVisible, !isInBackground else { return }
        let session = self.session
        let queue = self.sessionQueue
        queue.async { [weak self] in
            session.startRunning()
            let isRunning = session.isRunning
            DispatchQueue.main.async {
                guard let self, !self.hasFinished, self.isVisible, !self.isInBackground else { queue.async { session.stopRunning() }; return }
                if isRunning {
                    self.updateInterface(for: .ready)
                } else {
                    self.showUnavailable("The camera could not start. Try again or import a photo instead.")
                }
            }
        }
    }

    private var cameraInterfaceOrientation: UIInterfaceOrientation {
        guard let scene = viewIfLoaded?.window?.windowScene else {
            return lastKnownInterfaceOrientation
        }
        let orientation: UIInterfaceOrientation
        if #available(iOS 26.0, *) {
            orientation = scene.effectiveGeometry.interfaceOrientation
        } else {
            orientation = scene.interfaceOrientation
        }
        let matchesPresentation = presentation == .landscape ? orientation.isLandscape : orientation.isPortrait
        if matchesPresentation {
            lastKnownInterfaceOrientation = orientation
        }
        return lastKnownInterfaceOrientation
    }

    private var captureVideoOrientation: AVCaptureVideoOrientation {
        switch cameraInterfaceOrientation {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return presentation == .portrait ? .portrait : .landscapeRight
        }
    }

    private func applyCaptureOrientation() {
        let orientation = captureVideoOrientation
        if #available(iOS 27.0, *), let rotationCoordinator {
            let angle = rotationCoordinator.videoRotationAngleRelative(toDeviceOrientation: orientation)
            if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        } else {
            // iOS 17–26 do not expose the static interface-relative helper;
            // the legacy orientation property is still the supported way to
            // pin both preview and photo EXIF to Range's landscape side.
            if let connection = previewLayer?.connection, connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
        }
    }

    @objc private func takePhoto() {
        guard !captureInFlight, !hasFinished else { return }
        captureInFlight = true
        updateInterface(for: .capturing)
        let session = self.session
        let output = self.photoOutput
        let queue = self.sessionQueue
        let orientation = captureVideoOrientation
        let rotationAngle: CGFloat? = if #available(iOS 27.0, *), let rotationCoordinator {
            rotationCoordinator.videoRotationAngleRelative(toDeviceOrientation: orientation)
        } else {
            nil
        }
        let delegate = self
        queue.async {
            guard session.isRunning,
                  output.availablePhotoCodecTypes.contains(AVVideoCodecType.jpeg),
                  let connection = output.connection(with: .video), connection.isEnabled, connection.isActive else {
                DispatchQueue.main.async { delegate.showUnavailable("The camera is not ready for photos. Try again or import a photo instead.") }
                return
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            if let rotationAngle, connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            } else if connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), !data.isEmpty else {
            DispatchQueue.main.async { [weak self] in self?.showUnavailable("The photo could not be captured. Try again or import a photo instead.") }
            return
        }
        DispatchQueue.main.async { [weak self] in self?.showCapturedPhoto(data) }
    }

    private func showCapturedPhoto(_ data: Data) {
        guard !hasFinished, isVisible, !isInBackground else {
            captureInFlight = false
            stopSession()
            return
        }
        guard let image = UIImage(data: data) else {
            showUnavailable("The captured photo could not be displayed. Try again or import a photo instead.")
            return
        }
        capturedData = data
        capturedImageView.image = image
        capturedImageView.isHidden = false
        captureInFlight = false
        stopSession()
        updateInterface(for: .review)
    }

    @objc private func retakePhoto() {
        guard !hasFinished else { return }
        capturedData = nil; capturedImageView.image = nil; capturedImageView.isHidden = true
        updateInterface(for: .starting)
        startConfiguredSession()
    }

    @objc private func usePhoto() {
        guard let capturedData else { return }
        finish(.photo(capturedData))
    }

    @objc private func cancel() { finish(.cancelled) }
    @objc private func importPhoto() { finish(.importFallback) }

    private func finish(_ result: ValidationCameraResult) {
        guard !hasFinished else { return }
        hasFinished = true
        stopSession()
        completion(operationID, result)
    }

    private func stopSession() {
        let session = self.session
        sessionQueue.async { if session.isRunning { session.stopRunning() } }
    }

    private func showUnavailable(_ message: String) {
        if !Thread.isMainThread { DispatchQueue.main.async { [weak self] in self?.showUnavailable(message) }; return }
        guard !hasFinished else { return }
        captureInFlight = false
        updateInterface(for: .unavailable(message))
        stopSession()
    }

    @objc private func enteredBackground() {
        DispatchQueue.main.async { [weak self] in self?.isInBackground = true; self?.stopSession() }
    }

    @objc private func becameActive() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, self.capturedData == nil, !self.hasFinished else { return }
            self.isInBackground = false
            self.startCamera()
        }
    }

    @objc private func interruptionEnded() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.isInBackground, self.capturedData == nil, !self.hasFinished else { return }
            self.startCamera()
        }
    }

    @objc private func interrupted(_ notification: Notification) {
        let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber).flatMap { AVCaptureSession.InterruptionReason(rawValue: $0.intValue) }
        let message: String
        switch reason {
        case .videoDeviceInUseByAnotherClient: message = "The camera is in use by another app. Try again or import a photo instead."
        case .videoDeviceNotAvailableWithMultipleForegroundApps: message = "The camera is unavailable while another app is active. Import a photo instead."
        default: message = "The camera was interrupted. Try again or import a photo instead."
        }
        showUnavailable(message)
    }

    @objc private func runtimeError(_ notification: Notification) {
        showUnavailable("The camera encountered an error. Try again or import a photo instead.")
    }
}
