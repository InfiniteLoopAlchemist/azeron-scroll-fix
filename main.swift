// azeron-scroll-fix: cleans up the Azeron Cyro's notched scroll wheel on macOS.
//
// 1. Debounce: a notch whose direction flips within `window` seconds of the
//    previous accepted notch is dropped (the Cyro sends stray reverse notches
//    during a fast spin, measured 2026-12-17: down, down, UP 40 ms later).
// 2. Smooth: every accepted notch adds a fixed distance to one continuous glide
//    (time constant `tau`), with no speed-up. The Cyro sends 0 to 3 notches per
//    physical click (measured 2026-12-17), so a short glide or a per-burst
//    speed-up made some clicks jump far and others not move at all; a longer
//    glide carries the page across a click that sent nothing.
//
// Only non-continuous (notched wheel) scroll events are touched. Trackpad and
// Magic Mouse scrolling is continuous and passes through untouched. In apps
// listed in `rawApps` (WoW) bad notches are still dropped but no smoothing.
//
// Usage: azeron-scroll-fix            run the filter (needs Accessibility)
//        azeron-scroll-fix --selftest run the debounce test on recorded data

import AppKit
import CoreGraphics
import Foundation

struct Debouncer {
    var window: Double
    var lastSign = 0
    var lastTime = -1.0e9
    mutating func accept(sign: Int, time: Double) -> Bool {
        if lastSign != 0 && sign != lastSign && time - lastTime < window { return false }
        lastSign = sign
        lastTime = time
        return true
    }
}

struct Glide {
    var tau: Double
    var pending = 0.0
    mutating func add(_ px: Double) {
        if pending != 0 && (pending > 0) != (px > 0) { pending = 0 } // new direction stops the old glide
        pending += px
    }
    mutating func frame(dt: Double) -> Int32 {
        if abs(pending) < 1 { pending = 0; return 0 } // leftover fraction, never overshoot
        var chunk = pending * (1 - exp(-dt / tau))
        if abs(chunk) < 1 { chunk = pending > 0 ? 1 : -1 }
        let px = Int32(chunk.rounded(.towardZero))
        pending -= Double(px)
        return px
    }
}

// Longest time (s) with no movement between the first and last notch of a spin.
func longestStall(notchesMs: [Int], step: Double, tau: Double, accel: Bool) -> Double {
    var g = Glide(tau: tau)
    let dt = 1.0 / 120.0
    var i = 0, last = -1.0, stall = 0.0, worst = 0.0
    let start = Double(notchesMs[0]) / 1000, end = Double(notchesMs.last!) / 1000
    var t = start
    while t <= end {
        while i < notchesMs.count && Double(notchesMs[i]) / 1000 <= t {
            let nt = Double(notchesMs[i]) / 1000
            let mult = accel ? (nt - last < 0.03 ? 3.0 : nt - last < 0.06 ? 2.0 : 1.0) : 1.0
            g.add(step * mult); last = nt; i += 1
        }
        if g.frame(dt: dt) == 0 { stall += dt; worst = max(worst, stall) } else { stall = 0 }
        t += dt
    }
    return worst
}

let marker: Int64 = 0x415A_5343 // "AZSC", tags our own synthesized events
let window = Double(ProcessInfo.processInfo.environment["AZ_SCROLL_WINDOW"] ?? "") ?? 0.12
let stepPx = Double(ProcessInfo.processInfo.environment["AZ_SCROLL_STEP"] ?? "") ?? 221
let tau = Double(ProcessInfo.processInfo.environment["AZ_SCROLL_GLIDE"] ?? "") ?? 0.25
let debug = ProcessInfo.processInfo.environment["AZ_SCROLL_DEBUG"] != nil
let rawApps: Set<String> = ["com.blizzard.worldofwarcraft"]

if CommandLine.arguments.contains("--selftest") {
    // Wheel notches recorded from the Cyro on 2026-12-17 (seconds, sign).
    let rec: [(Double, Int)] = [
        (16.2042, -1), (17.4761, -1), (18.3701, 1), (18.5681, -1), (18.5781, -1),
        (18.6221, 1), (18.7261, -1), (19.0701, -1), (19.0801, -1), (19.1181, 1),
    ]
    var d = Debouncer(window: 0.12)
    let kept = rec.map { d.accept(sign: $0.1, time: $0.0) }
    let expected = [true, true, true, true, true, false, true, true, true, false]
    guard kept == expected else { print("selftest FAIL debounce: got \(kept)"); exit(1) }
    print("selftest PASS debounce: dropped the 2 stray reverse notches, kept 8")

    // A steady downward spin recorded 2026-12-17: about 20 clicks, 1 to 3 notches
    // each, and some clicks with none (the ~800 ms gaps).
    let spin = [16711,16727,17053,17063,17431,17759,17775,18077,18467,18789,18805,19123,19139,19409,19431,19447,19807,20155,20553,20623,20955,21013,21353,21679,21719,21735,22121,22223,22683,22743,22775,23289,23339,23363,23737,23771,23789,24137,24163,24199]
    let old = longestStall(notchesMs: spin, step: 288, tau: 0.029, accel: true)
    let new = longestStall(notchesMs: spin, step: stepPx, tau: tau, accel: false)
    print(String(format: "longest stall mid-spin: old %.0f ms, new %.0f ms", old * 1000, new * 1000))
    guard new < 0.15 else { print("selftest FAIL glide: page still stops mid-spin"); exit(1) }
    print("selftest PASS glide: page keeps moving through clicks that sent nothing")

    // The glide must never move the page backwards, at any step size.
    for step in stride(from: 1.0, through: 400.0, by: 0.5) {
        var g = Glide(tau: tau)
        g.add(-step)
        for _ in 0..<600 { if g.frame(dt: 1.0 / 120.0) > 0 { print("selftest FAIL glide end: step \(step) px jumps back"); exit(1) } }
    }
    print("selftest PASS glide end: never moves backwards"); exit(0)
}

var debouncer = Debouncer(window: window)
var glide = Glide(tau: tau)
var tapPort: CFMachPort?

func now() -> Double { ProcessInfo.processInfo.systemUptime }

func frontmostIsRaw() -> Bool {
    guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
    return rawApps.contains(id)
}

func post(pixels: Int32) {
    guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0) else { return }
    ev.setIntegerValueField(.eventSourceUserData, value: marker)
    ev.post(tap: .cgSessionEventTap)
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let p = tapPort { CGEvent.tapEnable(tap: p, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel,
          event.getIntegerValueField(.eventSourceUserData) != marker,
          event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0
    else { return Unmanaged.passUnretained(event) }

    let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
    if lines == 0 { return Unmanaged.passUnretained(event) } // horizontal only, leave it
    let sign = lines > 0 ? 1 : -1
    let t = now()
    let ok = debouncer.accept(sign: sign, time: t)
    if debug { print(String(format: "%.3f notch %+d %@ pending=%.0f", t, sign, ok ? "kept" : "DROPPED", glide.pending)); fflush(stdout) }
    if !ok { return nil } // stray reverse notch

    if frontmostIsRaw() { return Unmanaged.passUnretained(event) }

    glide.add(Double(sign) * stepPx)
    return nil
}

let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                   options: .defaultTap, eventsOfInterest: mask,
                                   callback: callback, userInfo: nil) else {
    FileHandle.standardError.write("azeron-scroll-fix: cannot create event tap. Grant Accessibility to this binary in System Settings, Privacy and Security.\n".data(using: .utf8)!)
    exit(1)
}
tapPort = port
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
CGEvent.tapEnable(tap: port, enable: true)

// 120 Hz output of the glide.
let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { _ in
    let px = glide.frame(dt: 1.0 / 120.0)
    if px != 0 { post(pixels: px) }
}
RunLoop.main.add(timer, forMode: .common)
print("azeron-scroll-fix running: window \(Int(window * 1000)) ms, step \(Int(stepPx)) px per notch, glide \(Int(tau * 1000)) ms"); fflush(stdout)
RunLoop.main.run()
