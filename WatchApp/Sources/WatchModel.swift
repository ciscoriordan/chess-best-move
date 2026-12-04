import Foundation
import Observation
import WatchConnectivity
import WatchKit
import SwiftUI
import os

@MainActor
@Observable
final class WatchModel: NSObject, WCSessionDelegate {
    let state = WatchRequestState()
    var isAnalyzing: Bool { state.isAnalyzing }
    var isActivated: Bool { state.isActivated }
    var reply: WatchAnalysisReply? { state.reply }
    var boardPreview: WatchBoardPreview? { state.boardPreview }
    var hasBoard: Bool { state.hasBoard }
    var hasCurrentBoardPreview: Bool { state.hasCurrentBoardPreview }
    var displayedThumbnail: Data? { state.displayedThumbnail }
    var displayedPlayback: BoardMovePlayback? { state.displayedPlayback }
    var showsCompletedMove: Bool { state.showsCompletedMove }
    var error: WatchAnalysisReply.Status? { state.error }
    var failure: WatchRequestState.Failure? { state.failure }
    var isWaitingForActivation: Bool { state.isWaitingForActivation }
    var isReconnecting: Bool { state.isReconnecting }
    private(set) var moveDisplayFormat = MoveDisplayFormat.words
    #if DEBUG
    private(set) var isPreview = false
    #endif
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var activationTimeout: Task<Void, Never>?
    @ObservationIgnored private var activationID: UUID?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var openAnalysis = WatchOpenAnalysisState()
    @ObservationIgnored private var preferences = WatchPreferences()
    private let logger = Logger(subsystem: "com.motomatic.chessbestmove", category: "watch-connectivity")

    override init() {
        super.init()
        preferences = WatchPreferences(defaults: .standard)
        moveDisplayFormat = preferences.moveDisplayFormat
        #if DEBUG
        // Read a real pipeline test attachment for repeatable layout review. This path is
        // absent from Release and does not establish Watch Connectivity verification.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-watchPreviewFile"), arguments.indices.contains(index + 1),
           let data = try? Data(contentsOf: URL(fileURLWithPath: arguments[index + 1])),
           data.count <= WatchWire.maximumReplyBytes,
           let preview = try? JSONDecoder().decode(WatchAnalysisReply.self, from: data),
           preview.version == WatchWire.version {
            state.preview(preview)
            moveDisplayFormat = preview.preferredMoveDisplayFormat ?? preview.moveDisplayFormat ?? .words
            if let formatIndex = arguments.firstIndex(of: "-watchPreviewMoveFormat"),
               arguments.indices.contains(formatIndex + 1),
               let format = MoveDisplayFormat(rawValue: arguments[formatIndex + 1]) {
                moveDisplayFormat = format
            }
            isPreview = true
            if arguments.contains("-watchPreviewAnalyzing") { _ = state.begin() }
            if let boardIndex = arguments.firstIndex(of: "-watchPreviewBoardFile"),
               arguments.indices.contains(boardIndex + 1),
               let bytes = try? Data(contentsOf: URL(fileURLWithPath: arguments[boardIndex + 1])),
               let board = WatchWire.boardPreview(from: bytes) {
                state.preview(board)
            }
            return
        }
        #endif
        guard WCSession.isSupported() else { state.activate(false); return }
        WCSession.default.delegate = self
        activate()
    }

    func activate() {
        state.dismissError()
        guard WCSession.isSupported() else { completeActivation(false); return }
        if WCSession.default.activationState == .activated {
            applyCurrentPreferences()
            completeActivation(true)
            return
        }
        let activation = UUID()
        activationID = activation
        WCSession.default.activate()
        activationTimeout?.cancel()
        activationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, self.activationID == activation, !self.isActivated else { return }
            self.completeActivation(false)
        }
    }

    func analyze() {
        openAnalysis.consumeManualIntent()
        beginAnalysis()
    }

    private func beginAnalysis(automatically: Bool = false) {
        #if DEBUG
        if isPreview {
            isPreview = false
            WCSession.default.delegate = self
            activate()
        }
        #endif
        guard let request = state.begin(automatically: automatically) else { return }
        send(request)
    }

    func setScenePhase(_ phase: ScenePhase) {
        #if DEBUG
        if isPreview { return }
        #endif
        switch phase {
        case .active: openAnalysis.setPhase(.active)
        case .inactive: openAnalysis.setPhase(.inactive)
        case .background: openAnalysis.setPhase(.background)
        @unknown default: openAnalysis.setPhase(.inactive)
        }
        if let request = state.setAppActive(phase == .active) { sendAttempt(request) }
        startAutomaticAnalysisIfNeeded()
    }

    func retry(dismissing id: UUID) {
        guard state.failure?.id == id else { return }
        openAnalysis.consumeManualIntent()
        state.dismissError(id: id)
        if let request = state.retry() { send(request) }
    }

    private func send(_ request: WatchAnalysisRequest) {
        guard state.pendingID == request.id else { return }
        // Start the deadline and feedback on the first request, including time spent waiting
        // for app/session activation. Retries never restart this deadline.
        if timeout == nil {
            if request.automaticallyTriggered != true { WKInterfaceDevice.current().play(.click) }
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                self?.fail(.timedOut, id: request.id)
            }
        }
        if WCSession.default.activationState != .activated {
            guard state.waitForReactivation(for: request.id) else { return }
            activate()
        } else {
            completeActivation(true)
        }
    }

    private func sendAttempt(_ request: WatchAnalysisRequest) {
        guard state.pendingID == request.id else { return }
        // Always On controls run their action before transitioning the app to active.
        // Only an active Watch app can wake a suspended iPhone with an interactive message.
        guard WKApplication.shared().applicationState == .active else {
            state.setAppActive(false)
            return
        }
        guard WCSession.default.activationState == .activated else {
            guard state.waitForReactivation(for: request.id) else { return }
            activate()
            return
        }
        guard let attempt = state.beginAttempt(for: request.id) else { return }
        guard let data = try? JSONEncoder().encode(request) else {
            fail(.unavailable, id: request.id)
            return
        }
        // Do not gate this on isReachable: a foreground Watch message can wake the iPhone app.
        let callbacks = WatchMessageCallbacks(onReply: { [weak self] data in
            let received = WatchWire.reply(from: data, for: request.id)
            let skipped = request.automaticallyTriggered == true
                && received?.status == .automaticAnalysisSkipped
            guard let self, self.state.receive(data, for: request.id) else { return }
            if let format = received?.preferredMoveDisplayFormat ?? received?.moveDisplayFormat {
                self.moveDisplayFormat = format
                self.preferences.moveDisplayFormat = format
                self.preferences.save(to: .standard)
            }
            if skipped { self.applyPreferences(nil, automaticallyAnalyzesOnOpen: false) }
            // A silent completion keeps any previous result and has no alert.
            self.didFinish(playsHaptic: self.state.failure != nil || self.state.reply?.requestID == request.id)
        }, onError: { [weak self] failure in
            self?.deliveryFailed(failure, request: request, attempt: attempt)
        })
        WCSession.default.sendMessageData(data, replyHandler: callbacks.reply, errorHandler: callbacks.error)
    }

    private func deliveryFailed(_ failure: WatchTransportFailure,
                                request: WatchAnalysisRequest, attempt: UUID) {
        guard state.matchesAttempt(attempt, for: request.id) else { return }
        logger.error("Message failed: domain=\(failure.domain, privacy: .public) code=\(failure.code, privacy: .public)")
        guard failure.canRetry, let delay = state.retryTransport(for: request.id, attempt: attempt) else {
            fail(.unavailable, id: request.id)
            return
        }
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.state.pendingID == request.id else { return }
            self.retryTask = nil
            let resumed = self.state.completeTransportRetry(for: request.id)
            if WCSession.default.activationState != .activated {
                guard self.state.waitForReactivation(for: request.id) else { return }
                self.activate()
            } else if let resumed {
                self.sendAttempt(resumed)
            }
        }
    }

    private func didFinish(playsHaptic: Bool = true) {
        timeout?.cancel()
        timeout = nil
        retryTask?.cancel()
        retryTask = nil
        activationTimeout?.cancel()
        activationTimeout = nil
        activationID = nil
        if playsHaptic { WKInterfaceDevice.current().play(state.error == nil ? .success : .failure) }
    }

    private func fail(_ status: WatchAnalysisReply.Status, id: UUID) {
        if state.fail(status, id: id) { didFinish() }
    }

    func dismissError(id: UUID? = nil) { state.dismissError(id: id) }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: (any Error)?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.applyCurrentPreferences()
            self.completeActivation(WCSession.default.activationState == .activated)
        }
    }

    private func completeActivation(_ activated: Bool) {
        activationTimeout?.cancel()
        activationTimeout = nil
        activationID = nil
        if let request = state.activate(activated) { sendAttempt(request) }
        else if !activated { didFinish() }
        if activated { startAutomaticAnalysisIfNeeded() }
    }

    private func applyCurrentPreferences() {
        let context = WCSession.default.receivedApplicationContext
        applyPreferences(context[WatchPreferences.Key.moveDisplayFormat] as? String,
                         automaticallyAnalyzesOnOpen: context[WatchPreferences.Key.automaticallyAnalyzesOnOpen] as? Bool)
    }

    private func applyPreferences(_ rawValue: String?, automaticallyAnalyzesOnOpen: Bool?) {
        preferences = preferences.merging(moveDisplayFormat: rawValue, automaticallyAnalyzesOnOpen: automaticallyAnalyzesOnOpen)
        preferences.save(to: .standard)
        moveDisplayFormat = preferences.moveDisplayFormat
        openAnalysis.applyPreference(enabled: preferences.automaticallyAnalyzesOnOpen)
        startAutomaticAnalysisIfNeeded()
    }

    private func startAutomaticAnalysisIfNeeded() {
        guard openAnalysis.shouldAnalyze(sessionIsReady: state.isActivated, isAnalyzing: state.isAnalyzing) else { return }
        beginAnalysis(automatically: true)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let rawValue = applicationContext[WatchPreferences.Key.moveDisplayFormat] as? String
        let automatic = applicationContext[WatchPreferences.Key.automaticallyAnalyzesOnOpen] as? Bool
        Task { @MainActor [weak self] in self?.applyPreferences(rawValue, automaticallyAnalyzesOnOpen: automatic) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        Task { @MainActor [weak self] in self?.state.receiveBoardPreview(data) }
    }
}
