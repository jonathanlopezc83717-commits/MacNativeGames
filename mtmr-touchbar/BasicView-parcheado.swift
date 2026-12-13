//
//  BasicView.swift
//  MTMR
//
//  Created by Fedor Zaitsev on 3/29/20.
//  Copyright © 2020 Anton Palgunov. All rights reserved.
//

import Foundation


class BasicView: NSCustomTouchBarItem, NSGestureRecognizerDelegate {
    var twofingers: NSPanGestureRecognizer!
    var threefingers: NSPanGestureRecognizer!
    var fourfingers: NSPanGestureRecognizer!
    var swipeItems: [SwipeItem] = []
    var prevPositions: [Int: CGFloat] = [2:0, 3:0, 4:0]

    // legacy gesture positions
    // by legacy I mean gestures to increse/decrease volume/brigtness which can be checked from app menu
    var legacyPrevPositions: [Int: CGFloat] = [2:0, 3:0, 4:0]
    var legacyGesturesEnabled = false

    init(identifier: NSTouchBarItem.Identifier, items: [NSTouchBarItem], swipeItems: [SwipeItem]) {
        super.init(identifier: identifier)
        self.swipeItems = swipeItems
        let views = items.compactMap { $0.view }
        let stackView = NSStackView(views: views)
        stackView.spacing = 8
        stackView.orientation = .horizontal
        view = stackView

        installGestures()
    }

    /// Places the center item in the space between the left and right groups.
    /// The existing initializer remains unchanged for backwards compatibility.
    init(
        identifier: NSTouchBarItem.Identifier,
        leftItems: [NSTouchBarItem],
        centerItem: NSTouchBarItem,
        rightItems: [NSTouchBarItem],
        swipeItems: [SwipeItem],
        showCenterBorder: Bool = false,
        onOutsideTap: (() -> Void)? = nil
    ) {
        super.init(identifier: identifier)
        self.swipeItems = swipeItems
        self.onOutsideTap = onOutsideTap

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1004, height: 30))
        let leftStack = NSStackView(views: leftItems.compactMap { $0.view })
        let rightStack = NSStackView(views: rightItems.compactMap { $0.view })
        guard let centerView = centerItem.view else {
            view = container
            installGestures()
            return
        }
        let centerSize = centerView.frame.size

        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.orientation = .horizontal
        leftStack.spacing = 1
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.orientation = .horizontal
        rightStack.spacing = 1
        centerView.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(leftStack)
        container.addSubview(centerView)
        container.addSubview(rightStack)

        let middleGap = NSLayoutGuide()
        container.addLayoutGuide(middleGap)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 1004),
            container.heightAnchor.constraint(equalToConstant: 30),
            leftStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            leftStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rightStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            middleGap.leadingAnchor.constraint(equalTo: leftStack.trailingAnchor, constant: 8),
            middleGap.trailingAnchor.constraint(equalTo: rightStack.leadingAnchor, constant: -8),
            // parche: un stack (contenido de grupo) toma el ancho real de sus elementos; medirlo
            // antes de mostrarse daba de menos y la barra ocultaba los ultimos
            centerView is NSStackView
                ? centerView.widthAnchor.constraint(greaterThanOrEqualToConstant: 1)
                : centerView.widthAnchor.constraint(equalToConstant: centerSize.width),
            centerView.heightAnchor.constraint(equalToConstant: max(30, centerSize.height)),
            // parche: centrado respecto a la barra completa; si no cabe ahi,
            // las restricciones >= / <= lo empujan dentro del hueco libre
            {
                let c = centerView.centerXAnchor.constraint(equalTo: container.centerXAnchor)
                c.priority = .defaultHigh
                return c
            }(),
            centerView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            centerView.leadingAnchor.constraint(greaterThanOrEqualTo: middleGap.leadingAnchor),
            centerView.trailingAnchor.constraint(lessThanOrEqualTo: middleGap.trailingAnchor)
        ])

        // parche: borde para ver donde queda el centro, y cerrar al tocar fuera de el
        if showCenterBorder {
            centerView.wantsLayer = true
            centerView.layer?.borderWidth = 1
            centerView.layer?.borderColor = NSColor(white: 1, alpha: 0.6).cgColor
            centerView.layer?.cornerRadius = 6
        }
        self.centerHitView = centerView
        if onOutsideTap != nil {
            let tap = NSClickGestureRecognizer(target: self, action: #selector(handleOutsideTap(_:)))
            tap.allowedTouchTypes = .direct
            tap.delegate = self
            container.addGestureRecognizer(tap)
            outsideTap = tap
        }

        view = container
        installGestures()
    }

    private var onOutsideTap: (() -> Void)?
    private weak var centerHitView: NSView?
    private var outsideTap: NSClickGestureRecognizer?

    /// true si el toque cae fuera del item central (con 8 pt de margen para no cerrar por accidente)
    private func isOutsideCenter(_ point: NSPoint) -> Bool {
        guard let center = centerHitView, let container = view as NSView? else { return true }
        let frame = container.convert(center.bounds, from: center).insetBy(dx: -8, dy: -30)
        return !frame.contains(point)
    }

    @objc private func handleOutsideTap(_ gr: NSClickGestureRecognizer) {
        guard gr.state == .ended, isOutsideCenter(gr.location(in: view)) else { return }
        onOutsideTap?()
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        guard gestureRecognizer == outsideTap else { return true }
        // solo toques fuera del deslizador; dentro, el slider recibe el toque normal
        let touches = event.touches(matching: .began, in: view)
        guard let touch = touches.first else { return true }
        return isOutsideCenter(touch.location(in: view))
    }

    private func installGestures() {
        twofingers = NSPanGestureRecognizer(target: self, action: #selector(twofingersHandler(_:)))
        twofingers.numberOfTouchesRequired = 2
        twofingers.allowedTouchTypes = .direct
        view.addGestureRecognizer(twofingers)

        threefingers = NSPanGestureRecognizer(target: self, action: #selector(threefingersHandler(_:)))
        threefingers.numberOfTouchesRequired = 3
        threefingers.allowedTouchTypes = .direct
        view.addGestureRecognizer(threefingers)

        fourfingers = NSPanGestureRecognizer(target: self, action: #selector(fourfingersHandler(_:)))
        fourfingers.numberOfTouchesRequired = 4
        fourfingers.allowedTouchTypes = .direct
        view.addGestureRecognizer(fourfingers)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func gestureHandler(position: CGFloat, fingers: Int, state: NSGestureRecognizer.State) {
        switch state {
        case .began:
            prevPositions[fingers] = position
            legacyPrevPositions[fingers] = position
        case .changed:
            if self.legacyGesturesEnabled {
                if fingers == 2 {
                    let prevPos = legacyPrevPositions[fingers]!
                    if ((position - prevPos) > 10) || ((prevPos - position) > 10) {
                        if position > prevPos {
                            HIDPostAuxKey(NX_KEYTYPE_SOUND_UP)
                        } else if position < prevPos {
                            HIDPostAuxKey(NX_KEYTYPE_SOUND_DOWN)
                        }
                        legacyPrevPositions[fingers] = position
                    }
                }
                if fingers == 3 {
                    let prevPos = legacyPrevPositions[fingers]!
                    if ((position - prevPos) > 15) || ((prevPos - position) > 15) {
                        if position > prevPos {
                            HIDPostAuxKey(NX_KEYTYPE_BRIGHTNESS_UP)
                        } else if position < prevPos {
                            HIDPostAuxKey(NX_KEYTYPE_BRIGHTNESS_DOWN)
                        }
                        legacyPrevPositions[fingers] = position
                    }
                }
            }
        case .ended:
            print("gesture ended \(position - prevPositions[fingers]!) \(fingers)")
            for item in swipeItems {
                item.processEvent(offset: position - prevPositions[fingers]!, fingers: fingers)
            }
        default:
            break
        }
    }

    @objc func twofingersHandler(_ sender: NSGestureRecognizer?) {
        let position = (sender?.location(in: sender?.view).x)!
        self.gestureHandler(position: position, fingers: 2, state: sender!.state)
    }

    @objc func threefingersHandler(_ sender: NSGestureRecognizer?) {
        let position = (sender?.location(in: sender?.view).x)!
        self.gestureHandler(position: position, fingers: 3, state: sender!.state)
    }

    @objc func fourfingersHandler(_ sender: NSGestureRecognizer?) {
        let position = (sender?.location(in: sender?.view).x)!
        self.gestureHandler(position: position, fingers: 4, state: sender!.state)
    }
}
