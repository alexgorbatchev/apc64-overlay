import AppKit
import APC64Kit
import Foundation
import OverlayCore
import SwiftUI

final class FloatingOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var model: OverlayModel!
    private var screenPointer: ScreenPointerController?
    private var manualPanel: ManualPanelController?
    private var hudTracker: WindowFrameTracker?
    private let passiveOnly: Bool
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?

    init(passiveOnly: Bool = false) {
        self.passiveOnly = passiveOnly
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = OverlayModel(startServices: true, autoClaimDAW: !passiveOnly)
        let resources = AppResourceMonitor()
        let width: CGFloat = 952
        let height: CGFloat = 506
        window = FloatingOverlayWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "APC64 Overlay"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 810, height: 418)
        let hostingView = NSHostingView(rootView: FaceplateView(model: model, resources: resources))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        window.contentView = hostingView
        let screens = NSScreen.screens.map(\.visibleFrame)
        if let saved = model.uiState.state.hudFrame?.usable(on: screens) {
            window.setFrame(saved, display: true)
        } else if let frame = NSScreen.main?.visibleFrame {
            window.setFrame(NSRect(x: frame.maxX - width - 20, y: frame.maxY - height - 20, width: width, height: height), display: true)
        }
        window.orderFrontRegardless()
        hudTracker = WindowFrameTracker(window: window) { [weak model] frame in
            model?.uiState.update { $0.hudFrame = StoredRect(frame) }
        }
        screenPointer = ScreenPointerController(model: model)
        manualPanel = ManualPanelController(model: model, anchor: { [weak window] in window?.frame })
        model.restoreSavedManual()
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.model?.shutdown()
                NSApp.terminate(nil)
            }
        }
        intSource.resume()
        sigIntSource = intSource

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.model?.shutdown()
                NSApp.terminate(nil)
            }
        }
        termSource.resume()
        sigTermSource = termSource
    }
}

