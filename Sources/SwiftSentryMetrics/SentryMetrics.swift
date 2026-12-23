public import AsyncHTTPClient
import Foundation
public import Logging
import NIOConcurrencyHelpers
import NIOCore
import NIOFoundationCompat
import NIOHTTP1
import SwiftSentry

/// Sends metrics to Sentry's Application Metrics.
///
/// ``record(_:)`` only buffers a metric. The buffered metrics are sent in batches while ``processMetrics()`` runs, so
/// run it in a separate task for the lifetime of the application. When the `ServiceLifecycleSupport` trait is enabled,
/// add the `SentryMetrics` instance to a `ServiceGroup` instead. A batch is sent every `flushInterval`, or sooner once
/// `maxBatchSize` metrics are buffered. After ``finish()`` the remaining metrics are sent and ``processMetrics()``
/// returns.
///
/// Metrics that can't be sent (rate limited, buffer full, request failed) are dropped.
///
/// To record metrics with swift-metrics, bootstrap the `MetricsSystem` with a ``SentryMetricsFactory``.
public final class SentryMetrics: Sendable {
    static let sdkName = "swift-sentry-metrics"
    static let sdkVersion = "0.1.0"

    private struct State {
        var buffer: [SentryMetric] = []
        var rateLimitedUntil: ContinuousClock.Instant?
    }

    private let transport: any MetricsTransport
    private let defaultAttributes: [String: SentryMetric.Attribute]
    private let flushInterval: Duration
    private let maxBatchSize: Int
    private let maxBufferSize: Int
    private let logger: Logger?
    private let state = NIOLockedValueBox(State())
    private let wakeUps: AsyncStream<Void>
    private let wakeUp: AsyncStream<Void>.Continuation

    /// - Parameters:
    ///   - dsn: The DSN of the Sentry project.
    ///   - release: Sent as the `sentry.release` attribute of every metric.
    ///   - environment: Sent as the `sentry.environment` attribute of every metric.
    ///   - flushInterval: How often buffered metrics are sent.
    ///   - maxBatchSize: The most metrics sent in one envelope.
    ///   - maxBufferSize: The most metrics buffered. Metrics recorded while the buffer is full are dropped.
    ///   - logger: Where to log failures to send metrics. Don't pass a logger that reports to Sentry, or a failing
    ///     Sentry turns into more Sentry events.
    public convenience init(
        dsn: String,
        httpClient: HTTPClient = .shared,
        release: String? = nil,
        environment: String? = nil,
        flushInterval: Duration = .seconds(5),
        maxBatchSize: Int = 100,
        maxBufferSize: Int = 10000,
        requestTimeout: Duration = .seconds(15),
        logger: Logger? = nil
    ) throws {
        let dsn = try Dsn(fromString: dsn)
        self.init(
            transport: HTTPMetricsTransport(httpClient: httpClient, dsn: dsn, timeout: requestTimeout),
            release: release,
            environment: environment,
            flushInterval: flushInterval,
            maxBatchSize: maxBatchSize,
            maxBufferSize: maxBufferSize,
            logger: logger
        )
    }

    init(
        transport: any MetricsTransport,
        release: String?,
        environment: String?,
        flushInterval: Duration,
        maxBatchSize: Int,
        maxBufferSize: Int,
        logger: Logger?
    ) {
        precondition(maxBatchSize > 0 && maxBufferSize >= maxBatchSize)
        self.transport = transport
        var defaultAttributes: [String: SentryMetric.Attribute] = [
            "sentry.sdk.name": .string(Self.sdkName),
            "sentry.sdk.version": .string(Self.sdkVersion),
        ]
        defaultAttributes["sentry.release"] = release.map { .string($0) }
        defaultAttributes["sentry.environment"] = environment.map { .string($0) }
        self.defaultAttributes = defaultAttributes
        self.flushInterval = flushInterval
        self.maxBatchSize = maxBatchSize
        self.maxBufferSize = maxBufferSize
        self.logger = logger
        (wakeUps, wakeUp) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Buffers a metric, with the release and environment added as attributes.
    public func record(_ metric: SentryMetric) {
        var metric = metric
        metric.attributes.merge(defaultAttributes) { own, _ in own }

        let isBatchFull = state.withLockedValue { state in
            guard state.buffer.count < maxBufferSize else { return false }
            state.buffer.append(metric)
            return state.buffer.count == maxBatchSize
        }
        if isBatchFull {
            wakeUp.yield()
        }
    }

    /// Sends all buffered metrics.
    public func flush() async {
        while true {
            let batch = state.withLockedValue { state in
                let batch = Array(state.buffer.prefix(maxBatchSize))
                state.buffer.removeFirst(batch.count)
                return batch
            }
            guard !batch.isEmpty else { return }
            await send(batch)
        }
    }

    /// Stops sending metrics periodically: the buffered metrics are sent, after which ``processMetrics()`` returns.
    /// Metrics recorded after that are only sent by a call to ``flush()``.
    public func finish() {
        wakeUp.finish()
    }

    /// Sends buffered metrics until ``finish()`` is called or the task is cancelled, then sends the remaining
    /// metrics.
    ///
    /// - Important: Call this method only once per instance, and not in addition to running the instance as a
    ///   `Service`.
    public func processMetrics() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [flushInterval, wakeUp] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: flushInterval)
                    wakeUp.yield()
                }
            }
            for await _ in wakeUps {
                await flush()
            }
            group.cancelAll()
        }
        await flush()
    }

    private func send(_ batch: [SentryMetric]) async {
        let isRateLimited = state.withLockedValue { state in
            guard let until = state.rateLimitedUntil else { return false }
            return until > .now
        }
        guard !isRateLimited else { return }

        do {
            let envelope = try MetricsEnvelope.data(for: batch)
            let response = try await transport.send(envelope: envelope)
            if
                let seconds = RateLimit.seconds(
                    rateLimits: response.rateLimits,
                    retryAfter: response.retryAfter,
                    isTooManyRequests: response.status == 429
                )
            {
                state.withLockedValue { $0.rateLimitedUntil = .now.advanced(by: .seconds(seconds)) }
            }
            if !(200..<300).contains(response.status), response.status != 429 {
                logger?.warning(
                    "Sentry rejected \(batch.count) metrics with status \(response.status): \(response.body ?? "")"
                )
            }
        } catch {
            logger?.warning("Failed to send \(batch.count) metrics to Sentry: \(error)")
        }
    }
}

/// The parts of Sentry's response that matter for sending metrics.
struct MetricsTransportResponse: Equatable {
    var status: UInt
    var rateLimits: [String] = []
    var retryAfter: String?
    /// The start of the response body, which says why Sentry rejected an envelope.
    var body: String?
}

protocol MetricsTransport: Sendable {
    func send(envelope: Data) async throws -> MetricsTransportResponse
}

struct HTTPMetricsTransport: MetricsTransport {
    let httpClient: HTTPClient
    let dsn: Dsn
    let timeout: Duration

    func send(envelope: Data) async throws -> MetricsTransportResponse {
        var request = HTTPClientRequest(url: dsn.getEnvelopeApiEndpointUrl())
        request.method = .POST
        request.headers.replaceOrAdd(name: "Content-Type", value: "application/x-sentry-envelope")
        request.headers.replaceOrAdd(name: "User-Agent", value: "\(SentryMetrics.sdkName)/\(SentryMetrics.sdkVersion)")
        request.headers.replaceOrAdd(name: "X-Sentry-Auth", value: dsn.getAuthHeader())
        request.body = .bytes(ByteBuffer(data: envelope))
        let response = try await httpClient.execute(request, timeout: .init(timeout))
        let body = try? await response.body.collect(upTo: 1024)
        return MetricsTransportResponse(
            status: response.status.code,
            rateLimits: response.headers["X-Sentry-Rate-Limits"],
            retryAfter: response.headers.first(name: "Retry-After"),
            body: body.map { String(buffer: $0) }
        )
    }
}
