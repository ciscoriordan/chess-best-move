import Foundation
import Observation

/// Request state is shared with the phone test target so every failure and late callback
/// can be checked without a real Watch Connectivity session.
@MainActor
@Observable
final class WatchRequestState {
    struct Failure: Identifiable, Equatable {
        enum Origin: Equatable { case connection, phone }
        let id = UUID()
        let status: WatchAnalysisReply.Status
        let origin: Origin
    }
    private(set) var isAnalyzing = false
    private(set) var isActivated = false
    private(set) var isAppActive = false
    private(set) var reply: WatchAnalysisReply?
    private(set) var boardPreview: WatchBoardPreview?
    private(set) var failure: Failure?
    var error: WatchAnalysisReply.Status? { failure?.status }
    private(set) var isWaitingForActivation = false
    private(set) var pendingRequest: WatchAnalysisRequest?
    var pendingID: UUID? { pendingRequest?.id }
    private(set) var attemptID: UUID?
    private(set) var transportRetries = 0
    private(set) var isWaitingToRetry = false
    var isReconnecting: Bool { isWaitingForActivation || isWaitingToRetry || (isAnalyzing && !isAppActive) }
    var hasBoard: Bool { boardPreview != nil || reply?.status == .result }
    var hasCurrentBoardPreview: Bool { pendingID != nil && boardPreview?.requestID == pendingID }
    var displayedThumbnail: Data? { boardPreview?.thumbnail ?? reply?.thumbnail }
    var displayedPlayback: BoardMovePlayback? { boardPreview == nil ? reply?.playback : nil }
    var showsCompletedMove: Bool { !isAnalyzing && boardPreview == nil }

    /// A tap can arrive in Always On before watchOS makes the app active. Keep that
    /// intent, but send only after both the app and Watch Connectivity are active.
    private var readyRequest: WatchAnalysisRequest? {
        guard isAnalyzing, isAppActive, isActivated, !isWaitingToRetry,
              !isWaitingForActivation, attemptID == nil else { return nil }
        return pendingRequest
    }

    @discardableResult
    func setAppActive(_ active: Bool) -> WatchAnalysisRequest? {
        isAppActive = active
        return readyRequest
    }

    @discardableResult
    func activate(_ activated: Bool) -> WatchAnalysisRequest? {
        isActivated = activated
        if !activated {
            isWaitingForActivation = false
            isAnalyzing = false
            clearDelivery()
            failure = Failure(status: .unavailable, origin: .connection)
        } else {
            isWaitingForActivation = false
            return readyRequest
        }
        return nil
    }

    func begin(automatically: Bool = false) -> WatchAnalysisRequest? {
        guard !isAnalyzing else { return nil }
        let request = WatchAnalysisRequest(automaticallyTriggered: automatically ? true : nil)
        clearDelivery()
        pendingRequest = request
        isAnalyzing = true
        isWaitingForActivation = !isActivated
        failure = nil
        return request
    }

    /// Analyze and Try Again retain the same intent while the connection activates.
    func retry() -> WatchAnalysisRequest? {
        begin()
    }

    func beginAttempt(for id: UUID) -> UUID? {
        guard readyRequest?.id == id else { return nil }
        let attempt = UUID()
        attemptID = attempt
        isWaitingToRetry = false
        return attempt
    }

    func matchesAttempt(_ attempt: UUID, for id: UUID) -> Bool {
        pendingID == id && attemptID == attempt
    }

    /// Reuse the original identifier and timestamp for at most two automatic retries.
    func retryTransport(for id: UUID, attempt: UUID) -> Duration? {
        guard matchesAttempt(attempt, for: id), transportRetries < 2 else { return nil }
        attemptID = nil
        transportRetries += 1
        isWaitingToRetry = true
        return transportRetries == 1 ? .milliseconds(500) : .milliseconds(1_500)
    }

    /// Foreground or session callbacks must not skip the scheduled retry delay.
    func completeTransportRetry(for id: UUID) -> WatchAnalysisRequest? {
        guard pendingID == id, isWaitingToRetry else { return nil }
        isWaitingToRetry = false
        return readyRequest
    }

    func waitForReactivation(for id: UUID) -> Bool {
        guard pendingID == id, attemptID == nil else { return false }
        isActivated = false
        isWaitingForActivation = true
        return true
    }

    @discardableResult
    func finish(_ reply: WatchAnalysisReply, origin: Failure.Origin = .phone) -> Bool {
        guard pendingID == reply.requestID else { return false }
        let wasAutomatic = pendingRequest?.automaticallyTriggered == true
        clearDelivery()
        isAnalyzing = false
        isWaitingForActivation = false
        switch reply.status {
        case .automaticAnalysisSkipped:
            failure = wasAutomatic ? nil : Failure(status: .unavailable, origin: origin)
        case .noBoard where wasAutomatic:
            failure = nil
        case .result, .checkmate, .stalemate:
            self.reply = reply
            boardPreview = nil
            failure = nil
        default:
            failure = Failure(status: reply.status, origin: origin)
        }
        return true
    }

    @discardableResult
    func receive(_ data: Data, for id: UUID) -> Bool {
        guard pendingID == id else { return false }
        guard let reply = WatchWire.reply(from: data, for: id) else { return fail(.unavailable, id: id) }
        return finish(reply)
    }

    @discardableResult
    func receiveBoardPreview(_ data: Data) -> Bool {
        guard let pendingID, let preview = WatchWire.boardPreview(from: data),
              preview.requestID == pendingID else { return false }
        boardPreview = preview
        return true
    }

    @discardableResult
    func fail(_ status: WatchAnalysisReply.Status, id: UUID) -> Bool {
        finish(WatchAnalysisReply(requestID: id, status: status), origin: .connection)
    }

    func dismissError(id: UUID? = nil) {
        guard id == nil || failure?.id == id else { return }
        failure = nil
    }

    private func clearDelivery() {
        pendingRequest = nil
        attemptID = nil
        transportRetries = 0
        isWaitingToRetry = false
    }

    #if DEBUG
    func preview(_ reply: WatchAnalysisReply) {
        isActivated = true
        pendingRequest = WatchAnalysisRequest(id: reply.requestID)
        finish(reply)
    }

    func preview(_ board: WatchBoardPreview) {
        isActivated = true
        _ = begin()
        pendingRequest = WatchAnalysisRequest(id: board.requestID)
        boardPreview = board
    }
    #endif
}
