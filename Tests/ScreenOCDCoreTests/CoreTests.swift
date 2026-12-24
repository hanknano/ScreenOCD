import CoreGraphics
import Foundation
import Testing
@testable import ScreenOCDCore

/// Displays with a true size and a true place on the desk. The eye's answer (Match) is computed from the truth.
struct Desk {
    var displays: [Display], mm: [CGRect]

    func match(_ i: Int, _ j: Int, _ axis: Axis = .vertical) -> Match {
        let lo = max(axis.low(mm[i]), axis.low(mm[j])), hi = min(axis.high(mm[i]), axis.high(mm[j]))
        let lines = [lo + (hi - lo) * 0.2, lo + (hi - lo) * 0.8]
        let f = { (k: Int) in lines.map { Double(($0 - axis.low(self.mm[k])) / axis.length(self.mm[k])) } }
        return Match(first: displays[i].id, second: displays[j].id, axis: axis, onFirst: f(i), onSecond: f(j))
    }
    func truth(_ p: CGPoint, _ axis: Axis = .vertical) -> CGFloat {
        let i = displays.firstIndex { $0.frame.contains(p) }!
        return axis.low(mm[i]) + (axis.along(p) - axis.low(displays[i].frame)) / axis.length(displays[i].frame) * axis.length(mm[i])
    }
    func on(_ p: CGPoint) -> Int? { displays.firstIndex { $0.frame.contains(p) } }
}

/// How macOS moves a pointer: it crosses where another display is right there, otherwise it stops at the edge.
struct Mouse {
    var p: CGPoint, desk: Desk, engine: Engine, now = 0.0, jumps = 0, ghosts = 0
    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        now += 0.008
        var q = CGPoint(x: p.x + dx, y: p.y + dy)
        if desk.on(q) == nil {
            let f = desk.displays[desk.on(p)!].frame
            q = CGPoint(x: min(max(q.x, f.minX), f.maxX - 0.01), y: min(max(q.y, f.minY), f.maxY - 0.01))
        }
        let crossed = desk.on(q) != desk.on(p)
        p = q
        if let t = engine.move(to: q, delta: CGVector(dx: dx.rounded(.towardZero), dy: dy.rounded(.towardZero)), now: now) { if crossed, desk.on(t) == desk.on(q) { ghosts += 1 }; p = t; jumps += 1 }
    }
}

// Home: a 27-inch 5K on the left, a 32-inch 4K turned upright on the right, with its true top 180 mm higher.
func home() -> Desk {
    Desk(displays: [Display(id: "studio", name: "Studio", frame: CGRect(x: 0, y: 0, width: 3200, height: 1800), reportedMM: CGSize(width: 599.85, height: 330.1)),
                    Display(id: "g8", name: "G8", frame: CGRect(x: 3200, y: -470, width: 1692, height: 3008), reportedMM: CGSize(width: 399.8, height: 700.9))],
         mm: [CGRect(x: 0, y: 0, width: 596.7, height: 335.7), CGRect(x: 610, y: -180, width: 392, height: 697)])
}

func mouse(_ d: Desk, _ m: [Match], at p: CGPoint) -> Mouse { Mouse(p: p, desk: d, engine: Engine(displays: d.displays, matches: m)) }

@Test func sameHeightFromTopToBottomBothWays() {
    let d = home(), m = [d.match(0, 1)]
    for y in stride(from: 1.0, to: 1799, by: 37) {
        var a = mouse(d, m, at: CGPoint(x: 3150, y: y))
        let start = d.truth(a.p)
        while d.on(a.p) == 0 { a.move(9, 0) }
        #expect(abs(d.truth(a.p) - start) < 0.5, "right at \(y)")
        for _ in 0..<40 { a.move(9, 0) }
        while d.on(a.p) == 1 { a.move(-9, 0) }
        #expect(abs(d.truth(a.p) - start) < 0.8, "back at \(y)")
    }
}

@Test func partThatSticksOutGoesToTheNearestEnd() {
    let d = home(), m = [d.match(0, 1)]
    for (y, end) in [(-400.0, 0.0), (2500, 1799)] {
        var a = mouse(d, m, at: CGPoint(x: 3230, y: y))
        for _ in 0..<12 where d.on(a.p) == 1 { a.move(-9, 0) }
        #expect(d.on(a.p) == 0)
        #expect(abs(a.p.y - end) <= 1)
        // Straight back: to where it came from, not to the end it slid to.
        for _ in 0..<12 where d.on(a.p) == 0 { a.move(9, 0) }
        #expect(d.on(a.p) == 1)
        #expect(abs(a.p.y - y) < 2, "came back at \(a.p.y), left at \(y)")
    }
}

@Test func slideIsForgottenAfterWalkingAway() {
    let d = home(), m = [d.match(0, 1)]
    var a = mouse(d, m, at: CGPoint(x: 3230, y: -400))
    for _ in 0..<12 where d.on(a.p) == 1 { a.move(-9, 0) }
    for _ in 0..<40 { a.move(-9, 0) }
    let start = d.truth(a.p)
    while d.on(a.p) == 0 { a.move(9, 0) }
    #expect(abs(d.truth(a.p) - start) < 0.5)
}

@Test func outerEdgesAndPlainMovesAreLeftAlone() {
    let d = home(), m = [d.match(0, 1)]
    var a = mouse(d, m, at: CGPoint(x: 40, y: 900))
    for _ in 0..<30 { a.move(-9, 0) }
    for _ in 0..<200 { a.move(0, 9) }
    for _ in 0..<200 { a.move(6, -9) }
    #expect(a.jumps == 0)
    #expect(d.on(a.p) == 0)
}

@Test func threeSideBySide() {
    // Office: 27-inch 4K, 24-inch 1080p set lower, 27-inch 4K upright. All heights are compared through the middle one.
    let d = Desk(displays: [Display(id: "lg", name: "", frame: CGRect(x: 0, y: 0, width: 3360, height: 1890)),
                            Display(id: "hp", name: "", frame: CGRect(x: 3360, y: 500, width: 1920, height: 1080)),
                            Display(id: "dell", name: "", frame: CGRect(x: 5280, y: -600, width: 1692, height: 3008))],
                 mm: [CGRect(x: 0, y: 0, width: 597, height: 336), CGRect(x: 610, y: 60, width: 527, height: 296), CGRect(x: 1150, y: -120, width: 336, height: 597)])
    let m = [d.match(0, 1), d.match(1, 2)]
    for y in stride(from: 380.0, to: 1850, by: 61) {
        var a = mouse(d, m, at: CGPoint(x: 3300, y: y))
        let start = d.truth(a.p)
        for _ in 0..<600 where d.on(a.p) != 2 { a.move(9, 0) }
        #expect(d.on(a.p) == 2)
        #expect(abs(d.truth(a.p) - start) < 1)
    }
}

@Test func stacked() {
    let d = Desk(displays: [Display(id: "top", name: "", frame: CGRect(x: -300, y: -1080, width: 1920, height: 1080)),
                            Display(id: "laptop", name: "", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117))],
                 mm: [CGRect(x: -100, y: -300, width: 527, height: 296), CGRect(x: 0, y: 0, width: 344, height: 222)])
    let m = [d.match(0, 1, .horizontal)]
    for x in stride(from: 5.0, to: 1720, by: 43) {
        var a = mouse(d, m, at: CGPoint(x: x, y: 30))
        let start = d.truth(a.p, .horizontal)
        for _ in 0..<20 where d.on(a.p) == 1 { a.move(0, -7) }
        #expect(d.on(a.p) == 0)
        #expect(abs(d.truth(a.p, .horizontal) - start) < 0.6)
    }
}

@Test func anotherProgramMovingThePointerIsNotACrossing() {
    let d = home()
    var e = Engine(displays: d.displays, matches: [d.match(0, 1)])
    _ = e.move(to: CGPoint(x: 1000, y: 100), delta: CGVector(dx: 1, dy: 0), now: 0)
    #expect(e.move(to: CGPoint(x: 3900, y: 100), delta: CGVector(dx: 1, dy: 0), now: 0.01) == nil)
}

@Test func lateReportsDoNotBounceThePointerBack() {
    let d = home()
    var e = Engine(displays: d.displays, matches: [d.match(0, 1)])
    let edge = CGPoint(x: 3200, y: -300)
    let target = e.move(to: edge, delta: CGVector(dx: -5, dy: 0), now: 1)
    #expect(target.map { $0.x < 3200 } == true)
    #expect(e.move(to: edge, delta: CGVector(dx: -5, dy: 0), now: 1.004) == nil)
    #expect(e.move(to: CGPoint(x: target!.x - 4, y: target!.y), delta: CGVector(dx: -4, dy: 0), now: 1.012) == nil)
}

@Test func guessIsOnBothDisplaysAndArrangingSettles() {
    let d = home(), n = Layout.neighbours(d.displays)
    #expect(n == [Neighbours(first: 0, second: 1, axis: .vertical)])
    let g = Layout.guess(d.displays[0], d.displays[1], axis: .vertical)
    #expect(g.isUsable && (g.onFirst + g.onSecond).allSatisfy { (0...1).contains($0) })
    var moved = d
    let o = Layout.arranged(d.displays, matches: [d.match(0, 1)])!
    #expect(o[0] == .zero && o[1].x == 3200)
    for i in o.indices { moved.displays[i].frame.origin = o[i] }
    #expect(Layout.arranged(moved.displays, matches: [d.match(0, 1)]) == nil)
    // In the middle of the Studio, macOS and the desk now agree.
    #expect(abs(moved.truth(CGPoint(x: 3199, y: 900)) - moved.truth(CGPoint(x: 3201, y: 900))) < 0.5)
}

@Test func slipsAreRefusedAndProfilesSurviveSaving() throws {
    #expect(!Match(first: "a", second: "b", axis: .vertical, onFirst: [0.2, 0.8], onSecond: [0.6, 0.3]).isUsable)
    #expect(!Match(first: "a", second: "b", axis: .vertical, onFirst: [0.2, 0.21], onSecond: [0.2, 0.8]).isUsable)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("screenocd-\(UUID().uuidString)/p.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    #expect(try Profiles.load(url) == Profiles())
    var p = Profiles()
    p.sets[Profiles.key(home().displays)] = [home().match(0, 1)]
    try p.save(url)
    #expect(try Profiles.load(url) == p)
}

@Test func reportsFromBeforeALateJumpAreIgnored() {
    // The app was busy for 0.3 s: the jump came late and the reports made in between describe the old height.
    let d = home()
    var e = Engine(displays: d.displays, matches: [d.match(0, 1)])
    _ = e.move(to: CGPoint(x: 3196, y: 100), delta: CGVector(dx: 8, dy: 0), now: 1)
    let target = e.move(to: CGPoint(x: 3204, y: 100), delta: CGVector(dx: 8, dy: 0), now: 1.01)!
    e.moved(at: 1.31)
    #expect(e.move(to: CGPoint(x: 3196, y: 100), delta: CGVector(dx: -8, dy: 0), now: 1.2) == nil)
    #expect(e.move(to: CGPoint(x: 3204, y: 100), delta: CGVector(dx: 8, dy: 0), now: 1.3) == nil)
    #expect(e.move(to: CGPoint(x: 3212, y: target.y), delta: CGVector(dx: 8, dy: 0), now: 1.32) == nil)
}

@Test func ourOwnJumpInTheDeltaDoesNoHarm() {
    let d = home()
    var e = Engine(displays: d.displays, matches: [d.match(0, 1)])
    _ = e.move(to: CGPoint(x: 3196, y: 100), delta: CGVector(dx: 8, dy: 0), now: 1)
    let t = e.move(to: CGPoint(x: 3204, y: 100), delta: CGVector(dx: 8, dy: 0), now: 1.01)!
    e.moved(at: 1.011)
    #expect(e.move(to: CGPoint(x: 3206, y: t.y), delta: CGVector(dx: 2, dy: 0), now: 1.1) == nil)
    // Straight back over the edge, and only now macOS reports our jump as well.
    let back = e.move(to: CGPoint(x: 3198, y: t.y), delta: CGVector(dx: -8, dy: t.y - 100), now: 1.11)
    #expect(back.map { abs($0.y - 100) <= 1 } == true)
}

@Test func realHeightsComeFromTheLines() {
    let d = home()
    let h = Sizes.heights(d.displays, matches: [d.match(0, 1)])!
    #expect(abs(h[1] / h[0] - 697 / 335.7) < 0.001)
    #expect(Sizes.heights(d.displays, matches: []) == nil)
    // One above the other: only the widths were compared.
    let s = Desk(displays: [Display(id: "a", name: "", frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080)), Display(id: "b", name: "", frame: CGRect(x: 0, y: 0, width: 1728, height: 1117))],
                 mm: [CGRect(x: 0, y: -300, width: 528, height: 297), CGRect(x: 0, y: 0, width: 345.6, height: 223.4)])
    let k = Sizes.heights(s.displays, matches: [s.match(0, 1, .horizontal)])!
    #expect(abs(k[1] / k[0] - 223.4 / 297) < 0.001)
}

@Test func equalSizes() {
    let d = home(), h = Sizes.heights(d.displays, matches: [d.match(0, 1)])!
    let now = [Mode(width: 3200, height: 1800, hz: 120), Mode(width: 1692, height: 3008, hz: 240)]
    #expect(Sizes.difference(now, heights: h) > 0.2)
    let studio = stride(from: 2560, through: 3840, by: 16).map { Mode(width: $0, height: $0 * 9 / 16, hz: 120) }
    let g8 = [Mode(width: 1440, height: 2560, hz: 240), now[1], Mode(width: 1800, height: 3200, hz: 120), Mode(width: 1890, height: 3360, hz: 120)]
    let o = Sizes.options(current: now, available: [studio, g8], heights: h)
    #expect(!o.isEmpty && o.allSatisfy { $0.difference <= 0.03 && $0.modes != now })
    #expect(o.contains { $0.modes[1] == now[1] && $0.modes[0].width < 2600 })       // only the Studio changes
    #expect(o.contains { $0.modes[1].width == 1890 && $0.difference <= 0.01 })      // most room
    #expect(!o.contains { $0.modes[0] == now[0] })                                  // the upright one cannot get that small
    #expect(Sizes.options(current: [o[0].modes[0], o[0].modes[1]], available: [[o[0].modes[0]], [o[0].modes[1]]], heights: h).isEmpty)
}

@Test func colourIsOnlyEverTurnedDown() {
    #expect(Level.gains(from: [50, 50, 50], warm: 0, green: 0) == [50, 50, 50])
    #expect(Level.gains(from: [50, 50, 50], warm: 3, green: 0) == [50, 47, 44])
    #expect(Level.gains(from: [50, 50, 50], warm: -3, green: 0) == [44, 47, 50])
    #expect(Level.gains(from: [2, 2, 2], warm: 9, green: 0) == [2, 0, 0])
}

@Test func settingsFromTheFirstVersionStillLoad() throws {
    let old = #"{"enabled":true,"sets":{}}"#
    #expect(try JSONDecoder().decode(Profiles.self, from: Data(old.utf8)) == Profiles())
}

@Test func neverSeenAtTheWrongHeight() {
    let d = home(), m = [d.match(0, 1)]
    for speed in [0.3, 0.6, 1.0, 3, 8, 20, 45] {
        for slope in [-0.6, 0, 0.6] {
            for y in [200.0, 700, 1100, 1600] {
                var a = mouse(d, m, at: CGPoint(x: 3200 - speed * 12.5, y: y))
                for _ in 0..<40 where d.on(a.p) == 0 { a.move(speed, speed * slope) }
                #expect(d.on(a.p) == 1)
                for _ in 0..<12 { a.move(speed, 0) }
                for _ in 0..<60 where d.on(a.p) == 1 { a.move(-speed, 0) }
                #expect(d.on(a.p) == 0)
                #expect(a.ghosts == 0, "speed \(speed) slope \(slope) from \(y)")
            }
        }
    }
}

@Test func stoppingShortOfTheEdgeDoesNotCross() {
    // Slowing down towards a scroll bar at the right-hand edge.
    let d = home()
    var a = mouse(d, [d.match(0, 1)], at: CGPoint(x: 3000, y: 300))
    for dx in [40.0, 40, 35, 25, 18, 12, 8, 5, 4, 3, 2, 1, 1, 0.5] { a.move(dx, 0) }
    #expect(d.on(a.p) == 0 && a.jumps == 0)
}

@Test func reportsInABunchDoNotThrowThePointerFar() {
    // Recorded with a real mouse: two reports 0.16 ms apart, 15 points each. It used to land 300 points past the edge.
    let d = home()
    var e = Engine(displays: d.displays, matches: [d.match(0, 1)])
    var landed: CGPoint?
    for (t, x, y) in [(0.0, 3290.0, 1130.0), (0.008, 3257.1, 1145.3), (0.00816, 3242.0, 1150.6), (0.016, 3226.9, 1155.9), (0.01616, 3211.8, 1166.0)] where landed == nil {
        landed = e.move(to: CGPoint(x: x, y: y), delta: CGVector(dx: -15, dy: 5), now: 1 + t)
    }
    #expect(landed != nil && landed!.x >= 3190 && landed!.x < 3200)
}

@Test func aTremblingHandAtTheEdgeDoesNotFlipBackAndForth() {
    let d = home()
    var a = mouse(d, [d.match(0, 1)], at: CGPoint(x: 3190, y: 700))
    for _ in 0..<40 where d.on(a.p) == 0 { a.move(1, 0) }
    let before = a.jumps
    for i in 0..<40 { a.move(i % 2 == 0 ? -1 : 1, 0) }
    #expect(d.on(a.p) == 1 && a.jumps == before)
}

@Test func withEqualSizesThePointerIsLeftAlone() {
    var d = home()
    d.displays[0].frame = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    d.displays[1].frame = CGRect(x: 2560, y: -659, width: 1692, height: 3008)
    d.mm[1] = CGRect(x: 610, y: -153.6, width: 392, height: 700.5)
    for y in stride(from: 5.0, to: 1435, by: 65) {
        for speed in [0.3, 2, 20] {
            var a = mouse(d, [d.match(0, 1)], at: CGPoint(x: 2560 - speed * 8.5, y: y))
            for _ in 0..<20 { a.move(speed, 0) }
            #expect(d.on(a.p) == 1 && a.jumps == 0 && a.p.y == y)
            for _ in 0..<40 { a.move(-speed, 0) }
            #expect(d.on(a.p) == 0 && a.jumps == 0 && a.p.y == y)
        }
    }
}

// MARK: Touching only at a corner

func apart(_ d: Desk, _ m: [Match], at p: CGPoint) -> Mouse {
    var real = d
    for (i, o) in Layout.apart(d.displays)!.enumerated() { real.displays[i].frame.origin = o }
    return Mouse(p: p, desk: real, engine: Engine(displays: Layout.together(real.displays, matches: m)!, matches: m, real: real.displays.map(\.frame)))
}

@Test func apartTheSameHeightBothWaysAtEverySpeed() {
    let d = home(), m = [d.match(0, 1)]
    for y in stride(from: 1.0, to: 1799, by: 58) {
        for speed in [0.3, 1, 6, 45, 160] {
            var a = apart(d, m, at: CGPoint(x: 3200 - speed * 6.5, y: y))
            let t = a.desk.truth(a.p)
            for _ in 0..<12 where a.desk.on(a.p) == 0 { a.move(speed, 0) }
            #expect(a.desk.on(a.p) == 1 && abs(a.desk.truth(a.p) - t) < 0.3, "right from \(y) at \(speed)")
            for _ in 0..<700 where a.desk.on(a.p) == 1 { a.move(-speed, 0) }
            #expect(a.desk.on(a.p) == 0 && abs(a.desk.truth(a.p) - t) < 0.5, "left to \(y) at \(speed)")
            #expect(a.jumps == 2 && a.ghosts == 0)
        }
    }
}

@Test func apartTheEdgeCanBeReachedAndAFastPointerDoesNotStick() {
    let d = home(), m = [d.match(0, 1)]
    var a = apart(d, m, at: CGPoint(x: 3190, y: 700))
    for _ in 0..<8 { a.move(1, 0) }
    #expect(a.p.x == 3198 && a.jumps == 0)          // a scroll bar at the very edge
    var b = apart(d, m, at: CGPoint(x: 3150, y: 700))
    b.move(120, 0)
    #expect(b.desk.on(b.p) == 1 && b.p.x - b.desk.displays[1].frame.minX > 60)
}

@Test func apartATremblingHandStays() {
    let d = home()
    var a = apart(d, [d.match(0, 1)], at: CGPoint(x: 3190, y: 700))
    for _ in 0..<40 where a.desk.on(a.p) == 0 { a.move(1, 0) }
    for i in 0..<40 { a.move(i % 2 == 0 ? -1 : 1, 0) }
    #expect(a.desk.on(a.p) == 1 && a.jumps == 1)
}

@Test func apartTheOutsideEdgesStopThePointer() {
    let d = home(), m = [d.match(0, 1)]
    for (dx, dy) in [(-9.0, 0.0), (0, -9), (0, 9), (-9, 9)] {
        var a = apart(d, m, at: CGPoint(x: 1500, y: 900))
        for _ in 0..<300 { a.move(dx, dy) }
        #expect(a.desk.on(a.p) == 0 && a.jumps == 0)
    }
}

@Test func apartThePointerCannotSlipThroughTheCorner() {
    let d = home(), m = [d.match(0, 1)]
    for (dx, dy) in [(60.0, 12.0), (12, 60), (9, 9), (200, 150)] {
        var a = apart(d, m, at: CGPoint(x: 3196, y: 1796))
        a.move(-1, -1)
        let t = a.desk.truth(a.p)
        a.move(dx, dy)
        #expect(a.desk.on(a.p) == 1 && abs(a.desk.truth(a.p) - t) < 3, "out by \(dx), \(dy)")
        let g = a.desk.displays[1].frame
        a = apart(d, m, at: CGPoint(x: g.minX + 3, y: g.minY + 3))
        a.move(1, 1)
        a.move(-dx, -dy)            // its top is higher than the other one's
        #expect(a.desk.on(a.p) == 0 && a.p.y < 5 && a.p.x > 3000, "back by \(dx), \(dy)")
    }
}

@Test func apartTheCornerIsNoWayToADisplayOnTheOtherSide() {
    // The second display stands on the left; macOS has it below on the right for the time being.
    var d = home()
    d.displays[1].frame.origin.x = -1692
    d.mm[1].origin.x = -405
    let m = [d.match(1, 0)]
    for (dx, dy) in [(60.0, 12.0), (12, 60), (9, 9)] {
        var a = apart(d, m, at: CGPoint(x: 3196, y: 1796))
        a.move(-1, -1)
        for _ in 0..<20 { a.move(dx, dy) }
        #expect(a.desk.on(a.p) == 0 && a.p.x > 3190, "out by \(dx), \(dy)")
        // Reports that were on their way when it was put back, then a tremble.
        let g = a.desk.displays[1].frame
        a.engine.moved(at: a.now + 0.005)
        #expect(a.engine.move(to: CGPoint(x: g.minX + 2, y: g.minY + 2), delta: CGVector(dx: 2, dy: 2), now: a.now + 0.004) == nil)
        a.now += 0.1
        a.move(-1, 0)
        #expect(a.desk.on(a.p) == 0 && a.p.x > 3190)
    }
}

@Test func apartASlowSlantwiseHandIsNotThrownBackForEver() {
    let d = home(), m = [d.match(0, 1)]
    for (dx, dy) in [(0.4, 0.4), (0.3, 1.0), (1.0, 0.3)] {
        var a = apart(d, m, at: CGPoint(x: 3196, y: 1796))
        a.move(-1, -1)
        for _ in 0..<60 where a.desk.on(a.p) == 0 { a.move(dx, dy) }
        #expect(a.desk.on(a.p) == 1 && a.jumps == 1, "\(a.jumps) right by \(dx), \(dy)")
        let g = a.desk.displays[1].frame
        var b = apart(d, m, at: CGPoint(x: g.minX + 4, y: g.minY + 4))
        b.move(1, 1)
        for _ in 0..<60 where b.desk.on(b.p) == 1 { b.move(-dx, -dy) }
        #expect(b.desk.on(b.p) == 0 && b.jumps == 1, "\(b.jumps) left by \(dx), \(dy)")
    }
}

@Test func apartDownAlongTheEdgeAndOutAtTheCorner() {
    let d = home()
    var a = apart(d, [d.match(0, 1)], at: CGPoint(x: 3199.9, y: 1760))
    for _ in 0..<4 { a.move(0, 9) }
    for _ in 0..<12 where a.desk.on(a.p) == 0 { a.move(0.3, 9) }
    for _ in 0..<12 where a.desk.on(a.p) == 0 { a.move(3, 9) }
    #expect(a.desk.on(a.p) == 1 && a.jumps <= 2, "\(a.jumps) jumps, at \(a.p)")
}

@Test func apartAnyWildPathCrossesOnlyAtTheSharedEdge() {
    for left in [false, true] {
        var d = home()
        if left { d.displays[1].frame.origin.x = -1692; d.mm[1].origin.x = -405 }
        var a = apart(d, [left ? d.match(1, 0) : d.match(0, 1)], at: CGPoint(x: 1600, y: 900)), x: UInt64 = 88172645463325252, crossed = 0
        func random(_ r: Double) -> CGFloat { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return CGFloat((Double(x % 20001) / 10000 - 1) * r) }
        var v = CGVector.zero
        for n in 0..<20000 {
            if n % 25 == 0 { let r = [2.0, 12, 60, 150][Int(x % 4)]; v = CGVector(dx: random(r), dy: random(r)) }
            let from = a.desk.on(a.p)!, f = a.desk.displays[from].frame, at = a.p.x - f.minX + v.dx
            a.move(v.dx, v.dy)
            a.engine.moved(at: a.now)
            guard let to = a.desk.on(a.p) else { Issue.record("nowhere"); return }
            guard to != from else { continue }
            crossed += 1
            #expect((from == 0) != left ? at > f.width - 3 : at < 3, "\(n): \(from) at \(at)")
        }
        #expect(crossed > 50)
    }
}

@Test func aDisplayThatTouchesNothingIsNoticed() {
    var d = home().displays
    #expect(Layout.isConnected(d) && Layout.isConnected([d[0]]))
    d.append(Display(id: "new", name: "New", frame: CGRect(x: 3200, y: 9000, width: 1000, height: 1000)))
    #expect(!Layout.isConnected(d))
    d[2].frame.origin = CGPoint(x: -1000, y: 100)
    #expect(Layout.isConnected(d))
}

@Test func apartAGapBetweenMatchedDisplaysIsNoWall() {
    // Three that all touch: where the third pair ends up follows from the other two, a few points off.
    let d = [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 1000)), Display(id: "b", name: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 1000)),
             Display(id: "c", name: "C", frame: CGRect(x: 0, y: -1000, width: 2000, height: 1000))]
    let m = [Match(first: "a", second: "b", axis: .vertical, onFirst: [0.2, 0.8], onSecond: [0.19, 0.79]), Match(first: "c", second: "a", axis: .horizontal, onFirst: [0.1, 0.4], onSecond: [0.2, 0.8]),
             Match(first: "c", second: "b", axis: .horizontal, onFirst: [0.6, 0.9], onSecond: [0.2, 0.8])]
    let desk = Layout.together(d, matches: m)!
    #expect(desk[1].frame.minY == 10 && !Layout.isEven(desk, matches: m))
    #expect(!Layout.isEven([desk[1], desk[2]], matches: [m[2]]))       // no shared edge, but lines
    let real = zip(d, Layout.apart(d)!).map { CGRect(origin: $1, size: $0.frame.size) }
    var e = Engine(displays: desk, matches: m, real: real)
    let r = real[1]
    _ = e.move(to: CGPoint(x: r.midX, y: r.minY + 2), delta: CGVector(dx: 0, dy: -5), now: 1)
    let t = e.move(to: CGPoint(x: r.midX, y: r.minY), delta: CGVector(dx: 0, dy: -5), now: 1.01)
    #expect(t.map { real[2].contains($0) } == true)
}

@Test func linesOfDisplaysThatChangedPlacesDoNotCount() {
    let d = home(), m = [d.match(0, 1)]
    #expect(!Layout.contradicts(d.displays, matches: m))
    var x = d.displays
    x[1].frame.origin.x = -1692
    #expect(Layout.contradicts(x, matches: m))
    x[1].frame.origin = CGPoint(x: 500, y: 1800)
    #expect(Layout.contradicts(x, matches: m))
    for (i, o) in Layout.apart(d.displays)!.enumerated() { x[i].frame.origin = o }
    #expect(!Layout.contradicts(x, matches: m))
}

@Test func theLinesBringTheDisplaysBackTogether() {
    let d = home(), m = [d.match(0, 1)]
    var real = d.displays
    for (i, o) in Layout.apart(real)!.enumerated() { real[i].frame.origin = o }
    #expect(Layout.neighbours(real).isEmpty)
    let t = Layout.together(real, matches: m)!
    #expect(Layout.neighbours(t).count == 1 && t[0].frame == d.displays[0].frame)
    #expect(Layout.together(d.displays, matches: m) == t)
    #expect(Layout.together(real, matches: []) == nil)
    #expect(!Layout.isEven(t, matches: m))
}

@Test func equalSizesNeedNoTakingApart() {
    var d = home()
    d.displays[0].frame.size = CGSize(width: 2560, height: 1440)
    d.mm[1] = CGRect(x: 610, y: -153.6, width: 392, height: 700.5)
    let m = [d.match(0, 1)]
    #expect(Layout.isEven(Layout.together(d.displays, matches: m)!, matches: m))
}

@Test func threeDisplaysTouchOnlyAtCorners() {
    var d = home()
    d.displays.append(Display(id: "left", name: "Left", frame: CGRect(x: -1920, y: 300, width: 1920, height: 1080), reportedMM: CGSize(width: 530, height: 300)))
    d.mm.append(CGRect(x: -540, y: 50, width: 530, height: 300))
    let m = [d.match(0, 1), d.match(2, 0)]
    var a = apart(d, m, at: CGPoint(x: 30, y: 900))
    #expect(Layout.neighbours(a.desk.displays).isEmpty)
    let t = a.desk.truth(a.p)
    for _ in 0..<10 where a.desk.on(a.p) == 0 { a.move(-8, 0) }
    #expect(a.desk.on(a.p) == 2 && abs(a.desk.truth(a.p) - t) < 0.5)
    for _ in 0..<30 where a.desk.on(a.p) == 2 { a.move(8, 0) }
    #expect(a.desk.on(a.p) == 0 && abs(a.desk.truth(a.p) - t) < 0.5)
}

// MARK: Keys

@Test func keysMoveInSixteenStepsAndQuarters() {
    #expect(KeySteps.next(from: 0.5, up: true) == 0.5625 && KeySteps.next(from: 0.5, up: false) == 0.4375)
    #expect(KeySteps.next(from: 0.5, up: true, fine: true) == 0.515625)
    #expect(KeySteps.next(from: 0.66, up: true) == 0.6875 && KeySteps.next(from: 0.66, up: false) == 0.625)
    #expect(KeySteps.next(from: 0.49999, up: true) == 0.5625 && KeySteps.next(from: 0.50001, up: false) == 0.4375)
    #expect(KeySteps.next(from: 1, up: true) == 1 && KeySteps.next(from: 0, up: false) == 0)
}

@Test func keysNeverStickOnADisplayWithFewValues() {
    for top in [10.0, 50, 80, 100, 255] {
        for fine in [false, true] {
            for up in [true, false] {
                var v = up ? 0.0 : top, presses = 0
                while v != (up ? top : 0), presses < 100 {
                    let n = (KeySteps.next(from: v / top, up: up, fine: fine, top: top) * top).rounded()
                    #expect(up ? n > v : n < v)
                    guard n != v else { break }
                    v = n
                    presses += 1
                }
                #expect(presses <= (fine ? 64 : 16) && v == (up ? top : 0))
            }
        }
    }
}

@Test func brightnessKeysAreForTheDisplayUnderThePointer() {
    let m = KeyMap([.init(id: 1, name: "Built-in", isBuiltin: true, hasBrightness: true, hasVolume: false),
                    .init(id: 2, name: "Left", isBuiltin: false, hasBrightness: true, hasVolume: true),
                    .init(id: 3, name: "Right", isBuiltin: false, hasBrightness: false, hasVolume: false)])
    #expect(m.brightness(under: 2) == 2)
    #expect(m.brightness(under: 1) == nil && m.brightness(under: 3) == nil && m.brightness(under: 9) == nil)
}

@Test func volumeKeysAreForTheMonitorThatPlays() {
    func unit(_ id: UInt32, _ name: String, _ volume: Bool = true) -> KeyMap.Unit { .init(id: id, name: name, isBuiltin: false, hasBrightness: true, hasVolume: volume) }
    func plays(_ name: String, display: Bool = true, volume: Bool = false) -> SoundOutput { SoundOutput(name: name, isDisplay: display, hasVolume: volume) }
    let two = KeyMap([unit(1, "Model A"), unit(2, "Model B", false)])
    #expect(two.volume(for: plays("Model A")) == 1)
    #expect(two.volume(for: plays("Model B")) == nil)                       // cannot be set
    #expect(two.volume(for: plays("Television")) == nil)                    // could be either
    #expect(two.volume(for: plays("Model A", volume: true)) == nil)         // macOS does it
    #expect(two.volume(for: plays("Model A", display: false)) == nil)       // headphones
    #expect(two.volume(for: nil) == nil)
    #expect(KeyMap([unit(1, "Model A")]).volume(for: plays("HDMI")) == 1)   // the only one there is
    #expect(KeyMap([unit(1, "Model A (1)"), unit(2, "Model A (2)")]).volume(for: plays("Model A")) == nil)
    #expect(KeyMap([unit(1, "Model A (1)"), unit(2, "Model B")]).volume(for: plays("Model A")) == 1)
}

// MARK: Brightness that follows

@Test func followsInProportionAfterOneMatch() {
    var f = Follow()
    #expect(f.own(at: 0.5) == nil)
    f.learn(leader: 0.6, own: 0.3)
    #expect(abs(f.own(at: 0.6)! - 0.3) < 1e-9 && abs(f.own(at: 0.3)! - 0.15) < 1e-9 && abs(f.own(at: 1)! - 0.5) < 1e-9)
}

@Test func followsThroughEveryMatch() {
    var f = Follow()
    f.learn(leader: 0.8, own: 0.6)
    f.learn(leader: 0.3, own: 0.1)
    #expect(abs(f.own(at: 0.3)! - 0.1) < 1e-9 && abs(f.own(at: 0.8)! - 0.6) < 1e-9 && abs(f.own(at: 0.55)! - 0.35) < 1e-9)
    var last = 0.0
    for l in stride(from: 0.02, through: 1, by: 0.02) { let v = f.own(at: l)!; #expect(v >= last && v <= 1); last = v }
}

@Test func theLatestMatchWins() {
    var f = Follow()
    f.learn(leader: 0.5, own: 0.3)
    f.learn(leader: 0.55, own: 0.5)         // nearby
    #expect(f.points == [[0.55, 0.5]])
    f.learn(leader: 0.9, own: 0.4)          // brighter leader, darker follower: the old one was wrong
    #expect(f.points == [[0.9, 0.4]])
    f.learn(leader: 0, own: 0.4)            // a sleeping display teaches nothing
    #expect(f.points.count == 1)
}

@Test func pictureShowsRealProportions() throws {
    // The second display is upright, twice as high in reality, and its middle is level with the middle of the first.
    let a = Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 1600, height: 900)), b = Display(id: "b", name: "B", frame: CGRect(x: 1600, y: 0, width: 900, height: 1600))
    let m = Match(first: "a", second: "b", axis: .vertical, onFirst: [0.1, 0.9], onSecond: [0.3, 0.7])
    let p = try #require(Layout.picture([a, b], matches: [m]))
    #expect(abs(p[1].height - 2) < 1e-9 && abs(p[1].width - 1.125) < 1e-9)
    #expect(abs(p[1].midY - p[0].midY) < 1e-9 && abs(p[1].minX - p[0].maxX) < 1e-9)
    let q = try #require(Layout.picture([b, a], matches: [m]))
    #expect(abs(q[0].midY - q[1].midY) < 1e-9 && abs(q[1].maxX - q[0].minX) < 1e-9 && abs(q[1].height - 0.5) < 1e-9)
    #expect(Layout.picture([a, b], matches: []) == nil)
}

// MARK: Equally loud

@Test func loudnessGoesThroughAllButTheFirst() {
    #expect(Loudness(volumes: [0.5]) == nil)
    var l = Loudness(volumes: [0.5, 0, 0.9])!
    #expect(l.volumes == [0.5, 0.25, 0.9] && l.before == [0.5, 0, 0.9] && l.steps == 2)     // silent ones become audible
    l.change(by: -1)
    #expect(l.volumes[1] == 0)
    let more = l.next()
    #expect(more)
    l.change(by: 0.5)
    #expect(l.volumes == [0.5, 0, 1])
    let end = l.next()
    #expect(!end)
}

@Test func noiseIsSoftAndDoesNotClick() {
    let n = Loudness.noise(seconds: 0.7, rate: 48000)
    #expect(n.count == 33600 && n.first == 0 && abs(n.last!) < 1e-6 && n.allSatisfy { abs($0) < 0.7 })
    let rms = (n.map { $0 * $0 }.reduce(0, +) / Float(n.count)).squareRoot()
    #expect(rms > 0.08 && rms < 0.105)
}

// MARK: Back in place

@Test func windowsGoBackToTheirDisplayWhereverItIsNow() throws {
    var d = [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 800)),
             Display(id: "b", name: "B", frame: CGRect(x: 1000, y: -100, width: 600, height: 1000))]
    let window = CGRect(x: 1100, y: 0, width: 400, height: 300), place = try #require(Place(window, on: d))
    #expect(place.display == "b")
    #expect(place.target(from: window, on: d) == nil)
    #expect(place.target(from: window.offsetBy(dx: 1, dy: -2), on: d) == nil)
    // Heaped on A, and B is arranged at the corner this time.
    d[1].frame.origin = CGPoint(x: 1000, y: 800)
    #expect(place.target(from: CGRect(x: 50, y: 30, width: 400, height: 300), on: d) == CGRect(x: 1100, y: 900, width: 400, height: 300))
    // Moved along with its display: nothing to do.
    #expect(place.target(from: CGRect(x: 1100, y: 900, width: 400, height: 300), on: d) == nil)
    #expect(place.target(from: CGRect(x: 1100, y: 900, width: 390, height: 300), on: d) != nil)
}

@Test func windowsStayWhenTheDisplayIsMissingOrHasAnotherSize() throws {
    var d = [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 800)),
             Display(id: "b", name: "B", frame: CGRect(x: 1000, y: 0, width: 600, height: 1000))]
    let place = try #require(Place(CGRect(x: 1100, y: 0, width: 400, height: 300), on: d)), heap = CGRect(x: 0, y: 0, width: 400, height: 300)
    d[1].frame.size.width = 700
    #expect(place.target(from: heap, on: d) == nil)
    d.removeLast()
    #expect(place.target(from: heap, on: d) == nil)
    #expect(Place(CGRect(x: -9000, y: 0, width: 400, height: 300), on: d) == nil)
}

@Test func aWindowBelongsToTheDisplayWithMostOfIt() {
    let d = [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 800)),
             Display(id: "b", name: "B", frame: CGRect(x: 1000, y: 0, width: 600, height: 1000))]
    #expect(Place(CGRect(x: 700, y: 0, width: 500, height: 300), on: d)?.display == "a")
    #expect(Place(CGRect(x: 900, y: 0, width: 500, height: 300), on: d)?.display == "b")
}

// MARK: One picture

/// Displays of different sizes, resolutions and heights on the desk, with frames of 20 mm between the pictures.
@Test func aSlantedLineInThePictureIsStraightOnTheDesk() throws {
    let desk = Desk(displays: [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 3200, height: 1800), reportedMM: CGSize(width: 600, height: 340)),
                               Display(id: "b", name: "B", frame: CGRect(x: 3200, y: -300, width: 1700, height: 3000), reportedMM: CGSize(width: 400, height: 710))],
                    mm: [CGRect(x: 0, y: 200, width: 600, height: 337.5), CGRect(x: 620, y: 0, width: 402.33, height: 710)])
    let frames = try #require(Layout.picture(desk.displays, matches: [desk.match(0, 1)], gap: 20 / 337.5))
    for size in [CGSize(width: 6000, height: 4000), CGSize(width: 2000, height: 5000)] {
        let parts = Spread.parts(frames, picture: size)
        // Where a point of the desk is in the picture, in pixels, seen through one display and through the other.
        func pixel(_ i: Int, _ x: Double, _ y: Double) -> CGPoint {
            let r = desk.mm[i], p = parts[i]
            return CGPoint(x: (p.minX + (x - r.minX) / r.width * p.width) * size.width, y: (p.minY + (y - r.minY) / r.height * p.height) * size.height)
        }
        for (x, y) in [(600.0, 250.0), (610, 400), (620, 520)] {
            let a = pixel(0, x, y), b = pixel(1, x, y)
            #expect(abs(a.x - b.x) < 3 && abs(a.y - b.y) < 3, "\(a) \(b)")
        }
        for p in parts { #expect(p.minX > -1e-9 && p.minY > -1e-9 && p.maxX < 1 + 1e-9 && p.maxY < 1 + 1e-9) }
        // Not squashed.
        for (p, r) in zip(parts, desk.mm) { #expect(abs(p.width * size.width / (p.height * size.height) / (r.width / r.height) - 1) < 0.01) }
    }
}

@Test func theGapGoesOnTheOtherSideToo() throws {
    let desk = Desk(displays: [Display(id: "b", name: "B", frame: CGRect(x: 0, y: 0, width: 1000, height: 1000), reportedMM: CGSize(width: 300, height: 300)),
                               Display(id: "a", name: "A", frame: CGRect(x: -1000, y: 0, width: 1000, height: 1000), reportedMM: CGSize(width: 300, height: 300))],
                    mm: [CGRect(x: 320, y: 0, width: 300, height: 300), CGRect(x: 0, y: 0, width: 300, height: 300)])
    let p = try #require(Layout.picture(desk.displays, matches: [desk.match(1, 0)], gap: 0.1))
    #expect(abs(p[0].minX - p[1].maxX - 0.1) < 1e-9)
    #expect(abs(Spread.usualGap(desk.displays) - 20 / 300) < 1e-9)
}

@Test func rulersGoOnFromOneDisplayToTheNext() throws {
    let desk = Desk(displays: [Display(id: "a", name: "A", frame: CGRect(x: 0, y: 0, width: 3200, height: 1800), reportedMM: CGSize(width: 600, height: 337.5)),
                               Display(id: "b", name: "B", frame: CGRect(x: 3200, y: -300, width: 1700, height: 3000), reportedMM: CGSize(width: 402.33, height: 710))],
                    mm: [CGRect(x: 0, y: 200, width: 600, height: 337.5), CGRect(x: 620, y: 0, width: 402.33, height: 710)])
    let mm = Spread.oneMM(desk.displays[0])
    let g = Guides.of(try #require(Layout.picture(desk.displays, matches: [desk.match(0, 1)], gap: 20 * mm)), gap: 20 * mm, oneMM: mm)
    for (g, r) in zip(g, desk.mm) {
        for (a, b) in [(g.frame.minX, r.minX), (g.frame.minY, r.minY), (g.frame.width, r.width), (g.frame.height, r.height)] { #expect(abs(a - b) < 1, "\(g.frame) \(r)") }
    }
    #expect(g.map(\.seams) == [[.init(axis: .vertical, far: true)], [.init(axis: .vertical, far: false)]])
    // One above the other, and a third that touches neither.
    let f = [CGRect(x: 0, y: 0, width: 300, height: 200), CGRect(x: 50, y: 210, width: 300, height: 200), CGRect(x: 900, y: 0, width: 300, height: 200)]
    #expect(Guides.of(f, gap: 10, oneMM: 1).map(\.seams) == [[.init(axis: .horizontal, far: true)], [.init(axis: .horizontal, far: false)], []])
}

@Test func olderSettingsStillLoad() throws {
    let old = try JSONDecoder().decode(Profiles.self, from: Data(#"{"enabled": true, "sets": {}, "following": true}"#.utf8))
    #expect(old.keeping == nil && old.wallpapersBefore == nil && old.following == true)
}

@Test func theOldWallpapersGoBackOnlyWhenNobodyChoseOthers() throws {
    func store(_ choices: [(String, String)]) throws -> Data {
        let spaces = Dictionary(uniqueKeysWithValues: choices.enumerated().map { n, c in
            ("\(n)", ["Desktop": ["LastSet": Date(), "Content": ["Choices": [["Provider": c.0, "Files": [Any](), "Configuration": Data(c.1.utf8)]]]]])
        })
        return try PropertyListSerialization.data(fromPropertyList: ["Spaces": spaces], format: .binary, options: 0)
    }
    let moving = ("aerials", ""), ours = ("image", "file:///Users/a/Library/Application%20Support/ScreenOCD/Wallpaper/1.png"), other = ("image", "file:///Users/a/cat.png")
    let before = try store([moving]), folder = URL(fileURLWithPath: "/Users/a/Library/Application Support/ScreenOCD/Wallpaper", isDirectory: true)
    #expect(WallpaperStore.onlyOurs(now: try store([ours, moving, ours]), before: before, folder: folder))
    #expect(!WallpaperStore.onlyOurs(now: try store([ours, other]), before: before, folder: folder))
    #expect(WallpaperStore.onlyOurs(now: try store([ours, other]), before: try store([moving, other]), folder: folder))
    #expect(!WallpaperStore.onlyOurs(now: Data("?".utf8), before: before, folder: folder))
    #expect(!WallpaperStore.onlyOurs(now: try store([]), before: before, folder: folder))
    #expect(!WallpaperStore.onlyOurs(now: try store([("image", "file:///Users/a/Pictures/ScreenOCD/Wallpaper/cat.png")]), before: before, folder: folder))
    #expect(!WallpaperStore.onlyOurs(now: before, before: Data(), folder: folder))
    // Spread on one desktop, then on another: the record from before the first counts.
    #expect(WallpaperStore.toKeep(now: before, before: nil, folder: folder) == before)
    #expect(WallpaperStore.toKeep(now: try store([ours, moving]), before: before, folder: folder) == before)
    #expect(WallpaperStore.toKeep(now: try store([ours, other]), before: before, folder: folder) == nil)
    #expect(WallpaperStore.toKeep(now: try store([other]), before: before, folder: folder) != before)
}
