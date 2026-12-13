//
//  CPUBarItem.swift
//  MTMR
//
//  Created by bobrosoft on 17/08/2021.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Foundation
import ImageIO

class CPUBarItem: CustomButtonTouchBarItem {
    private let refreshInterval: TimeInterval
    private var refreshQueue: DispatchQueue? = DispatchQueue(label: "mtmr.cpu")
    private let defaultSingleTapScript: NSAppleScript! = "activate application \"Activity Monitor\"\rtell application \"System Events\"\r\ttell process \"Activity Monitor\"\r\t\ttell radio button \"CPU\" of radio group 1 of group 2 of toolbar 1 of window 1 to perform action \"AXPress\"\r\tend tell\rend tell".appleScript

    // --- arte por estado ---------------------------------------------------
    // ~/Library/Application Support/MTMR/  (generados por link-v2/make_link_v2.py)
    //   link-sleep.gif  CPU <= 30 %   sentado, abrazado a la espada, zzz
    //   link-walk.gif   30 - 50 %     camina con espada y escudo
    //   link-sword.gif  50 - 70 %     camina con la espada alzada
    //   link-run.gif    > 70 %        corre enojado con la espada alzada
    // Si falta un GIF se usa el PNG del mismo nombre (imagen fija).
    private enum LinkState: String {
        case sleep = "link-sleep"
        case walk = "link-walk"
        case sword = "link-sword"
        case run = "link-run"
    }

    private struct Animation {
        let frames: [NSImage]
        let interval: TimeInterval
    }

    private let artDirectory = ("~/Library/Application Support/MTMR" as NSString).expandingTildeInPath
    private var animations: [LinkState: Animation] = [:]
    private var currentState: LinkState?
    private var frameIndex = 0
    private var frameTimer: Timer?

    private var lastUsage: Double = 0
    private var wakeBurstUntil: Date?
    private let wakeBurstInterval: TimeInterval = 20
    private let wakeBurstDuration: TimeInterval = 2

    init(identifier: NSTouchBarItem.Identifier, refreshInterval: TimeInterval) {
        self.refreshInterval = refreshInterval
        super.init(identifier: identifier, title: "⏳")

        // Set default image
        if self.image == nil {
            self.image = #imageLiteral(resourceName: "cpu").resize(maxSize: NSSize(width: 24, height: 24));
        }

        // Set default action
        if actions.filter({ $0.trigger == .singleTap }).isEmpty {
            actions.append(ItemAction(
                trigger: .singleTap,
                defaultTapAction
            ))
        }

        loadAnimations()
        refreshAndSchedule()
        scheduleWakeBurst()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - estados

    private func state(for usage: Double) -> LinkState {
        if let until = wakeBurstUntil, Date() < until, usage <= 30 { return .walk }
        if usage > 70 { return .run }
        if usage > 50 { return .sword }
        if usage > 30 { return .walk }
        return .sleep
    }

    private func applyFrame(for usage: Double) {
        let next = state(for: usage)
        guard next != currentState else { return }
        guard let animation = animations[next] else { return }

        currentState = next
        frameIndex = 0
        frameTimer?.invalidate()
        frameTimer = nil
        self.image = animation.frames[0]

        guard animation.frames.count > 1 else { return }
        frameTimer = Timer.scheduledTimer(withTimeInterval: animation.interval, repeats: true) { [weak self] _ in
            guard let self = self, let state = self.currentState, let anim = self.animations[state] else { return }
            self.frameIndex = (self.frameIndex + 1) % anim.frames.count
            self.image = anim.frames[self.frameIndex]
        }
    }

    // MARK: - animacion (GIF decodificado a mano: NSImage solo ve el frame 0)

    private func loadAnimations() {
        for state in [LinkState.sleep, .walk, .sword, .run] {
            if let animation = loadGIF(named: state.rawValue) ?? loadPNG(named: state.rawValue) {
                animations[state] = animation
            }
        }
    }

    private func loadGIF(named name: String) -> Animation? {
        let path = (artDirectory as NSString).appendingPathComponent(name + ".gif")
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        var frames: [NSImage] = []
        for index in 0..<count {
            if let cgImage = CGImageSourceCreateImageAtIndex(source, index, nil) {
                frames.append(NSImage(cgImage: cgImage, size: NSSize(width: 24, height: 24)))
            }
        }
        guard !frames.isEmpty else { return nil }

        // duracion del frame 0 tal como viene en el GIF (todos los frames la comparten)
        var interval: TimeInterval = 0.15
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            let delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif[kCGImagePropertyGIFDelayTime] as? Double) ?? 0
            if delay > 0.02 { interval = delay }
        }
        return Animation(frames: frames, interval: interval)
    }

    private func loadPNG(named name: String) -> Animation? {
        let path = (artDirectory as NSString).appendingPathComponent(name + ".png")
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        image.size = NSSize(width: 24, height: 24)
        return Animation(frames: [image], interval: 1)
    }

    /// Cada 20 s, si esta dormido, Link se despierta y camina durante 2 s.
    private func scheduleWakeBurst() {
        refreshQueue?.asyncAfter(deadline: .now() + wakeBurstInterval) { [weak self] in
            guard let self = self else { return }

            DispatchQueue.main.async {
                self.wakeBurstUntil = Date().addingTimeInterval(self.wakeBurstDuration)
                self.applyFrame(for: self.lastUsage)
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + self.wakeBurstDuration) { [weak self] in
                guard let self = self else { return }
                self.wakeBurstUntil = nil
                self.applyFrame(for: self.lastUsage)
            }

            self.scheduleWakeBurst()
        }
    }

    func refreshAndSchedule() {
        DispatchQueue.main.async {
            // Get CPU load
            let usage = 100 - CPU.systemUsage().idle
            guard usage.isFinite else {
                return
            }
            self.lastUsage = usage

            // Choose color based on CPU load
            var color: NSColor? = nil
            var bgColor: NSColor? = nil
            if usage > 70 {
                color = .black
                bgColor = .yellow
            } else if usage > 30 {
                color = .yellow
            }

            self.applyFrame(for: usage)

            // Update layout
            let attrTitle = NSMutableAttributedString.init(attributedString: String(format: "%.1f%%", usage).defaultTouchbarAttributedString)
            if let color = color {
                attrTitle.addAttributes([.foregroundColor: color], range: NSRange(location: 0, length: attrTitle.length))
            }
            self.attributedTitle = attrTitle
            self.backgroundColor = bgColor
        }

        refreshQueue?.asyncAfter(deadline: .now() + refreshInterval) { [weak self] in
            self?.refreshAndSchedule()
        }
    }

    func defaultTapAction() {
        refreshQueue?.async { [weak self] in
            self?.defaultSingleTapScript.executeAndReturnError(nil)
        }
    }

    deinit {
        frameTimer?.invalidate()
        refreshQueue?.suspend()
        refreshQueue = nil
    }
}
