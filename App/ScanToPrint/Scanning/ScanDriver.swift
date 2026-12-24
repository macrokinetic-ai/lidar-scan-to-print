// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore
#if !targetEnvironment(simulator)
import AVFoundation
import RealityKit

/// Runs one scan: watches Apple's session, keeps our own estimate of each
/// circle, takes missing pictures, moves on by itself, and writes the log.
@available(iOS 17.0, *)
@MainActor @Observable
final class ScanDriver {
    private(set) var hud = ScanHUDState()
    private(set) var failure: String?
    private(set) var session: ObjectCaptureSession?

    private let project: ScanProject
    private var folders: CaptureFolders.Session?   // nil once its pictures are in the project
    @ObservationIgnored private let look = LookDirection()
    @ObservationIgnored private var log: ScanLog?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var onFinished: () -> Void = {}

    @ObservationIgnored private var progress = CircleProgress(pass: .around)
    @ObservationIgnored private var firstCircleHeight: Double?
    /// Apple's flag stays true until its dial is reset: only a flag that was
    /// false since this circle began counts for this circle.
    @ObservationIgnored private var appleFlagWasClear = false
    @ObservationIgnored private var shots = 0
    @ObservationIgnored private var lastCounter = 0
    /// Every picture of this session, and which of them began this circle.
    @ObservationIgnored private var pictures: [PicturePlaces.Picture] = []
    @ObservationIgnored private var circleStart = 0
    /// The circle of every picture of this session, for the Mac.
    @ObservationIgnored private var circles: [Int] = []
    @ObservationIgnored private var light = LightJudge()
    @ObservationIgnored private var lightWatch: Task<Void, Never>?
    @ObservationIgnored private var lastPicture = Date()
    @ObservationIgnored private var lastProgress = Date()
    @ObservationIgnored private var lastOwnShutter = Date.distantPast
    @ObservationIgnored private var hints = HintFilter()
    @ObservationIgnored private var boxSince = Date()
    @ObservationIgnored private var way: ScanHint?
    @ObservationIgnored private var lastSample = Date.distantPast
    @ObservationIgnored private var bannerUntil = Date.distantPast
    @ObservationIgnored private var noteUntil = Date.distantPast
    @ObservationIgnored private var loggedState = ""
    @ObservationIgnored private var loggedFeedback = ""
    @ObservationIgnored private var loggedTracking = ""

    init(project: ScanProject) { self.project = project }

    // MARK: start and end

    private(set) var cameraRefused = false

    /// Ask before the session starts, so a "no" gets a way to change it.
    func askForCamera() async {
        guard !(await AVCaptureDevice.requestAccess(for: .video)) else { return }
        cameraRefused = true
        failure = t("The app may not use the camera. Switch the camera on for this app in Settings, then come back.")
    }

    func start(onFinished: @escaping () -> Void) {
        guard session == nil, failure == nil else { return }
        self.onFinished = onFinished
        do {
            // Apple refuses a folder that already holds anything, for the
            // pictures and for the checkpoint: new ones for every session.
            let folders = try project.captureFolders.makeSession()
            let log = ScanLog(projectURL: project.folderURL, name: folders.name)
            self.log = log
            var configuration = ObjectCaptureSession.Configuration()
            configuration.checkpointDirectory = folders.checkpointURL
            configuration.isOverCaptureEnabled = true
            firstCircleHeight = nil
            setCircle(.first(done: project.completedCircles,
                             bottomSkippedOnPurpose: project.bottomSkippedOnPurpose))
            let session = ObjectCaptureSession()
            session.start(imagesDirectory: folders.imagesURL, configuration: configuration)
            self.folders = folders
            self.session = session
            hud.hasTorch = Torch.exists
            look.start()
            UIApplication.shared.isIdleTimerDisabled = true
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tick()
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
        } catch {
            failure = t("The phone could not make a folder for the pictures. Is its storage full? (%@)", error.localizedDescription)
        }
    }

    private func stopSensors() {
        loop?.cancel(); loop = nil
        look.stop()
        lightWatch?.cancel()
        if Torch.isOn { _ = Torch.set(false) }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// The screen closed. Stop the session if it still runs, wait until it
    /// has let go of its files, then keep what it took.
    func leave() {
        stopSensors()
        guard let session, let folders else { return }
        log?.add("screen closed", numbers: ["pictures": Double(session.numberOfShotsTaken)])
        self.session = nil
        self.folders = nil
        rememberPercent()
        let project = project
        Task { @MainActor in
            let updates = session.stateUpdates
            // Already saving: let it finish instead of cancelling it.
            if session.state != .finishing { session.cancel() }
            if !Self.hasEnded(session.state) {
                for await state in updates where Self.hasEnded(state) { break }
            }
            try? Self.keepPictures(of: folders, in: project)
        }
    }

    // MARK: the loop

    private func tick() {
        guard let session else { return }
        let now = Date()
        logChanges(session)
        switch session.state {
        case .failed(let error): captureFailed(error); return
        case .completed: finished(); return
        case .initializing: hud.phase = .starting
        case .ready: if hud.phase != .turnOver { hud.phase = .place }
        case .detecting:
            if hud.phase != .box { hud.phase = .box; hud.boxWaits = false; boxSince = now }
            if !hud.boxWaits, now.timeIntervalSince(boxSince) > 8 { hud.boxWaits = true; log?.add("hint", detail: "tap start") }
        case .finishing: hud.phase = .saving
        case .capturing: if hud.phase != .turnOver, hud.phase != .paused { hud.phase = .circling }
        @unknown default: break
        }
        if hud.banner != nil, now > bannerUntil { hud.banner = nil }
        if hud.note != nil, now > noteUntil { hud.note = nil }
        guard session.state == .capturing, hud.phase == .circling, !session.isPaused else { return }

        let place = look.now
        if countPictures(at: place) {
            lastPicture = now
            if let place, progress.addPicture(azimuthDeg: place.azimuthDeg, elevationDeg: place.elevationDeg) {
                lastProgress = now
            }
            logPlace("picture", place)
            readNewPictures()
        }
        hud.covered = progress.covered
        hud.percent = place == nil ? nil : progress.percent
        hud.here = place.map { min(progress.covered.count - 1, Int($0.azimuthDeg / CircleProgress.sectorDeg)) }

        let feedback = session.feedback
        let dark = light.isDark(low: feedback.contains(.environmentLowLight),
                                tooDark: feedback.contains(.environmentTooDark),
                                at: now.timeIntervalSinceReferenceDate)
        let signals = Self.signals(feedback, dark: dark)
        let raw = ScanHint.now(signals: signals, progress: progress,
                                azimuthDeg: place?.azimuthDeg, elevationDeg: place?.elevationDeg,
                                secondsSinceProgress: now.timeIntervalSince(lastProgress),
                                secondsSincePicture: now.timeIntervalSince(lastPicture), way: way)
        let hint = hints.update(raw, at: now.timeIntervalSinceReferenceDate)
        if hint != hud.hint {
            hud.hint = hint
            if hint == .goLeft || hint == .goRight { way = hint }
            log?.add("hint", detail: hint.rawValue)
        }
        if session.canRequestImageCapture, now.timeIntervalSince(lastOwnShutter) > 1.5,
           ScanHint.shouldTakePicture(signals: signals, progress: progress,
                                      azimuthDeg: place?.azimuthDeg, elevationDeg: place?.elevationDeg,
                                      secondsSincePicture: now.timeIntervalSince(lastPicture)) {
            lastOwnShutter = now
            session.requestImageCapture()
            log?.add("own shutter")
        }
        if now.timeIntervalSince(lastSample) > 2 { lastSample = now; logPlace("place", place) }

        if !session.userCompletedScanPass { appleFlagWasClear = true }
        if session.userCompletedScanPass, appleFlagWasClear {
            circleCompleted(by: "Apple's dial")
        } else if progress.isComplete {
            circleCompleted(by: "own estimate")
        }
    }

    private static func signals(_ feedback: Set<ObjectCaptureSession.Feedback>, dark: Bool) -> ScanHint.Signals {
        var notDetected = false
        if #available(iOS 17.4, *) { notDetected = feedback.contains(.objectNotDetected) }
        return .init(tooFast: feedback.contains(.movingTooFast), tooClose: feedback.contains(.objectTooClose),
                     tooFar: feedback.contains(.objectTooFar), tooDark: dark,
                     notInView: feedback.contains(.outOfFieldOfView), notDetected: notDetected)
    }

    // MARK: circles

    /// Count the pictures taken since the last look; true = there are new
    /// ones. They belong to the circle being walked.
    private func countPictures(at place: (azimuthDeg: Double, elevationDeg: Double)?) -> Bool {
        guard let counter = session?.numberOfShotsTaken else { return false }
        // Not documented: the counter may start again after a turn.
        let new = counter >= lastCounter ? counter - lastCounter : counter
        lastCounter = counter
        guard new > 0 else { return false }
        // The newest one was taken here; more than one at a time means the
        // others have no place until their files are read.
        pictures += (0..<new).map { .init(looked: $0 == new - 1 ? place : nil) }
        circles += Array(repeating: progress.pass.rawValue, count: new)
        shots += new
        hud.pictures = shots
        saveCircles()
        return true
    }

    private func setCircle(_ pass: ScanPass) {
        // One that was still being taken belongs to the circle before.
        _ = countPictures(at: nil)
        progress = CircleProgress(pass: pass, firstCircleHeight: firstCircleHeight)
        circleStart = pictures.count
        appleFlagWasClear = false
        lastProgress = Date()
        lastPicture = Date()
        hud.pass = pass
        hud.plan = project.circlePlan
        hud.turnTo = pass
        hud.covered = progress.covered
        hud.percent = nil
        hints = HintFilter()
        way = nil
        hud.hint = .keepGoing
        log?.add("circle begins", detail: "\(pass)")
    }

    private func rememberPercent() {
        guard progress.pass != .extra, progress.percent > 0 else { return }
        project.circlePercents[progress.pass.rawValue] =
            max(project.circlePercents[progress.pass.rawValue] ?? 0, progress.percent)
        project.save()
    }

    private func circleCompleted(by whom: String) {
        log?.add("circle complete", detail: whom, numbers: ["percent": Double(progress.percent)])
        let pass = progress.pass
        if pass != .extra { project.completedCircles.insert(pass) }
        project.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        moveOn()
    }

    /// "This circle is done": always allowed, but only a circle that was
    /// really covered counts; the answer screen names the rest.
    private func circleDoneByHand() {
        log?.add("button", detail: "this circle is done", numbers: ["percent": Double(progress.percent)])
        moveOn()
    }

    private func moveOn() {
        guard let session, session.state == .capturing else { return }
        rememberPercent()
        if progress.pass == .around { firstCircleHeight = progress.middleHeight }
        switch progress.pass.next(done: project.completedCircles,
                                  bottomSkippedOnPurpose: project.bottomSkippedOnPurpose) {
        case nil:
            hud.phase = .saving
            session.finish()
        case .some(let next) where next.isLyingDown || next == .flipped:
            session.pause()
            hud.turnTo = next
            hud.phase = .turnOver
        case .some(let next):
            session.beginNewScanPass()
            setCircle(next)
            hud.banner = t("Circle 1 is done. Now the same again, from higher up")
            bannerUntil = Date().addingTimeInterval(4)
        }
    }

    // MARK: buttons

    var actions: ScanHUDActions {
        ScanHUDActions(
            findObject: { [weak self] in self?.findObject() },
            refitBox: { [weak self] in
                self?.log?.add("button", detail: "fit the box again")
                self?.hud.boxWaits = false; self?.boxSince = Date()
                self?.session?.resetDetection()
            },
            startCircle: { [weak self] in
                self?.log?.add("button", detail: "start the circle")
                self?.lastProgress = Date(); self?.lastPicture = Date()
                self?.session?.startCapturing()
            },
            circleDone: { [weak self] in self?.circleDoneByHand() },
            pause: { [weak self] in
                self?.log?.add("button", detail: "pause")
                self?.hud.phase = .paused
                self?.session?.pause()
            },
            resume: { [weak self] in
                guard let self, let session = self.session else { return }
                self.log?.add("button", detail: "continue")
                self.lastProgress = Date(); self.lastPicture = Date()
                self.hud.phase = .circling
                session.resume()
            },
            turned: { [weak self] in self?.turned() },
            cannotLieDown: { [weak self] in self?.cannotLieDown() },
            finish: { [weak self] in
                self?.log?.add("button", detail: "stop")
                self?.finishAndKeep()
            },
            torch: { [weak self] in self?.toggleTorch() })
    }

    private func note(_ text: String) {
        hud.note = text
        noteUntil = Date().addingTimeInterval(6)
    }

    private func findObject() {
        guard let session else { return }
        let found = session.startDetecting()
        log?.add("button", detail: found ? "find the object: found" : "find the object: not found")
        if !found { note(t("The phone does not see the object yet. Put it in the middle of the picture, hold still, and tap again.")) }
    }

    private func turned() {
        guard let session else { return }
        log?.add("button", detail: "lying down")
        // Begin while still paused, as Apple describes for the flip. The
        // session then asks for the object and its box again.
        session.beginNewScanPassAfterFlip()
        setCircle(hud.turnTo)
        hud.phase = .starting
        session.resume()
    }

    /// From the turn screen (paused) or when a continued scan starts with a
    /// lying circle (nothing taken yet).
    private func cannotLieDown() {
        guard let session else { return }
        log?.add("button", detail: "cannot lie down")
        project.bottomSkippedOnPurpose = true
        project.save()
        if hud.turnTo == .otherSide { finishAndKeep(); return }
        if session.isPaused {
            // It still stands where it stood: the same box, no new search.
            session.beginNewScanPass()
            hud.phase = .starting
            session.resume()
        }
        setCircle(ScanPass.first(done: project.completedCircles, bottomSkippedOnPurpose: true))
    }

    private func finishAndKeep() {
        guard let session else { return }
        rememberPercent()
        if session.isPaused { session.resume() }
        if session.state == .capturing {
            hud.phase = .saving
            session.finish()    // then .completed, then finished()
        } else {
            leave()             // finish() is ignored here; leave() keeps them
            onFinished()
        }
    }

    /// What the camera wrote into the pictures not read yet: the brightness,
    /// and where the phone stood. Only the header is read, not the picture.
    private func readNewPictures() {
        guard let folder = folders?.imagesURL else { return }
        let unread = pictures.indices.filter { pictures[$0].position == nil }.suffix(6)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))   // let it be written
            let read = await Task.detached { () -> [(index: Int, header: PictureHeader)] in
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                    .filter(CaptureFolders.isPicture).sorted()
                return unread.filter { $0 < names.count }.compactMap { index in
                    PictureHeader(folder.appendingPathComponent(names[index])).map { (index, $0) }
                }
            }.value
            self?.take(read)
        }
    }

    private func take(_ read: [(index: Int, header: PictureHeader)]) {
        for (index, header) in read where index < pictures.count {
            pictures[index].position = header.position
            pictures[index].direction = header.direction
        }
        if let value = read.last?.header.brightness {
            light.addPicture(brightness: value, at: Date().timeIntervalSinceReferenceDate)
            log?.add("brightness", numbers: ["value": (value * 100).rounded() / 100])
        }
        // The real places replace the estimate for this circle.
        let circle = Array(pictures.dropFirst(circleStart))
        guard hud.phase == .circling, circle.contains(where: { $0.position != nil }) else { return }
        let estimate = progress.percent
        progress.replace(with: PicturePlaces.places(circle))
        log?.add("real places", numbers: ["estimate": Double(estimate), "percent": Double(progress.percent),
                                          "read": Double(circle.filter { $0.position != nil }.count),
                                          "pictures": Double(circle.count)])
    }

    /// Only by hand. Apple asks for even light, and a light that moves with
    /// the phone moves the shadows; it may only come on by itself once real
    /// pictures show that it does no harm.
    private func toggleTorch() {
        let wanted = !hud.torchOn
        log?.add("button", detail: wanted ? "light on" : "light off")
        if wanted { switchLightOn() } else { switchLightOff() }
    }

    private func switchLightOff() {
        lightWatch?.cancel(); lightWatch = nil
        hud.torchOn = false
        _ = Torch.set(false)
    }

    /// Switch on, read back, and watch the scan: iOS may switch the light
    /// off again (tried 3 times), and another Apple camera view is reported
    /// to freeze with it. If the scan stalls, the light goes off again.
    private func switchLightOn() {
        lightWatch?.cancel()
        hud.torchOn = true
        let shotsBefore = shots
        lightWatch = Task { [weak self] in
            var worked = false, tries = 0, lostSeconds = 0.0, waitingForPicture = 0.0
            for step in 0..<40 {                         // 20 seconds
                guard let self, let session = self.session, !Task.isCancelled else { return }
                if !Torch.isOn {
                    if tries == 3 { self.lightFailed("refused or switched off by iOS"); return }
                    tries += 1
                    self.log?.add("torch", detail: "try \(tries): \(Torch.set(true) ? "accepted" : "refused")")
                }
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                if session.isPaused || session.state != .capturing { continue }
                if session.cameraTracking == .normal { lostSeconds = 0 } else { lostSeconds += 0.5 }
                waitingForPicture = self.lastOwnShutter > self.lastPicture ? waitingForPicture + 0.5 : 0
                if lostSeconds >= 3 { self.lightFailed("tracking stopped"); return }
                if waitingForPicture >= 6 { self.lightFailed("pictures stopped"); return }
                if step >= 10, self.shots >= shotsBefore + 3, Torch.isOn, !worked {
                    worked = true
                    self.log?.add("torch", detail: "works during the scan")
                }
            }
            self?.lightWatch = nil
        }
    }

    private func lightFailed(_ why: String) {
        log?.add("torch", detail: "off again: \(why)")
        switchLightOff()
        note(t("The phone does not allow its light in a scan. Use a lamp."))
    }

    // MARK: pictures into the project

    /// Saved with every picture, so it is there even if the app is closed.
    private func saveCircles() {
        guard let folders, let data = try? JSONEncoder().encode(CircleList(circles: circles)) else { return }
        try? data.write(to: folders.folderURL.appendingPathComponent(CircleList.fileName), options: .atomic)
    }

    private func finished() {
        guard let folders else { return }
        self.folders = nil
        session = nil
        stopSensors()
        do {
            try Self.keepPictures(of: folders, in: project)
            log?.add("saved", numbers: ["pictures in project": Double(project.imageCount)])
            onFinished()
        } catch {
            log?.add("save error", detail: "\(error)")
            failure = t("The scan is finished, but some pictures could not be moved. They are kept, and the app tries again at its next start. (%@)", error.localizedDescription)
        }
    }

    private func captureFailed(_ error: Error) {
        guard let folders else { return }
        self.folders = nil
        session = nil
        log?.add("session failed", detail: "\(error)")
        rememberPercent()
        stopSensors()
        let before = project.imageCount
        try? Self.keepPictures(of: folders, in: project)
        failure = project.imageCount > before
            ? t("The scan stopped. Its pictures are kept: go back and continue the scan. (%@)", error.localizedDescription)
            : t("The scan stopped before it took a picture. Go back and try again. (%@)", error.localizedDescription)
    }

    private static func hasEnded(_ state: ObjectCaptureSession.CaptureState) -> Bool {
        switch state {
        case .completed, .failed: return true
        default: return false
        }
    }

    /// Bring the session's pictures into the project and measure again. The
    /// new measurement is saved even if a file could not be moved.
    private static func keepPictures(of folders: CaptureFolders.Session, in project: ScanProject) throws {
        defer {
            if project.imageCount > 0 {
                let stats = CaptureStatsBuilder.stats(for: project)
                project.captureStats = stats
                project.coverage = CaptureStatsBuilder.manifestCoverage(for: project)
                project.lastAnswer = EnoughToPrint.decide(capture: stats, coverage: project.coverage, mesh: nil)
            }
            project.save()
        }
        try project.captureFolders.importPictures(from: folders)
    }

    // MARK: log

    private func logPlace(_ kind: String, _ place: (azimuthDeg: Double, elevationDeg: Double)?) {
        var numbers = ["percent": Double(progress.percent), "pictures": Double(shots)]
        if let place {
            numbers["azimuth"] = place.azimuthDeg.rounded()
            numbers["height"] = place.elevationDeg.rounded()
        }
        log?.add(kind, numbers: numbers)
    }

    private func logChanges(_ session: ObjectCaptureSession) {
        let state = "\(session.state)" + (session.isPaused ? " (paused)" : "")
        if state != loggedState { loggedState = state; log?.add("state", detail: state) }
        let feedback = session.feedback.map { "\($0)" }.sorted().joined(separator: ",")
        if feedback != loggedFeedback { loggedFeedback = feedback; log?.add("feedback", detail: feedback) }
        let tracking = "\(session.cameraTracking)"
        if tracking != loggedTracking { loggedTracking = tracking; log?.add("tracking", detail: tracking) }
    }
}
#endif
