// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import Foundation

/// How much of ONE circle around the object has been photographed.
///
/// Apple's ObjectCaptureSession shows a dial but gives the app no value for
/// it, only "the whole pass is complete". This is our own ESTIMATE, from
/// the direction the phone looks (Core Motion, gravity-aligned) at the
/// moment each picture is taken: someone walking around an object keeps the
/// phone pointed at it, so the look direction tells where they stand.
/// Checked on the first real scan (24 Dec 2026, 90 solved pictures): the
/// look direction was off from the solved position by 3.6 degrees (median),
/// under 12 degrees for 90% of the pictures.
///
/// Angles: `azimuthDeg` is where the phone stands, counter-clockwise seen
/// from above; `elevationDeg` is how high it stands (0 = level, 90 = above).
public struct CircleProgress: Codable, Sendable {

    public static let sectorCount = 24
    public static let sectorDeg = 360.0 / Double(sectorCount)

    public let pass: ScanPass
    /// Heights that count for this circle.
    public let heights: ClosedRange<Double>
    public private(set) var covered: [Bool]
    /// Heights of the pictures that counted.
    public private(set) var usedHeights: [Double] = []

    /// `firstCircleHeight`: the usual height of circle 1, when it is known,
    /// so "from higher up" is really higher and not the same circle twice.
    public init(pass: ScanPass, firstCircleHeight: Double? = nil) {
        self.pass = pass
        covered = Array(repeating: false, count: Self.sectorCount)
        switch pass {
        // One standing circle must also see the top.
        case .around: heights = 12...55
        case .oneSide, .otherSide: heights = 5...50
        case .higher:
            let low = min(55, max(35, (firstCircleHeight ?? 25) + 10))
            heights = low...78
        case .flipped: heights = 10...60
        case .extra: heights = 0...70
        }
    }

    public var percent: Int { covered.filter { $0 }.count * 100 / Self.sectorCount }
    public var isComplete: Bool { covered.allSatisfy { $0 } }
    public var middleHeight: Double? {
        usedHeights.isEmpty ? nil : usedHeights.sorted()[usedHeights.count / 2]
    }

    static func sector(_ azimuthDeg: Double) -> Int {
        let a = azimuthDeg.truncatingRemainder(dividingBy: 360)
        return Int((a < 0 ? a + 360 : a) / sectorDeg) % sectorCount
    }

    public func isCovered(azimuthDeg: Double) -> Bool { covered[Self.sector(azimuthDeg)] }

    /// A picture was taken from here. It counts for its own sector and the
    /// nearer neighbour (7.5 degrees to each side), so a finished circle has
    /// no gap over 45 degrees; the print check allows 60. Returns true when
    /// it filled something new.
    @discardableResult
    public mutating func addPicture(azimuthDeg: Double, elevationDeg: Double) -> Bool {
        guard heights.contains(elevationDeg) else { return false }
        usedHeights.append(elevationDeg)
        var filled = false
        let half = Self.sectorDeg / 2
        for offset in [-half, 0, half] {
            let index = Self.sector(azimuthDeg + offset)
            if !covered[index] { covered[index] = true; filled = true }
        }
        return filled
    }

    /// Start again from a better list of the same pictures.
    public mutating func replace(with places: [(azimuthDeg: Double, elevationDeg: Double)]) {
        covered = Array(repeating: false, count: Self.sectorCount)
        usedHeights = []
        for place in places { addPicture(azimuthDeg: place.azimuthDeg, elevationDeg: place.elevationDeg) }
    }

    /// The way to the nearest missing part, in degrees to walk while facing
    /// the object: positive = to the person's right. nil = nothing missing.
    /// 0 = the phone stands at a missing part now.
    public func turnToNearestMissing(fromAzimuthDeg azimuth: Double) -> Double? {
        let here = Self.sector(azimuth)
        if !covered[here] { return 0 }
        for step in 1...(Self.sectorCount / 2) {
            if !covered[(here + step) % Self.sectorCount] { return Double(step) * Self.sectorDeg }
            if !covered[(here - step + Self.sectorCount) % Self.sectorCount] {
                return -Double(step) * Self.sectorDeg
            }
        }
        return nil
    }
}

/// The one thing to do right now. The strongest problem wins.
public enum ScanHint: String, Codable, Sendable {
    case pointAtObject, slower, further, closer, moreLight, lower, higher
    case goRight, goLeft, holdStill, keepGoing, distanceGood

    /// What Apple's session says about the picture, as plain values so this
    /// can be tested without a camera.
    public struct Signals: Equatable, Sendable {
        public var tooFast = false, tooClose = false, tooFar = false
        /// From LightJudge, not from Apple's feedback alone.
        public var tooDark = false, notInView = false
        public init() {}
        public init(tooFast: Bool = false, tooClose: Bool = false, tooFar: Bool = false,
                    tooDark: Bool = false, notInView: Bool = false) {
            self.tooFast = tooFast; self.tooClose = tooClose; self.tooFar = tooFar
            self.tooDark = tooDark; self.notInView = notInView
        }
    }

    /// After this long at a missing part without a picture, say what to do.
    public static let stallSeconds = 6.0

    public static func now(signals: Signals, progress: CircleProgress,
                           azimuthDeg: Double?, elevationDeg: Double?,
                           secondsSinceProgress: Double) -> ScanHint {
        if signals.notInView { return .pointAtObject }
        if signals.tooDark { return .moreLight }
        if signals.tooFast { return .slower }
        if signals.tooClose { return .further }
        if signals.tooFar { return .closer }
        guard let azimuthDeg, let elevationDeg else { return .keepGoing }
        if elevationDeg > progress.heights.upperBound { return .lower }
        if elevationDeg < progress.heights.lowerBound { return .higher }
        guard let turn = progress.turnToNearestMissing(fromAzimuthDeg: azimuthDeg) else { return .keepGoing }
        if turn != 0 { return turn > 0 ? .goRight : .goLeft }
        if secondsSinceProgress > stallSeconds { return .holdStill }
        return .keepGoing
    }

    /// Whether the app should press the shutter itself: the phone stands at
    /// a missing part, the picture would be good, and Apple's automatic
    /// shutter has not fired. In the first real scan it stayed silent for
    /// 10 to 38 seconds at a time.
    public static func shouldTakePicture(signals: Signals, progress: CircleProgress,
                                         azimuthDeg: Double?, elevationDeg: Double?,
                                         secondsSincePicture: Double) -> Bool {
        guard secondsSincePicture >= 1.5, let azimuthDeg, let elevationDeg else { return false }
        if signals.tooFast || signals.tooClose || signals.tooFar || signals.tooDark || signals.notInView { return false }
        return progress.heights.contains(elevationDeg) && !progress.isCovered(azimuthDeg: azimuthDeg)
    }
}

/// Makes the hints readable: one at a time, only after its cause has lasted
/// a moment, and kept long enough to read. Near/far flipping therefore
/// changes nothing on the screen. When the distance is right again it says
/// so once, so the person knows the step worked.
public struct HintFilter: Sendable {
    public static let mustLast = 0.8      // seconds before a new hint shows
    public static let staysFor = 2.5      // seconds a shown hint stays

    public private(set) var shown = ScanHint.keepGoing
    private var shownAt = -Double.infinity
    private var candidate = ScanHint.keepGoing
    private var candidateSince = 0.0

    public init() {}

    /// `now` in seconds, any start. Returns the hint to show.
    public mutating func update(_ hint: ScanHint, at now: Double) -> ScanHint {
        if hint != candidate { candidate = hint; candidateSince = now }
        guard now - candidateSince >= Self.mustLast, now - shownAt >= Self.staysFor else { return shown }
        var next = candidate
        if next == .keepGoing, shown == .closer || shown == .further { next = .distanceGood }
        if next != shown { shown = next; shownAt = now }
        return shown
    }
}

/// Whether it is REALLY too dark. Apple's feedback says "low light" for a
/// passing shadow, and did so through the whole first real scan although
/// not one of its pictures was dark. So: it must last, and the newest
/// pictures must be dark as well.
public struct LightJudge: Sendable {
    public static let mustLast = 4.0
    /// APEX brightness the camera writes in each picture (one step down =
    /// half the light). The first real scan, in a normally lit room with
    /// shadows, had 1.3 to 3.6. Where pictures really get too noisy for the
    /// model is not measured yet; this bar is a careful guess below that.
    public static let darkBrightness = 0.5

    private var darkSince: Double?
    private var newest: [Double] = []
    private var lastPicture = -Double.infinity

    public init() {}

    public mutating func addPicture(brightness: Double, at now: Double) {
        newest = Array((newest + [brightness]).suffix(3))
        lastPicture = now
    }

    /// `low`, `tooDark`: Apple's two feedback values.
    public mutating func isDark(low: Bool, tooDark: Bool, at now: Double) -> Bool {
        guard low || tooDark else { darkSince = nil; return false }
        let since = darkSince ?? now
        darkSince = since
        guard now - since >= Self.mustLast else { return false }
        // Too dark for Apple to take any picture: nothing newer to measure.
        if now - lastPicture > 6 { return tooDark }
        return newest.sorted()[newest.count / 2] < Self.darkBrightness
    }
}
