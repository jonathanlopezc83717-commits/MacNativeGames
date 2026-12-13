//
//  GroupBarItem.swift
//  MTMR
//
//  Created by Daniel Apatin on 11.05.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//
import Cocoa

class GroupBarItem: NSPopoverTouchBarItem, NSTouchBarDelegate {
    var jsonItems: [BarItemDefinition]

    var itemDefinitions: [NSTouchBarItem.Identifier: BarItemDefinition] = [:]
    var items: [NSTouchBarItem.Identifier: NSTouchBarItem] = [:]
    var leftIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerIdentifiers: [NSTouchBarItem.Identifier] = []
    var centerItems: [NSTouchBarItem] = []
    var rightIdentifiers: [NSTouchBarItem.Identifier] = []
    var scrollArea: NSCustomTouchBarItem?
    var centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
    var balancedIdentifier: NSTouchBarItem.Identifier?
    var balancedView: BasicView?

    init(identifier: NSTouchBarItem.Identifier, items: [BarItemDefinition]) {
        jsonItems = items
        super.init(identifier: identifier)
        popoverTouchBar.delegate = self
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {}

    // MARK: parche - mantener presionado para silenciar

    private var holdRecognizer: LongPressGestureRecognizer?
    /// momento del ultimo "mantener presionado": el toque que lo termina no abre el grupo
    private var holdFiredAt: Date?

    /// Mantener presionado el boton `seconds` segundos silencia/activa el sonido sin desplegar el grupo.
    /// El boton nativo de NSPopoverTouchBarItem abre el grupo al mantenerlo presionado, asi que se
    /// reemplaza por un boton propio: toque = abrir, mantener = silenciar.
    func enableHoldToMute(seconds: TimeInterval = 3) {
        guard holdRecognizer == nil else { return }
        let oldView = collapsedRepresentation
        let width = oldView.constraints.first { $0.firstAttribute == .width && $0.secondItem == nil }?.constant ?? 44

        let button = NSButton(title: "", target: self, action: #selector(tapped(_:)))
        button.image = collapsedRepresentationImage
        button.imagePosition = .imageOnly
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: width).isActive = true

        let press = LongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        press.recognizeTimeout = seconds
        // que el reconocedor base nunca "gane" el toque: asi un toque corto sigue abriendo el grupo
        press.minimumPressDuration = seconds + 60
        press.allowableMovement = 20
        press.allowedTouchTypes = .direct
        button.addGestureRecognizer(press)
        holdRecognizer = press

        collapsedRepresentation = button
    }

    @objc private func tapped(_: Any?) {
        // el boton dispara al soltar: si ese toque fue un "mantener presionado", no abrir
        if let fired = holdFiredAt, Date().timeIntervalSince(fired) < 15 {
            holdFiredAt = nil
            return
        }
        showPopover(nil)
    }

    @objc private func handleHold(_ gr: NSPressGestureRecognizer) {
        // LongPressGestureRecognizer llama la accion a mano (en estado .possible) al cumplirse el tiempo;
        // los demas estados vienen del NSPressGestureRecognizer base y se ignoran.
        guard gr.state == .possible else { return }
        holdFiredAt = Date()
        HIDPostAuxKey(NX_KEYTYPE_MUTE)
    }

    @objc override func showPopover(_: Any?) {
        itemDefinitions = [:]
        items = [:]
        leftIdentifiers = []
        centerIdentifiers = []   // parche: antes se acumulaba entre aperturas
        centerItems = []
        rightIdentifiers = []

        loadItemDefinitions(jsonItems: jsonItems)
        createItems()

        centerItems = centerIdentifiers.compactMap({ (identifier) -> NSTouchBarItem? in
            items[identifier]
        })

        centerScrollArea = NSTouchBarItem.Identifier("com.toxblh.mtmr.scrollArea.".appending(UUID().uuidString))
        scrollArea = ScrollViewItem(identifier: centerScrollArea, items: centerItems)

        TouchBarController.shared.touchBar.delegate = self
        TouchBarController.shared.touchBar.defaultItemIdentifiers = []
        if !centerItems.isEmpty {
            // parche: el contenido "center" queda en el centro real de la barra, con borde
            // para ubicarlo, y tocar fuera de el cierra el grupo
            let leftItems = leftIdentifiers.compactMap { items[$0] }
            let rightItems = rightIdentifiers.compactMap { items[$0] }
            balancedIdentifier = NSTouchBarItem.Identifier("com.toxblh.mtmr.groupBalanced.".appending(UUID().uuidString))
            balancedView = BasicView(
                identifier: balancedIdentifier!,
                leftItems: leftItems,
                centerItem: makeCenterStackItem(),
                rightItems: rightItems,
                swipeItems: [],
                showCenterBorder: false,
                onOutsideTap: { TouchBarController.shared.closeGroup() }
            )
            TouchBarController.shared.touchBar.defaultItemIdentifiers = [balancedIdentifier!]
        } else {
            balancedIdentifier = nil
            balancedView = nil
            TouchBarController.shared.touchBar.defaultItemIdentifiers = leftIdentifiers + [centerScrollArea] + rightIdentifiers
        }

        if AppSettings.showControlStripState {
            presentSystemModal(TouchBarController.shared.touchBar, systemTrayItemIdentifier: .controlStripItem)
        } else {
            presentSystemModal(TouchBarController.shared.touchBar, placement: 1, systemTrayItemIdentifier: .controlStripItem)
        }
    }

    /// parche: el contenido central va en un stack fijo (no en el area desplazable),
    /// alineado al centro vertical: el slider no se pega a un borde ni se desplaza.
    private func makeCenterStackItem() -> NSTouchBarItem {
        let views = centerItems.compactMap { $0.view }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        // nunca recortar ni ocultar elementos: el stack crece hasta el ancho que necesiten
        stack.setClippingResistancePriority(.required, for: .horizontal)
        stack.setHuggingPriority(.required, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let size = stack.fittingSize
        stack.frame = NSRect(x: 0, y: 0, width: size.width, height: 30)
        let item = NSCustomTouchBarItem(identifier: NSTouchBarItem.Identifier("com.toxblh.mtmr.groupCenter.".appending(UUID().uuidString)))
        item.view = stack
        return item
    }

    func touchBar(_: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        if let balancedIdentifier = balancedIdentifier, identifier == balancedIdentifier {
            return balancedView
        }
        if identifier == centerScrollArea {
            return scrollArea
        }

        guard let item = self.items[identifier],
            let definition = self.itemDefinitions[identifier],
            definition.align != .center else {
            return nil
        }
        return item
    }

    func loadItemDefinitions(jsonItems: [BarItemDefinition]) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "HH-mm-ss"
        let time = dateFormatter.string(from: Date())
        for item in jsonItems {
            let identifierString = item.type.identifierBase.appending(time + "--" + UUID().uuidString)
            let identifier = NSTouchBarItem.Identifier(identifierString)
            itemDefinitions[identifier] = item
            if item.align == .left {
                leftIdentifiers.append(identifier)
            }
            if item.align == .right {
                rightIdentifiers.append(identifier)
            }
            if item.align == .center {
                centerIdentifiers.append(identifier)
            }
        }
    }

    func createItems() {
        for (identifier, definition) in itemDefinitions {
            items[identifier] = TouchBarController.shared.createItem(forIdentifier: identifier, definition: definition)
        }
    }
}
