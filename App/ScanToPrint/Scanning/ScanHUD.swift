// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MacroKinetic MediaTech Limited
import SwiftUI
import ScanToPrintCore

/// Everything the scan screen shows on top of the camera, as plain values:
/// the real scan fills it, and the screenshot tour can show it without a
/// camera (the Simulator has none).
struct ScanHUDState {
    enum Phase { case starting, place, box, circling, paused, turnOver, saving }
    var phase = Phase.starting
    var pass = ScanPass.around
    var plan: [ScanPass] = [.around, .oneSide, .otherSide]
    /// What the person is asked to do on the turn screen.
    var turnTo = ScanPass.oneSide
    /// nil = the phone gives no motion data, so there is no honest number.
    var percent: Int?
    var covered: [Bool] = Array(repeating: false, count: CircleProgress.sectorCount)
    /// The sector the phone stands in.
    var here: Int?
    var hint = ScanHint.keepGoing
    var pictures = 0
    /// The box is there for a while and nobody started.
    var boxWaits = false
    /// "Circle 1 is done", shown for a moment.
    var banner: String?
    /// An answer to a tap that did not work.
    var note: String?
    var torchOn = false
    var hasTorch = true
}

struct ScanHUDActions {
    var findObject: () -> Void = {}
    var refitBox: () -> Void = {}
    var startCircle: () -> Void = {}
    var circleDone: () -> Void = {}
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var turned: () -> Void = {}
    var cannotLieDown: () -> Void = {}
    var finish: () -> Void = {}
    var torch: () -> Void = {}
}

struct ScanHUD: View {
    @Environment(AppModel.self) private var model
    let state: ScanHUDState
    let actions: ScanHUDActions
    @State private var askSkipRest = false

    var body: some View {
        if state.phase == .turnOver {
            turnOverCard
        } else if state.phase == .paused {
            pausedCard
        } else {
            VStack(spacing: 10) {
                topCard
                if let note = state.note { small(note) }
                Spacer()
                controls
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .confirmationDialog(leaveCircleTitle, isPresented: $askSkipRest, titleVisibility: .visible) {
                Button(t("Go on without the rest")) { actions.circleDone() }
                Button(t("Keep scanning this circle"), role: .cancel) {}
            }
        }
    }

    private var leaveCircleTitle: String {
        guard let percent = state.percent else { return t("Is this circle really all the way around?") }
        return t("This circle is about %lld%%. The part that is missing will show in the answer.", percent)
    }

    // MARK: top

    private var topCard: some View {
        HStack(spacing: 14) {
            if state.phase == .circling {
                CircleMap(covered: state.covered, here: state.here, percent: state.percent,
                          color: model.skin.accentColor)
                    .frame(width: 84, height: 84)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    CirclePictures(plan: state.plan, current: state.pass, color: model.skin.accentColor)
                    Text(GuidanceText.circleName(state.pass, in: state.plan))
                        .font(model.skin.font(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(state.banner ?? instruction)
                    .font(model.skin.font(.headline))
                    .fixedSize(horizontal: false, vertical: true)
                if state.phase == .circling {
                    Text(countLine)
                        .font(model.skin.font(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
        .accessibilityElement(children: .combine)
    }

    private var countLine: String {
        let left = state.covered.filter { !$0 }.count * Int(CircleProgress.sectorDeg)
        guard state.percent != nil else { return t("%lld pictures", state.pictures) }
        return t("%1$lld pictures, about %2$lld° left", state.pictures, left)
    }

    private var instruction: String {
        switch state.phase {
        case .starting: return t("Getting ready...")
        case .place:
            return state.pass.isLyingDown
                ? t("Lay it on its side. Point the phone at it and tap.")
                : t("Put it straight on the table. Point the phone at it and tap.")
        case .box where state.boxWaits: return t("Does the box fit around the object? Then tap Start the circle.")
        case .box: return t("The box must hold the whole object and nothing else. Drag its sides if needed.")
        case .circling: return GuidanceText.text(state.hint, pass: state.pass)
        case .turnOver, .paused: return ""
        case .saving: return t("Saving the pictures...")
        }
    }

    // MARK: bottom

    @ViewBuilder
    private var controls: some View {
        switch state.phase {
        case .place:
            BigButton(t("Find the object")) { actions.findObject() }
            if state.pass.isLyingDown { quiet(cannotTitle) { actions.cannotLieDown() } }
            if state.pictures > 0 { quiet(t("Finish now and keep the pictures")) { actions.finish() } }
        case .box:
            BigButton(t("Start the circle")) { actions.startCircle() }
            quiet(t("Fit the box again")) { actions.refitBox() }
        case .circling:
            HStack {
                torchButton
                quiet(t("This circle is done")) {
                    if state.percent == 100 { actions.circleDone() } else { askSkipRest = true }
                }
                quiet(t("Pause"), image: "pause.fill") { actions.pause() }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var torchButton: some View {
        if state.hasTorch {
            quiet(state.torchOn ? t("Light off") : t("Light on"),
                  image: state.torchOn ? "flashlight.on.fill" : "flashlight.off.fill") { actions.torch() }
        }
    }

    private func quiet(_ title: String, image: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let image { Image(systemName: image) }
                Text(title).multilineTextAlignment(.center)
            }
            .font(model.skin.font(.caption))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(model.skin.font(.caption))
            .multilineTextAlignment(.center)
            .padding(10)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: model.skin.cornerRadius))
    }

    // MARK: pause

    private var pausedCard: some View {
        VStack(spacing: 20) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 64)).foregroundStyle(model.skin.accentColor)
            Text(t("Paused")).font(model.skin.font(.title))
            Text(t("Leave the object where it is. Nothing is lost."))
                .font(model.skin.font()).multilineTextAlignment(.center)
            BigButton(t("Go on")) { actions.resume() }
            quiet(t("Finish now and keep the pictures")) { actions.finish() }
            Text(t("You can go on with this scan later. The circle you are in then starts again; finished circles stay."))
                .font(model.skin.font(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(model.skin.backgroundColor)
    }

    // MARK: lay it down

    private var cannotTitle: String {
        state.turnTo == .otherSide || state.pass == .otherSide ? t("It cannot lie on that side") : t("It cannot lie down")
    }

    private var turnOverCard: some View {
        ScrollView {
            VStack(spacing: 20) {
                CirclePictures(plan: [state.turnTo], current: nil, color: model.skin.accentColor, size: 120)
                Text(state.turnTo == .otherSide ? t("Now lay it on its other side") : t("Now lay the object on one side"))
                    .font(model.skin.font(.title)).multilineTextAlignment(.center)
                Text(state.turnTo == .otherSide
                     ? t("The same once more. This is the last circle.")
                     : t("The phone cannot see the side it stands on. Lay it down, on page 2 of the scan sheet if you use one. Then walk around it again."))
                    .font(model.skin.font()).multilineTextAlignment(.center)
                BigButton(t("It is lying down")) { actions.turned() }
                quiet(cannotTitle) { actions.cannotLieDown() }
                Text(state.turnTo == .otherSide
                     ? t("Then the scan ends here, and a part of the bottom in the print is a guess.")
                     : t("Then circle 2 is from higher up. The bottom is not scanned, and its shape in the print is a guess."))
                    .font(model.skin.font(.caption)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(model.skin.backgroundColor)
    }
}

/// The circles as small pictures: how the object lies on the table, and
/// how high the phone is. The one being walked is coloured.
struct CirclePictures: View {
    var plan: [ScanPass] = [.around, .oneSide, .otherSide]
    let current: ScanPass?
    let color: Color
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: size / 5) {
            ForEach(plan, id: \.rawValue) { pass in
                Canvas { context, area in draw(pass, in: area, &context) }
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ pass: ScanPass, in area: CGSize, _ context: inout GraphicsContext) {
        let on = current == nil || current == pass
        let ink = GraphicsContext.Shading.color(on ? color : .gray.opacity(0.45))
        let w = area.width, h = area.height
        // The object: a peg with a head and a foot, so its position is easy
        // to see. Drawn standing, then turned around its middle.
        let turn: Double = switch pass {
        case .oneSide: -90
        case .otherSide: 90
        case .flipped: 180
        default: 0
        }
        // Lying, it is lower: its middle sits half its width above the table.
        let middle = CGPoint(x: w * 0.31, y: pass.isLyingDown ? h * 0.76 : h * 0.62)
        var object = context
        object.translateBy(x: middle.x, y: middle.y)
        object.rotate(by: .degrees(turn))
        object.fill(Path(ellipseIn: CGRect(x: -w * 0.11, y: -h * 0.28, width: w * 0.22, height: h * 0.22)), with: ink)
        var skirt = Path()
        skirt.move(to: CGPoint(x: -w * 0.05, y: -h * 0.08))
        skirt.addLine(to: CGPoint(x: w * 0.05, y: -h * 0.08))
        skirt.addLine(to: CGPoint(x: w * 0.14, y: h * 0.28))
        skirt.addLine(to: CGPoint(x: -w * 0.14, y: h * 0.28))
        skirt.closeSubpath()
        object.fill(skirt, with: ink)
        // The table.
        context.fill(Path(CGRect(x: 0, y: h * 0.91, width: w * 0.66, height: h * 0.05)), with: ink)
        // The phone, tilted to look at it.
        let high = pass == .higher
        var phone = context
        phone.translateBy(x: w * (high ? 0.72 : 0.86), y: h * (high ? 0.16 : 0.42))
        phone.rotate(by: .degrees(high ? 50 : 22))
        phone.fill(Path(roundedRect: CGRect(x: -w * 0.07, y: -h * 0.18, width: w * 0.14, height: h * 0.36),
                        cornerRadius: w * 0.04), with: ink)
    }
}

/// The circle seen from above: filled = photographed, grey = missing, and
/// the person always stands at the bottom, so left and right are true.
struct CircleMap: View {
    let covered: [Bool]
    let here: Int?
    let percent: Int?
    let color: Color

    var body: some View {
        ZStack {
            Canvas { context, size in
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - 7
                let step = 360.0 / Double(covered.count)
                for index in covered.indices {
                    let relative = Double(index - (here ?? 0)) * step
                    var arc = Path()
                    arc.addArc(center: centre, radius: radius,
                               startAngle: .degrees(90 - relative - step / 2 + 1.5),
                               endAngle: .degrees(90 - relative + step / 2 - 1.5), clockwise: false)
                    context.stroke(arc, with: .color(covered[index] ? color : .gray.opacity(0.35)), lineWidth: 9)
                }
                if here != nil {
                    let dot = CGRect(x: centre.x - 5, y: centre.y + radius - 5, width: 10, height: 10)
                    context.fill(Path(ellipseIn: dot), with: .color(.primary))
                }
            }
            Text(percent.map { "\($0)%" } ?? "–").font(.system(size: 17, weight: .bold)).monospacedDigit()
        }
        .accessibilityLabel(percent.map { "\($0)%" } ?? "")
    }
}
