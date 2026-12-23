import AsyncHTTPClient
import Foundation
import SwiftSentry
@testable import SwiftSentryMetrics
import Testing

/// Sends real metrics to Sentry. Only runs with `SENTRY_METRICS_INTEGRATION_DSN` set to the DSN of a project.
/// A separate variable from `SENTRY_INTEGRATION_DSN`, because GlitchTip (see `compose.yml`) doesn't support metrics:
///
/// ```
/// SENTRY_METRICS_INTEGRATION_DSN="https://…" swift test --filter SentryMetricsIntegrationTests
/// ```
///
/// The metrics have the environment `integration-test`. Find them in Sentry under Explore → Metrics.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["SENTRY_METRICS_INTEGRATION_DSN"] != nil))
struct SentryMetricsIntegrationTests {
    private var dsn: String {
        ProcessInfo.processInfo.environment["SENTRY_METRICS_INTEGRATION_DSN"] ?? ""
    }

    @Test
    func send_shouldBeAcceptedBySentry() async throws {
        // Arrange
        let transport = try HTTPMetricsTransport(
            httpClient: .shared,
            dsn: Dsn(fromString: dsn),
            timeout: .seconds(15)
        )
        let attributes: [String: SentryMetric.Attribute] = [
            "sentry.environment": .string("integration-test"),
            "sentry.sdk.name": .string(SentryMetrics.sdkName),
            "sentry.sdk.version": .string(SentryMetrics.sdkVersion),
            "event": .string("Integration test"),
        ]
        let metrics = [
            SentryMetric(name: "swift_sentry_metrics_test_total", value: .counter(1), attributes: attributes),
            SentryMetric(
                name: "swift_sentry_metrics_test_duration",
                value: .distribution(1.5e6),
                unit: "nanosecond",
                attributes: attributes
            ),
            SentryMetric(name: "swift_sentry_metrics_test_gauge", value: .gauge(42), attributes: attributes),
        ]

        // Act
        let response = try await transport.send(envelope: MetricsEnvelope.data(for: metrics))

        // Assert
        #expect(response.status == 200, "\(response.body ?? "")")
        #expect(response.rateLimits.isEmpty)
    }
}
