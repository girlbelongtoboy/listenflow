import Foundation

actor ScriptedStreamResolver: StreamResolver {
    enum Step: Sendable {
        case stream(ResolvedStream)
        case failure(StreamResolverError)
    }

    private var steps: [Step]
    private let defaultStep: Step
    private let requiresManualRelease: Bool
    private var recordedTargets: [ResolveTarget] = []
    private var releaseContinuations: [CheckedContinuation<Void, Never>] = []
    private var countWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        steps: [Step] = [],
        defaultStep: Step = .failure(.requestFailed),
        requiresManualRelease: Bool = false
    ) {
        self.steps = steps
        self.defaultStep = defaultStep
        self.requiresManualRelease = requiresManualRelease
    }

    var callCount: Int {
        recordedTargets.count
    }

    var targets: [ResolveTarget] {
        recordedTargets
    }

    func resolve(_ target: ResolveTarget) async throws -> ResolvedStream {
        recordedTargets.append(target)
        let step = nextStep()
        resumeCountWaiters()

        if requiresManualRelease {
            await withCheckedContinuation { continuation in
                releaseContinuations.append(continuation)
            }
        }

        switch step {
        case .stream(let stream):
            return stream
        case .failure(let error):
            throw error
        }
    }

    func waitForCallCount(_ count: Int) async {
        while recordedTargets.count < count {
            await withCheckedContinuation { continuation in
                countWaiters.append(continuation)
            }
        }
    }

    func releaseNext() {
        guard !releaseContinuations.isEmpty else { return }
        let continuation = releaseContinuations.removeFirst()
        continuation.resume()
    }

    func releaseAll() {
        let continuations = releaseContinuations
        releaseContinuations.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }

    private func nextStep() -> Step {
        guard !steps.isEmpty else { return defaultStep }
        return steps.removeFirst()
    }

    private func resumeCountWaiters() {
        let waiters = countWaiters
        countWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }
}
