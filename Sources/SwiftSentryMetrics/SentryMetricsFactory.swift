public import CoreMetrics
import Foundation

/// A swift-metrics backend that sends metrics to Sentry's Application Metrics with ``SentryMetrics``.
///
/// - Counters are sent as `counter` metrics, one per increment.
/// - Recorders that aggregate and timers are sent as `distribution` metrics (timers in nanoseconds).
/// - Recorders that don't aggregate (and meters) are sent as `gauge` metrics.
///
/// The dimensions of a metric are sent as its attributes.
///
/// ```swift
/// let metrics = try SentryMetrics(dsn: dsn, environment: "production")
/// MetricsSystem.bootstrap(SentryMetricsFactory(metrics: metrics))
/// ```
public struct SentryMetricsFactory: MetricsFactory {
    let metrics: SentryMetrics
    private let isIncluded: @Sendable (_ label: String) -> Bool
    private let traceID: @Sendable () -> String?

    /// - Parameters:
    ///   - isIncluded: Whether to send the metrics with a label. Libraries such as Vapor record metrics of their
    ///     own (for every request), which may be more than is worth sending.
    ///   - traceID: The trace ID to send with a metric, if it's recorded as part of a trace. Otherwise a random one
    ///     is sent, as Sentry requires one.
    public init(
        metrics: SentryMetrics,
        isIncluded: @escaping @Sendable (_ label: String) -> Bool = { _ in true },
        traceID: @escaping @Sendable () -> String? = { nil }
    ) {
        self.metrics = metrics
        self.isIncluded = isIncluded
        self.traceID = traceID
    }

    public func makeCounter(label: String, dimensions: [(String, String)]) -> any CounterHandler {
        guard isIncluded(label) else { return NOOPMetricsHandler.instance }
        return SentryMetricHandler(label: label, dimensions: dimensions, unit: nil, factory: self)
    }

    public func makeRecorder(label: String, dimensions: [(String, String)], aggregate: Bool) -> any RecorderHandler {
        guard isIncluded(label) else { return NOOPMetricsHandler.instance }
        return SentryMetricHandler(
            label: label,
            dimensions: dimensions,
            unit: nil,
            factory: self,
            recordsDistribution: aggregate
        )
    }

    public func makeTimer(label: String, dimensions: [(String, String)]) -> any TimerHandler {
        guard isIncluded(label) else { return NOOPMetricsHandler.instance }
        return SentryMetricHandler(label: label, dimensions: dimensions, unit: "nanosecond", factory: self)
    }

    public func destroyCounter(_: any CounterHandler) {}
    public func destroyRecorder(_: any RecorderHandler) {}
    public func destroyTimer(_: any TimerHandler) {}

    fileprivate func record(_ value: SentryMetric.Value, handler: SentryMetricHandler) {
        metrics.record(
            SentryMetric(
                name: handler.label,
                value: value,
                unit: handler.unit,
                traceID: traceID().flatMap { $0.isEmpty ? nil : $0 },
                attributes: handler.attributes
            )
        )
    }
}

private final class SentryMetricHandler: CounterHandler, RecorderHandler, TimerHandler {
    let label: String
    let unit: String?
    let attributes: [String: SentryMetric.Attribute]
    private let factory: SentryMetricsFactory
    private let recordsDistribution: Bool

    init(
        label: String,
        dimensions: [(String, String)],
        unit: String?,
        factory: SentryMetricsFactory,
        recordsDistribution: Bool = true
    ) {
        self.label = label
        self.unit = unit
        attributes = Dictionary(dimensions.map { ($0, .string($1)) }) { _, last in last }
        self.factory = factory
        self.recordsDistribution = recordsDistribution
    }

    // CounterHandler

    func increment(by amount: Int64) {
        factory.record(.counter(amount), handler: self)
    }

    /// Sentry counters can't be reset.
    func reset() {}

    // RecorderHandler

    func record(_ value: Int64) {
        record(Double(value))
    }

    func record(_ value: Double) {
        factory.record(recordsDistribution ? .distribution(value) : .gauge(value), handler: self)
    }

    // TimerHandler

    func recordNanoseconds(_ duration: Int64) {
        factory.record(.distribution(Double(duration)), handler: self)
    }
}
