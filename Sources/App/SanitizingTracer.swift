import Tracing

struct SanitizingTracer: Tracer {
  let base: any Tracer

  func startSpan<Instant: TracerInstant>(
    _ operationName: String, context: @autoclosure () -> InstrumentationContext,
    ofKind kind: SpanKind, at instant: @autoclosure () -> Instant,
    function: String, file fileID: String, line: UInt
  ) -> SanitizingSpan {
    SanitizingSpan(
      base: base.startSpan(
        operationName, context: context(), ofKind: kind, at: instant(),
        function: function, file: fileID, line: line))
  }

  func activeSpan(identifiedBy context: InstrumentationContext) -> SanitizingSpan? {
    base.activeSpan(identifiedBy: context).map { SanitizingSpan(base: $0) }
  }

  @available(*, deprecated, message: "Use the managed OpenTelemetry service shutdown to flush")
  func forceFlush() { base.forceFlush() }

  func extract<Carrier, Extract>(
    _ carrier: Carrier, into context: inout InstrumentationContext, using extractor: Extract
  ) where Extract: Extractor, Extract.Carrier == Carrier {
    base.extract(carrier, into: &context, using: extractor)
  }

  func inject<Carrier, Inject>(
    _ context: InstrumentationContext, into carrier: inout Carrier, using injector: Inject
  ) where Inject: Injector, Inject.Carrier == Carrier {
    base.inject(context, into: &carrier, using: injector)
  }
}

struct SanitizingSpan: Span {
  let base: any Span
  var context: InstrumentationContext { base.context }
  var isRecording: Bool { base.isRecording }
  var operationName: String {
    get { base.operationName }
    nonmutating set { base.operationName = newValue }
  }

  var attributes: SpanAttributes {
    get { Self.filtered(base.attributes) }
    nonmutating set { base.attributes = Self.filtered(newValue) }
  }

  func setStatus(_ status: SpanStatus) { base.setStatus(SpanStatus(code: status.code)) }

  func addEvent(_ event: SpanEvent) {
    base.addEvent(SpanEvent(name: "event", attributes: Self.filtered(event.attributes)))
  }

  func recordError<Instant: TracerInstant>(
    _ error: any Error, attributes: SpanAttributes, at instant: @autoclosure () -> Instant
  ) {
    // PostgreSQL error details can contain conflicting email values.
    base.recordError(
      ErrorType(name: String(reflecting: type(of: error))),
      attributes: Self.filtered(attributes), at: instant())
  }

  func addLink(_ link: SpanLink) {
    base.addLink(SpanLink(context: link.context, attributes: Self.filtered(link.attributes)))
  }

  func end<Instant: TracerInstant>(at instant: @autoclosure () -> Instant) {
    base.end(at: instant())
  }

  static func filtered(_ attributes: SpanAttributes) -> SpanAttributes {
    let allowed: Set<String> = [
      "http.request.method", "http.route", "http.response.status_code",
      "network.protocol.version", "db.system", "db.system.name", "db.operation.name",
      "db.operation", "server.port", "error.type",
    ]
    var result: SpanAttributes = [:]
    for key in allowed { result.set(key, value: attributes.get(key)) }
    return result
  }

  private struct ErrorType: Error, CustomStringConvertible {
    let name: String
    var description: String { name }
  }
}
