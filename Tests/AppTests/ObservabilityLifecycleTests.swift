import ServiceLifecycle
import Testing

@testable import App

private actor FinalFlushService: Service {
  private var flushed = false

  func run() async throws {
    try await gracefulShutdown()
    flushed = true
  }

  func didFlush() -> Bool { flushed }
}

private enum ObservabilityTestFailure: Error, Equatable { case expected }

private struct FailingObservabilityService: Service {
  func run() async throws { throw ObservabilityTestFailure.expected }
}

@Test func observabilityShutdownRunsFinalFlushWithoutCancellingTheService() async throws {
  let service = FinalFlushService()
  let managed = ManagedObservabilityService(service: service)
  try await managed.shutdown()
  #expect(await service.didFlush())
}

@Test func observabilityShutdownPropagatesServiceFailure() async {
  let managed = ManagedObservabilityService(service: FailingObservabilityService())
  await #expect(throws: ObservabilityTestFailure.expected) {
    try await managed.shutdown()
  }
}
